#!/bin/bash
# The scripts that make the guard corpus (tools/guard-corpus, claude-config#5329) hold no work name:
# they read the names to scrub from the Mac's own project list when they run.
#   - Seen to fail: with an invented project list, the scan refuses a file that names the invented
#     project, its owner or the user, and passes one that names none.
#   - The stripper takes those names out of a command and keeps the words a guard reads.
#   - A repository's name is replaced whole wherever it stands, so no word of it is left for being
#     an ordinary word: one on the project list, and one the list does not hold that a command
#     names where a repository goes. The scan refuses a piece of a listed name, and any repository
#     position that holds something other than a stand in.
#   - A quoted run or heredoc body of three words or more keeps none of them, and a path keeps
#     only the names the guards look for, unless the stripper is told to keep more for one command.
#     A made up name of three or more joined words keeps none but a secret's, and a project folder
#     that only starts as a listed one is a project of its own.
#   - Every text here is invented. A name, file or figure a review quotes from a work repository
#     goes in the list the Mac keeps for good (~/.claude/state/guard-corpus), never in a test.
#   - No script in tools/guard-corpus, neither suite, the replay and no file of the committed sets
#     holds a name from this Mac's real project list or from that list kept for good. A machine
#     with no project list (CI) cannot measure that, and says so in place of passing it.
#     tests/test-work-names-tree.sh, which needs no list, checks the same files for a work
#     organization on every machine.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$ROOT/payload/hooks/lib/test_locks_out.sh" || { echo "FAIL: lib/test_locks_out.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
PY="$(command -v python3 || true)"
if [ -z "$PY" ]; then
  echo "FAIL: python3 is not installed, so the scripts could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
TOOLS="$ROOT/tools/guard-corpus"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-guard-corpus-tools.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/work" "$TMP/home/zzuser"
cat >"$TMP/projects.txt" <<'EOF'
- `~/Apps/Zzledger`: an invented project (repo Zz-Corp/zzledger-web).
- `~/Apps/Zz Books`: another, with a space in its folder.
- `~/Apps/Zzflow`: a third, whose repository is named in ordinary words (repo Zz-Corp/project-sync-zzflow).
EOF

# Every run below reads the invented list and an invented home, never this machine's own.
invented(){ HOME="$TMP/home/zzuser" GUARD_CORPUS_WORK="$TMP/work" GUARD_CORPUS_PROJECTS="$TMP/projects.txt" "$PY" -I "$@"; }

printf 'ls src\n' >"$TMP/clean.txt"
out="$(invented "$TOOLS/scan.py" "$TMP/clean.txt" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "the scan passes a file that names no project" ok || check "the scan passes a file that names no project" "exit $rc: $out"
for word in Zzledger zz-corp zzuser Books; do
  printf 'ls src/%s\n' "$word" >"$TMP/named.txt"
  out="$(invented "$TOOLS/scan.py" "$TMP/named.txt" 2>&1)"; rc=$?
  [ "$rc" -eq 1 ] && check "the scan refuses a file that names $word" ok || check "the scan refuses a file that names $word" "exit $rc: $out"
done
out="$(HOME="$TMP/home/zzuser" GUARD_CORPUS_WORK="$TMP/work" GUARD_CORPUS_PROJECTS="$TMP/none.txt" "$PY" -I "$TOOLS/scan.py" "$TMP/clean.txt" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] && check "the scan refuses to run with no project list" ok || check "the scan refuses to run with no project list" "exit 0: $out"

