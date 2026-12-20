#!/usr/bin/env bash
#
# test-merge-target-commands.sh: lib/merge-target.sh on whether a command merges, which pull
# request, repository and directory it merges in, the API merge routes past the shared table
# (rtk, gh's own flags, GH_REPO, a setting written name+=value, the REST endpoint's pull request),
# and where a gate looked for the pull request.
#
# Part of lib/merge-target.sh's checks; lib/merge-target-harness.sh says how they are split into
# suites and how to find the rest (claude-config#5172).

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The world every suite of lib/merge-target.sh runs it in: the library, the counters, MERGE and the
# result line (lib/merge-target-harness.sh).
. "$HOOK_DIR/lib/merge-target-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-target-harness.sh is missing, so there is no world to run the library in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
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

# A cd to somewhere that does not exist is not a target, and neither is the session's folder in
# its place: the merge runs in neither, so no directory is answered and the gates refuse it
# (claude-config#5151). A merge that names its repository is that repository's wherever it runs.
eq "$(mt_repo_dir "cd $root/nope && $MERGE 7" "$root/plain")" "" "#5151 a merge behind a cd to a missing directory is placed nowhere"
eq "$(mt_repo_dir "cd $root/nope && $MERGE 7 --repo acme/widget" "$root/plain")" "$root/plain" "a merge naming its repository behind a cd to a missing directory runs from the session's checkout"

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

echo "merge-target: a merge or a push whose folder cannot be read is not the session's (#5151)"

# A push or a merge behind a cd or a git -C nothing can read runs in no folder that can be named,
# the session's least of all. Each is placed nowhere and refused as what it is, however many the
# command holds.
UNREAD_PUSH='pushes with its repository named by a cd or a git -C that cannot be read before the command runs'
UNREAD_CD='behind a cd that cannot be read before the command runs'
unread_push() {  # $1 = command, $2 = session cwd, $3 = what
  local why
  mt_runs_merge "$1" "$2" </dev/null || { fail "$3: not read as a merge at all"; return; }
  if why="$(mt_merge_span_why "$1" "$2")"; then fail "$3: refused as more than one pull request (said [$why])"; return; fi
  if mt_api_merge_untold "$1" && [ "$MT_API_ROUTE" = untold ] && [[ "$MT_API_WHY" == *"$UNREAD_PUSH"* ]]; then pass
  else fail "$3: not refused as a push whose folder cannot be read (said [$MT_API_WHY])"; fi
}
unread_cd() {  # $1 = command, $2 = session cwd, $3 = what
  local why dir rc
  mt_runs_merge "$1" "$2" </dev/null || { fail "$3: not read as a merge at all"; return; }
  if why="$(mt_merge_span_why "$1" "$2")"; then fail "$3: refused as more than one pull request (said [$why])"; return; fi
  if mt_api_merge_untold "$1" && [ "$MT_API_ROUTE" = untold ] && [[ "$MT_API_WHY" == *"$UNREAD_CD"* ]]; then pass
  else fail "$3: not refused as a merge behind a cd nothing can read (said [$MT_API_WHY])"; fi
  dir="$(mt_repo_dir "$1" "$2")"; rc=$?
  if [ -z "$dir" ] && [ "$rc" -eq 2 ]; then pass
  else fail "$3: mt_repo_dir placed it (rc=$rc, said [$dir])"; fi
}
placed() {  # $1 = command, $2 = session cwd, $3 = the directory it runs in, $4 = what
  mt_runs_merge "$1" "$2" </dev/null || { fail "$4: not read as a merge at all"; return; }
  if mt_api_merge_untold "$1"; then fail "$4: refused as a merge nothing can place (said [$MT_API_WHY])"; else pass; fi
  eq "$(mt_repo_dir "$1" "$2")" "$3" "$4: where it runs"
}
# A script written by a heredoc and run, whose functions push in throwaway repositories named by
# the function's own arguments.
# Read outside a command substitution: bash 3.2 cannot parse a heredoc inside one once its body
# holds an unpaired quote.
IFS= read -r -d '' builder_shape <<OUTER || true
mkdir -p $root/scratch && cat > $root/scratch/probe.sh <<'EOF'
#!/usr/bin/env bash
set -u
W="\$(mktemp -d $root/scratch/probe.XXXXXX)"
G="git -c user.name=f -c user.email=f@example.invalid"
mk(){ mkdir -p "\$1"; git init -q --bare -b main "\$1/bare.git"; git clone -q "\$1/bare.git" "\$1/A" 2>/dev/null
  echo base > "\$1/A/f"; git -C "\$1/A" add f; \$G -C "\$1/A" commit -q -m base; git -C "\$1/A" push -q origin main
}
pub(){ echo "\$3" > "\$1/A/\$2"; git -C "\$1/A" add "\$2"; \$G -C "\$1/A" commit -q -m "\$2 \$3"; git -C "\$1/A" push -q origin main; git -C "\$1/A" rev-parse HEAD
}
d="\$W/one"; mk "\$d"; pub "\$d" a A1 >/dev/null
git -C "\$d/A" reset -q --hard HEAD~1; git -C "\$d/A" push -q -f origin main
rm -rf "\$W"
EOF
bash $root/scratch/probe.sh 2>&1 | tail -30
OUTER
builder_shape="${builder_shape%$'\n'}"
unread_push "$builder_shape" "$gitrepo" "the builder's command: a script written and run whose functions push in throwaway repositories"
unread_push 'd="$(mktemp -d)"; git -C "$d/A" push -q origin main; git -C "$d/A" push -q origin main' "$gitrepo" \
  "two pushes by git -C to a folder in a variable"
