#!/usr/bin/env bash
set -uo pipefail

GATES=(check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh check-doc-issue-refs.sh lessons-advisory.sh)
GATE_WORDS=("style" "deferrals" "quiet inverted grep" "doc issue references" "lessons advisory")
HOOK_SECONDS=()
HOOK_SETTINGS=""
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

A repository given more than once, by the same folder or by another folder inside the same
checkout, is counted once, and the count says how many were left out.

It prints totals only: no repository's name, no path, no branch and no line of code. The lessons
advisory never refuses a push, so for it "refused" means it said a finding and "allowed" that it
said none: it said nothing, or it said only that no pattern matched outside generated files. "unread" is a push the compared copy could not read through lib/push-git.sh. A push
main's copy ran past its time on is counted apart and is no verdict, and so is one main's copy
allows that the compared copy ran past its time on. A push main's copy refuses got through, and is
counted as newly allowed, when the compared copy allows it, crashes on it, says it did not run for
it, or runs past its time on it (a hook stopped at its time does not block), and when the compared
advisory could not read it (the advisory never blocks, so the finding is lost). A push main's
style, deferral, grep or doc copy could not read is one it refuses. A push both copies crashed on, or
both say they did not run for, is judged by neither and is no verdict.

  --results <folder>      Kept. One file of finished ranges for each repository, so a count that
                          was stopped goes on from where it was. It costs hours to make again, so
                          keep it in a session's notes folder, never in a scratch folder. Every
                          answer is kept with a mark of both copies of the hooks (the five hooks
                          and every file under lib, lib/push-git.sh among them), of the time
                          each hook is given and of this file, whose rules name each answer.
                          Where any of those has changed since, the ranges are asked again and
                          the count says how many. An answer from an older copy, or under
                          another time, is never counted. The count is not made when this file
                          cannot be read.
  --scratch <folder>      Thrown away. The clones, the copy of main's hooks, a throwaway home and
                          temp folder. Rebuilt in minutes, so a scratch folder is the place for it.
  --ranges <number>       How many of the newest merged ranges to ask for each repository (200).
  --main-hooks <folder>   Main's hooks. Left out, they are exported from where this checkout left
                          origin/main.
  --branch-hooks <folder> The hooks to compare with main's. Left out, this checkout's payload/hooks.
  --hook-seconds <number> How long one hook may run. Left out, the time payload/settings.hooks.json
                          gives each, read from that file when the count starts (30 seconds, 60
                          for doc issue references). A hook that runs past it is stopped, as a
                          real push would stop it, and counted apart.
  --hook-settings <file>  The file those times are read from. Left out, this checkout's
                          payload/settings.hooks.json. The count is not made when the file gives
                          one of the five hooks no time, or more than one.

Exit 0 when no push main's hooks refuse gets through the other copy, 1 when one does, 2 when the
count could not be made.
USAGE
}

fail() { printf 'push-gate-reader-count: %s\n' "$1" >&2; exit 2; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --results|--scratch|--ranges|--main-hooks|--branch-hooks|--hook-seconds|--hook-settings)
      [ "$#" -ge 2 ] || fail "$1 was given no value"
      case "$1" in
        --results) RESULTS="$2" ;;
        --scratch) SCRATCH="$2" ;;
        --ranges) RANGES="$2" ;;
        --main-hooks) MAIN_HOOKS="$2" ;;
        --branch-hooks) BRANCH_HOOKS="$2" ;;
        --hook-seconds) ONE_BOUND="$2" ;;
        --hook-settings) HOOK_SETTINGS="$2" ;;
      esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; while [ "$#" -gt 0 ]; do REPOS+=("$1"); shift; done ;;
    -*) usage >&2; fail "unknown option $1" ;;
    *) REPOS+=("$1"); shift ;;
  esac
