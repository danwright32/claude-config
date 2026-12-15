#!/usr/bin/env bash
#
# test-merge-target.sh: lib/merge-target.sh, the four things a merge gate has to
# work out before it can say anything about a pull request.
#
# These used to live inside block-red-merge.sh and were covered only through it.
# They moved out when require-changelog-tag.sh needed the same answers, and
# shared code reached only through its callers is code whose contract nobody
# states: each caller's suite proves the parts that caller happens to use, and
# the parts neither uses are exercised by nothing while both suites read green.
#
# So these are direct. The two gates' own suites still cover the integration.
#
# The merge command is assembled from $MERGE rather than written out, because
# writing it literally makes this file trip the block-red-merge hook on the way
# in, the same way a test naming a banned character trips the style hook.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679), handed to the stand ins this suite writes as FAKE_HANG_S, since they run as
# processes of their own.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The one pipe here (a pipe named as a document) is made by lib/fifo-gate.sh, which holds it open
# until the same ceiling.
. "$HOOK_DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/fifo-gate.sh could not be read, so this suite's pipe would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
# The record of refused sign ins (claude-config#1626) is this suite's own, so the refusals it fakes
# are never counted as this Mac's.
SIGNIN_WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-signin.XXXXXX")"
export MT_SIGNIN_LEDGER_DIR="$SIGNIN_WORK/ledger"
trap 'rm -rf "$SIGNIN_WORK"' EXIT
# shellcheck source=lib/merge-target.sh
. "$HOOK_DIR/lib/merge-target.sh"

MERGE="gh pr me""rge"
passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
eq() {  # $1 = got, $2 = want, $3 = what
  if [ "$1" = "$2" ]; then pass; else fail "$3: wanted [$2], got [$1]"; fi
}

echo "merge-target: is this a merge"

if mt_is_pr_merge "$MERGE 7 --squash"; then pass; else fail "a plain merge was not recognised"; fi
if mt_is_pr_merge "cd /tmp && $MERGE 7"; then pass; else fail "a merge behind a cd was not recognised"; fi
if mt_is_pr_merge "gh pr view 7"; then fail "gh pr view was read as a merge"; else pass; fi
if mt_is_pr_merge ""; then fail "an empty command was read as a merge"; else pass; fi

# A merge FOLLOWED by other commands is still a merge. The matcher piped the segment heads into
# `grep -q`, which leaves on the first match, so the writer still holding the later segments died of
# SIGPIPE and, under the pipefail every gate runs with, the whole answer became "not a merge" and
# both gates stepped aside (L183). Found 2026-09-17 while testing #382: `<merge> && echo merged` was
# let through by block-red-merge.sh on most runs. Many trailing segments make the writer reliably
# still busy when the reader leaves, so this fails every time rather than some of the time.
trailing=""
for _ in $(seq 1 400); do trailing="$trailing && echo x"; done
if mt_is_pr_merge "$MERGE 7 --squash$trailing"; then pass; else
  fail "a merge followed by other commands was not recognised, so every gate stepped aside"
fi
if mt_is_pr_merge "$MERGE 7 --squash && echo merged"; then pass; else
  fail "a merge followed by one echo was not recognised"
fi

echo "merge-target: a command, not its payload (claude-config#349)"

# The matcher used to test the whole command string for the phrase, with no command
# position check at all, so a command that merely CONTAINED it in its payload tripped
# a PreToolUse DENY. Hit twice on 2026-09-10, both times writing an issue body about
# merging: the whole command was refused, the heredoc never ran, and the failure
# surfaced one step later as a missing file rather than as the block that caused it.
#
# The correct matcher already existed in pr-merge-quiz.sh, a NON blocking hook, while
# the blocking gates shared the wrong one. That is the wrong way round: a false
# positive costs most where it denies.

# Command position, in every shape a real merge arrives in.
if mt_is_pr_merge "GH_TOKEN=abc $MERGE 42"; then pass; else fail "leading env assignments hid the merge"; fi
if mt_is_pr_merge "git fetch origin && $MERGE 42 --squash"; then pass; else fail "a merge in the second segment was missed"; fi
if mt_is_pr_merge "git fetch origin ; $MERGE 42"; then pass; else fail "a merge after a semicolon was missed"; fi
if mt_is_pr_merge "/opt/homebrew/bin/${MERGE} 42"; then pass; else fail "gh called by absolute path was missed"; fi

# Payload position. Each of these is a command that TALKS about merging and merges nothing.
if mt_is_pr_merge "echo \"$MERGE 42\""; then fail "an echo of the phrase was read as a merge"; else pass; fi
if mt_is_pr_merge "gh issue comment 5 --body \"then run $MERGE\""; then
  fail "an issue comment naming the phrase was read as a merge"; else pass; fi
if mt_is_pr_merge "grep -r \"$MERGE\" ."; then fail "a grep for the phrase was read as a merge"; else pass; fi
if mt_is_pr_merge "gh pr view 42 --json state"; then fail "gh pr view was read as a merge"; else pass; fi

# The incident itself: a heredoc writing prose about merging. Its body carries a
# semicolon, which is what a segment splitter cuts on, so the body has to be removed
# BEFORE the split rather than merely split carefully. Without the strip, the line
# after the semicolon starts a segment of its own.
heredoc_body="cat > docs/merge-notes.md <<'EOF'
The gate resolves the number; then $MERGE 7 --squash is what runs
EOF"
if mt_is_pr_merge "$heredoc_body"; then fail "a heredoc body mentioning the phrase was read as a merge"; else pass; fi

# A herestring is not a heredoc, and neither is an arithmetic shift. Stripping must not
# eat the rest of a command because it saw two angle brackets.
if mt_is_pr_merge "grep -q x <<< \"$MERGE\""; then fail "a herestring payload was read as a merge"; else pass; fi
if mt_is_pr_merge "echo \$((1 << 3)) && $MERGE 42"; then pass; else fail "an arithmetic shift swallowed the rest of the command"; fi

echo "merge-target: merges that do not say gh (claude-config#349)"

# A repo's own wrapper merges INTERNALLY, in a subprocess no hook can see. The quiz has
# to fire on it or it is silently dodged by using the project's recommended command.
#
# The BLOCKING gates deliberately must NOT: block-red-merge.sh tells somebody to run the
# wrapper, so firing on the wrapper would refuse the exact command it just recommended,
# and a refusal that can only be cleared by the thing it forbids is a deadlock (L109).
# So the two questions are two predicates over one tokeniser, not one predicate.
for w in "scripts/merge-when-green.sh 42" "./scripts/merge-when-green.sh 42" \
         "merge-when-green.sh 42" "bash .github/scripts/merge-pr.sh 680" "npm run merge -- 680"; do
  if mt_runs_merge "$w"; then pass; else fail "a merge wrapper was not read as a merge: $w"; fi
  if mt_is_pr_merge "$w"; then fail "a merge wrapper was read as a direct merge: $w"; else pass; fi
done

# PET merges through its own commit pinned tool, run under a python interpreter, and
# that route was recognised by NOTHING: not the quiz, so it never fired in PET, and not
# the changelog gate, which block-red-merge makes the only route there by refusing the
# direct command (claude-config#351).
for w in "venv/bin/python tools/wait_for_checks.py 7 --merge" \
         "python3 tools/wait_for_checks.py 7 --merge" \
         ".venv/bin/python tools/wait_for_checks.py 7 --merge"; do
  if mt_runs_merge "$w"; then pass; else fail "PET's pinned tool was not read as a merge: $w"; fi
  if mt_is_pr_merge "$w"; then fail "PET's pinned tool was read as a direct merge: $w"; else pass; fi
done

# The interpreter held in a SHELL VARIABLE (claude-config#584). PostRoll resolves its python
# into $PY and runs `$PY tools/wait_for_checks.py N --merge`; the first token was then `$PY`,
# no known interpreter, and #1416, #1418 and #1421 merged before their lessons reviews finished.
# A variable in command position is read as an interpreter, whichever way it is spelled.
for w in 'PY=$(. ./venv-python.sh; printf %s "$POSTROLL_PYTHON"); $PY tools/wait_for_checks.py 1421 --merge' \
         '$PY tools/wait_for_checks.py 7 --merge' \
         '${PY} tools/wait_for_checks.py 7 --merge' \
         '"$PY" tools/wait_for_checks.py 7 --merge' \
         '"${POSTROLL_PYTHON}" tools/wait_for_checks.py 7 --merge' \
         '$SHELL scripts/merge-when-green.sh 7'; do
  if mt_runs_merge "$w"; then pass; else fail "a merge run by an interpreter in a variable was not read as a merge: $w"; fi
done
eq "$(mt_pr_number 'PY=$(. ./venv-python.sh; printf %s "$POSTROLL_PYTHON"); $PY tools/wait_for_checks.py 1421 --merge')" \
  "1421" "the variable spelling names its pull request"
# A leading assignment whose value holds a space, a command substitution or a quoted string, is ONE
# word to the shell. Cut at its first space, `GH_TOKEN=$(gh auth token -u x) gh pr merge 7` left
# `auth token -u x) gh pr merge 7`, which merges nothing by its first word, so every merge gate
# stood down on the form a session uses to merge as one of Dan's accounts (found by the lessons
# review of #795).
for w in 'GH_TOKEN=$(gh auth token -u danwright32) gh pr merge 7 --squash' \
         'MSG="two words" gh pr merge 7 --squash' \
         "NOTE='a b c' gh pr merge 7" \
         'A=1 GH_TOKEN=$(gh auth token -u x) B="c d" gh pr merge 7' \
         'MSG="a \" b" gh pr merge 7' \
         'A=a\ b gh pr merge 7' \
         'GH_TOKEN=`gh auth token -u x` gh pr merge 7' \
         'X=${Y:-a b} gh pr merge 7'; do
  if mt_runs_merge "$w"; then pass; else fail "a merge after an assignment holding a space was not read as a merge: $w"; fi
done
mt_split_assignments 'PR_REVIEW_READ="ab12" GH_TOKEN=$(gh auth token -u x) gh pr merge 7'
eq "$MT_REST" "gh pr merge 7" "the command after assignments holding spaces"
eq "${MT_ASSIGNS%%$'\n'*}" "PR_REVIEW_READ=ab12" "an assignment's value with its quotes removed"
mt_split_assignments 'GH_TOKEN=`gh auth token -u x` X=${Y:-a b} gh pr merge 7'
eq "$MT_ASSIGNS" 'GH_TOKEN=`gh auth token -u x`'$'\n''X=${Y:-a b}'$'\n' "backtick and brace values kept as the shell sees them"
eq "$MT_REST" 'gh pr merge 7' "the merge after them"
# Nesting the shell allows: a substitution inside double quotes holding its own quotes and a
# space, and quotes inside a substitution inside quotes (lessons review of #795).
for w in 'X="$(a "b c")" gh pr merge 7' \
         'X="${Y:-"a b"}" gh pr merge 7' \
         "X=\"\$(printf '%s' 'p q')\" gh pr merge 7"; do
  if mt_runs_merge "$w"; then pass; else fail "a merge after a nested quoted assignment was not read as a merge: $w"; fi
done
mt_split_assignments 'X="$(a "b c")" gh pr merge 7'
eq "$MT_ASSIGNS" 'X=$(a "b c")'$'\n' "a nested value kept as the shell sees it, outer quotes removed"
eq "$MT_REST" 'gh pr merge 7' "and the merge after it"
# A separator INSIDE a substitution or quotes does not end the command (lessons review of #795):
# cut there, `GH_TOKEN=$(gh auth token -u x; true) gh pr merge 7` was two halves, neither a merge.
for w in 'GH_TOKEN=$(gh auth token -u x; true) gh pr merge 7' \
         'GH_TOKEN=$(gh auth token -u x || echo y) gh pr merge 7' \
         'MSG="a; b && c" gh pr merge 7'; do
  if mt_runs_merge "$w"; then pass; else fail "a merge after an assignment holding a separator was not read as a merge: $w"; fi
done
eq "$(mt_pr_number 'GH_TOKEN=$(gh auth token -u x; true) gh pr merge 7')" "7" "and it names its pull request"
# Parentheses that are not a substitution never hold the cut open: arithmetic, a stray or quoted
# bracket, a subshell inside a substitution, and a case pattern all leave the merge after && seen.
for w in 'echo $((1+2)) && gh pr merge 7' 'echo ) && gh pr merge 7' 'echo "(" && gh pr merge 7' \
         'x=$( (cd a; ls) ) && gh pr merge 7' 'case a in a) true ;; esac && gh pr merge 7' \
         "echo don't; gh pr merge 7" 'echo "unclosed && gh pr merge 7'; do
  if mt_runs_merge "$w"; then pass; else fail "a merge after a parenthesis that is not a substitution was not seen: $w"; fi
done
if mt_runs_merge 'echo "done; gh pr merge 7"'; then fail "a merge quoted after a separator inside an echo was read as a merge"; else pass; fi
# lib/shell-words.py, the reader behind the two functions above, directly: the reading both libraries
# share (#1040), the assignment split, and a refusal by exit code for anything else, so a typo in a
# caller is a failure, not an empty answer.
SW="$HOOK_DIR/lib/shell-words.py"
sw_texts() { python3 "$SW" read | tr '\036' '\n' | awk -F '\034' 'NF { print $2 }'; }
eq "$(printf '%s' 'a; b && c || d' | sw_texts)" "a"$'\n'" b "$'\n'" c "$'\n'" d" "shell-words cuts at each separator outside quotes"
eq "$(printf '%s' 'echo "a; b" && c' | sw_texts)" 'echo "a; b" '$'\n'' c' "and not inside them"
eq "$(printf '%s' 'A="x y" B=$(p q) cmd arg' | python3 "$SW" split)" "A=x y"$'\n'"B=\$(p q)"$'\n'$'\x1f'$'\n'"cmd arg" "shell-words splits leading assignments from the command"
printf 'x' | python3 "$SW" nonsense >/dev/null 2>&1; eq "$?" "64" "shell-words refuses an unknown mode"
# The readers that tell a setting from a word by its shape read NAME+=value as one, as the split
# above does (claude-config#4873): the cd behind it, the words a caller split written back with the
# settings they give, and env's settings in front of its -S. A word that only resembles one is none.
sw_plus="$(python3 -B -c '
import importlib.util, sys
s = importlib.util.spec_from_file_location("sw", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.cd_target("NOTE+=x cd /w"), m.cd_target("NOTE=x cd /w"), m.cd_target("1NOTE+=x cd /w"))
words = ["NOTE+=a b", "gh", "pr", "merge", "7"]
print(m.rejoin(words), m.command_settings(words), m.rejoin(["1NOTE+=a b", "gh"]))
print(m._env_split_string(["env", "NOTE+=x", "-S", "gh pr merge 7"]), m._env_split_string(["env", "note", "-S", "gh pr merge 7"]))' "$SW" 2>&1)"
eq "$sw_plus" "/w /w None"$'\n'"NOTE+='a b' gh pr merge 7 ['NOTE+=a b'] '1NOTE+=a b' gh"$'\n'"('env -S', 'gh pr merge 7', '') None" "#4873 shell-words reads NAME+=value as a setting in front of a cd, in words written back and in front of env -S"
# A reader that CRASHES must fall back to the plain reading, never answer "no merge" (L42, L490).
BROKEN_SW="$(mktemp "${TMPDIR:-/tmp}/broken-sw.XXXXXX")"
printf 'import sys\nsys.exit(3)\n' > "$BROKEN_SW"
# Both readers: the assignment split (MT_SHELL_WORDS) and the command reading the push library owns
# (PS_SHELL_WORDS, #1040). A reader that exits 3, the code that means "crude records follow", with no
# records at all must not read as a command running nothing.
saved_sw="$MT_SHELL_WORDS"; saved_ps="$PS_SHELL_WORDS"; MT_SHELL_WORDS="$BROKEN_SW"; PS_SHELL_WORDS="$BROKEN_SW"
if mt_runs_merge 'GH_TOKEN=x gh pr merge 7'; then pass; else fail "a crashed reader hid a merge after an assignment"; fi
if mt_runs_merge 'echo a; gh pr merge 7'; then pass; else fail "a crashed reader hid a merge after a separator"; fi
if ps_is_git_push 'echo a; git push'; then pass; else fail "a crashed reader hid a push after a separator"; fi
MT_SHELL_WORDS="$saved_sw"; PS_SHELL_WORDS="$saved_ps"; rm -f "$BROKEN_SW"
# rtk in front is the same merge, and its number and repository are read (lessons review of #795).
eq "$(mt_pr_number 'rtk gh pr merge 7 --repo a/b')" "7" "an rtk merge names its pull request"
eq "$(mt_repo_flag 'rtk gh pr merge 7 --repo a/b')" "a/b" "and its repository"
# The shell reading runs on every command that mentions a merge, so its cost must not grow faster
# than the text: the bash scan it replaced grew with the SQUARE of it, 13 s at 13 KB and 52 s at
# 26 KB (measured 2026-10-05), past every hook's timeout. Judged against a yardstick from this
# same run, never a fixed number of seconds (L224): doubling the text may at most roughly double
# the time, and the slack covers python's start up, which dominates both readings when linear.
now_s(){ python3 -c 'import time; print("%.3f" % time.time())'; }
half="$(python3 -c 'q = chr(92) + chr(34); print(("we should merge the " + q + "branch" + q + " after review; ") * 300)')"
big="$half$half"
[ "${#big}" -gt 25000 ] && pass || fail "the 26 KB fixture was not built (${#big} bytes)"
t0="$(now_s)"
mt_runs_merge "gh issue comment 5 --body \"$half\"" && fail "an issue body about a merge was read as a merge" || pass
t1="$(now_s)"
mt_runs_merge "gh issue comment 5 --body \"$big\"" && fail "an issue body about a merge was read as a merge" || pass
t2="$(now_s)"
if python3 -c 'import sys; a, b, c = map(float, sys.argv[1:]); sys.exit(0 if (c - b) <= 3 * (b - a) + 1.0 else 1)' "$t0" "$t1" "$t2"; then pass
else fail "reading grows faster than the text: 13 KB took $(python3 -c "print(round($t1 - $t0, 2))") s, 26 KB took $(python3 -c "print(round($t2 - $t1, 2))") s"; fi
mt_split_assignments 'echo "GH_TOKEN=x gh pr merge 7"'
eq "$MT_REST" 'echo "GH_TOKEN=x gh pr merge 7"' "a command with no leading assignment is left whole"
# The variable spelling still needs the flag: without --merge it only waits.
if mt_runs_merge '$PY tools/wait_for_checks.py 7'; then
  fail "the tool merely waiting for checks, run by a variable, was read as a merge"
else pass; fi
# And a variable naming something that is not a merge tool is not a merge.
if mt_runs_merge '$PY tools/merge_report.py 7 --merge'; then
  fail "an unrelated script run by a variable was read as a merge"
else pass; fi

# Without --merge the same tool only WAITS for the checks and merges nothing, so firing
# on it would quiz and gate every look at a pull request. The flag is the whole
# difference, which is why the segment is read rather than only its leading tokens.
if mt_runs_merge "venv/bin/python tools/wait_for_checks.py 7"; then
  fail "the tool merely waiting for checks was read as a merge"
else pass; fi
# And a mention of it is still only a mention.
if mt_runs_merge "echo \"run venv/bin/python tools/wait_for_checks.py 7 --merge\""; then
  fail "a mention of PET's tool was read as a merge"
else pass; fi

# Exactly `merge`, so the readiness check that merges nothing does not count.
if mt_runs_merge "npm run merge-ready -- 680"; then fail "the readiness check was read as a merge"; else pass; fi
if mt_runs_merge "echo \"use npm run merge -- 680\""; then fail "a mention of the npm script was read as a merge"; else pass; fi
if mt_runs_merge "ls merge-when-green.sh"; then fail "a wrapper named as an argument was read as a merge"; else pass; fi

# A direct merge is a merge under both questions.
if mt_runs_merge "$MERGE 42"; then pass; else fail "a direct merge was not read as a merge"; fi
if mt_runs_merge "echo \"$MERGE 42\""; then fail "an echo of the phrase was read as a merge"; else pass; fi
if mt_runs_merge ""; then fail "an empty command was read as a merge"; else pass; fi

echo "merge-target: the one declaration of a repo's own merge tool (claude-config#352)"

# The tools were named in TWO places that had to agree by hand: this library decided which
# commands count as a merge, block-red-merge.sh decided which repos must merge through
# their own tool, and the two lists overlapped without being identical. That is the exact
# shape of claude-config#351, where a tool sat in one list and not the other and a gate
# enforced nothing in the repo it was built for. One declaration, read by both (L41).

tools_root=$(mktemp -d)
mkdir -p "$tools_root/pet/tools" "$tools_root/onboarding/.github/scripts" \
         "$tools_root/green/scripts" "$tools_root/plain" "$tools_root/both/tools" \
         "$tools_root/both/.github/scripts"
: > "$tools_root/pet/tools/wait_for_checks.py"
: > "$tools_root/onboarding/.github/scripts/merge-pr.sh"
: > "$tools_root/green/scripts/merge-when-green.sh"
: > "$tools_root/both/tools/wait_for_checks.py"
: > "$tools_root/both/.github/scripts/merge-pr.sh"

eq "$(mt_pinned_tool "$tools_root/pet")" "tools/wait_for_checks.py" "PET's tool is found by its path"
eq "$(mt_pinned_tool "$tools_root/onboarding")" ".github/scripts/merge-pr.sh" "the shell tool is found by its path"
eq "$(mt_pinned_tool "$tools_root/plain")" "" "a repo with no tool has none"
# Order is preserved from the branch this replaced: where both exist, the python tool wins.
eq "$(mt_pinned_tool "$tools_root/both")" "tools/wait_for_checks.py" "the first declared tool wins"

# merge-when-green.sh is a merge ROUTE without being a PINNED tool. The quiz has to fire on
# it, and block-red-merge must NOT insist on it, because it makes no commit pin promise.
# One declaration carrying both facts is the whole point: two lists is what let them drift.
eq "$(mt_pinned_tool "$tools_root/green")" "" "a wrapper that is not commit pinned is not insisted on"
if mt_runs_merge "./scripts/merge-when-green.sh 42"; then pass; else
  fail "the unpinned wrapper stopped counting as a merge"; fi

# The invocation the refusal tells somebody to run has to be RUNNABLE, so it carries the
# pull request number. A remedy nobody can run is a refusal nothing can clear (L109, L406).
eq "$(mt_pinned_how "$tools_root/pet" 7)" "venv/bin/python tools/wait_for_checks.py 7 --merge" \
  "PET's tool is quoted with its number"
eq "$(mt_pinned_how "$tools_root/onboarding" 680)" "npm run merge -- 680" \
  "the npm route is quoted with its number"
# With no number known, a placeholder rather than an empty slot, so the sentence still reads.
eq "$(mt_pinned_how "$tools_root/pet" "")" "venv/bin/python tools/wait_for_checks.py <pr> --merge" \
  "an unknown number is a visible placeholder"

# Every declared tool must be a route the matcher recognises, or the declaration says one
# thing and the matcher another, which is the drift this replaced (L58, L263). Derived from
# the declaration rather than listed again here, so a tool added later is covered by this
# check without anybody remembering to extend it. Read into a variable first, never through process
# substitution, whose child bash 3.2 never waits for and whose exit can cut short what this suite
# prints next (L1035, #1989).
decl_paths="$(mt_declared_tool_paths)"
while IFS= read -r decl_path; do
  [ -n "$decl_path" ] || continue
  if mt_runs_merge "$(mt_pinned_how_for "$decl_path" 7)"; then pass; else
    fail "a declared tool is not recognised as a merge: $decl_path"; fi
done <<DECL_PATHS
$decl_paths
DECL_PATHS
# And the declaration is not empty, because a loop over nothing passes every assertion in it
# at once (L98).
if [ "$(mt_declared_tool_paths | grep -c .)" -ge 3 ]; then pass; else
  fail "the tool declaration came back with fewer than the three known tools"; fi

rm -rf "$tools_root"

echo "merge-target: which pull request"

eq "$(mt_pr_number "$MERGE 7 --squash")" "7" "number before the flags"
eq "$(mt_pr_number "$MERGE --squash --delete-branch 1186")" "1186" "number after the flags"
eq "$(mt_pr_number "cd /tmp/x && $MERGE 42 --squash")" "42" "number behind a cd"
# No number means gh resolves it from the current branch, which is what the
# merge itself would do. Empty is the correct answer, not a failure.
eq "$(mt_pr_number "$MERGE --squash")" "" "no number named"