cat >"$TMP/projects-shared.txt" <<'EOF'
- `~/Non-zzvault/Apps/Zzledger`: an invented project, under a parent folder every entry shares (repo Zzworks-Co/project-sync-zzplum).
- `~/Non-zzvault/Apps/repo-zzkettle`: another, whose folder starts with an ordinary word.
- `~/Non-zzvault/Apps/Zzflow`: a third, kept beside the repo that holds its notes.
EOF
shared(){ HOME="$TMP/home/zzuser" GUARD_CORPUS_WORK="$TMP/work" GUARD_CORPUS_PROJECTS="$TMP/projects-shared.txt" "$PY" -I "$@"; }
scan_shared(){
  local name="$1" text="$2" expected="$3" out rc
  printf '%s\n' "$text" >"$TMP/shared.txt"
  out="$(shared "$TOOLS/scan.py" "$TMP/shared.txt" 2>&1)"; rc=$?
  [ "$rc" -eq "$expected" ] && check "$name" ok || check "$name" "exit $rc, not $expected: $out"
}
scan_shared "the scan passes the ordinary word non, which the parent folder of every listed entry starts with" 'echo non ascii' 0
scan_shared "the scan passes the word repo, which one listed project's folder starts with" 'echo which repo' 0
scan_shared "the scan passes an ordinary word that follows repo in an entry's prose, where no owner/name stands" 'echo that' 0
scan_shared "the scan still refuses the rest of the parent folder every listed entry shares" 'ls zzvault' 1
scan_shared "the scan still refuses the own word of a project whose folder starts with repo" 'ls zzkettle' 1
scan_shared "the scan still refuses that project's folder name whole" 'ls repo-zzkettle' 1
scan_shared "the scan still refuses the owner of an owner/name that follows repo in an entry" 'ls zzworks' 1
scan_shared "the scan still refuses the own word of an owner/name that follows repo in an entry" 'ls zzplum' 1
scan_shared "the scan still refuses two joined ordinary words of an owner/name that follows repo in an entry" 'cat project_sync' 1
scan_shared "the scan still refuses the own word of a project whose entry holds repo only in prose" 'ls zzflow' 1

stripped="$(printf '%s' "cat $TMP/home/zzuser/Apps/Zzledger/.env.local; cd ~/Apps/Zz\\ Books && gh pr list --repo Zz-Corp/zzledger-web; grep -c zzledgerKey CLAUDE.md" | invented "$TOOLS/sanitize.py" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the stripper runs" "exit $rc: $stripped"
else
  printf '%s' "$stripped" | grep -q -i -E "zzledger|zz-corp|zzuser|books" && check "the stripper takes every invented name out" "$stripped" || check "the stripper takes every invented name out" ok
  case "$stripped" in
    "cat /Users/dev/work/app1/.env.local; cd ~/work/app2 && gh pr list --repo org1/"*"; grep -c "*" CLAUDE.md") check "the stripper keeps the words a guard reads" ok ;;
    *) check "the stripper keeps the words a guard reads" "$stripped" ;;
  esac
fi

strip(){   # $1 = the check's name  $2 = the command  $3 = words that must be gone (a grep -i -E pattern)  $4 = the shape it must keep (a case pattern)  $5.. = flags for the stripper
  local name="$1" command="$2" gone="$3" shape="$4" got rc
  shift 4
  got="$(printf '%s' "$command" | invented "$TOOLS/sanitize.py" "$@" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then check "$name" "exit $rc: $got"; return; fi
  if [ -n "$gone" ] && printf '%s' "$got" | grep -q -i -E "$gone"; then check "$name" "a word that must be gone is left: $got"; return; fi
  # shellcheck disable=SC2254
  case "$got" in
    $shape) check "$name" ok ;;
    *) check "$name" "the shape was not kept: $got" ;;
  esac
}
strip "a listed repository named in ordinary words is replaced whole, wherever it stands" \
  'gh issue list --repo Zz-Corp/project-sync-zzflow; ls project-sync-zzflow-copy; echo project-sync' \
  'project-sync|zzflow|zz-corp' \
  'gh issue list --repo org1/repo[0-9]*; ls repo[0-9]*-copy; echo repo[0-9]*'
strip "a repository the list does not hold is replaced whole, with its owner, wherever either stands" \
  'gh api repos/Qq-Works/violet-qq-kettle/contents; for r in violet-qq-kettle:12 Qq-Works; do echo $r; done; gh pr list -R Qq-Works/violet-qq-kettle; git clone https://github.com/Qq-Works/violet-qq-kettle.git' \
  'violet|qq|kettle|works' \
  'gh api repos/org[0-9]*/repo[0-9]*/*; for r in repo[0-9]*:12 org[0-9]*; do echo $r; done; gh pr list -R org[0-9]*/repo[0-9]*; git clone https://github.com/org[0-9]*/repo[0-9]*.git'
strip "the public repository keeps its name" \
  'gh pr view 12 --repo someone/claude-config' \
  'someone' \
  'gh pr view 12 --repo org[0-9]*/claude-config'