done
[ "${#REPOS[@]}" -gt 0 ] || { usage >&2; fail "no repository folder was given"; }
[ -n "$RESULTS" ] && [ -n "$SCRATCH" ] || { usage >&2; fail "--results and --scratch are both needed"; }
if [ "$ONE_BOUND" != unset ]; then
  case "$ONE_BOUND" in ''|*[!0-9]*) fail "--hook-seconds takes a whole number above zero" ;; esac
  [ "$((10#$ONE_BOUND))" -gt 0 ] || fail "--hook-seconds takes a whole number above zero"
  for index in "${!GATES[@]}"; do HOOK_SECONDS[$index]="$((10#$ONE_BOUND))"; done
fi
mkdir -p "$RESULTS" "$SCRATCH" || fail "the results or the scratch folder could not be made"
RESULTS="$(cd "$RESULTS" && pwd -P)" || fail "the results folder could not be entered"
SCRATCH="$(cd "$SCRATCH" && pwd -P)" || fail "the scratch folder could not be entered"
case "$SCRATCH" in *'"'*|*'\'*) fail "the scratch folder's path holds a quote or a backslash" ;; esac

OWN_FILE="${BASH_SOURCE[0]:-}"
OWN_STAMP=""
[ ! -f "$OWN_FILE" ] || OWN_STAMP="$(cksum < "$OWN_FILE" 2>/dev/null | tr -d ' ')"
case "$OWN_STAMP" in
  ''|*[!0-9]*) fail "the count's own file could not be read, so an answer kept by an older copy of its rules could not be told from one these give" ;;
esac
SELF="$(cd "$(dirname "$OWN_FILE")" && pwd -P)"
OWN_REPO="${SELF%/tools}"
. "$OWN_REPO/payload/hooks/lib/whole-number.sh" 2>/dev/null
declare -F whole_above_zero >/dev/null || fail "payload/hooks/lib/whole-number.sh could not be loaded, so --ranges could not be read"
RANGES="$(whole_above_zero "$RANGES")" || fail "--ranges takes a whole number above zero"
if [ "$ONE_BOUND" = unset ]; then
  [ -n "$HOOK_SETTINGS" ] || HOOK_SETTINGS="$OWN_REPO/payload/settings.hooks.json"
  given="$(python3 -c 'import json, sys
try:
    with open(sys.argv[1]) as handle:
        settings = json.load(handle)
except (OSError, ValueError) as error:
    print("%s could not be read (%s), so the time each hook is given is not known" % (sys.argv[1], error))
    sys.exit(1)
found = {}
def walk(node):
    if isinstance(node, dict):
        command = node.get("command")
        if isinstance(command, str) and command.split():
            found.setdefault(command.split()[0].rsplit("/", 1)[-1], set()).add(repr(node.get("timeout")))
        for value in node.values():
            walk(value)
    elif isinstance(node, list):
        for value in node:
            walk(value)
walk(settings)
times = []
for gate in sys.argv[2:]:
    said = sorted(found.get(gate, ()))
    if len(said) != 1 or not said[0].isdigit() or int(said[0]) < 1:
        print("%s gives %s no one time that is a whole number of seconds above zero (it gives: %s), so the count was not made" % (sys.argv[1], gate, ", ".join(said) or "nothing"))
        sys.exit(1)
    times.append(said[0])
print(" ".join(times))' "$HOOK_SETTINGS" "${GATES[@]}" 2>/dev/null)" \
    || fail "${given:-python3 could not read $HOOK_SETTINGS, so the time each hook is given is not known}"
  read -r -a HOOK_SECONDS <<< "$given"
  [ "${#HOOK_SECONDS[@]}" -eq "${#GATES[@]}" ] || fail "$HOOK_SETTINGS gave ${#HOOK_SECONDS[@]} times for ${#GATES[@]} hooks"