unread_push 'd="$(mktemp -d)"; git -C "$d/A" push -q origin main; git -C "$d/B" push -q origin main; git -C "$d/A" push -q -f origin main' "$gitrepo" \
  "three pushes by git -C to folders in a variable"
unread_push 'git -C "$HOME/no-such-5151-a" push origin feature; git -C "$HOME/no-such-5151-b" push origin feature' "$gitrepo" \
  "two pushes of a branch to its own name by git -C to folders that are not there"
unread_push 'cd "$X" && git push origin main; cd "$Y" && git push origin main' "$gitrepo" \
  "two pushes behind a cd to a variable"
unread_push 'git -C "$d/A" push -q origin main' "$gitrepo" "control: one such push is refused the same way"
unread_cd "X=\"\$(mktemp -d)\"; cd \"\$X\" && $MERGE --squash" "$root/plain" "one merge naming no number behind a cd to a variable"
unread_cd "cd \"\$X\" && $MERGE 7 --squash" "$root/plain" "one merge naming a number behind a cd to a variable"
unread_cd "cd \"\$(git rev-parse --show-toplevel)\" && $MERGE 7" "$root/plain" "one merge behind a cd to a substitution"
unread_cd "cd $root/nope && $MERGE 7" "$root/plain" "one merge behind a cd to a folder that is not there"
unread_cd "cd \"\$X\" && ./scripts/merge-when-green.sh 7" "$root/plain" "a repo's own merge tool behind a cd to a variable"
unread_cd "cd \"\$X\" && $MERGE 7 --squash || $MERGE 7 --squash --admin" "$root/plain" \
  "the same pull request twice behind one cd to a variable is one merge nothing can place"
mt_runs_merge "cd \"\$X\" && $MERGE 7" "$root/plain" </dev/null; mt_api_merge_untold "cd \"\$X\" && $MERGE 7" || :
if [[ "$MT_API_WHY" == *'cd $X'* && "$MT_API_WHY" == *'--repo <owner>/<name>'* ]]; then pass
else fail "the refusal names the cd as written and the merge to type in its place (said [$MT_API_WHY])"; fi
# The reader joins each cd onto the one before it, and the folder it joins is one nobody typed.
says_cd() {  # $1 = command, $2 = session cwd, $3 = the cd the refusal must quote, $4 = words it must not hold, $5 = what
  mt_runs_merge "$1" "$2" </dev/null || { fail "$5: not read as a merge at all"; return; }
  mt_api_merge_untold "$1" || { fail "$5: not refused"; return; }
  if [[ "$MT_API_WHY" == *"(cd $3: "* && "$MT_API_WHY" != *"$4"* ]]; then pass
  else fail "$5: the refusal must quote [cd $3] and not hold [$4] (said [$MT_API_WHY])"; fi
}
says_cd "cd \"\$X\" && ls; cd \"\$Y\" && $MERGE 7" "$root/plain" '$Y' '$X/$Y' \
  "after two cds to variables the refusal quotes the last one as typed"
says_cd "cd $root/plain && cd \"\$X\" && $MERGE 7" "$root/parent" '$X' "plain/\$X" \
  "after a cd that can be read and one that cannot, the refusal quotes the one that cannot"
says_cd "cd $root/nope && $MERGE 7" "$root/plain" "$root/nope" "$root/nope/" \
  "control: one cd to a folder that is not there is quoted whole"
# A merge that names its repository is that repository's wherever it runs, and a cd that can be
# read is where the merge runs.
placed "cd $root/nope && $MERGE 7 --repo acme/widget" "$root/plain" "$root/plain" "control: a merge naming its repository behind a cd to a folder that is not there"
placed "cd \"\$X\" && $MERGE https://github.com/acme/widget/pull/7" "$root/plain" "$root/plain" "control: a merge naming its pull request by a link behind a cd to a variable"
placed "cd \"\$X\" && gh api -X PUT repos/acme/widget/pulls/7/merge" "$root/plain" "$root/plain" "control: a merge through the API, whose endpoint names its repository, behind a cd to a variable"
placed "cd $root/plain && $MERGE 7" "$root/parent" "$root/plain" "control: a merge behind a cd that can be read"
placed "cd ../plain && $MERGE 7" "$root/deep" "$root/deep/../plain" "control: a merge behind a relative cd that can be read"
placed "$MERGE 7" "$root/deep/a/b" "$root/deep" "control: a merge behind no cd"
placed "cd \"\$X\"; cd $root/plain && $MERGE 7" "$root/parent" "$root/plain" "control: the last cd before the merge can be read"
# Beside a merge the gates can name, each is still a target of its own, named as what it is and
# never as a pull request of the session's folder.
span_says() {  # $1 = command, $2 = session cwd, $3 = words the sentence must hold, $4 = words it must not, $5 = what
  local why
  mt_runs_merge "$1" "$2" </dev/null || { fail "$5: not read as a merge at all"; return; }
  if ! why="$(mt_merge_span_why "$1" "$2")" || [[ "$why" != *"more than one pull request"* ]]; then
    fail "$5: not refused as more than one pull request (said [$why])"; return
  fi
  if [[ "$why" == *"$3"* && "$why" != *"$4"* ]]; then pass
  else fail "$5: the sentence must hold [$3] and not [$4] (said [$why])"; fi
}
# The work tree as git names it, which is how a target in a checkout is named.
gitrepo_top="$(git -C "$gitrepo" rev-parse --show-toplevel)"
span_says "d=\"\$(mktemp -d)\"; git -C \"\$d/A\" push -q origin main; $MERGE 8 --squash" "$gitrepo" \
  "(a push whose folder cannot be read before the command runs, pull request #8 in $gitrepo_top)" "current branch" \
  "a push nothing can place beside a merge that names its number"
