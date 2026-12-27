#!/usr/bin/env bash
# Tests that every hook registered before a Bash call answers for a command whose program or
# subcommand is written with a quote or a backslash inside the word as it answers for the plain
# command (claude-config#5179). bash and zsh take the quoting out before they run the word, so
# `g\it push`, `"g"it push` and `git 'p'ush` all run git push, and a hook that left on its first
# text test for holding no such word passed them unread.
#
# Each row is a hook and a plain command it reads. The row first shows the hook does read the
# plain command (its answer differs from its answer to a command naming nothing), then asks each
# spelling for the same answer: the same exit code, the same word on whether python3 was started
# (the reader every gate reads a command with), and the same word on whether it said anything.
# The hooks run with a home folder of their own, in a folder that is no repository, and with a
# gh that reaches no network, so what is compared is how far each hook reads, never a verdict
# that depends on a repository's state. One section stands in a repository of its own, where
# the merge gates answer for a push by what it can land.
#
# The table is held to payload/settings.hooks.json: a hook registered before a Bash call that
# is neither in the table nor named below with why it has no row fails the suite, so the next
# gate added is measured or its absence is written down.
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
check_eq() { if [[ "$3" == "$2" ]]; then check "$1" ok; else check "$1" "expected '$2', got '$3'"; fi; }

REAL_PY="$(command -v python3 || true)"
if [ -z "$REAL_PY" ] || [ ! -f "$SETTINGS" ]; then
  echo "FAIL: test-quoted-words: python3 or the hook settings file is missing, so no hook can be asked"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/quoted-words.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT
mkdir -p "$TMPROOT/bin" "$TMPROOT/home/.claude" "$TMPROOT/work" "$TMPROOT/payloads"
# A python3 that leaves a mark and then runs the real one, and a gh that only fails.
printf '%s\n' '#!/bin/bash' "echo x >> \"$TMPROOT/py-started\"" "exec \"$REAL_PY\" \"\$@\"" > "$TMPROOT/bin/python3"
printf '%s\n' '#!/bin/bash' 'exit 1' > "$TMPROOT/bin/gh"
chmod +x "$TMPROOT/bin/python3" "$TMPROOT/bin/gh"
# The publish gate says a notice once a session, on whatever command comes first. It is stamped
# as said, so no row's answer is that notice.
export WN_SCRIPTS_NOTICE_DIR="$TMPROOT/notice"
export DB_STANDING_OFF=1
mkdir -p "$WN_SCRIPTS_NOTICE_DIR" && : > "$WN_SCRIPTS_NOTICE_DIR/s1"

# The hooks that have no row, each with why. A hook in neither list fails the suite.
NO_ROW="
payload-write-gate.sh|its text test is for a payload/ path, not a program's name, and it is another change's to measure (claude-config#5149)
rtk-rewrite.sh|it refuses nothing: it hands the command to rtk's own binary, which declines to rewrite a quoted spelling, and the command then runs as typed
scratchpad-subagent-gate.sh|its text test is for a folder's path and the agent's id, and it reads every command naming the folder
read-only-query-allow.sh|it allows, never refuses, and only for a tool call that is no Bash command
slack-drafts-only-gate.sh|it reads every Bash command with no word tested first
slack-message-gate.sh|it refuses nothing while it only records (claude-config#5091), and its first test is for the words git and commit as typed, so a commit spelled with quotes inside a word leaves no record
announce-label-ask.sh|its first test is for a label's name, not a program's, so it is asked rows of its own in place of the table's: the lines it cannot read, further down
"

# hook|who|what stands in front|program|subcommand|the rest
ROWS="
push-scope-notice.sh|main||git|push|origin main
require-tests-before-push.sh|main||git|push|origin main
simplify-before-push.sh|main||git|push|origin main
check-style-guide.sh|main||git|push|origin main
check-grep-quiet-invert.sh|main||git|push|origin main
check-duplication.sh|main||git|push|origin main
check-public-assets.sh|main||git|push|origin main
check-deferrals.sh|main||git|push|origin main
check-doc-issue-refs.sh|main||git|push|origin main
check-bundle-budget.sh|main||git|push|origin main
lessons-advisory.sh|main||git|push|origin main
linux-sections-before-push.sh|main||git|push|origin main
scanners-before-push.sh|main||git|push|origin main
pr-review-push-gate.sh|main||git|push|origin main
check-work-names-publish.sh|main||gh|pr|comment 7 --body x
amend-force-push-gate.sh|agent||git|push|--force origin main
no-verify-gate.sh|agent||git|commit|--no-verify -m x
no-verify-gate.sh|agent||git|commit|-n -m x
no-verify-gate.sh|agent||git|push|--no-verify origin feature
env-print-gate.sh|agent||env||
block-red-merge.sh|main||gh|pr|merge 7 --squash
design-score-gate.sh|main||gh|pr|merge 7 --squash
pr-review-gate.sh|main||gh|pr|merge 7 --squash
require-changelog-tag.sh|main||gh|pr|merge 7 --squash
check-closing-merge.sh|main||gh|pr|merge 7 --squash
require-verification-run.sh|main||gh|pr|merge 7 --squash
check-work-names-merge.sh|main||gh|pr|merge 7 --squash
lessons-merge-gate.sh|main||gh|pr|merge 7 --squash
monitor-action-gate.sh|main||gh|pr|merge 7 --squash
block-red-merge.sh|main|gh pr |merge||7 --squash
design-score-gate.sh|main|gh pr |merge||7 --squash
pr-review-gate.sh|main|gh pr |merge||7 --squash
require-changelog-tag.sh|main|gh pr |merge||7 --squash
check-closing-merge.sh|main|gh pr |merge||7 --squash
design-score-gate.sh|main|gh issue |close||7
design-score-gate.sh|main|gh issue |delete||7
require-verification-run.sh|main|gh pr |merge||7 --squash
check-work-names-merge.sh|main|gh pr |merge||7 --squash
lessons-merge-gate.sh|main|gh pr |merge||7 --squash
monitor-action-gate.sh|main|gh pr |merge||7 --squash
check-closing-keyword.sh|main||gh|pr|create --title x --body y
review-before-pr-gate.sh|main||gh|pr|create --title x --body y
require-issue-fields.sh|main||gh|issue|create --title x --body y
no-session-link-in-comments.sh|main||gh|pr|comment 7 --body x
check-add-scope.sh|main||git|add|-A
check-gh-watch-interval.sh|main||gh|run|watch 123
check-gh-view-comments.sh|main||gh|issue|view 7 --comments
check-rtk-init.sh|main||rtk|init|-g
check-screenshot-window.sh|main||screencapture||-x /tmp/quoted-words.png
stacked-branch-delete-gate.sh|main||git|branch|-D feature
temp-worktree-gate.sh|main||git|worktree|add /tmp/quoted-words-wt -b x
temp-worktree-gate.sh|main||git|worktree|add \$(mktemp -d) -b x
db-write-ask.sh|main||psql||-c 'delete from t'
db-write-ask.sh|main||sqlite3||a.db 'drop table t'
check-wrapped-commands.sh|main|bash /tmp/quoted-words.sh && |git|status|
check-zsh-builtins.sh|main||log||show --last 1m
check-zsh-words.sh|main|F='src/a.ts src/b.ts'; |wc||-c \$F
check-zsh-words.sh|main|F='src/a.ts src/b.ts'; |echo||\$F
check-zsh-words.sh|main|P='a.ts b.ts'; |grep||\$P notes.txt
check-zsh-words.sh|main|P='x.ts y.ts'; |find||. -name \$P
check-zsh-words.sh|main|F='src/a.ts src/b.ts'; |ssh||host wc -l \$F
check-zsh-words.sh|main||export||G='git -C /x/y'; \$G status
check-command-rules.sh|main||gh|auth|switch
check-command-rules.sh|main||rg||-rl foo .
check-command-rules.sh|main||git|stash|pop
"

# The table against the settings file: every hook before a Bash call is in one list.
REGISTERED="$("$REAL_PY" -c '
import json, re, sys
d = json.load(open(sys.argv[1]))
seen = []
for ent in d.get("hooks", {}).get("PreToolUse", []):
    m = ent.get("matcher", "")
    if m and not re.fullmatch(m, "Bash"):
        continue
    for h in ent.get("hooks", []):
        name = h.get("command", "").split("/hooks/")[-1].split()[0]
        if name.endswith(".sh") and name not in seen:
            seen.append(name)
print("\n".join(seen))' "$SETTINGS" 2>/dev/null)"
[ -n "$REGISTERED" ] && check "the hooks registered before a Bash call were listed" ok \
  || check "the hooks registered before a Bash call were listed" "nothing was read from $SETTINGS, so no hook below was held to the table"
while IFS= read -r hook; do
  [ -n "$hook" ] || continue
  case "$ROWS$NO_ROW" in
    *$'\n'"$hook|"*) check "$hook is in the table or named as having no row" ok ;;
    *) check "$hook is in the table or named as having no row" "it is registered before a Bash call and is in neither list: give it a row, or say in NO_ROW why it has none" ;;
  esac