# The same command-versus-payload distinction, because the number reader scanned the
# whole string too: a heredoc naming a different pull request would be read in
# preference to the one actually being merged, and afterwards the gate's verdict about
# the wrong pull request is indistinguishable from one about the right one (L70).
pr_note="cat > docs/merge-notes.md <<'EOF'
one day this will run $MERGE 999 --squash
EOF
$MERGE 7 --squash"
eq "$(mt_pr_number "$pr_note")" "7" "the number comes from the command, not from a heredoc"

# A wrapper takes the pull request number as its first positional argument, and reading
# it is better than inferring one from the current branch: after a merge the branch is
# the thing most likely to have moved (claude-config#351).
eq "$(mt_pr_number "venv/bin/python tools/wait_for_checks.py 7 --merge")" "7" "PET's tool names its number"
eq "$(mt_pr_number "npm run merge -- 680")" "680" "the npm route names its number"
eq "$(mt_pr_number "bash .github/scripts/merge-pr.sh 680")" "680" "the shell wrapper names its number"
eq "$(mt_pr_number "./scripts/merge-when-green.sh 42")" "42" "the green wrapper names its number"
# A flag's own value is not a positional argument, so it is not the pull request.
eq "$(mt_pr_number "./scripts/merge-when-green.sh --timeout 900 42")" "42" "a flag value is not read as the number"
# No number named at all stays empty, so gh resolves it from the branch, which is what
# the merge itself would do. Empty is the correct answer here, not a failure.
eq "$(mt_pr_number "./scripts/merge-when-green.sh")" "" "a wrapper naming no number answers empty"
# The direct form still wins where both could be read.
eq "$(mt_pr_number "$MERGE 7 --squash")" "7" "the direct command still names its own number"

echo "merge-target: which directory the merge runs in"

root=$(mktemp -d)
mkdir -p "$root/plain/.git" "$root/parent/pet/.git" "$root/deep/a/b"
mkdir -p "$root/deep/.git"

# The session cwd is itself a repo.
eq "$(mt_repo_dir "$MERGE 7" "$root/plain")" "$root/plain" "cwd is the repo"

# The PET case: the session sits one level ABOVE the checkout. This is the one
# that produced a false block on a green pull request the first time the gate
# ran, because gh could not resolve the pull request from there at all.
eq "$(mt_repo_dir "$MERGE 7" "$root/parent")" "$root/parent/pet" "repo one level down"

# Deep inside a checkout: walk up.
eq "$(mt_repo_dir "$MERGE 7" "$root/deep/a/b")" "$root/deep" "repo above the cwd"

# An explicit cd at the head of the command wins over the session cwd, because
# that is where the merge itself will actually run.
eq "$(mt_repo_dir "cd $root/plain && $MERGE 7" "$root/parent")" "$root/plain" "explicit cd wins"
eq "$(mt_repo_dir "cd \"$root/plain\" && $MERGE 7" "$root/parent")" "$root/plain" "quoted cd wins"

# A cd to somewhere that does not exist is not a target. Following it would put
# the gate in the wrong place and it would answer about the wrong repo.
eq "$(mt_repo_dir "cd $root/nope && $MERGE 7" "$root/plain")" "$root/plain" "cd to a missing directory is ignored"

# A cd that does not LEAD the command still decides where the merge runs (claude-config#463). The
# gate used to honour only a leading cd, so a merge written after an assignment was judged in the
# session's own folder, found no such pull request there, and was refused. The cd is read by the
# push library's reader (ps_cd_target), not a second parser here (L613).
eq "$(mt_repo_dir "H=\$(gh pr view 7 --json url) ; cd $root/plain && $MERGE 7" "$root/parent")" "$root/plain" "a cd after an assignment wins"
eq "$(mt_repo_dir "(cd $root/plain && $MERGE 7)" "$root/parent")" "$root/plain" "a cd inside a subshell wins"
# A relative cd is relative to the session's directory, which is where the command runs, not to
# wherever the hook process happens to be standing.
eq "$(cd / && mt_repo_dir "cd ../plain && $MERGE 7" "$root/deep")" "$root/deep/../plain" "a relative cd resolves against the session cwd"
# Words inside a quoted string are not a cd.
eq "$(mt_repo_dir "echo \"cd $root/plain\" && $MERGE 7" "$root/deep/a/b")" "$root/deep" "a quoted cd is not a cd"
# The cd that decides is the last one before the MERGE, on any line, in the merge's own shell
# (claude-config#1017): a merge hook reads the command as typed, newlines and all, and the reader
# saw a cd on the first line only.
eq "$(mt_repo_dir $'echo checking\ncd '"$root/plain"$'\n'"$MERGE 7" "$root/deep/a/b")" "$root/plain" "a cd on a later line decides"
eq "$(mt_repo_dir $'cat > /dev/null <<\'EOF\'\nit\'s a note\nEOF\ncd '"$root/plain && $MERGE 7" "$root/deep/a/b")" "$root/plain" "a cd after a heredoc with an apostrophe decides"
eq "$(mt_repo_dir "cd $root/deep && git status; cd $root/plain && $MERGE 7" "$root/parent")" "$root/plain" "of two cds the last before the merge decides"
eq "$(mt_repo_dir "cd $root/plain && $MERGE 7 && cd $root/deep" "$root/parent")" "$root/plain" "a cd after the merge does not decide"
eq "$(mt_repo_dir "(cd $root/deep && git status); $MERGE 7" "$root/plain")" "$root/plain" "a cd in a subshell closed before the merge does not decide"
# A cd behind a setting moves the shell all the same, written NAME=value or NAME+=value: the shell
# runs the cd itself, with the setting in force for it alone (claude-config#4873).
eq "$(mt_repo_dir "NOTE=x cd $root/plain && $MERGE 7" "$root/parent")" "$root/plain" "a cd behind a setting written NAME=value decides"
eq "$(mt_repo_dir "NOTE+=x cd $root/plain && $MERGE 7" "$root/parent")" "$root/plain" "#4873 a cd behind a setting written NAME+=value decides"
eq "$(mt_repo_dir "NOTE+=x NOTE=y builtin cd $root/plain && $MERGE 7" "$root/parent")" "$root/plain" "#4873 a cd behind both spellings of a setting and builtin decides"
# Still: a first word that is no setting names a command, and the cd after it is a word of that command.
eq "$(mt_repo_dir "1NOTE+=x cd $root/plain && $MERGE 7" "$root/parent")" "$root/parent/pet" "#4873 a cd after a word that is no setting does not decide"

echo "merge-target: a command merging more than one pull request (#1062)"

# Every merge gate judges one pull request per command, the first, so the second merge in
# `cd A && gh pr merge 1; cd B && gh pr merge 2` landed unjudged. mt_merge_span_why says when a
# command's merges are aimed at more than one target, in the sentence every gate refuses with.
span() {  # $1 = command, $2 = session cwd, $3 = what
  local why
  if why="$(mt_merge_span_why "$1" "$2")" && [[ "$why" == *"more than one pull request"* ]]; then pass
  else fail "$3 (said [$why])"; fi
}
nospan() {  # $1 = command, $2 = session cwd, $3 = what
  local why
  if why="$(mt_merge_span_why "$1" "$2")"; then fail "$3 (said [$why])"
  else pass; fi
}
span "cd $root/plain && $MERGE 7; cd $root/deep && $MERGE 8" "$root/parent" "two merges in two repositories"
span "cd $root/plain && $MERGE 7 && (cd $root/deep && $MERGE 7)" "$root/parent" "the same number in two repositories is two pull requests"
span "$MERGE 7 --repo acme/one; $MERGE 7 --repo acme/two" "$root/plain" "two repositories named with --repo"
span "$MERGE 7 --squash; $MERGE 8 --squash" "$root/plain" "two pull requests in one repository"
span "cd $root/plain && ./scripts/merge-when-green.sh 7; cd $root/deep && $MERGE 8" "$root/parent" "a repo's own merge tool beside a direct merge elsewhere"
why="$(mt_merge_span_why "cd $root/plain && $MERGE 7; cd $root/deep && $MERGE 8" "$root/parent")"
if [[ "$why" == *"#7 in $root/plain"* && "$why" == *"#8 in $root/deep"* ]]; then pass
else fail "the sentence names each pull request and where (said [$why])"; fi
eq "$(mt_merge_targets "$MERGE 7 --repo acme/one; $MERGE 8 --repo acme/two; $MERGE 7 --repo acme/one --admin" "$root/plain")" \
  "acme/one"$'\t'"acme/one"$'\t'"7"$'\n'"acme/two"$'\t'"acme/two"$'\t'"8" \
  "mt_merge_targets names each distinct target's repository once, for a gate that applies to some"
eq "$(mt_merge_targets "$MERGE 7" "$root/plain")" "" "mt_merge_targets of one merge is nothing to compare"
# One pull request named two ways, by --repo and by the checkout it runs in, is ONE target: told
# apart by the repository GitHub names, not by how the command spelled it (lessons review of #1072).
gitrepo="$root/widget-checkout"
git init -q "$gitrepo" && git -C "$gitrepo" remote add origin https://github.com/acme/widget.git
nospan "$MERGE 7 --repo acme/widget; cd $gitrepo && $MERGE 7" "$root/plain" \
  "control: one pull request named by --repo and by a checkout of its repository is one target"
span "$MERGE 7 --repo acme/widget; cd $gitrepo && $MERGE 8" "$root/plain" \
  "and a different number in that checkout is a second pull request"
# With nothing to read the command (no lib/shell-words.py beside the library), the targets cannot be
# told, so a command whose plain cut shows two merges is refused by name rather than read as one
# merge (lessons review of #1072, L490): the wrapper route has no other reader check in front of it.
LONE_MT="$root/lone-mt"
python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$LONE_MT" merge-target.sh >/dev/null \
  || fail "#2204 merge-target.sh could not be installed with what it sources"
# Driven by a script written beside the copy and run as a process of its own, which sources the
# copy from its own directory. Sourcing the copy from here names a path made at run time, which the
# Slack drafts gate cannot work out (claude-config#2538).
printf '%s\n' '. "${BASH_SOURCE[0]%/*}/merge-target.sh"' 'mt_merge_span_why "$1" "$2"' > "$LONE_MT/drive-lone.sh"
lone_why="$(bash "$LONE_MT/drive-lone.sh" \
  "cd $root/plain && ./scripts/merge-when-green.sh 7; cd $root/deep && ./scripts/merge-when-green.sh 8" "$root/parent")"; rc=$?
if [ "$rc" -eq 0 ] && [[ "$lone_why" == *"shell-words.py"* ]]; then pass
else fail "with no reader, two wrapper merges are refused by name, not read as one (rc=$rc said [$lone_why])"; fi
lone_why="$(bash "$LONE_MT/drive-lone.sh" \
  "cd $root/plain && ./scripts/merge-when-green.sh 7" "$root/parent")"; rc=$?
if [ "$rc" -ne 0 ]; then pass; else fail "control: with no reader, one wrapper merge is not refused (said [$lone_why])"; fi
# A merge whose pull request number cannot be read is its own target, never folded into another merge
# of the same repository (merge time lessons review of #1072): two wrapper merges naming no number,
# or none readable, are two merges nobody can show are the same.
span "./scripts/merge-when-green.sh 7; ./scripts/merge-when-green.sh 8" "$root/plain" \
  "two merges through a repo's merge tool in one repository, numbers 7 and 8"
span "./scripts/merge-when-green.sh; ./scripts/merge-when-green.sh --timeout 900" "$root/plain" \
  "two merges through a repo's merge tool naming no number are two targets"
span "$MERGE --squash; ./scripts/merge-when-green.sh" "$root/plain" \
  "a direct merge and a merge tool, neither naming a number, are two targets"
nospan "./scripts/merge-when-green.sh 7 || ./scripts/merge-when-green.sh 7" "$root/plain" \
  "control: the merge tool repeated for the same readable number is one target"
nospan "cd $root/plain && $MERGE 7" "$root/parent" "control: one merge is one target"
nospan "$MERGE 7 --squash || $MERGE 7 --squash --admin" "$root/plain" "control: the same pull request twice is one target"
nospan "cd $root/plain && $MERGE 7; cd $root/plain && $MERGE 7 --admin" "$root/parent" "control: the same pull request from the same directory twice is one target"
nospan "echo \"cd $root/deep && $MERGE 8\"; $MERGE 7" "$root/plain" "control: a merge quoted in an echo is not a second merge"

echo "merge-target: the repository a merge names with --repo (#463)"

# gh takes the repository from --repo or -R before anything about the directory, so a gate that
# asks gh about the directory instead is asking about a different repository whenever the two
# differ (claude-config#463, measured merging danwright32/backstage#26 from an Ovation session).
eq "$(mt_repo_flag "$MERGE 26 --repo danwright32/backstage --squash")" "danwright32/backstage" "--repo x/y"
eq "$(mt_repo_flag "$MERGE 26 --repo=danwright32/backstage --squash")" "danwright32/backstage" "--repo=x/y"
eq "$(mt_repo_flag "$MERGE 26 -R danwright32/backstage")" "danwright32/backstage" "-R x/y"
eq "$(mt_repo_flag "$MERGE 26 -Rdanwright32/backstage")" "danwright32/backstage" "-Rx/y"
eq "$(mt_repo_flag "$MERGE 26 --repo \"danwright32/backstage\"")" "danwright32/backstage" "a quoted value"
# The forms gh also accepts for the same repository are one repository, not three.
eq "$(mt_repo_flag "$MERGE 26 --repo github.com/danwright32/backstage")" "danwright32/backstage" "a host prefix"
eq "$(mt_repo_flag "$MERGE 26 --repo https://github.com/danwright32/backstage.git")" "danwright32/backstage" "a URL"
# Only the MERGE's own flag counts: a --repo on an earlier gh pr view is about that view.
eq "$(mt_repo_flag "H=\$(gh pr view 26 --repo someone/else) ; $MERGE 26 --squash")" "" "another command's --repo is not the merge's"
eq "$(mt_repo_flag "gh pr view 26 --repo someone/else && $MERGE 26 -R danwright32/backstage")" "danwright32/backstage" "the merge's own -R after another command's --repo"
# And none at all is empty, so the caller falls back to the directory.
eq "$(mt_repo_flag "$MERGE 26 --squash")" "" "no flag answers empty"
eq "$(mt_repo_flag "echo \"$MERGE 26 --repo a/b\"")" "" "a merge quoted inside an echo names no repository"

echo "merge-target: a pull request given as a link (#470)"

# gh accepts the pull request as a URL, and takes BOTH the repository and the number from it.
# Measured 2026-09-19: gh pr view https://github.com/cli/cli/pull/1 --repo danwright32/claude-config
# answered about cli/cli#1, so the link wins over the flag rather than the other way round. A gate
# reading only a bare number saw neither, asked gh about the session's folder and refused a pull
# request that was there all along (claude-config#470).
eq "$(mt_pr_number "$MERGE https://github.com/danwright32/backstage/pull/26 --squash")" "26" "a link names its number"
eq "$(mt_repo_flag "$MERGE https://github.com/danwright32/backstage/pull/26 --squash")" "danwright32/backstage" "a link names its repository"
# A link copied from a pull request's own tabs carries a path after the number.
eq "$(mt_pr_number "$MERGE https://github.com/danwright32/backstage/pull/26/files")" "26" "a link with a trailing path names its number"
eq "$(mt_repo_flag "$MERGE https://github.com/danwright32/backstage/pull/26/files")" "danwright32/backstage" "a link with a trailing path names its repository"
eq "$(mt_pr_number "$MERGE https://github.com/danwright32/backstage/pull/26/")" "26" "a trailing slash names its number"
# The link wins over a --repo beside it, because that is what gh does with the two together.
eq "$(mt_repo_flag "$MERGE https://github.com/danwright32/backstage/pull/26 --repo someone/else")" "danwright32/backstage" "a link beats a --repo beside it"
# And a link is still a command, not a payload: one quoted inside an echo names nothing.
eq "$(mt_pr_number "echo \"$MERGE https://github.com/a/b/pull/9\"")" "" "a link quoted inside an echo names no number"
eq "$(mt_repo_flag "echo \"$MERGE https://github.com/a/b/pull/9\"")" "" "a link quoted inside an echo names no repository"
# A host other than github.com is kept whole, so it can never compare equal to a github remote.
eq "$(mt_repo_flag "$MERGE https://git.example.com/a/b/pull/9")" "git.example.com/a/b" "another host is kept whole"

echo "merge-target: the reader those two answers need (#475)"

# mt__merge_selector reads the merge's own arguments with python3, where mt_pr_number used to fall
# back to grep. On a machine with no python3 the number and the repository BOTH come back empty,
# and every gate then refuses while describing a pull request it could not find rather than a
# reader that is not installed: two causes with one message, and the remedy it names cannot clear
# it (L11, claude-config#475).
#
# The tools the library needs are linked into a bare directory, so nothing else on this machine's
# PATH can answer for python3. Same shape as the no claude case in test-ai-review-on-push.sh.
nopy_root=$(mktemp -d)
NOPY="$nopy_root/bin"; mkdir -p "$NOPY"
for t in bash sh git grep sed awk tr cat cut head dirname basename env uname mkdir mv rm; do
  p="$(command -v "$t" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$NOPY/$t" 2>/dev/null
done
# The fixture's own premise, asserted rather than assumed: a bare directory that still reaches a
# python3 would make every case below pass for the wrong reason (L159).
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi

nopy() {  # $1 = a library function, $2.. = its arguments, run with no python3 on PATH
  PATH="$NOPY" "$NOPY/bash" -c '. "$1"; shift; "$@"' _ "$HOOK_DIR/lib/merge-target.sh" "$@" 2>&1
}

# The fault itself, stated rather than reasoned about: without python3 the shared reader answers
# nothing at all, so a named pull request and a named repository are both invisible.
eq "$(nopy mt__merge_selector "$MERGE 26 --repo danwright32/backstage --squash")" "" \
  "with no python3 the shared reader answers nothing"
eq "$(nopy mt_pr_number "$MERGE 26 --squash")" "" "so the number the command names is invisible"
eq "$(nopy mt_repo_flag "$MERGE 26 --repo danwright32/backstage --squash")" "" \
  "and so is the repository it names"

# Which is why the gates ask this, and say it by name.
if nopy mt_reader_missing >/dev/null 2>&1; then pass; else
  fail "with no python3 on PATH the library does not report its reader as missing"; fi
if mt_reader_missing; then
  fail "python3 is on PATH in this suite and the library still reports its reader as missing"
else pass; fi
# The cd in force for the merge is read by lib/shell-words.py (#1017). With python3 present but that
# file gone, ps_cd_target answers nothing and mt_repo_dir would judge the merge in the session
# directory, so the reader counts as missing then too (lessons review of #1056, L490).
if ( PS_SHELL_WORDS="$nopy_root/no-such-shell-words.py"; mt_reader_missing ); then pass; else
  fail "with lib/shell-words.py missing the library does not report its reader as missing"; fi
case "$( PS_SHELL_WORDS="$nopy_root/no-such-shell-words.py"; mt_reader_absent_why )" in
  *shell-words.py*) pass ;;
  *) fail "the sentence about an absent shell-words.py does not name it" ;;
esac

# GIT_DIR or GIT_WORK_TREE added to with += names another repository just as = does, whether it is
# exported first or read from the crude cut when the reader is gone (claude-config#4873).
for c in 'export GIT_DIR+=/x; git push origin HEAD:main' 'declare -x GIT_WORK_TREE+=/x; git push origin HEAD:main' \
  'export GIT_DIR=/x; git push origin HEAD:main'; do
  if mt__push_elsewhere "$c"; then pass; else fail "#4873 a push after $c is not seen as in another repository"; fi
done
for c in 'GIT_DIR+=/x git push origin HEAD:main' 'GIT_WORK_TREE+=/x git push origin HEAD:main' \
  'GIT_DIR=/x git push origin HEAD:main'; do
  if ( PS_SHELL_WORDS="$nopy_root/no-such-shell-words.py"; mt__push_elsewhere "$c" ); then pass; else
    fail "#4873 with no reader, a push behind ${c%% *} is not seen as in another repository"; fi
done
if mt__push_elsewhere 'NOTE+=/x git push origin HEAD:main'; then
  fail "#4873 control: a push behind another name added to is taken as in another repository"; else pass; fi

# The sentence every gate says it with, one vocabulary rather than one wording per gate (L613).
# It has to NAME the interpreter, or it is the message this issue exists to replace.
reader_why="$(mt_reader_absent_why)"
case "$reader_why" in
  *python3*) pass ;;
  *) fail "the sentence about the absent reader does not name it: $reader_why" ;;
esac
# And name a remedy that changes the state somebody is stuck in (L111): installing the reader,
# never naming a repository, which was never the fault here.
case "$reader_why" in
  *"on PATH"*) pass ;;
  *) fail "the sentence about the absent reader names no remedy: $reader_why" ;;
esac

# A wrapper route reads its number with the SHELL, so python3's absence changes nothing there and
# no gate has cause to refuse it. Without this the refusal above would be about a reader that run
# never needed (L324).
eq "$(nopy mt_pr_number "npm run merge -- 680")" "680" "a wrapper still names its number with no python3"
if nopy mt_is_pr_merge "npm run merge -- 680"; then
  fail "a wrapper route was read as the direct merge, which is what the refusal keys on"
else pass; fi

echo "merge-target: a merge through the GitHub API (claude-config#1181)"

# THE SHARED TABLE. The overnight judge in the scope-modes mod and these gates are two recognisers of
# one question, in two languages, so they share a table rather than code: every row is held here to
# the gates' answer (`gates` where the two differ on purpose, else `merge`), and mergedeploy.test.ts
# holds the mod to `merge` on the same rows. A route one of them learns and the other does not fails
# a suite (L450). Each row is one line of JSON inside the TypeScript file.
NO_GH="$(mktemp -d)"
printf '#!/usr/bin/env bash\necho "no gh in this case" >&2\nexit 1\n' > "$NO_GH/gh"; chmod +x "$NO_GH/gh"
API_CASES="$HOOK_DIR/../mods/scope-modes/tests/api-merge-cases.ts"
IFS= read -r -d '' api_rows_prog <<'PY' || true
import json, re, sys
for line in open(sys.argv[1]):
    s = line.strip()
    if not s.startswith('{"command"'):
        continue
    row = json.loads(s.rstrip(","))
    want = row.get("gates", row["merge"])
    # The repository the gates must say the merge is about (#1186, #4873): `gatesRepo` where the row
    # holds them to another than the mod, else `repo`. "-" for a row that holds them to none (it says
    # why instead) and for one that is no merge to the gates, "!" for one that cannot be told, which
    # every gate must refuse, "=" for a merge naming no repository, which is the folder's, else
    # owner/name.
    named = row["gatesRepo"] if "gatesRepo" in row else row.get("repo", "-")
    repo = "-" if named == "-" or not want else ("!" if named is None else ("=" if named == "" else named))
    # A merge to either recogniser whose row neither names its repository nor says why it names none.
    silent = (row["merge"] or row.get("gates")) and "repo" not in row and "gatesRepo" not in row and not row.get("why")
    print(("yes" if want else "no") + "\x1f" + repo + "\x1f" + ("silent" if silent else "said") + "\x1f" + row["command"])