span_says "d=\"\$(mktemp -d)\"; git -C \"\$d/A\" push -q origin main; git -C \"\$d/B\" push -q origin main; $MERGE 8 --squash" "$gitrepo" \
  "(a push whose folder cannot be read before the command runs, pull request #8 in $gitrepo_top)" "current branch" \
  "two pushes nothing can place beside a merge are two targets, never three"
span_says "cd \"\$X\" && $MERGE --squash; cd \"\$Y\" && $MERGE --squash" "$root/plain" \
  'pull request for the current branch in a folder that cannot be read before the command runs (cd $X), pull request for the current branch in a folder that cannot be read before the command runs (cd $Y)' '$X/$Y' \
  "two merges naming no number behind two cds to variables stay two, each named by the cd typed for it"
span_says "cd \"\$X\" && $MERGE 7 --squash || (cd \"\$X\" && $MERGE 7 --admin)" "$root/plain" \
  'pull request #7 in a folder that cannot be read before the command runs (cd $X), pull request #7 in a folder that cannot be read before the command runs (cd $X)' '$X/$X' \
  "one number behind a cd to a variable and again behind a second cd to it stays two, since the second folder is not the first"
span_says "cd \"\$X\" && $MERGE --squash || $MERGE --admin" "$root/plain" \
  'in a folder that cannot be read before the command runs (cd $X), pull request for the current branch in a folder' "$root/plain" \
  "two merges naming no number behind one cd to a variable are never one"
span_says "cd \"\$X\" && $MERGE 7; cd $root/plain && $MERGE 7" "$root/parent" \
  "pull request #7 in a folder that cannot be read before the command runs (cd \$X), pull request #7 in $root/plain" "$root/parent" \
  "the same number behind a cd nothing can read and in a checkout are two pull requests"
span_says "cd \"\$X\" && $MERGE 7 --repo acme/widget; $MERGE 8 --repo acme/widget" "$root/plain" \
  "pull request #7 in acme/widget, pull request #8 in acme/widget" "cannot be read" \
  "control: two merges naming their repository are named by it behind any cd"
nospan "cd \"\$X\" && $MERGE 7 --repo acme/widget; cd $gitrepo && $MERGE 7" "$root/plain" \
  "control: one pull request named by --repo behind a cd nothing can read and by a checkout of its repository is one target"
# What the targets hold for a caller: no repository and no directory for one nothing can place.
mt_runs_merge "$MERGE 8" "$gitrepo" </dev/null
eq "$(mt_merge_targets "git -C \"\$d/A\" push -q origin main; git -C \"\$d/B\" push -q origin main; $MERGE 8 --squash" "$gitrepo" where)" \
  $'\t'"${MT_UNPLACED_PUSH-}"$'\t\t\n'"acme/widget"$'\t'"$gitrepo_top"$'\t'"8"$'\t'"$gitrepo" \
  "mt_merge_targets gives pushes nothing can place one target with no repository and no directory"
eq "$(mt_merge_each "cd \"\$X\" && $MERGE 7; cd $gitrepo && $MERGE 8" "$root/plain")" \
  $'\t\t'"7"$'\n'"$gitrepo"$'\t\t'"8" \
  "mt_merge_each hands a merge nothing can place no directory and no repository"
eq "$(mt_merge_each "cd \"\$X\" && $MERGE 7" "$root/plain")" $'\t\t'"7" \
  "mt_merge_each hands one merge nothing can place no directory"
eq "$(mt_merge_each "cd \"\$X\" && $MERGE 7 --repo acme/widget" "$root/plain")" "$root/plain"$'\t'"acme/widget"$'\t'"7" \
  "control: mt_merge_each hands a merge naming its repository the session's checkout to run in"
# Each merge is asked by itself whether anything places it, so pushes counted as one target are
# refused whatever the reading of the whole command made of them.
MT_SESSION_DIR="$gitrepo"
alone_why="$(mt__unplaced_why 'git -C "$d/A" push -q origin main; git -C "$d/B" push -q origin main')"
if [[ "$alone_why" == "this command $UNREAD_PUSH"* ]]; then pass
else fail "each push nothing can place is refused by the reading of that push alone (said [$alone_why])"; fi
eq "$(mt__unplaced_why "cd $root/plain && $MERGE 7; git push origin feature")" "" \
  "control: a merge behind a cd that can be read, and a push nothing reads as a merge, are placed"
if mt_target_unplaced "${MT_UNPLACED_PUSH-}" && mt_target_unplaced "${MT_UNPLACED_DIR-} (cd \$X)" \
  && ! mt_target_unplaced "$root/plain" && ! mt_target_unplaced "acme/widget" && ! mt_target_unplaced ""; then pass
else fail "mt_target_unplaced tells a target nothing can place from a work tree and a repository's name"; fi

echo "merge-target: a merge behind a folder change no gate follows is not the session's (#5300)"