fi
REAL_HOME="${HOME:-}"
LESSONS="${LESSONS_FILE:-$REAL_HOME/.claude/LESSONS.md}"
USER_CONFIG="${GIT_CONFIG_GLOBAL:-}"
if [ -z "$USER_CONFIG" ] && [ -f "$REAL_HOME/.gitconfig" ]; then USER_CONFIG="$REAL_HOME/.gitconfig"; fi

. "$OWN_REPO/payload/hooks/lib/bounded-run.sh" 2>/dev/null
declare -F bounded_run >/dev/null || fail "payload/hooks/lib/bounded-run.sh could not be loaded, so no hook could be held to its time"
. "$OWN_REPO/payload/hooks/lib/push-git.sh" 2>/dev/null
declare -F pg_attributes >/dev/null || fail "payload/hooks/lib/push-git.sh could not be loaded, so no committed rule could be read"

plain_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 git "$@"; }

[ -n "$BRANCH_HOOKS" ] || BRANCH_HOOKS="$OWN_REPO/payload/hooks"
if [ -z "$MAIN_HOOKS" ]; then
  left_main="$(plain_git -C "$OWN_REPO" merge-base HEAD refs/remotes/origin/main 2>/dev/null)" \
    || fail "where this checkout left origin/main could not be found, so main's hooks cannot be exported (name them with --main-hooks)"
  rm -rf "$SCRATCH/main" || fail "the folder main's hooks were last exported to could not be cleared, so an older copy could have been asked"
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
printf '%s\n' '#!/bin/sh' 'printf '"'"'{"state":"CLOSED","title":"a stand in"}\n'"'"'' > "$STUBS/gh" \
  || fail "the stand in for gh could not be written, so a hook would have asked GitHub itself"
printf '%s\n' '#!/bin/sh' 'exec < "$2" > "$3" 2> "$4" || exit 126' 'command -v bash > /dev/null || exit 127' ': > "$5" || exit 126' 'exec bash "$1"' > "$SCRATCH/run-hook" \
  || fail "the program that starts a hook could not be written, so no hook could be asked"
chmod +x "$STUBS/gh" "$SCRATCH/run-hook" || fail "the stand in for gh and the program that starts a hook could not be made to run"

kept_count() {
  local said rc=0
  said="$(LC_ALL=C grep -c -- "$1" "$2" 2>/dev/null)" || rc=$?
  [ "$rc" -le 1 ] || return 1
  printf '%s' "$said"
}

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
  local repo="$1" said refs common marked rc=0
  [ -z "${GIT_EXTERNAL_DIFF:-}" ] || return 0
  said="$(git -C "$repo" config --get-regexp '^(color\.(ui|diff)|diff\.external|diff\..*\.textconv|core\.bigfilethreshold)$' 2>/dev/null)" || rc=$?
  [ "$rc" -le 1 ] || return 2
  case $'\n'"$said" in
    *$'\ncolor.ui always'*|*$'\ncolor.diff always'*|*$'\ndiff.external '*|*.textconv\ *|*$'\ncore.bigfilethreshold '*) return 0 ;;
  esac
  refs="$(git -C "$repo" for-each-ref --count=1 refs/replace 2>/dev/null)" || return 2
  [ -z "$refs" ] || return 0
  common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 2
  [ -n "$common" ] || return 2
  if [ -f "$common/info/attributes" ]; then
    marked="$(LC_ALL=C grep -cE '(^|[[:space:]])(-diff|binary|diff=[^[:space:]]+)([[:space:]]|$)' "$common/info/attributes" 2>/dev/null)" || rc=$?
    [ "$rc" -le 1 ] || return 2
    [ "$marked" = 0 ] || return 0
  fi
  return 1
}