done <<< "$REGISTERED"
while IFS='|' read -r hook why; do
  [ -n "$hook" ] || continue
  [ -n "$why" ] && check "$hook has a reason for having no row" ok || check "$hook has a reason for having no row" "none is given"
done <<< "$NO_ROW"

# spelled <word> <how>: the word written another way that bash runs as the word.
spelled() {
  local w="$1" a b
  a="${w:0:1}"; b="${w:1}"
  case "$w" in -*) a="${w:0:2}"; b="${w:2}" ;; esac
  case "$2" in
    backslash) printf '%s\\%s' "$a" "$b" ;;
    double) printf '"%s"%s' "$a" "$b" ;;
    single) printf "'%s'%s" "$a" "$b" ;;
    empty) printf "%s''%s" "$a" "$b" ;;
    joined) printf '%s\\\n%s' "$a" "$b" ;;
    whole) printf '"%s"' "$w" ;;
    lead) printf '\\%s' "$w" ;;
    twokinds) printf '"%s"'"'%s'" "$a" "$b" ;;
    kindstwo) printf "'%s'"'"%s"' "$a" "$b" ;;
    digit)   # a backslash in front of the first digit inside the word; the word where it has none
      a=1
      while [ "$a" -lt "${#w}" ]; do
        case "${w:a:1}" in [0-9]) printf '%s\\%s' "${w:0:a}" "${w:a}"; return ;; esac
        a=$((a + 1))
      done
      printf '%s' "$w" ;;
    dollar) printf "\$'%s'" "$w" ;;
    coded) printf "\$'%s\\\\x%x%s'" "$a" "'${b:0:1}" "${b:1}" ;;
    escape)   # a backslash in front of the first b, f, n, r, t or u inside the word; the word where it has none
      a=1
      while [ "$a" -lt "${#w}" ]; do
        case "${w:a:1}" in [bfnrtu]) printf '%s\\%s' "${w:0:a}" "${w:a}"; return ;; esac
        a=$((a + 1))
      done
      printf '%s' "$w" ;;
  esac
}
# answer <hook> <who> <command>: exit code, py or -- for python3 started or not, said or quiet.
answer() { answer_at "$DIR/$1" "$2" "$3"; }
# answer_at <the hook's path> <who> <command>: the same, of a hook in any folder. The call is
# made in ANSWER_CWD where that is set, and in a folder that is no repository where it is not.
# The payload is written here, a command's backslash, double quote and line break as JSON writes
# them, so a row costs the hook's run and no python3 of the suite's own. zsh is named as the
# shell, since one gate refuses only what zsh would run.
answer_at() {
  local out rc py=-- said=quiet text="$3" agent=""
  rm -f "$TMPROOT/py-started"
  text="${text//\\/\\\\}"; text="${text//\"/\\\"}"; text="${text//$'\n'/\\n}"
  [ "$2" = agent ] && agent=', "agent_id": "a1"'
  printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "%s"}%s}' \
    "${ANSWER_CWD:-$TMPROOT/work}" "$text" "$agent" > "$TMPROOT/payloads/p.json"
  out="$(cd "${ANSWER_CWD:-$TMPROOT/work}" && HOME="$TMPROOT/home" SHELL=/bin/zsh PATH="$TMPROOT/bin:$PATH" bash "$1" < "$TMPROOT/payloads/p.json" 2>&1)"; rc=$?
  [ -e "$TMPROOT/py-started" ] && py=py
  [ -n "$out" ] && said=said
  printf '%s %s %s' "$rc" "$py" "$said"
}
plain_of() { printf '%s' "$1" | "$REAL_PY" "$DIR/lib/shell-words.py" plain; }   # a command as the reader writes it
join_words() {   # the words that are not empty, a space between
  local out="" w
  for w in "$@"; do [ -n "$w" ] && out="${out:+$out }$w"; done
  printf '%s' "$out"
}

echo "every hook answers for a word cut by quoting as for the plain word"
as_payload=0
while IFS='|' read -r hook who front program sub rest; do
  [ -n "$hook" ] || continue
  if [ ! -f "$DIR/$hook" ]; then check "$hook is beside this suite" "it is missing"; continue; fi
  plain="$front$(join_words "$program" "$sub" "$rest")"
  base="$(answer "$hook" "$who" "$plain")"
  idle="$(answer "$hook" "$who" "uptime")"
  if [ "$base" = "$idle" ]; then
    check "control: $hook reads [$plain]" "it answers [$base], as it does for a command naming nothing, so no spelling below was measured"
    continue
  fi
  check "control: $hook reads [$plain]" ok
  for how in backslash double single empty joined whole lead twokinds kindstwo digit dollar coded; do
    [ "$how" = digit ] && [ "$(spelled "$program" digit)" = "$program" ] && continue
    cmd="$front$(join_words "$(spelled "$program" "$how")" "$sub" "$rest")"
    check_eq "$hook, the program spelled $how [${cmd//$'\n'/<line break>}]" "$base" "$(answer "$hook" "$who" "$cmd")"
  done
  case "$sub" in
    ""|-*) ;;
    *)
      for how in backslash double single joined whole lead twokinds kindstwo dollar coded; do
        cmd="$front$(join_words "$program" "$(spelled "$sub" "$how")" "$rest")"
        check_eq "$hook, the subcommand spelled $how [${cmd//$'\n'/<line break>}]" "$base" "$(answer "$hook" "$who" "$cmd")"
      done ;;
  esac
  # The same command inside one that opens as a payload does (a brace, a quote and "tool_). The
  # library reads such a text as a payload unless the gate says it is a command, and in a payload
  # a single backslash in front of b, f, n, r, t or u is the payload's own.
  wrapped="$(answer "$hook" "$who" "{ \"tool_x\"; $plain; }")"
  if [ "$wrapped" = "$idle" ]; then
    check "control: $hook reads [$plain] inside a command that opens as a payload does" "it answers [$wrapped], as it does for a command naming nothing"
    continue
  fi
  for part in program sub; do
    word="${!part}"
    case "$word" in ""|-*) continue ;; esac
    esc="$(spelled "$word" escape)"
    [ "$esc" = "$word" ] && continue
    if [ "$part" = program ]; then cmd="$front$(join_words "$esc" "$sub" "$rest")"; else cmd="$front$(join_words "$program" "$esc" "$rest")"; fi
    as_payload=$((as_payload + 1))
    check_eq "$hook, [$cmd] inside a command that opens as a payload does" "$wrapped" "$(answer "$hook" "$who" "{ \"tool_x\"; $cmd; }")"
  done
done <<< "$ROWS"
check_eq "control: rows were asked inside a command that opens as a payload does" "asked" "$([ "$as_payload" -ge 40 ] && echo asked || echo "only $as_payload")"

echo "a cut flag, a cut word beside one, a cut word in a substitution a string holds and a judged value in a dollar quote are answered as the plain command is"
# hook|who|the plain command|a spelling of it. The plain command's answer is first shown to be
# no answer to a command naming nothing, so a row cannot pass for a gate that reads neither.
while IFS='|' read -r hook who plain cmd; do
  [ -n "$hook" ] || continue
  base="$(answer "$hook" "$who" "$plain")"
  if [ "$base" = "$(answer "$hook" "$who" "uptime")" ]; then
    check "control: $hook reads [$plain]" "it answers [$base], as it does for a command naming nothing"
    continue
  fi
  check_eq "$hook answers [$cmd] as it answers [$plain]" "$base" "$(answer "$hook" "$who" "$cmd")"
