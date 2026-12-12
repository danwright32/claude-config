#!/usr/bin/env bash
# Whether a change touches what the bigger is better guard's proofs exercise (claude-config#4185).
#
# Sourced, never executed, by tests/test-bigger-is-better-proofs.sh, which runs its real sessions
# only when the change does (Dan, 2026-12-12: "Only when a change touches the guard files (saves
# the usage and time on every other push)"). tests/test-bigger-is-better-proofs-cadence.sh holds
# every rule below.
#
#   proofs_exercised_paths     the paths the proofs exercise, one a line; one ending in a slash
#                              is a folder and everything under it
#   proofs_exercises <path>    whether a path, as git prints it, is one of them
#   proofs_touched <root>      sets PROOFS_TOUCHED_WHY, a clause that says what it found, and returns
#                                0  a file the proofs exercise differs: run them
#                                1  files were read and none is one the proofs exercise: do not
#                                2  it could not be told: run them
#
# The change is every file that differs between the checkout as it stands (its commits, what is
# staged, what is not, and new files git does not ignore) and where the branch left origin/main,
# their merge base, so what main gained after the branch was cut is not counted as the branch's.
# A checkout with nothing of its own ahead of origin/main, which is main itself, has no such
# difference: there the change is the head commit, read against its first parent, which for a
# merge commit is main as it was before the merge. A push to main can carry several commits, so
# where BIB_PROOFS_BEFORE names the commit main was at before the push (CI hands it over), the
# change on main is everything since that commit. On a branch with commits of its own that
# variable narrows nothing. A deleted file counts, and a renamed one counts under both paths.
#
# It answers 1 only from a list git gave in full. No git, a folder that is not the root of a
# checkout, no origin/main, no merge base, no parent, a commit before the push that this checkout
# does not hold or the head commit does not descend from, and a git command that fails all answer 2.
#
# Every git call drops the caller's git variables: a push hook exports GIT_DIR and GIT_INDEX_FILE
# to what it starts, and a call that kept them would answer for the caller's repository.

# The mods a proof loads beside the guard. The proofs suite copies the mods this names.
PROOFS_MODS="mod-kit session-registry area-check ask-before-saving design-round-guard"
# Where the branch is read from: origin's copy of the default branch.
PROOFS_BASE_REF="refs/remotes/origin/main"
PROOFS_TOUCHED_WHY=""

proofs_exercised_paths() {
  local m
  # The guard itself, with its own tests' fixture of two versions, which every proof offers.
  printf 'payload/mods/bigger-is-better/\n'
  for m in $PROOFS_MODS; do printf 'payload/mods/%s/\n' "$m"; done
  # The suite, its script, this rule and the stand in model.
  printf '%s\n' tests/test-bigger-is-better-proofs.sh tests/bigger-is-better-proofs.py tests/bigger-is-better-proofs-touched.sh tests/sleep-real-engine-model.py
  # What bounds the suite and its waits, and what those load.
  printf 'payload/hooks/lib/%s\n' suite-deadline.sh hang-wait.sh suite-isolation.sh kill-tree.sh pid-lock.sh recorded-pid.sh
  # What decides which Claude Code the proofs run on in CI: the version CI pins and the workflows
  # that hand the suites the claude installed from it, all under CI's own folder, and the installer.
  printf '%s\n' .github/ tools/install-claude-code.sh
}

# Whether a path, as git prints it, is one the proofs exercise.
proofs_exercises() {
  local file="$1" path
  # git prints a name with a quote, a control character or a backslash inside double quotes.
  file="${file#\"}"
  [ -n "${PROOFS__PATHS:-}" ] || PROOFS__PATHS="$(proofs_exercised_paths)"
  while IFS= read -r path; do
    case "$path" in
      '') ;;
      */) case "$file" in "$path"*) return 0 ;; esac ;;
      *) [ "$file" = "$path" ] && return 0 ;;
    esac
  done <<EOF
$PROOFS__PATHS
EOF
  return 1
}

# git in the checkout at PROOFS__ROOT, with none of the caller's git variables.
proofs__git() {
  (
    for v in $(compgen -v GIT_ 2>/dev/null); do unset "$v"; done
    exec git --no-optional-locks -C "$PROOFS__ROOT" -c core.quotepath=off "$@"
  )
}

