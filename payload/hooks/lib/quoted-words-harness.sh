#!/usr/bin/env bash

QW_LIB="${BASH_SOURCE[0]%/*}"; [ "$QW_LIB" != "${BASH_SOURCE[0]}" ] || QW_LIB=.; QW_LIB="$(cd "${QW_LIB:-/}" && pwd)"
. "$QW_LIB/settings-file.sh" || {
  echo "FAIL: $(basename "$0"): lib/settings-file.sh is missing, so the hooks to ask cannot be listed. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SETTINGS="$(hook_settings_file "$DIR/..")"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
check_eq() { if [[ "$3" == "$2" ]]; then check "$1" ok; else check "$1" "expected '$2', got '$3'"; fi; }

REAL_PY="$(command -v python3 || true)"
if [ -z "$REAL_PY" ] || [ ! -f "$SETTINGS" ]; then
  echo "FAIL: $(basename "$0"): python3 or the hook settings file is missing, so no hook can be asked"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/quoted-words.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT
mkdir -p "$TMPROOT/bin" "$TMPROOT/home/.claude" "$TMPROOT/work" "$TMPROOT/payloads"
printf '%s\n' '#!/bin/bash' "echo x >> \"$TMPROOT/py-started\"" "exec \"$REAL_PY\" \"\$@\"" > "$TMPROOT/bin/python3"
printf '%s\n' '#!/bin/bash' 'exit 1' > "$TMPROOT/bin/gh"
chmod +x "$TMPROOT/bin/python3" "$TMPROOT/bin/gh"
export WN_SCRIPTS_NOTICE_DIR="$TMPROOT/notice"
export DB_STANDING_OFF=1
mkdir -p "$WN_SCRIPTS_NOTICE_DIR" && : > "$WN_SCRIPTS_NOTICE_DIR/s1"

NO_ROW="
payload-write-gate.sh|its text test is for a payload/ path, not a program's name, and it is another change's to measure (claude-config#5149)
rtk-rewrite.sh|it refuses nothing: it hands the command to rtk's own binary, which declines to rewrite a quoted spelling, and the command then runs as typed
scratchpad-subagent-gate.sh|its text test is for a folder's path and the agent's id, and it reads every command naming the folder
read-only-query-allow.sh|it allows, never refuses, and only for a tool call that is no Bash command
slack-drafts-only-gate.sh|it reads every Bash command with no word tested first
slack-message-gate.sh|it refuses nothing while it only records (claude-config#5091), and its first test is for the words git and commit as typed, so a commit spelled with quotes inside a word leaves no record
announce-label-ask.sh|its first test is for a label's name, not a program's, so it is asked rows of its own in place of the table's: the lines it cannot read, in test-quoted-words-text.sh
"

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
superseded-rerun-gate.sh|main||gh|run|rerun 5
"

NL=$'\n'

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
    digit)
      a=1
      while [ "$a" -lt "${#w}" ]; do
        case "${w:a:1}" in [0-9]) printf '%s\\%s' "${w:0:a}" "${w:a}"; return ;; esac
        a=$((a + 1))
      done
      printf '%s' "$w" ;;
    dollar) printf "\$'%s'" "$w" ;;
    coded) printf "\$'%s\\\\x%x%s'" "$a" "'${b:0:1}" "${b:1}" ;;
    escape)
      a=1
      while [ "$a" -lt "${#w}" ]; do
        case "${w:a:1}" in [bfnrtu]) printf '%s\\%s' "${w:0:a}" "${w:a}"; return ;; esac
        a=$((a + 1))
      done
      printf '%s' "$w" ;;
  esac
}
answer() { answer_at "$DIR/$1" "$2" "$3"; }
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
plain_of() { printf '%s' "$1" | "$REAL_PY" "$DIR/lib/shell-words.py" plain; }
join_words() {
  local out="" w
  for w in "$@"; do [ -n "$w" ] && out="${out:+$out }$w"; done
  printf '%s' "$out"
}

QW_SHARES=4
qw_ask_rows() {
  local share="$1" n=0 asked=0 as_payload=0 whole due floor hook who front program sub rest plain base idle how cmd wrapped part word esc hooks="hooks/lib/brace-pair.sh" says
  whole="$(printf '%s' "$ROWS" | grep -c '|')"
  due=$(( (whole - share) / QW_SHARES + 1 ))
  floor=$(( 40 / QW_SHARES ))
  echo "every hook answers for a word cut by quoting as for the plain word, share $share of $QW_SHARES"
  while IFS='|' read -r hook who front program sub rest; do
    [ -n "$hook" ] || continue
    n=$((n + 1))
    [ $(( (n - 1) % QW_SHARES + 1 )) -eq "$share" ] || continue
    asked=$((asked + 1))
    case " $hooks " in *" hooks/$hook "*) ;; *) hooks="$hooks hooks/$hook" ;; esac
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
  says="$(sed -n 's/^# send-gate: scans //p' "${BASH_SOURCE[1]}")"
  if [ "$asked" -gt 0 ] && [ "$says" = "$hooks" ]; then check "this suite says which hooks it asks, so a send that changes one runs it" ok
  else check "this suite says which hooks it asks, so a send that changes one runs it" "its send-gate line names [$says]. It has to be: # send-gate: scans $hooks"; fi
  check_eq "control: every row dealt to share $share of the $whole was asked" "$due" "$asked"
  check_eq "control: rows were asked inside a command that opens as a payload does" "asked" "$([ "$as_payload" -ge "$floor" ] && echo asked || echo "only $as_payload")"
}

qw_result() {
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
}