# The reading follows a plain cd and nothing else that changes folder. A merge in a command that
# holds any other change is placed nowhere and refused by the form's name, wherever the form
# stands in the command: the shells do not agree on where three of them leave the shell
# (`command cd a` moves bash, sh and dash and leaves zsh where it was; `chdir a` moves zsh and
# dash and is no command to bash or sh; `pushd a` moves bash, sh and zsh and is no command to
# dash: bash 3.2.57, zsh 5.9, sh and dash of macOS 26, each run with -c in a throwaway folder).
UNREAD_MOVE='beside a folder change no gate follows'
unread_move() {  # $1 = command, $2 = session cwd, $3 = the form the refusal must name, $4 = what
  local why dir rc
  mt_runs_merge "$1" "$2" </dev/null || { fail "$4: not read as a merge at all"; return; }
  if why="$(mt_merge_span_why "$1" "$2")"; then fail "$4: refused as more than one pull request (said [$why])"; return; fi
  if mt_api_merge_untold "$1" && [ "$MT_API_ROUTE" = untold ] && [[ "$MT_API_WHY" == *"$UNREAD_MOVE ($3)"* ]]; then pass
  else fail "$4: not refused as a merge behind a folder change no gate follows, named [$3] (said [$MT_API_WHY])"; fi
  dir="$(mt_repo_dir "$1" "$2")"; rc=$?
  if [ -z "$dir" ] && [ "$rc" -eq 2 ]; then pass
  else fail "$4: mt_repo_dir placed it (rc=$rc, said [$dir])"; fi
}
# Each of these changes the folder a merge runs in some way the reading of a cd does not follow,
# so placed by the cd in force the merge would be judged as the session folder's pull request.
unread_move "pushd \"\$X\" && $MERGE 7 --squash" "$root/plain" "pushd" "#5300 a merge behind a pushd to a variable"
unread_move "command cd \"\$X\" && $MERGE 7 --squash" "$root/plain" "command cd" "#5300 a merge behind a cd run through command"
unread_move "chdir \"\$X\" && $MERGE 7 --squash" "$root/plain" "chdir" "#5300 a merge behind a chdir"
unread_move "eval \"cd \$X\" && $MERGE 7 --squash" "$root/plain" "eval holding a cd" "#5300 a merge behind an eval that holds a cd"
unread_move "env -C \"\$X\" $MERGE 7 --squash" "$root/plain" "env -C" "#5300 a merge started in another folder by env -C"
unread_move "f() { cd \"\$1\" && $MERGE 7 --squash; }; f $root/deep" "$root/plain" \
  "the shell function f, in a command that changes folder" "#5300 a merge inside a shell function that changes folder"
unread_move "f() { cd \"\$1\"; }; f $root/deep && $MERGE 7 --squash" "$root/plain" \
  "the shell function f, in a command that changes folder" "#5300 a merge behind a call of a shell function that changes folder"
# The same forms written other ways, and a folder that is there to read: the form is what no gate
# follows, whatever folder it names.
unread_move "pushd $root/deep && $MERGE 7" "$root/plain" "pushd" "#5300 a merge behind a pushd to a folder that is there"
unread_move "pushd $root/deep && ls && popd && $MERGE 7" "$root/plain" "pushd" "#5300 a merge behind a pushd and its popd"
unread_move "popd && $MERGE 7" "$root/plain" "popd" "#5300 a merge behind a popd alone"
unread_move "env --chdir=$root/deep $MERGE 7" "$root/plain" "env --chdir" "#5300 a merge started in another folder by env --chdir"
unread_move "sudo -D $root/deep $MERGE 7" "$root/plain" "sudo -D" "#5300 a merge started in another folder by sudo -D"
unread_move "env -C $root/deep bash -c '$MERGE 7'" "$root/plain" "env -C" "#5300 a merge in the string of a shell that env -C starts in another folder"
unread_move "function f { cd $root/deep; }; f; $MERGE 7" "$root/plain" \
  "the shell function f, in a command that changes folder" "#5300 a function written with the word function"
unread_move "pushd \"\$X\" && ./scripts/merge-when-green.sh 7" "$root/plain" "pushd" "#5300 a repo's own merge tool behind a pushd"
unread_move "pushd \"\$X\" && $MERGE 7 --squash || $MERGE 7 --squash --admin" "$root/plain" "pushd" \
  "#5300 the same pull request twice behind one pushd is one merge nothing can place"
unread_move "$MERGE 7 --squash && pushd $root/deep" "$root/plain" "pushd" \
  "#5300 a pushd after the merge is refused too: a loop or a function runs a later line first"
unread_move "cd $root/plain && $MERGE 7; log() { echo x; }" "$root/parent" \
  "the shell function log, in a command that changes folder" "#5300 a function beside a cd is refused whatever its body holds"
# Words that read like a function's header in a quoted string, a heredoc's body or a comment define
# no function: only a header the shell itself reads is named.
placed "cd $root/deep && $MERGE 7 --squash --subject \"Fix parse() (again)\" --body \"x\"" "$root/plain" "$root/deep" \
  "#5300 a function's header in a quoted subject defines no function"
placed "cd $root/deep && $MERGE 7 --squash --body \"Fix the function parse(text) so it reads a cd\"" "$root/plain" "$root/deep" \
  "#5300 the word function in a quoted body defines none"
placed "cd $root/deep && $MERGE 7 --squash --body \"see the function foo (bar) in lib\"" "$root/plain" "$root/deep" \
  "#5300 the word function in front of a parenthesis in a quoted body defines none"
placed "cd $root/deep && $MERGE 7 --squash --body 'calls main() (once)'" "$root/plain" "$root/deep" \
  "#5300 a function's header in a single quoted body defines no function"
placed "cd $root/deep && echo \"calls main() (once)\" && $MERGE 7 --squash" "$root/plain" "$root/deep" \
  "#5300 a function's header in an echo's string defines no function"
placed "cd $root/deep && $MERGE 7 --squash --body \"\$(cat <<'EOF'"$'\n'"Handle f() (old) and pushd"$'\n'"EOF"$'\n'")\"" "$root/plain" "$root/deep" \
  "#5300 a function's header in a heredoc's body defines no function"
placed "cd $root/deep && $MERGE 7 --squash # see f() (old)" "$root/plain" "$root/deep" \
  "#5300 a function's header in a comment defines no function"
unread_move "f() ( cd \"\$1\" && $MERGE 7 ); f $root/deep" "$root/plain" \
  "the shell function f, in a command that changes folder" "control: a function whose body is a subshell is named"
