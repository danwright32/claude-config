#!/usr/bin/env bash
#
# suite-arms-check.sh: the one answer to whether a test suite arms its own wall clock
# (claude-config#465, #2330).
#
# Sourced, never executed. Every suite the runner runs sources lib/suite-deadline.sh and calls
# suite_deadline_arm near its top, so run directly it is bounded and takes what it started with it
# when it stops. Two places ask whether a suite does: test-suite-deadline.sh, over every suite the
# runner runs, in the full suite; and scanners-before-push.sh, over each test-*.sh a push adds or
# changes, as the push delivers it. Until #2330 only the first asked, so on 2026-11-05 a suite pushed
# without it was found in CI about 40 minutes later. Both call this, so they cannot disagree about a file (L655,
# L370).
#
# A suite arms when it SOURCES the helper and CALLS suite_deadline_arm, each on a line of its own
# that is code rather than a comment, so a suite that only talks about the deadline, as
# test-suite-deadline.sh does in its fixtures' text, does not answer for one that has it (L135,
# L178).

# Why a suite that does not arm is refused, in the words both callers use.
SUITE_ARMS_WHY="do not source lib/suite-deadline.sh and call suite_deadline_arm, so run directly they have no wall clock and nothing stops what they start"

# suite_arms_deadline <suite file> -> 0 when it sources the helper and arms it, 1 when it does not,
# and 2 when the file cannot be read, which is neither verdict and is never reported as one (L10).
suite_arms_deadline() {
  [ -f "$1" ] && [ -r "$1" ] || return 2
  grep -Eq '^[[:space:]]*(\.|source)[[:space:]]+[^#]*suite-deadline\.sh' "$1" 2>/dev/null || return 1
  grep -Eq '^[[:space:]]*suite_deadline_arm([[:space:]]|$)' "$1" 2>/dev/null || return 1
  return 0
}

# Why a suite that runs git before it arms is refused (claude-config#5058). It claims only what the
# reading below sees in the suite's own lines.
SUITE_GIT_BEFORE_ARM_WHY="run git on a line of their own (git by name, quoted, by an absolute path, or through a variable the file sets to the name git or a path to it), or call one of their own functions that does, before they call suite_deadline_arm, which is what takes git's own repository settings (GIT_DIR and the rest, handed down by any git hook) out of the suite, so that git can act on the repository a hook named; arm first. Not read: git run by a file the suite sources before it arms"

# suite_git_before_arm <suite file> -> 0, printing the line number, when a line of the suite's own
# code runs git before the suite arms (or in a suite that never arms); 1 when none does; 2 when the
# file cannot be read. A plain reading of the text, as suite_arms_deadline is:
#   - git runs where the word git, "git", 'git', an absolute path ending /git, or $V, ${V} or
#     "${V[@]}" for a variable V the file sets to one of those, stands as a command word: after the
#     start of a line, a space, a ; & | ( { ! or a backquote, or opening a $( ).
#   - A function's lines (from its `name()` line to the } at that line's indent, or that one line)
#     run when a line outside every function calls it, never where it is defined. A function that
#     calls suite_deadline_arm arms the suite where it is first called.
#   - Comment lines are not code. Prose before the arm using git as a command word reads as a run,
#     and is reworded rather than exempted.
# Not read: a file the suite sources, and a function called from inside another function.
suite_git_before_arm() {
  [ -f "$1" ] && [ -r "$1" ] || return 2
  awk '
    BEGIN {
      sq = "\047"
      lead = "(^|[[:space:];&|({`!]|\\$\\()"
      tail = "([[:space:];)|&<>]|$)"
    }
    function cleaned(s) { gsub(/[A-Za-z_][A-Za-z0-9_]*=\([^)]*\)/, "", s); return s }
    FNR == 1 { pass++ }
    pass == 1 {
      if ($0 ~ /^[[:space:]]*#/) next
      if (match($0, /^[[:space:]]*((export|local|readonly)[[:space:]]+|declare[[:space:]]+-[A-Za-z]+[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=/)) {
        vname = substr($0, 1, RLENGTH - 1); sub(/^.*[[:space:]]/, "", vname)
        val = substr($0, RLENGTH + 1); gsub(/["(]/, "", val); gsub(sq, "", val)
        if (val ~ /^(\/[^[:space:]]*\/)?git([[:space:])]|$)/) vars[vname] = 1
      }
      if (open) {
        infn[FNR] = fname
        if ($0 ~ ("^" oind "\\}")) open = 0
        next
      }
      if ($0 ~ /^[[:space:]]*[A-Za-z_][A-Za-z0-9_:-]*[[:space:]]*\(\)/ || $0 ~ /^[[:space:]]*function[[:space:]]+[A-Za-z_]/) {
        match($0, /^[[:space:]]*/); oind = substr($0, 1, RLENGTH)
        fname = $0; sub(/^[[:space:]]*/, "", fname); sub(/^function[[:space:]]+/, "", fname); sub(/[[:space:]({].*$/, "", fname)
        infn[FNR] = fname
        if ($0 ~ /\{/ && $0 ~ /\}[[:space:]]*;?[[:space:]]*$/) next
        open = 1
      }
      next
    }
    pass == 2 && !built {
      g = "(git|\"git\"|" sq "git" sq "|\"?/[^[:space:]\"" sq "]*/git\"?|" sq "/[^[:space:]" sq "]*/git" sq
      for (v in vars) g = g "|\"?\\$" v "\"?|\"?\\$\\{" v "(\\[@\\])?\\}\"?"
      gitre = lead g ")" tail
      built = 1
    }
    pass == 2 {
      if ($0 ~ /^[[:space:]]*#/) next
      s = cleaned($0)
      if (FNR in infn) {
        f = infn[FNR]
        if (s ~ gitre) fngit[f] = 1
        if ($0 ~ /(^|[[:space:];{])suite_deadline_arm([[:space:];}]|$)/) fnarm[f] = 1
        next
      }
      if ($0 ~ /^[[:space:]]*suite_deadline_arm([[:space:]]|$)/) exit
      for (f in fnarm) if (s ~ (lead f tail)) exit
      if (s ~ gitre) { print FNR; found = 1; exit }
      for (f in fngit) if (s ~ (lead f tail)) { print FNR; found = 1; exit }
    }
    END { exit found ? 0 : 1 }
  ' "$1" "$1" 2>/dev/null
}