PY
api_rows="$(python3 -c "$api_rows_prog" "$API_CASES" </dev/null 2>&1)"
n_rows="$(printf '%s\n' "$api_rows" | grep -c $'\x1f')"
# The control: a table that read as empty would agree with any recogniser at all (L98).
if [ "$n_rows" -ge 20 ]; then pass; else fail "#1181 the shared table read as $n_rows rows from $API_CASES: $api_rows"; fi
# And the control of the check below that every merge row names its repository: the reader does
# mark a merge row that says nothing, and does not mark one that names a repository or says why.
SILENT_ROWS="$(mktemp)"
printf '%s\n' '  {"command": "gh pr m''erge 7", "merge": true},' '  {"command": "gh pr m''erge 8", "merge": true, "repo": ""},' '  {"command": "gh pr m''erge 9", "merge": false, "gates": true},' '  {"command": "gh pr view 7", "merge": false},' > "$SILENT_ROWS"
eq "$(python3 -c "$api_rows_prog" "$SILENT_ROWS" </dev/null 2>&1 | cut -d $'\x1f' -f 3 | tr '\n' ' ')" "silent said silent said " "#4873 the table's reader marks a merge row that names no repository and says no why, and no other"
rm -f "$SILENT_ROWS"
while IFS= read -r row; do
  [ -n "$row" ] || continue
  want="${row%%$'\x1f'*}"; row="${row#*$'\x1f'}"; want_repo="${row%%$'\x1f'*}"; row="${row#*$'\x1f'}"; said="${row%%$'\x1f'*}"; c="${row#*$'\x1f'}"
  # A row that leaves the repository out holds neither recogniser to where the merge lands (#4873).
  eq "$said" "said" "#4873 a merge row of the shared table names its repository, or says why it can name none: $c"
  # No gh reaches GitHub from here: a GraphQL row's node is never resolved by a question of merge or not.
  got=no; PATH="$NO_GH:$PATH" mt_runs_merge "$c" </dev/null && got=yes
  eq "$got" "$want" "#1181 the gates' recogniser on the shared table row: $c"
  # Every route in the table is a DIRECT merge, so the blocking gates' question answers the same.
  got=no; PATH="$NO_GH:$PATH" mt_is_pr_merge "$c" </dev/null && got=yes
  eq "$got" "$want" "#1181 the direct merge question on the shared table row: $c"
  # The repository the merge is about, where the row names one (#1186): the one the gates read, or a
  # refusal for one that cannot be told, never the checkout's pull request read in its place (L75).
  case "$want_repo" in
    -) ;;
    =)
      got=refused; PATH="$NO_GH:$PATH" mt_api_merge_untold "$c" </dev/null || got=judged
      eq "$got" "judged" "#4873 a merge naming no repository is judged, not refused: $c"
      eq "$(PATH="$NO_GH:$PATH" mt_repo_flag "$c" </dev/null)" "" "#4873 a merge naming no repository is read as naming none: $c" ;;
    !)
      got=judged; PATH="$NO_GH:$PATH" mt_api_merge_untold "$c" </dev/null && got=refused
      eq "$got" "refused" "#1186 a merge naming a repository that cannot be told is refused: $c" ;;
    *)
      got=refused; PATH="$NO_GH:$PATH" mt_api_merge_untold "$c" </dev/null || got=judged
      eq "$got" "judged" "#1186 a merge naming its repository is judged, not refused: $c"
      got="$(PATH="$NO_GH:$PATH" mt_repo_flag "$c" </dev/null | tr '[:upper:]' '[:lower:]')"
      eq "$got" "$want_repo" "#1186 the repository the gates read on the shared table row: $c" ;;
  esac
done <<< "$api_rows"

# rtk in front, which rtk-rewrite.sh writes in front of every gh command, is the same merge here (the
# table leaves wrappers out; its header says why).
if mt_is_pr_merge "rtk gh api -X PUT repos/acme/widget/pulls/7/merge"; then pass; else fail "#1181 rtk in front hid a REST merge"; fi

# gh's flags written in front of the subcommand (#1186): gh hands them to the subcommand, so the
# number, the repository and the pin are read from there as from anywhere else in the merge.
eq "$(mt_pr_number "gh -R acme/widget pr merge 9 --squash")" "9" "#1186 the number of a merge with -R in front"
eq "$(mt_pr_number "gh -R acme/widget pr -R acme/widget merge 9")" "9" "#1186 and with -R between pr and merge"
eq "$(mt_repo_flag "gh --repo acme/widget pr merge https://github.com/acme/other/pull/4")" "acme/other" "#1186 a link still wins over a repository flag in front"
eq "$(mt_pr_number "gh --repo acme/widget pr merge https://github.com/acme/other/pull/4")" "4" "#1186 and names the number"
mt_api_merge_untold "gh -R acme/widget pr merge 9 --match-head-commit abc123" || :
eq "$MT_API_PIN" "abc123" "#1186 the pin of a merge with -R in front"
mt_api_merge_untold "gh --match-head-commit=abc123 pr merge 9" || :
eq "$MT_API_PIN" "abc123" "#1186 a pin written in front of the subcommand pins the merge too"
# gh takes the LAST repository flag it is given (measured on gh 2.89.0: `-R a -R b` reads b, and so
# does `-R b` after the action with `-R a` in front), so the gates read the last one too.
eq "$(mt_repo_flag "gh pr merge 7 -R acme/other -R acme/widget")" "acme/widget" "#1186 the last repository flag is the one gh reads"
# A repository flag in front of `api` that names its own host keeps that host once, never with
# --hostname's added again in front of it (lessons review of #1186).
eq "$(mt_repo_flag "gh -R ghe.example.com/o/r api --hostname ghe.example.com -X PUT 'repos/{owner}/{repo}/pulls/7/merge'")" "ghe.example.com/o/r" "#1186 a host the repository flag names is not doubled by --hostname"
eq "$(mt_repo_flag "gh -R o/r api --hostname ghe.example.com -X PUT 'repos/{owner}/{repo}/pulls/7/merge'")" "ghe.example.com/o/r" "#1186 and --hostname still names the host of an owner/name flag"
# Short flags clustered as gh reads them (pflag): the one taking a value takes the rest of the word or
# the next word, so a body is never the number and a repository in a cluster is still read.
eq "$(mt_pr_number "gh pr merge -sb 42")" "" "#1186 a body given in a cluster is not the pull request"
eq "$(mt_repo_flag "gh pr merge 7 -dsR acme/widget")" "acme/widget" "#1186 a repository given in a cluster is read"
# An empty repository flag is no repository to gh, which then reads the checkout's (measured on gh
# 2.89.0: `gh --repo= pr view 1184` answered for the folder's repository), so it is judged as one with none.
eq "$(mt_repo_flag "gh --repo= pr merge 7")" "" "#1186 an empty repository flag names none, as gh reads it"
if mt_api_merge_untold "gh -R '' pr merge 7"; then fail "#1186 an empty repository flag, which gh reads as none, was refused: $MT_API_WHY"; else pass; fi

# THE FAILURE PATH (#1186): a repository flag gh cannot read as [HOST/]OWNER/REPO, or one with no
# value at all, is refused with a sentence naming it, never judged as the checkout's pull request.
# gh itself refuses such a command (`expected the "[HOST/]OWNER/REPO" format, got "nonsense"`), so
# the refusal stops nothing that could have merged.
if mt_api_merge_untold "gh -R nonsense pr merge 7"; then
  case "$MT_API_WHY" in
    *'"nonsense"'*"owner/name"*) pass ;;
    *) fail "#1186 the refusal of an unreadable repository flag does not name it and say what gh takes: $MT_API_WHY" ;;
  esac
else fail "#1186 a merge naming the repository nonsense was judged as some pull request"; fi
eq "$(mt_repo_flag "gh -R nonsense pr merge 7")" "" "#1186 and names no repository a gate could ask about"
eq "$MT_API_ROUTE" "untold" "#1186 its route is one that cannot be told"
for c in "gh -R acme/widget/ pr merge 7" "gh -R a//b pr merge 7" "gh pr merge 7 --repo"; do
  if mt_api_merge_untold "$c"; then pass; else fail "#1186 an unreadable repository flag was judged [$c]"; fi
done
if mt_api_merge_untold "gh pr merge 7 --squash -R"; then
  case "$MT_API_WHY" in *"no value"*) pass ;; *) fail "#1186 a repository flag with no value was refused without saying so: $MT_API_WHY" ;; esac
else fail "#1186 a repository flag with no value was judged"; fi
# A spelling gh reads as an address is left to gh, as before: refusing it would stop a real merge.
if mt_api_merge_untold "gh -R https://github.com/acme/widget pr merge 7"; then fail "#1186 an address gh reads was refused: $MT_API_WHY"; else pass; fi

# GH_REPO WRITTEN IN FRONT OF A MERGE (#4873). gh merges in the repository it names whenever the
# command names none itself (measured on gh 2.88.1; the shared table's header has the readings), so
# a gate that reads no repository there judges the folder's pull request while gh merges another's.
# The table holds the plain spellings; these are the ones about whether the setting REACHES gh.
eq "$(mt_repo_flag "GH_REPO=acme/widget gh pr merge 7 --squash")" "acme/widget" "#4873 GH_REPO in front names the repository of a merge that names none"
eq "$(mt_pr_number "GH_REPO=acme/widget gh pr merge 7 --squash")" "7" "#4873 and the merge still names its number"
eq "$(mt_repo_flag "GH_TOKEN=\$(gh auth token -u x; true) GH_REPO=acme/widget gh pr merge 7")" "acme/widget" "#4873 GH_REPO is read beside a setting whose value is a substitution"
eq "$(mt_repo_flag "GH_REPO=github.com/Acme/Widget.git gh pr merge 7")" "Acme/Widget" "#4873 GH_REPO is read in each spelling gh takes for a repository"
eq "$(mt_repo_flag "if true; then GH_REPO=acme/widget gh pr merge 7; fi")" "acme/widget" "#4873 GH_REPO is read on a merge inside a compound command"
eq "$(mt_repo_flag "bash -c 'GH_REPO=acme/widget gh pr merge 7'")" "acme/widget" "#4873 GH_REPO is read on a merge a shell is handed as a string"
# Still possible: what GH_REPO does not move is judged as before.
eq "$(mt_repo_flag "GH_REPO=acme/other gh pr merge https://github.com/acme/widget/pull/4")" "acme/widget" "#4873 a link still wins over GH_REPO"
eq "$(mt_repo_flag "GH_REPO=acme/other sudo gh pr merge 7 -R acme/widget")" "acme/widget" "#4873 the flag wins over a GH_REPO that may not reach gh"
if mt_api_merge_untold "GH_REPO=acme/other sudo gh pr merge 7 -R acme/widget"; then fail "#4873 a merge naming its repository by flag was refused for a GH_REPO it does not use: $MT_API_WHY"; else pass; fi
if mt_api_merge_untold "export GH_REPO=acme/other && gh pr merge 7 --repo acme/widget"; then fail "#4873 a merge naming its repository by flag was refused for an exported GH_REPO: $MT_API_WHY"; else pass; fi
eq "$(mt_repo_flag "GH_REPO=acme/other gh pr view 7 && gh pr merge 7")" "" "#4873 GH_REPO set on another gh command reaches only that command"
if mt_api_merge_untold "GH_REPO=acme/other gh pr view 7 && gh pr merge 7"; then fail "#4873 a merge was refused for a GH_REPO set on another gh command: $MT_API_WHY"; else pass; fi
if mt_api_merge_untold "GH_REPO=acme/other git fetch && gh pr merge 7"; then fail "#4873 a merge was refused for a GH_REPO set on a git command: $MT_API_WHY"; else pass; fi
if mt_api_merge_untold "unset GH_REPO; gh pr merge 7"; then fail "#4873 a merge was refused for a GH_REPO the line unsets: $MT_API_WHY"; else pass; fi

# A MERGE WHOSE PROGRAM IS NAMED IN BRACES (#5128). bash expands `{gh,pr} merge 7` into gh pr merge 7
# before it runs anything, and zsh does behind a runner or a modifier, so the reading gives the
# command bash makes of the braces as a record of its own, settings and all, and the merge is read
# as the one typed out is: its number, the repository its flag or its GH_REPO names, and a
# GH_REPO that may not reach gh.
c="bash -c '{gh,pr} merge 7 --squash'"
eq "$(mt_pr_number "$c")" "7" "#5128 a merge behind a name in braces names its number"
c="command {gh,pr,merge} 7 --squash"
eq "$(mt_pr_number "$c")" "7" "#5128 so does one with the action in the braces too"
c="command {gh,pr} merge 7 --repo acme/widget"
eq "$(mt_repo_flag "$c")" "acme/widget" "#5128 its flag names its repository"
c="GH_REPO=acme/widget command {gh,pr} merge 7"
eq "$(mt_repo_flag "$c")" "acme/widget" "#5128 GH_REPO in front of a runner and a name in braces names the merge's repository"
c="GH_REPO=acme/widget command {gh,pr} merge 7"
eq "$(mt_repo_flag "$c")" "$(mt_repo_flag "GH_REPO=acme/widget command gh pr merge 7")" "#5128 as it does typed out"
c="bash -c 'GH_REPO=acme/widget command {gh,pr} merge 7'"
eq "$(mt_repo_flag "$c")" "acme/widget" "#5128 and in a string a shell is handed"
c="env GH_REPO=acme/widget {gh,pr} merge 7"
eq "$(mt_repo_flag "$c")" "acme/widget" "#5128 a GH_REPO env gives a name in braces names the merge's repository"
if mt_api_merge_untold "GH_REPO=acme/widget command {gh,pr} merge 7"; then fail "#5128 a merge behind a name in braces was refused for a GH_REPO that reaches gh: $MT_API_WHY"; else pass; fi
if mt_api_merge_untold "GH_REPO=acme/widget sudo {gh,pr} merge 7"; then pass; else fail "#5128 a GH_REPO that may not reach a gh named in braces was taken for the merge's repository"; fi
c="bash -c '{gh,pr} view 7'"
eq "$(mt_pr_number "$c")" "" "#5128 control: a view behind a name in braces is no merge"
c="bash -c \"'{gh,pr}' merge 7\""
eq "$(mt_pr_number "$c")" "" "#5128 control: quoted braces name no gh"

# THE FAILURE PATH (#4873): a GH_REPO that may not reach gh, or one gh may get from elsewhere in the
# line, is a repository that cannot be told. Read as the setting's, a merge behind `env -u GH_REPO`
# would be judged as one repository's pull request while gh merges the folder's.
for c in "GH_REPO=acme/widget env -u GH_REPO gh pr merge 7" "GH_REPO=acme/widget env -i gh pr merge 7" \
         "GH_REPO=acme/widget sudo gh pr merge 7" "GH_REPO=acme/widget doas gh pr merge 7" \
         "sudo GH_REPO=acme/widget gh pr merge 7" "doas GH_REPO=acme/widget gh pr merge 7" \
         "env GH_REPO=acme/widget env -u GH_REPO gh pr merge 7" \
         "GH_REPO=acme/widget exec -c gh pr merge 7" "GH_REPO=acme/widget xargs gh pr merge 7" \
         "GH_REPO=acme/widget env -u GH_REPO gh pr merge 7 --body GH_REPO=acme/widget" \
         "GH_REPO=acme/widget env -u GH_REPO gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *GH_REPO*"--repo"*) pass ;; *) fail "#4873 the refusal of a GH_REPO that may not reach gh does not name it and say how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge behind a word that can drop GH_REPO was judged as GH_REPO's repository or the folder's [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4873 and names no repository a gate could ask about [$c]"
done
if mt_api_merge_untold "GH_REPO=acme/widget sudo gh pr merge 7"; then
  case "$MT_API_WHY" in *sudo*) pass ;; *) fail "#4873 the refusal does not name the word that can drop GH_REPO: $MT_API_WHY" ;; esac
else fail "#4873 a merge behind sudo with GH_REPO in front was judged"; fi
for c in "export GH_REPO=acme/widget && gh pr merge 7" "export GH_REPO=acme/widget; gh pr merge 7 --squash" \
         "GH_REPO=acme/widget; gh pr merge 7" "declare -x GH_REPO=acme/widget; gh pr merge 7" \
         "GH_REPO=acme/widget bash -c 'gh pr merge 7'" "env GH_REPO=acme/widget sh -c 'gh pr merge 7'" \
         "land() { gh pr merge 7; }; GH_REPO=acme/widget land" \
         "export GH_REPO=acme/widget && gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *GH_REPO*"--repo"*) pass ;; *) fail "#4873 the refusal of a GH_REPO set elsewhere in the line does not name it and say how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge in a line that sets GH_REPO for the shell, or for a command that runs it, was judged as the folder's [$c]"; fi
done
# An empty one is what a variable never filled in leaves behind. gh reads it as none and merges in
# the folder's, and it is refused here all the same. The last is a setting whose value holds a line
# that spells another: the reader's list of settings shows a GH_REPO the command's words do not.
for c in 'GH_REPO="$R" gh pr merge 7' 'GH_REPO=$(cat repo) gh pr merge 7' "GH_REPO=nonsense gh pr merge 7" "GH_REPO=a/b/c/d gh pr merge 7" \
         "GH_REPO= gh pr merge 7" "GH_REPO='' gh pr merge 7" "GH_REPO=~/widget gh pr merge 7" "GH_REPO='acme/wid get' gh pr merge 7" \
         "GH_REPO=nonsense gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'" \
         "NOTE='a"$'\n'"GH_REPO=acme/widget' gh pr merge 7"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *GH_REPO*"--repo"*) pass ;; *) fail "#4873 the refusal of a GH_REPO gh cannot read, or the shell fills in, does not name it and say how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge with a GH_REPO that cannot be read was judged [$c]"; fi
done
eq "$MT_API_ROUTE" "untold" "#4873 its route is one that cannot be told"

# WHERE gh STANDS AMONG THE COMMAND'S WORDS (#4873) is the reader's to say (PS__R_AT), never found
# by looking for its name among them. THE FAILURE PATH: a word in front that spells the program's
# name, or a program whose path holds a =, is one a reading of the words alone takes for the
# program or for a setting, so which words stand in front of gh is not read from such a command and
# its GH_REPO is one that cannot be told.
for c in "env -C /tmp/gh GH_REPO=acme/widget gh pr merge 7" "sudo -u gh GH_REPO=acme/widget gh pr merge 7" \
         "env -u gh GH_REPO=acme/widget gh pr merge 7" "GH_REPO=acme/widget /opt/a=b/gh pr merge 7" \
         "GH_REPO=acme/widget nice -n gh gh pr merge 7" "GH_REPO=acme/widget timeout -s gh 30 gh pr merge 7" \
         "GH_REPO=acme/widget /opt/a=b/gh pr merge gh"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *GH_REPO*"--repo"*) pass ;; *) fail "#4873 the refusal of a GH_REPO among words that spell the program in front of it does not name it and say how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge with GH_REPO in front and a word in front of gh that spells gh was judged [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4873 and names no repository a gate could ask about [$c]"
done
# Still possible: a word of gh's own, or a setting's value, that spells the program moves nothing.
for c in "GH_REPO=acme/widget gh pr merge 7 --body gh" "X=gh GH_REPO=acme/widget gh pr merge 7" \
         "GH_REPO=acme/widget X=/usr/bin/gh gh pr merge 7" "GH_REPO=acme/widget /opt/homebrew/bin/gh pr merge 7" \
         "GH_REPO=acme/widget rtk gh pr merge 7" "GH_REPO=acme/widget timeout 30 gh pr merge 7"; do
  eq "$(mt_repo_flag "$c")" "acme/widget" "#4873 GH_REPO is read where no word in front of gh spells it [$c]"
done
# A BRACE BEHIND GH_REPO (#4597). Outside the test of a loop or an if, no shell starts a command
# at a brace behind a setting: bash and dash run a program named for the brace, and zsh gives a
# parse error right behind typed settings. So the setting stays among
# the settings of the merge it was typed in front of, where the reader gives the program no
# place, and the merge is refused as one whose GH_REPO could not be read. THE FAILURE PATH: read
# with a place, the merge would be judged as GH_REPO's pull request on a line no shell merges from.
for c in "GH_REPO=acme/widget {$MERGE 7" "GH_REPO=acme/widget {$MERGE 7}" "GH_REPO=acme/widget { $MERGE 7 }" \
         "GH_REPO=acme/widget { $MERGE 7; }" "env GH_REPO=acme/widget {$MERGE 7}" "GH_REPO=acme/widget noglob {$MERGE 7}" \
         "GH_REPO=acme/widget repeat 2 { $MERGE 7 }" "GH_REPO=acme/widget time { $MERGE 7 }" \
         "GH_REPO=acme/widget env { $MERGE 7 }" "{ GH_REPO=acme/widget { $MERGE 7 } ; }"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *"where that setting stands among the command's words could not be read"*"--repo"*) pass ;; *) fail "#4597 the refusal of a merge behind a brace behind GH_REPO does not say the setting's place could not be read and how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4597 a merge behind a brace behind GH_REPO was judged [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4597 and names no repository a gate could ask about [$c]"
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge behind a brace behind GH_REPO was read as no merge [$c]"; fi
done
# Still judged: a group opened in front of the setting is no word of the command, and a brace
# behind a setting that is not GH_REPO leaves the merge the folder's.
eq "$(mt_repo_flag "{ GH_REPO=acme/widget $MERGE 7; }")" "acme/widget" "#4597 control: GH_REPO inside a group opened in front of it is still read"
if mt_api_merge_untold "NOTE=1 { $MERGE 7 }"; then fail "#4597 control: a merge behind a brace behind a setting that is not GH_REPO was refused: $MT_API_WHY"; else pass; fi
eq "$(mt_pr_number "NOTE=1 { $MERGE 7 }")" "7" "#4597 control: and it still names its pull request"
# WHERE ZSH OPENS A BODY AT THE BRACE (#4597). Behind a setting that is, or ends, the test of a
# while, an until or an if, zsh opens the body at the brace and runs what is in it (measured with
# zsh 5.9: each line below ran its merge). So the merge is a command of its own and is seen. THE
# FAILURE PATH: read as one command named for the brace, the merge is on no record and a merge
# gate passes a line that merges.
for c in "while A=1 { { true } always { $MERGE 7 } ; break }" \
         "while A=1 { if [[ -n \"\" ]] { true } else { $MERGE 7 } ; break }" \
         "if A=1 { { true } always { $MERGE 7 } } else { true }" \
         "if A=\$(false) { true } else { $MERGE 7 }" \
         "until A=\$(false) { { true } always { $MERGE 7 } ; break }" \
         "while true; A=1 { { true } always { $MERGE 7 } ; break }" \
         "while true && A=1 { { true } always { $MERGE 7 } ; break }" \
         "if true; A=\$(false) { true } else { $MERGE 7 }"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge in a body zsh opens behind a setting was read as no merge [$c]"; fi
  eq "$(mt_pr_number "$c")" "7" "#4597 and it names its pull request [$c]"
done
# A GH_REPO that is such a test is set in the shell, never handed to the merge, so it is not
# taken for the merge's repository.
c="while GH_REPO=acme/widget { { true } always { $MERGE 7 } ; break }"
if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge in a body behind GH_REPO as a loop's test was read as no merge"; fi
if mt_api_merge_untold "$c"; then pass; else fail "#4597 a merge in a body behind GH_REPO as a loop's test was judged"; fi
eq "$(mt_repo_flag "$c")" "" "#4597 and that GH_REPO names no repository a gate could ask about"
# Behind a brace that stands behind a setting, a later brace starts a command. No shell runs these
# lines, and the merge in them goes on being seen. THE FAILURE PATH: the merge is a word handed to
# a command named for the first brace, and no gate sees it.
for c in "GH_REPO=acme/widget { true } always { $MERGE 7 }" "A=1 { true } always { $MERGE 7 }" "A=1 { true } { $MERGE 7 }" \
         "GH_REPO=acme/widget {} { $MERGE 7 }" "GH_REPO=acme/widget { } {$MERGE 7}" \
         "GH_REPO=acme/widget { ( $MERGE 7 ) }" "GH_REPO=acme/widget noglob {($MERGE 7)}"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge behind a later brace of a command with a brace behind its setting was read as no merge [$c]"; fi
  case "$c" in GH_REPO=*)
    if mt_api_merge_untold "$c"; then pass; else fail "#4597 and with GH_REPO in front of the first brace it was judged [$c]"; fi
    eq "$(mt_repo_flag "$c")" "" "#4597 and names no repository a gate could ask about [$c]" ;;
  esac
done
# A FUNCTION'S BODY (#4597). The { that opens it stands in front of the setting, as a group's
# does, so GH_REPO typed in front of a merge inside the body is that merge's, as every shell runs
# it. THE FAILURE PATH: taken for a brace behind a setting, an ordinary merge is refused.
for c in "f() { GH_REPO=acme/widget $MERGE 7; }; f" "function f { GH_REPO=acme/widget $MERGE 7 --squash; }; f" \
         "f () { GH_REPO=acme/widget $MERGE 7; }"; do
  if mt_api_merge_untold "$c"; then fail "#4597 a merge with GH_REPO in front of it inside a function's body was refused [$c]: $MT_API_WHY"; else pass; fi
  eq "$(mt_repo_flag "$c")" "acme/widget" "#4597 and its GH_REPO is the repository asked about [$c]"