unread_move "cd $root/deep; bash -c 'f() ( $MERGE 7 ); f'" "$root/plain" \
  "the shell function f, in a command that changes folder" "#5300 a function a shell's string defines with a subshell for its body is named"
# What can change folder with nothing in the command saying where to: a command named by a
# variable, an alias the command defines, an eval of a variable, a sourced file and a trap.
MAY_MOVE='which can change folder'
# The refusal names the step as the command writes it, in front of what it is.
unread_move "\$P \"\$X\" && $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" "#5300 a merge behind a command named by a variable"
unread_move "\$P merge x; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "control: a merge behind a command named by a variable whose words hold merge"
unread_move "\$P & $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "control: a merge behind a command named by a variable left running"
unread_move "case x in a) \$P ;; esac; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "control: a merge behind a command named by a variable in a case's arm"
unread_move "command \$P x; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "control: a merge behind a command named by a variable behind command"
unread_move "p=pushd; \$p \"\$X\"; $MERGE 7" "$root/plain" "\$p, a command named by a variable, $MAY_MOVE" \
  "#5300 a merge behind a command named by a variable the command sets"
unread_move "\$(echo pushd) \"\$X\"; $MERGE 7" "$root/plain" "\$(echo pushd), a command named by a variable, $MAY_MOVE" \
  "#5300 a merge behind a command named by a substitution"
unread_move "alias go='cd /tmp'"$'\n'"go"$'\n'"$MERGE 7" "$root/plain" "alias go='cd /tmp', an alias defined here, $MAY_MOVE" \
  "#5300 a merge behind an alias the command defines"
unread_move "alias \"\$A\"; go; $MERGE 7" "$root/plain" "alias \"\$A\", an alias defined here, $MAY_MOVE" \
  "#5300 a merge behind an alias whose definition is a variable"
unread_move "eval \"\$GO\"; $MERGE 7" "$root/plain" "eval \"\$GO\", an eval of a variable, $MAY_MOVE" "#5300 a merge behind an eval of a variable"
unread_move "eval \"\$(echo cd \$X)\"; $MERGE 7" "$root/plain" "eval \"\$(echo cd \$X)\", an eval of a variable, $MAY_MOVE" \
  "#5300 a merge behind an eval of a substitution"
unread_move "source ./go.sh; $MERGE 7" "$root/plain" "source ./go.sh, a sourced file, $MAY_MOVE" "#5300 a merge behind a sourced file"
unread_move ". ./go.sh; $MERGE 7" "$root/plain" ". ./go.sh, a sourced file, $MAY_MOVE" "#5300 a merge behind a file sourced with a dot"
unread_move "trap 'cd /tmp' EXIT; $MERGE 7" "$root/plain" "trap 'cd /tmp' EXIT, a trap, $MAY_MOVE" "#5300 a merge beside a trap"
unread_move "trap \"\$@\"; $MERGE 7" "$root/plain" "trap \"\$@\", a trap, $MAY_MOVE" "#5300 a merge beside a trap whose words are a variable"
unread_move "find $root/deep -maxdepth 0 -execdir $MERGE 7 \\;" "$root/plain" "find -execdir" \
  "#5300 a merge find runs in the folder of each file it finds"
# Refused by design, though a substitution is a subshell and such a variable most often holds
# true: where a step stands in the command is not read.
unread_move "N=\$(\$GH pr view 7 --json number -q .number); $MERGE \"\$N\"" "$root/plain" "\$GH, a command named by a variable, $MAY_MOVE" \
  "#5300 a merge behind a command named by a variable inside a substitution"
unread_move "if \$ok; then $MERGE 7; fi" "$root/plain" "\$ok, a command named by a variable, $MAY_MOVE" \
  "#5300 a merge behind a condition that is a variable"
unread_move "builtin source ./go.sh; $MERGE 7" "$root/plain" "source ./go.sh, a sourced file, $MAY_MOVE" "control: a file sourced behind builtin"
unread_move "command eval \"\$GO\"; $MERGE 7" "$root/plain" "eval \"\$GO\", an eval of a variable, $MAY_MOVE" "control: an eval of a variable behind command"
# A step that can change folder is no sign one was meant, so the ways on are to name the
# repository or to run the step apart, never to write a cd.
mt_runs_merge "cd $root/deep && source .env && $MERGE 7" "$root/plain" </dev/null; mt_api_merge_untold "cd $root/deep && source .env && $MERGE 7" || :
if [[ "$MT_API_WHY" == *'(source .env, a sourced file, '* && "$MT_API_WHY" == *'--repo <owner>/<name>'* \
  && "$MT_API_WHY" == *'in a command of its own'* && "$MT_API_WHY" != *'cd <path>'* ]]; then pass
else fail "#5300 the refusal for a step that can change folder says to name the repository or run the step apart (said [$MT_API_WHY])"; fi
# A cd handed to a runner that is a program is a program of its own, and moves no shell. So is
# anything else a program is handed, a command named by a variable among them.
placed "sudo cd $root/deep; $MERGE 7" "$root/plain" "$root/plain" "#5300 a cd handed to sudo moves no shell"
placed "env cd $root/deep; $MERGE 7" "$root/plain" "$root/plain" "#5300 a cd handed to env moves no shell"
placed "timeout 60 \"\$TOOL\" x; $MERGE 7" "$root/plain" "$root/plain" "#5300 a command named by a variable that a program is handed moves no shell"
# A one line command's comment runs to the end of the line, whatever stands behind a ; in it.
placed "cd $root/deep && $MERGE 7 --squash # merged; source of truth" "$root/plain" "$root/deep" \
  "#5300 the word source behind a ; in a comment is no sourced file"