strip "a long quoted run keeps none of its words or figures" \
  'gh issue create --title "Paint the seven garden gnomes bright purple before 7,654 tulips bloom" --body "the test"; grep -c "error" CLAUDE.md' \
  'paint|seven|garden|gnomes|bright|purple|before|tulips|bloom|7,654' \
  'gh issue create --title "*0,000*" --body "the test"; grep -c "error" CLAUDE.md'
strip "a heredoc body keeps none of its words" \
  "cat > notes/n.txt <<'EOF'
the first run was the only failure today
EOF
ls" \
  'first|only|failure|today' \
  "cat > */*.txt <<'EOF'
*
EOF
ls"
strip "a heredoc whose end marker is quoted in part ends at the whole word, so a body line holding only its first letter keeps the rest of the body hidden" \
  "cat > notes/n.txt <<'E'OF
the first run was the only failure today
E
the third change failed again
EOF
ls" \
  'first|only|failure|today|third|change|failed|again' \
  "cat > */*.txt <<'E'OF
*
EOF
ls"
strip "a path keeps only the names the guards look for" \
  'cat src/orchard/sort-list-print.ts ~/.claude/projects/-Users-zzuser-Apps-Zzledger/memory/MEMORY.md .env.local CLAUDE.md' \
  'orchard|sort-list|print' \
  'cat */*/*-*-*.ts ~/.claude/projects/-Users-dev-work-app1/memory/MEMORY.md .env.local CLAUDE.md'
strip "a device a command reads or throws its output away to keeps its name" \
  'cat notes/first.txt 2>/dev/null >/dev/stderr </dev/stdin; echo "the first run was the only failure today" >/dev/null' \
  'first|only|failure|today' \
  'cat */*.txt 2>/dev/null >/dev/stderr </dev/stdin; echo "*" >/dev/null'
strip "told to keep more for one command, the stripper keeps the ordinary words of its paths and long runs" \
  "cat src/orchard/sort-list-print.ts <<'EOF'
the first run was the only failure today
EOF" \
  'orchard' \
  "cat src/*/sort-list-print.ts <<'EOF'
the first run was the only failure today
EOF" --paths 0 --soft all
strip "a long run told to keep one line keeps the words of that line only" \
  "cat > notes/n.txt <<'EOF'
the first run was the only failure today
print the second line of the file
the third change failed again
EOF" \
  'first|only|failure|today|third|change|failed|again' \
  "cat > */*.txt <<'EOF'
*
print the second line of the file
*
EOF" --soft 0:1
strip "a made up name of three or more joined words keeps only the words a secret's name is told by" \
  'for t in sort-list-print-copy; do echo $t; done; grep -c SORT_LIST_PRINT_TOKEN notes.txt; echo "${SORT_LIST_PRINT_COPY}"' \
  'sort|list|print|copy' \
  'for t in w*-w*-w*-w*; do echo $t; done; grep -c X*_X*_X*_TOKEN notes.txt; echo "${X*_X*_X*_X*}"'
strip "a joined name the guards' own code holds, and a long option, keep their words" \
  'GIT_WORK_TREE=. git for-each-ref; node --experimental-strip-types x.mjs' \
  '' \
  'GIT_WORK_TREE=. git for-each-ref; node --experimental-strip-types x.mjs'
strip "a project folder named as a listed one with more after it is a project of its own" \
  'cat ~/.claude/projects/-Users-zzuser-Apps-Zzledger-QX/memory/MEMORY.md' \
  'zzledger|qx' \
  'cat ~/.claude/projects/-Users-dev-work-app[0-9]/memory/MEMORY.md'
strip "a quoted run of three words keeps none of them, and one of two keeps both" \
  'gh issue create --milestone "sort list print" --label tests; grep -c "the test" notes.txt' \
  'sort|list|print' \
  'gh issue create --milestone "w* w* w*" --label tests; grep -c "the test" notes.txt'

