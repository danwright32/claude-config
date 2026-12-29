#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/quoted-words-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/quoted-words-harness.sh is missing, so there is no table of hooks and nothing to ask them by. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

. "$DIR/lib/hooks-without.sh" || {
  echo "FAIL: $(basename "$0"): lib/hooks-without.sh is missing, so no copy of the hooks can be made without a library. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "a word in a dollar quote is read as the shells run it"
WT='worktree add /tmp/quoted-words-wt -b x'
for how in dollar coded; do
  cmd="$(spelled git "$how") $WT"
  check_eq "temp-worktree-gate.sh answers the program spelled $how [$cmd] as the plain command" \
    "$(answer temp-worktree-gate.sh main "git $WT")" "$(answer temp-worktree-gate.sh main "$cmd")"
  check_eq "the reader writes [$cmd] plain" "git $WT" "$(plain_of "$cmd")"
done
check_eq "control: temp-worktree-gate.sh reads the plain command" "differs" \
  "$([ "$(answer temp-worktree-gate.sh main "git $WT")" != "$(answer temp-worktree-gate.sh main uptime)" ] && echo differs || echo same)"
for crude in "git worktree add\"x\" /tmp/y 'unclosed" "git worktree move\"x\" a /tmp/y 'unclosed" "echo worktree add'x' \"unclosed"; do
  check_eq "temp-worktree-gate.sh refuses [$crude], which only a crude cut reads" "2 py said" "$(answer temp-worktree-gate.sh main "$crude")"
done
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
wc_beside='bash ~/.claude/hooks/lib/issue-spool.sh note . "git thing" "me"; bash -c "$Y"'
check_eq "check-wrapped-commands.sh refuses [$wc_beside gh\"x\"], a wrapper left beside a name as typed" \
  "2 py said" "$(answer check-wrapped-commands.sh main "$wc_beside gh\"x\"")"
check_eq "check-wrapped-commands.sh refuses [$wc_beside g\"h\" pr merge 7], a wrapper left beside a name written plain" \
  "2 py said" "$(answer check-wrapped-commands.sh main "$wc_beside g\"h\" pr merge 7")"
wc_ctl="$(answer check-wrapped-commands.sh main "$wc_beside ghx")"
check_eq "control: check-wrapped-commands.sh passes [$wc_beside ghx]" "0 quiet" "${wc_ctl%% *} ${wc_ctl##* }"
wc_ledger="$TMPROOT/wrapped-record/refusals.tsv"
wc_recorded() {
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
BACKSLASH='\'
BY_NUMBER="\$'g${BACKSLASH}u0069t' status"
check_eq "the reader leaves [$BY_NUMBER], which bash and zsh read apart, as typed" "$BY_NUMBER" "$(plain_of "$BY_NUMBER")"

echo "a gate that reads gh commands reads a cut gh inside a command a shell runs"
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
check_eq "a word quoted whole in front of a ; is left as typed" "echo 'none'; git status" "$(plain_of "echo 'none'; g\\it status")"
check_eq "a reserved word quoted whole in front of a ; stays a command's name" "'if'; git status" "$(plain_of "'if'; g\\it status")"
check_eq "a number quoted whole in front of a < stays an argument" "echo '2'<f; git status" "$(plain_of "echo '2'<f; g\\it status")"
check_eq "control: a cut word in front of a ; is still written plain" "git status; git log" "$(plain_of "g\\it status; gi't' log")"

echo "a heredoc's body is left as typed unless the shell runs what it holds"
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
check_eq "a quoted body that holds a cut word of no command is read and passed" \
  "0 py quiet" "$(answer amend-force-push-gate.sh agent "cat > f <<'EOF'${NL}a \"b\"c${NL}EOF")"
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
written_whole() {
  case "$1" in
    plain) printf '%s' "$2" ;;
    double) printf '"%s"' "$2" ;;
    single) printf "'%s'" "$2" ;;
    dollar) printf "\$'%s'" "$2" ;;
    backslash) printf '\\%s' "$2" ;;
  esac
}
twins_apart() {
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

qw_result
