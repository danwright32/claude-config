#!/usr/bin/env bash
# Tests for what lib/merge-when-ready.sh sources (claude-config#3772).
#
# The Slack drafts gate walks every file a script sources before the script may run, inside a
# budget, and test-slack-drafts-only-gate.sh holds the walk of the merge helper to a number of
# steps. The helper reads a pull request and never a command, so it sources lib/merge-read.sh, the
# half of the merge reading that asks GitHub, and not lib/merge-target.sh, which reads commands and
# grows with every route to a merge it learns. Sourcing the reader again would put the helper's walk
# back over that budget, and the one script allowed to merge would be refused at its own merge.
#
# Run: bash ~/.claude/hooks/test-merge-helper-sources.sh

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mwr-sources.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

echo "merge-helper-sources: the files the merge helper sources (#3772)"

# Everything the helper sources, and what those source in turn, as the installer follows them.
if python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$WORK/lib" merge-when-ready.sh > "$WORK/install.out" 2>&1; then pass
else fail "the merge helper and what it sources could not be installed into a scratch folder: $(head -c 400 "$WORK/install.out")"; fi

if [ -f "$WORK/lib/merge-read.sh" ]; then pass
else fail "the merge helper does not source lib/merge-read.sh, the half of the merge reading that asks GitHub"; fi
for reads_commands in merge-target.sh push-scope.sh; do
  if [ -f "$WORK/lib/$reads_commands" ]; then
    fail "the merge helper sources lib/$reads_commands, by itself or through a file it sources. That file reads commands, which the helper never does, and the Slack drafts gate walks all of it before every merge the helper makes"
  else pass; fi
done

# The rule for a red the pull request did not cause lives in its own file so the helper stays
# under SCRIPT_MAX_BYTES (#4777). The helper stops early without it, so it has to be installed
# with the helper and define what the helper calls of it.
if [ -f "$WORK/lib/merge-untouched-red.sh" ]; then pass
else fail "lib/merge-untouched-red.sh is not installed with the merge helper, so every merge stops early saying it is missing"; fi
if ( MWR_LIB="$HOOK_DIR/lib"; . "$HOOK_DIR/lib/merge-untouched-red.sh" >/dev/null 2>&1 \
  && declare -F untouched_red >/dev/null && declare -F untouched_rerun >/dev/null \
  && declare -F uc_claim >/dev/null && declare -F uc_count >/dev/null && declare -F uc_spent >/dev/null ); then pass
else fail "lib/merge-untouched-red.sh did not load, or lacks one of untouched_red, untouched_rerun, uc_claim, uc_count and uc_spent, which the merge helper calls"; fi
# The stop on an approval the helper's own update dropped lives in its own file for the same reason
# (#4868), and the helper stops early without it too.
if [ -f "$WORK/lib/merge-approval-dropped.sh" ]; then pass
else fail "lib/merge-approval-dropped.sh is not installed with the merge helper, so every merge stops early saying it is missing"; fi
if ( MWR_LIB="$HOOK_DIR/lib"; . "$HOOK_DIR/lib/merge-approval-dropped.sh" >/dev/null 2>&1 \
  && declare -F approval_arm >/dev/null && declare -F approval_check >/dev/null ); then pass
else fail "lib/merge-approval-dropped.sh did not load, or lacks one of approval_arm and approval_check, which the merge helper calls"; fi
# What sleep mode holds of a merge lives in its own file for the same reason (#4920), and the helper
# stops early without it too: a helper that went on would send a merge sleep mode was never asked about.
if [ -f "$WORK/lib/merge-sleep-mode.sh" ]; then pass
else fail "lib/merge-sleep-mode.sh is not installed with the merge helper, so every merge stops early saying it is missing"; fi
if ( MWR_LIB="$HOOK_DIR/lib"; . "$HOOK_DIR/lib/merge-sleep-mode.sh" >/dev/null 2>&1 \
  && declare -F bypass_sleep >/dev/null && declare -F deploy_stop >/dev/null ); then pass