done
# THE LINES THE READER GIVES NO PLACE FOR, ASKED OF THE GATES (#4873, #4597). test-gh-reader.sh
# holds the reader to giving no place for a command of settings alone and for a name with a ( or
# a { glued to it, and asks as the gates do. Here each of those lines is asked of the reading the
# gates hold and of the two functions a merge gate calls, so a row there and the consumer of the
# place here cannot come to read one line in two ways. merge_record gives, for the record that
# runs the merge, its place and its settings as that reading holds them.
merge_record() {  # $1 = command ; prints <place>|<settings>, or "no merge"
  local i end rc=0
  ps__read "$1" || rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then printf 'not read: %s' "$rc"; return 0; fi
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    if ps_runs_at gh "$i" pr merge; then printf '%s|%s' "${PS__R_AT[$i]-absent}" "${PS__R_ASSIGNS[$i]-}"; return 0; fi
    i=$((i + 1))
  done
  printf 'no merge'
}
# Settings alone: no merge, so nothing to judge and nothing to refuse.
eq "$(merge_record "GH_REPO=acme/widget")" "no merge" "#4873 a command of settings alone holds no merge in the reading the gates hold"
if mt_runs_merge "GH_REPO=acme/widget" </dev/null; then fail "#4873 a command of settings alone was read as a merge"; else pass; fi
eq "$(mt_repo_flag "GH_REPO=acme/widget")" "" "#4873 a command of settings alone names no repository"
if mt_api_merge_untold "GH_REPO=acme/widget"; then fail "#4873 a command of settings alone was refused as a merge: $MT_API_WHY"; else pass; fi
# A { glued to the name: one record, the setting on it and no place, so its GH_REPO is refused as
# one that could not be read. With a setting that is not GH_REPO the merge is the folder's.
eq "$(merge_record "GH_REPO=acme/widget {$MERGE 7")" "|GH_REPO=acme/widget" "#4597 a merge with a { glued to it keeps the setting in front of it and has no place"
if mt_api_merge_untold "GH_REPO=acme/widget {$MERGE 7"; then
  case "$MT_API_WHY" in *"could not be read"*"--repo"*) pass ;; *) fail "#4597 the refusal of GH_REPO in front of a { glued to the merge does not say it could not be read: $MT_API_WHY" ;; esac
else fail "#4597 a merge with GH_REPO in front of a { glued to it was judged"; fi
eq "$(mt_repo_flag "GH_REPO=acme/widget {$MERGE 7")" "" "#4597 and names no repository a gate could ask about"
eq "$(merge_record "A=1 {$MERGE 7")" "|A=1" "#4873 the reader suite's own line: one record, its setting on it, no place"
if mt_runs_merge "A=1 {$MERGE 7" </dev/null; then pass; else fail "#4873 a merge with a { glued to it behind a setting was read as no merge"; fi
if mt_api_merge_untold "A=1 {$MERGE 7"; then fail "#4873 a merge with a { glued to it behind a setting that is not GH_REPO was refused: $MT_API_WHY"; else pass; fi
eq "$(mt_repo_flag "A=1 {$MERGE 7")" "" "#4873 and it names no repository, so it is judged as the folder's"
eq "$(mt_pr_number "A=1 {$MERGE 7")" "7" "#4873 and names its pull request"
# A ( glued to the name: one record, the setting on it and no place. bash, zsh and dash each
# refuse such a line as a syntax error, so no merge runs from it. The gates read the merge inside
# the parentheses and judge it as the folder's, and never take GH_REPO for its repository.
eq "$(merge_record "A=1 ($MERGE 7)")" "|A=1" "#4873 the reader suite's own line with a ( glued to the name: one record, its setting on it, no place"
eq "$(merge_record "GH_REPO=acme/widget ($MERGE 7)")" "|GH_REPO=acme/widget" "#4873 and the same with GH_REPO as the setting"
for c in "A=1 ($MERGE 7)" "GH_REPO=acme/widget ($MERGE 7)"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4873 a merge with a ( glued to it behind a setting was read as no merge [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4873 a setting in front of a ( glued to the merge is never taken for its repository [$c]"
  eq "$(mt_pr_number "$c")" "7" "#4873 and the merge names its pull request [$c]"
done
if mt_api_merge_untold "A=1 ($MERGE 7)"; then fail "#4873 a merge with a ( glued to it behind a setting that is not GH_REPO was refused: $MT_API_WHY"; else pass; fi
# The place is kept with each record of a reading, for a command read within its line and for the
# same command read on its own, which is answered from the reading already held.
ps__read "cd /tmp && GH_REPO=acme/widget env -u A gh pr merge 7"
eq "${PS__R_AT[$((PS__M_FIRST[PS__HIT] + 1))]-unset}" "4" "#4873 a reading keeps the place of each command's own name among its words"
ps__read "GH_REPO=acme/widget env -u A gh pr merge 7"
eq "${PS__R_AT[${PS__M_FIRST[$PS__HIT]}]-unset}" "4" "#4873 and keeps it for a command of the line read on its own"

# A SETTING WRITTEN NAME+=value IN FRONT OF A MERGE (#4873). The shell adds the value to what the
# name holds and runs the command all the same, so the merge behind it is a merge. The table holds
# the plain spellings on each route; these are the places a setting can stand.
for c in "NOTE+=x gh pr merge 7" "NOTE+=x NOTE+=y gh pr merge 7" "NOTE=a NOTE+=b gh pr merge 7" "NOTE+='a b' gh pr merge 7" \
         "if true; then NOTE+=x gh pr merge 7; fi" "NOTE+=x env gh pr merge 7" "env NOTE+=x gh pr merge 7" \
         "bash -c 'NOTE+=x gh pr merge 7'" "NOTE+=x 2>/dev/null gh pr merge 7"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4873 a merge behind a setting written NAME+=value was read as no merge [$c]"; fi
  eq "$(mt_pr_number "$c")" "7" "#4873 a merge behind a setting written NAME+=value names its pull request [$c]"
  if mt_api_merge_untold "$c"; then fail "#4873 a merge behind a setting written NAME+=value was refused, where one behind NAME=value is judged [$c]: $MT_API_WHY"; else pass; fi
done
# Still possible: a command that only adds to a name merges nothing.
if mt_runs_merge "NOTE+=x" </dev/null; then fail "#4873 a command that only adds to a name was read as a merge"; else pass; fi
# THE FAILURE PATH: GH_REPO+= adds to whatever GH_REPO holds in the session, which the command does
# not show, so the repository gh merges in cannot be told.
for c in "GH_REPO+=acme/widget gh pr merge 7" "GH_REPO=acme/widget GH_REPO+=x gh pr merge 7" "GH_REPO+=x GH_REPO=acme/widget gh pr merge 7" \
         "GH_REPO+=acme/widget rtk gh pr merge 7" "env GH_REPO+=acme/widget gh pr merge 7" "GH_REPO+=acme/widget; gh pr merge 7" \
         "GH_REPO+=acme/widget gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *GH_REPO*"--repo"*) pass ;; *) fail "#4873 the refusal of a merge with GH_REPO+= in front does not name it and say how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge with GH_REPO+= in front was judged [$c]"; fi
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4873 a merge with GH_REPO+= in front was read as no merge [$c]"; fi
done
if mt_api_merge_untold "GH_REPO+=acme/widget gh pr merge 7"; then
  case "$MT_API_WHY" in *"GH_REPO+="*) pass ;; *) fail "#4873 the refusal does not say it is GH_REPO+= that cannot be told: $MT_API_WHY" ;; esac
else fail "#4873 a merge with GH_REPO+= in front was judged"; fi
# Still possible: a merge that names its repository itself is not moved by it.
eq "$(mt_repo_flag "GH_REPO+=acme/other gh pr merge 7 -R acme/widget")" "acme/widget" "#4873 the flag wins over GH_REPO+="
if mt_api_merge_untold "GH_REPO+=acme/other gh pr merge 7 -R acme/widget"; then fail "#4873 a merge naming its repository by flag was refused for a GH_REPO+= it does not use: $MT_API_WHY"; else pass; fi
# THE FAILURE PATH: GH_HOST+= adds to whatever GH_HOST holds in the session, which the command does
# not show, so the host gh sends the merge to cannot be told. A repository named owner/name is on
# that host too, so naming the repository does not settle it.
for c in "GH_HOST+=x gh pr merge 7" "GH_HOST+=x gh pr merge 7 -R acme/widget" "GH_HOST=github.com GH_HOST+=x gh pr merge 7" \
         "GH_HOST+=x GH_HOST=github.com gh pr merge 7" "GH_HOST+=x rtk gh pr merge 7" "env GH_HOST+=x gh pr merge 7" \
         "NOTE=a GH_HOST+=x NOTE+=b gh pr merge 7" "GH_HOST+=x GH_REPO=acme/widget gh pr merge 7" \
         "GH_HOST+=x gh api -X PUT repos/acme/widget/pulls/7/merge" \
         "GH_HOST+=x gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *"GH_HOST+="*"which host"*"Take GH_HOST+= out"*) pass ;; *) fail "#4873 the refusal of a merge with GH_HOST+= in front does not name it, say the host cannot be told and say to take it out [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge with GH_HOST+= in front was judged [$c]"; fi
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4873 a merge with GH_HOST+= in front was read as no merge [$c]"; fi
done
# Still possible: GH_HOST written with = is a setting like any other, and so is a name that only
# starts the same, so the merge behind each is judged as it was.
for c in "GH_HOST=github.com gh pr merge 7" "GH_HOSTS+=x gh pr merge 7" "NOTE+=GH_HOST+=x gh pr merge 7"; do
  if mt_api_merge_untold "$c"; then fail "#4873 a merge with no GH_HOST+= in front was refused [$c]: $MT_API_WHY"; else pass; fi
  eq "$(mt_pr_number "$c")" "7" "#4873 a merge with no GH_HOST+= in front names its pull request [$c]"
done
# A read with GH_HOST+= in front merges nothing.
if mt_runs_merge "GH_HOST+=x gh pr view 7 --json mergeable" </dev/null; then fail "#4873 a read with GH_HOST+= in front was read as a merge"; else pass; fi

# gh api takes no repository flag (#4873): gh refuses a call carrying one, so a call that would
# merge and carries one after `api` is refused here too, never judged as the folder's pull request,
# and never passed as no merge because the flag's value was taken for the endpoint.
for c in "gh api --repo=acme/widget -X PUT 'repos/{owner}/{repo}/pulls/7/merge'" "gh api -R acme/widget -X PUT repos/acme/other/pulls/7/merge" \
         "gh api -X PUT repos/acme/other/pulls/7/merge -Racme/widget" "gh api repos/acme/widget/pulls/7/merge -R -X PUT"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *"gh api"*"repos/<owner>/<name>/pulls/<number>/merge"*) pass ;; *) fail "#4873 the refusal of a repository flag on gh api does not say gh api takes none and how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge through gh api carrying a repository flag was judged [$c]"; fi
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4873 a merge through gh api carrying a repository flag was read as no merge [$c]"; fi
done
# Still possible: a call that merges nothing is no merge with the flag either.
if mt_runs_merge "gh api --repo acme/widget repos/acme/widget/pulls/7" </dev/null; then fail "#4873 a read through gh api was read as a merge for carrying a repository flag"; else pass; fi

# The reading behind the table's wrapper rows (lib/shell-words.py past_runners): each runner's options
# and settings are passed over. env -S, whose command is a string split at run time, stays a command
# named env, and since claude-config#1478 its string is read as a command line of its own after it
# (shell-words.py wrapped), as the mods' reader reads it (mod-kit hooks/commands.ts, #730), so the
# merge it runs is a merge to every gate.
eq "$(mt_command_segments 'env -i -u GH_HOST -C /tmp GH_TOKEN="a b" gh pr merge 7')" "gh pr merge 7" "#1181 env's options and settings are passed over"
eq "$(mt_command_segments 'sudo --user=dan -g staff -- gh pr merge 7')" "gh pr merge 7" "#1181 sudo's options are passed over"
eq "$(mt_command_segments 'env -S "gh pr merge 7"')" 'env -S "gh pr merge 7"'$'\n''gh pr merge 7' "#1478 env -S stays as it stands, and the merge in its string is read after it"
eq "$(mt_command_segments "bash -c 'gh pr merge 7 --squash'")" "bash -c 'gh pr merge 7 --squash'"$'\n''gh pr merge 7 --squash' "#1478 a merge in bash -c is read after the shell"
if mt_runs_merge "bash -c 'gh pr merge 7 --squash'"; then pass; else fail "#1478 mt_runs_merge sees a merge in bash -c"; fi
if mt_runs_merge "eval gh pr merge 7"; then pass; else fail "#1478 mt_runs_merge sees a merge through eval"; fi
if mt_runs_merge "rtk proxy gh pr merge 7"; then pass; else fail "#1478 mt_runs_merge sees a merge through rtk proxy"; fi
if mt_runs_merge "nohup gh pr merge 7 &"; then pass; else fail "#1478 mt_runs_merge sees a merge through nohup"; fi
if mt_runs_merge "echo \"bash -c 'gh pr merge 7'\""; then fail "#1478 control: a merge only mentioned in echo is none"; else pass; fi
eq "$(mt_pr_number "sh -c 'gh pr merge 42 --squash'")" "42" "#1478 the pull request a wrapped merge names is read from inside the string"
eq "$(mt_command_segments 'sudo')" "sudo" "#1181 a runner with nothing after it is itself"
# A setting env gives the merge is the merge's own, so the lessons review's read key can ride on it.
eq "$(mt_presented_read_key 'env PR_REVIEW_READ=ab12 gh pr merge 7' mt_runs_merge)" "ab12" "#1181 a read key env sets is presented by the merge"
eq "$(mt_pr_number "sudo env GH_TOKEN=x rtk gh pr merge 9 --match-head-commit abc")" "9" "#1181 and the number behind every runner is read"

# WHICH pull request a REST merge names, and in which repository: its endpoint's, in every spelling.
eq "$(mt_pr_number "gh api -X PUT repos/acme/widget/pulls/7/merge")" "7" "#1181 a REST merge names its number"
eq "$(mt_repo_flag "gh api -X PUT repos/acme/widget/pulls/7/merge")" "acme/widget" "#1181 and its repository"
eq "$(mt_repo_flag "gh api --method=PUT https://api.github.com/repos/acme/widget/pulls/7/merge")" "acme/widget" "#1181 a full address names the same repository"
eq "$(mt_pr_number "gh api -X put /repos/acme/widget/pulls/12/merge -f merge_method=squash")" "12" "#1181 a leading slash and a lower case method"
# gh's own placeholders name the directory's repository, which gh fills in: none is named here, so
# the gates read the checkout's, as they do for a gh pr merge with no --repo.
eq "$(mt_repo_flag "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'")" "" "#1181 placeholders name no repository of their own"
eq "$(mt_pr_number "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'")" "7" "#1181 and still name the number"
# A read of the same pull request BEFORE the merge is never taken for it (L75).
eq "$(mt_pr_number "gh api repos/acme/other/pulls/9 --jq .mergeable && $MERGE 7 --repo acme/widget")" "7" "#1181 a gh api read before a merge is not the merge"
eq "$(mt_repo_flag "gh api repos/acme/other/pulls/9 --jq .mergeable && $MERGE 7 --repo acme/widget")" "acme/widget" "#1181 nor its repository"

# A GraphQL merge names a NODE, which GitHub resolves. A fake gh answers the lookup, logging each
# call, so the cases can say how often GitHub was asked.
NODE_DIR="$(mktemp -d)"
cat > "$NODE_DIR/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NODE_LOG"
case "$*" in
  "auth status"*) [ -n "${NODE_ACCOUNTS:-}" ] && for a in $NODE_ACCOUNTS; do printf '  Logged in to github.com account %s (keyring)\n' "$a"; done; exit 0 ;;
  "auth token"*) printf 'tok-%s\n' "$4"; exit 0 ;;
  "api graphql"*)
    if [ -n "${NODE_FAIL:-}" ]; then printf '%s\n' "$NODE_FAIL" >&2; exit 1; fi
    printf '%s\n' "${NODE_ANSWER:-}" ;;
esac
GH
chmod +x "$NODE_DIR/gh"
PR_NODE='{"data":{"node":{"__typename":"PullRequest","number":42,"repository":{"nameWithOwner":"acme/widget"}}}}'
GQL="gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\", expectedHeadOid: \"a1b2c3\"}) { clientMutationId } }'"
GQL_VAR="gh api graphql -f query='mutation(\$id: ID!, \$sha: GitObjectID) { mergePullRequest(input: {pullRequestId: \$id, expectedHeadOid: \$sha}) { clientMutationId } }' -f id=PR_kwDOA1 -f sha=d4e5f6"
node_q() {  # $1 = answer, $2 = failure, $3.. = a function and its arguments ; prints the function's output
  local a="$1" f="$2"; shift 2
  ( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_ANSWER="$a" NODE_FAIL="$f"; "$@" )
}
eq "$(node_q "$PR_NODE" "" mt_pr_number "$GQL")" "42" "#1181 a GraphQL merge's number is its node's, as GitHub says"
eq "$(node_q "$PR_NODE" "" mt_repo_flag "$GQL")" "acme/widget" "#1181 and so is its repository"
eq "$(node_q "$PR_NODE" "" mt_pr_number "$GQL_VAR")" "42" "#1181 a node passed as a -f variable is read too"
grep -q 'id=PR_kwDOA1' "$NODE_DIR/log" && pass || fail "#1181 the lookup did not ask about the node the mutation names: $(cat "$NODE_DIR/log")"

# mt_api_merge_untold: the question every gate asks before mt_pr_number. Each route, and the pin.
untold() {  # $1 = answer, $2 = failure, $3 = command ; prints "rc|route|pin|why"
  ( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_ANSWER="$1" NODE_FAIL="$2"
    mt_api_merge_untold "$3"; rc=$?; printf '%s|%s|%s|%s' "$rc" "$MT_API_ROUTE" "$MT_API_PIN" "$MT_API_WHY" )
}
eq "$(untold "" "" "gh api -X PUT repos/acme/widget/pulls/7/merge -f sha=a1b2c3")" "1|rest|a1b2c3|" "#1181 a REST merge is told, with the sha it pins"
eq "$(untold "$PR_NODE" "" "$GQL")" "1|graphql|a1b2c3|" "#1181 a GraphQL merge whose node resolves is told, with its expectedHeadOid"
eq "$(untold "$PR_NODE" "" "$GQL_VAR")" "1|graphql|d4e5f6|" "#1181 and a pin passed as a variable"
eq "$(untold "" "" "$MERGE 7 --squash")" "1|pr||" "#1181 gh pr merge is the direct route, never untold"
eq "$(untold "" "" "gh api repos/acme/widget/pulls/7/merge")" "1|||" "#1181 a GET of the merge endpoint is no merge"
eq "$(untold "" "" "ls")" "1|||" "#1181 nor is anything else"

# THE FAILURE PATHS: a merge whose pull request cannot be named is refused, never let through and
# never judged as the current branch's pull request (L75, L42).
got="$(untold "" "gh: Could not resolve to a node with the global id of 'PR_kwDOA1'" "$GQL")"
case "$got" in 0\|graphql\|*"PR_kwDOA1"*"no logged-in account can see"*) pass ;; *) fail "#1181 a node GitHub cannot resolve is not refused by name: $got" ;; esac
eq "$(node_q "" "gh: Could not resolve to a node with the global id of 'PR_kwDOA1'" mt_pr_number "$GQL")" "" "#1181 and names no number, so nothing reads the current branch's instead"
got="$(untold '{"data":{"node":{"__typename":"Issue"}}}' "" "$GQL")"
case "$got" in 0\|*"is a node of type Issue, not a pull request"*) pass ;; *) fail "#1181 a node that is an issue is not refused as one: $got" ;; esac
got="$(untold "" "error connecting to api.github.com" "$GQL")"
case "$got" in 0\|*"error connecting to api.github.com"*) pass ;; *) fail "#1181 a lookup that could not reach GitHub does not say what gh said: $got" ;; esac
# Asked as every logged-in account in turn, as mt_pr_view asks, and never with the shared one switched.
: > "$NODE_DIR/log"
( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_FAIL="gh: Could not resolve to a node with the global id of 'PR_kwDOA1'" NODE_ACCOUNTS="first second"; mt_api_merge_untold "$GQL" ) >/dev/null
eq "$(grep -c '^api graphql' "$NODE_DIR/log")" "3" "#1181 a node not found is asked of the active account and each other logged-in one"
if grep -q 'auth switch' "$NODE_DIR/log"; then fail "#1181 the lookup switched the shared gh account"; else pass; fi
got="$(untold "" "" "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \$id}) { clientMutationId } }'")"
case "$got" in 0\|untold\|*"pull request id it names cannot be read"*) pass ;; *) fail "#1181 a node id nothing passes is not refused: $got" ;; esac
got="$(untold "" "" "gh api graphql -f query='mutation { a: mergePullRequest(input: {pullRequestId: \"PR_1\"}) { clientMutationId } b: mergePullRequest(input: {pullRequestId: \"PR_2\"}) { clientMutationId } }'")"
case "$got" in 0\|untold\|*"more than one pull request"*) pass ;; *) fail "#1181 two merges in one mutation are not refused: $got" ;; esac
got="$(untold "" "" "gh api graphql -F query=@merge.graphql")"
case "$got" in 0\|untold\|*"@merge.graphql"*) pass ;; *) fail "#1181 a document read from a file is not refused by name: $got" ;; esac
got="$(untold "" "" "gh api -X PUT 'repos/{owner}/widget/pulls/7/merge'")"
case "$got" in 0\|untold\|*"repos/{owner}/widget/pulls/7/merge"*) pass ;; *) fail "#1181 an endpoint whose repository cannot be told is not refused: $got" ;; esac

# Resolved ONCE per gate: the gate asks mt_api_merge_untold in its own shell, and the number and the
# repository it reads afterwards, each in a subshell, take the remembered answer.
: > "$NODE_DIR/log"
got="$( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_ANSWER="$PR_NODE"
  mt_api_merge_untold "$GQL"; printf '%s|%s' "$(mt_pr_number "$GQL")" "$(mt_repo_flag "$GQL")" )"
eq "$got" "42|acme/widget" "#1181 the remembered answer is the one GitHub gave"
eq "$(grep -c '^api graphql' "$NODE_DIR/log")" "1" "#1181 one gate asks GitHub about the node once"

echo "merge-target: the address a gh api call is sent to (#4599)"