hidden_by_rule() {
  local repo="$1" ref="$2" reading id="" entry path attribute value known=" " marked=0 converted=0 unread=0 whole text set_to config_rc=0
  pg_open "$repo" 2>/dev/null || return 1
  reading="$PG_DIR"
  id="$(pg_commit "$reading" "$ref" 2>/dev/null)" || unread=1
  [ "$unread" -eq 1 ] || pg_ask "$reading" ls-tree -r -z "$id" > "$SCRATCH/rule-tree" 2>/dev/null || unread=1
  if [ "$unread" -eq 0 ]; then
    while IFS= read -r -d '' entry; do
      case "${entry%%$'\t'*}" in *" blob "*) printf '%s\0' "${entry#*$'\t'}" ;; esac
    done < "$SCRATCH/rule-tree" > "$SCRATCH/rule-names" || unread=1
  fi
  if [ "$unread" -eq 0 ]; then
    pg_attributes "$reading" "$id" diff < "$SCRATCH/rule-names" > "$SCRATCH/rule-said" 2>/dev/null || unread=1
  fi
  if [ "$unread" -eq 0 ]; then
    while IFS= read -r -d '' path && IFS= read -r -d '' attribute && IFS= read -r -d '' value; do
      case "$value" in
        unspecified|set) ;;
        unset)
          if ! pg_ask "$reading" cat-file blob "$id:$path" > "$SCRATCH/rule-blob" 2>/dev/null; then unread=1; break; fi
          if ! whole="$(head -c 8000 "$SCRATCH/rule-blob" | wc -c)" || ! text="$(head -c 8000 "$SCRATCH/rule-blob" | LC_ALL=C tr -d '\0' | wc -c)"; then unread=1; break; fi
          if [ "$((whole))" -gt 0 ] && [ "$((whole))" -eq "$((text))" ]; then marked=$((marked + 1)); fi ;;
        *)
          case "$known" in
            *" $value=1 "*) converted=$((converted + 1)) ;;
            *" $value=0 "*) ;;
            *)
              set_to="$(git -C "$repo" config --get "diff.$value.textconv" 2>/dev/null)" || config_rc=$?
              case "${config_rc:-0}:$set_to" in
                0:?*) known="$known$value=1 "; converted=$((converted + 1)) ;;
                0:|1:*) known="$known$value=0 " ;;
                *) unread=1; break ;;
              esac
              config_rc=0 ;;
          esac ;;
      esac
    done < "$SCRATCH/rule-said"
  fi
  pg_close "$reading"
  [ "$unread" -eq 0 ] || return 1
  printf '%s %s' "$marked" "$converted"
}

stamp_of() {
  local hooks="$1" gate
  (
    cd "$hooks" 2>/dev/null || exit 1
    {
      for gate in "${GATES[@]}"; do cksum "$gate" || exit 1; done
      [ ! -d lib ] || find lib -type f ! -name '*.pyc' -exec cksum {} + | LC_ALL=C sort -k 3
    } | cksum | tr -d ' '
  )
}

UNREAD_WORDS=("could not read " "could not open a reading of the commits " "could not load lib/push-git.sh")
says_unread() {
  local lead="$1" said="$2" words
  for words in "${UNREAD_WORDS[@]}"; do
    case "$said" in *"$lead$words"*) return 0 ;; esac
  done
  return 1
}