# A transcript that cannot be read is counted apart from the ones read, never as one with no refusals.
mkdir -p "$TMP/home/zzuser/.claude/projects/-Users-zzuser-Apps-Zzledger"
printf '%s\n' '{"type":"user","message":{"content":"hello"}}' >"$TMP/home/zzuser/.claude/projects/-Users-zzuser-Apps-Zzledger/11111111-1111-4111-8111-111111111111.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"hello"}}' >"$TMP/home/zzuser/.claude/projects/-Users-zzuser-Apps-Zzledger/22222222-2222-4222-8222-222222222222.jsonl"
if locks_out "a transcript that cannot be read" "$TMP/home/zzuser/.claude/projects/-Users-zzuser-Apps-Zzledger/22222222-2222-4222-8222-222222222222.jsonl"; then
  out="$(invented "$TOOLS/refusals.py" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "^transcripts read: 1; could not be read, so left out of every count below: 1;"; then
    check "a transcript that cannot be read is counted apart, not as read" ok
  else
    check "a transcript that cannot be read is counted apart, not as read" "exit $rc: $(printf '%s\n' "$out" | head -3)"
  fi
  if [[ "$out" == *"Window asked for: 30 days, from "* ]]; then
    check "#5949 the window asked of the records is the one the tally covers" ok
  else
    check "#5949 the window asked of the records is the one the tally covers" "$(printf '%s\n' "$out" | head -1)"
  fi
  if [[ "$out" == *"Dan's own sessions: 2 transcripts in the window; the oldest record was last written "* ]]; then
    check "#5949 the tally says how far back each kind of record reaches" ok
  else
    check "#5949 the tally says how far back each kind of record reaches" "$(printf '%s\n' "$out" | head -3)"
  fi
  mkdir -p "$TMP/home/zzuser/.claude/projects/-Users-zzuser-shut"; chmod 000 "$TMP/home/zzuser/.claude/projects/-Users-zzuser-shut"
  shut="$(invented "$TOOLS/refusals.py" 2>/dev/null)"
  dumped="$(invented "$TOOLS/extract.py" 2>/dev/null)"
  chmod 755 "$TMP/home/zzuser/.claude/projects/-Users-zzuser-shut"; rmdir "$TMP/home/zzuser/.claude/projects/-Users-zzuser-shut"
  case "$shut" in
    *"folders of records that could not be listed or are links, so left out too: 1;"*) check "#5949 a folder of records that cannot be listed is in the tally" ok ;;
    *) check "#5949 a folder of records that cannot be listed is in the tally" "$(printf '%s\n' "$shut" | sed -n 1p)" ;;
  esac
  case "$dumped" in
    *"folders of records that could not be listed or are links, so left out too 1;"*) check "#5949 and in the dump's" ok ;;
    *) check "#5949 and in the dump's" "$(printf '%s\n' "$dumped" | sed -n 1p)" ;;
  esac
  # The dump reads a transcript a second time for the folder each call ran in. One that fails there,
  # after the first read found refusals in it, is unread too, never refusals with no folder.
  out="$(invented -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import extract; extract.c.scan = lambda path: [{"id": "toolu_zz"}]; print(extract.scan(sys.argv[2]))' "$TOOLS" "$TMP/home/zzuser/.claude/projects/-Users-zzuser-Apps-Zzledger/22222222-2222-4222-8222-222222222222.jsonl" 2>&1)"
  [ "$out" = "None" ] && check "a transcript the dump cannot read again for the folders is counted as unread" ok || check "a transcript the dump cannot read again for the folders is counted as unread" "it gave $out"
fi
chmod 600 "$TMP/home/zzuser/.claude/projects/-Users-zzuser-Apps-Zzledger/22222222-2222-4222-8222-222222222222.jsonl"
rm -rf "$TMP/home/zzuser/.claude"

# The labeler reads the commands around a heredoc, never its body: the marker is the whole word after
# the <<, quotes taken out, as lib/shell-words.py reads it. It runs under the invented home, which holds
# no installed ~/.claude, so every module it loads must come from this checkout, as on CI.
heredoc_left(){   # $1 = the check's name  $2 = the command  $3 = the lines left, joined by |
  local got
  got="$(invented -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import label; print("|".join(l.strip() for l in label.strip_heredocs(sys.argv[2]).split("\n")))' "$TOOLS" "$2" 2>&1)"
  [ "$got" = "$3" ] && check "$1" ok || check "$1" "left $got, not $3"
}
heredoc_left "the labeler ends a heredoc whose marker is quoted at its start at the whole word, and reads the command after it" \
  "cat <<'E'OF