done <<'FLAGS'
no-verify-gate.sh|agent|git commit -n -m x|git c\ommit -\n -m x
no-verify-gate.sh|agent|git commit -n -m x|git "c"'ommit' "-"'n' -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git commit --no-verif\y -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git c\ommit --no-verif\y -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git c"om"mit "--no"'-verify' -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git c\ommit $'--no-verify' -m x
no-verify-gate.sh|agent|git push --no-verify origin feature|git pu\sh --n\o-verify origin feature
no-verify-gate.sh|agent|git push --no-verify origin feature|git 'pu'"sh" \--no-verify origin feature
amend-force-push-gate.sh|agent|git push --force origin main|git push --for\ce origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push "-"'-force' origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push '--for'"ce" origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push \--force origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push $'--force' origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push $'--f\x6frce' origin main
amend-force-push-gate.sh|agent|git push -f origin main|git push -\f origin main
amend-force-push-gate.sh|agent|git push -f origin main|git push "-"'f' origin main
amend-force-push-gate.sh|agent|git commit --amend -m x|git commit --am\end -m x
amend-force-push-gate.sh|agent|git commit --amend -m x|git commit "--"'amend' -m x
amend-force-push-gate.sh|agent|echo "$(git push --force origin main)"|echo "$(g\it pu\sh --f\orce origin main)"
no-verify-gate.sh|agent|echo "$(git commit -n -m x)"|echo "$(git c\ommit -\n -m x)"
env-print-gate.sh|agent|echo "$(env)"|echo "$(e\nv)"
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch 123 --interval $'30'
check-gh-watch-interval.sh|main|gh run watch 123 -i 30|gh run watch 123 -i $'30'
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch 123 --interval $'\x33\x30'
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch 123 --interval 3$'0'
check-gh-watch-interval.sh|main|gh pr checks 7 --watch --interval 30|gh pr checks 7 --watch --interval $'30'
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch $'30' --interval $'30'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f $'state=closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f state=$'closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f $'state=clo\x73ed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 --field state=closed|gh api -X PATCH repos/o/r/issues/7 --field $'state=closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/milestones/7 -f state=closed|gh api -X PATCH repos/o/r/milestones/7 -f $'state=closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 --field=state=closed|gh api -X PATCH repos/o/r/issues/7 --field=$'state=closed'
design-score-gate.sh|main|gh api repos/o/r/issues/7 -f state=closed|gh api repos/o/r/issues/7 -f $'state=clo\x73ed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f state=closed -f $'state_reason=not_planned'
FLAGS
# A flag's value written in a dollar quote reaches a reading of words as a $ and its text
# (`$'30'` as $30), which is how a variable reaches it. A gate that judges that one value asks
# the reader what was typed. A variable is still a value nobody can read, and a dollar quote
# is read for that value alone: an interval of a minute passes in either spelling.
WATCH='gh run watch 123 --interval'
check_eq "control: check-gh-watch-interval.sh passes an interval of 90 seconds in a dollar quote, as it does plain" \
  "$(answer check-gh-watch-interval.sh main "$WATCH 90")" "$(answer check-gh-watch-interval.sh main "$WATCH \$'90'")"
check_eq "control: check-gh-watch-interval.sh refuses an interval of 30 seconds and passes one of 90" "differ" \
  "$([ "$(answer check-gh-watch-interval.sh main "$WATCH 30")" != "$(answer check-gh-watch-interval.sh main "$WATCH 90")" ] && echo differ || echo same)"
check_eq "control: check-gh-watch-interval.sh leaves an interval held in a variable to run" \
  "$(answer check-gh-watch-interval.sh main "$WATCH 90")" "$(answer check-gh-watch-interval.sh main "$WATCH \$N")"
check_eq "control: check-gh-watch-interval.sh leaves an interval of \$30 to run where a dollar quote stands in another word" \
  "$(answer check-gh-watch-interval.sh main "$WATCH 90")" "$(answer check-gh-watch-interval.sh main "gh run watch \$'30' --interval \$30")"
PATCH='gh api -X PATCH repos/o/r/issues/7 -f'
check_eq "control: design-score-gate.sh passes a state that is not closed in a dollar quote, as it does plain" \
  "$(answer design-score-gate.sh main "$PATCH state=open")" "$(answer design-score-gate.sh main "$PATCH \$'state=open'")"
check_eq "control: design-score-gate.sh denies a close and passes a state that is not closed" "differ" \
  "$([ "$(answer design-score-gate.sh main "$PATCH state=closed")" != "$(answer design-score-gate.sh main "$PATCH state=open")" ] && echo differ || echo same)"
while IFS='|' read -r typed word want; do
  [ -n "$typed" ] || continue
  check_eq "the reader gives [$word] of [$typed] as [$want]" "$want" \
    "$(printf '%s' "$typed" | "$REAL_PY" "$DIR/lib/shell-words.py" dollar-word "$word")"
done <<'TYPED'
gh run watch 1 --interval $'30'|$30|30
gh run watch 1 --interval $'\x33\x30'|$\x33\x30|30
gh run watch 1 --interval $'\063\060'|$\063\060|30
gh run watch 1 --interval 3$'0'|3$0|30
gh run watch $'30' --interval $30|$30|$30
gh run watch $30 --interval $'30'|$30|30
gh run watch 1 --interval "$'30'"|$'30'|$'30'
gh run watch 1 --interval $30|$30|
gh run watch 1 --interval $'30'|$31|
gh api x -f $'state=closed'|$state=closed|state=closed
gh api x -f state=$'closed'|state=$closed|state=closed
gh api x -f $'state=clo\x73ed'|$state=clo\x73ed|state=closed
gh api x -f $'a b'|$a b|a b
gh api x -f $'it\'s'|$it\'s|
TYPED

echo "a gate whose lib/brace-pair.sh is gone or cut short answers for a cut word as it does with it"
# A gate that loads the library by its line is asked a word cut by quoting from a copy of the
# hooks with the library gone, and from one with it cut short above its code, where the load
# line's stand in answers. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh" || check "lib/hooks-without.sh loads" "it is missing beside this suite"
for bp_how in gone cut; do
  hooks_without "$TMPROOT/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$TMPROOT/bp-$bp_how"
  check_eq "amend-force-push-gate.sh with lib/brace-pair.sh $bp_how refuses [g\\it push --force origin main]" \
    "$(answer amend-force-push-gate.sh agent 'git push --force origin main')" "$(answer_at "$TMPROOT/bp-$bp_how/amend-force-push-gate.sh" agent 'g\it push --force origin main')"
  check_eq "amend-force-push-gate.sh with lib/brace-pair.sh $bp_how refuses [git \"pu\"sh --force origin main]" \
    "$(answer amend-force-push-gate.sh agent 'git push --force origin main')" "$(answer_at "$TMPROOT/bp-$bp_how/amend-force-push-gate.sh" agent 'git "pu"sh --force origin main')"
  check_eq "no-verify-gate.sh with lib/brace-pair.sh $bp_how refuses [git c\\ommit -n -m x]" \
    "$(answer no-verify-gate.sh agent 'git commit -n -m x')" "$(answer_at "$TMPROOT/bp-$bp_how/no-verify-gate.sh" agent 'git c\ommit -n -m x')"
  check_eq "check-wrapped-commands.sh with lib/brace-pair.sh $bp_how refuses [bash /tmp/quoted-words.sh && g\\it status]" \
    "$(answer check-wrapped-commands.sh main 'bash /tmp/quoted-words.sh && git status')" "$(answer_at "$TMPROOT/bp-$bp_how/check-wrapped-commands.sh" main 'bash /tmp/quoted-words.sh && g\it status')"
  check_eq "check-wrapped-commands.sh with lib/brace-pair.sh $bp_how refuses [ba'sh' /tmp/quoted-words.sh && git status]" \
    "$(answer check-wrapped-commands.sh main 'bash /tmp/quoted-words.sh && git status')" "$(answer_at "$TMPROOT/bp-$bp_how/check-wrapped-commands.sh" main "ba'sh' /tmp/quoted-words.sh && git status")"
  check_eq "db-write-ask.sh with lib/brace-pair.sh $bp_how asks about [ps\\ql -c 'delete from t']" \
    "$(answer db-write-ask.sh main "psql -c 'delete from t'")" "$(answer_at "$TMPROOT/bp-$bp_how/db-write-ask.sh" main "ps\\ql -c 'delete from t'")"
  check_eq "db-write-ask.sh with lib/brace-pair.sh $bp_how asks about [mon'go'sh --eval x]" \
    "$(answer db-write-ask.sh main "mongosh --eval x")" "$(answer_at "$TMPROOT/bp-$bp_how/db-write-ask.sh" main "mon'go'sh --eval x")"
  # The copy holds the hooks folder alone, and the design score gate's judge loads what stands
  # beside that folder, so there it refuses every command it is handed. The rows hold a cut
  # closing word to the answer the copy gives the plain one, which is no answer to a command
  # that closes nothing.
  ds_plain="$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main 'gh issue close 7')"
  check_eq "control: design-score-gate.sh with lib/brace-pair.sh $bp_how hands [gh issue close 7] to its judge" "differ" \
    "$([ "$ds_plain" != "$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main uptime)" ] && echo differ || echo same)"
  check_eq "design-score-gate.sh with lib/brace-pair.sh $bp_how answers [gh issue c\\lose 7] as the plain close" \
    "$ds_plain" "$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main 'gh issue c\lose 7')"
  check_eq "design-score-gate.sh with lib/brace-pair.sh $bp_how answers [gh issue \"de\"lete 7] as the plain close" \
    "$ds_plain" "$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main 'gh issue "de"lete 7')"