ADVISORY_NO_FINDING='"additionalContext": "LESSONS CHECK (advisory): no pattern matched outside generated files.'
verdict_of() {
  local hooks="$1" gate="$2" clone="$3" seconds="$4" tmp="$SCRATCH/tmp" out rc err words verdict
  local -a held
  held=(PATH="$STUBS:$PATH" HOME="$SCRATCH/home" TMPDIR="$tmp" LESSONS_FILE="$LESSONS" GIT_TERMINAL_PROMPT=0 LANG="${LANG:-en_US.UTF-8}")
  [ -z "$USER_CONFIG" ] || held+=(GIT_CONFIG_GLOBAL="$USER_CONFIG")
  { rm -rf "$tmp" && mkdir -p "$tmp"; } 2>/dev/null \
    || fail "the folder a hook works in could not be made afresh, so the count stopped and kept no answer for a hook it did not ask"
  printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$clone" > "$SCRATCH/asked" \
    || fail "the request handed to a hook could not be written, so the count stopped and kept no answer for a hook it did not ask"
  : > "$SCRATCH/out" || fail "the file a hook answers in could not be emptied, so the count stopped and kept no answer for a hook it did not ask"
  : > "$SCRATCH/said" || fail "the file a hook's other words go to could not be emptied, so the count stopped and kept no answer for a hook it did not ask"
  rm -f "$SCRATCH/started" || fail "the mark a started hook leaves could not be cleared, so the count stopped and kept no answer for a hook it did not ask"
  bounded_run "$seconds" env -i "${held[@]}" "$SCRATCH/run-hook" "$hooks/$gate" "$SCRATCH/asked" "$SCRATCH/out" "$SCRATCH/said" "$SCRATCH/started"
  rc="$BOUNDED_RC"
  if [ "$rc" -eq 124 ]; then printf 'timeout 0'; return 0; fi
  [ -f "$SCRATCH/started" ] || fail "a hook could not be started (exit $rc), so the count stopped and kept no answer for a hook it did not ask"
  out="$(cat "$SCRATCH/out" 2>/dev/null)" || fail "what a hook answered could not be read, so the count stopped and kept no answer in its place"
  err="$(cat "$SCRATCH/said" 2>/dev/null)" || fail "what a hook said beside its answer could not be read, so the count stopped and kept no answer in its place"
  words="$(printf '%s\n%s' "$out" "$err" | cksum | tr -d ' ')"
  case "$words" in
    ''|*[!0-9]*) fail "what a hook said could not be summed, so the count stopped and kept no answer with its sum missing" ;;
  esac
  case "$gate" in
    lessons-advisory.sh)
      case "$rc:$out" in
        0:*"LESSONS ADVISORY DID NOT RUN"*)
          if says_unread "LESSONS ADVISORY DID NOT RUN: lessons-advisory.sh " "$out"; then verdict=unread; else verdict=not-run; fi ;;
        0:*"$ADVISORY_NO_FINDING"*) verdict=allow ;;
        0:*[![:space:]]*) verdict=refuse ;;
        0:*) verdict=allow ;;
        *) verdict=error ;;
      esac ;;
    *)
      case "$rc" in
        2) if says_unread "PUSH BLOCKED: $gate " "$err"; then verdict=unread; else verdict=refuse; fi ;;
        0)
          case "$err" in
            *"check-deferrals: skipped, "*|*"note: skipping the doc issue reference check"*) verdict=not-run ;;
            *) verdict=allow ;;
          esac ;;
        *) verdict=error ;;
      esac ;;
  esac
  printf '%s %s' "$verdict" "$words"
}

KEPT_UNREAD="the answers kept for a repository could not be read, so they were left as they were and the count stopped"
state_is() {
  printf '%s\n' "$2" > "$RESULTS/$1.state" || fail "what became of a repository could not be written down, so the count stopped"
}
unplaced() {
  printf '%s unplaced\n' "$2" >> "$RESULTS/$1.unplaced" || fail "a range that could not be placed could not be written down, so the count stopped"
}