else fail "lib/merge-sleep-mode.sh did not load, or lacks one of bypass_sleep and deploy_stop, which the merge helper calls"; fi
# The wait on a run testing the tree an update would make lives in its own file for the same reason
# (#5589), and the helper stops early without it too.
if [ -f "$WORK/lib/merge-run-wait.sh" ]; then pass
else fail "lib/merge-run-wait.sh is not installed with the merge helper, so every merge stops early saying it is missing"; fi
if ( MWR_LIB="$HOOK_DIR/lib"; num_or_get(){ num_r="$2"; }; . "$HOOK_DIR/lib/merge-run-wait.sh" >/dev/null 2>&1 \
  && declare -F run_wait >/dev/null ); then pass
else fail "lib/merge-run-wait.sh did not load, or lacks run_wait, which the merge helper calls"; fi
if grep -q -E '^(bypass_sleep|deploy_stop|deploy_ask)\(\)' "$HOOK_DIR/lib/merge-when-ready.sh"; then
  fail "lib/merge-when-ready.sh defines bypass_sleep, deploy_stop or deploy_ask itself, which lib/merge-sleep-mode.sh holds: one of the two copies is not the one that runs"
else pass; fi

echo "merge-helper-sources: every reading the helper asks for is in what it sources (#3772)"

# Each mt_ name on a line of code in the helper and the files it sources, but for the file that
# defines them.
asked_names() {
  local f
  for f in "$WORK"/lib/*.sh; do
    [ "${f##*/}" != merge-read.sh ] || continue
    grep -v -E '^[[:space:]]*#' "$f" | grep -o -E '\bmt_[a-z_]+\b'
  done | sort -u
}
names="$(asked_names)"
count="$(printf '%s\n' "$names" | grep -c .)"
if [ "$count" -ge 5 ]; then pass
else fail "control: only $count names of the merge reading were found in the helper's files, so the row below asks about almost nothing: [$names]"; fi
missing="$( . "$HOOK_DIR/lib/merge-read.sh" || { echo "lib/merge-read.sh did not load"; exit 0; }
  for n in $names; do declare -F "$n" >/dev/null || printf '%s ' "$n"; done )"
if [ -z "$missing" ]; then pass
else fail "the helper or a file it sources calls what lib/merge-read.sh does not define: $missing"; fi

echo "merge-helper-sources: the helper's load check names every merge-read.sh function it calls (#4604)"

# The helper stops at once when lib/merge-read.sh lacks a function it calls, from a hand written
# list on its `for mr_fn in ... ; do` line. Each name called above that lib/merge-read.sh defines
# must be in that list, so a call added without it fails here.
listed="$(awk '/^for mr_fn in /{on=1} on{print} on && /; do/{exit}' "$WORK/lib/merge-when-ready.sh" \
  | sed -e 's/^for mr_fn in //' -e 's/; do.*//' -e 's/\\$//' | tr -s ' \n' '\n' | grep -E '^mt_' | sort -u)"
if [ "$(printf '%s\n' "$listed" | grep -c .)" -ge 5 ]; then pass
else fail "control: the helper's load check list of merge-read.sh functions was not found or names almost nothing: [$listed]"; fi
unlisted="$( . "$HOOK_DIR/lib/merge-read.sh" || { echo "lib/merge-read.sh did not load"; exit 0; }
  for n in $names; do
    declare -F "$n" >/dev/null || continue
    printf '%s\n' "$listed" | grep -qx -- "$n" || printf '%s ' "$n"
  done )"