done
check_eq "control: db-write-ask.sh leaves on its screen for [echo 'go' sh], which cuts no word" \
  "$(answer db-write-ask.sh main uptime)" "$(answer db-write-ask.sh main "echo 'go' sh")"

echo "a gate with no library and no reader beside it answers a command that holds quoting as it did"
# With nothing to read by, a yes from the stand in could only be a refusal, and most commands
# hold a quote, a backslash or a line break. So the stand in asks about quoting only where the
# reader stands beside the hook, and a gate alone in a folder answers these commands as it
# answers one that holds none.
NL=$'\n'
for alone in announce-label-ask.sh check-rtk-init.sh check-work-names-publish.sh check-wrapped-commands.sh \
  db-write-ask.sh no-session-link-in-comments.sh pr-review-push-gate.sh review-before-pr-gate.sh; do
  mkdir -p "$TMPROOT/alone/${alone%.sh}" && cp "$DIR/$alone" "$TMPROOT/alone/${alone%.sh}/"
  idle="$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main uptime)"
  check_eq "$alone alone answers [grep -n 'foo' \"a b\"] as it answers uptime" \
    "$idle" "$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main "grep -n 'foo' \"a b\"")"
  check_eq "$alone alone answers a command of two lines as it answers uptime" \
    "$idle" "$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main "echo one${NL}echo two")"
  check_eq "$alone alone answers [printf 'a\\tb'] as it answers uptime" \
    "$idle" "$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main "printf 'a\\tb'")"
done
# The braced command is asked in an assignment: bash 3.2 expands a pair of braces in an argument
# even inside a command substitution in double quotes, and would ask about [ls src/a] instead.
alone_braced="$(answer_at "$TMPROOT/alone/pr-review-push-gate/pr-review-push-gate.sh" main 'ls src/{a,b}')"
check_eq "control: pr-review-push-gate.sh alone still refuses a command holding a pair of braces" "2 -- said" "$alone_braced"

echo "a word in a dollar quote is read as the shells run it"
# `$'git'` and `$'g\x69t'` run git, so the reader writes each plain and a gate answers it as
# it answers the plain command. An escape is decoded only where bash and zsh read it alike, and
# the word only where what it makes holds nothing but what a name, a flag or a path is written
# with: a tab in a dollar quote (`sort -t$'\t'`) is an argument's value and stays as typed, and
# so does bash's other dollar quote (`$"git"`), which zsh reads as a $ and a string. A double
# quoted string is left as typed whole, a substitution it holds included: a gate that judges
# what a substitution prints reads its words as typed there (`--title "$(\pwd)"` is refused by
# the publish gate for the backslash), and a gate's reading of a command's words still finds a
# word that a backslash or a quote cuts inside one.
WT='worktree add /tmp/quoted-words-wt -b x'
for how in dollar coded; do
  cmd="$(spelled git "$how") $WT"
  check_eq "temp-worktree-gate.sh answers the program spelled $how [$cmd] as the plain command" \
    "$(answer temp-worktree-gate.sh main "git $WT")" "$(answer temp-worktree-gate.sh main "$cmd")"
  check_eq "the reader writes [$cmd] plain" "git $WT" "$(plain_of "$cmd")"
done
check_eq "control: temp-worktree-gate.sh reads the plain command" "differs" \
  "$([ "$(answer temp-worktree-gate.sh main "git $WT")" != "$(answer temp-worktree-gate.sh main uptime)" ] && echo differs || echo same)"
# That gate's tests of a line's own text are asked of the line as typed and as written plain,
# and it refuses what either holds: written plain, `add"x"` is the word addx, and a line only a
# crude cut can read was refused for the add it holds as typed.
for crude in "git worktree add\"x\" /tmp/y 'unclosed" "git worktree move\"x\" a /tmp/y 'unclosed" "echo worktree add'x' \"unclosed"; do
  check_eq "temp-worktree-gate.sh refuses [$crude], which only a crude cut reads" "2 py said" "$(answer temp-worktree-gate.sh main "$crude")"
done
# The same of a command that is a variable or a substitution, refused for the add its line holds.
# In that second reading only a word that is one dollar quote whole is written plain, so the
# program in one above still gets the plain command's answer and no other dollar quote does.
while IFS= read -r unknown; do
  [ -n "$unknown" ] || continue
  check_eq "temp-worktree-gate.sh refuses [$unknown], whose command is known only as it runs" "2 py said" "$(answer temp-worktree-gate.sh main "$unknown")"
done <<'UNKNOWN'
$X worktree add"x" /tmp/y
`echo git` worktree add'x' /tmp/y
bash -c "$Y" worktree add"x" /tmp/y
eval "$Y" worktree add\x /tmp/y
$X worktree a\dd /tmp/y
$X worktree add$'x' /tmp/y
$'gi'"t" worktree add"x" /tmp/y
$'g it' worktree add"x" /tmp/y
UNKNOWN
check_eq "control: temp-worktree-gate.sh passes [\$X worktree addx /tmp/y], which places nothing" \
  "0 py quiet" "$(answer temp-worktree-gate.sh main '$X worktree addx /tmp/y')"
check_eq "temp-worktree-gate.sh answers [\$'git' worktree add\"x\" /tmp/y] as the plain command" \
  "$(answer temp-worktree-gate.sh main 'git worktree add"x" /tmp/y')" "$(answer temp-worktree-gate.sh main "\$'git' worktree add\"x\" /tmp/y")"
# db-write-ask.sh answers by both writings too. It asks before a line it cannot read that names a
# database client, and written plain `psql"x"` is the word psqlx, which names none.
while IFS= read -r unread; do
  [ -n "$unread" ] || continue
  check_eq "db-write-ask.sh asks before [$unread], which it cannot read and which names a client as typed" "0 py said" "$(answer db-write-ask.sh main "$unread")"
done <<'UNREAD'
psql"x" -c "drop table t" 'unclosed
supabase"x" db push 'unclosed
echo psql\x 'unclosed
echo "x"psql 'unclosed
bash -c "$Y" psql"x" -c "delete from t"
psql$'x' -c "drop table t" 'unclosed
UNREAD
check_eq "control: db-write-ask.sh passes [psqlx -c \"drop table t\" 'unclosed], which names no client" \
  "0 py quiet" "$(answer db-write-ask.sh main "psqlx -c \"drop table t\" 'unclosed")"
check_eq "control: db-write-ask.sh passes [psql\"x\" -c \"drop table t\"], which it can read" \
  "0 py quiet" "$(answer db-write-ask.sh main 'psql"x" -c "drop table t"')"
check_eq "db-write-ask.sh answers [supabase migration \$'list'] as the plain command" \
  "$(answer db-write-ask.sh main 'supabase migration list')" "$(answer db-write-ask.sh main "supabase migration \$'list'")"
# check-work-names-publish.sh and check-wrapped-commands.sh answer by both writings as well. The
# first refuses a line it cannot read that names a gh command that posts text, and the second a
# wrapper it cannot read beside git, gh or rtk: each for a name the line holds as typed.
while IFS= read -r unread; do
  [ -n "$unread" ] || continue
  check_eq "check-work-names-publish.sh refuses [$unread], which it cannot read and which names a posting command as typed" "0 py said" "$(answer check-work-names-publish.sh main "$unread")"
done <<'UNREAD'
gh pr create"x" --title t --body b 'unclosed
gh issue create"x" --title t --body b 'unclosed
gh pr comment"x" 7 --body b 'unclosed
gh api"x" -X DELETE repos/o/r/issues/7 'unclosed
gh "x"api -X POST repos/o/r/issues -f title=t 'unclosed
echo gh pr create"x" 'unclosed
UNREAD
check_eq "control: check-work-names-publish.sh passes [gh pr createx --title t --body b 'unclosed], which names no posting command" \
  "$(answer check-work-names-publish.sh main "gh pr view 7 'unclosed")" "$(answer check-work-names-publish.sh main "gh pr createx --title t --body b 'unclosed")"