proofs_touched() {   # $1 = the checkout's root
  local root="$1" top head base start before against short differs untracked file hit="" n=0
  PROOFS_TOUCHED_WHY=""
  command -v git >/dev/null 2>&1 || { PROOFS_TOUCHED_WHY="there is no git to ask what this change touches"; return 2; }
  root="$(cd "$root" 2>/dev/null && pwd -P)" || { PROOFS_TOUCHED_WHY="$1 is not a folder, so it cannot be told what this change touches"; return 2; }
  PROOFS__ROOT="$root"
  top="$(proofs__git rev-parse --show-toplevel 2>/dev/null)" || { PROOFS_TOUCHED_WHY="$root is not a git checkout, so it cannot be told what this change touches"; return 2; }
  top="$(cd "$top" 2>/dev/null && pwd -P)"
  [ "$top" = "$root" ] || { PROOFS_TOUCHED_WHY="$root is not the root of a git checkout, so it cannot be told what this change touches"; return 2; }
  head="$(proofs__git rev-parse --verify -q 'HEAD^{commit}' 2>/dev/null)" || { PROOFS_TOUCHED_WHY="this checkout has no commit yet, so it cannot be told what this change touches"; return 2; }
  base="$(proofs__git rev-parse --verify -q "$PROOFS_BASE_REF^{commit}" 2>/dev/null)" || { PROOFS_TOUCHED_WHY="origin/main is not known in this checkout, so it cannot be told what this change touches"; return 2; }
  start="$(proofs__git merge-base "$head" "$base" 2>/dev/null)" || { PROOFS_TOUCHED_WHY="this branch and origin/main share no commit, so it cannot be told what this change touches"; return 2; }
  against="origin/main"
  if [ "$start" = "$head" ] && [ -n "${BIB_PROOFS_BEFORE:-}" ]; then
    # A commit is named by its hash alone, so nothing else is handed to git.
    case "$BIB_PROOFS_BEFORE" in
      *[!0-9a-f]*) before="" ;;
      *) before="$(proofs__git rev-parse --verify -q "$BIB_PROOFS_BEFORE^{commit}" 2>/dev/null)" || before="" ;;
    esac
    [ -n "$before" ] || { PROOFS_TOUCHED_WHY="the commit before this push ($(printf '%s' "$BIB_PROOFS_BEFORE" | cut -c1-12)) is not one this checkout holds, so it cannot be told what this change touches"; return 2; }
    [ "$before" != "$head" ] || { PROOFS_TOUCHED_WHY="the commit before this push is the head commit itself, so it cannot be told what this change touches"; return 2; }
    proofs__git merge-base --is-ancestor "$before" "$head" 2>/dev/null || { PROOFS_TOUCHED_WHY="the head commit does not descend from the commit before this push ($(printf '%s' "$before" | cut -c1-12)), so it cannot be told what this change touches"; return 2; }
    start="$before"
    against="the commit before this push"
  elif [ "$start" = "$head" ]; then
    start="$(proofs__git rev-parse --verify -q 'HEAD^1^{commit}' 2>/dev/null)" || { PROOFS_TOUCHED_WHY="this checkout holds nothing origin/main lacks and its head commit has no parent, so it cannot be told what this change touches"; return 2; }
    against="the commit before the head commit"
  fi
  short="$(proofs__git rev-parse --short "$start" 2>/dev/null)" || short="$start"
  differs="$(proofs__git diff --no-renames --name-only "$start" -- 2>/dev/null)" || { PROOFS_TOUCHED_WHY="git could not list what differs from $against ($short), so it cannot be told what this change touches"; return 2; }
  untracked="$(proofs__git ls-files --others --exclude-standard 2>/dev/null)" || { PROOFS_TOUCHED_WHY="git could not list the new files of this checkout, so it cannot be told what this change touches"; return 2; }
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    n=$((n + 1))
    if proofs_exercises "$file"; then hit="${file#\"}"; break; fi
  done <<EOF
$differs
$untracked
EOF
  if [ -n "$hit" ]; then
    PROOFS_TOUCHED_WHY="$hit differs from $against ($short), and the proofs exercise it"
    return 0
  fi
  if [ "$n" -eq 1 ]; then PROOFS_TOUCHED_WHY="none of the 1 file that differs from $against ($short) is one the proofs exercise"
  else PROOFS_TOUCHED_WHY="none of the $n files that differ from $against ($short) is one the proofs exercise"; fi
  return 1
}