if [ -z "$unlisted" ]; then pass
else fail "the helper calls lib/merge-read.sh functions its load check (for mr_fn in ...) does not name, so a stale lib reaches the call before anything says so: $unlisted"; fi
# The control: the reading of commands is not in that file, so the row above would see a name of it.
if ( . "$HOOK_DIR/lib/merge-read.sh" && ! declare -F mt_runs_merge >/dev/null ); then pass
else fail "control: lib/merge-read.sh did not load, or defines mt_runs_merge, the reading of commands"; fi
# And every caller of lib/merge-target.sh still has the half that moved.
if ( . "$HOOK_DIR/lib/merge-target.sh" && declare -F mt_pr_view >/dev/null && declare -F mt_runs_merge >/dev/null \
     && declare -F mt_review_allowed >/dev/null && [ "$MT_SIGNIN_RC" = 6 ] && [ "$MT_CONNECT_RC" = 7 ] ); then pass
else fail "lib/merge-target.sh no longer hands its callers the reading of GitHub (mt_pr_view, mt_review_allowed, MT_SIGNIN_RC, MT_CONNECT_RC) beside the reading of commands"; fi

echo "merge-helper-sources: every shell script stays a margin under the size the merge gates read a script to (#4772, #5516)"

# The merge guard reads a script's text to find a merge in it, and a copy of the helper is refused
# as a merge only because that text is read. Past shell-words.py's SCRIPT_MAX_BYTES the copy is not
# read at all, so the helper's growth goes into the files it sources.
CAP_MARGIN=2056

cap_sizes() {
  local root="$1"
  if [ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$root" && pwd -P)" ]; then
    git -C "$root" ls-files -z
  else
    (cd "$root" && find . -type f -not -path '*/.git/*' -not -path '*/node_modules/*' -print0)
  fi | python3 -B -c '
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words_cap", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
print("limit\t%d" % sw.SCRIPT_MAX_BYTES)
for raw in sys.stdin.buffer.read().split(b"\0"):
    rel = raw.decode("utf-8", "replace")
    rel = rel[2:] if rel.startswith("./") else rel
    path = os.path.join(sys.argv[2], rel)
    if not rel or os.path.islink(path) or not os.path.isfile(path):
        continue
    shell = rel.endswith(".sh")
    if not shell:
        with open(path, "rb") as f:
            head = f.read(256).split(b"\n", 1)[0]
        if head.startswith(b"#!"):
            words = head[2:].decode("utf-8", "replace").split()
            shell = any(w.split("/")[-1] in sw.SHELLS for w in words[:2])
    if shell:
        print("%d\t%s" % (os.path.getsize(path), rel))
' "$HOOK_DIR/lib/shell-words.py" "$root"
}

cap_judge() {
  awk -F'\t' -v margin="$CAP_MARGIN" '
    $1 == "limit" { limit = $2 + 0; next }
    limit > 0 && $1 + 0 > limit {
      printf "over\t%s\t%d\n", $2, $1
      next }
    limit > 0 && $1 + 0 > limit - margin {
      printf "inside\t%s is %d bytes, %d under the %d the merge gates read a script to (SCRIPT_MAX_BYTES in lib/shell-words.py), inside the %d byte margin this row keeps, about two typical changes to the merge helper. One or two more and the gates stop reading a script that runs it. Move a part of it into a file it sources, as lib/merge-when-ready-line.sh is for the merge helper, or raise SCRIPT_MAX_BYTES with a measured reason (#5394)\n", $2, $1, limit - $1, limit, margin
    }' "$1"
}