check_eq "control: check-work-names-publish.sh passes [gh pr create\"x\" --title t --body b], which it can read" \
  "$(answer check-work-names-publish.sh main 'gh pr createx --title t --body b')" "$(answer check-work-names-publish.sh main 'gh pr create"x" --title t --body b')"
# A gh gate refuses a line it cannot read for what its text names as typed: a comment that
# carries the session link, and a command that may put the announce label on a pull request.
while IFS= read -r unread; do
  [ -n "$unread" ] || continue
  check_eq "no-session-link-in-comments.sh refuses [$unread], which it cannot read and which posts a comment as typed" "0 py said" "$(answer no-session-link-in-comments.sh main "$unread")"
done <<'UNREAD'
gh issue comment"x" 7 --body "Claude-Session: x" 'unclosed
gh"x" issue comment 7 --body "Claude-Session: x" 'unclosed
gh pr review"x" 7 --body "Claude-Session: x" 'unclosed
gh api"x" repos/o/r/issues/7/comments"x" -f body="Claude-Session: x" 'unclosed
UNREAD
check_eq "control: no-session-link-in-comments.sh refuses the plain [gh issue comment 7 --body \"Claude-Session: x\" 'unclosed]" \
  "0 py said" "$(answer no-session-link-in-comments.sh main "gh issue comment 7 --body \"Claude-Session: x\" 'unclosed")"
check_eq "control: no-session-link-in-comments.sh passes [gh issue commentx 7 --body \"Claude-Session: x\" 'unclosed], which posts no comment" \
  "0 py quiet" "$(answer no-session-link-in-comments.sh main "gh issue commentx 7 --body \"Claude-Session: x\" 'unclosed")"
check_eq "control: no-session-link-in-comments.sh passes [gh issue comment\"x\" 7 --body \"Claude-Session: x\"], which it can read" \
  "0 py quiet" "$(answer no-session-link-in-comments.sh main 'gh issue comment"x" 7 --body "Claude-Session: x"')"
while IFS= read -r unread; do
  [ -n "$unread" ] || continue
  check_eq "announce-label-ask.sh refuses [$unread], which it cannot read and which names gh and the label as typed" "0 py said" "$(answer announce-label-ask.sh main "$unread")"
done <<'UNREAD'
gh"x" pr edit 7 --add-label changelog/announce 'unclosed
gh\x pr edit 7 --add-label changelog/announce 'unclosed
gh api"x" repos/o/r/issues/7/labels -f "labels[]=changelog/announce" 'unclosed
gh label edit"x" changelog/announce 'unclosed
echo gh"x" --label changelog/announce 'unclosed
UNREAD
check_eq "control: announce-label-ask.sh refuses the plain [gh pr edit 7 --add-label changelog/announce 'unclosed]" \
  "0 py said" "$(answer announce-label-ask.sh main "gh pr edit 7 --add-label changelog/announce 'unclosed")"
check_eq "control: announce-label-ask.sh passes [ghx pr edit 7 --add-label changelog/announce 'unclosed], which names no gh" \
  "0 py quiet" "$(answer announce-label-ask.sh main "ghx pr edit 7 --add-label changelog/announce 'unclosed")"
while IFS= read -r unread; do
  [ -n "$unread" ] || continue
  check_eq "check-wrapped-commands.sh refuses [$unread], an unread wrapper beside a name as typed" "2 py said" "$(answer check-wrapped-commands.sh main "$unread")"
done <<'UNREAD'
bash -c "$Y" git"x" status
bash -c "$Y" rtk"x" init -g
bash -c "$Y" gh"x" pr merge 7
bash -c "$Y" "x"gh pr merge 7
bash -c "$Y" gh\x pr merge 7
eval "$Y" gh"x" pr merge 7
bash "$S" git"x" push
sh -c "$Y" -- rtk"x"
bash -c "$Y" git$'x' status
UNREAD
wc_ctl="$(answer check-wrapped-commands.sh main 'bash -c "$Y" gitx status')"
check_eq "control: check-wrapped-commands.sh passes [bash -c \"\$Y\" gitx status], which names none of the three" \
  "0 quiet" "${wc_ctl%% *} ${wc_ctl##* }"
check_eq "check-wrapped-commands.sh answers [eval \"\$'gh' pr edit 7 --add-label x\"] as the plain command" \
  "$(answer check-wrapped-commands.sh main 'eval "gh pr edit 7 --add-label x"')" "$(answer check-wrapped-commands.sh main "eval \"\$'gh' pr edit 7 --add-label x\"")"
# Both writings name one of the three here, and only the typed one names it beside the wrapper
# that is left once the declared script call is set aside.
wc_beside='bash ~/.claude/hooks/lib/issue-spool.sh note . "git thing" "me"; bash -c "$Y"'
check_eq "check-wrapped-commands.sh refuses [$wc_beside gh\"x\"], a wrapper left beside a name as typed" \
  "2 py said" "$(answer check-wrapped-commands.sh main "$wc_beside gh\"x\"")"
check_eq "check-wrapped-commands.sh refuses [$wc_beside g\"h\" pr merge 7], a wrapper left beside a name written plain" \
  "2 py said" "$(answer check-wrapped-commands.sh main "$wc_beside g\"h\" pr merge 7")"