# gh sends a gh api call wherever its address leads, and the bare word graphql is one spelling of
# GitHub's GraphQL endpoint among several. Each row is one spelling: what is sent (g, a mutation
# that merges a pull request; r, a PUT of a pull request's merge endpoint), the flags in front, the
# address as typed, the address the real gh requests for it, and what the gates make of it:
# graphql or rest (read, and judged as any merge is), address (refused, because nothing here can
# place where it leads) or endpoint (refused, because its repository cannot be read). The rows are
# put to the reader first and to the real gh after, so the two are held to one list.
ADDR_ROWS="$(cat <<'ROWS'
g|-|graphql|https://api.github.com/graphql|graphql
g|-|/graphql|https://api.github.com/graphql|graphql
g|-|https://api.github.com/graphql|https://api.github.com/graphql|graphql
g|-|HTTPS://api.github.com/graphql|https://api.github.com/graphql|graphql
g|-|https://API.GITHUB.COM/graphql|https://API.GITHUB.COM/graphql|graphql
g|-|graphql?x=1|https://api.github.com/graphql?x=1|graphql
g|-|/graphql?x=1|https://api.github.com/graphql?x=1|graphql
g|-|https://api.github.com/graphql?x=1|https://api.github.com/graphql?x=1|graphql
g|-|graphql#f|https://api.github.com/graphql#f|graphql
g|-|graphql/|https://api.github.com/graphql/|address
g|-|/graphql/|https://api.github.com/graphql/|address
g|-|https://api.github.com/graphql/|https://api.github.com/graphql/|address
g|-|GRAPHQL|https://api.github.com/GRAPHQL|address
g|-|/GRAPHQL|https://api.github.com/GRAPHQL|address
g|-|Graphql|https://api.github.com/Graphql|address
g|-|https://api.github.com/GRAPHQL|https://api.github.com/GRAPHQL|address
g|-|//graphql|https://api.github.com//graphql|address
g|-|./graphql|https://api.github.com/./graphql|address
g|-|repos/../graphql|https://api.github.com/repos/../graphql|address
g|-|%67raphql|https://api.github.com/%67raphql|address
g|-|api/graphql|https://api.github.com/api/graphql|address
g|-|http://api.github.com/graphql|http://api.github.com/graphql|address
g|-|https://api.github.com:443/graphql|https://api.github.com:443/graphql|address
g|-|https://github.com/graphql|https://github.com/graphql|address
g|-|https://ghe.example.invalid/api/graphql|https://ghe.example.invalid/api/graphql|address
g|--hostname github.com|graphql|https://api.github.com/graphql|graphql
g|--hostname github.com|/graphql|https://api.github.com/graphql|graphql
g|--hostname GitHub.com|graphql|https://api.GitHub.com/graphql|graphql
g|--hostname GitHub.com|/graphql|https://api.GitHub.com/graphql|graphql
g|--hostname ghe.example.invalid|graphql|https://ghe.example.invalid/api/graphql|address
g|--hostname ghe.example.invalid|/graphql|https://ghe.example.invalid/api/v3/graphql|address
g|--hostname ghe.example.invalid|https://api.github.com/graphql|https://api.github.com/graphql|graphql
g|--hostname tenant.ghe.com|graphql|https://api.tenant.ghe.com/graphql|address
g|--hostname tenant.ghe.com|/graphql|https://api.tenant.ghe.com/graphql|address
g|--hostname www.github.com|graphql|https://api.www.github.com/graphql|address
g|--hostname github.localhost|graphql|http://api.github.localhost/graphql|address
r|-|repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|/repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|repos/acme/widget/pulls/7/merge/|https://api.github.com/repos/acme/widget/pulls/7/merge/|rest
r|-|https://api.github.com/repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|repos/acme/widget/pulls/7/merge?x=1|https://api.github.com/repos/acme/widget/pulls/7/merge?x=1|rest
r|-|repos/acme/widget/pulls/7/merge#f|https://api.github.com/repos/acme/widget/pulls/7/merge#f|rest
r|-|https://api.github.com/repos/acme/widget/pulls/7/merge?x=1|https://api.github.com/repos/acme/widget/pulls/7/merge?x=1|rest
r|-|repos/acme/widget/pulls/7/Merge|https://api.github.com/repos/acme/widget/pulls/7/Merge|address
r|-|REPOS/acme/widget/pulls/7/merge|https://api.github.com/REPOS/acme/widget/pulls/7/merge|address
r|-|repos/acme/widget/pulls/7/./merge|https://api.github.com/repos/acme/widget/pulls/7/./merge|address
r|-|repos/acme/widget/pulls/7/x/../merge|https://api.github.com/repos/acme/widget/pulls/7/x/../merge|address
r|-|repos/x/../acme/widget/pulls/7/merge|https://api.github.com/repos/x/../acme/widget/pulls/7/merge|address
r|-|repos/acme/widget/pull%73/7/merge|https://api.github.com/repos/acme/widget/pull%73/7/merge|address
r|-|repos/acme/widget//pulls/7/merge|https://api.github.com/repos/acme/widget//pulls/7/merge|address
r|-|repos/acme/widget/pulls/7/merge//|https://api.github.com/repos/acme/widget/pulls/7/merge//|address
r|-|https://API.github.com/repos/acme/widget/pulls/7/merge|https://API.github.com/repos/acme/widget/pulls/7/merge|endpoint
r|--hostname ghe.example.invalid|repos/acme/widget/pulls/7/merge|https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/merge|rest
r|--hostname ghe.example.invalid|https://api.github.com/repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/merge|https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/merge|endpoint
g|-|graphql;x|https://api.github.com/graphql;x|address
g|-|%252525252525252567raphql|https://api.github.com/%252525252525252567raphql|address
r|-|repos/acme/widget/pull%252525252525252573/7/merge|https://api.github.com/repos/acme/widget/pull%252525252525252573/7/merge|address
g|-|/graphql;x|https://api.github.com/graphql;x|address
g|-|graphql,x|https://api.github.com/graphql,x|address
g|-|graphql:x|https://api.github.com/graphql:x|address
g|-|graphql!|https://api.github.com/graphql!|address
g|-|graphql-x|https://api.github.com/graphql-x|address
g|-|graphql\|https://api.github.com/graphql%5C|address
g|-|x\..\graphql|https://api.github.com/x%5C..%5Cgraphql|address
g|-|https://api.github.com/graphql;x|https://api.github.com/graphql;x|address
g|-|https://api.github.com/graphql\|https://api.github.com/graphql%5C|address
r|-|repos/acme/widget/pulls/7/merge;x|https://api.github.com/repos/acme/widget/pulls/7/merge;x|address
r|-|repos/acme/widget/pulls/7;x/merge|https://api.github.com/repos/acme/widget/pulls/7;x/merge|address
r|-|repos/acme/widget/pulls;x/7/merge|https://api.github.com/repos/acme/widget/pulls;x/7/merge|address
r|-|repos/acme/widget/pulls\7\merge|https://api.github.com/repos/acme/widget/pulls%5C7%5Cmerge|address
r|-|repos/acme/widget/pulls/7\merge|https://api.github.com/repos/acme/widget/pulls/7%5Cmerge|address
r|-|repos\acme\widget\pulls\7\merge|https://api.github.com/repos%5Cacme%5Cwidget%5Cpulls%5C7%5Cmerge|address
ROWS
)"
ADDR_DOC="-f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'"
addr_cmd() {  # $1 = g or r, $2 = the flags in front, or -, $3 = the address ; prints the command
  local flags=""
  [ "$2" = "-" ] || flags=" $2"
  case "$1" in
    g) printf "gh api%s '%s' %s" "$flags" "$3" "$ADDR_DOC" ;;
    r) printf "gh api%s -X PUT '%s'" "$flags" "$3" ;;
  esac
}
n_addr=0
while IFS='|' read -r a_kind a_flags a_addr a_url a_reads; do
  [ -n "$a_kind" ] || continue
  n_addr=$((n_addr + 1))
  c="$(addr_cmd "$a_kind" "$a_flags" "$a_addr")"
  got="$(untold "$PR_NODE" "" "$c")"
  case "$a_reads" in
    graphql|rest) eq "$got" "1|$a_reads||" "#4599 [$a_flags $a_addr] is read as a merge by the $a_reads route" ;;
    address)
      case "$got" in 0\|untold\|*"$a_url"*) pass ;; *) fail "#4599 [$a_flags $a_addr] is not refused as an address nothing here can place, naming $a_url: $got" ;; esac ;;
    endpoint)
      case "$got" in 0\|untold\|*"which repository its endpoint names"*) pass ;; *) fail "#4599 [$a_flags $a_addr] is not refused as an endpoint whose repository cannot be read: $got" ;; esac ;;
    *) fail "#4599 a row names a reading this suite does not know: [$a_reads]" ;;
  esac
  if PATH="$NO_GH:$PATH" mt_is_pr_merge "$c" </dev/null; then pass; else fail "#4599 [$a_flags $a_addr] is no merge to the question every gate asks first: $c"; fi
done <<ADDR
$ADDR_ROWS
ADDR
# The control: a list that read as empty would agree with any reader at all (L98).
if [ "$n_addr" -ge 50 ]; then pass; else fail "#4599 the list of address spellings read as $n_addr rows"; fi

# A call gh does not send as GraphQL itself (any spelling but the bare word) carries its fields
# at the top of the body, so only a field written under variables[...] is a variable there. A
# decoy beside it names nothing, and the gates must ask GitHub about the node the mutation gets.
GQL_SLASH_VAR="gh api /graphql -f query='mutation(\$id: ID!, \$sha: GitObjectID) { mergePullRequest(input: {pullRequestId: \$id, expectedHeadOid: \$sha}) { clientMutationId } }'"
eq "$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f 'variables[id]=PR_kwDOA1' -f 'variables[sha]=d4e5f6'")" "1|graphql|d4e5f6|" "#4599 a node and a pin written under variables[...] are read for /graphql"
: > "$NODE_DIR/log"
eq "$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f id=PR_decoy -f 'variables[id]=PR_kwDOA1'")" "1|graphql||" "#4599 a field beside variables[id] is no variable for /graphql"
if grep -q 'id=PR_kwDOA1' "$NODE_DIR/log" && ! grep -q 'PR_decoy' "$NODE_DIR/log"; then pass
else fail "#4599 the lookup for /graphql did not ask about the node under variables[id], or asked about the decoy: $(cat "$NODE_DIR/log")"; fi
got="$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f id=PR_kwDOA1")"
case "$got" in 0\|untold\|*"pull request id it names cannot be read"*) pass ;; *) fail "#4599 a node passed as a plain field to /graphql, which gh sends as no variable, is not refused: $got" ;; esac
got="$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f 'variables={\"id\":\"PR_kwDOA1\"}'")"
case "$got" in 0\|untold\|*"pull request id it names cannot be read"*) pass ;; *) fail "#4599 variables sent to /graphql as one string, which nothing here reads, are not refused: $got" ;; esac
eq "$(untold "$PR_NODE" "" "gh api /graphql -f query='mutation(\$input: MergePullRequestInput!) { mergePullRequest(input: \$input) { clientMutationId } }' -f 'variables[input][pullRequestId]=PR_kwDOA1'")" "1|graphql||" "#4599 a whole input written under variables[input] is read for /graphql"
eq "$(untold "$PR_NODE" "" "$GQL_VAR")" "1|graphql|d4e5f6|" "#4599 control: the bare word still takes a plain field as a variable"

# Every mutation that merges is refused at an address nothing places, and so is a body that only
# names one, since what stands at that address and how it reads the body are both unknown.
got="$(untold "" "" "gh api graphql/ -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'")"
case "$got" in 0\|untold\|*"https://api.github.com/graphql/"*) pass ;; *) fail "#4599 auto merge turned on at an address nothing places is not refused: $got" ;; esac
got="$(untold "" "" "gh api GRAPHQL -f query='query { viewer { login } }' -f note=mergePullRequest")"
case "$got" in 0\|untold\|*"https://api.github.com/GRAPHQL"*) pass ;; *) fail "#4599 a body naming the mutation outside its query, at an address nothing places, is not refused: $got" ;; esac
# The harmless side: a read is no merge at any address, and neither is a body that names the
# mutation where the address is plainly no GraphQL endpoint.
ADDR_LOOK="-f query='query { repository(owner: \"acme\", name: \"widget\") { pullRequest(number: 7) { mergeable } } }'"
for a in /graphql https://api.github.com/graphql GRAPHQL graphql/ %67raphql "'graphql;x'" "'graphql\\'" "--hostname ghe.example.invalid graphql"; do
  eq "$(untold "" "" "gh api $a $ADDR_LOOK")" "1|||" "#4599 control: a read sent to [$a] is no merge"
done
eq "$(untold "" "" "gh api repos/acme/widget/issues -f title=x -f body='it should call mergePullRequest'")" "1|||" "#4599 control: an issue naming the mutation, sent where no GraphQL endpoint stands, is no merge"
eq "$(untold "" "" "gh api -X PATCH repos/graphql/graphql-js -f description='a client, with no mutation named'")" "1|||" "#4599 control: a write to a repository whose name starts with the word graphql, naming no merge, is no merge"
eq "$(untold "" "" "gh api 'repos/acme/widget/pulls/7/merge?x=1'")" "1|||" "#4599 control: a GET of the merge endpoint with a query string is no merge"
eq "$(untold "" "" "gh api 'repos/acme/widget/pulls/7/./merge'")" "1|||" "#4599 control: a GET of a merge endpoint nothing places is no merge"
# gh fills {owner}, {repo} and {branch}, and their :name forms, in from the checkout before it
# sends the call, so an address holding one anywhere but repos/{owner}/{repo} ends wherever that
# checkout says: on a branch named graphql, {branch} is GitHub's GraphQL address.
for a in "'{branch}'" ":branch" "'/{branch}'" "'gra{branch}'" "'{repo}'" "'{owner}'"; do
  got="$(untold "$PR_NODE" "" "gh api $a $ADDR_DOC")"
  case "$got" in 0\|untold\|*"nothing here can place"*) pass ;; *) fail "#4599 a merge mutation sent to the placeholder address [$a] is not refused as an address nothing here can place: $got" ;; esac
done
for a in "repos/acme/widget/pulls/7/{branch}" "repos/acme/widget/pulls/{branch}/merge" "repos/acme/{branch}/pulls/7/merge" "repos/acme/widget/pulls/7/{repo}" "repos/acme/widget/pulls/{branch}" "repos/acme/widget/pulls/:branch"; do
  got="$(untold "" "" "gh api -X PUT '$a' -f merge_method=squash")"
  case "$got" in 0\|untold\|*"https://api.github.com/$a"*) pass ;; *) fail "#4599 a PUT of [$a], which the checkout may make a merge endpoint, is not refused as an address nothing here can place: $got" ;; esac
done
# The same call holding none of a merge's words: the word is what the checkout fills in, or is
# written with an escape or in other capitals, and the call is read all the same.
for a in "repos/acme/widget/pulls/7/{repo}" "repos/acme/widget/pulls/7/%6Derge" "repos/acme/widget/pulls/7/MERGE" "repos/acme/widget/pulls/7/mERGE" "repos/acme/widget/pulls/7/%4D%45%52%47%45" "repos/acme/widget/pulls/7/{branch}" "repos/acme/widget/pulls/7/:branch" "repos/acme/widget/pulls/7/{owner}" "repos/acme/widget/pulls/{branch}"; do
  got="$(untold "" "" "gh api -X PUT '$a'")"
  case "$got" in 0\|untold\|*"https://api.github.com/$a"*) pass ;; *) fail "#4599 a PUT of [$a], which holds none of a merge's words and may be a merge endpoint, is not refused as an address nothing here can place: $got" ;; esac
  if mt_is_pr_merge "gh api -X PUT '$a'" && mt_runs_merge "gh api -X PUT '$a'"; then pass; else fail "#4599 a PUT of [$a], which holds none of a merge's words, is not read as a merge by both questions"; fi
  eq "$(untold "" "" "gh api '$a'")" "1|||" "#4599 control: a GET of [$a] is no merge"
done
for call in "gh api --method PUT 'repos/acme/widget/pulls/7/{repo}'" "gh api 'repos/acme/widget/pulls/7/{repo}' -f sha=a1b2c3" "gh api --method PUT repos/acme/widget/pulls/7/%6Derge" "gh api repos/acme/widget/pulls/7/%6Derge -f sha=a1b2c3"; do
  got="$(untold "" "" "$call")"
  case "$got" in 0\|untold\|*"nothing here can place"*) pass ;; *) fail "#4599 [$call], which holds none of a merge's words and is no GET, is not refused as an address nothing here can place: $got" ;; esac
done
eq "$(untold "" "" "gh api -X PUT 'repos/{owner}/{repo}/issues/7/labels' -f 'labels[]=bug'")" "1|||" "#4599 control: a PUT to a path in the checkout's repository that names no merge is no merge"
eq "$(untold "" "" "gh api -X PATCH 'repos/{owner}/{repo}' -f description=x")" "1|||" "#4599 control: a change to the checkout's repository, whose address ends in a placeholder, is no merge"
eq "$(untold "" "" "gh api -X POST 'repos/acme/widget/issues/7/comments' -f body='100%25 done'")" "1|||" "#4599 control: a comment holding an escape, sent where no merge endpoint stands, is no merge"
eq "$(untold "" "" "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'")" "1|rest||" "#4599 control: gh's placeholders for the repository, where gh's own form has them, are read as before"
eq "$(untold "" "" "gh api -X PUT 'repos/:owner/:repo/pulls/7/merge'")" "1|rest||" "#4599 control: and so are their :name forms"
eq "$(untold "" "" "gh api -X PATCH 'repos/{owner}/{repo}' -f allow_merge_commit=false")" "1|||" "#4599 control: a change to the checkout's repository that names the word merge is no merge"
eq "$(untold "" "" "gh api -X DELETE 'repos/{owner}/{repo}/git/refs/heads/{branch}' -f note=merged")" "1|||" "#4599 control: deleting the checkout's branch is no merge"
# A whole address is where gh sends the call whatever --hostname says, so the repository is the
# address's own.
eq "$(mt_repo_flag "gh api --hostname ghe.example.invalid -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge")" "acme/widget" "#4599 a whole address names its own host, whatever --hostname says"
eq "$(mt_repo_flag "gh api --hostname ghe.example.invalid -X PUT repos/acme/widget/pulls/7/merge")" "ghe.example.invalid/acme/widget" "#4599 control: --hostname still names the host of an address written without one"
eq "$(mt_pr_number "gh api -X PUT 'repos/acme/widget/pulls/7/merge?x=1'")" "7" "#4599 a merge endpoint with a query string names its number"
eq "$(mt_repo_flag "gh api -X PUT 'repos/acme/widget/pulls/7/merge?x=1'")" "acme/widget" "#4599 and its repository"

# The real gh, asked where it sends each spelling above. Every connection is handed to a proxy on
# a closed local port, so no request leaves this machine; what is sent is a read, with a token
# that is none, and a merge endpoint is asked with GET. gh logs the request before it connects.
# A guard or a stand in for gh is a script, and the real one is a program.
ADDR_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mt-addr.XXXXXX")"
ADDR_CLOSED="http://127.0.0.1:1"
# gh asks git for the checkout's branch and remote, so git's own folder is on the path it is given.
addr_git="$(command -v git 2>/dev/null)"; addr_git="${addr_git%/*}"
real_gh=""
IFS=: read -r -a addr_path <<<"${PATH:-}"
for d in "${addr_path[@]}"; do
  [ -n "$d" ] && [ -f "$d/gh" ] && [ -x "$d/gh" ] || continue
  [ "$(LC_ALL=C head -c 2 "$d/gh" 2>/dev/null | LC_ALL=C tr -d '\000')" = "#!" ] && continue
  real_gh="$d/gh"; break
done
gh_asks() {  # gh api's arguments ; prints what the real gh logs of the request it makes
  ( cd "$ADDR_DIR" && env -i PATH="/usr/bin:/bin${addr_git:+:$addr_git}" HOME="$ADDR_DIR" GH_CONFIG_DIR="$ADDR_DIR/gh" \
      GH_TOKEN=not-a-token GH_ENTERPRISE_TOKEN=not-a-token GH_NO_UPDATE_NOTIFIER=1 GH_PROMPT_DISABLED=1 \
      NO_COLOR=1 GH_DEBUG=api HTTPS_PROXY="$ADDR_CLOSED" HTTP_PROXY="$ADDR_CLOSED" ALL_PROXY="$ADDR_CLOSED" \
      "$real_gh" api "$@" 2>&1 </dev/null )
}
gh_sent_to() { printf '%s\n' "$1" | sed -n 's/^\* Request to //p' | sed -n 1p; }
addr_unmeasured=""
if [ -z "$real_gh" ]; then
  addr_unmeasured="no gh that is a program is on PATH"
else
  # Asked first of a host that does not exist: only a gh that hands its connection to the closed
  # proxy is asked about GitHub's own address after it.
  probe="$(gh_asks --hostname ghe.example.invalid graphql -f 'query=query{__typename}')"
  case "$probe" in
    *"Request to https://ghe.example.invalid/api/graphql"*"proxyconnect"*"127.0.0.1:1: connect: connection refused"*) ;;
    *) addr_unmeasured="$real_gh did not log its request and stop at the closed proxy $ADDR_CLOSED when asked about a host that does not exist ($(printf '%s' "$probe" | tail -1))" ;;
  esac
fi
if [ -n "$addr_unmeasured" ]; then
  echo "SUITE-PART-UNMEASURED #4599: where the real gh sends each spelling of a gh api address, because $addr_unmeasured"
else
  n_asked=0
  while IFS='|' read -r a_kind a_flags a_addr a_url a_reads; do
    [ -n "$a_kind" ] || continue
    n_asked=$((n_asked + 1))
    [ "$a_flags" = "-" ] && a_flags=""
    # shellcheck disable=SC2086 # the flags are two words by design
    case "$a_kind" in
      g) out="$(gh_asks $a_flags "$a_addr" -f 'query=query{__typename}')" ;;
      *) out="$(gh_asks $a_flags "$a_addr")" ;;
    esac
    eq "$(gh_sent_to "$out")" "$a_url" "#4599 the real gh's request for [$a_flags $a_addr]"
    case "$out" in
      *"127.0.0.1:1: connect: connection refused"*) pass ;;
      *) fail "#4599 the real gh's request for [$a_flags $a_addr] did not stop at the closed proxy: $(printf '%s' "$out" | tail -1)" ;;
    esac
  done <<ADDR
$ADDR_ROWS
ADDR
  eq "$n_asked" "$n_addr" "#4599 the real gh was asked about every row the reader was"
  # Which fields gh sends as variables, which the reader's reading of a node rests on.
  out="$(gh_asks graphql -f 'query=query($a:String){__typename}' -f a=1 -f 'variables[b]=2')"
  case "$out" in *'GraphQL variables: {"a":"1","variables":{"b":"2"}}'*) pass ;; *) fail "#4599 the real gh no longer sends every field of the bare word graphql as a variable: $out" ;; esac
  out="$(gh_asks /graphql -f 'query=query($a:String){__typename}' -f a=1 -f 'variables[b]=2' -f 'variables[input][c]=3')"
  case "$out" in *'GraphQL variables: {"b":"2","input":{"c":"3"}}'*) pass ;; *) fail "#4599 the real gh no longer sends only the fields under variables[...] as variables for /graphql: $out" ;; esac
  out="$(gh_asks /graphql -f 'query=query{__typename}' -f 'variables[id]=A' -f 'variables=B')"
  case "$out" in *"Request to"*) fail "#4599 the real gh now sends a call that writes variables both ways, which the reader takes as one it refuses to send: $out" ;; *) pass ;; esac
  # What gh fills in for a placeholder, asked in a throwaway checkout whose branch is named
  # graphql and whose repository is named merge.
  if git -C "$ADDR_DIR" init -q -b graphql >/dev/null 2>&1 \
    && git -C "$ADDR_DIR" remote add origin https://github.com/acme/merge.git >/dev/null 2>&1; then
    eq "$(gh_sent_to "$(gh_asks '{branch}' -f 'query=query{__typename}')")" "https://api.github.com/graphql" "#4599 the real gh's request for [{branch}] on a branch named graphql"
    eq "$(gh_sent_to "$(gh_asks ':branch' -f 'query=query{__typename}')")" "https://api.github.com/graphql" "#4599 the real gh's request for [:branch] on a branch named graphql"
    eq "$(gh_sent_to "$(gh_asks 'gra{branch}' -f 'query=query{__typename}')")" "https://api.github.com/gragraphql" "#4599 the real gh fills a placeholder in the middle of a word"
    eq "$(gh_sent_to "$(gh_asks '{repo}')")" "https://api.github.com/merge" "#4599 the real gh's request for [{repo}] in a repository named merge"
    eq "$(gh_sent_to "$(gh_asks 'repos/acme/widget/pulls/7/{repo}')")" "https://api.github.com/repos/acme/widget/pulls/7/merge" "#4599 the real gh's request for a merge endpoint whose last word is [{repo}]"
    eq "$(gh_sent_to "$(gh_asks 'repos/{owner}/{repo}/pulls/7/merge')")" "https://api.github.com/repos/acme/merge/pulls/7/merge" "#4599 the real gh's request for gh's own form of the checkout's repository"
    # A branch's name may hold slashes, and gh keeps them.
    if git -C "$ADDR_DIR" symbolic-ref HEAD refs/heads/7/merge >/dev/null 2>&1; then
      eq "$(gh_sent_to "$(gh_asks 'repos/acme/widget/pulls/{branch}')")" "https://api.github.com/repos/acme/widget/pulls/7/merge" "#4599 the real gh's request for [pulls/{branch}] on a branch named 7/merge"
    else
      echo "SUITE-PART-UNMEASURED #4599: what the real gh fills in for a branch whose name holds a slash, because git could not name the throwaway checkout's branch 7/merge in $ADDR_DIR"
    fi
  else
    echo "SUITE-PART-UNMEASURED #4599: what the real gh fills in for a placeholder in a gh api address, because git could not make a throwaway checkout on a branch named graphql in $ADDR_DIR"
  fi
fi
rm -rf "$ADDR_DIR"
rm -rf "$NODE_DIR"

# With no python3, a gh api call naming a merge cannot be told from a read, so it is answered as a
# merge and every gate refuses by naming the reader, rather than letting it through as nothing (L490).
if nopy mt_is_pr_merge "gh api -X PUT repos/acme/widget/pulls/7/merge" >/dev/null; then pass; else
  fail "#1181 with no python3 an API merge read as no merge at all"; fi
if nopy mt_is_pr_merge "gh api repos/acme/widget/issues/7" >/dev/null; then
  fail "#1181 with no python3 a gh api call naming no merge was read as one"; else pass; fi
# And the reader is the selector file too: without it the merge's own words cannot be read.
if ( MT_SELECTOR="$nopy_root/no-such-selector.py"; mt_reader_missing ); then pass; else
  fail "#1181 with lib/merge-selector.py missing the library does not report its reader as missing"; fi
case "$( MT_SELECTOR="$nopy_root/no-such-selector.py"; mt_reader_absent_why )" in
  *merge-selector.py*) pass ;;
  *) fail "#1181 the sentence about an absent merge-selector.py does not name it" ;;
esac

