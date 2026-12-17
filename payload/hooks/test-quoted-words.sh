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
# that depends on a repository's state.
#
# The table is held to payload/settings.hooks.json: a hook registered before a Bash call that
# is neither in the table nor named below with why it has no row fails the suite, so the next
# gate added is measured or its absence is written down.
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
mkdir -p "$WN_SCRIPTS_NOTICE_DIR" && : > "$WN_SCRIPTS_NOTICE_DIR/s1"

# The hooks that have no row, each with why. A hook in neither list fails the suite.
NO_ROW="
payload-write-gate.sh|its text test is for a payload/ path, not a program's name, and it is another change's to measure (claude-config#5149)
rtk-rewrite.sh|it refuses nothing: it hands the command to rtk's own binary, which declines to rewrite a quoted spelling, and the command then runs as typed
scratchpad-subagent-gate.sh|its text test is for a folder's path and the agent's id, and it reads every command naming the folder
read-only-query-allow.sh|it allows, never refuses, and only for a tool call that is no Bash command
slack-drafts-only-gate.sh|it reads every Bash command with no word tested first
announce-label-ask.sh|its first test is for a label's name inside a quoted argument, which no spelling of the program hides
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
db-write-ask.sh|main||psql||-c 'delete from t'
check-wrapped-commands.sh|main|bash /tmp/quoted-words.sh && |git|status|
check-zsh-builtins.sh|main||log||show --last 1m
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
# answer_at <the hook's path> <who> <command>: the same, of a hook in any folder.
# The payload is written here, a command's backslash, double quote and line break as JSON writes
# them, so a row costs the hook's run and no python3 of the suite's own. zsh is named as the
# shell, since one gate refuses only what zsh would run.
answer_at() {
  local out rc py=-- said=quiet text="$3" agent=""
  rm -f "$TMPROOT/py-started"
  text="${text//\\/\\\\}"; text="${text//\"/\\\"}"; text="${text//$'\n'/\\n}"
  [ "$2" = agent ] && agent=', "agent_id": "a1"'
  printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "%s"}%s}' \
    "$TMPROOT/work" "$text" "$agent" > "$TMPROOT/payloads/p.json"
  out="$(cd "$TMPROOT/work" && HOME="$TMPROOT/home" SHELL=/bin/zsh PATH="$TMPROOT/bin:$PATH" bash "$1" < "$TMPROOT/payloads/p.json" 2>&1)"; rc=$?
  [ -e "$TMPROOT/py-started" ] && py=py
  [ -n "$out" ] && said=said
  printf '%s %s %s' "$rc" "$py" "$said"
}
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
  for how in backslash double single empty joined whole; do
    cmd="$front$(join_words "$(spelled "$program" "$how")" "$sub" "$rest")"
    check_eq "$hook, the program spelled $how [${cmd//$'\n'/<line break>}]" "$base" "$(answer "$hook" "$who" "$cmd")"
  done
  case "$sub" in
    ""|-*) ;;
    *)
      for how in backslash double single joined whole; do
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

echo "a gate whose lib/brace-pair.sh is gone or cut short answers for a cut word as it does with it"
# The gates this change gave the library's load line: each is asked a word cut by quoting from a
# copy of the hooks with the library gone, and from one with it cut short above its code, where
# the load line's stand in answers. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh" || check "lib/hooks-without.sh loads" "it is missing beside this suite"
for bp_how in gone cut; do
  hooks_without "$TMPROOT/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$TMPROOT/bp-$bp_how"
  check_eq "amend-force-push-gate.sh with lib/brace-pair.sh $bp_how refuses [g\\it push --force origin main]" \
    "$(answer amend-force-push-gate.sh agent 'git push --force origin main')" "$(answer_at "$TMPROOT/bp-$bp_how/amend-force-push-gate.sh" agent 'g\it push --force origin main')"
  check_eq "amend-force-push-gate.sh with lib/brace-pair.sh $bp_how refuses [git \"pu\"sh --force origin main]" \
    "$(answer amend-force-push-gate.sh agent 'git push --force origin main')" "$(answer_at "$TMPROOT/bp-$bp_how/amend-force-push-gate.sh" agent 'git "pu"sh --force origin main')"
  check_eq "check-wrapped-commands.sh with lib/brace-pair.sh $bp_how refuses [bash /tmp/quoted-words.sh && g\\it status]" \
    "$(answer check-wrapped-commands.sh main 'bash /tmp/quoted-words.sh && git status')" "$(answer_at "$TMPROOT/bp-$bp_how/check-wrapped-commands.sh" main 'bash /tmp/quoted-words.sh && g\it status')"
  check_eq "check-wrapped-commands.sh with lib/brace-pair.sh $bp_how refuses [ba'sh' /tmp/quoted-words.sh && git status]" \
    "$(answer check-wrapped-commands.sh main 'bash /tmp/quoted-words.sh && git status')" "$(answer_at "$TMPROOT/bp-$bp_how/check-wrapped-commands.sh" main "ba'sh' /tmp/quoted-words.sh && git status")"
  check_eq "db-write-ask.sh with lib/brace-pair.sh $bp_how asks about [ps\\ql -c 'delete from t']" \
    "$(answer db-write-ask.sh main "psql -c 'delete from t'")" "$(answer_at "$TMPROOT/bp-$bp_how/db-write-ask.sh" main "ps\\ql -c 'delete from t'")"
  check_eq "db-write-ask.sh with lib/brace-pair.sh $bp_how asks about [mon'go'sh --eval x]" \
    "$(answer db-write-ask.sh main "mongosh --eval x")" "$(answer_at "$TMPROOT/bp-$bp_how/db-write-ask.sh" main "mon'go'sh --eval x")"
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

echo "a word in a dollar quote is left as typed, so a gate that refuses it goes on refusing it"
# `$'git'` and `$'g\x69t'` run git too. A word that starts with a $ is read by each gate as it
# reads a program held in a variable, and some refuse it as a program known only as it runs
# (the worktree gate here; the merge review gate and the design score gate the same way).
# Writing it plain would swap those refusals for the plain command's answer, and what a gate
# stops refusing is Dan's to decide, so the reader leaves such a word as typed.
for how in dollar coded; do
  cmd="$(spelled git "$how") worktree add /tmp/quoted-words-wt -b x"
  check_eq "temp-worktree-gate.sh refuses the program spelled $how [$cmd]" "2 py said" "$(answer temp-worktree-gate.sh main "$cmd")"
  check_eq "the reader leaves [$cmd] as typed" "$cmd" "$(printf '%s' "$cmd" | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
done
check_eq "the reader leaves a word in bash's other dollar quote as typed" '$"git" status' "$(printf '%s' '$"git" status' | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "the reader leaves a word a dollar quote is one piece of as typed" "g\$'i't status" "$(printf '%s' "g\$'i't status" | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"
check_eq "the reader writes a cut word plain beside one in a dollar quote, which it leaves" "git status; \$'git' status" "$(printf '%s' "g\\it status; \$'git' status" | "$REAL_PY" "$DIR/lib/shell-words.py" plain)"

echo "an assignment is left as typed, so taking quoting off makes no override"
# A gate takes `NAME=1` in a command's text for its override and does not take `NAME="1"` for
# it. Written plain the second would be the first, and a command refused today would pass.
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
plain_of() { printf '%s' "$1" | "$REAL_PY" "$DIR/lib/shell-words.py" plain; }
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
ls "$HOME"/bin
jq '.a' f.json
sed 's/a/b/g' f
QUIET
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