placed "cd $root/deep && $MERGE 7 --squash # squash; trap 'x' EXIT; \$P x" "$root/plain" "$root/deep" \
  "#5300 a trap and a variable behind a ; in a comment are no step"
placed "cd $root/deep && $MERGE 7 --squash # note; f() ( x ); g() { y; }" "$root/plain" "$root/deep" \
  "#5300 a function's header behind a ; in a comment defines no function"
unread_move "cd $root/deep && $MERGE 7 --squash"$'\n'"source ./go.sh # note" "$root/plain" "source ./go.sh, a sourced file, $MAY_MOVE" \
  "control: a sourced file on the line after a comment free merge is a step"
# With nothing to read the command (no python3, or no reader's file), the forms are found by their
# words in the crude cut, and the merge is refused all the same: the two readings must not part
# on whether a merge is judged as this folder's.
told() {  # $1 = command, $2 = what: no gate is told the merge cannot be placed
  if mt_api_merge_untold "$1"; then fail "$2: refused (said [$MT_API_WHY])"; else pass; fi
}
saved_sw="$MT_SHELL_WORDS"; saved_ps="$PS_SHELL_WORDS"; MT_SHELL_WORDS="$root/no-reader.py"; PS_SHELL_WORDS="$root/no-reader.py"
unread_move "pushd \"\$X\" && $MERGE 7 --squash" "$root/plain" "pushd" "#5300 with no reader, a merge behind a pushd"
unread_move "command cd \"\$X\" && $MERGE 7 --squash" "$root/plain" "a cd written a way no gate reads" \
  "#5300 with no reader, a merge behind a cd run through command"
unread_move "env -C \"\$X\" $MERGE 7 --squash" "$root/plain" "env -C" "#5300 with no reader, a merge started in another folder by env -C"
unread_move "f() { cd \"\$1\" && $MERGE 7 --squash; }; f $root/deep" "$root/plain" \
  "a shell function, in a command that changes folder" "#5300 with no reader, a merge inside a shell function that changes folder"
unread_move "find $root/deep -maxdepth 0 -execdir $MERGE 7 \\;" "$root/plain" "find -execdir" "#5300 with no reader, a merge find runs in each file's folder"
unread_move "source ./go.sh; $MERGE 7" "$root/plain" "source ./go.sh, a sourced file, $MAY_MOVE" "#5300 with no reader, a merge behind a sourced file"
unread_move "\$P \"\$X\" && $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable"
unread_move "chdir \"\$X\" && $MERGE 7 --squash" "$root/plain" "chdir" "#5300 with no reader, a merge behind a chdir"
unread_move "pushd \"\$X\" && $MERGE 7 --squash && popd" "$root/plain" "pushd" "#5300 with no reader, a merge between a pushd and a popd"
unread_move "eval \"cd \$X\" && $MERGE 7 --squash" "$root/plain" "a cd written a way no gate reads" \
  "#5300 with no reader, a merge behind an eval that holds a cd"
unread_move "eval \"\$GO\" && $MERGE 7" "$root/plain" "eval \"\$GO\", an eval, $MAY_MOVE" "#5300 with no reader, a merge behind an eval of a variable"
unread_move "alias \"\$A\"; go; $MERGE 7" "$root/plain" "alias \"\$A\", an alias defined here, $MAY_MOVE" \
  "#5300 with no reader, a merge behind an alias whose definition is a variable"
unread_move "trap \"\$T\" EXIT; $MERGE 7" "$root/plain" "trap \"\$T\" EXIT, a trap, $MAY_MOVE" "#5300 with no reader, a merge beside a trap"
unread_move "A=1 \$P \"\$X\"; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable behind an assignment"
unread_move "A=\"x y\" \$P z; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable behind an assignment of two words"
unread_move "N=\$(\$GH pr view 7 --json number); $MERGE \"\$N\"" "$root/plain" "\$GH, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable inside a substitution"
unread_move "\$P merge x; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable whose words hold merge"
# The rule on a merge through a variable speaks first for this one with no reader, so the row asks
# only that it is refused and placed nowhere.
left_running="\$P & $MERGE 7"
if mt_api_merge_untold "$left_running"; then pass
else fail "#5300 with no reader, a merge behind a command named by a variable left running: not refused"; fi
dir="$(mt_repo_dir "$left_running" "$root/plain")"; rc=$?
if [ -z "$dir" ] && [ "$rc" -eq 2 ]; then pass
else fail "#5300 with no reader, a merge behind a command named by a variable left running: mt_repo_dir placed it (rc=$rc, said [$dir])"; fi
unread_move "case x in a) \$P ;; esac; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable in a case's arm"
unread_move "command \$P x; $MERGE 7" "$root/plain" "\$P, a command named by a variable, $MAY_MOVE" \
  "#5300 with no reader, a merge behind a command named by a variable behind command"
unread_move "\`tool\` x; $MERGE 7" "$root/plain" "\`tool\`, a command named by a variable, $MAY_MOVE" \
  "control: with no reader, a merge behind a command named by a backquoted substitution"