if [ -f "$HOOK_DIR/../../claude-sync" ]; then cap_root="$(cd "$HOOK_DIR/../.." && pwd -P)"; helper_rel=payload/hooks/lib/merge-when-ready.sh
else cap_root="$HOOK_DIR"; helper_rel=lib/merge-when-ready.sh; fi
cap_sizes "$cap_root" > "$WORK/cap.sizes" 2> "$WORK/cap.err"
limit="$(awk -F'\t' '$1 == "limit" { print $2 }' "$WORK/cap.sizes")"
if [ "${limit:-0}" -gt "$CAP_MARGIN" ] 2>/dev/null; then pass
else fail "control: SCRIPT_MAX_BYTES could not be read from lib/shell-words.py as the gates compute it, so the size rows below compare against nothing: $(head -c 400 "$WORK/cap.err")"; limit=0; fi
scripts="$(grep -c -v '^limit' "$WORK/cap.sizes")"
helper_size="$(awk -F'\t' -v h="$helper_rel" '$2 == h { print $1 }' "$WORK/cap.sizes")"
if [ "$scripts" -ge 20 ] && [ -n "$helper_size" ]; then pass
else fail "control: the scan of $cap_root found $scripts shell scripts, and the merge helper ($helper_rel) ${helper_size:+was}${helper_size:-was not} among them, so the size rows below judge almost nothing"; fi

cap_judge "$WORK/cap.sizes" > "$WORK/cap.found"
if [ -n "$helper_size" ] && [ "$helper_size" -le "$limit" ]; then pass
else fail "$helper_rel is ${helper_size:-missing} bytes, past the $limit the merge gates read a script to, so a copy of it is no longer read as a merge. Move a part of it into a file it sources, as lib/merge-when-ready-line.sh is."; fi
inside=0
while IFS="$(printf '\t')" read -r kind text; do
  [ "$kind" = inside ] || continue
  inside=$((inside + 1))
  fail "$text"
done < "$WORK/cap.found"
[ "$inside" -gt 0 ] || pass
over="$(grep -c '^over' "$WORK/cap.found")"
if [ "$over" -gt 0 ]; then
  echo "  NOTE: $over shell scripts are already past the limit, so the merge gates read none of them. What the gates do with those is #5394's, and this row does not judge them:"
  awk -F'\t' '$1 == "over" { printf "    %s (%d bytes)\n", $2, $3 }' "$WORK/cap.found"
fi

cap_fill() {
  { cat "$1"; head -c "$3" /dev/zero | tr '\0' '#'; } | head -c "$3" > "$2"
}
mkdir -p "$WORK/cap-control/lib"
cap_fill "$HOOK_DIR/lib/merge-when-ready.sh" "$WORK/cap-control/lib/merge-when-ready.sh" $(( limit - CAP_MARGIN / 2 ))
printf '#!/usr/bin/env bash\n' > "$WORK/cap-control.head"
cap_fill "$WORK/cap-control.head" "$WORK/cap-control/lib/at-margin" $(( limit - CAP_MARGIN ))
cap_sizes "$WORK/cap-control" > "$WORK/cap-control.sizes" 2>/dev/null
cap_judge "$WORK/cap-control.sizes" > "$WORK/cap-control.found"
if grep -q -F "lib/merge-when-ready.sh is $(( limit - CAP_MARGIN / 2 )) bytes, $(( CAP_MARGIN / 2 )) under the $limit the merge gates" "$WORK/cap-control.found" \
   && grep -q '^inside' "$WORK/cap-control.found"; then pass
else fail "control: a copy of the merge helper cut to $(( CAP_MARGIN / 2 )) bytes under the limit was not reported as inside the margin, so the size row above cannot fail: [$(head -c 400 "$WORK/cap-control.found")]"; fi
if grep -q -F "$(printf '%s\tlib/at-margin' "$(( limit - CAP_MARGIN ))")" "$WORK/cap-control.sizes" \
   && ! grep -q 'at-margin' "$WORK/cap-control.found"; then pass
else fail "control: a script named by its #! line alone, exactly the margin under the limit, was not scanned or was reported as inside it, so the row reads the margin's edge or a script's name wrongly: [$(head -c 400 "$WORK/cap-control.found")]"; fi
for part in merge-when-ready-line.sh reuse-outcome.sh; do
  if [ -f "$WORK/lib/$part" ]; then pass
  else fail "the merge helper does not source lib/$part, which holds a part of it"; fi
done

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