wc_ctl="$(answer check-wrapped-commands.sh main "$wc_beside ghx")"
check_eq "control: check-wrapped-commands.sh passes [$wc_beside ghx]" "0 quiet" "${wc_ctl%% *} ${wc_ctl##* }"
# A command is judged in two writings and answered once: one line in the record of refusals,
# overridden or not, whichever writing the refusal comes from.
wc_ledger="$TMPROOT/wrapped-record/refusals.tsv"
wc_recorded() {   # $1 = a command: the hook's exit code and how many lines it recorded
  local said n=0
  rm -f "$wc_ledger"
  said="$(export WRAPPED_REFUSAL_LEDGER_DIR="${wc_ledger%/*}"; answer check-wrapped-commands.sh main "$1")"
  [ -f "$wc_ledger" ] && n="$(grep -c . "$wc_ledger")"
  printf '%s %s' "${said%% *}" "$n"
}
check_eq "control: check-wrapped-commands.sh records a refusal of the plain writing once" "2 1" "$(wc_recorded 'bash -c "$Y" g"i"t status')"
check_eq "check-wrapped-commands.sh records a refusal of the typed writing once" "2 1" "$(wc_recorded 'bash -c "$Y" git"x" status')"
check_eq "control: check-wrapped-commands.sh records an overridden refusal of the plain writing once" "0 1" "$(wc_recorded 'SKIP_WRAPPED_CHECK=1 bash -c "$Y" g"i"t status')"
check_eq "check-wrapped-commands.sh records an overridden refusal of the typed writing once" "0 1" "$(wc_recorded 'SKIP_WRAPPED_CHECK=1 bash -c "$Y" git"x" status')"
check_eq "check-wrapped-commands.sh records a refusal both writings make once" "2 1" "$(wc_recorded 'bash -c "$Y" g"i"t status; gh"x" pr view 7')"
check_eq "check-wrapped-commands.sh records an overridden refusal both writings make once" "0 1" "$(wc_recorded 'SKIP_WRAPPED_CHECK=1 bash -c "$Y" g"i"t status; gh"x" pr view 7')"
check_eq "check-wrapped-commands.sh records nothing for a command neither writing refuses" "0 0" "$(wc_recorded 'bash -c "$Y" gitx"y" status')"
# The interval is the word behind its flag, whatever other word of the command is cut the same.
check_eq "check-gh-watch-interval.sh answers [gh run watch 5 --interval \$'3' -R \$3] as it answers the plain interval" \
  "$(answer check-gh-watch-interval.sh main 'gh run watch 5 --interval 3 -R $3')" "$(answer check-gh-watch-interval.sh main "gh run watch 5 --interval \$'3' -R \$3")"
check_eq "check-gh-watch-interval.sh answers [gh run watch 5 -i \$'3' -R \$3] as it answers the plain interval" \
  "$(answer check-gh-watch-interval.sh main 'gh run watch 5 -i 3 -R $3')" "$(answer check-gh-watch-interval.sh main "gh run watch 5 -i \$'3' -R \$3")"
check_eq "control: check-gh-watch-interval.sh passes [gh run watch \$3 --interval \$'90'], a minute and a half" \
  "$(answer check-gh-watch-interval.sh main 'gh run watch 5 --interval 90')" "$(answer check-gh-watch-interval.sh main "gh run watch \$3 --interval \$'90'")"
check_eq "the reader gives the word behind --interval of [gh run watch 5 --interval \$'3' -R \$3]" "3" \
  "$(printf '%s' "gh run watch 5 --interval \$'3' -R \$3" | "$REAL_PY" "$DIR/lib/shell-words.py" dollar-word '$3' --interval)"
check_eq "the reader gives nothing for a word that is not behind the flag named" "" \
  "$(printf '%s' "gh run watch 5 --interval 90 -R \$'3'" | "$REAL_PY" "$DIR/lib/shell-words.py" dollar-word '$3' --interval)"
# A gate whose reader is missing cannot write a cut word plain, so it refuses a command that
# holds one as it refuses the plain command: temp-worktree-gate.sh with its judge's file gone, and
# that gate and design-score-gate.sh with no python3.
hooks_without "$TMPROOT/tw-gone" temp-worktree.py gone || rm -rf "$TMPROOT/tw-gone"
tw_plain="$(answer_at "$TMPROOT/tw-gone/temp-worktree-gate.sh" main 'git worktree add $(mktemp -d) -b x')"
check_eq "control: temp-worktree-gate.sh with lib/temp-worktree.py gone refuses the plain command" "2 py said" "$tw_plain"
check_eq "temp-worktree-gate.sh with lib/temp-worktree.py gone refuses [git w\\orktree add \$(mktemp -d) -b x]" \
  "$tw_plain" "$(answer_at "$TMPROOT/tw-gone/temp-worktree-gate.sh" main 'git w\orktree add $(mktemp -d) -b x')"
check_eq "temp-worktree-gate.sh with lib/temp-worktree.py gone refuses [git worktree \"ad\"d \$(mktemp -d) -b x]" \
  "$tw_plain" "$(answer_at "$TMPROOT/tw-gone/temp-worktree-gate.sh" main 'git worktree "ad"d $(mktemp -d) -b x')"
check_eq "control: temp-worktree-gate.sh with lib/temp-worktree.py gone passes [git status]" \
  "0 -- quiet" "$(answer_at "$TMPROOT/tw-gone/temp-worktree-gate.sh" main 'git status')"
NOPY="$TMPROOT/nopy"; mkdir -p "$NOPY"
for t in bash cat dirname sed head tail tr date mkdir rm mv grep cut wc printf env; do
  p="$(command -v "$t" 2>/dev/null)"; case "$p" in /*) ln -sf "$p" "$NOPY/$t" ;; esac
done
# nopy <hook> <the command, as JSON writes it>: the hook's exit code with no python3 and no jq.
nopy() {
  printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "%s"}}' "$TMPROOT/work" "$2" \
    | (cd "$TMPROOT/work" && HOME="$TMPROOT/home" PATH="$NOPY" "$NOPY/bash" "$DIR/$1" >/dev/null 2>&1; echo $?)
}
check_eq "control: design-score-gate.sh with no python3 refuses [gh issue close 7]" "2" "$(nopy design-score-gate.sh 'gh issue close 7')"
check_eq "design-score-gate.sh with no python3 refuses [gh issue c\\lose 7]" "2" "$(nopy design-score-gate.sh 'gh issue c\\lose 7')"
check_eq "design-score-gate.sh with no python3 refuses [gh issue \"de\"lete 7]" "2" "$(nopy design-score-gate.sh 'gh issue \"de\"lete 7')"
check_eq "control: design-score-gate.sh with no python3 passes [ls -la]" "0" "$(nopy design-score-gate.sh 'ls -la')"
check_eq "control: temp-worktree-gate.sh with no python3 refuses [git worktree add /tmp/quoted-words-wt]" "2" "$(nopy temp-worktree-gate.sh 'git worktree add /tmp/quoted-words-wt')"
check_eq "temp-worktree-gate.sh with no python3 refuses [git w\\orktree add /tmp/quoted-words-wt]" "2" "$(nopy temp-worktree-gate.sh 'git w\\orktree add /tmp/quoted-words-wt')"
check_eq "control: temp-worktree-gate.sh with no python3 passes [git status]" "0" "$(nopy temp-worktree-gate.sh 'git status')"
while IFS='|' read -r typed want; do
  [ -n "$typed" ] || continue
  check_eq "the reader writes [$typed] as [$want]" "$want" "$(plain_of "$typed")"
done <<'DOLLARS'
$'git' push origin feature:main|git push origin feature:main
git $'push' origin main|git push origin main
gh $'pr' merge 7|gh pr merge 7
g$'i't status|git status
"g"$'it' status|git status
$'g\151t' status|git status
g$''it status|git status
git push $'--f\x6frce' origin main|git push --force origin main
$"git" status|$"git" status
sort -t$'\t' -k2 f.tsv|sort -t$'\t' -k2 f.tsv
IFS=$'\n' read -r x|IFS=$'\n' read -r x
X=$'git' status|X=$'git' status
$'g\cit' status|$'g\cit' status
$'git push' origin main|$'git push' origin main
echo "$'g'it" status|echo "$'g'it" status
g\it status; sort -t$'\t' f|git status; sort -t$'\t' f
echo `git $'push' origin main`|echo `git push origin main`
echo "$($'git' push --force origin main)"|echo "$($'git' push --force origin main)"
x="$(g\it status)" y|x="$(g\it status)" y
gh issue create --title "$(\pwd)" --body x|gh issue create --title "$(\pwd)" --body x
echo "a `$'git' status` b"|echo "a `$'git' status` b"
echo "$((1+2)) $'x'y g\it"|echo "$((1+2)) $'x'y g\it"
echo "$(echo 'g'it" status|echo "$(echo 'g'it" status
DOLLARS
# An escape for a character by its number, which the two shells do not read alike. The backslash
# is joined on here, so this file holds no such escape for an editor to decode.
BACKSLASH='\'
BY_NUMBER="\$'g${BACKSLASH}u0069t' status"
check_eq "the reader leaves [$BY_NUMBER], which bash and zsh read apart, as typed" "$BY_NUMBER" "$(plain_of "$BY_NUMBER")"

echo "a gate that reads gh commands reads a cut gh inside a command a shell runs"
# The word gh inside `bash -c '...'`, a substitution or an eval stands in a quoted string, which
# the reader leaves as typed, so a gate's own test for the word is asked of what the string
# holds too. Each row is a gate and a gh command it answers for; the session link stands in a
# comment's body, where its gate refuses it.
CUT_GH='g\h'
while IFS='|' read -r hook inner; do
  [ -n "$hook" ] || continue
  idle="$(answer "$hook" main uptime)"
  while IFS= read -r shape; do
    [ -n "$shape" ] || continue
    plain="${shape//@/gh $inner}"
    cmd="${shape//@/$CUT_GH $inner}"
    base="$(answer "$hook" main "$plain")"
    if [ "$base" = "$idle" ]; then
      check "control: $hook reads [$plain]" "it answers [$base], as it does for a command naming nothing"
      continue
    fi
    check_eq "$hook answers [$cmd] as it answers [$plain]" "$base" "$(answer "$hook" main "$cmd")"
  done <<'SHAPES'
bash -c '@'
sh -c "@"
echo "$(@)"
echo `@`
eval '@'
SHAPES
done <<'WRAPPED'
check-work-names-publish.sh|pr create --title x --body y
check-work-names-publish.sh|issue create --title x --body y
check-work-names-publish.sh|pr comment 7 --body x
no-session-link-in-comments.sh|pr comment 7 --body Claude-Session:x
announce-label-ask.sh|pr edit 7 --add-label changelog/announce
WRAPPED

echo "in a repository, a cut word push gets the plain push's answer at the merge gates"
# The rows above run in a folder that is no repository, where a merge gate has nothing to read
# a push against. Here the gates stand in one: a branch one commit ahead of main, and an origin
# whose default branch is main. A push of main to main lands nothing and passes; a push of the
# branch onto main is refused, by an exit code or by a denial the gate prints. Each spelling is
# held to the answer of the plain push it runs.
REPO="$TMPROOT/repo"
git init -q --bare "$TMPROOT/origin.git" && git init -q "$REPO"
RG() { git -C "$REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
RG symbolic-ref HEAD refs/heads/main
RG commit -q --allow-empty -m one
RG remote add origin "$TMPROOT/origin.git"
RG push -q -u origin main 2>/dev/null
git -C "$TMPROOT/origin.git" symbolic-ref HEAD refs/heads/main
RG remote set-head origin main 2>/dev/null || true
RG checkout -q -b feature 2>/dev/null
RG commit -q --allow-empty -m two
check_eq "control: the repository stands on a branch one commit ahead of origin's main" "feature 1" \
  "$(RG branch --show-current) $(RG rev-list --count origin/main..HEAD 2>/dev/null)"
ANSWER_CWD="$REPO"
for hook in block-red-merge.sh design-score-gate.sh pr-review-gate.sh require-changelog-tag.sh check-closing-merge.sh \
  require-verification-run.sh check-work-names-merge.sh lessons-merge-gate.sh; do
  lands="$(answer "$hook" main 'git push origin feature:main')"
  nothing="$(answer "$hook" main 'git push --force origin main')"
  check_eq "control: $hook speaks up for [git push origin feature:main] in the repository" "said" "${lands##* }"
  check_eq "control: $hook passes [git push --force origin main] in the repository with nothing said" "0 quiet" "${nothing%% *} ${nothing##* }"
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    check_eq "$hook answers [$cmd origin feature:main] as the plain push, a refusal" "$lands" "$(answer "$hook" main "$cmd origin feature:main")"
    check_eq "$hook answers [$cmd --force origin main] as the plain push, a pass" "$nothing" "$(answer "$hook" main "$cmd --force origin main")"
  done <<'PUSHES'
g\it push
"g"it push
"g"'it' push
$'git' push
git pu\sh
git 'pu'sh
git $'push'
PUSHES
done
unset ANSWER_CWD

echo "an assignment is left as typed, so taking quoting off makes no override"
# A gate takes `NAME=1` in a command's text for its override and does not take `NAME="1"` for
# it. Written plain the second would be the first, and the gate would take an override the
# command does not set.
check_eq "the reader leaves a quoted value on its assignment" 'SKIP_WRAPPED_CHECK="1" git status' \
  "$(printf '%s' 'SKIP_WRAPPED_CHECK="1" g\it status' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "and a name that quoting cuts" 'SKIP_WRAPPED_CH"ECK"=1 git status' \
  "$(printf '%s' 'SKIP_WRAPPED_CH"ECK"=1 g\it status' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "check-wrapped-commands.sh refuses a script beside a cut git under an override written with a quoted value" \
  "$(answer check-wrapped-commands.sh main 'SKIP_WRAPPED_CHECK="1" bash /tmp/quoted-words.sh && git push')" \
  "$(answer check-wrapped-commands.sh main 'SKIP_WRAPPED_CHECK="1" bash /tmp/quoted-words.sh && git pu\sh')"
check_eq "control: that answer is a refusal" "2 py said" \
  "$(answer check-wrapped-commands.sh main 'SKIP_WRAPPED_CHECK="1" bash /tmp/quoted-words.sh && git push')"
check_eq "control: a flag that holds an equals sign is still written plain" 'git push --force-with-lease=x' \
  "$(printf '%s' 'git push --for"ce"-with-lease=x' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
# The elements of a list an assignment holds are its value, and no command's words until
# something expands the name. What a list could hide is read on: a substitution among its
# elements, the commands after it closes, and a `NAME=(` that stands inside a quoted string.
check_eq "the reader leaves the elements of a list an assignment holds as typed" \
  'ID=(-c user.name="a-b" -c user.email="a@b"); git status' \
  "$(printf '%s' 'ID=(-c user.name="a-b" -c user.email="a@b"); g\it status' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "a list that runs over lines too" "ID=(-c${NL}  user.name=\"a-b\"${NL})${NL}git status" \
  "$(printf '%s' "ID=(-c${NL}  user.name=\"a-b\"${NL})${NL}g\\it status" | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "control: a substitution among a list's elements is still written plain" \
  'X=(a"b"c $(git push --force origin main) de)' \
  "$(printf '%s' 'X=(a"b"c $(g\it push --force origin main) d"e")' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "control: a list opened inside a quoted string is no list, and the word after it is written plain" \
  'echo " X=(" git status' "$(printf '%s' 'echo " X=(" g\it status' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "control: a flag whose value opens with a parenthesis is no list" \
  'cmd --opt=(a bc)' "$(printf '%s' 'cmd --opt=(a "b"c)' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"

echo "a word ends where the shell ends it, so a word quoted whole in front of a ; or a < is left"
# A reserved word or a number quoted whole is a command's name or an argument. Read on past the
# ; or the < it stands against it would be written plain, and `'if';` would be the reserved word
# and `'2'<f` a descriptor's redirection.
check_eq "a word quoted whole in front of a ; is left as typed" "echo 'none'; git status" "$(plain_of "echo 'none'; g\\it status")"
check_eq "a reserved word quoted whole in front of a ; stays a command's name" "'if'; git status" "$(plain_of "'if'; g\\it status")"
check_eq "a number quoted whole in front of a < stays an argument" "echo '2'<f; git status" "$(plain_of "echo '2'<f; g\\it status")"
check_eq "control: a cut word in front of a ; is still written plain" "git status; git log" "$(plain_of "g\\it status; gi't' log")"

echo "a heredoc's body is left as typed unless the shell runs what it holds"
# What a command is fed is data to whoever reads it (a body posted, a file written), so the
# reader leaves it. A body a shell runs is a line of its own to the reader, and a substitution
# in a body the shell expands runs as the line's own commands do, so both are still read.
BODY_QUOTED="cat > f <<'EOF'${NL}Sess\\ion: x \"a\"b${NL}EOF${NL}\"g\"it status"
check_eq "a quoted heredoc's body is left as typed, the command after it written plain" \
  "cat > f <<'EOF'${NL}Sess\\ion: x \"a\"b${NL}EOF${NL}git status" "$(plain_of "$BODY_QUOTED")"
BODY_OPEN="cat > f <<EOF${NL}Sess\\ion: x \"a\"b${NL}EOF${NL}\"g\"it status"
check_eq "so is the body of one the shell expands, where it holds no substitution" \
  "cat > f <<EOF${NL}Sess\\ion: x \"a\"b${NL}EOF${NL}git status" "$(plain_of "$BODY_OPEN")"
BODY_RUNS="cat <<EOF${NL}\$(g\\it push --force origin main)${NL}EOF"
check_eq "a substitution in a body the shell expands is written plain" \
  "cat <<EOF${NL}\$(git push --force origin main)${NL}EOF" "$(plain_of "$BODY_RUNS")"
FORCE="$(answer amend-force-push-gate.sh agent 'git push --force origin main')"
check_eq "the force push gate refuses a cut word in a substitution in such a body" "$FORCE" "$(answer amend-force-push-gate.sh agent "$BODY_RUNS")"
check_eq "and in a body a shell is fed as its commands" "$FORCE" \
  "$(answer amend-force-push-gate.sh agent "bash <<'EOF'${NL}g\\it push --force origin main${NL}EOF")"
# The text test cannot tell a body from a command, so a body holding the shape costs a reader
# start. The reader then finds no command in it, and the call passes with nothing said.
check_eq "a quoted body that holds a cut word of no command is read and passed" \
  "0 py quiet" "$(answer amend-force-push-gate.sh agent "cat > f <<'EOF'${NL}a \"b\"c${NL}EOF")"
# A quote that stands alone in a body (an apostrophe in a sentence) closes at no quote after
# the body: read as one text, it took every command up to the next quote for a string.
APOS="cat > f <<'EOF'${NL}it's a note${NL}EOF${NL}"
check_eq "a quote alone in a body pairs with nothing after it, so a cut word on a later line is written plain" \
  "${APOS}git push --force origin main 'x'" "$(plain_of "${APOS}git pu\"sh\" --force origin main 'x'")"
check_eq "the database gate asks about a cut client after such a body as about the plain one" \
  "$(answer db-write-ask.sh main "${APOS}psql -c 'delete from t'")" "$(answer db-write-ask.sh main "${APOS}p\\sql -c 'delete from t'")"
check_eq "control: that answer is a question" "0 py said" "$(answer db-write-ask.sh main "${APOS}psql -c 'delete from t'")"
check_eq "a body inside a substitution is left as typed, the command after it written plain" \
  "x=\$(cat <<EOF${NL}it's \"a\"b${NL}EOF${NL}) && git status" "$(plain_of "x=\$(cat <<EOF${NL}it's \"a\"b${NL}EOF${NL}) && g\\it status")"
check_eq "a body given to a loop's end is left as typed, the commands round it written plain" \
  "while read x; do git status; done <<EOF${NL}a \"b\"c${NL}EOF${NL}echo finished" \
  "$(plain_of "while read x; do g\\it status; done <<EOF${NL}a \"b\"c${NL}EOF${NL}echo fi\"ni\"shed")"
# The words outside the bodies are one text to the shell: a quoted string that opens before a
# body closes after it, and one that follows a body holds what it holds, a quote and a
# backslash included.
BODY_HALF="cat > f <<EOF${NL}exec \"\$(command -v grep)\" \"\\\$@\"${NL}EOF${NL}"
STRING_AFTER="printf 'a \"%s/calls\"\\nexec \"%s\"' x"
check_eq "a string after a body that holds a substitution and a quote alone is left as typed" \
  "${BODY_HALF}${STRING_AFTER}" "$(plain_of "${BODY_HALF}${STRING_AFTER}")"
check_eq "a cut word after such a body is written plain, the string beside it left as typed" \
  "${BODY_HALF}git status; ${STRING_AFTER}" "$(plain_of "${BODY_HALF}g\\it status; ${STRING_AFTER}")"
check_eq "a string that opens before a body and closes after it hides no cut word behind it" \
  "x=\"\$(cat <<EOF${NL}it's${NL}EOF${NL})\"; git push --force origin main \"x y\"" \
  "$(plain_of "x=\"\$(cat <<EOF${NL}it's${NL}EOF${NL})\"; g\\it push --force origin main \"x y\"")"
SPANS="x=\"\$(cat <<EOF${NL}it's${NL}EOF${NL})\"; "
check_eq "the database gate asks about a cut client behind such a string as about the plain one" \
  "$(answer db-write-ask.sh main "${SPANS}psql -c 'delete from t'")" "$(answer db-write-ask.sh main "${SPANS}p\\sql -c 'delete from t'")"
check_eq "control: that answer is a question too" "0 py said" "$(answer db-write-ask.sh main "${SPANS}psql -c 'delete from t'")"
check_eq "two bodies opened on one line are both left as typed, the command after them written plain" \
  "cat <<A; cat <<'B'${NL}it's${NL}A${NL}a \"b\"c${NL}B${NL}git status" \
  "$(plain_of "cat <<A; cat <<'B'${NL}it's${NL}A${NL}a \"b\"c${NL}B${NL}g\\it status")"
check_eq "a body that never closes hides no cut word: the lines after its opener are read as commands" \
  "cat <<EOF${NL}git push --force origin main" "$(plain_of "cat <<EOF${NL}g\\it push --force origin main")"

echo "a command that cuts no word stays on the fast path"
# The other half: quoting that cuts no word starts no reader in a hook that reads none of the
# command's words. Each is asked of a push hook, a merge gate and the force push gate.
for hook in check-style-guide.sh block-red-merge.sh amend-force-push-gate.sh pr-review-push-gate.sh; do
  who=main; [ "$hook" = amend-force-push-gate.sh ] && who=agent
  idle="$(answer "$hook" "$who" "uptime")"
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    check_eq "$hook starts nothing for [$cmd]" "$idle" "$(answer "$hook" "$who" "$cmd")"
  done <<'QUIET'
echo "don't stop"
grep -n 'foo' file.txt
printf '%s\n' "$x"
tr '\n' ' ' < a.txt
sort -t$'\t' -k2 f.tsv
IFS=$'\n' read -r x
echo 'it'"'"'s' "a b"
ls "$HOME"/bin
jq '.a' f.json
sed 's/a/b/g' f
QUIET
done

echo "the Slack drafts gate can read a hook that loads the library, when a command runs it"
# That gate reads a script a command runs and every file it sources, and works out a sourced
# path only from a name the script sets where the gate still follows its variables, which ends
# at a case over the payload. A hook whose load line it cannot work out is refused whenever a
# command runs it, its own suite's command among them.
loaders=0
for f in "$DIR"/*.sh; do
  n="${f##*/}"
  case "$n" in test-*) continue ;; esac
  grep -q 'lib/brace-pair.sh" 2>/dev/null' "$f" || continue
  loaders=$((loaders + 1))
  got="$(answer slack-drafts-only-gate.sh main "bash $f")"
  check_eq "the Slack drafts gate passes [bash $n]" "0 quiet" "${got%% *} ${got##* }"