count_repository() {
  local repo="$1" key="$2" ref clone="$SCRATCH/clone-$2" record="$RESULTS/$2.tsv" list commit parent root all_rows done_rows index gate main_said branch_said kept_rc=0
  ref="$(main_ref_of "$repo")" || { state_is "$key" no-main; return 0; }
  list="$(plain_git -C "$repo" rev-list --first-parent -n "$RANGES" "$ref" 2>/dev/null)" || { state_is "$key" no-list; return 0; }
  printf '%s\n' "$list" > "$RESULTS/$key.ranges" || fail "the list of a repository's ranges could not be written, so the count stopped"
  touch "$record" || fail "the file of answers kept for a repository could not be made, so the count stopped"
  rm -rf "$clone"
  if ! plain_git clone -q --shared --no-checkout --no-tags "$repo" "$clone" >/dev/null 2>&1 \
    || ! plain_git -C "$clone" remote set-url origin https://github.com/example/example.git >/dev/null 2>&1 \
    || ! plain_git -C "$clone" config branch.replay.remote origin >/dev/null 2>&1 \
    || ! plain_git -C "$clone" config branch.replay.merge refs/heads/main >/dev/null 2>&1; then
    rm -rf "$clone"
    state_is "$key" no-clone
    return 0
  fi
  while IFS= read -r commit; do
    [ -n "$commit" ] || continue
    all_rows="$(kept_count "^$commit " "$record")" || fail "$KEPT_UNREAD"
    done_rows="$(kept_count "^$commit .* $STAMP\$" "$record")" || fail "$KEPT_UNREAD"
    [ "$done_rows" -lt "${#GATES[@]}" ] || [ "$all_rows" -ne "$done_rows" ] || continue
    if ! parent="$(plain_git -C "$clone" rev-parse -q --verify "$commit^1^{commit}" 2>/dev/null)"; then
      root="$(plain_git -C "$clone" rev-list --no-walk --max-parents=0 "$commit" 2>/dev/null)" || root=""
      [ "$root" = "$commit" ] || unplaced "$key" "$commit"
      continue
    fi
    if ! plain_git -C "$clone" update-ref refs/remotes/origin/main "$parent" 2>/dev/null \
      || ! plain_git -C "$clone" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main 2>/dev/null \
      || ! plain_git -C "$clone" checkout -q -f -B replay "$commit" >/dev/null 2>&1; then
      unplaced "$key" "$commit"
      continue
    fi
    if [ "$all_rows" -ne "$done_rows" ]; then ranges_again=$((ranges_again + 1)); fi
    LC_ALL=C grep -v "^$commit " "$record" > "$record.next" 2>/dev/null || kept_rc=$?
    if [ "${kept_rc:-0}" -gt 1 ]; then
      rm -f "$record.next"
      fail "$KEPT_UNREAD"
    fi
    kept_rc=0
    mv "$record.next" "$record" || fail "the answers kept for a repository could not be written, so the count stopped"
    for index in "${!GATES[@]}"; do
      gate="${GATES[$index]}"
      main_said="$(verdict_of "$MAIN_HOOKS" "$gate" "$clone" "${HOOK_SECONDS[$index]}")" \
        || fail "the count stopped at a hook of main's it got no answer from"
      branch_said="$(verdict_of "$BRANCH_HOOKS" "$gate" "$clone" "${HOOK_SECONDS[$index]}")" \
        || fail "the count stopped at a hook to compare it got no answer from"
      printf '%s %s %s %s %s\n' "$commit" "$index" "$main_said" "$branch_said" "$STAMP" >> "$record" \
        || fail "an answer could not be added to those kept for a repository, so the count stopped"
    done
  done <<< "$list"
  rm -rf "$clone"
  state_is "$key" counted
}

main_stamp="$(stamp_of "$MAIN_HOOKS")" || fail "main's hooks could not be read to tell one copy of them from another"
branch_stamp="$(stamp_of "$BRANCH_HOOKS")" || fail "the hooks to compare could not be read to tell one copy of them from another"
STAMP="$(printf '%s %s %s %s' "$main_stamp" "$branch_stamp" "${HOOK_SECONDS[*]}" "$OWN_STAMP" | cksum | tr -d ' ')"
case "$STAMP" in ''|*[!0-9]*) fail "the two copies of the hooks could not be told from other copies" ;; esac

