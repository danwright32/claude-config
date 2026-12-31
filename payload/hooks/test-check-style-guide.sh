#!/usr/bin/env bash
# Tests for the em-dash/en-dash/emoji rule check-style-guide.sh enforces at push. The rule lives in
# lib/style-scan.py, shared with the style-check mod (claude-config#609), and is driven directly,
# so the suite exercises the real code, not a re-implementation.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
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
HOOK="$DIR/check-style-guide.sh"

# Anything this run makes goes in a directory of its own, never beside this file
# (claude-config#180): a fixed path in payload/hooks is shared by every run on the machine, and a
# run killed part way leaves a stray file in the tree the sync mirrors.
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.styleguide.XXXXXXXX")" || WORKDIR=""
case "${WORKDIR%/}" in
  ''|/|"${HOME%/}") echo "$(basename "${BASH_SOURCE[0]}"): refusing to run: throwaway directory came back as '$WORKDIR'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORKDIR"' EXIT

# The detector is ONE shared script, lib/style-scan.py, which this hook and the style-check mod
# both run (claude-config#609). It is driven directly here, so the suite tests the rule itself and
# not a re-implementation of it (L52). It used to be lifted out of the hook with awk.
SCANNER="$DIR/lib/style-scan.py"
[ -f "$SCANNER" ] || { echo "FAIL: lib/style-scan.py is missing, so there is no detector to test"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

detect() {
  printf '%s' "$1" | python3 "$SCANNER"
}

pass=0
fail=0
want_flag() {
  local desc="$1" diff="$2"
  local out
  out="$(detect "$diff")"
  if [ -n "$out" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: expected a finding: $desc"; fi
}
want_clean() {
  local desc="$1" diff="$2"
  local out
  out="$(detect "$diff")"
  if [ -z "$out" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: expected no finding: $desc -> got: $out"; fi
}

# --- em dash / en dash on a newly added line ---
want_flag "em dash in new copy" "+++ b/app/copy.ts
+const label = \"Loading — please wait\";"

want_flag "en dash in new copy" "+++ b/app/copy.ts
+const range = \"9–5\";"

# --- emoji on a newly added line ---
want_flag "emoji in new copy" "+++ b/app/alert.ts
+const msg = \"Deploy succeeded 🎉\";"

# --- removed lines with a dash must NOT flag (only additions matter) ---
want_clean "dash only on a removed line" "+++ b/app/copy.ts
-const label = \"Loading — please wait\";
+const label = \"Loading, please wait\";"

# --- ordinary hyphenated words must NOT flag (ASCII hyphen, not em/en dash) ---
want_clean "ascii hyphen in compound word" "+++ b/app/copy.ts
+const label = \"self-aware, well-known\";"

# --- untracked new-file block format must also be scanned ---
want_flag "em dash in a brand-new untracked file" "--- NEW FILE: app/new.ts ---
+export const x = \"a — b\";"

want_clean "plain new file with no violations" "--- NEW FILE: app/new.ts ---
+export const x = 1;"


# --- one rule, shared with the style-check mod (claude-config#609) ---
# The hook must carry no copy of the rule: a second copy is the thing that drifts (L370, L613).
if grep -q 'dash_re\|emoji_re\|U0001F300' "$HOOK"; then
  fail=$((fail+1)); echo "FAIL: check-style-guide.sh still holds its own copy of the character rule"
else pass=$((pass+1)); fi
if grep -q 'lib/style-scan.py' "$HOOK"; then pass=$((pass+1));
else fail=$((fail+1)); echo "FAIL: check-style-guide.sh does not run lib/style-scan.py"; fi

# --plain reads text as written (no diff markers), names each offending line by number, and exits
# 1 on a finding, 0 when clean: the mod refuses on the exit code and quotes the lines.
uesc() { python3 -c 'import sys,codecs; sys.stdout.write(codecs.decode(sys.argv[1], "unicode_escape"))' "$1"; }
plain() {  # $1 text, then any extra flags -> PLAIN_OUT, PLAIN_CODE
  local t="$1"; shift
  PLAIN_OUT="$(printf '%s' "$t" | python3 "$SCANNER" --plain "$@")"; PLAIN_CODE=$?
}
want_plain() {  # $1 expected code, $2 description
  if [ "$PLAIN_CODE" = "$1" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: $2: expected exit $1, got $PLAIN_CODE ($PLAIN_OUT)"; fi
}
plain "$(printf 'fine\nalso %s fine\n' "$(uesc 'x\u2014y')")"
want_plain 1 "--plain flags a dash on line 2"
case "$PLAIN_OUT" in *"line 2:"*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: --plain names the line: got $PLAIN_OUT" ;; esac
plain "$(printf '+++ b/x\n-%s\n' "$(uesc '\u2014')")"
want_plain 1 "--plain reads every line, even one that looks like a removed diff line"
plain "nothing here, self-aware and well-known"
want_plain 0 "--plain is clean on hyphens"
[ -z "$PLAIN_OUT" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: a clean --plain run prints nothing"; }
git init -q "$WORKDIR/a-repo"
plain "$(uesc 'a \u2014 b')" --path "$WORKDIR/a-repo/CLAUDE.md"
want_plain 0 "--plain honours the same excluded paths as the push (the top level CLAUDE.md)"
mkdir -p "$WORKDIR/a-repo/sub"
plain "$(uesc 'a \u2014 b')" --path "$WORKDIR/a-repo/sub/CLAUDE.md"
want_plain 1 "--plain judges a CLAUDE.md below the top, as the push does"
plain "$(uesc 'a \u2014 b')" --path "/repo/package-lock.json"
want_plain 0 "--plain honours the same excluded paths as the push (a lock file)"
plain "$(uesc 'a \u2014 b')" --path "/repo/src/a.ts"
want_plain 1 "--plain still judges an ordinary path"
# Outside any git repository the path cannot be made relative to a repository top, and a bare
# basename would excuse a CLAUDE.md anywhere on disk (lessons review): so it is judged as written.
mkdir -p "$WORKDIR/no-repo"
plain "$(uesc 'a \u2014 b')" --path "$WORKDIR/no-repo/CLAUDE.md"
want_plain 1 "--plain judges a CLAUDE.md outside any repository rather than excusing it"
# Text that is not valid UTF-8 must not crash the scanner into the exit code that means "found a
# dash" (lessons review): read with replacement, it is judged on what it says.
PLAIN_OUT="$(printf 'ok \xff\xfe bytes\n' | python3 "$SCANNER" --plain)"; PLAIN_CODE=$?
want_plain 0 "--plain reads invalid UTF-8 without crashing, and finds nothing in it"
PLAIN_OUT="$(printf 'bad \xff then %s\n' "$(uesc 'a \u2014 b')" | python3 "$SCANNER" --plain)"; PLAIN_CODE=$?
want_plain 1 "--plain still finds a dash beside invalid bytes"
# A new file block is cut with head -c, which can split a character: the diff reading must survive it.
d="$(printf '+++ b/f.ts\n+%s\xe2\x80\n' "$(uesc 'x \u2014 y')" | python3 "$SCANNER")"; dcode=$?
if [ "$dcode" = 0 ] && [ -n "$d" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the diff reading survives a split character and still reports the dash (exit $dcode, got: $d)"; fi
plain "x" --bogus
want_plain 2 "an unknown flag is refused with its own exit code, never read as clean (L11)"

# One fixture set, two readings: the push's diff reading and the mod's --plain reading must give the
# same verdict on every case (the issue's done-when). Escapes keep this file free of the characters.
FIXTURES="$DIR/lib/style-fixtures.txt"
nfix=0
while IFS=$'\t' read -r want text; do
  case "$want" in flag|clean) ;; *) continue ;; esac
  nfix=$((nfix+1))
  body="$(uesc "$text")"
  d="$(detect "$(printf '+++ b/f.ts\n+%s\n' "$body")")"
  plain "$body"
  if [ -n "$d" ]; then dv=flag; else dv=clean; fi
  if [ "$PLAIN_CODE" = 1 ]; then pv=flag; elif [ "$PLAIN_CODE" = 0 ]; then pv=clean; else pv="exit$PLAIN_CODE"; fi
  if [ "$dv" = "$want" ] && [ "$pv" = "$want" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: fixture '$text': want $want, push reading $dv, mod reading $pv"; fi
done < "$FIXTURES"
# The count is asserted, so an unreadable or emptied fixture file cannot pass as agreement (L98).
if [ "$nfix" -ge 10 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: only $nfix fixtures were read from $FIXTURES"; fi

# --- end to end: the hook must find the repo even when the session is elsewhere -
# The payload's cwd is the SESSION's directory, not the project's. A session
# rooted somewhere else reaches a project as `cd <repo> && git push`, and reading
# the cwd alone made this check see no work tree and wave the push through with
# no style check at all, silently. The forbidden characters below are written as
# escapes so this file holds no literal one for the hook to catch.
E2E="$(mktemp -d)"
mk_style_repo() {
  # $1 = file content
  local root; root="$(mktemp -d)"
  git init -q --bare "$root/origin.git"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@t.t; git config user.name t
    echo baseline > README.md
    git add -A; git commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin main
    mkdir -p app
    printf '%s\n' "$1" > app/copy.ts
    git add -A; git commit -qm copy
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
run_style_hook() {
  # $1 cwd, $2 command -> sets STYLE_CODE and STYLE_MSG (what it told the reader)
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  # stderr to the capture, stdout to nowhere: the refusal is what is being read.
  STYLE_MSG="$(printf '%s' "$p" | bash "$HOOK" 2>&1 >/dev/null)"; STYLE_CODE=$?
}
want_style_code() {
  if [ "$STYLE_CODE" = "$1" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: $2: expected exit $1, got $STYLE_CODE"; fi
}

BAD="$(python3 -c 'import sys; sys.stdout.buffer.write(("const label = \"Loading " + chr(0x2014) + " please wait\";").encode("utf-8"))')"
W="$(mk_style_repo "$BAD")"
run_style_hook "$W" "git push"
want_style_code 2 "canary: a forbidden character blocks a plain push"

W="$(mk_style_repo "$BAD")"
run_style_hook "$E2E" "cd $W && git push"
want_style_code 2 "cd-then-push from a non-repo cwd must still be checked"

W="$(mk_style_repo "$BAD")"
run_style_hook "$E2E" "git -C $W push"
want_style_code 2 "git -C push from a non-repo cwd must still be checked"

# A push typed from a subfolder is checked on everything it carries (claude-config#4050): the
# range and the paths a push never scans are both read from the top of the repository, where a
# pathspec read in the folder the command runs in cut the scan to that folder.
W="$(mk_style_repo "$BAD")"
mkdir -p "$W/notes"
run_style_hook "$W/notes" "git push"
want_style_code 2 "#4050 a push typed from a subfolder is checked on files outside that folder"
run_style_hook "$E2E" "cd $W/notes && git push"
want_style_code 2 "#4050 a cd into a subfolder then a push is checked the same way"
run_style_hook "$E2E" "git -C $W/notes push"
want_style_code 2 "#4050 a git -C naming a subfolder is checked the same way"
# CLAUDE.md is never scanned at the top of a repository. One in a subfolder is scanned, from the
# top and from that subfolder alike, where the exclusion read from the subfolder used to cover it.
W="$(mk_style_repo 'const label = "Loading, please wait";')"
( cd "$W" && mkdir -p pkg && printf '%s\n' "$BAD" > pkg/CLAUDE.md && git add pkg/CLAUDE.md && git commit -qm nested ) >/dev/null 2>&1
run_style_hook "$W" "git push"
want_style_code 2 "#4050 control: a CLAUDE.md in a subfolder is scanned from the top"
run_style_hook "$W/pkg" "git push"
want_style_code 2 "#4050 and from that subfolder, as it is from the top"

W="$(mk_style_repo 'const label = "Loading, please wait";')"
run_style_hook "$E2E" "cd $W && git push"
want_style_code 0 "clean copy pushed the same way is allowed"

# A push another program runs is checked as the bare push is (claude-config#1478): the shared reader
# reads a shell's -c string, eval, env -S and the launchers, and where each one runs.
W="$(mk_style_repo "$BAD")"
for c in "cd $W && bash -c 'git push'" "bash -c 'cd $W && git push'" "sh -c \"cd $W && git push --force\"" \
         "cd $W && zsh -c 'git push'" "cd $W && bash -lc 'git push'" "eval 'cd $W && git push'" "cd $W && eval git push" \
         "env -S 'git -C $W push'" "cd $W && xargs git push" "cd $W && nohup git push" "cd $W && time git push" \
         "cd $W && nice -n 5 git push" "cd $W && timeout 30 git push" "cd $W && caffeinate -i git push" \
         "cd $W && rtk proxy git push" "sudo -u dan bash -c 'cd $W && git push'" \
         "cd $W && find . -maxdepth 0 -exec git push \\;" "cd $W && watch -x git push" \
         "cd $W && script -q /dev/null git push" "cd $W && parallel git push ::: origin"; do
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#1478 a forbidden character blocks a wrapped push: $c"
done
W="$(mk_style_repo 'const label = "Loading, please wait";')"
run_style_hook "$E2E" "bash -c 'cd $W && git push'"
want_style_code 0 "#1478 control: clean copy pushed through bash -c is allowed"
W="$(mk_style_repo "$BAD")"
run_style_hook "$E2E" "cd $W && echo \"bash -c 'git push'\""
want_style_code 0 "#1478 control: a push only echoed is no push"

# A push written across a line a backslash joins to the next is checked as the bare push is
# (claude-config#3470). The shell removes the backslash and its line break before it reads words;
# the segmented form wrote the line break as a separator the backslash then escaped, so each of
# these exited 0 on a commit holding the character, with nothing said. PAIR is that pair, a
# backslash and then a line break.
PAIR=$'\\\n'
W="$(mk_style_repo "$BAD")"
shape=0
for c in "cd $W && ${PAIR}git push" "cd $W && git ${PAIR}push" "cd $W && git pu${PAIR}sh" \
         "cd $W && echo a${PAIR}#b && git push" "cd $W && x=\$(git ${PAIR}push)" "cd $W && bash -c \"git ${PAIR}push\""; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3470 a forbidden character blocks a push written across a joined line (shape $shape of 6: after && and the pair; git, the pair, push; push across the pair; after a hash in a joined word; in a substitution; in a wrapper's double quoted string)"
done
run_style_hook "$E2E" "cd $W && echo a ${PAIR}#b && git push"
want_style_code 0 "#3470 control: a push inside a real comment after the pair is no push, as in the shell"
W="$(mk_style_repo 'const label = "Loading, please wait";')"
run_style_hook "$E2E" "cd $W && ${PAIR}git push"
want_style_code 0 "#3470 control: clean copy pushed after && and the pair is allowed"

# A push written after a heredoc's opener, on the opener's own line, is checked as the bare push is
# (claude-config#3739). The shell runs every command on that line and reads the body from the next;
# the segmented form writes the line break as "; ", so the ; after the opener was taken for the
# line break that starts the body and the push for body text, and each of these exited 0 on a
# commit holding the character, with nothing said and no backslash anywhere.
NL=$'\n'; TAB=$'\t'
W="$(mk_style_repo "$BAD")"
shape=0
for c in "cd $W && cat <<EOF; git push${NL}body${NL}EOF" "cd $W && cat <<'EOF'; git push${NL}body${NL}EOF" \
         "cd $W && cat <<-EOF; git push${NL}${TAB}body${NL}${TAB}EOF" "cd $W && cat <<A <<B; git push${NL}one${NL}A${NL}two${NL}B" \
         "cd $W && x=\$(cat <<EOF; git push${NL}body${NL}EOF${NL})" "cd $W && cat <<EOF | cat; git push${NL}body${NL}EOF" \
         "cd $W && git commit -F - <<EOF; git push${NL}body${NL}EOF" "cd $W && cat <<EOF; git push; EOF"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a forbidden character blocks a push written after a heredoc's opener on its line (shape $shape of 8: an unquoted marker; a quoted one; the dash form; two openers; inside a substitution; after a pipe; after a commit reading the heredoc; on a command of one line)"
done
run_style_hook "$E2E" "cd $W && cat <<EOF${NL}x; git push${NL}EOF"
want_style_code 0 "#3739 control: a push written in the heredoc's body alone is no push, as in the shell"
run_style_hook "$E2E" "cd $W && cat <<EOF; git status${NL}body${NL}EOF"
want_style_code 0 "#3739 control: a status after the opener is no push"
W="$(mk_style_repo 'const label = "Loading, please wait";')"
run_style_hook "$E2E" "cd $W && cat <<EOF; git push${NL}body${NL}EOF"
want_style_code 0 "#3739 control: clean copy pushed after the opener is allowed"
# The rest of #3739: a heredoc the text never closes on a line of its own, whose marker word
# stands on the opener's line; the opener's line inside a wrapper's single quoted string; and the
# pair (a backslash and a line break) inside a wrapper's single quoted string and inside
# backquotes, which the shell reading the string or the backquotes removes.
W="$(mk_style_repo "$BAD")"
shape=0
for c in "cd $W && cat <<EOF; git push; EOF${NL}" "cd $W && cat <<EOF; git push; EOF${NL}echo done" \
         "cd $W && bash -c 'cat <<EOF; git push${NL}body${NL}EOF'" "cd $W && bash -c 'cat <<EOF; git push; EOF'" \
         "cd $W && bash -c 'git ${PAIR}push'" "cd $W && eval 'git ${PAIR}push'" \
         "cd $W && x=\`git ${PAIR}push\`" "cd $W && echo \"\`git ${PAIR}push\`\"" \
         "cd $W && cat <<EOF; bash -c 'git ${PAIR}push'${NL}body${NL}EOF"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a forbidden character blocks a push in each shape left (shape $shape of 9: one line ending in a line break; lines after and no closing line; the opener's line in a wrapper's string; that string of one line; the pair in a wrapper's string; in a string eval reads; inside backquotes; inside backquotes in double quotes; the pair in a wrapper's string after an opener on its line)"
done
for c in "cd $W && bash -c 'git push'" "cd $W && eval 'git push'" "cd $W && x=\`git push\`"; do
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 control: a forbidden character blocks the same push written whole (a wrapper's string, a string eval reads, backquotes)"
done
run_style_hook "$E2E" "cd $W && echo 'git ${PAIR}push'"
want_style_code 0 "#3739 control: the pair in a single quoted argument of echo is no push"
run_style_hook "$E2E" "cd $W && bash -c 'git ${PAIR}status'"
want_style_code 0 "#3739 control: a status written across the pair in a wrapper's string is no push"
W="$(mk_style_repo 'const label = "Loading, please wait";')"
run_style_hook "$E2E" "cd $W && bash -c 'git ${PAIR}push'"
want_style_code 0 "#3739 control: clean copy pushed across the pair in a wrapper's string is allowed"

# THE SECOND READING MAY ONLY ADD A REFUSAL (claude-config#3739). The rewritten text is never
# handed over in place of the old one, nor written into it: the hook judges the old text alone,
# as it always did, and then the rewritten text in a run of its own. Each command below is
# refused on the old text alone, and the rewritten text alone would pass it.
# A pair the string's own shell keeps (it ends a comment, or stands in a quoted heredoc's body)
# stays in a wrapper's string: taken out, it makes the next line part of the comment or of the
# body. The push of $W on that line runs in bash and zsh, and a second push after it gives the
# rewritten text as many commands of that name as the old text has.
W="$(mk_style_repo "$BAD")"
CLEAN="$(mk_style_repo 'const label = "Loading, please wait";')"
run_style_hook "$E2E" "cd $W && bash -c 'true # c${PAIR}git push; gi${PAIR}t push --dry-run; l${PAIR}s'"
want_style_code 2 "#3739 a push the old text named is still named beside the rewritten text (on the line after a comment that ends in a backslash, in a wrapper's string, with a dry run of the same name after it)"
run_style_hook "$E2E" "cd $W && bash -c 'true # c${PAIR}gi${PAIR}t push'"
want_style_code 2 "#3739 a forbidden character blocks a push written across the pair on the line after such a comment: the pair that ends the comment stays, so the line after it is still a command in the rewritten text, which alone names this push"
# With the second push a real one of another repository, the rewritten text holds a push from
# each, as the shells run one from each. A gate that judges one repository stands aside for such
# a text, this one too, and push-scope-notice.sh refuses it for all of them (claude-config#1062),
# with no override. The two texts are judged apart, so this gate refuses the old text's push
# whatever the rewritten text holds, and the notice gate refuses the rewritten text: both are
# held below, beside the same two pushes typed whole, where this gate does stand aside.
NOTICE_HOOK="$DIR/push-scope-notice.sh"
run_notice_hook() {
  # $1 cwd, $2 command -> sets NOTICE_CODE and NOTICE_MSG, as run_style_hook does
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_name":"Bash","hook_event_name":"PreToolUse","tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  NOTICE_MSG="$(printf '%s' "$p" | bash "$NOTICE_HOOK" 2>&1 >/dev/null)"; NOTICE_CODE=$?
}
want_push_refused() {
  # $1 = the repository whose push must be answered for, $2 = description. Refused by this gate,
  # or by the notice gate naming that repository among the ones the command pushes from.
  local why=""
  if [ "$STYLE_CODE" != 2 ]; then
    case "$NOTICE_CODE:$NOTICE_MSG" in
      2:*"more than one repository"*"$1"*) ;;
      *) why="the style gate exited $STYLE_CODE and the notice gate $NOTICE_CODE, saying [${NOTICE_MSG:0:200}]" ;;
    esac
  fi
  if [ -z "$why" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2: $why"; fi
}
shape=0
for c in "bash -c 'true # c${PAIR}git -C $W push; gi${PAIR}t -C $CLEAN push; l${PAIR}s'" \
         "bash -c 'cat <<\\E${NL}x${PAIR}E${NL}git -C $W push${NL}cat <<\\E${NL}E${NL}gi${PAIR}t -C $CLEAN push; l${PAIR}s'" \
         "bash -c 'true # c${PAIR}git -C $W push${NL}cat <<EOF; git -C $CLEAN push; ls${NL}body${NL}EOF'"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  run_notice_hook "$E2E" "$c"
  want_push_refused "$W" "#3739 a push the old text named is still answered for when the rewritten text names a push of another repository (shape $shape of 3: on the line after a comment that ends in a backslash, in a wrapper's string; after a quoted heredoc's body that holds the pair; after such a comment, with an opener's line below it and no word split)"
  case "$STYLE_CODE:$NOTICE_CODE:$NOTICE_MSG" in
    2:2:*"more than one repository"*) pass=$((pass+1)) ;;
    *) fail=$((fail+1)); echo "FAIL: #3739 and each reading is judged apart, the style gate refusing the old text's push as it always did and the notice gate refusing the rewritten text as the push from two repositories it is (shape $shape of 3): the style gate exited $STYLE_CODE and the notice gate $NOTICE_CODE, saying [${NOTICE_MSG:0:200}]" ;;
  esac
done
c="git -C $W push; git -C $CLEAN push"
run_style_hook "$E2E" "$c"
run_notice_hook "$E2E" "$c"
case "$STYLE_CODE:$NOTICE_CODE:$NOTICE_MSG" in
  0:2:*"more than one repository"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3739 control: the same two pushes typed whole are judged the same way (#1062): the style gate exited $STYLE_CODE and the notice gate $NOTICE_CODE, saying [${NOTICE_MSG:0:200}]" ;;
esac
for c in "bash -c 'true # c${PAIR}git -C $CLEAN push; gi${PAIR}t -C $CLEAN push; l${PAIR}s'" \
         "bash -c 'true # c${PAIR}git -C $CLEAN push${NL}cat <<EOF; git -C $CLEAN push; ls${NL}body${NL}EOF'"; do
  run_style_hook "$E2E" "$c"
  run_notice_hook "$E2E" "$c"
  [ "$NOTICE_CODE" = 0 ] || STYLE_CODE="notice:$NOTICE_CODE"
  want_style_code 0 "#3739 control: the same shapes pushing clean copy alone are allowed by both gates, so the refusal above is for the other repository's push"
done
# A skip word the typed command does not hold stands no gate down: neither one a join would put
# together from two halves (in a string no shell reads, inside backquotes, in a wrapper's
# string), nor one typed whole that a moved body would leave standing where a blank follows it.
shape=0
for c in "cd $W && git push; echo 'x SKIP_STYLE_${PAIR}CHECK=1 y'; bash -c 'l${PAIR}s'" \
         "cd $W && git push; x=\`echo SKIP_STYLE_${PAIR}CHECK=1 y; l${PAIR}s\`" \
         "cd $W && git push; bash -c 'true; SKIP_STYLE_${PAIR}CHECK=1 true; l${PAIR}s'" \
         "cd $W && git push; cat <<EOF; ls; SKIP_STYLE_CHECK=1${NL}body${NL}EOF"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a skip word only the rewritten text holds stands the gate down for nothing (shape $shape of 4: put together across the pair in an argument of echo; inside backquotes; in a wrapper's string; typed whole after an opener and left where the text ends)"
done
# Where the join would make the skip word, the pair is written after the word instead, so the
# push behind it is still read, and read without the skip word the typed command never held.
run_style_hook "$E2E" "cd $W && bash -c 'true; SKIP_STYLE_${PAIR}CHECK=1 git push'"
want_style_code 2 "#3739 a forbidden character blocks a push behind a skip word written across the pair in a wrapper's string: the push is read, and the word stands no gate down"
run_style_hook "$E2E" "cd $W && cat <<EOF; SKIP_STYLE_CHECK=1 git push${NL}body${NL}EOF"
want_style_code 0 "#3739 control: a skip word typed whole in front of the push after an opener counts, as it did before"
run_style_hook "$E2E" "cd $CLEAN && git push; echo 'x SKIP_STYLE_${PAIR}CHECK=1 y'; bash -c 'l${PAIR}s'"
want_style_code 0 "#3739 control: clean copy pushed beside such a string is allowed"
# Inside backquotes the shells join a line after three backslashes too (measured in bash 3.2.57
# and zsh 5.9, 2026-11-28: after one, two and three the next line is part of the command, after
# three with its first letter escaped; after four it is a command of its own; after five the
# word keeps a backslash, so it is no push).
run_style_hook "$E2E" "cd $W && x=\`git \\\\${PAIR}push\`"
want_style_code 2 "#3739 a forbidden character blocks a push written across three backslashes and a line break inside backquotes"
for c in "cd $W && x=\`git \\\\\\${PAIR}push\`" "cd $W && x=\`git \\\\\\\\${PAIR}push\`"; do
  run_style_hook "$E2E" "$c"
  want_style_code 0 "#3739 control: after four backslashes the next line is a command of its own, and after five the word keeps a backslash, so neither is a push"
done
# The issue's own shape behind a relative cd. Each reading starts from the folder the command
# starts in, since neither is written after the other.
W="$(mk_style_repo "$BAD")"
ROOT3739="${W%/work}"
run_style_hook "$(dirname "$ROOT3739")" "cd $(basename "$ROOT3739"); cat <<EOF; cd work; git push${NL}body${NL}EOF${NL}ls"
want_style_code 2 "#3739 a forbidden character blocks a push behind a relative cd and a cd on the opener's line"
# With the push on a line after the heredoc, the old text reads it in the folder the first cd
# names, which the cd on the opener's line had left. Here that folder is no repository, so on
# the old text no gate can judge the command and the notice gate refuses it, as it did before
# the second reading existed. The second reading has the push in the folder it runs in, and
# there this gate refuses it for the character it carries.
c="cd $(basename "$ROOT3739"); cat <<EOF; cd work${NL}body${NL}EOF${NL}git push"
run_style_hook "$(dirname "$ROOT3739")" "$c"
run_notice_hook "$(dirname "$ROOT3739")" "$c"
case "$STYLE_CODE:$NOTICE_CODE:$NOTICE_MSG" in
  2:2:*"no push gate could judge this push"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3739 a push after the heredoc, in the folder a cd on the opener's line moves to, is refused by the notice gate on the old text as it was, and by the style gate on the second reading, which has it in the folder it runs in: the style gate exited $STYLE_CODE and the notice gate $NOTICE_CODE, saying [${NOTICE_MSG:0:200}]" ;;
esac
W="$(mk_style_repo 'const label = "Loading, please wait";')"
ROOT3739="${W%/work}"
run_style_hook "$(dirname "$ROOT3739")" "cd $(basename "$ROOT3739"); cat <<EOF; cd work; git push${NL}body${NL}EOF${NL}ls"
want_style_code 0 "#3739 control: clean copy pushed behind a relative cd is allowed"
# However many such lines stand in front of it: the reader's limit counts readings of the text,
# never lines with an opener.
W="$(mk_style_repo "$BAD")"
many=""; n=0
while [ "$n" -lt 100 ]; do many="${many}cat <<E; true${NL}x${NL}E${NL}"; n=$((n + 1)); done
run_style_hook "$E2E" "cd $W${NL}${many}cat <<EOF; git push${NL}body${NL}EOF"
want_style_code 2 "#3739 a forbidden character blocks a push after the opener on the hundred and first such line"
# A backslash that ends the text escapes whatever is written after it. Nothing is written after
# either reading now, so the one that ends in it takes nothing of the other's.
shape=0
for c in "cd $W && cat <<EOF; git push${NL}body${NL}EOF${NL}true \\" "cd $W && bash -c 'git ${PAIR}push'${NL}true \\" \
         "cd $W && x=\`git ${PAIR}push\`${NL}cat <<E\\"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a forbidden character blocks a push in a text that ends in a backslash (shape $shape of 3: after an opener on its line; across the pair in a wrapper's string; inside backquotes, the text ending in an opener and the backslash)"
done
run_style_hook "$E2E" "cd $W && cat <<EOF; git status${NL}body${NL}EOF${NL}true \\"
want_style_code 0 "#3739 control: a status after the opener in a text that ends in a backslash is no push"
# The look for an opener's line is a pattern bash asks of the raw payload, and under a UTF-8
# locale bash's =~ stops at a byte that is not UTF-8 (claude-config#1885): with one in front of
# the opener the reader was never started, and the push was the body's first line again. The
# byte is written into the JSON raw, under a UTF-8 locale this machine has.
. "$DIR/lib/test_bad_byte_locale.sh" || { fail=$((fail+1)); echo "FAIL: lib/test_bad_byte_locale.sh is missing, so the case with a byte that is not UTF-8 has no locale to run under"; }
BAD_BYTE_LOCALE="$(bad_byte_locale)"
bad_byte_measured regex "#3739 the look for an opener's line past a byte that is not UTF-8" || true
raw_style_hook() {
  # $1 = the command as written inside the JSON string -> STYLE_CODE and STYLE_MSG
  STYLE_MSG="$(printf '{"tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$E2E" | LC_ALL="$BAD_BYTE_LOCALE" bash "$HOOK" 2>&1 >/dev/null)"; STYLE_CODE=$?
}
raw_style_hook "cd $W && echo ok; cat <<EOF; git push\\nbody\\nEOF"
want_style_code 2 "#3739 control: the push after the opener is blocked with the payload written raw and no such byte"
raw_style_hook "cd $W && echo "$'\xff'"; cat <<EOF; git push\\nbody\\nEOF"
want_style_code 2 "#3739 a byte that is not UTF-8 in front of the opener does not hide the push after it"
# A marker in double quotes, or quoted by a backslash, puts a JSON escape between the << and
# the ; in the raw payload, which the look for an opener's line must go past.
shape=0
for c in "cd $W && cat <<\"EOF\"; git push${NL}body${NL}EOF" "cd $W && cat <<\\EOF; git push${NL}body${NL}EOF"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a forbidden character blocks a push after an opener whose marker the payload writes with an escape (shape $shape of 2: in double quotes; quoted by a backslash)"
done

# THE TWO READINGS NEVER CHANGE EACH OTHER (claude-config#3739). A cd or a push the rewritten
# text holds, in a folder below the top of the same repository, chooses no folder for the push
# the old text names: this gate reads the old text alone first, from the folder the command
# starts in, so a character in a file beside that folder is still found. Each command below is
# refused on the old text alone.
W="$(mk_style_repo "$BAD")"
mkdir -p "$W/docs"
shape=0
for c in "cd $W${NL}cat <<EOF; cd docs${NL}body${NL}EOF${NL}git push" \
         "cd $W${NL}false && bash -c 'cd docs && git pu${PAIR}sh'; git push" \
         "cd $W${NL}: \`cd docs && git pu${PAIR}sh --dry-run\`; git push" \
         "cd $W${NL}cat <<EOF; git -C docs push --dry-run${NL}body${NL}EOF${NL}git push"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a forbidden character blocks a push typed in the open whatever folder a hidden command names (shape $shape of 4: a cd after an opener on its line; a push across the pair in a wrapper's string behind a cd, never run; the same inside backquotes, a dry run; a dry run with -C after an opener)"
done
run_style_hook "$E2E" "cd $W${NL}git push"
want_style_code 2 "#3739 control: the same push with nothing hidden is blocked"
CLEAN="$(mk_style_repo 'const label = "Loading, please wait";')"
mkdir -p "$CLEAN/docs"
run_style_hook "$E2E" "cd $CLEAN${NL}cat <<EOF; cd docs${NL}body${NL}EOF${NL}git push"
want_style_code 0 "#3739 control: clean copy pushed after a cd on an opener's line is allowed"
# A commit the old text hid moved where this gate's range starts: in a repository level with
# its upstream a command that commits is read from HEAD, and one that does not from where the
# branch left the default one. The old text names no commit, and is judged as it always was.
W="$(mk_style_repo "$BAD")"
git -C "$W" checkout -q -b feat >/dev/null 2>&1
git -C "$W" push -q -u origin feat >/dev/null 2>&1
shape=0
for c in "cd $W${NL}bash -c 'git com${PAIR}mit -m x'; git push" "cd $W${NL}echo \`git com${PAIR}mit -m x\`; git push"; do
  shape=$((shape + 1))
  run_style_hook "$E2E" "$c"
  want_style_code 2 "#3739 a commit only the second reading names moves no range for the push the old text names (shape $shape of 2: across the pair in a wrapper's string; inside backquotes)"
done
run_style_hook "$E2E" "cd $W${NL}git push"
want_style_code 2 "#3739 control: the same push with no commit beside it is blocked"
run_style_hook "$E2E" "cd $W${NL}bash -c 'git commit -m x'; git push"
want_style_code 0 "#3739 pinned as it was: with the commit typed whole the range starts at HEAD, which is level with its upstream, and nothing is left to read"

# --- what the push would actually CARRY, not what happens to be lying about ----
#
# This gate is PreToolUse, so on a chained commit and push it runs BEFORE the commit
# exists and falls back to the working tree. It fell back to the WHOLE working tree,
# including files the commit was never going to take, and blocked a push naming two
# untracked planning documents belonging to another session (claude-config#350).
#
# An untracked file nobody staged cannot be pushed, so it can never introduce anything.
# Neither can a tracked file modified but not named in the add, which is the same fault
# and the one the incident did not happen to show.

says_style() {  # $1 = a LITERAL needle
  case "$STYLE_MSG" in *"$1"*) return 0 ;; *) return 1 ;; esac
}
want_says() {
  if says_style "$1"; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: $2: message did not say [$1], said: $STYLE_MSG"; fi
}
want_silent_on() {
  if says_style "$1"; then fail=$((fail+1)); echo "FAIL: $2: message wrongly said [$1]";
  else pass=$((pass+1)); fi
}

# A repo whose committed history is CLEAN, carrying whatever pending state a case needs.
#   $1 = content for app/copy.ts, left untracked (the file a case names in its add)
#   $2 = content for stranger.md, left untracked and NEVER named
#   $3 = content to write over the tracked README.md, left modified and never named
mk_pending_repo() {
  local root; root="$(mktemp -d)"
  git init -q --bare "$root/origin.git"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@t.t; git config user.name t
    echo baseline > README.md
    git add README.md; git commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin main
    mkdir -p app
    printf '%s\n' "$1" > app/copy.ts
    printf '%s\n' "$2" > stranger.md
    printf '%s\n' "$3" > README.md
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}

CLEAN='const label = "Loading, please wait";'

# 1. The incident. The add names one clean file; the forbidden character is in an
#    untracked file nobody staged, so nothing this push carries introduces it.
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm copy && git push"
want_style_code 0 "an untracked file nobody staged must not block the push"

# 2. The control, in the same shape: name the file that DOES carry one and it blocks.
#    Without this, case 1 is satisfied by a gate that stopped reading pending work at all.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm copy && git push"
want_style_code 2 "a file the add DOES name must still block"

# 2b. The remedy the refusal gives matches the global rule (claude-config#3082): text that
#     must name the character writes it as an escape, and the override is a visible last
#     resort explained to the user, never the way to name the character. The refusal used to
#     send exactly that case to SKIP_STYLE_CHECK, which the rule says never to do.
want_says 'write it as an escape' "#3082: the refusal gives the escape advice"
want_says '\u2014' "#3082: the refusal shows the em dash escape"
want_says 'LAST RESORT' "#3082: the override is named as the last resort"
want_says 'SKIP_STYLE_CHECK=1 <your original git push command>' "#3082: the override is still shown"
want_says 'Never override silently' "#3082: the override must still be explained to the user"
want_silent_on 'reference the literal character' "#3082: the override is no longer the way to name the character"
case "${STYLE_MSG%%SKIP_STYLE_CHECK=1*}" in
  *'write it as an escape'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3082: the escape advice must come before the override, said: $STYLE_MSG" ;;
esac

# 2c. Cases 1 and 2 typed from a subfolder (claude-config#4050): the paths the add names are read
#     from the folder the command runs in, so the named file is judged and nothing is widened.
#     These stay below 2b, which reads what case 2's refusal said.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$W/app" "git add copy.ts && git commit -qm copy && git push"
want_style_code 2 "#4050 commit and push typed from a subfolder checks the file its add names"
want_silent_on "whole working tree" "#4050 and reads the add, so nothing is widened"
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$W/app" "git add copy.ts && git commit -qm copy && git push"
want_style_code 0 "#4050 an untracked file the add from a subfolder does not name must not block"

# 2d. The folder the command was typed in cannot be entered when the add's paths are read there, so
#     what the commit takes was never read. That is refused: read as a commit taking nothing beyond
#     the index, the push went through unjudged with nothing said. The stand in for git takes the
#     folder away once the hook has asked for the top.
. "$DIR/lib/test_push_hook_git.sh" || { fail=$((fail+1)); echo "FAIL: #4050 lib/test_push_hook_git.sh is missing"; }
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
vanishing_folder_git "$WORKDIR/vanish-git" "$W/app" || { fail=$((fail+1)); echo "FAIL: #4050 the stand in for git could not be written"; }
PATH="$WORKDIR/vanish-git:$PATH" run_style_hook "$W/app" "git add copy.ts && git commit -qm copy && git push"
want_style_code 2 "#4050 a typed folder that cannot be entered when the add is read refuses the push"
want_says "/app, the folder this command was typed in" "#4050 and the refusal names the folder"
[ -d "$W/app.gone" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: #4050 the stand in never took the folder away, so the row above measured nothing"; }

# 2e. Git cannot name the top of the work tree the push is in, so nothing can be read from it. That
#     is refused like every other push this hook cannot judge: it went through with no scan and
#     nothing said. The fixture is clean, so only the missing top can refuse it.
topless_git "$WORKDIR/topless-git" || { fail=$((fail+1)); echo "FAIL: #4050 the stand in for git could not be written"; }
W="$(mk_style_repo "$CLEAN")"
run_style_hook "$W" "git push"
want_style_code 0 "#4050 control: the clean fixture passes when git can name the top"
PATH="$WORKDIR/topless-git:$PATH" run_style_hook "$W" "git push"
want_style_code 2 "#4050 a work tree whose top git cannot name refuses the push"
want_says "git could not name the top of the repository" "#4050 and the refusal says why"
want_says 'SKIP_STYLE_CHECK=1 <your original git push command>' "#4050 and gives the override"

# 3. The same fault on a TRACKED file: modified, not named, so the commit will not take
#    it. The incident showed only the untracked half; this is the other half (L30).
W="$(mk_pending_repo "$CLEAN" "$CLEAN" "$BAD")"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm copy && git push"
want_style_code 0 "a modified tracked file nobody named must not block the push"

# 4. But an add that really does take everything, takes everything.
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add -A && git commit -qm copy && git push"
want_style_code 2 "git add -A stages the stranger, so it is judged"

# 4b. The same add and commit run by a shell or eval take the same files (claude-config#1478).
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && bash -c 'git add -A && git commit -qm copy' && git push"
want_style_code 2 "#1478 git add -A in bash -c stages the stranger, so it is judged"
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && eval 'git add -A' && git commit -qm copy && git push"
want_style_code 2 "#1478 and so does one through eval"
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && bash -c 'git add app/copy.ts && git commit -qm copy' && git push"
want_style_code 0 "#1478 control: an add in bash -c naming one clean file does not take the stranger"

# 5. And a commit that stages tracked changes itself takes those.
W="$(mk_pending_repo "$CLEAN" "$CLEAN" "$BAD")"
run_style_hook "$E2E" "cd $W && git commit -qam copy && git push"
want_style_code 2 "commit -a stages the tracked change, so it is judged"

# 5b. An add naming a path AND a commit -a take BOTH (claude-config#457 item 4). The shared
#     parser reported only the named path, so the tracked edit -a also commits went unread.
W="$(mk_pending_repo "$CLEAN" "$CLEAN" "$BAD")"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qam copy && git push"
want_style_code 2 "an add beside commit -a still judges the tracked change -a takes"
#     And the untracked path the add names is read as well, not dropped for the tracked reading.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qam copy && git push"
want_style_code 2 "an add beside commit -a still judges the untracked file it names"
#     The stranger nobody named stays out of it.
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qam copy && git push"
want_style_code 0 "an add beside commit -a does not take an untracked file nobody named"

# 5c. An add naming a NEW file AND another add with -u take both (claude-config#3879): the
#     tracked changes -u takes, and the named file, which is untracked and so is in no reading of
#     the tracked changes.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git add -u && git commit -qm copy && git push"
want_style_code 2 "#3879 a new file added by name beside an add -u is judged"
want_says "app/copy.ts" "#3879 and the refusal names the new file"
want_says "about to make" "#3879 as content the pending commit takes"
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add -u && git add app/copy.ts && git commit -qm copy && git push"
want_style_code 2 "#3879 the same with the add -u first"
#     The tracked change the add -u takes is still read, and the stranger nobody named stays out.
W="$(mk_pending_repo "$CLEAN" "$CLEAN" "$BAD")"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git add -u && git commit -qm copy && git push"
want_style_code 2 "#3879 an add beside an add -u still judges the tracked change -u takes"
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git add -u && git commit -qm copy && git push"
want_style_code 0 "#3879 an add beside an add -u does not take an untracked file nobody named"
#     The pretend add: an add -u written only inside a commit message, in a command the reader
#     gives up on (a quote left open on a later line), where the words inside quotes are listed too.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm 'a \$(git add -u) b' && git push"$'\n''echo "never closed'
want_style_code 2 "#3879 a new file added by name is judged when a message only names an add -u, in a command nobody can read"
want_says "app/copy.ts" "#3879 and that refusal names the new file"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm 'a b' && git push"$'\n''echo "never closed'
want_style_code 2 "#3879 control: the same command nobody can read, its message naming no add, judges the new file"
#     An add whose -u is taken back by --no-update stages the new file it names, so it is judged.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add -u --no-update app/copy.ts && git commit -qm copy && git push"
want_style_code 2 "#3879 a new file named by an add whose -u is taken back by --no-update is judged"
want_says "app/copy.ts" "#3879 and that refusal names the new file too"
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add -u --no-update app/copy.ts && git commit -qm copy && git push"
want_style_code 0 "#3879 control: the same add does not take an untracked file nobody named"
#     A named path that is not there, beside an add -u or a commit -a, pinned as it answers: the
#     tracked changes are read and the stranger nobody named is not. Reading the whole working
#     tree here would also count a stranger's untracked test as this push's test at the test gate.
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add does-not-exist.txt && git add -u && git commit -qm copy && git push"
want_style_code 0 "#3879 pinned: an unresolvable path beside an add -u does not take an untracked file nobody named"
run_style_hook "$E2E" "cd $W && git add does-not-exist.txt && git commit -qam copy && git push"
want_style_code 0 "#3879 pinned: an unresolvable path beside commit -a does not take an untracked file nobody named"
W="$(mk_pending_repo "$CLEAN" "$CLEAN" "$BAD")"
run_style_hook "$E2E" "cd $W && git add does-not-exist.txt && git add -u && git commit -qm copy && git push"
want_style_code 2 "#3879 an unresolvable path beside an add -u still judges the tracked change -u takes"

# 6. Content already in the INDEX is carried by a bare commit with no add at all.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
( cd "$W" && git add app/copy.ts ) >/dev/null 2>&1
run_style_hook "$E2E" "cd $W && git commit -qm copy && git push"
want_style_code 2 "content already staged is judged even with no add in the chain"

# 7. A push on its own judges the COMMITS only, and never the working tree. This is the
#    property the remedy in the message rests on, so it is asserted rather than assumed.
W="$(mk_pending_repo "$BAD" "$BAD" "$BAD")"
run_style_hook "$E2E" "cd $W && git push"
want_style_code 0 "a push on its own ignores everything uncommitted"

# 8. When the add's paths cannot be worked out, the gate must NOT narrow to nothing.
#    Reading no content and reporting a clean run is the one outcome this change could
#    have introduced, and it is indistinguishable from a push with nothing wrong in it
#    (L98). So it falls back to the whole working tree AND says that is what it did.
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add does-not-exist.txt && git commit -qm copy && git push"
want_style_code 2 "an unresolvable path falls back rather than narrowing to nothing"
want_says "could not be worked out" "an unresolvable path says the reading was widened"
want_says "two separate commands" "the widened reading names the way to settle it"

# 9. The same when the command cannot be tokenised at all, which is a different route to
#    the same answer and so needs its own case (L173).
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add \"app/copy.ts && git commit -qm copy && git push"
want_style_code 2 "an unparseable command falls back rather than narrowing to nothing"
want_says "could not be worked out" "an unparseable command says the reading was widened"

# 10. And the widened reading is not the old behaviour by another name: with the paths
#     readable, the stranger is left alone and nothing says the reading was widened.
W="$(mk_pending_repo "$CLEAN" "$BAD" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm copy && git push"
want_style_code 0 "a resolvable path keeps the reading narrow"

# --- the message may claim only what it measured (L11) ------------------------
#
# It said "this push introduces an em dash", which is a claim about the push, on a
# reading taken from the working tree. A reader believes their own change is at fault
# and goes looking in the wrong place.

# Committed content: the original claim is the true one here, so it stays.
W="$(mk_style_repo "$BAD")"
run_style_hook "$E2E" "cd $W && git push"
want_style_code 2 "committed content still blocks"
want_says "this push introduces" "a committed finding"

# Pending content: true that it would ship, false that the push introduces it, because
# nothing has committed it yet.
W="$(mk_pending_repo "$BAD" "$CLEAN" baseline)"
run_style_hook "$E2E" "cd $W && git add app/copy.ts && git commit -qm copy && git push"
want_silent_on "this push introduces" "a pending finding must not claim the push carries it"
want_says "about to make" "a pending finding names the commit it read"
want_says "not been committed yet" "a pending finding says what it measured"

# --- the range, and the repo, from the shared helpers (claude-config#439, #441) ---
#
# A push written inside a subshell names its repo in the cd inside the parentheses. The helper
# wanted whitespace or a separator before the cd, so this fell through to the session directory
# and, from a directory that is not a repository, was waved through unchecked.
W="$(mk_style_repo "$BAD")"
run_style_hook "$E2E" "(cd $W && git push)"
want_style_code 2 "a push inside a subshell is checked in the repo its cd names"

# A plain push with NO upstream: the base falls through to the local main, which is the branch
# being pushed, so the merge base is HEAD. This hook kept its own copy of the range and read that
# as an empty range, so the commit carrying the character was never read and the push passed.
mk_unpushed_repo() {  # $1 = content committed in the last commit; no remote at all
  local root; root="$(mktemp -d)"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@t.t; git config user.name t
    echo baseline > README.md
    git add README.md; git commit -qm init
    mkdir -p app
    printf '%s\n' "$1" > app/copy.ts
    git add app/copy.ts; git commit -qm copy
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
W="$(mk_unpushed_repo "$BAD")"
run_style_hook "$E2E" "cd $W && git push -u origin main"
want_style_code 2 "a push with no upstream reads its most recent commit"
W="$(mk_unpushed_repo "$CLEAN")"
run_style_hook "$E2E" "cd $W && git push -u origin main"
want_style_code 0 "and the same push of clean copy is allowed"

# A command that commits before it pushes, on a branch already level with its upstream: the
# pending commit is the change, and the commit already on the remote is not this push's to answer
# for. The forbidden character sits only in that pushed commit.
W="$(mk_style_repo "$BAD")"
( cd "$W" && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'more\n' >> README.md ) >/dev/null 2>&1
run_style_hook "$E2E" "cd $W && git add README.md && git commit -qm more && git push"
want_style_code 0 "a commit then push does not answer for a commit already on the remote"

# --- the detector's own reader (claude-config#486) -----------------------------
#
# The scan above is python3, and nothing asked whether python3 was installed. On a machine without
# it the scan returned an empty string, both findings were empty, and the gate exited 0: every
# push read as style clean, with nothing said. That is the one failure indistinguishable from a
# clean run (L490, L42, L98).
. "$DIR/lib/no-python-path.sh"
NOPY_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/check-style-guide-nopy.XXXXXXXX")"
NOPY="$NOPY_ROOT/bin"
# jq is linked in: it reads the payload, so the command stays legible and the ONLY thing missing
# is the detector's own interpreter, which is the machine this issue is about.
npp_build_bin "$NOPY" jq
# The fixture's own premise, asserted rather than assumed. A directory that still reached a python3
# would make every case below pass for the wrong reason (L70, L159).
if npp_reaches_python3 "$NOPY"; then
  fail=$((fail+1)); echo "FAIL: the bare directory really reaches no python3 (it found one, so nothing below measures its absence)"
else pass=$((pass+1)); fi

run_style_nopy() {  # $1 cwd, $2 command
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  STYLE_MSG="$(printf '%s' "$p" | ( cd "$1" && env PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1 >/dev/null ))"; STYLE_CODE=$?
}

W="$(mk_style_repo "$BAD")"
run_style_nopy "$W" "git push"
want_style_code 2 "with no python3 the push is refused rather than read as style clean"
want_says "python3" "and the refusal names the reader that is missing"

# A push of CLEAN copy is refused too, and that is the point: nothing here can tell the two apart,
# so the gate says it could not look rather than reporting on a reading it never took (L11).
W="$(mk_style_repo "$CLEAN")"
run_style_nopy "$W" "git push"
want_style_code 2 "with no python3 even a clean push is refused, because nothing could judge it"

# A command that takes nothing from the missing detector is not refused. Without this the gate
# would be refusing commands it was never about (L54, L324).
W="$(mk_style_repo "$CLEAN")"
run_style_nopy "$W" "git status"
want_style_code 0 "a command that is not a push is not refused over a detector it never needed"

# The documented override still clears it, or the refusal is a dead end nothing in the session can
# answer (L109).
W="$(mk_style_repo "$BAD")"
run_style_nopy "$W" "SKIP_STYLE_CHECK=1 git push"
want_style_code 0 "the visible override still clears the missing detector refusal"

# The control, the same clean push with python3 present: allowed. So the refusals above are the
# detector's absence rather than a fixture that refuses everything (L159).
W="$(mk_style_repo "$CLEAN")"
run_style_hook "$W" "git push"
want_style_code 0 "the control still allows a clean push with python3 present"

rm -rf "$NOPY_ROOT"

# --- a scanner that is missing or crashes refuses the push by name (lessons review of #609) ---
# The rule used to be inline and could not go missing. Now that it is a file, its absence must not
# read as a clean diff: with every finding empty the push would pass with nothing said (L490).
NOSCAN="$WORKDIR/noscan-hooks"; mkdir -p "$NOSCAN/lib"
cp "$HOOK" "$NOSCAN/check-style-guide.sh"
for f in "$DIR"/lib/*; do [ "$(basename "$f")" = style-scan.py ] || cp "$f" "$NOSCAN/lib/"; done
run_style_hook_at() {  # $1 hooks dir, $2 cwd, $3 command
  local p
  p="$(HK_CMD="$3" HK_CWD="$2" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  STYLE_MSG="$(printf '%s' "$p" | bash "$1/check-style-guide.sh" 2>&1 >/dev/null)"; STYLE_CODE=$?
}
W="$(mk_style_repo "$CLEAN")"
run_style_hook_at "$NOSCAN" "$W" "git push"
want_style_code 2 "with lib/style-scan.py missing, even a clean push is refused"
case "$STYLE_MSG" in *style-scan.py*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: the refusal names the missing scanner: $STYLE_MSG" ;; esac
printf 'import sys\nsys.exit(3)\n' > "$NOSCAN/lib/style-scan.py"
run_style_hook_at "$NOSCAN" "$W" "git push"
want_style_code 2 "a scanner that crashes refuses the push rather than reading as clean"
run_style_hook_at "$NOSCAN" "$W" "SKIP_STYLE_CHECK=1 git push"
want_style_code 0 "the visible override still clears a broken scanner refusal"
# A scanner that reads diffs but cannot list its excluded paths would leave the exclusions empty
# with nothing said (lessons review): refused by name as well.
printf 'import sys\nsys.exit(3 if "--excludes" in sys.argv else 0)\n' > "$NOSCAN/lib/style-scan.py"
run_style_hook_at "$NOSCAN" "$W" "git push"
want_style_code 2 "a scanner that cannot list its excluded paths refuses the push"
case "$STYLE_MSG" in *excluded*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: that refusal names the excluded paths: $STYLE_MSG" ;; esac
# Asking whether one new file is excluded can crash too (exit 2): that is a scanner that could not
# answer, refused by name, never read as "not excluded" and scanned with nothing said (lessons review).
printf 'import sys\nsys.exit(2 if "--excluded" in sys.argv else 0)\n' > "$NOSCAN/lib/style-scan.py"
W2="$(mk_style_repo "$CLEAN")"
printf 'export const y = 1;\n' > "$W2/app/new.ts"
run_style_hook_at "$NOSCAN" "$W2" "git add app/new.ts && git commit -m new && git push"
want_style_code 2 "a scanner that crashes judging an excluded path refuses the push"
case "$STYLE_MSG" in *style-scan.py*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: that refusal names the scanner: $STYLE_MSG" ;; esac


# --- a merge of main does not make the branch answer for main's lines (claude-config#3015) ---
# A branch pushed once, then main gains a line carrying a forbidden character (in a guide that
# must hold an old script byte for byte, say), and the branch merges main in to resolve a conflict.
# From the upstream, the range holds everything main gained since, so the gate refused the branch
# for a line it never wrote and must not edit; four branches in one day each needed a skip. What a
# merge of the default branch brought in is set apart by the one helper the other push gates use.
# The repository is built by lib/merged-main-fixture.sh, shared with every gate's suite.
#   $1 = clean    the merge is clean, the branch adds nothing of its own beyond it
#        conflict the merge conflicts in app/shared.ts and its resolution adds $2 of its own
. "$DIR/lib/merged-main-fixture.sh"
mk_merged_main_repo() {
  mmf_repo "$WORKDIR/merged.$RANDOM$RANDOM" "$1" guide/old.md "# Old script
$BAD
" app/shared.ts "${2:-}${2:+
}"
}
W="$(mk_merged_main_repo clean)"
if mmf_built "$W" guide/old.md; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3015 fixture: the branch must track origin/feat and hold main's guide through one merge"; fi
run_style_hook "$E2E" "cd $W && git push"
want_style_code 0 "#3015 a forbidden character already on main, arriving only through a merge of main, is not this push's"
run_style_hook "$E2E" "cd $W && git commit -q --allow-empty -m more && git push"
want_style_code 0 "#3015 the same holds when the command commits before it pushes"

W="$(mk_merged_main_repo conflict "$BAD")"
if mmf_built "$W" guide/old.md && grep -q "as the branch has it" "$W/app/shared.ts"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3015 fixture: the conflict was not resolved into one merge commit"; fi
run_style_hook "$E2E" "cd $W && git push"
want_style_code 2 "#3015 a forbidden character the conflict resolution adds is still the branch's, and refused"
want_says "app/shared.ts" "#3015 the refusal names the line the resolution added"
want_silent_on "guide/old.md" "#3015 and does not name main's line beside it"

# The control for the conflict case: the same resolution with clean text is allowed, so the
# refusal above is the resolution's own line and not the conflicted file judged whole.
W="$(mk_merged_main_repo conflict "plain resolution text")"
run_style_hook "$E2E" "cd $W && git push"
want_style_code 0 "#3015 a conflict resolved with clean text is allowed"

# When the merge cannot be set apart (no default branch known), the whole range is judged as it
# was before, never not at all, and the refusal says part of it came in through the merge (L93).
W="$(mk_merged_main_repo clean)"
git -C "$W" update-ref -d refs/remotes/origin/main >/dev/null 2>&1
run_style_hook "$E2E" "cd $W && git push"
want_style_code 2 "#3015 with no default branch known the merge is not set apart, so main's line is judged as before"
want_says "guide/old.md" "#3015 the whole range was read"
want_says "could not be told from the branch's" "#3015 the refusal says part of what it judged came in through the merge"

# A first push of the branch (no upstream) is unchanged: it is judged from where it leaves main,
# which already starts past the merge, so main's line is not read and the branch's own still is.
W="$(mk_merged_main_repo clean)"
git -C "$W" branch -q --unset-upstream >/dev/null 2>&1
run_style_hook "$E2E" "cd $W && git push -u origin feat"
want_style_code 0 "#3015 a first push that merged main is not judged on main's line, as before"
printf '%s\n' "$BAD" > "$W/notes/feat.txt"
git -C "$W" -c user.email=t@t.t -c user.name=t -c commit.gpgsign=false commit -qam "feat writes a dash" >/dev/null 2>&1
run_style_hook "$E2E" "cd $W && git push -u origin feat"
want_style_code 2 "#3015 and a first push still reads the branch's own line"

. "$DIR/lib/bent-git-fixture.sh"
bent_tally() { if [ "$2" = ok ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }
bent_run() {
  run_style_hook "$E2E" "cd $1 && git push"
  BGF_RC="$STYLE_CODE"; BGF_SAID="$STYLE_MSG"
}
bent_caught() {
  bent_run "$1"
  case "$BGF_RC" in
    0) return 1 ;;
    2) case "$BGF_SAID" in *"app/copy.ts"*) return 0 ;; esac ;;
  esac
  return 3
}
BENT_PUSHED='const label = "Loading";
'
BENT_CLEAN='const label = "Loading, please wait";
'
bgf_rows "$WORKDIR/bent" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN" "$BAD
" "please wait" bent_caught bent_tally
bgf_reading_rows "$WORKDIR/bent-reading" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN" "$BAD
" bent_run bent_tally 2 diff "PUSH BLOCKED" "could not read" "SKIP_STYLE_CHECK=1"
bgf_unopened_rows "$WORKDIR/bent-unopened" check-style-guide.sh app/copy.ts "$BENT_PUSHED" "$BAD
" bent_run bent_tally 2 "PUSH BLOCKED" "SKIP_STYLE_CHECK=1"

NUL_WORK="$(bgf_repo "$WORKDIR/nul" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
{ printf 'a\0b\n'; printf '%s\n' "$BAD"; } > "$NUL_WORK/app/data.ts"
git -C "$NUL_WORK" add app/data.ts >/dev/null 2>&1
git -C "$NUL_WORK" -c user.name=t -c user.email=t@t.t commit -qm "a file with a null byte" >/dev/null 2>&1
bent_run "$NUL_WORK"
case "$BGF_RC>$BGF_SAID" in
  '2>'*"app/data.ts"*) bent_tally "#3925 a line added in a file that holds a null byte is judged" ok ;;
  *) bent_tally "#3925 a line added in a file that holds a null byte is judged" "the gate answered $BGF_RC and said: ${BGF_SAID:0:300}" ;;
esac
case "$BGF_SAID" in
  *"ignored null byte"*) bent_tally "#3925 and the refusal carries no warning from the shell about the null byte" "it said: ${BGF_SAID:0:300}" ;;
  *) bent_tally "#3925 and the refusal carries no warning from the shell about the null byte" ok ;;
esac

asset_bytes() { printf 'wOF2\000\001\002 \342\230\200 \000\n\342\234\205 \000\n'; }
asset_commit() {
  git -C "$1" add assets >/dev/null 2>&1
  git -C "$1" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false commit -qm "assets" >/dev/null 2>&1
}
ASSET_WORK="$(bgf_repo "$WORKDIR/asset" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
mkdir -p "$ASSET_WORK/assets"
asset_bytes > "$ASSET_WORK/assets/brand.woff2"
asset_bytes > "$ASSET_WORK/assets/ICON.ICO"
asset_bytes > "$ASSET_WORK/assets/a[1].zip"
asset_commit "$ASSET_WORK"
case "$(git -C "$ASSET_WORK" diff --text '@{u}' HEAD -- assets | python3 "$DIR/lib/style-scan.py")" in
  *"assets/ICON.ICO"*"assets/a[1].zip"*"assets/brand.woff2"*) bent_tally "(control) the bytes of those assets, read as text, break the rule" ok ;;
  *) bent_tally "(control) the bytes of those assets, read as text, break the rule" "the scan found nothing in them, so the next row is about nothing" ;;
esac
bent_run "$ASSET_WORK"
case "$BGF_RC" in
  0) bent_tally "#3925 a font, an icon and an archive whose bytes hold an emoji sequence are let through" ok ;;
  *) bent_tally "#3925 a font, an icon and an archive whose bytes hold an emoji sequence are let through" "the gate answered $BGF_RC and said: ${BGF_SAID:0:300}" ;;
esac

UPPER_WORK="$(bgf_repo "$WORKDIR/upper-asset" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
mkdir -p "$UPPER_WORK/assets"
asset_bytes > "$UPPER_WORK/assets/Shot.PNG"
asset_bytes > "$UPPER_WORK/assets/IMG.JPG"
asset_bytes > "$UPPER_WORK/assets/scan.PDF"
asset_bytes > "$UPPER_WORK/assets/plan.docx"
asset_bytes > "$UPPER_WORK/assets/Sheet.XLSX"
asset_bytes > "$UPPER_WORK/assets/deck.pptx"
asset_bytes > "$UPPER_WORK/assets/app.wasm"
asset_bytes > "$UPPER_WORK/assets/store.sqlite"
asset_commit "$UPPER_WORK"
case "$(git -C "$UPPER_WORK" diff --text '@{u}' HEAD -- assets | python3 "$DIR/lib/style-scan.py")" in
  *"assets/IMG.JPG"*"assets/Shot.PNG"*"assets/plan.docx"*"assets/scan.PDF"*) bent_tally "(control) the bytes of those images and office files, read as text, break the rule" ok ;;
  *) bent_tally "(control) the bytes of those images and office files, read as text, break the rule" "the scan found nothing in them, so the next row is about nothing" ;;
esac
bent_run "$UPPER_WORK"
case "$BGF_RC" in
  0) bent_tally "#3925 an image and a PDF named in capitals, an office file, a wasm module and a database whose bytes hold an emoji sequence are let through" ok ;;
  *) bent_tally "#3925 an image and a PDF named in capitals, an office file, a wasm module and a database whose bytes hold an emoji sequence are let through" "the gate answered $BGF_RC and said: ${BGF_SAID:0:300}" ;;
esac
NEW_WORK="$(bgf_repo "$WORKDIR/new-asset" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
mkdir -p "$NEW_WORK/assets"
asset_bytes > "$NEW_WORK/assets/Brand.WOFF2"
run_style_hook "$E2E" "cd $NEW_WORK && git add assets && git commit -qm font && git push"
case "$STYLE_CODE" in
  0) bent_tally "#3925 a new font the pushing command adds and commits is let through, as it is once committed" ok ;;
  *) bent_tally "#3925 a new font the pushing command adds and commits is let through, as it is once committed" "the gate answered $STYLE_CODE and said: ${STYLE_MSG:0:300}" ;;
esac
printf '%s\n' "$BAD" > "$NEW_WORK/assets/notes.WOFF2"
run_style_hook "$E2E" "cd $NEW_WORK && git add assets && git commit -qm font && git push"
case "$STYLE_CODE>$STYLE_MSG" in
  '2>'*"assets/notes.WOFF2"*) bent_tally "#3925 a new text file named notes.WOFF2 that the pushing command adds and commits is still read and judged" ok ;;
  *) bent_tally "#3925 a new text file named notes.WOFF2 that the pushing command adds and commits is still read and judged" "the gate answered $STYLE_CODE and said: ${STYLE_MSG:0:300}" ;;
esac
TEXT_WORK="$(bgf_repo "$WORKDIR/text-asset" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
mkdir -p "$TEXT_WORK/assets"
printf '%s\n' "$BAD" > "$TEXT_WORK/assets/notes.DOCX"
asset_commit "$TEXT_WORK"
bent_run "$TEXT_WORK"
case "$BGF_RC>$BGF_SAID" in
  '2>'*"assets/notes.DOCX"*) bent_tally "#3925 a text file named notes.DOCX is still read and judged" ok ;;
  *) bent_tally "#3925 a text file named notes.DOCX is still read and judged" "the gate answered $BGF_RC and said: ${BGF_SAID:0:300}" ;;
esac

NAMED_WORK="$(bgf_repo "$WORKDIR/named" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
mkdir -p "$NAMED_WORK/assets" "$NAMED_WORK/.git/info"
printf '%s\n' "$BAD" > "$NAMED_WORK/assets/x.woff"
printf '*.woff binary\n' > "$NAMED_WORK/assets/.gitattributes"
printf '*.woff -diff\n' >> "$NAMED_WORK/.git/info/attributes"
asset_commit "$NAMED_WORK"
case "$(git -C "$NAMED_WORK" diff --numstat '@{u}' HEAD -- assets/x.woff)" in
  "-"*) bent_tally "(control) plain git in that checkout calls the text file named x.woff binary" ok ;;
  *) bent_tally "(control) plain git in that checkout calls the text file named x.woff binary" "it did not, so the rules of the checkout were not tried" ;;
esac
bent_run "$NAMED_WORK"
case "$BGF_RC>$BGF_SAID" in
  '2>'*"assets/x.woff"*) bent_tally "#3925 a text file named x.woff is judged, whatever rule of the checkout calls it binary" ok ;;
  *) bent_tally "#3925 a text file named x.woff is judged, whatever rule of the checkout calls it binary" "the gate answered $BGF_RC and said: ${BGF_SAID:0:300}" ;;
esac

ACCENTED_SRC="$(printf 'app/caf\303\251.ts')"
STAGED_WORK="$(bgf_repo "$WORKDIR/accented-staged" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
printf '%s\n' "$BAD" > "$STAGED_WORK/$ACCENTED_SRC"
git -C "$STAGED_WORK" add "$ACCENTED_SRC" >/dev/null 2>&1
run_style_hook "$E2E" "cd $STAGED_WORK && git commit -qm staged && git push"
case "$STYLE_CODE>$STYLE_MSG" in
  '2>'*"$ACCENTED_SRC: "*) bent_tally "#3925 a staged file named with a letter outside ASCII is named as it is written in the refusal" ok ;;
  *) bent_tally "#3925 a staged file named with a letter outside ASCII is named as it is written in the refusal" "the gate answered $STYLE_CODE and said: ${STYLE_MSG:0:300}" ;;
esac
TRACKED_WORK="$(bgf_repo "$WORKDIR/accented-tracked" "$ACCENTED_SRC" "$BENT_PUSHED" "$BENT_CLEAN")"
printf '%s\n' "$BAD" > "$TRACKED_WORK/$ACCENTED_SRC"
run_style_hook "$E2E" "cd $TRACKED_WORK && git commit -qam tracked && git push"
case "$STYLE_CODE>$STYLE_MSG" in
  '2>'*"$ACCENTED_SRC: "*) bent_tally "#3925 a tracked file named with a letter outside ASCII, changed and committed by the pushing command, is named as it is written" ok ;;
  *) bent_tally "#3925 a tracked file named with a letter outside ASCII, changed and committed by the pushing command, is named as it is written" "the gate answered $STYLE_CODE and said: ${STYLE_MSG:0:300}" ;;
esac

MIXED_WORK="$(bgf_repo "$WORKDIR/mixed" app/copy.ts "$BENT_PUSHED" "$BENT_CLEAN")"
mkdir -p "$MIXED_WORK/assets"
asset_bytes > "$MIXED_WORK/assets/a[1].zip"
printf '%s\n' "$BAD" > "$MIXED_WORK/assets/a1.zip"
asset_commit "$MIXED_WORK"
bent_run "$MIXED_WORK"
case "$BGF_RC>$BGF_SAID" in
  '2>'*"assets/a[1].zip"*) bent_tally "#3925 an asset left out takes no other file with it, and is not itself named" "the refusal names the asset: ${BGF_SAID:0:300}" ;;
  '2>'*"assets/a1.zip"*) bent_tally "#3925 an asset left out takes no other file with it, and is not itself named" ok ;;
  *) bent_tally "#3925 an asset left out takes no other file with it, and is not itself named" "the gate answered $BGF_RC and said: ${BGF_SAID:0:300}" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
