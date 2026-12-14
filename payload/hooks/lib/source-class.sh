#!/usr/bin/env bash
#
# source-class.sh: is this changed file a TEST, or shipped SOURCE?
#
# Sourced, never executed. The classification two push gates share:
#   require-tests-before-push.sh  counts a change as needing a test (source) or being one (test)
#   simplify-before-push.sh       judges the source files in a push for simplification
#
# It lived inline in require-tests-before-push.sh until a second gate needed the same predicate.
# Copying it would have made two same-named classifiers either side of a boundary, which drift, and
# the drift is silent in the worst direction: one gate calling a file source while the other calls
# it a test (L263, L370, L613). So it moved here, and both gates source it.
#
# Every pattern is matched inside the shell (sc__match), and no program is started: the gates call
# these for every file a push carries inside a fixed time limit, so the cost of one call must not
# grow with the number of patterns (claude-config#4969). Each pattern is an extended regular
# expression, matched as `grep -E` matches one line, and the ones marked i without regard to case,
# as `grep -Ei`.
#
# Each of the three functions (sc__match, is_source, is_test) is defined exactly once;
# test-source-class.sh fails on a second definition, because bash keeps the last one without a word
# (the push-scope.sh precedent, claude-config#440). All three read only their arguments. The one
# shell state they change is BASH_REMATCH, which every match sets: sc__match turns nocasematch on
# or off for its match and puts it back as it found it before returning.

# 0 when the text matches the pattern, as `grep -Eq` (s) or `grep -Eiq` (i) reading the text would:
# a text of several lines matches when any one line does.
sc__match() {   # $1 = i or s  $2 = the pattern  $3 = the text
  local re="$2" line rc=1 had=0
  shopt -q nocasematch && had=1
  if [ "$1" = i ]; then shopt -s nocasematch; else shopt -u nocasematch; fi
  case "$3" in
    *$'\n'*)
      while IFS= read -r line; do
        [[ $line =~ $re ]] && { rc=0; break; }
      done <<SC_LINES
$3
SC_LINES
      ;;
    *) [[ $3 =~ $re ]] && rc=0 ;;
  esac
  if [ "$had" -eq 1 ]; then shopt -s nocasematch; else shopt -u nocasematch; fi
  return "$rc"
}