rm -rf build
E
EOF
ls" 'cat|ls'
heredoc_left "the labeler ends a heredoc whose marker is quoted at its end at the whole word, and reads the command after it" \
  'cat <<E"OF"
x
EOF
git push origin main' 'cat|git push origin main'
heredoc_left "the labeler keeps a here string whole and takes out only the body of the heredoc on the same line" \
  "cat <<<'one two'; cat <<EOF
rm -rf build
EOF
ls" "cat <<<'one two'; cat|ls"

for text in 'ls project-sync-w12' 'cat project_sync' 'gh api repos/someone/thing/pulls' 'gh pr list --repo org2/w83' 'see org1/w7#12'; do
  printf '%s\n' "$text" >"$TMP/slug.txt"
  out="$(invented "$TOOLS/scan.py" "$TMP/slug.txt" 2>&1)"; rc=$?
  [ "$rc" -eq 1 ] && check "the scan refuses a piece of a repository's name or a repository that is no stand in: $text" ok || check "the scan refuses a piece of a repository's name or a repository that is no stand in: $text" "exit $rc: $out"
done
printf '%s\n' 'gh api repos/org1/repo2/pulls; gh pr list -R org3/claude-config; gh api "repos/$R/contents"; grep -R project/sync src/lib' >"$TMP/slug.txt"
out="$(invented "$TOOLS/scan.py" "$TMP/slug.txt" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "the scan passes a repository position that holds a stand in, a variable or the public repository" ok || check "the scan passes a repository position that holds a stand in, a variable or the public repository" "exit $rc: $out"

# Names no project list holds (a person, a file, a figure) are kept in a folder on the Mac itself.
mkdir -p "$TMP/private"
printf '%s\n' '# invented' 'zzq-plum-jam' '4,321' >"$TMP/private/private-names.txt"
printf '%s\n' 'cat src/zzq-plum-jam.ts; echo 4,321' >"$TMP/kept.txt"
out="$(invented "$TOOLS/scan.py" "$TMP/kept.txt" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "the scan passes a file whose words no list holds" ok || check "the scan passes a file whose words no list holds" "exit $rc: $out"
out="$(GUARD_CORPUS_PRIVATE="$TMP/private" invented "$TOOLS/scan.py" "$TMP/kept.txt" 2>&1)"; rc=$?
if [ "$rc" -eq 1 ] && [ "$(printf '%s\n' "$out" | grep -c ': private name ')" -eq 2 ]; then
  check "the scan refuses a name and a figure from the list this Mac keeps outside the work folder" ok
else
  check "the scan refuses a name and a figure from the list this Mac keeps outside the work folder" "exit $rc: $out"
fi

# This Mac's own names, where it has a project list. The scan prints where a name stands, so only
# the file is repeated here.
if [ -f "$HOME/.claude/projects.local.txt" ]; then
  where(){ printf '%s\n' "$1" | grep ": " | cut -d: -f1 | sort -u | tr '\n' ' '; }
  out="$(GUARD_CORPUS_WORK="$TMP/work" "$PY" -I "$TOOLS/scan.py" --names-only "$TOOLS"/*.py "$TOOLS/README.md" "$ROOT/tests/test-guard-corpus-replay.sh" "$ROOT/tests/test-guard-corpus-tools.sh" "$ROOT/tests/guard-corpus-replay.mjs" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] && check "no script, suite or replay holds a name from this Mac's project list or its private list" ok || check "no script, suite or replay holds a name from this Mac's project list or its private list" "exit $rc, in: $(where "$out")"
  out="$(GUARD_CORPUS_WORK="$TMP/work" "$PY" -I "$TOOLS/scan.py" "$ROOT/tests/fixtures/guard-corpus/refused.jsonl" "$ROOT/tests/fixtures/guard-corpus/must-refuse.jsonl" "$ROOT/tests/fixtures/guard-corpus/measured.json" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] && check "no committed set holds a name from this Mac's project list, a secret shaped run, an email, a project path or a letter outside ASCII" ok || check "no committed set holds a name from this Mac's project list, a secret shaped run, an email, a project path or a letter outside ASCII" "exit $rc, in: $(where "$out" | sed 's/such as.*//')"
else
  echo "SUITE-PART-UNMEASURED this machine's own project names in the scripts, suites and committed sets, because it has no ~/.claude/projects.local.txt to read them from"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