# EVERY MERGE GATE asks it. A gate that judges a merge by mt_pr_number without asking first would judge
# an API merge it cannot name as the current branch's pull request, so each one is listed from the
# hooks block, not by hand (L96), and must call mt_api_merge_untold before its first mt_pr_number.
. "$HOOK_DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
. "$HOOK_DIR/lib/merge-gates.sh"
merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
case "$merge_gates" in *block-red-merge.sh*) pass ;; *) fail "#1181 control: the hooks block lists no block-red-merge.sh as a merge gate: [$merge_gates]" ;; esac
while IFS= read -r h; do
  [ -n "$h" ] || continue
  ask="$(grep -n 'mt_api_merge_untold "\$command"' "$HOOK_DIR/$h" | awk -F: 'NR == 1 { print $1 }')"
  first="$(grep -n 'mt_pr_number "\$command"' "$HOOK_DIR/$h" | awk -F: 'NR == 1 { print $1 }')"
  if [ -n "$ask" ] && { [ -z "$first" ] || [ "$ask" -lt "$first" ]; }; then pass; else
    fail "#1181 $h judges a merge without asking mt_api_merge_untold before its first mt_pr_number"; fi
done <<< "$merge_gates"
# And none of them is registered behind an `if` filter: Claude Code then runs it only for commands the
# filter names, and `Bash(gh pr merge*)` kept block-red-merge.sh and the changelog gate from ever
# seeing an API merge, or the changelog gate a repo's own merge tool, whatever their recogniser said.
behind_if="$(jq -r '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | select(.if != null) | .command' "$SETTINGS_FILE" 2>/dev/null \
  | sed 's#.*/##' | sort -u)"
filtered=""
while IFS= read -r h; do
  [ -n "$h" ] || continue
  case $'\n'"$merge_gates"$'\n' in *$'\n'"$h"$'\n'*) filtered+="$h " ;; esac
done <<< "$behind_if"
eq "$filtered" "" "#1181 no merge gate is registered behind an if filter narrower than its recogniser"
rm -rf "$NO_GH"

# With no python3 nothing reads a GraphQL document gh api takes from a file (#4360), so the call is
# answered as a merge, as a gh api call naming a merge is, and a gate refuses it by naming the
# missing reader. The folder is the session's, which is what asks for the file to be read.
out="$(nopy mt_runs_merge "gh api graphql -F query=@look.graphql" "$nopy_root")"; rc=$?
eq "$rc" "0" "#4360 with no python3 a document from a file is answered as a merge: $out"
out="$(nopy mt_runs_merge "gh api graphql -f query='query { viewer { login } }'" "$nopy_root")"; rc=$?
eq "$rc" "1" "#4360 control: with no python3 a document written in the command, naming no merge, is none: $out"

rm -rf "$nopy_root"

echo "merge-target: where a gate looked for the pull request (#470)"

# One vocabulary for every gate that has to say where it looked, so a pull request looked for in
# the wrong repository reads the same whichever gate reports it (L11, L605). block-red-merge.sh
# wrote these sentences inline; a second gate needing them is a second copy that drifts (L613).
eq "$(mt_searched_repo "other/repo" "acme/widget" "/tmp/x")" "other/repo" "the command's own repository is what was searched"
eq "$(mt_searched_repo "" "acme/widget" "/tmp/x")" "acme/widget" "with no repository named, the directory's"
eq "$(mt_searched_repo "" "" "/tmp/x")" "the repository gh resolves from /tmp/x" "with neither, gh's own resolution"
if [ -n "$(mt_searched_why "other/repo" "acme/widget" "/tmp/x")" ]; then pass; else
  fail "the reason the named repository was searched is empty"; fi
case "$(mt_searched_why "" "acme/widget" "/tmp/x")" in
  *"/tmp/x"*) pass ;;
  *) fail "the reason the directory's repository was searched does not name the directory" ;;
esac
eq "$(mt_pr_label "26")" "pull request #26" "a numbered pull request"
eq "$(mt_pr_label "")" "pull request for the current branch" "no number named"

echo "merge-target: the checkout under a project directory (#344)"

# The walk that finds a checkout from a directory is the SAME question the issue
# review's duplicate check has to answer before it can ask gh anything, and that
# check had an assumption of its own instead: it ran gh in the project directory
# and gave up when that directory was not a checkout, which in PET it never is,
# so the check had never once run there (claude-config#344). One named predicate
# rather than a second copy of the walk, and the executed mode below is how a
# caller that cannot source bash reaches it.
eq "$(mt_checkout_dir "$root/plain")" "$root/plain" "the directory is itself the checkout"
eq "$(mt_checkout_dir "$root/parent")" "$root/parent/pet" "the checkout is one level down"
eq "$(mt_checkout_dir "$root/deep/a/b")" "$root/deep" "the checkout is above the directory"

# No checkout anywhere: the directory itself, unchanged. The caller still gets
# something it can run in, and the refusal stays where the caller can report it
# in its own words rather than being turned into a wrong answer here.
mkdir -p "$root/bare"
eq "$(mt_checkout_dir "$root/bare")" "$root/bare" "no checkout anywhere leaves the directory alone"

# TWO checkouts under one directory: refuse to guess. The old walk returned whichever the glob
# yielded first, which is a lookup answering ANY where it needs exactly ONE (L521), and addressing
# something by its position measures whatever happens to occupy that position (L237). It matters
# because the issue review now resolves its repository this way: the wrong answer is not an odd
# place to look, it is another project's issue numbers stamped onto this project's findings, and
# match-open-issues.py is built on a wrong "already #N" being worse than none (claude-config#346).
mkdir -p "$root/two/alpha/.git" "$root/two/beta/.git"
eq "$(mt_checkout_dir "$root/two")" "$root/two" "two sibling checkouts resolve to neither"

# And the candidates are readable, so a caller refusing can NAME what it found rather than
# reporting the generic "nothing answered" that would otherwise stand in for this (L11).
eq "$(mt_checkout_candidates "$root/two" | sort | tr '\n' ' ')" "$root/two/alpha $root/two/beta " \
  "both candidates are listed"
# One candidate is still one: the list is not a way of re-introducing the guess.
eq "$(mt_checkout_candidates "$root/parent")" "$root/parent/pet" "a single candidate is listed alone"
eq "$(mt_checkout_candidates "$root/bare")" "" "no candidates where there is no checkout"

# The ancestor walk still WINS over the ambiguity, because a directory inside a checkout is not
# ambiguous at all: it belongs to the checkout above it whatever its children look like.
mkdir -p "$root/deep/two/alpha/.git" "$root/deep/two/beta/.git"
eq "$(mt_checkout_dir "$root/deep/two")" "$root/deep" "a directory inside a checkout is not ambiguous"

# The executed mode. One implementation with two callers, because the other
# caller is Python: a second copy of this walk in another language is two rules
# that drift silently, each passing its own suite (L263, L370).
eq "$(bash "$HOOK_DIR/lib/merge-target.sh" checkout-dir "$root/parent")" "$root/parent/pet" \
  "the executed mode answers what the function answers"
eq "$(bash "$HOOK_DIR/lib/merge-target.sh" checkout-candidates "$root/two" | sort | tr '\n' ' ')" \
  "$root/two/alpha $root/two/beta " "the candidates are reachable from the executed mode too"

# And SOURCING stays inert. Both merge gates source this file, and a dispatch
# that ran on the way in would run with whatever positional arguments the gate
# happened to be holding.
sourced_noise="$(bash -c '. "$1" checkout-dir /tmp; :' _ "$HOOK_DIR/lib/merge-target.sh" 2>&1)"
eq "$sourced_noise" "" "sourcing the file prints nothing and runs nothing"

# An argument it cannot serve is refused, never answered with the default scope:
# a run about the wrong thing looks exactly like a run about the right one (L320).
if bash "$HOOK_DIR/lib/merge-target.sh" nonsense "$root/parent" >/dev/null 2>&1; then
  fail "an unknown subcommand was accepted"
else pass; fi

echo "merge-target: which repo"

( cd "$root/plain" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
eq "$(cd "$root/plain" && mt_remote_slug)" "acme/widget" "https remote"
( cd "$root/plain" && git remote set-url origin "git@github.com:acme/widget.git" )
eq "$(cd "$root/plain" && mt_remote_slug)" "acme/widget" "ssh remote"

echo "merge-target: is this answer about the right pull request"

RIGHT='{"url":"https://github.com/acme/widget/pull/7"}'
WRONG='{"url":"https://github.com/someone/else/pull/7"}'

if mt_usable_answer "$RIGHT" "acme/widget"; then pass; else fail "an answer about the right repo was rejected"; fi
# The whole point: verifying one pull request and merging another is the mistake
# these gates exist to stop (L70).
if mt_usable_answer "$WRONG" "acme/widget"; then fail "an answer about another repo was accepted"; else pass; fi
if mt_usable_answer "" "acme/widget"; then fail "an empty answer was accepted"; else pass; fi
# A repo with no GitHub origin has no identity to compare against, so the
# identity half is skipped rather than blocking every such repo.
if mt_usable_answer "$WRONG" ""; then pass; else fail "a repo with no parseable remote was blocked"; fi
# A prefix match is not a repo match: acme/widget must not accept acme/widgets.
if mt_usable_answer '{"url":"https://github.com/acme/widgets/pull/7"}' "acme/widget"; then
  fail "a repo whose name merely starts the same was accepted"
else pass; fi

rm -rf "$root"

echo "merge-target: mt_pr_view asks for the other accounts only when the active one cannot answer (claude-config#1014)"
# `gh auth status` checks every logged in account's token with a request each (3 on the personal
# MacBook, measured 2026-10-09), and merge-when-ready.sh reads the pull request every minute, so
# listing the accounts before the active one has even been tried spent them on every look.
ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s|%s\n' "${GH_TOKEN:-active}" "$*" >> "$MT_GH_LOG"
case "$*" in
  "auth status"*) printf 'Logged in to github.com account other1 (keyring)\n' ;;
  "auth token -u other1") printf 'tok-other1\n' ;;
  "pr view"*)
    if [ -z "${GH_TOKEN:-}" ] && [ -e "$MT_GH_ACTIVE_FAILS" ]; then echo "GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)" >&2; exit 1; fi
    printf '{"number":7,"state":"OPEN","url":"https://github.com/acme/widget/pull/7"}\n' ;;
  *) exit 3 ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log" MT_GH_ACTIVE_FAILS="$ghstub/active-fails"
: > "$MT_GH_LOG"
got="$(PATH="$ghstub:$PATH" mt_pr_view 7 "number,state,url" acme/widget acme/widget)"
eq "$(printf '%s' "$got" | jq -r '.found')" "true" "the active account's answer is used"
eq "$(grep -c 'pr view' "$MT_GH_LOG")" "1" "the stub gh was asked for the pull request once"
eq "$(grep -c 'auth status' "$MT_GH_LOG")" "0" "and the other accounts are never listed when the active one answers"
: > "$MT_GH_LOG"; : > "$MT_GH_ACTIVE_FAILS"
got="$(PATH="$ghstub:$PATH" mt_pr_view 7 "number,state,url" acme/widget acme/widget)"
eq "$(printf '%s' "$got" | jq -r '.found, .account' | tr '\n' ' ')" "true other1 " "when the active account cannot see it, another account's answer is used"
eq "$(grep -c 'auth status' "$MT_GH_LOG")" "1" "and the accounts are listed once, after the active one failed"
eq "$(grep -c '^tok-other1|pr view' "$MT_GH_LOG")" "1" "and the pull request is asked again with that account's token"
# Under set -u, as merge-when-ready.sh runs it, with no other account to try: a clean "not found",
# never a shell error about an empty list (L486).
cat > "$ghstub/gh-none" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  "auth status"*) exit 1 ;;
  *) echo "GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)" >&2; exit 1 ;;
esac
EOS
mkdir -p "$ghstub/none"; mv "$ghstub/gh-none" "$ghstub/none/gh"; chmod +x "$ghstub/none/gh"
got="$(set -u; PATH="$ghstub/none:$PATH" mt_pr_view 7 "number,state,url" acme/widget acme/widget 2>&1)"
eq "$(printf '%s' "$got" | jq -r '.found, .notFound' 2>/dev/null | tr '\n' ' ')" "false true " "under set -u with no other account, it answers not found rather than failing"
rm -rf "$ghstub"

echo "merge-target: mt_pr_view asks other accounts only when the answer can mean the repository is hidden (claude-config#1173)"
# "no pull requests found for branch" and "Could not resolve to a PullRequest" are answers GitHub
# can only give about a repository the account CAN see, so no other account can change them, and
# asking each one cost about 2 s per read (8 samples, 2026-10-13). "Could not resolve to a
# Repository" and a 404 are what a repository only another account can see looks like (measured
# 2026-08-30 on nursedexapp/nursedex), so those still go on to the other accounts. The active
# account's error text below is gh's own, captured from the real gh on 2026-10-13.
ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s|%s\n' "${GH_TOKEN:-active}" "$*" >> "$MT_GH_LOG"
case "$*" in
  "auth status"*) printf 'Logged in to github.com account other1 (keyring)\n' ;;
  "auth token -u other1") printf 'tok-other1\n' ;;
  "pr view"*)
    if [ -z "${GH_TOKEN:-}" ]; then cat "$MT_GH_ACTIVE_ERR" >&2; exit 1; fi
    if [ -s "$MT_GH_OTHER_ERR" ]; then cat "$MT_GH_OTHER_ERR" >&2; exit 1; fi
    printf '{"number":7,"state":"OPEN","url":"https://github.com/acme/widget/pull/7"}\n' ;;
  *) exit 3 ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log" MT_GH_ACTIVE_ERR="$ghstub/active-err" MT_GH_OTHER_ERR="$ghstub/other-err"
# One row per answer: the active account's error, then whether the other accounts are asked.
while IFS='|' read -r want_others active_err; do
  : > "$MT_GH_LOG"; : > "$MT_GH_OTHER_ERR"
  printf '%s\n' "$active_err" > "$MT_GH_ACTIVE_ERR"
  got="$(PATH="$ghstub:$PATH" mt_pr_view "" "number,state,url" acme/widget "")"
  asked="$(grep -c 'auth status' "$MT_GH_LOG")"
  if [ "$want_others" = final ]; then
    eq "$asked" "0" "[$active_err] is final: the other accounts are not listed"
    eq "$(grep -c '^tok-' "$MT_GH_LOG")" "0" "[$active_err] is final: no other account's token asks again"
    eq "$(printf '%s' "$got" | jq -r '[.found, .notFound, .error, .wrongRepo] | map(tostring) | join(" ")')" "false true  " "[$active_err] answers not found, with no error"
  else
    eq "$asked" "1" "[$active_err] can mean the repository is hidden: the other accounts are listed"
    eq "$(printf '%s' "$got" | jq -r '.found, .account' | tr '\n' ' ')" "true other1 " "[$active_err] and the account that can see it answers"
  fi
done <<'ROWS'
final|no pull requests found for branch "fix/1173-no-pr-yet"
final|GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)
others|GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)
others|gh: Not Found (HTTP 404)
others|Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host
ROWS
# Failure paths. The active account cannot see the repository and the other account's read fails in
# transit: not found must not be claimed, because nobody who could see the repository answered.
: > "$MT_GH_LOG"
printf '%s\n' "GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)" > "$MT_GH_ACTIVE_ERR"
printf '%s\n' 'Post "https://api.github.com/graphql": read: connection reset by peer' > "$MT_GH_OTHER_ERR"
got="$(PATH="$ghstub:$PATH" mt_pr_view "" "number,state,url" acme/widget "")"
eq "$(printf '%s' "$got" | jq -r '[.found, .notFound] | map(tostring) | join(" ")')" "false false" "a hidden repository whose other account then fails is not reported as not found"
eq "$(printf '%s' "$got" | jq -r '.error')" 'Post "https://api.github.com/graphql": read: connection reset by peer' "and it carries the other account's error"
# And the other way round: the active account's transport failure is never final, and another
# account's "no pull requests found" ends the walk there, still not claiming not found, because the
# active account's failure is unexplained.
: > "$MT_GH_LOG"
printf '%s\n' 'Post "https://api.github.com/graphql": read: connection reset by peer' > "$MT_GH_ACTIVE_ERR"
printf '%s\n' 'no pull requests found for branch "fix/1173-no-pr-yet"' > "$MT_GH_OTHER_ERR"
got="$(PATH="$ghstub:$PATH" mt_pr_view "" "number,state,url" acme/widget "")"
eq "$(printf '%s' "$got" | jq -r '[.found, .notFound] | map(tostring) | join(" ")')" "false false" "an unexplained failure from the active account still keeps not found from being claimed"
rm -rf "$ghstub"

echo "merge-target: mt_gh_transient tells a GitHub that did not answer from one that refused (claude-config#1061)"

# Worth asking again: the transport failed, or GitHub's own server did. The first two are the
# errors measured on 2026-10-09 reading the compare, word for word as gh printed them.
for e in \
  'Get "https://api.github.com/repos/a/b/compare/main...x": net/http: TLS handshake timeout' \
  'Get "https://api.github.com/repos/a/b/compare/main...x": read tcp 10.0.0.2:51234->140.82.112.6:443: read: connection reset by peer' \
  'Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host' \
  'read tcp 10.0.0.2:51234->140.82.112.6:443: i/o timeout' \
  'Post "https://api.github.com/graphql": EOF' \
  'HTTP 502: Bad Gateway (https://api.github.com/graphql)' \
  'gh: Server Error (HTTP 500)' \
  'HTTP 503: Service Unavailable' \
  'GraphQL: Something went wrong while executing your query. Please include `ABCD:1234` when reporting this issue.'; do
  if mt_gh_transient "$e"; then pass; else fail "a transport or server failure was not worth asking again: $e"; fi
done
# Believed the first time: GitHub answered, and the answer was no. Unknown is never retried (L35).
for e in \
  'gh: Not Found (HTTP 404)' \
  'GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)' \
  'HTTP 401: Bad credentials (https://api.github.com/graphql)' \
  'GraphQL: Pull request is not mergeable (mergePullRequest)' \
  'gh: Validation Failed (HTTP 422)' \
  'gh printed nothing' \
  ''; do
  if mt_gh_transient "$e"; then fail "an answer GitHub gave was treated as worth asking again: [$e]"; else pass; fi
done

echo "merge-target: mt_unfinished_runs reads every page of a commit's workflow runs (claude-config#1087)"
# gh api --paginate prints one object per page, so an unfinished run on the second page must still
# be seen, and an answer that is not the list is not an empty one.
ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MT_GH_LOG"
case "$MT_RUNS_MODE" in
  pages) printf '%s\n' '{"total_count":2,"workflow_runs":[{"name":"Fast","status":"completed"}]}' '{"total_count":2,"workflow_runs":[{"name":"CI","status":"pending"}]}' ;;
  done) printf '%s\n' '{"total_count":1,"workflow_runs":[{"name":"CI","status":"completed"}]}' ;;
  failed) printf '%s\n' '{"total_count":3,"workflow_runs":[{"id":41,"name":"tests","status":"completed","conclusion":"failure","run_attempt":1},{"id":42,"name":"lint","status":"completed","conclusion":"success","run_attempt":1}]}' '{"total_count":3,"workflow_runs":[{"id":43,"name":"tests","status":"completed","conclusion":"failure","run_attempt":2}]}' ;;
  junk) printf '%s\n' '{"message":"Not Found"}' ;;
  empty) ;;
  reset) echo 'read tcp 10.0.0.2:1->140.82.112.6:443: read: connection reset by peer' >&2; exit 1 ;;
  forbidden) echo 'gh: Resource not accessible by integration (HTTP 403)' >&2; exit 1 ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log"
for mode in pages done failed junk empty reset forbidden; do
  : > "$MT_GH_LOG"
  MT_RUNS_MODE="$mode" PATH="$ghstub:$PATH" mt_unfinished_runs acme/widget abc123 ""; rc=$?
  case "$mode" in
    pages) eq "$rc|$MT_RUNS_PENDING" "0|CI (pending)" "an unfinished run on the second page is seen" ;;
    done) eq "$rc|$MT_RUNS_PENDING|$MT_RUNS_FAILED" "0||" "every run finished reads as nothing pending and nothing failed" ;;
    # The completed failed runs, from every page, as id, attempt and name (claude-config#2537).
    failed) eq "$rc|$MT_RUNS_PENDING|$MT_RUNS_FAILED" "0||41	1	tests
43	2	tests" "every completed failed run is listed with its attempt, and no other" ;;
    junk) eq "$rc" "1" "an answer that is not a list of runs is a failed read, not an empty list" ;;
    empty) eq "$rc" "1" "no answer at all is a failed read, not an empty list" ;;
    reset) eq "$rc" "$MT_CONNECT_RC" "a reset connection is asked again, as the connection lost (#1735)" ;;
    forbidden) eq "$rc|$MT_RUNS_ERR" "1|gh: Resource not accessible by integration (HTTP 403)" "a refusal is believed, with GitHub's words" ;;
  esac
done
: > "$MT_GH_LOG"
eq "$(MT_RUNS_MODE=done PATH="$ghstub:$PATH" mt_unfinished_runs acme/widget abc123 "" ; cat "$MT_GH_LOG")" "api repos/acme/widget/actions/runs?head_sha=abc123&per_page=100 --paginate" "asked about that commit, every page"

echo "merge-target: mt_remote_path says what gh said, so a dropped connection can be asked again (claude-config#1096)"
# It printed only present, absent or unknown, so a caller could not tell a dropped connection from a
# refusal and refused on the first. Now it is a reader: 0 answered, 2 transient, MT_CONNECT_RC when
# the network to GitHub failed (#1735), 1 anything else.
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MT_GH_LOG"
case "$MT_PATH_MODE" in
  present) echo '{}' ;;
  absent) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  timeout) echo 'Get "https://api.github.com/repos/acme/widget/contents/x": net/http: TLS handshake timeout' >&2; exit 1 ;;
  forbidden) echo 'gh: Resource not accessible by integration (HTTP 403)' >&2; exit 1 ;;
  silent) exit 1 ;;
  chatty) { echo; echo 'gh: Resource not accessible by integration (HTTP 403)'; awk 'BEGIN { for (i = 1; i <= 20000; i++) print "more detail " i }'; } >&2; exit 1 ;;
esac
EOS
chmod +x "$ghstub/gh"
for mode in present absent timeout forbidden silent chatty; do
  MT_PATH_MODE="$mode" PATH="$ghstub:$PATH" mt_remote_path acme/widget tools/x ""; rc=$?
  case "$mode" in
    present) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "0|present|" "a path that is there is present" ;;
    absent) eq "$rc|$MT_REMOTE_STATE" "0|absent" "gh's own 404 is an answer: absent" ;;
    timeout) eq "$rc|$MT_REMOTE_STATE" "$MT_CONNECT_RC|unknown" "a TLS handshake timeout is unknown and asked again, as the connection (#1735)" ;;
    forbidden) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "1|unknown|gh: Resource not accessible by integration (HTTP 403)" "a refusal is unknown, believed at once, with GitHub's words" ;;
    silent) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "1|unknown|gh exited 1" "a failure gh says nothing about is unknown and not asked again" ;;
    # Its first non blank line, read from an error text far past a pipe buffer: the reader keeps
    # that line and reads on to the end rather than leaving at it (claude-config#1042, L183).
    chatty) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "1|unknown|gh: Resource not accessible by integration (HTTP 403)" "a long error is reported by its first non blank line" ;;
  esac
done

echo "merge-target: mt_api_read keeps what GitHub answered, read by mt_remote_path's rule (claude-config#1529)"
# The merge check reads files, comments and a compare from GitHub, and needs their CONTENT, which
# mt_remote_path throws away. One reader under both, so which answers count as absent and which are
# asked again cannot drift between them (L370).
export MT_GH_LOG="$ghstub/log"
api_out="$ghstub/answer"
for mode in present absent timeout forbidden; do
  : > "$MT_GH_LOG"; printf 'stale' > "$api_out"
  MT_PATH_MODE="$mode" PATH="$ghstub:$PATH" mt_api_read "$api_out" "" -H "Accept: application/vnd.github.raw" "repos/acme/widget/contents/x?ref=abc"; rc=$?
  case "$mode" in
    present) eq "$rc|$MT_READ_STATE|$MT_READ_ERR|$(cat "$api_out")" "0|ok||{}" "an answer lands in the file named" ;;
    absent) eq "$rc|$MT_READ_STATE" "0|absent" "gh's own 404 is an answer: absent" ;;
    timeout) eq "$rc|$MT_READ_STATE" "$MT_CONNECT_RC|unknown" "a TLS handshake timeout is asked again, as the connection (#1735)" ;;
    forbidden) eq "$rc|$MT_READ_STATE|$MT_READ_ERR" "1|unknown|gh: Resource not accessible by integration (HTTP 403)" "a refusal is believed, in GitHub's words" ;;
  esac