# A control whose text holds a $ beside the letters sh or push is refused with no reader all the
# same, as a command nothing could read: a $ beside the letters sh (--squash) can make the name of
# a file a shell runs, and one beside the letters push (pushd) can make the name git. The reading
# of a folder change still finds nothing in such a control to refuse, which is what the control is
# for, so each is held to both.
unread_only() {  # $1 = command, $2 = what
  if mt_api_merge_untold "$1" && [[ "$MT_API_WHY" == "this command could not be read: "* ]]; then pass
  else fail "$2: not refused as a command nothing could read (said [$MT_API_WHY])"; fi
  if (mt__unplaced_why "$1" >/dev/null); then fail "$2: read as a merge beside a folder change no gate follows (said [$(mt__unplaced_why "$1")])"
  else pass; fi
}
unread_only "PR_REVIEW_READ=abc123 $MERGE \"\$N\" --squash" "control: with no reader, a merge behind its own assignment, its number a variable"
unread_only "GH_TOKEN=\"\$(gh auth token -u x)\" $MERGE \"\$N\" --squash" "control: with no reader, a merge behind an assignment of a quoted substitution"
told "PR_REVIEW_READ=abc123 $MERGE \"\$N\" --rebase" "control: with no reader, a merge behind its own assignment, its number a variable and no letters of a shell's name"
told "n=\$(gh pr view --json number -q .number); $MERGE \"\$n\"" "control: with no reader, a merge whose number a substitution of a written command gave"
told "gh pr checks 7 2>&1 | tail -3; $MERGE 7 --squash 2>&1" "control: with no reader, a merge beside a redirection that holds an &"
told "[ \"\$(gh pr view 7 --json state -q .state)\" = OPEN ] && $MERGE 7" "control: with no reader, a merge behind a test of a substitution"
told "$MERGE 7 --squash" "control: with no reader, a merge alone"
unread_only "pushd \"\$X\" && $MERGE 7 --repo acme/widget" "control: with no reader, a merge naming its repository behind a pushd"
told "log() { echo x; }; log; $MERGE 7" "control: with no reader, a function in a command that changes no folder"
# A piece nothing could read beside one merge is no second merge: the command is refused for what
# stands in it. Beside two merges it is refused as more than one pull request, as two alone are.
if why="$(mt_merge_span_why "eval \"\$GO\" && $MERGE 7 && $MERGE 8" "$root/plain")" && [[ "$why" == "this command runs more than one merge"* ]]; then pass
else fail "with no reader, two merges behind a piece nothing could read: not refused as more than one merge (said [$why])"; fi
if why="$(mt_merge_span_why "$MERGE 7 && $MERGE 8" "$root/plain")" && [[ "$why" == "this command runs more than one merge"* ]]; then pass
else fail "control: with no reader, two merges alone: not refused as more than one merge (said [$why])"; fi
MT_SHELL_WORDS="$saved_sw"; PS_SHELL_WORDS="$saved_ps"
# A folder change is looked for in the command, so a merge's record asked about with no command
# is placed nowhere, never read as a merge beside none.
no_command_rec=$'\x1f'"$MERGE 7 --squash"
mt__place "$no_command_rec" "$root/plain"
if [ "$MT_PLACE_UNREAD" = cd ] && [ -z "$MT_PLACE_DIR" ] && [ -n "$MT_PLACE_FORM" ]; then pass
else fail "#5300 a merge's record placed with no command handed over: placed (unread=[$MT_PLACE_UNREAD] dir=[$MT_PLACE_DIR] form=[$MT_PLACE_FORM])"; fi
mt__place "$no_command_rec" "$root/plain" ""
if [ "$MT_PLACE_UNREAD" = cd ] && [ -z "$MT_PLACE_DIR" ] && [ -n "$MT_PLACE_FORM" ]; then pass
else fail "#5300 a merge's record placed with an empty command: placed (unread=[$MT_PLACE_UNREAD] dir=[$MT_PLACE_DIR] form=[$MT_PLACE_FORM])"; fi
no_command_why="$(mt__form_why)"
if [[ "$no_command_why" == *"was not handed the command"* ]] && [[ "$no_command_why" != *"$UNREAD_MOVE"* ]]; then pass
else fail "#5300 a merge's record placed with no command: the sentence does not say the command was missing (said [$no_command_why])"; fi
mt__place "$no_command_rec" "$root/plain" "$MERGE 7 --squash"
if [ -z "$MT_PLACE_UNREAD" ] && [ "$MT_PLACE_DIR" = "$root/plain" ] && [ -z "$MT_PLACE_FORM" ]; then pass
else fail "control: the same record with its command is placed in the session's folder (unread=[$MT_PLACE_UNREAD] dir=[$MT_PLACE_DIR] form=[$MT_PLACE_FORM])"; fi
placed "\"\$HOME/bin/tool\" x && $MERGE 7" "$root/plain" "$root/plain" "control: a program run by a path that holds a variable moves no shell"
placed "alias; trap - EXIT; trap; $MERGE 7" "$root/plain" "$root/plain" "control: an alias listing and a trap put back set nothing"
placed "echo \"\$P\" source trap alias; $MERGE 7" "$root/plain" "$root/plain" "control: a variable and the words in an echo's arguments name no command"
placed "eval \"echo hi\"; $MERGE 7" "$root/plain" "$root/plain" "control: an eval of a string that changes no folder"
placed "source ./go.sh; $MERGE 7 --repo acme/widget" "$root/plain" "$root/plain" "control: a merge naming its repository beside a sourced file"
mt_runs_merge "pushd \"\$X\" && $MERGE 7" "$root/plain" </dev/null; mt_api_merge_untold "pushd \"\$X\" && $MERGE 7" || :
if [[ "$MT_API_WHY" == *'cd <path>'* && "$MT_API_WHY" == *'--repo <owner>/<name>'* ]]; then pass
else fail "#5300 the refusal says what to type in its place (said [$MT_API_WHY])"; fi
span_says "pushd \"\$X\" && $MERGE 7; $MERGE 8 --repo acme/widget" "$root/plain" \
  "pull request #7 in a folder that cannot be read before the command runs (pushd), pull request #8 in acme/widget" "$root/plain" \
  "#5300 a merge behind a pushd beside a merge that names its repository is a target of its own, named by the form"