done
check_eq "control: hooks that load the library were found to ask about" "found" "$([ "$loaders" -ge 10 ] && echo found || echo "only $loaders")"
mkdir -p "$TMPROOT/sourced/lib" && printf '%s\n' 'x=1' > "$TMPROOT/sourced/lib/a.sh"
printf '%s\n' '#!/bin/bash' 'payload="$(cat)"' 'case "$payload" in' '  *x*)' \
  '    case "${BASH_SOURCE[0]}" in */*) D="${BASH_SOURCE[0]%/*}" ;; *) D=. ;; esac' '    . "$D/lib/a.sh" ;;' 'esac' > "$TMPROOT/sourced/inside.sh"
got="$(answer slack-drafts-only-gate.sh main "bash $TMPROOT/sourced/inside.sh")"
check_eq "control: it refuses a script that sources by a name set inside a case over the payload" "2 said" "${got%% *} ${got##* }"

echo "a commit whose git or commit is quoted whole, or stands behind a backslash, is a commit to the shared library"
# The gates fold a pending commit into what they judge when the command commits before it pushes,
# and ask the library's two patterns over the command's text for that. A word quoted whole holds
# no cut word, so nothing hands it to the reader: the patterns have to find it themselves.
# commit_reads <command>: whether it commits, and whether that commit stages every tracked change.
commit_reads() {
  (
    cd "$TMPROOT/work" || exit 0
    . "$DIR/lib/push-scope.sh" >/dev/null 2>&1 || { printf 'unloaded'; exit 0; }
    commits=no; all=no
    ps_commit_in_chain "$1" && commits=yes
    ps__commit_stages_all "$1" && all=yes
    printf 'commits=%s all=%s' "$commits" "$all"
  )
}
while IFS='|' read -r want typed; do
  [ -n "$typed" ] || continue
  check_eq "the library reads [$typed] as: $want" "$want" "$(commit_reads "$typed")"