done
eq "$(cat "$MT_GH_LOG")" "api -H Accept: application/vnd.github.raw repos/acme/widget/contents/x?ref=abc" "every argument reaches gh api as given"
rm -rf "$ghstub"

echo "merge-target: mt_merge_pin, the one reading of the commit a merge pins (claude-config#1529)"
# block-red-merge.sh read the pin inline; the verification merge check needs the same answer, and a
# second reading is how a flag after a pipe came to count in one gate and not the other (#382, L613).
pin_of(){ ( mt_api_merge_untold "$1" >/dev/null 2>&1; mt_merge_pin "$1"; printf '%s|%s' "$MT_PIN_SHA" "${MT_PIN_BOUNDS:+found}" ); }
eq "$(pin_of "$MERGE 7 --squash --match-head-commit abc123")" "abc123|found" "a pin on the merge itself"
eq "$(pin_of "$MERGE 7 --squash --match-head-commit=abc123")" "abc123|found" "a pin written with ="
eq "$(pin_of "$MERGE 7 --squash")" "|found" "no pin"
eq "$(pin_of "$MERGE 7 --squash 2>&1 | cat --match-head-commit abc123")" "|found" "a flag after a pipe pins nothing"
eq "$(pin_of "gh api -X PUT repos/acme/widget/pulls/7/merge -f sha=abc123")" "abc123|" "the REST merge's sha="
pin_cmd="$MERGE 7 --squash"
mt_api_merge_untold "$pin_cmd" >/dev/null 2>&1; mt_merge_pin "$pin_cmd 2>&1 | tail -1"
eq "$MT_PIN_INV_END" "${#pin_cmd}" "where the invocation ends, for a suggestion that puts the flag on it"

echo "merge-target: mt_retry_read asks again only on a transient failure, inside its deadline (claude-config#1081)"
tries_left=0; calls=0
flaky(){ calls=$((calls + 1)); if [ "$tries_left" -gt 0 ]; then tries_left=$((tries_left - 1)); return 2; fi; return 0; }
refused(){ calls=$((calls + 1)); return 1; }
slept=""; fake_sleep(){ slept="$slept $1"; }
tries_left=1; calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" flaky; eq "$?|$calls|$slept" "0|2| 5" "a read failing once is asked again after one wait, then answers"
tries_left=9; calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" flaky; eq "$?|$calls|$slept" "2|3| 5 5" "a read that keeps failing is tried three times in all, then reported failed"
calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" refused; eq "$?|$calls|$slept" "1|1|" "a refusal is believed the first time"
tries_left=9; calls=0; slept=""
mt_retry_read 3 5 fake_sleep "$SECONDS" "" flaky; eq "$?|$calls|$slept" "2|1|" "no retry is made whose wait would end past the deadline"

echo "merge-target: a sign in GitHub refused is its own outcome, asked again with a fresh token read (claude-config#1615)"
# On 2026-10-23, at load averages up to 342, merge-when-ready.sh 1606 stopped three times on "HTTP 401:
# Requires authentication (https://api.github.com/graphql)", which GitHub answers to a request that
# carried NO token (a token it will not take is "Bad credentials"), and a read seconds later worked.
# gh reads its token from the keyring on every run, so a 401 is asked again, as its own outcome
# (MT_SIGNIN_RC), never as a transport fault and never believed the first time.
for e in \
  'HTTP 401: Requires authentication (https://api.github.com/graphql)' \
  'gh: Requires authentication (HTTP 401)'; do
  mt_gh_read_class "$e"; eq "$?" "$MT_SIGNIN_RC" "a refused sign in is its own outcome: $e"
done
# A token GitHub looked at and refused does not change in seconds, and pr-review.sh has believed it the
# first time since #1161, so it stays an answer to believe.
mt_gh_read_class 'HTTP 401: Bad credentials (https://api.github.com/graphql)'; eq "$?" "1" "bad credentials are believed the first time"
# A transport fault was transient here until claude-config#1735 made every network failure the
# connection outcome; that is tested below, with the shapes measured on this Mac.
mt_gh_read_class 'HTTP 502: Bad Gateway (https://api.github.com/graphql)'; eq "$?" "2" "GitHub's own server failing stays transient"
mt_gh_read_class 'gh: Not Found (HTTP 404)'; eq "$?" "1" "an answer GitHub gave is believed"
mt_gh_read_class ''; eq "$?" "1" "an empty error is believed"
eq "$MT_SIGNIN_RC" "6" "the sign in outcome is 6, a code no reader or caller already gives a meaning"

echo "merge-target: a GitHub this Mac could not connect to is its own outcome, asked again (claude-config#1675)"
# On 2026-10-24 merge-when-ready.sh stopped #1640 at 41m 36s on "could not read pull request #1640 ...
# (error connecting to api.github.com). Nothing was merged." with no retry line. That is what gh prints
# when it could not reach the host at all, with no HTTP status (gh 2.89 carries "error connecting to
# %s", then "check your internet connection or https://githubstatus.com"), and none of
# mt_gh_transient's transport words appear in it, so it was believed the first time. It is now its own
# outcome (L35), asked again by the same loop, and said as such when it outlasts the tries (L11).
CONNECT_ERR=$'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com'
mt_gh_read_class "$CONNECT_ERR"; eq "$?" "${MT_CONNECT_RC:-unset}" "a connection gh could not make is its own outcome"
mt_gh_read_class 'error connecting to api.github.com'; eq "$?" "${MT_CONNECT_RC:-unset}" "its first line alone is read the same"
eq "${MT_CONNECT_RC:-unset}" "7" "the connection outcome is 7, a code no reader or caller already gives a meaning"
mt_gh_read_class 'HTTP 401: Requires authentication (https://api.github.com/graphql)'; eq "$?" "$MT_SIGNIN_RC" "a refused sign in is still its own outcome beside it"
unreachable(){ calls=$((calls + 1)); if [ "$tries_left" -gt 0 ]; then tries_left=$((tries_left - 1)); return 7; fi; return 0; }
tries_left=1; calls=0; slept=""
mt_retry_read 4 5 fake_sleep "" "" unreachable; eq "$?|$calls|$slept|${MT_CONNECT_FAILS:-unset}" "0|2| 5|1" "a connection that fails once is asked again after one wait, then answers, counted"
tries_left=9; calls=0; slept=""
mt_retry_read 4 5 fake_sleep "" "" unreachable; eq "$?|$calls|$slept|${MT_CONNECT_FAILS:-unset}" "7|4| 5 5 5|4" "a connection that keeps failing is tried four times in all, then reported as the connection"
tries_left=9; calls=0; slept=""
mt_retry_read 4 5 fake_sleep "$SECONDS" "" unreachable; eq "$?|$calls|$slept" "7|1|" "no connection retry is made whose wait would end past the deadline"
said="$(MT_CONNECT_FAILS=4 mt_connect_said "pull request #7 in acme/widget" "error connecting to api.github.com" 2>&1)"
case "$said" in *"could not connect to GitHub 4 times reading pull request #7 in acme/widget (error connecting to api.github.com)"*) pass ;; *) fail "the give up sentence names the connection, the count and what was read: [$said]" ;; esac
case "$said" in *"never answered"*) pass ;; *) fail "and says GitHub never answered, not that it refused: [$said]" ;; esac
case "$said" in *"refused the sign in"*|*"could not read"*) fail "and is never said as a refused sign in or an unreadable answer: [$said]" ;; *) pass ;; esac

echo "merge-target: every network failure gh prints is the connection outcome, read in one place (claude-config#1735)"
# On 2026-10-25 merge-when-ready.sh stopped #1732 at 35m 35s, at once and with no retry, on "could not
# read pull request #1732 ... (Post \"https://api.github.com/graphql\": dial tcp 140.82.113.6:443:
# connect: can't assign requested address). Nothing was merged." #1675 was installed (the installed
# lib/merge-target.sh carried MT_CONNECT_RC from 04:46 ET that day), but it knew only "error connecting
# to", and no transport word matched, so the error was believed. The same shape had stopped three
# earlier reads. Measured in the merge helper output this Mac still kept on 2026-10-25, word for word
# but for the local address: the two dial failures, error connecting to, the TLS handshake timeout and
# the reset read. The others are the rest of the shapes Go's network library gives the same failures, which gh
# passes through. Those where no request reached GitHub (a dial, a name lookup, a TLS handshake) are
# said as gh not reaching it; those where a made connection failed before GitHub's answer arrived (a
# reset, a read timeout, a cut off answer) as the connection lost (L11).
for e in \
  'Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address' \
  'Get "https://api.github.com/repos/a/b/compare/main...x?per_page=1": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address' \
  'Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host' \
  'Post "https://api.github.com/graphql": dial tcp 140.82.112.6:443: i/o timeout' \
  'Post "https://api.github.com/graphql": dial tcp 140.82.112.6:443: connect: connection refused' \
  'Post "https://api.github.com/graphql": dial tcp 140.82.112.6:443: connect: network is unreachable' \
  'Get "https://api.github.com/repos/a/b/compare/main...x": net/http: TLS handshake timeout' \
  'Post "https://api.github.com/graphql": net/http: request canceled while waiting for connection (Client.Timeout exceeded while awaiting headers)' \
  "$CONNECT_ERR"; do
  MT_CONNECT_PHASE=""; mt_gh_read_class "$e"
  eq "$?|${MT_CONNECT_PHASE:-unset}" "$MT_CONNECT_RC|unreached" "a request that never reached GitHub is the connection outcome, unreached: $e"
done
for e in \
  'Post "https://api.github.com/graphql": read tcp 10.0.0.2:57411->140.82.112.6:443: read: connection reset by peer' \
  'read tcp 10.0.0.2:51234->140.82.112.6:443: i/o timeout' \
  'Post "https://api.github.com/graphql": write tcp 10.0.0.2:51234->140.82.112.6:443: write: broken pipe' \
  'Post "https://api.github.com/graphql": EOF' \
  'Post "https://api.github.com/graphql": unexpected EOF' \
  'read tcp: connection reset by peer'; do
  MT_CONNECT_PHASE=""; mt_gh_read_class "$e"
  eq "$?|${MT_CONNECT_PHASE:-unset}" "$MT_CONNECT_RC|dropped" "a connection that failed before GitHub answered is the connection outcome, dropped: $e"
done
# GitHub's own server failing, and a request it took but did not answer in time, stay transient: the
# request reached it. An answer GitHub gave is still believed.
for e in \
  'HTTP 502: Bad Gateway (https://api.github.com/graphql)' \
  'gh: Server Error (HTTP 500)' \
  'GraphQL: Something went wrong while executing your query. Please include `ABCD:1234` when reporting this issue.' \
  'Post "https://api.github.com/graphql": context deadline exceeded (Client.Timeout exceeded while awaiting headers)'; do
  mt_gh_read_class "$e"; eq "$?" "2" "a request GitHub took and failed to answer stays transient: $e"
done
mt_gh_read_class 'gh: Not Found (HTTP 404)'; eq "$?" "1" "and a 404 is still believed"
# Every one is still worth asking again, so mt_gh_transient, asked that question, agrees.
if mt_gh_transient 'Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'; then pass; else fail "a dial that failed is not worth asking again"; fi

# The loop counts each kind, and the give up sentence says each in its own words, with its count.
dialfail(){ calls=$((calls + 1)); mt_gh_read_class 'Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'; }
resetfail(){ calls=$((calls + 1)); mt_gh_read_class 'Post "https://api.github.com/graphql": read tcp 10.0.0.2:57411->140.82.112.6:443: read: connection reset by peer'; }
calls=0; slept=""
mt_retry_read 4 5 fake_sleep "" "" dialfail; eq "$?|$calls|$slept|${MT_CONNECT_UNREACHED:-unset}|${MT_CONNECT_DROPPED:-unset}" "7|4| 5 5 5|4|0" "the measured dial failure is asked again four times in all, counted as unreached"
said="$(mt_connect_said "pull request #1732 in acme/widget")"
case "$said" in *"could not connect to GitHub 4 times reading pull request #1732 in acme/widget (Post \"https://api.github.com/graphql\": dial tcp"*"never answered"*) pass ;; *) fail "the dial failure's give up sentence names the connection, the count and the error: [$said]" ;; esac
calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" resetfail; eq "$?|$calls|${MT_CONNECT_UNREACHED:-unset}|${MT_CONNECT_DROPPED:-unset}" "7|3|0|3" "a reset connection is asked again, counted as dropped"
said="$(mt_connect_said "pull request #7")"
case "$said" in *"lost the connection to GitHub 3 times reading pull request #7 ("*"connection reset by peer"*) pass ;; *) fail "a dropped connection's give up sentence says it was lost, not never made: [$said]" ;; esac
case "$said" in *"could not connect"*|*"could not reach"*) fail "and never claims gh could not reach GitHub, which a reset does not measure: [$said]" ;; *) pass ;; esac

ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
# The token read gh answers: MT_TOKEN_MODE empty prints nothing (the keyring read came back empty),
# anything else prints a stand in. Every call is logged, so the tests see the fresh read was made.
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MT_GH_LOG"
case "$*" in
  "auth token"*) [ "${MT_TOKEN_MODE:-present}" = empty ] || echo stand-in-token; exit 0 ;;
  "auth status"*) exit 0 ;;
esac
n="$(cat "$MT_401_LEFT" 2>/dev/null || echo 0)"
if [ "$n" -gt 0 ]; then
  echo $((n - 1)) > "$MT_401_LEFT"
  echo 'HTTP 401: Requires authentication (https://api.github.com/graphql)' >&2; exit 1
fi
case "$*" in
  "pr view"*) echo '{"number":7,"state":"OPEN","url":"https://github.com/acme/widget/pull/7"}' ;;
  *"actions/runs"*) echo '{"total_count":0,"workflow_runs":[]}' ;;
  *) echo '{}' ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log" MT_401_LEFT="$ghstub/left"
signin_view(){ envelope="$(mt_pr_view 7 "number,state,url" acme/widget acme/widget)"; mt_view_class "$envelope"; }
signin_api(){ mt_api_read /dev/null "" "repos/acme/widget/contents/x"; }
signin_runs(){ mt_unfinished_runs acme/widget abc123 ""; }
for reader in signin_view signin_api signin_runs; do
  # Refused once, then answered: asked again after one wait, and the answer is taken.
  echo 1 > "$MT_401_LEFT"; : > "$MT_GH_LOG"; slept=""
  PATH="$ghstub:$PATH" mt_retry_read 3 5 fake_sleep "" "" "$reader"; rc=$?
  eq "$rc|$slept|$MT_SIGNIN_REFUSALS" "0| 5|1" "$reader: a sign in refused once is asked again after one wait, then answers"
  # Refused every time: tried three times in all, then reported as the sign in refused, never as
  # an answer, and a token read was made after each refusal.
  echo 9 > "$MT_401_LEFT"; : > "$MT_GH_LOG"; slept=""
  PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty mt_retry_read 3 5 fake_sleep "" "" "$reader"; rc=$?
  eq "$rc|$slept|$MT_SIGNIN_REFUSALS" "$MT_SIGNIN_RC| 5 5|3" "$reader: a sign in refused every time is tried three times, then reported refused"
  eq "$(grep -c '^auth token' "$MT_GH_LOG")" "3" "$reader: a fresh token read after each refusal"
  eq "$MT_SIGNIN_SEEN" "empty, empty, empty" "$reader: what each token read came to, never the token"
done
said="$(mt_signin_said)"
case "$said" in
  "GitHub refused the sign in 3 times"*"Requires authentication"*"token read straight after each came back empty, empty, empty"*) pass ;;
  *) fail "the refused sign in is not said in its own words: $said" ;;
esac
case "$said" in *stand-in-token*) fail "the sentence printed the token: $said" ;; *) pass ;; esac
# A deadline still bounds it: no wait is made that would end past it.
echo 9 > "$MT_401_LEFT"; slept=""
PATH="$ghstub:$PATH" mt_retry_read 3 5 fake_sleep "$SECONDS" "" signin_api; eq "$?|$slept" "$MT_SIGNIN_RC|" "a refused sign in waits for nothing past the deadline"
# An account whose token read comes back empty is the same outcome, said as gh having no token, since
# GitHub was never asked (L11).
echo 0 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty mt_api_read /dev/null someone "repos/acme/widget/contents/x"; rc=$?
eq "$rc" "$MT_SIGNIN_RC" "an account's empty token read is asked again"
case "$MT_READ_ERR" in *"no token for the account someone"*) pass ;; *) fail "an empty token read is not said as one: $MT_READ_ERR" ;; esac
signin_notoken(){ mt_api_read /dev/null someone "repos/acme/widget/contents/x"; }
slept=""
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty mt_retry_read 2 5 fake_sleep "" "" signin_notoken; rc=$?
eq "$rc|$MT_SIGNIN_REFUSALS|$MT_SIGNIN_NOTOKENS" "$MT_SIGNIN_RC|0|2" "empty token reads are counted apart from refusals"
said="$(mt_signin_said)"
case "$said" in
  "gh read no token to sign in with 2 times"*) pass ;;
  *) fail "an empty token read was said as GitHub refusing the sign in, which it never asked: $said" ;;
esac

echo "merge-target: a refused sign in is counted across runs, and a rate past its threshold is said (claude-config#1626)"
# #1615 made a refused sign in an outcome asked again within one run, and nothing counted them across
# runs (L77): a Mac whose keyring read now fails often looked like one where it failed once under
# load, until a merge finally stopped. So mt_retry_read records each one, the one place they are all
# counted, in a ledger of this Mac's, and says the count once it reaches a threshold.
LEDGER="$MT_SIGNIN_LEDGER_DIR/refusals.tsv"
SIGNIN_CLOCK="$SIGNIN_WORK/clock"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$SIGNIN_CLOCK" > "$SIGNIN_WORK/now"; chmod +x "$SIGNIN_WORK/now"
export MT_SIGNIN_CLOCK="$SIGNIN_WORK/now"
printf '2000000' > "$SIGNIN_CLOCK"
rm -rf "$MT_SIGNIN_LEDGER_DIR"
lines(){ if [ -f "$LEDGER" ]; then wc -l < "$LEDGER" | tr -d ' '; else echo 0; fi; }
fields(){ awk -F'\t' -v n="$1" 'NR == n { print $1 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" NF }' "$LEDGER"; }

echo 0 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" mt_retry_read 3 5 fake_sleep "" "" signin_api
eq "$?|$(lines)" "0|0" "#1626 a read GitHub answered at once records nothing"

# Refused twice, then answered: one line per refusal, with what the token read straight after came to.
echo 2 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" CLAUDE_CODE_SESSION_ID="sess/one" MT_SIGNIN_RUN=run-a mt_retry_read 3 5 fake_sleep "" "" signin_api; rc=$?
eq "$rc|$(lines)" "0|2" "#1626 each refusal is one line, and the read still answered"
eq "$(fields 1)" "2000000|sess_one|run-a|test-merge-target.sh|refused|present|7" "#1626 a refusal's line: when, the session, the run, what ran it, the outcome and the token read after"
# An empty token read for an account is recorded as its own outcome (L11).
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty CLAUDE_CODE_SESSION_ID="" MT_SIGNIN_RUN=run-b mt_retry_read 1 5 fake_sleep "" "" signin_notoken
eq "$(fields 3)" "2000000|no-session|run-b|test-merge-target.sh|notoken|empty|7" "#1626 an empty token read is recorded apart, outside any session"
# Nothing private: never the account, the repository, gh's error or the token (L222).
case "$(cat "$LEDGER")" in
  *someone*|*acme*|*widget*|*stand-in-token*|*authentication*) fail "#1626 the ledger names something private: $(cat "$LEDGER")" ;;
  *) pass ;;
esac
eq "${MT_SIGNIN_TREND:-}" "" "#1626 three in a day is under the threshold and says nothing"

# The count is over the last day of the injected clock (L524), across every run and session.
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR"
{
  printf '1900000\thost\tsess_old\trun-old\tmerge-when-ready.sh\trefused\tempty\n'
  printf '1990000\thost\tsess_x\trun-x\tmerge-when-ready.sh\trefused\tempty\n'
  printf 'not-a-time\thost\tsess_x\trun-x\tmerge-when-ready.sh\trefused\tempty\n'
  printf '1995000\thost\tsess_x\trun-x\tblock-red-merge.sh\tnotoken\tempty\n'
  printf '1999000\thost\tsess_y\trun-y\tmerge-when-ready.sh\trefused\tpresent\n'
} > "$LEDGER"
echo 1 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" CLAUDE_CODE_SESSION_ID=sess_z MT_SIGNIN_RUN=run-z mt_retry_read 3 5 fake_sleep "" "" signin_api
eq "${MT_SIGNIN_TREND:-}" "" "#1626 four in the last day, the older and the unreadable lines not counted, says nothing"
echo 1 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty CLAUDE_CODE_SESSION_ID=sess_z MT_SIGNIN_RUN=run-z mt_retry_read 3 5 fake_sleep "" "" signin_api
trend="${MT_SIGNIN_TREND:-}"
case "$trend" in
  "Across runs, this Mac has recorded 5 failed GitHub sign ins in the last 24 hours (4 refused by GitHub, 1 with no token gh could read), in 3 runs, at or past the 5 that means gh's sign in is failing often rather than once under load"*) pass ;;
  *) fail "#1626 the fifth in a day is not said as a rate across runs: $trend" ;;
esac
case "$trend" in *"came back empty 3 times and present 2 times"*) pass ;; *) fail "#1626 the token reads after each, the evidence #1615 lacked, are not said: $trend" ;; esac
case "$trend" in *"$LEDGER"*) pass ;; *) fail "#1626 the record is not named: $trend" ;; esac
said="$(mt_signin_said "the thing")"
case "$said" in *"run the same command again. Across runs, this Mac has recorded 5 failed"*) pass ;; *) fail "#1626 a stop on a refused sign in does not carry the count across runs: $said" ;; esac
said="$(MT_SIGNIN_TREND_SAID=1 mt_signin_said "the thing")"
case "$said" in *"Across runs"*) fail "#1626 a count already said in this run is said again: $said" ;; *) pass ;; esac
eq "$(MT_SIGNIN_ALERT_AT=7 mt_signin_trend)" "" "#1626 the threshold is a setting"
eq "$(MT_SIGNIN_ALERT_AT=many mt_signin_trend | cut -c1-48)" "Across runs, this Mac has recorded 5 failed GitH" "#1626 a threshold that is not a number is not believed"

# Recording never changes the read's outcome, and a record that cannot be made is said (L95).
printf 'x' > "$SIGNIN_WORK/a-file"
echo 1 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" MT_SIGNIN_LEDGER_DIR="$SIGNIN_WORK/a-file/ledger" mt_retry_read 3 5 fake_sleep "" "" signin_api; rc=$?
eq "$rc" "0" "#1626 a ledger that cannot be written changes nothing about the read"
case "${MT_SIGNIN_RECORD_NOTE:-}" in
  *"could not be recorded in $SIGNIN_WORK/a-file/ledger/refusals.tsv"*"claude-config#1626"*) pass ;;
  *) fail "#1626 a refusal that could not be recorded is not said: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
esac
case "$(mt_signin_said)" in *"could not be recorded"*) pass ;; *) fail "#1626 a stop does not say its refusal went unrecorded" ;; esac

# A clock that prints anything but a time is not believed: the real one is read instead (L50).
rm -rf "$MT_SIGNIN_LEDGER_DIR"; printf 'soon' > "$SIGNIN_CLOCK"
mt_signin_record refused present
case "$(cut -f1 "$LEDGER")" in ''|*[!0-9]*) fail "#1626 a clock that is not a time was written: $(cut -f1 "$LEDGER")" ;; *) pass ;; esac
printf '2000000' > "$SIGNIN_CLOCK"

# Assume it runs twice: twenty runs recording at once each leave one whole line.
rm -rf "$MT_SIGNIN_LEDGER_DIR"
# Each writer is this suite's own child, kept and reaped by name straight after the loop, and safe to
# keep (L1035, #2040): nothing is printed between their start and that wait.
signin_writers=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  ( MT_SIGNIN_RUN="p$i" mt_signin_record refused present ) &
  signin_writers="$signin_writers $!"
done
wait $signin_writers
eq "$(lines)" "20" "#1626 twenty runs at once leave twenty lines"
eq "$(awk -F'\t' 'NF == 7 && $6 == "refused" && $7 == "present"' "$LEDGER" | cut -f4 | sort -u | wc -l | tr -d ' ')" "20" "#1626 each of them whole and its own"