# A path that is a TEST file, by the conventions across every project here. The long tail of
# branches each carries the issue and the failure that added it; they are kept because a convention
# written as one project's directory is absent the moment the next project adopts it, and would read
# as coverage while covering nothing (L362).
is_test() {
  local f="$1"
  sc__match i '(^|/)(tests?|spec|__tests__|__mocks__)/' "$f" && return 0
  # Xcode test target folders (claude-config#930). Xcode names a test target's folder after the
  # target, `<Name>Tests` (OvertureTests, OvertureHostedTests, OvertureUITests), and a shared
  # helpers target is commonly `TestSupport`. A suite file in one whose own name does not end in
  # Tests read as SOURCE, so an Overture push that only added cases to
  # mac/OvertureTests/EngineDivergenceGate.swift was refused as untested and overridden.
  #
  # Deliberately CASE SENSITIVE and on a DIRECTORY segment that ENDS in the word, unlike the line
  # above: matched case blind, every folder whose name ends in the letters "tests" (contests/)
  # would count as a test directory, and a source file there could ride through the gate.
  sc__match s '(^|/)[^/]*(Tests|TestSupport)/' "$f"         && return 0
  sc__match i '\.(test|spec)\.[a-z0-9]+$' "$f"            && return 0
  # `test-foo.ts` / `test_foo.js` runnable test scripts (common in a scripts/
  # dir), but NOT test-only helpers like test-utils / test-setup / test-mocks.
  if sc__match i '(^|/)test[-_][^/]+\.(ts|tsx|js|jsx|mjs|cjs)$' "$f" \
     && ! sc__match i '(^|/)test[-_](utils?|helpers?|setup|fixtures?|mocks?|data|config)\.' "$f"; then
    return 0
  fi
  sc__match i '(^|/)test_[^/]+\.py$' "$f"                 && return 0
  sc__match i '_test\.(py|go|rb|dart|exs?)$' "$f"         && return 0
  # Deno names its tests `foo_test.ts`, which is the convention Supabase edge
  # function tests follow. Without this they read as untested source code.
  sc__match i '_test\.(ts|tsx|js|jsx|mjs|cjs)$' "$f"       && return 0
  sc__match i '_spec\.rb$' "$f"                           && return 0
  # `<rule>.cases.js` beside `<rule>.js` (ovation#130). Ovation's design rules ship as executable
  # functions with their cases in a sibling file, run by the ordinary suite. The classifier saw the
  # rule as source and the cases as nothing, so a push adding two cases, one of which failed on the
  # code as it stood, was blocked as untested and overridden. Those cases change every time a rule
  # does, and an override that becomes routine stops being a decision, which is how a gate is worn
  # down to nothing (L36).
  #
  # Matched by CONVENTION, not by that project's directory, for the reason every other branch here
  # is: a rule written as one repository's path is absent the moment the next project adopts the
  # convention, and it reads as coverage while covering nothing (L362).
  sc__match i '\.cases\.(ts|tsx|js|jsx|mjs|cjs)$' "$f"      && return 0
  # Test or Tests as a WORD before the extension: capitalised (FooTests.swift, FooTest.kt), or lower
  # case after a separator or as the whole name (foo_test.scala, test.swift). Deliberately CASE
  # SENSITIVE: matched case blind it took the last letters of ordinary names, so Latest.swift and
  # Contests.swift counted as tests and could satisfy the zero test floor for a source change.
  sc__match s '(Tests?|(^|[/_-])tests?)\.(java|kt|cs|swift|scala)$' "$f" && return 0
  sc__match i '(^|/)conftest\.py$' "$f"                   && return 0
  # Slate's database suites (claude-config#1698): scripts/verify-<name>-sql.ts, run by its DB replay
  # workflow against a throwaway Postgres and named apart from test-*.ts only because they need
  # Docker. A push adding only scripts/verify-calcom-retired-at-sql.ts was refused as untested.
  # Scoped to a scripts/ directory and the -sql.ts ending on purpose: the live verify-*.ts commands
  # beside them check production and are not tests.
  sc__match s '(^|/)scripts/verify-[^/]+-sql\.ts$' "$f"    && return 0
  # Shell suites (claude-config#95). A whole language of tests was invisible here, and the config
  # repo's suite is entirely shell: a push carrying a one line Python change and the assertion
  # covering it, in the same commit, was blocked as untested and the change was dropped rather
  # than overridden. A gate that refuses correct work teaches the override habit, and once that is
  # habit it stops blocking the pushes it should.
  #
  # Same helper exclusion as the JavaScript branch above, for the same reason: a file of shared
  # fixtures is not a test of anything, and counting one would let a real change ride in beside it.
  #
  # Deliberately NOT paired with adding .sh to is_source. That would start gating every shell edit
  # in every project at once, which is a separate decision with a much wider blast radius, and one
  # nobody has asked for. The consequence of leaving it is stated rather than hidden: a change to a
  # shell script still needs no test of its own here.
  if sc__match i '(^|/)(test[-_][^/]+|[^/]+[-_]test)\.(sh|bash|zsh)$' "$f" \
     && ! sc__match i '(^|/)test[-_](utils?|helpers?|setup|fixtures?|mocks?|data|config)\.' "$f"; then
    return 0
  fi
  return 1
}

is_source() {
  local f="$1"
  sc__match i '\.(ts|tsx|js|jsx|mjs|cjs|py|go|rs|rb|java|kt|kts|swift|scala|c|cc|cpp|h|hpp|cs|php|ex|exs|dart|m|mm)$' "$f" || return 1
  sc__match i '(^|/)(node_modules|vendor|dist|build|out|coverage|\.next|__generated__|generated|migrations?)/' "$f" && return 1
  sc__match i '\.d\.ts$' "$f" && return 1
  sc__match i '(^|/)[^/]*\.(config|setup|conf)\.[a-z0-9]+$' "$f" && return 1
  # One-off analysis scripts (scripts/check-*.js etc.) are throwaway
  # investigation tools, not shipped behavior -> exempt from the gate.
  sc__match i '(^|/)scripts/check[-_][^/]+\.(ts|tsx|js|jsx|mjs|cjs|py)$' "$f" && return 1
  # Production smoke scripts (scripts/smoke-*.ts) are hand-run verification tools
  # that hit the live system, so they cannot carry their own CI unit test ->
  # exempt them too, else every new smoke script needs a SKIP_TEST_CHECK
  # override (Slate #529, hit adding scripts/smoke-523-stickiness.ts in PR #528).
  sc__match i '(^|/)scripts/smoke[-_][^/]+\.(ts|tsx|js|jsx|mjs|cjs|py)$' "$f" && return 1
  # Hand-run diagnostics (scripts/diag-*.mjs, e.g. the live Google/SF credential
  # probes) are the same class as check-*/smoke-*: not shipped behavior and not
  # CI-testable -> exempt from the gate.
  sc__match i '(^|/)scripts/diag[-_][^/]+\.(ts|tsx|js|jsx|mjs|cjs|py)$' "$f" && return 1
  return 0
}