ranges_again=0
given=0
given_again=0
seen_keys=" "
unplaced_repos=0
with_setting=0
settings_unread=0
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
  case "$key" in ''|*[!0-9]*) fail "a repository could not be given a name for its kept answers, so the count stopped" ;; esac
  case "$seen_keys" in
    *" $key "*) given_again=$((given_again + 1)); continue ;;
  esac
  seen_keys="$seen_keys$key "
  KEYS+=("$key")
  holds_setting "$top"
  case "$?" in
    0) with_setting=$((with_setting + 1)) ;;
    1) ;;
    *) settings_unread=$((settings_unread + 1)) ;;
  esac
  if ref="$(main_ref_of "$top")" && hidden="$(hidden_by_rule "$top" "$ref")"; then
    case "${hidden%% *}" in ''|0) ;; *) with_rule=$((with_rule + 1)) ;; esac
    case "${hidden##* }" in ''|0) ;; *) with_converter=$((with_converter + 1)) ;; esac
  else
    rules_unread=$((rules_unread + 1))
  fi
  count_repository "$top" "$key"
done

got_through() {
  case "$2" in
    allow|error|not-run|timeout) return 0 ;;
    unread) [ "${GATES[$1]}" = lessons-advisory.sh ] ;;
    *) return 1 ;;
  esac
}

was_refused() {
  case "$2" in
    refuse) return 0 ;;
    unread) [ "${GATES[$1]}" != lessons-advisory.sh ] ;;
    *) return 1 ;;
  esac
}

gave_verdict() { case "$1" in error|not-run|timeout|unread) return 1 ;; *) return 0 ;; esac; }

judged_by_both=0
SAME=(); WORDS=(); REFUSED=(); ALLOWED=(); UNREAD=(); TIMED=(); OTHER=(); NEITHER=(); ASKED=()
for index in "${!GATES[@]}"; do
  SAME[$index]=0; WORDS[$index]=0; REFUSED[$index]=0; ALLOWED[$index]=0; UNREAD[$index]=0; TIMED[$index]=0; OTHER[$index]=0; NEITHER[$index]=0; ASKED[$index]=0
done
ranges_asked=0
ranges_unplaced=0
not_counted=0
for key in ${KEYS[@]+"${KEYS[@]}"}; do
  if [ "$(cat "$RESULTS/$key.state" 2>/dev/null)" != counted ]; then not_counted=$((not_counted + 1)); continue; fi
  list="$(cat "$RESULTS/$key.ranges" 2>/dev/null)" || fail "the list of a repository's ranges could not be read, so no totals were given"
  while IFS= read -r commit; do
    [ -n "$commit" ] || continue
    rows_rc=0
    rows="$(LC_ALL=C grep "^$commit .* $STAMP\$" "$RESULTS/$key.tsv" 2>/dev/null)" || rows_rc=$?
    [ "$rows_rc" -le 1 ] || fail "the answers kept for a repository could not be read, so no totals were given"
    if [ -z "$rows" ]; then
      if [ -f "$RESULTS/$key.unplaced" ]; then
        was_unplaced="$(kept_count "^$commit " "$RESULTS/$key.unplaced")" || fail "the ranges that could not be placed could not be read, so no totals were given"
        [ "$was_unplaced" = 0 ] || ranges_unplaced=$((ranges_unplaced + 1))
      fi
      continue
    fi
    ranges_asked=$((ranges_asked + 1))
    while read -r _ index main_verdict main_words branch_verdict branch_words stamp; do
      case "${stamp:-}:$index" in
        "$STAMP":|"$STAMP":*[!0-9]*) index="" ;;
        "$STAMP":*) [ "$index" -lt "${#GATES[@]}" ] || index="" ;;
        *) index="" ;;
      esac
      [ -n "$index" ] || fail "an answer kept for a repository is not in the form the count writes, so no totals were given"
      ASKED[$index]=$((ASKED[$index] + 1))
      if gave_verdict "$main_verdict" && gave_verdict "$branch_verdict"; then judged_by_both=$((judged_by_both + 1)); fi
      if [ "$main_verdict" = timeout ]; then TIMED[$index]=$((TIMED[$index] + 1))
      elif was_refused "$index" "$main_verdict" && got_through "$index" "$branch_verdict"; then ALLOWED[$index]=$((ALLOWED[$index] + 1))
      elif [ "$branch_verdict" = timeout ]; then TIMED[$index]=$((TIMED[$index] + 1))
      elif [ "$branch_verdict" = unread ]; then UNREAD[$index]=$((UNREAD[$index] + 1))
      elif [ "$main_verdict" = "$branch_verdict" ] && { [ "$main_verdict" = error ] || [ "$main_verdict" = not-run ]; }; then NEITHER[$index]=$((NEITHER[$index] + 1))
      elif [ "$main_verdict" = "$branch_verdict" ]; then
        SAME[$index]=$((SAME[$index] + 1))
        [ "$main_words" = "$branch_words" ] || WORDS[$index]=$((WORDS[$index] + 1))
      elif [ "$main_verdict" = allow ] && [ "$branch_verdict" = refuse ]; then REFUSED[$index]=$((REFUSED[$index] + 1))
      else OTHER[$index]=$((OTHER[$index] + 1)); fi
    done <<< "$rows"
  done <<< "$list"