echo "merge-target: the refused sign in log keeps 90 days, trimmed safely when it is next written (claude-config#1670)"
# Dan, 2026-10-24: "Keep 90 days". The log is only appended, so the trim writes the kept lines to a
# new file and moves it over the log, and every writer holds the log's lock while it writes, so a line
# appended by another run while one run trims is never lost with the old file.
DAY=86400
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR"
{
  printf '%s\thost\tsess_a\trun-91\tmerge-when-ready.sh\trefused\tempty\n' "$((2000000 + 100 * DAY - 91 * DAY))"
  printf '%s\thost\tsess_a\trun-89\tmerge-when-ready.sh\trefused\tempty\n' "$((2000000 + 100 * DAY - 89 * DAY))"
  printf 'not-a-time\thost\tsess_a\trun-odd\tmerge-when-ready.sh\trefused\tempty\n'
} > "$LEDGER"
printf '%s' "$((2000000 + 100 * DAY))" > "$SIGNIN_CLOCK"
MT_SIGNIN_RECORD_NOTE=""
MT_SIGNIN_RUN=run-now mt_signin_record refused present
runs_left="$(cut -f4 "$LEDGER" | tr '\n' ' ')"
case " $runs_left" in *" run-91 "*) fail "#1670 a line 91 days old was kept after the next write: $runs_left" ;; *) pass ;; esac
case " $runs_left" in *" run-89 "*) pass ;; *) fail "#1670 a line 89 days old was dropped: $runs_left" ;; esac
case " $runs_left" in *" run-now "*) pass ;; *) fail "#1670 the line just written was lost to the trim: $runs_left" ;; esac
# A line whose time cannot be read is never judged old (L50), so it is kept rather than destroyed.
case " $runs_left" in *" run-odd "*) pass ;; *) fail "#1670 a line with no readable time was dropped: $runs_left" ;; esac
eq "$(ls -A "$MT_SIGNIN_LEDGER_DIR" | tr '\n' ' ')" "refusals.tsv " "#1670 the trim leaves no copy or lock behind"
eq "${MT_SIGNIN_RECORD_NOTE:-}" "" "#1670 a trim that worked says nothing"

# A run that appends WHILE another trims is not lost: the trim pauses after writing the kept lines
# (MT_SIGNIN_TRIM_PAUSE, a seam) and starts a second run's append there, then waits until that run
# is either waiting for the lock (its lock sleep was called) or has finished. Without the lock its
# line would land in the old file the move then replaces.
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR"
printf '%s\thost\tsess_a\trun-old\tmerge-when-ready.sh\trefused\tempty\n' "$((2000000))" > "$LEDGER"
WAITED="$SIGNIN_WORK/lock-waited"; rm -f "$WAITED" "$SIGNIN_WORK/racer.pid"
# The second run's lock sleep says it is waiting, then waits on the condition itself, the lock being
# released, polled under the hang ceiling (#1679) rather than for a fixed time (L290). It was 400
# looks 25 ms apart, a ten second ceiling a loaded Mac can reach with nothing broken (a setting,
# not a measurement).
printf '#!/usr/bin/env bash\ntouch "%s"\nt0=$SECONDS\nwhile [ -d "%s" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do sleep 0.025; done\n' "$WAITED" "$LEDGER.lock" > "$SIGNIN_WORK/lock-sleep"; chmod +x "$SIGNIN_WORK/lock-sleep"
signin_trim_pause() {
  # This suite's own child (the seam runs in this shell), kept in SIGNIN_RACER and reaped by name as
  # soon as the trimming run returns, and safe to keep (L1035, #2040): neither run prints anything
  # before that wait.
  ( MT_SIGNIN_TRIM_PAUSE="" MT_SIGNIN_LOCK_SLEEP="$SIGNIN_WORK/lock-sleep" MT_SIGNIN_RUN=run-racer mt_signin_record refused present ) &
  SIGNIN_RACER=$!
  echo "$SIGNIN_RACER" > "$SIGNIN_WORK/racer.pid"
  hang_wait '[ -f "$WAITED" ] || ! kill -0 "$(cat "$SIGNIN_WORK/racer.pid")" 2>/dev/null' 0.025
}
MT_SIGNIN_TRIM_PAUSE=signin_trim_pause MT_SIGNIN_RUN=run-trimmer mt_signin_record refused present
[ -n "${SIGNIN_RACER:-}" ] && wait "$SIGNIN_RACER" 2>/dev/null
runs_left="$(cut -f4 "$LEDGER" | tr '\n' ' ')"
case " $runs_left" in *" run-old "*) fail "#1670 the trim did not run, so the race was not exercised: $runs_left" ;; *) pass ;; esac
case " $runs_left" in *" run-trimmer "*) pass ;; *) fail "#1670 the trimming run's own line was lost: $runs_left" ;; esac
case " $runs_left" in *" run-racer "*) pass ;; *) fail "#1670 a line appended while another run trimmed was lost: $runs_left" ;; esac
eq "$(ls -A "$MT_SIGNIN_LEDGER_DIR" | tr '\n' ' ')" "refusals.tsv " "#1670 the race leaves no copy or lock behind"

# A lock its holder never released (a run killed mid write) is broken once it is stale, rather than
# blocking every later record; a fresh one is waited for, then written past and said.
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock"
touch -t 202001010000 "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock"
MT_SIGNIN_RUN=run-stale MT_SIGNIN_LOCK_SLEEP=true mt_signin_record refused present
case "$(cut -f4 "$LEDGER" 2>/dev/null)" in *run-stale*) pass ;; *) fail "#1670 a stale lock stopped the record" ;; esac
eq "$(ls -A "$MT_SIGNIN_LEDGER_DIR" | tr '\n' ' ')" "refusals.tsv " "#1670 a stale lock is cleared"
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock"
MT_SIGNIN_RECORD_NOTE=""
MT_SIGNIN_RUN=run-held MT_SIGNIN_LOCK_SLEEP=true mt_signin_record refused present
case "$(cut -f4 "$LEDGER" 2>/dev/null)" in *run-held*) pass ;; *) fail "#1670 a lock held by another run lost this run's line" ;; esac
case "${MT_SIGNIN_RECORD_NOTE:-}" in
  *"could not take the lock"*"claude-config#1670"*) pass ;;
  *) fail "#1670 a record written without its lock is not said: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
esac
# Written without the lock, the line is not safely recorded: a trim another run makes at that moment
# replaces the file and can drop it, so the note claims no more than that (L11).
case "${MT_SIGNIN_RECORD_NOTE:-}" in
  *"was recorded"*) fail "#1670 a line written without the lock is said to be recorded: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
  *"written without the lock"*"a trim another run makes at the same moment may drop it"*) pass ;;
  *) fail "#1670 the note does not say a trim at the same moment may drop the line: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
esac
rmdir "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock" 2>/dev/null
printf '2000000' > "$SIGNIN_CLOCK"
unset MT_SIGNIN_CLOCK
rm -rf "$ghstub"

echo "merge-target: a gate run by merge-when-ready.sh takes its read budget from it (claude-config#1615)"
# A typed merge's gate is killed by the harness at its timeout, so it keeps a budget well inside it;
# the same gate asked by merge-when-ready.sh runs under no such timeout, and on 2026-10-23, at a load
# average of 342, its 15 seconds were spent before it could read areas.json, twice.
eq "$(mt_gate_read_budget "" 15)" "15" "a gate's own budget when nothing names another"
eq "$(MT_GATE_READ_BUDGET_SECONDS=90 mt_gate_read_budget "" 15)" "90" "the budget merge-when-ready.sh hands it"
eq "$(MT_GATE_READ_BUDGET_SECONDS=90 mt_gate_read_budget 3 15)" "3" "a test's own setting wins"
eq "$(MT_GATE_READ_BUDGET_SECONDS=lots mt_gate_read_budget "" 15)" "15" "a budget that is not a number is not believed"

echo "merge-target: the push library's reading, not one of its own (claude-config#1040)"
# This file read commands with its own pair, a bash heredoc stripper then a python segment cutter,
# beside the reader lib/push-scope.sh uses, and two readers of one command drift (L613, L370): the
# stripper had a blind spot the push reader did not, and neither knew what the other did with a
# comment, a pipe or a substitution. It reads ps__read's records now, so the answers below are the
# ones it gave before the switch, measured on main on 2026-10-12, except where a line says it is a
# deliberate change and why.
#   answer  = "<is a gh merge> <merges by any route> pr=<number> repo=<--repo or link>"
corpus_answer() {
  local a=n b=n
  mt_is_pr_merge "$1" && a=y
  mt_runs_merge "$1" && b=y
  printf '%s %s pr=%s repo=%s' "$a" "$b" "$(mt_pr_number "$1")" "$(mt_repo_flag "$1")"
}
same() {  # same <answer> <command>
  eq "$(corpus_answer "$2")" "$1" "#1040 the same answer after the switch: $(printf '%s' "$2" | tr '\n' '~')"
}
same "y y pr=7 repo=" "$MERGE 7 --squash"
same "y y pr=7 repo=" "cd /tmp && $MERGE 7"
same "n n pr= repo=" "gh pr view 7"
same "y y pr=42 repo=" "GH_TOKEN=abc $MERGE 42"
same "y y pr=7 repo=" "GH_TOKEN=\$(gh auth token -u x; true) $MERGE 7"
same "y y pr=7 repo=acme/widget" "GH_TOKEN=\"\$(gh auth token -u x)\" $MERGE 7 --repo acme/widget"
same "y y pr=42 repo=" "git fetch origin ; $MERGE 42"
same "y y pr=42 repo=" "/opt/homebrew/bin/$MERGE 42"
same "n n pr= repo=" "echo \"$MERGE 7\""
same "n n pr= repo=" "echo '$MERGE 7; done'"
same "n n pr= repo=" "cat <<EOF"$'\n'"$MERGE 7"$'\n'"EOF"
same "y y pr=8 repo=" "cat <<'EOF'"$'\n'"don't; $MERGE 7"$'\n'"EOF"$'\n'"$MERGE 8"
same "n n pr= repo=" "gh issue create --body \"run $MERGE 5 later\""
same "y y pr=123 repo=cli/cli" "$MERGE https://github.com/cli/cli/pull/123 --squash"
same "y y pr=7 repo=danwright32/claude-config" "$MERGE 7 --repo danwright32/claude-config --squash --delete-branch"
same "y y pr=7 repo=" "$MERGE --match-head-commit abc123 7"
same "y y pr=9 repo=" "$MERGE --body 42 9"
same "n y pr=680 repo=" "npm run merge -- 680"
same "n n pr= repo=" "npm run merge-ready 680"
same "n y pr=77 repo=" "venv/bin/python tools/wait_for_checks.py 77 --merge"
same "n n pr= repo=" "python3 tools/wait_for_checks.py 77"
same "n y pr=12 repo=" "\$PY tools/wait_for_checks.py 12 --merge"
same "n y pr=31 repo=" "./scripts/merge-when-green.sh 31"
same "y y pr=7 repo=" "$MERGE 7 && echo merged"
same "y y pr=7 repo=" "$MERGE 7 | tee log"
same "y y pr=7 repo=" "(cd /tmp && $MERGE 7)"
same "y y pr=7 repo=" "echo hi # ; $MERGE 7"
same "n n pr= repo=" "# $MERGE 7"
same "y y pr=7 repo=" "$MERGE 7; $MERGE 8"
same "y y pr=1 repo=" "cd /a && $MERGE 1; cd /b && $MERGE 2"
same "y y pr=7 repo=" "PR_REVIEW_READ=abcdef $MERGE 7"
same "y y pr=4 repo=" "echo \$'it\\'s'; $MERGE 4"
same "n n pr= repo=" "git commit -m \"merge the thing\" && git push"
same "y y pr=7 repo=" "echo don't; $MERGE 7"
eq "$(mt_presented_read_key "PR_REVIEW_READ=abcdef $MERGE 7" mt_runs_merge)" "abcdef" "#1040 the read key in front of a merge is still read"
eq "$(mt_presented_read_key "PR_REVIEW_READ=abcdef echo; $MERGE 7" mt_runs_merge)" "" "#1040 and one in front of another command is still not"
# Deliberate changes, each the shell's own reading, which the bash cut got wrong:
#   a merge the shell runs after a pipe, inside a subshell or inside a command substitution was not
#   seen at all, so no merge gate judged it;
same "y y pr=7 repo=" "echo x | $MERGE 7"
same "y y pr=7 repo=" "($MERGE 7)"
same "y y pr=7 repo=" "X=\$($MERGE 7)"
#   a merge behind a reserved word (then, do, {, !, time) or behind rtk was read by its first three
#   whitespace words, `then gh pr`, so it was no merge to any merge gate (the next section);
same "y y pr=9 repo=" "rtk $MERGE 9 --squash"
same "y y pr=7 repo=" "if true; then $MERGE 7; fi"
same "y y pr=7 repo=" "{ $MERGE 7; }"
#   and a command that runs no merge names no pull request: the number used to be read from the
#   whole command when no command was a merge, which with no heredoc stripper left would read a
#   number out of a heredoc body (this line, unchanged from main, is that guard).
same "n n pr= repo=" "cat <<EOF"$'\n'"$MERGE 7"$'\n'"EOF"$'\n'"echo merged"

echo "merge-target: a merge in every command position the shell has (claude-config#1040)"
# The merge head reader took the first three whitespace words of each command, so the words that only
# open or continue a compound command (then, do, else, {, !, time) or rtk in front stood where gh
# should, and the merge walked past every merge gate. It now reads each command from its command
# name on, past those words and any leading assignments, from the one reading (ps__read).
for w in "if true; then $MERGE 7 --squash; fi" \
         "if true; then"$'\n'"  $MERGE 7 --squash"$'\n'"fi" \
         "{ $MERGE 7 --squash; }" \
         "( $MERGE 7 --squash )" \
         "while false; do $MERGE 7; done" \
         "! $MERGE 7" \
         "time $MERGE 7" \
         "rtk $MERGE 7 --squash" \
         "/usr/local/bin/rtk $MERGE 7" \
         "GH_TOKEN=abc $MERGE 7" \
         "if true; then GH_TOKEN=\$(gh auth token -u x) $MERGE 7; fi" \
         "{ X=\"a b\" rtk $MERGE 7; }"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#1040 a merge in command position was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#1040 and it names its pull request: $(printf '%s' "$w" | tr '\n' '~')"
done
for w in "if true; then npm run merge -- 7; fi" "{ ./scripts/merge-when-green.sh 7; }" "then \$PY tools/wait_for_checks.py 7 --merge"; do
  if mt_runs_merge "$w"; then pass; else fail "#1040 a merge tool behind a reserved word was not read as a merge: $w"; fi
done
eq "$(mt_repo_flag "if true; then $MERGE 7 --repo acme/widget; fi")" "acme/widget" "#1040 the repository a merge behind then names"
eq "$(mt_presented_read_key "if true; then PR_REVIEW_READ=abc123 $MERGE 7; fi" mt_runs_merge)" "abc123" "#1040 a read key in front of a merge behind then"
# And words that only look like these stay arguments: a reserved word is one only where a command starts.
for w in "echo then $MERGE 7" "echo { $MERGE 7 }" "echo rtk $MERGE 7" "git commit -m \"then $MERGE 7\""; do
  if mt_runs_merge "$w"; then fail "#1040 a merge named in an argument was read as a merge: $w"; else pass; fi
done
# The same cost as before: a merge behind then is one reading, and no assignment split of its own.
CNT="$(mktemp -d "${TMPDIR:-/tmp}/mt-count.XXXXXXXX")"
mkdir -p "$CNT/bin"
printf '#!/bin/bash\nprintf "start\\n" >> "%s/log"\nexec "%s" "$@"\n' "$CNT" "$(command -v python3)" > "$CNT/bin/python3"
chmod +x "$CNT/bin/python3"
PATH="$CNT/bin:$PATH" bash -c '. "$1"; mt_runs_merge "$2"; mt_presented_read_key "$2" mt_runs_merge' _ "$HOOK_DIR/lib/merge-target.sh" "if true; then GH_TOKEN=x PR_REVIEW_READ=abc $MERGE 7; fi" >/dev/null
n="$( [ -f "$CNT/log" ] && wc -l < "$CNT/log" | tr -d ' ' || printf 0)"
eq "$n" "1" "#1040 a merge behind then and two assignments is read with one python start"
rm -rf "$CNT"

# One reading per command, counted in python3 starts rather than seconds (L224): the questions a
# merge gate asks of one merge, in one shell, start the reader once and the merge's own argument
# reader once per question that needs it (mt_pr_number, mt_repo_flag). Six on main.
CNT="$(mktemp -d "${TMPDIR:-/tmp}/mt-count.XXXXXXXX")"
mkdir -p "$CNT/bin"
printf '#!/bin/bash\nprintf "start\\n" >> "%s/log"\nexec "%s" "$@"\n' "$CNT" "$(command -v python3)" > "$CNT/bin/python3"
chmod +x "$CNT/bin/python3"
got="$(PATH="$CNT/bin:$PATH" bash -c '. "$1"; mt_is_pr_merge "$2" && mt_runs_merge "$2" && printf "%s|%s" "$(mt_pr_number "$2")" "$(mt_repo_flag "$2")"' _ "$HOOK_DIR/lib/merge-target.sh" "$MERGE 7 --repo acme/widget --squash")"
eq "$got" "7|acme/widget" "#1040 the counted questions are answered right"
n="$( [ -f "$CNT/log" ] && wc -l < "$CNT/log" | tr -d ' ' || printf 0)"
if [ "$n" -le 3 ] && [ "$n" -ge 1 ]; then pass; else fail "#1040 four questions of one merge started python $n times, wanted 1 to 3"; fi
rm -rf "$CNT"

# And no second reader can come back: this file never asks lib/shell-words.py for a reading of its
# own, only for the assignment split the push library has no use for, and the segment cutter it used
# is gone from the reader (L613: the component and the guard in one change).
own="$(grep -nE 'SHELL_WORDS"?[[:space:]]+(read|commands|words|gitdir|segments)' "$HOOK_DIR/lib/merge-target.sh")"
eq "$own" "" "#1040 merge-target.sh reads no command with a reader of its own"
eq "$(grep -c 'strip_heredocs' "$HOOK_DIR/lib/merge-target.sh")" "0" "#1040 and strips no heredoc of its own"
printf 'a; b' | python3 "$HOOK_DIR/lib/shell-words.py" segments >/dev/null 2>&1
eq "$?" "64" "#1040 the segment cutter is gone from the reader"

# mt_review_allowed hands an advisory allow over as one JSON object, built by lib/hook-notice.sh
# (claude-config#1906). With neither jq nor python3 it used to say it on stderr with exit 1, and the
# review gates that call it carry onFailure block, which refuses the call on exit 1: an allow would
# have become a refusal. With nothing on PATH it must still exit 0 with valid JSON, a newline in the
# verdict included.
ra_out="$(env PATH="/nonexistent-mt-path" AR_ADVISORY_LEAD="Advisory" "$BASH" -c '. "$0/lib/merge-target.sh"; mt_review_allowed pr-review-gate "Advisory, minor findings:
- one" ; echo "fell through"' "$HOOK_DIR" 2>/dev/null)"; ra_rc=$?
eq "$ra_rc" "0" "#1906 an advisory allow with no jq or python3 exits 0, not the 1 onFailure block refuses"
eq "$(printf '%s' "$ra_out" | python3 -c 'import json, sys
try:
    d = json.load(sys.stdin)
    print(d["systemMessage"] == "pr-review-gate: Advisory, minor findings:\n- one", d["hookSpecificOutput"]["hookEventName"], d["hookSpecificOutput"]["additionalContext"] == d["systemMessage"])
except Exception as e:
    print("broken: %s" % e)')" "True PreToolUse True" "#1906 and prints one valid object, newline kept, for Dan and for the session"
# A clean allow is handed over the same way (#1924). It was printed plain, and a PreToolUse hook's
# plain stdout on exit 0 goes to the debug log, so "finished with 0 findings" and the allow that
# says a repeated finding was already answered ("Shown here so an answer that no longer holds can
# still be acted on") reached nobody, and a review that ran clean read exactly like one that never
# ran (L98).
ra_out="$(env AR_ADVISORY_LEAD="Advisory, minor findings:" "$BASH" -c '. "$0/lib/merge-target.sh"; mt_review_allowed pr-review-push-gate "The lessons review of x at abc1234 finished with 0 findings." ; echo "fell through"' "$HOOK_DIR" 2>/dev/null)"; ra_rc=$?
eq "$ra_rc" "0" "#1924 a clean allow exits 0"
eq "$(printf '%s' "$ra_out" | python3 -c 'import json, sys
try:
    d = json.load(sys.stdin)
    print(d["systemMessage"] == "pr-review-push-gate: The lessons review of x at abc1234 finished with 0 findings.", d["hookSpecificOutput"]["hookEventName"], d["hookSpecificOutput"]["additionalContext"] == d["systemMessage"])
except Exception as e:
    print("broken: %s" % e)')" "True PreToolUse True" "#1924 and is one object Dan sees as a systemMessage and the session reads, not plain stdout nobody sees"

echo "merge-target: a redirection glued to a word, and a function's body (claude-config#3252)"
# `gh>/dev/null pr merge 7` merges. The reader split on spaces only, so the merge question saw a
# program named gh>/dev/null, or a subcommand named 2>/dev/null or pr>/dev/null, and the first command
# of a function's body as a program named f(), and the merge walked past every merge gate.
for w in "gh>/dev/null pr merge 7 --squash" \
         "gh pr>/dev/null merge 7 --squash" \
         "gh pr merge>/dev/null 7 --squash" \
         "rtk>/dev/null gh pr merge 7" \
         "f() { gh pr merge 7 --squash; }; f" \
         "f() ( gh pr merge 7 --squash ); f"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#3252 a merge was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#3252 and it names its pull request: $w"
done
# A redirection among the merge's words (claude-config#3322). The shell takes it out wherever it
# stands, so each of these merges pull request 7. The selector cut `2>/dev/null` into a word 2, an
# operator and a target, so between gh and pr it read a subcommand named 2 and no pull request (the
# gates then judged the current branch's), and after merge it read pull request 2.
for w in "gh 2>/dev/null pr merge 7" \
         "gh pr 2>/dev/null merge 7" \
         "gh pr merge 2>/dev/null 7 --squash" \
         "gh pr merge 2> /dev/null 7 --squash" \
         "gh pr merge 9>&2 7" \
         "gh pr merge --squash > 5 7" \
         "gh pr merge 7 2>&1" \
         "rtk gh 2>/dev/null pr merge 7"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#3322 a merge was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#3322 and it names its pull request: $w"
done
# The same for a merge through the API: the endpoint is the first word that is no redirection.
for w in "gh api>/dev/null -X PUT repos/o/x/pulls/7/merge" \
         "gh api 2>/dev/null -X PUT repos/o/x/pulls/7/merge" \
         "gh api -X PUT 2> /dev/null repos/o/x/pulls/7/merge"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#3322 a merge through the API was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#3322 and it names its pull request: $w"
done
# Controls: a quoted word that only looks like a redirection is a word. As a message it takes
# nothing after it with it, and as the pull request it is no number, so none is named.
eq "$(mt_pr_number "gh pr merge --body '>' 7")" "7" "#3322 control: a quoted > that is the body does not take the pull request for its target"
eq "$(mt_pr_number "gh pr merge '2>' 7")" "7" "#3322 control: a quoted 2> is a word, and the number after it is still the pull request"
eq "$(mt_pr_number "gh pr merge '>7'")" "" "#3322 control: a quoted >7 is no pull request number"
for w in "echo gh>/dev/null pr merge 7" "git commit -m 'gh>/dev/null pr merge 7'" "gh pr view>/dev/null 7 --json mergeable"; do
  if mt_runs_merge "$w"; then fail "#3252 control: a merge named in an argument, or a view, was read as a merge: $w"; else pass; fi
done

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
# call runs (test-gh-merge-gates.sh), so the typed command passes as it did.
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
for c in "printf '%02d' 7" "git log --format=%ad -1" "git rebase MERGE_HEAD" "ls {repo}"; do
  if mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"; then fail "#4599 the first filter sends on [$c], which runs no gh api call that may reach a merge endpoint"; else pass; fi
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

# THE SHARED TABLE of spellings (lib/merge-spellings.tsv), which test-gh-merge-gates.sh holds the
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
  if mfw_may_merge "$(spelled_payload "$c")"; then fail "#4650 the gates' first filter sends on a command that is no gh api call that can write: $c"; else pass; fi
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

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