done <<'COMMITS'
commits=yes all=no|"git" commit -m x
commits=yes all=yes|'git' commit -a -m x
commits=yes all=yes|\git commit -a -m x
commits=yes all=no|git "commit" -m x
commits=yes all=yes|git 'commit' -a
commits=yes all=yes|git \commit -a -m x
commits=yes all=yes|"git" "commit" -a
commits=yes all=yes|git -C /tmp 'commit' -am x
commits=yes all=yes|(git 'commit' -a) && git push
commits=yes all=no|git 'merge' --continue
commits=yes all=no|git merge '--continue'
commits=yes all=no|"git" merge --continue && git push
COMMITS
while IFS='|' read -r want typed; do
  [ -n "$typed" ] || continue
  check_eq "control: the library reads [$typed] as: $want" "$want" "$(commit_reads "$typed")"
done <<'COMMITS'
commits=yes all=no|git commit -m x
commits=yes all=yes|git commit -a -m x
commits=yes all=no|git merge --continue
commits=no all=no|git status
commits=no all=no|git 'status' -a
commits=no all=no|git 'commitx' -a
commits=no all=no|"gitx" commit -a
COMMITS
# The add and the commit are found by one reading of how a git and its subcommand may be written,
# so each way of writing the pair gets the same answer for an add as for a commit.
# Functions of their own, not written inside the substitution that asks: bash 3.2 ends a
# substitution at the first ) of a case written inside it.
written_whole() {   # $1 = how, $2 = the word
  case "$1" in
    plain) printf '%s' "$2" ;;
    double) printf '"%s"' "$2" ;;
    single) printf "'%s'" "$2" ;;
    dollar) printf "\$'%s'" "$2" ;;
    backslash) printf '\\%s' "$2" ;;
  esac
}
twins_apart() {   # prints each way of writing the pair that is not found as an add and as a commit
  local g s add commit adds commits all
  cd "$TMPROOT/work" || return 0
  . "$DIR/lib/push-scope.sh" >/dev/null 2>&1 || { printf 'unloaded'; return 0; }
  for g in plain double single dollar backslash; do
    for s in plain double single dollar backslash; do
      add="$(written_whole "$g" git) $(written_whole "$s" add) -A"
      commit="$(written_whole "$g" git) $(written_whole "$s" commit) -a"
      adds=no; commits=no; all=no
      ps__git_add_in_chain "$add" && adds=yes
      ps__commit_in_text "$commit" && commits=yes
      ps__stages_all_in_text "$commit" && all=yes
      [ "$adds$commits$all" = yesyesyes ] || printf '[%s] add=%s, [%s] commit=%s all=%s; ' "$add" "$adds" "$commit" "$commits" "$all"
    done
  done
}
apart="$(twins_apart)"
check_eq "an add and a commit are both found however the git and the subcommand are quoted whole" "" "${apart:0:300}"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