eq "$(mt_merge_each "pushd \"\$X\" && $MERGE 7" "$root/plain")" $'\t\t'"7" \
  "#5300 mt_merge_each hands a merge behind a pushd no directory"
MT_SESSION_DIR="$root/plain"
if [[ "$(mt__unplaced_why "pushd \"\$X\" && $MERGE 7")" == "this command merges $UNREAD_MOVE (pushd)"* ]]; then pass
else fail "#5300 mt__unplaced_why names the form (said [$(mt__unplaced_why "pushd \"\$X\" && $MERGE 7")])"; fi
# What the reader says of each command, which is all the placing reads.
move_of() {  # $1 = command: the folder change the reader names for each of its commands, a | between
  local i end out=""
  ps__read "$1" || :
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do out="$out|${PS__R_MOVE[$i]-}"; i=$((i + 1)); done
  printf '%s' "${out#|}" | tr '\035' ','
}
eq "$(move_of 'pushd /x && ls')" "S:pushd|" "#5300 the reader names a pushd"
eq "$(move_of 'command cd /x; ls')" "S:command cd|" "#5300 the reader names a cd it does not follow"
eq "$(move_of 'cd /x && ls; builtin cd /y && ls')" "|||" "control: a cd the reader follows, behind builtin too, has no mark"
eq "$(move_of 'f() { ls; }; f')" "F:f||" "#5300 the reader names a function the command defines"
eq "$(move_of 'f() { cd /x; }')" "F:f|" "#5300 the cd that opens a function's body is the function's, never a form of its own"
eq "$(move_of 'env -C /x ls')" "R:env -C" "#5300 the reader names a runner that starts its command in another folder"
eq "$(move_of 'env -i ls; echo pushd')" "|" "control: a runner with no folder and a word in an echo are no folder change"
eq "$(move_of '$P /x; ls')" "V:\$P, a command named by a variable, $MAY_MOVE|" "#5300 the reader names a command whose name is a variable"
eq "$(move_of 'source ./a.sh; trap "$T"')" "M:source ./a.sh, a sourced file, $MAY_MOVE|M:trap \"\$T\", a trap, $MAY_MOVE" \
  "#5300 the reader names a step that can change folder by its own mark"
eq "$(move_of 'timeout 5 $P x; sudo pushd /y; env source ./a.sh')" "||" "#5300 the reader names nothing a program is handed"
eq "$(move_of 'find /x -execdir ls \;')" "R:find -execdir|" "#5300 the reader names a find that runs its command in each file's folder"
eq "$(move_of 'ls # note; source x; $P y')" "||" "#5300 the reader names nothing behind a ; in a one line command's comment"
eq "$(move_of 'sudo cd /x; nice cd /y; command cd /z')" "||S:command cd" "#5300 the reader names no cd handed to a program, and the cd behind command"
eq "$(move_of 'echo "see f() (x)"; ls')" "|" "#5300 the reader names no function for a header in a quoted string"
# A merge that names its repository is that repository's wherever it runs, and a command with none
# of the forms is placed as it always was.
placed "pushd \"\$X\" && $MERGE 7 --repo acme/widget" "$root/plain" "$root/plain" "control: a merge naming its repository behind a pushd"
# A merge that names its repository is read from the folder it always was: a gate that reads a
# file of the checkout beside the pull request must not be sent to another checkout by a form.
placed "log() { echo x; }; cd $root/deep && $MERGE 7 --repo acme/widget" "$root/plain" "$root/deep" \
  "#5300 a merge naming its repository beside a function and a cd is read from the folder its cd names, as before"
placed "pushd \"\$X\"; cd $root/deep && $MERGE 7 --repo acme/widget" "$root/plain" "$root/deep" \
  "#5300 a merge naming its repository behind a pushd and a cd is read from the folder its cd names, as before"
eq "$(mt_merge_each "pushd \"\$X\"; cd $root/deep && $MERGE 7 --repo acme/widget; $MERGE 8 --repo acme/widget" "$root/plain")" \
  "$root/deep"$'\t'"acme/widget"$'\t'"7"$'\n'"$root/deep"$'\t'"acme/widget"$'\t'"8" \
  "#5300 mt_merge_each hands each merge naming its repository the folder it always did, beside a pushd"
placed "env -C \"\$X\" $MERGE https://github.com/acme/widget/pull/7" "$root/plain" "$root/plain" "control: a merge naming its pull request by a link, started by env -C"
placed "builtin cd $root/plain && $MERGE 7" "$root/parent" "$root/plain" "control: a cd behind builtin is followed"
placed "{ cd $root/plain && $MERGE 7; }" "$root/parent" "$root/plain" "control: a cd in a brace group is followed"
placed "env -C \"\$X\" ls; $MERGE 7" "$root/plain" "$root/plain" "control: env -C on another command moves no merge"
placed "env GH_TOKEN=x $MERGE 7" "$root/plain" "$root/plain" "control: env with no folder is no folder change"
placed "log() { echo \"\$1\"; }; log start; $MERGE 7" "$root/plain" "$root/plain" "control: a function in a command that changes no folder"
placed "echo pushd popd chdir; $MERGE 7" "$root/plain" "$root/plain" "control: the words in an echo are no folder change"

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


echo "merge-target: a merge through the GitHub API (claude-config#1181)"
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
# Single quoted: a word reader that ends the outer double quote at the one opening this string
# cuts the string into words of the command, and a merge among them is refused as handed to eq.
eq "$(mt_repo_flag 'GH_TOKEN=$(gh auth token -u x; true) GH_REPO=acme/widget gh pr merge 7')" "acme/widget" "#4873 GH_REPO is read beside a setting whose value is a substitution"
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

mt_harness_result