done

total() { local sum=0 value; for value in "$@"; do sum=$((sum + value)); done; printf '%s' "$sum"; }
printf 'repositories given: %s (not a repository: %s, could not be counted: %s)\n' "$given" "$unplaced_repos" "$not_counted"
printf 'repositories given a second time and left out: %s\n' "$given_again"
printf 'checkouts holding a local git setting of #3925 or a replace ref: %s\n' "$with_setting"
printf 'checkouts whose local git settings could not be read: %s\n' "$settings_unread"
printf 'checkouts whose main branch marks a file that starts as text binary by a committed rule: %s\n' "$with_rule"
printf 'checkouts whose main branch sends a file through a converter this Mac has set: %s\n' "$with_converter"
printf 'checkouts whose committed rules could not be read: %s\n' "$rules_unread"
printf 'merged ranges asked: %s (could not be placed: %s)\n' "$ranges_asked" "$ranges_unplaced"
printf 'merged ranges asked again because the hooks, the time they are given or the count itself changed: %s\n' "$ranges_again"
printf 'pushes asked, one for each range and hook: %s\n' "$(total "${ASKED[@]}")"
printf 'same verdict: %s (of those, said in other words: %s)\n' "$(total "${SAME[@]}")" "$(total "${WORDS[@]}")"
printf 'newly refused: %s\n' "$(total "${REFUSED[@]}")"
printf 'newly allowed: %s\n' "$(total "${ALLOWED[@]}")"
printf 'unread: %s\n' "$(total "${UNREAD[@]}")"
printf 'ran past the time its hook is given: %s\n' "$(total "${TIMED[@]}")"
printf 'differing some other way: %s\n' "$(total "${OTHER[@]}")"
printf 'judged by neither copy: %s\n' "$(total "${NEITHER[@]}")"
for index in "${!GATES[@]}"; do
  printf '  %s: asked %s, same %s (other words %s), newly refused %s, newly allowed %s, unread %s, out of time %s, other %s, judged by neither %s\n' \
    "${GATE_WORDS[$index]}" "${ASKED[$index]}" "${SAME[$index]}" "${WORDS[$index]}" "${REFUSED[$index]}" "${ALLOWED[$index]}" "${UNREAD[$index]}" \
    "${TIMED[$index]}" "${OTHER[$index]}" "${NEITHER[$index]}"
done
if [ "$(total "${ASKED[@]}")" -eq 0 ]; then
  printf 'push-gate-reader-count: no push was asked, so this is not a count\n' >&2
  exit 2
fi
[ "$(total "${ALLOWED[@]}")" -eq 0 ] || exit 1
if [ "$judged_by_both" -eq 0 ]; then
  printf 'push-gate-reader-count: no push was judged by both copies, so this is not a count\n' >&2
  exit 2
fi
exit 0
