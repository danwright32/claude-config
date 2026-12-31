#!/usr/bin/env bash
set -uo pipefail

if [ "${TEST_PUSH_GIT_INTERRUPTS:-}" != default ]; then
  export TEST_PUSH_GIT_INTERRUPTS=default
  exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV or die "bash could not be started: $!\n"' bash "$0"
fi
unset TEST_PUSH_GIT_INTERRUPTS

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/hang-wait.sh" && . "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh or lib/fifo-gate.sh could not be read, so this suite's pipe would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
LIB="$DIR/lib/push-git.sh"
pass=0
fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); printf 'FAIL: %s\n' "$1" | sed '2,$s/^/  /'; }
same() { if [ "$2" = "$3" ]; then ok; else bad "$1 (wanted [${2:0:700}], got [${3:0:700}])"; fi; }
differs() { if [ "$2" != "$3" ]; then ok; else bad "$1 (both are [${2:0:300}])"; fi; }

if [ ! -f "$LIB" ]; then
  echo "FAIL: lib/push-git.sh is missing beside this suite"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$LIB"

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/test-push-git.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
TMPROOT="$(cd "$TMPROOT" && pwd -P)"
trap 'rm -rf "$TMPROOT"' EXIT

unset GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_OBJECT_DIRECTORY
unset GIT_DIR GIT_WORK_TREE GIT_IMPLICIT_WORK_TREE GIT_GRAFT_FILE GIT_INDEX_FILE GIT_NO_REPLACE_OBJECTS
unset GIT_REPLACE_REF_BASE GIT_PREFIX GIT_SHALLOW_FILE GIT_COMMON_DIR GIT_NAMESPACE GIT_ATTR_SOURCE
unset GIT_EXTERNAL_DIFF GIT_DIFF_OPTS GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS
unset GIT_TEMPLATE_DIR GIT_DEFAULT_REF_FORMAT GIT_DEFAULT_HASH GIT_DEFAULT_BRANCH GIT_EXEC_PATH GIT_INDEX_VERSION
unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_NOSYSTEM GIT_ATTR_GLOBAL GIT_ATTR_SYSTEM GIT_ATTR_NOSYSTEM
unset GIT_CONFIG_KEY_0 GIT_CONFIG_KEY_1 GIT_CONFIG_KEY_2 GIT_CONFIG_KEY_3 GIT_CONFIG_KEY_4
unset GIT_CONFIG_VALUE_0 GIT_CONFIG_VALUE_1 GIT_CONFIG_VALUE_2 GIT_CONFIG_VALUE_3 GIT_CONFIG_VALUE_4
unset GIT_EDITOR GIT_SEQUENCE_EDITOR GIT_PAGER GIT_PAGER_IN_USE GIT_ASKPASS GIT_TERMINAL_PROMPT GIT_MERGE_AUTOEDIT
unset GIT_SSH GIT_SSH_COMMAND GIT_SSH_VARIANT GIT_PROXY_COMMAND GIT_PROTOCOL GIT_PROTOCOL_FROM_USER GIT_ALLOW_PROTOCOL
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_AUTHOR_DATE GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_COMMITTER_DATE
unset GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM GIT_OPTIONAL_LOCKS GIT_NO_LAZY_FETCH GIT_QUARANTINE_PATH
unset GIT_REF_PARANOIA GIT_COMMIT_GRAPH_PARANOIA GIT_REFLOG_ACTION GIT_MERGE_VERBOSITY GIT_USER_AGENT GIT_ADVICE
unset GIT_PUSH_OPTION_COUNT GIT_EXTERNAL_DIFF_TRUST_EXIT_CODE GIT_DIFF_PATH_COUNTER GIT_DIFF_PATH_TOTAL
unset GIT_TRACE GIT_TRACE_SETUP GIT_TRACE_PACKET GIT_TRACE_PERFORMANCE GIT_TRACE_REFS GIT_TRACE_SHALLOW
unset GIT_TRACE2 GIT_TRACE2_EVENT GIT_TRACE2_PERF GIT_TRACE2_PARENT_SID GIT_TRACE2_PARENT_NAME
STILL_SET="$(compgen -v GIT_)"
if [ -n "$STILL_SET" ]; then
  echo "FAIL: this suite was started with a git variable it does not clear, so its repositories would not be the ones it means to build: ${STILL_SET//$'\n'/ }. Clear it, or add its name to the lists above."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'
OPENED="$TMPROOT/opened"
mkdir "$OPENED"
export TMPDIR="$OPENED"
NL=$'\n'
TAB=$'\t'
REAL_GIT="$(command -v git)"
NOOP="$TMPROOT/noop.sh"
printf '#!/bin/sh\nexit 0\n' > "$NOOP"
MARKER="$TMPROOT/marker"
TOUCHES="$TMPROOT/touches.sh"
printf '#!/bin/sh\n: > "%s"\nexit 0\n' "$MARKER" > "$TOUCHES"
chmod +x "$NOOP" "$TOUCHES"

build() {
  local folder="$1" format="$2"
  mkdir -p "$folder"
  (
    cd "$folder" || exit 1
    git init -q -b main --object-format="$format" . || exit 1
    printf 'echo start\n' > bad.sh
    printf 'shared line\n' > conf.sh
    printf '[submodule "sub"]\n\tpath = sub\n\turl = https://example.invalid/sub\n' > .gitmodules
    git add bad.sh conf.sh .gitmodules && git commit -qm first
    git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),sub" && git commit -qm fork
    git branch feat
    for step in one two; do printf '%s\n' "$step" > steps.txt; git add steps.txt; git commit -qm "main $step"; done
    printf 'shared line, as main has it\n' > conf.sh
    git add conf.sh && git commit -qm "main last"
    git checkout -q feat
    printf 'shared line, as feat has it\n' > conf.sh
    git add conf.sh && git commit -qm pushed
    printf 'echo start\necho BADLINE\n' > bad.sh
    git add bad.sh && git commit -qm "the bad line"
    printf 'note\n' > note.txt
    git add note.txt
    git update-index --cacheinfo "160000,$(git rev-parse HEAD),sub" && git commit -qm "a note"
    git update-ref refs/remotes/origin/main refs/heads/main
    git update-ref refs/remotes/origin/feat HEAD~2
    git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
    git checkout -q -b carried
    mkdir deep
    printf 'gen.sh linguist-generated\n' > .gitattributes
    printf '*.sh merge=ours\n' > deep/.gitattributes
    printf 'x\n' > gen.sh
    printf 'x\n' > deep/in.sh
    git add .gitattributes gen.sh deep && git commit -qm "attributes of its own"
    git checkout -q feat
  ) > "$folder.log" 2>&1 || { bad "the fixture repository was built: $(cat "$folder.log")"; return 1; }
}

ids() {
  local repository="$1"
  PUSHED="$(git -C "$repository" rev-parse refs/remotes/origin/feat)"
  MAIN="$(git -C "$repository" rev-parse refs/remotes/origin/main)"
  HEADC="$(git -C "$repository" rev-parse refs/heads/feat)"
  CARRIED="$(git -C "$repository" rev-parse refs/heads/carried)"
}

BENT=""
bent_env() {
  case "$BENT" in
    env-external) export GIT_EXTERNAL_DIFF="$NOOP" ;;
    env-global) export GIT_CONFIG_GLOBAL="$TMPROOT/global" ;;
    env-config) export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.external GIT_CONFIG_VALUE_0="$NOOP" ;;
    env-opts) export GIT_DIFF_OPTS=--unified=0 ;;
    env-dir) export GIT_DIR="$TMPROOT/other/.git" ;;
    env-objects) export GIT_OBJECT_DIRECTORY="$TMPROOT/no-objects" ;;
  esac
}

attributes_line() { mkdir -p "$1/.git/info"; printf '%s\n' "$2" >> "$1/.git/info/attributes"; }

bend() {
  BENT="$1"
  case "$1" in
    color) git -C "$2" config color.ui always ;;
    external) git -C "$2" config diff.external "$NOOP" ;;
    textconv) git -C "$2" config diff.hide.textconv "$NOOP"; attributes_line "$2" '*.sh diff=hide' ;;
    big) git -C "$2" config core.bigFileThreshold 1 ;;
    nodiff) attributes_line "$2" '*.sh -diff' ;;
    noprefix) git -C "$2" config diff.noprefix true ;;
    submodule) git -C "$2" config submodule.sub.ignore all ;;
    order) printf 'note.txt\n' > "$2/.git/order"; git -C "$2" config diff.orderFile "$2/.git/order" ;;
    env-global) printf '[diff]\n\texternal = %s\n' "$NOOP" > "$TMPROOT/global" ;;
    env-dir) git init -q "$TMPROOT/other" 2>/dev/null ;;
    env-objects) mkdir -p "$TMPROOT/no-objects" ;;
    driver) git -C "$2" config merge.keep.driver "$NOOP"; attributes_line "$2" 'conf.sh merge=keep' ;;
    style) git -C "$2" config merge.conflictStyle diff3 ;;
    graft) mkdir -p "$2/.git/info"; printf '%s %s\n' "$MAIN" "$PUSHED" > "$2/.git/info/grafts" ;;
    mark) attributes_line "$2" 'bad.sh merge=anything linguist-generated' ;;
    mark-file) printf 'bad.sh linguist-generated\n' > "$TMPROOT/marks"; git -C "$2" config core.attributesFile "$TMPROOT/marks" ;;
    unmark) attributes_line "$2" 'gen.sh -linguist-generated' ;;
    replace-commit) git -C "$2" replace "$PUSHED" "$HEADC" ;;
    replace-parent) git -C "$2" replace --graft "$HEADC" "$MAIN" ;;
    replace-blob) git -C "$2" replace "$HEADC:bad.sh" "$PUSHED:bad.sh" ;;
    branch) git -C "$2" branch origin/main "$HEADC" ;;
    tag) git -C "$2" tag origin/main "$HEADC" ;;
  esac
}

plain() (
  repository="$1"
  question="$2"
  bent_env
  cd "$repository" || exit 1
  case "$question" in
    patch) git diff "$PUSHED" "$HEADC" ;;
    merge) said="$(git merge-tree --write-tree --no-messages "$PUSHED" "$MAIN")"; printf '%s\n' "${said%%"$NL"*}" ;;
    marks) printf 'bad.sh\0' | git check-attr --source "$HEADC" -z --stdin linguist-generated merge | tr '\0' '|' ;;
    carried) printf 'gen.sh\0deep/in.sh\0' | git check-attr --source "$CARRIED" -z --stdin linguist-generated merge | tr '\0' '|' ;;
    main) git rev-parse --verify --quiet 'origin/main^{commit}' ;;
    base) git merge-base "$PUSHED" "$HEADC" ;;
  esac 2>/dev/null
)

alone() (
  repository="$1"
  question="$2"
  bent_env
  pg_open "$repository" || exit $?
  rc=0
  case "$question" in
    patch) pg_diff "$PG_DIR" "$PUSHED" "$HEADC" ;;
    names) pg_names "$PG_DIR" "$PUSHED" "$HEADC" | tr '\0' '|' ;;
    merge) pg_merge "$PG_DIR" "$PUSHED" "$MAIN" ;;
    marks) printf 'bad.sh\0' | pg_attributes "$PG_DIR" "$HEADC" linguist-generated merge | tr '\0' '|' ;;
    carried) printf 'gen.sh\0deep/in.sh\0' | pg_attributes "$PG_DIR" "$CARRIED" linguist-generated merge | tr '\0' '|' ;;
    main) pg_commit "$PG_DIR" refs/remotes/origin/main ;;
    base) pg_ask "$PG_DIR" merge-base "$PUSHED" "$HEADC" ;;
    ref) pg_commit "$PG_DIR" "$3" ;;
    range) pg_diff "$PG_DIR" "$3" "$4" ;;
  esac 2>/dev/null || rc=$?
  pg_close "$PG_DIR" || exit 91
  exit "$rc"
)

row() {
  local w="$TMPROOT/row" was got rc=0
  rm -rf "$w"
  cp -R "$T" "$w"
  BENT=""
  was="$(plain "$w" "$2")"
  got="$(alone "$w" "$2")" || rc=$?
  same "control for $1: with nothing bent, the reader and plain git say the same" "$was" "$got"
  differs "control for $1: there is something to read" "" "$got"
  bend "$3" "$w"
  differs "fixture for $1: plain git in the checkout is misled" "$was" "$(plain "$w" "$2")"
  rc=0
  got="$(alone "$w" "$2")" || rc=$?
  same "R1 $1: the reader is not misled" "$was" "$got"
  if [ "$2" = merge ]; then same "R1 $1: the merge is said to conflict" 1 "$rc"; else same "R1 $1: the reader answers" 0 "$rc"; fi
  BENT=""
}

unread() {
  local case_named="$1" code="$2" printed="$3"
  same "R2 $case_named: said as unread" "$PG_UNREAD" "$code"
  same "R2 $case_named: nothing is printed as an answer" "" "$printed"
}

T="$TMPROOT/template"
build "$T" sha1 && ids "$T"

row "#3925a color.ui always" patch color
row "#3925b diff.external" patch external
row "#3925c a textconv driver in .git/info/attributes" patch textconv
row "#3925d core.bigFileThreshold 1" patch big
row "#3925e -diff in .git/info/attributes" patch nodiff
row "#3925f GIT_EXTERNAL_DIFF in the environment" patch env-external
row "a setting no list named: diff.noprefix" patch noprefix
row "a setting no list named: submodule.sub.ignore" patch submodule
row "a setting no list named: diff.orderFile" patch order
row "the person's global settings" patch env-global
row "settings handed in by the environment" patch env-config
row "GIT_DIFF_OPTS in the environment" patch env-opts
row "GIT_DIR naming another repository" patch env-dir
row "GIT_OBJECT_DIRECTORY naming another folder" patch env-objects
row "#3908 a merge driver" merge driver
row "a merge setting: merge.conflictStyle" merge style
row "a graft" merge graft
row "#3931 a line in .git/info/attributes" marks mark
row "#3931 core.attributesFile" marks mark-file
row "attributes the commit carries, denied by .git/info/attributes" carried unmark
same "the attributes a commit carries are read from it, a nested file's included" \
  "gen.sh|linguist-generated|set|gen.sh|merge|unspecified|deep/in.sh|linguist-generated|unspecified|deep/in.sh|merge|ours|" "$(alone "$T" carried)"

row "#3942a a replaced commit" patch replace-commit
row "#3942a a replaced commit, where the range starts" base replace-parent
row "#3942b a replaced blob" patch replace-blob
row "#3906b a branch named origin/main" main branch
row "#3906c a tag named origin/main" main tag

R="$TMPROOT/refs"
cp -R "$T" "$R"
git -C "$R" tag -a -m "a tag object" v1 "$PUSHED"
git -C "$R" update-ref refs/tags/refs/remotes/origin/gone "$HEADC"
same "HEAD is resolved" "$HEADC" "$(alone "$R" ref HEAD)"
same "a branch named in full is resolved" "$MAIN" "$(alone "$R" ref refs/heads/main)"
same "a tag object is resolved to its commit" "$PUSHED" "$(alone "$R" ref refs/tags/v1)"
same "origin/HEAD named in full follows to the remote's own branch" "$MAIN" "$(alone "$R" ref refs/remotes/origin/HEAD)"
same "fixture: plain git answers a missing remote branch from a tag named like its full name" "$HEADC" \
  "$(git -C "$R" rev-parse --verify --quiet refs/remotes/origin/gone 2>/dev/null)"
got="$(alone "$R" ref refs/remotes/origin/gone)"; rc=$?
same "a reference that is not there is said as absent, not as unread" "1:" "$rc:$got"
for short in origin/main main feat v1 'HEAD~1' '@' '@{u}' "${HEADC:0:12}" "$HEADC" refs/ 'refs/heads/feat~1' 'refs/heads/feat^{tree}' ''; do
  got="$(alone "$R" ref "$short")"; rc=$?
  unread "a name that is not a full reference name, [$short]" "$rc" "$got"
done
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/heads/feat
same "fixture for #3933g: plain git follows origin/HEAD to a local branch" "$HEADC" "$(git -C "$R" rev-parse refs/remotes/origin/HEAD)"
got="$(alone "$R" ref refs/remotes/origin/HEAD)"; rc=$?
unread "#3933g origin/HEAD pointed at a local branch" "$rc" "$got"
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/renamed
got="$(alone "$R" ref refs/remotes/origin/HEAD)"; rc=$?
same "origin/HEAD pointed at a remote branch that has gone is said as absent" "1:" "$rc:$got"
git -C "$R" symbolic-ref HEAD refs/heads/unborn
got="$(alone "$R" ref HEAD)"; rc=$?
same "HEAD on a branch with no commit is said as absent" "1:" "$rc:$got"
for beside in refs/tags/HEAD refs/heads/HEAD; do
  git -C "$R" update-ref "$beside" "$MAIN"
  same "fixture: plain git answers HEAD on a branch with no commit from $beside" "$MAIN" \
    "$(git -C "$R" rev-parse --verify --quiet HEAD 2>/dev/null)"
  got="$(alone "$R" ref HEAD)"; rc=$?
  same "HEAD on a branch with no commit, beside $beside, is said as absent" "1:" "$rc:$got"
  git -C "$R" update-ref -d "$beside"
done
git -C "$R" update-ref refs/tags/HEAD "$MAIN"
printf 'not an id\n' > "$R/.git/refs/heads/unborn"
got="$(alone "$R" ref HEAD)"; rc=$?
unread "HEAD on a branch whose file is broken, beside refs/tags/HEAD" "$rc" "$got"
printf '%s\n' "$PUSHED" > "$R/.git/HEAD"
same "HEAD on no branch, beside refs/tags/HEAD, is its own commit" "$PUSHED" "$(alone "$R" ref HEAD)"
printf '%s\n' "$(printf '%s' "$HEADC" | tr '0-9a-f' '1')" > "$R/.git/refs/heads/dangling"
got="$(alone "$R" ref refs/heads/dangling)"; rc=$?
unread "a reference to a commit that is not here" "$rc" "$got"
git -C "$R" update-ref refs/tags/tree "$HEADC^{tree}"
got="$(alone "$R" ref refs/tags/tree)"; rc=$?
unread "a reference to something that is no commit" "$rc" "$got"
printf 'not an id\n' > "$R/.git/refs/heads/broken"
got="$(alone "$R" ref refs/heads/broken)"; rc=$?
unread "a reference whose file is broken" "$rc" "$got"

CASES="$TMPROOT/cases"
cp -R "$T" "$CASES"
git -C "$CASES" symbolic-ref HEAD refs/heads/FEAT
if [ -e "$CASES/.git/refs/heads/FEAT" ]; then
  same "fixture: plain git resolves HEAD on a branch named in another case" "$HEADC" "$(git -C "$CASES" rev-parse --verify --quiet HEAD)"
  same "HEAD on a branch named in another case is that branch's commit" "$HEADC" "$(alone "$CASES" ref HEAD)"
  same "a branch named in full in another case is its commit" "$HEADC" "$(alone "$CASES" ref refs/heads/FEAT)"
  got="$(alone "$CASES" ref refs/remotes/ORIGIN/main)"; rc=$?
  unread "a remote's branch named in another case" "$rc" "$got"
  cp -R "$CASES" "$CASES-broken"
  printf 'not an id\n' > "$CASES-broken/.git/refs/heads/feat"
  got="$(alone "$CASES-broken" ref HEAD)"; rc=$?
  unread "HEAD on a branch named in another case, whose file is broken" "$rc" "$got"
  printf '%s\n' "$(printf '%s' "$HEADC" | tr '0-9a-f' '1')" > "$CASES-broken/.git/refs/heads/feat"
  got="$(alone "$CASES-broken" ref HEAD)"; rc=$?
  unread "HEAD on a branch named in another case, whose commit is not here" "$rc" "$got"
else
  echo "SUITE-PART-UNMEASURED a branch named in another case, because this disk tells FEAT from feat"
fi
git -C "$CASES" pack-refs --all --prune
same "fixture: no branch file is left once references are packed" "" "$(find "$CASES/.git/refs/heads" -type f)"
same "fixture: plain git finds no commit for HEAD on a packed branch named in another case" "" "$(git -C "$CASES" rev-parse --verify --quiet HEAD)"
got="$(alone "$CASES" ref HEAD)"; rc=$?
same "HEAD on a packed branch named in another case is said as absent, as plain git says" "1:" "$rc:$got"
same "a packed branch named in full is its commit" "$HEADC" "$(alone "$CASES" ref refs/heads/feat)"
if git clone -q --ref-format=reftable --branch feat "$T" "$TMPROOT/tables" 2>/dev/null; then
  same "a repository that keeps references in tables: HEAD" "$HEADC" "$(alone "$TMPROOT/tables" ref HEAD)"
  git -C "$TMPROOT/tables" symbolic-ref HEAD refs/heads/FEAT
  same "fixture: plain git finds no commit for HEAD on a branch in a table named in another case" "" "$(git -C "$TMPROOT/tables" rev-parse --verify --quiet HEAD)"
  got="$(alone "$TMPROOT/tables" ref HEAD)"; rc=$?
  same "HEAD on a branch in a table named in another case is said as absent, as plain git says" "1:" "$rc:$got"
else
  echo "SUITE-PART-UNMEASURED a repository that keeps references in tables, because this git makes none"
fi

O="$TMPROOT/odd"
cp -R "$T" "$O"
E_ACUTE=$'\303\251'
ODD=('we"ird.py' "ta${TAB}b.py" 'back\slash.py' "new${NL}line.py" "caf$E_ACUTE.py" 'plain name.py')
for name in "${ODD[@]}"; do printf 'x\n' > "$O/$name"; git -C "$O" add -- "$name"; done
git -C "$O" commit -qm "odd names"
ODDC="$(git -C "$O" rev-parse HEAD)"
( pg_open "$O" && pg_names "$PG_DIR" "$HEADC" "$ODDC" && pg_close "$PG_DIR" ) > "$TMPROOT/odd-names"
same "the changed names are read and the reading closed" 0 "$?"
READ=()
while IFS= read -r -d '' name; do READ+=("$name"); done < "$TMPROOT/odd-names"
same "every changed name is listed once" "${#ODD[@]}" "${#READ[@]}"
listed="$NL$(git -C "$O" diff --name-only "$HEADC" "$ODDC")$NL"
holds() { local want="$1" one; shift; for one in "$@"; do [ "$one" = "$want" ] && { printf 'listed'; return 0; }; done; printf 'not listed'; }
for name in "${ODD[@]:0:5}"; do
  shown="${name//$NL/ and a new line, }"
  case "$listed" in *"$NL$name$NL"*) bad "fixture for #3955 [$shown]: plain git was meant to quote it" ;; *) ok ;; esac
  same "R1 #3955 [$shown]: the name comes as it is" listed "$(holds "$name" ${READ[@]+"${READ[@]}"})"
done
same "control for #3955: a name nothing quotes comes the same both ways" listed "$(holds 'plain name.py' ${READ[@]+"${READ[@]}"})"
case "$listed" in *"${NL}plain name.py$NL"*) ok ;; *) bad "control for #3955: plain git lists a name nothing quotes as it is" ;; esac

quoted_end='"ends".py"'
printf 'x\n' > "$O/$quoted_end"; git -C "$O" add -- "$quoted_end"; git -C "$O" commit -qm "a name in quotes"
LINES="$(pg_open "$O" && pg_name_lines "$PG_DIR" "$HEADC" "$(git -C "$O" rev-parse HEAD)" && pg_close "$PG_DIR")"
WANT_LINES="$(printf '%s\n' '"\"ends\".py\""' 'back\slash.py' "caf$E_ACUTE.py" '"new\nline.py"' 'plain name.py' '"ta\tb.py"' 'we"ird.py')"
same "#3955 one name a line: only a name a line cannot carry stays in quotes" "$WANT_LINES" "$LINES"
( pg_open "$O" && pg_diff "$PG_DIR" "$HEADC" "$ODDC" -- "caf$E_ACUTE.py" && pg_close "$PG_DIR" ) > "$TMPROOT/odd-patch"
same "a patch of a file named with a letter outside ASCII is read and the reading closed" 0 "$?"
same "#3925 a patch names a file with a letter outside ASCII as it is, never in quotes" "+++ b/caf$E_ACUTE.py" "$(LC_ALL=C grep '^+++ ' "$TMPROOT/odd-patch")"
case "$(git -C "$O" diff "$HEADC" "$ODDC" -- "caf$E_ACUTE.py")" in
  *'+++ "b/caf\303\251.py"'*) ok ;;
  *) bad "fixture for #3925: plain git was meant to quote that name in its patch" ;;
esac
NOT_UTF8="$(printf 'plain.py\0bad\377.py\0esc\033.py\0' | pg_lines_from_names)"
same "a name that is not UTF-8, or holds a control byte, stays in quotes on its line" "plain.py$NL\"bad\\377.py\"$NL\"esc\\033.py\"" "$NOT_UTF8"
zeros="$(printf '%s' "$HEADC" | tr '0-9a-f' '0')"
got="$(pg_open "$T" && { pg_name_lines "$PG_DIR" "$PUSHED" "$zeros" 2>/dev/null; rc=$?; pg_close "$PG_DIR"; exit "$rc"; })"; rc=$?
unread "one name a line, from a commit that is not there" "$rc" "$got"

pg_open "$T"
same "options and paths are handed on: only the path asked for" "note.txt" "$(pg_names "$PG_DIR" "$PUSHED" "$HEADC" --diff-filter=A -- . | tr -d '\0')"
same "two commits that hold the same files are said to hold no change" "0:" "$(got="$(pg_diff "$PG_DIR" "$HEADC" "$HEADC")"; printf '%s:%s' "$?" "$got")"
same "an ancestor asked about answers yes" 0 "$(pg_ask "$PG_DIR" merge-base --is-ancestor "$PUSHED" "$HEADC"; printf '%s' $?)"
same "a commit that is no ancestor answers git's own no" 1 "$(pg_ask "$PG_DIR" merge-base --is-ancestor "$HEADC" "$PUSHED"; printf '%s' $?)"
merged="$(pg_merge "$PG_DIR" "$PUSHED" "$MAIN")"; rc=$?
same "a merge that conflicts says so" 1 "$rc"
case "$(pg_diff "$PG_DIR" "$merged" "$HEADC")" in *'+echo BADLINE'*) ok ;; *) bad "the tree a merge gave can be compared in the same reading" ;; esac
fork="$(git -C "$T" merge-base "$PUSHED" "$MAIN")"
merged="$(pg_merge "$PG_DIR" "$fork" "$MAIN")"; rc=$?
same "a merge with nothing to conflict gives the other side's tree" "0:$(git -C "$T" rev-parse "$MAIN^{tree}")" "$rc:$merged"
for ends in "${PUSHED:0:12} $HEADC" "$PUSHED HEAD" "$PUSHED refs/heads/feat" "$PUSHED "; do
  got="$(pg_diff "$PG_DIR" "${ends%% *}" "${ends#* }" 2>/dev/null)"; rc=$?
  unread "a comparison given a name that is no full id, [${ends#"$PUSHED"}]" "$rc" "$got"
done
got="$(pg_merge "$PG_DIR" "$PUSHED" HEAD 2>/dev/null)"; rc=$?
unread "a merge given a name" "$rc" "$got"
got="$(pg_attributes "$PG_DIR" HEAD merge 2>/dev/null </dev/null)"; rc=$?
unread "attributes of a name" "$rc" "$got"
got="$(pg_diff "$PG_DIR" "$zeros" "$HEADC" 2>/dev/null)"; rc=$?
unread "a comparison with a commit that is not there" "$rc" "$got"
got="$(pg_diff "$PG_DIR" "$zeros" "$zeros" 2>/dev/null)"; rc=$?
unread "a missing commit compared with itself" "$rc" "$got"
CLOSED="$PG_DIR"
pg_close "$PG_DIR"; same "closing says it closed" 0 $?
same "R3 closing leaves no folder" "" "$(ls -A "$OPENED")"
got="$(cd "$T" && pg_diff "$CLOSED" "$PUSHED" "$HEADC" 2>/dev/null)"; rc=$?
unread "a question asked after closing" "$rc" "$got"
got="$(cd "$T" && pg_ask "" diff "$PUSHED" "$HEADC" 2>/dev/null)"; rc=$?
unread "a question asked with nothing open" "$rc" "$got"
mkdir "$TMPROOT/kept"
pg_close "$TMPROOT/kept" 2>/dev/null; rc=$?
same "closing a folder the reader did not make is refused" "$PG_UNREAD:kept" "$rc:$([ -d "$TMPROOT/kept" ] && printf kept)"

MOVES="$TMPROOT/moves"
cp -R "$T" "$MOVES"
git -C "$MOVES" mv bad.sh moved.sh
git -C "$MOVES" commit -qm "a moved file"
MOVED="$(git -C "$MOVES" rev-parse HEAD)"
pg_open "$MOVES"
same "a moved file is listed under both its names" "bad.sh|moved.sh|" "$(pg_names "$PG_DIR" "$HEADC" "$MOVED" | tr '\0' '|')"
same "a moved file, one name a line, is listed under both its names" "bad.sh${NL}moved.sh" "$(pg_name_lines "$PG_DIR" "$HEADC" "$MOVED")"
same "a moved file, asked only for what is there now, is listed where it is, as main's gates list it" \
  "moved.sh|$(git -C "$MOVES" diff --name-only --diff-filter=ACMR "$HEADC" "$MOVED")" \
  "$(pg_names "$PG_DIR" "$HEADC" "$MOVED" --diff-filter=ACMR | tr '\0' '|')moved.sh"
same "a moved file, asked for with -M, is listed under its new name alone" "moved.sh|" "$(pg_names "$PG_DIR" "$HEADC" "$MOVED" -M | tr '\0' '|')"
same "a moved file's two names as a pair" "R100|bad.sh|moved.sh|" "$(pg_ask "$PG_DIR" diff -M --name-status -z "$HEADC" "$MOVED" | tr '\0' '|')"
case "$(pg_diff "$PG_DIR" "$HEADC" "$MOVED")" in *'rename to moved.sh'*) ok ;; *) bad "a comparison shows a moved file as a rename unless it is told otherwise" ;; esac
pg_close "$PG_DIR"

NULS="$TMPROOT/nuls"
cp -R "$T" "$NULS"
printf 'echo HIDDENLINE\n\0\n' > "$NULS/nul.sh"
git -C "$NULS" add nul.sh
git -C "$NULS" commit -qm "a file holding a null byte"
NULC="$(git -C "$NULS" rev-parse HEAD)"
pg_open "$NULS"
case "$(pg_diff "$PG_DIR" "$HEADC" "$NULC" | tr -d '\0')" in *'+echo HIDDENLINE'*) ok ;; *) bad "the lines a file adds are shown though it holds a null byte" ;; esac
case "$(pg_diff "$PG_DIR" "$HEADC" "$NULC" --no-text | tr -d '\0')" in *'+echo HIDDENLINE'*) ok ;; *) bad "#3925 the lines a file that is no asset adds are shown though it holds a null byte, even to a caller that asks for no text of a binary file" ;; esac
case "$(pg_diff "$PG_DIR" "$HEADC" "$NULC" | LC_ALL=C tr -cd '\000' | wc -c | tr -d ' ')" in 0) bad "fixture for #3925: the patch of that file was meant to hold a null byte" ;; *) ok ;; esac
got="$(pg_without_nulls pg_diff "$PG_DIR" "$HEADC" "$NULC" 2>/dev/null)"; rc=$?
same "#3925 a patch taken without its null bytes ends as the patch did" 0 "$rc"
case "$got" in *'+echo HIDDENLINE'*) ok ;; *) bad "#3925 a patch taken without its null bytes still holds the lines the file adds" ;; esac
same "#3925 a patch taken without its null bytes holds none" 0 "$(pg_without_nulls pg_diff "$PG_DIR" "$HEADC" "$NULC" 2>/dev/null | LC_ALL=C tr -cd '\000' | wc -c | tr -d ' ')"
got="$(pg_without_nulls pg_diff "$PG_DIR" "$HEADC" "${HEADC//[0-9a-f]/0}" 2>/dev/null)"; rc=$?
same "#3925 a patch that could not be read is still unread with its null bytes taken out" "$PG_UNREAD" "$rc"
got="$(pg_without_nulls pg_ask "$PG_DIR" merge-base --is-ancestor "$NULC" "$HEADC" 2>/dev/null)"; rc=$?
same "#3925 git's own no is still 1 with the null bytes taken out" 1 "$rc"
pg_close "$PG_DIR"

ASSETS="$TMPROOT/assets"
cp -R "$T" "$ASSETS"
mkdir -p "$ASSETS/art dir" "$ASSETS/every"
printf 'ASSETBYTES\n\0\n' > "$ASSETS/art dir/Shot.PNG"
printf 'ASSETBYTES\n\0\n' > "$ASSETS/plan.docx"
printf 'echo TEXTNAMEDASSET\n' > "$ASSETS/notes.ZIP"
printf 'echo TEXTNAMEDDB\n' > "$ASSETS/notes.db"
printf 'echo TEXTNAMEDDOC\n' > "$ASSETS/notes.DOC"
printf 'echo NULSOURCE\n\0\n' > "$ASSETS/tool.sh"
printf '*.PNG diff\n*.docx diff\n*.sh -diff\n' >> "$ASSETS/.gitattributes"
ASSET_TYPES=(${PG_ASSET_TYPES[@]+"${PG_ASSET_TYPES[@]}"})
for type in ${ASSET_TYPES[@]+"${ASSET_TYPES[@]}"}; do
  case "$type" in *[!a-z0-9]*|'') bad "#3925 the asset type '$type' holds something other than small letters and digits, which its rule cannot write" ;; esac
  printf 'ASSETBYTES\n\0\n' > "$ASSETS/every/small.$type"
  printf 'ASSETBYTES\n\0\n' > "$ASSETS/every/CAPITALS.$(printf '%s' "$type" | LC_ALL=C tr 'a-z' 'A-Z')"
done
git -C "$ASSETS" add .
git -C "$ASSETS" commit -qm "assets and files named like them"
ASSETC="$(git -C "$ASSETS" rev-parse HEAD)"
pg_open "$ASSETS"
got="$(pg_without_nulls pg_diff "$PG_DIR" "$HEADC" "$ASSETC" 2>/dev/null)"; rc=$?
same "#3925 a patch that leaves assets out is read" 0 "$rc"
same "#3925 a file git finds binary, named as an image, an office file or any listed type in small letters or capitals, is not shown as text, whatever the commit's own attributes say" \
  0 "$(LC_ALL=C grep -c '^+ASSETBYTES' <<< "$got")"
same "#3925 each is said to differ: the two named here and two of every listed type" \
  "$((2 + 2 * ${#ASSET_TYPES[@]}))" "$(LC_ALL=C grep -c '^Binary files .* differ$' <<< "$got")"
case "$got" in *"Binary files /dev/null and b/art dir/Shot.PNG differ"*) ok ;; *) bad "#3925 an image named in capitals, in a folder with a space, is said to differ" ;; esac
for type in png jpg jpeg gif pdf docx xlsx pptx wasm sqlite woff2 zip mp4 sqlite3 db tar doc xls ppt psd zst; do
  case "$got" in *"Binary files /dev/null and b/every/small.$type differ"*) ok ;; *) bad "#3925 .$type is a listed asset type" ;; esac
done
case "$got" in *'+echo TEXTNAMEDASSET'*) ok ;; *) bad "#3925 a text file named notes.ZIP is still shown as text" ;; esac
case "$got" in *'+echo TEXTNAMEDDB'*) ok ;; *) bad "#3925 a text file named notes.db is still shown as text" ;; esac
case "$got" in *'+echo TEXTNAMEDDOC'*) ok ;; *) bad "#3925 a text file named notes.DOC is still shown as text" ;; esac
case "$got" in *'+echo NULSOURCE'*) ok ;; *) bad "#3925 a source file holding a null byte is still shown as text, though the commit's own attributes say -diff" ;; esac
mv "$PG_DIR/assets" "$PG_DIR/assets.kept" 2>/dev/null
mkdir "$PG_DIR/assets"
got="$(pg_diff "$PG_DIR" "$HEADC" "$ASSETC" 2>/dev/null)"; rc=$?
unread "a reading whose list of asset types cannot be written" "$rc" "$got"
rmdir "$PG_DIR/assets"
pg_close "$PG_DIR"
{ LC_ALL=C head -c 9000 /dev/zero | LC_ALL=C tr '\000' 'a'; printf '\0\n'; } > "$ASSETS/late.png"
asset_said=""
for named in "art dir/Shot.PNG" plan.docx every/small.woff2 notes.ZIP tool.sh late.png no-such.png README; do
  if pg_asset_file "$ASSETS/$named"; then asset_said="$asset_said$named=asset "; else asset_said="$asset_said$named=read "; fi
done
same "#3925 a file on disk is an asset only when its name ends in a listed type and its first 8000 bytes hold a null byte, as git judges it" \
  "art dir/Shot.PNG=asset plan.docx=asset every/small.woff2=asset notes.ZIP=read tool.sh=read late.png=read no-such.png=read README=read " "$asset_said"
asset_said=""
for named in every/small.db every/CAPITALS.DOC every/small.tar notes.db notes.DOC; do
  if pg_asset_file "$ASSETS/$named"; then asset_said="$asset_said$named=asset "; else asset_said="$asset_said$named=read "; fi
done
same "#3925 a database, an old office file and a tar archive on disk are assets, and a text file named notes.db or notes.DOC is still read" \
  "every/small.db=asset every/CAPITALS.DOC=asset every/small.tar=asset notes.db=read notes.DOC=read " "$asset_said"

RULES="$TMPROOT/committed-rules"
cp -R "$T" "$RULES"
printf '*.sh -diff merge=union\n' > "$RULES/.gitattributes"
printf 'echo RULED\n' >> "$RULES/bad.sh"
git -C "$RULES" add .gitattributes bad.sh
git -C "$RULES" commit -qm "rules of its own"
RULED="$(git -C "$RULES" rev-parse HEAD)"
case "$(git -C "$RULES" diff "$HEADC" "$RULED")" in *'+echo RULED'*) bad "fixture: a committed -diff rule was meant to hide the line from plain git" ;; *) ok ;; esac
case "$(alone "$RULES" range "$HEADC" "$RULED")" in *'+echo RULED'*) ok ;; *) bad "a comparison follows no committed -diff rule" ;; esac
git -C "$RULES" merge-tree --write-tree --no-messages "$RULED" "$MAIN" >/dev/null
same "fixture: plain git follows a committed merge=union rule and finds no conflict" 0 $?
pg_open "$RULES"
pg_merge "$PG_DIR" "$RULED" "$MAIN" >/dev/null
same "a merge follows no committed merge=union rule, and says it conflicts" 1 $?
pg_close "$PG_DIR"

L="$TMPROOT/linked"
cp -R "$T" "$TMPROOT/linked-main"
git -C "$TMPROOT/linked-main" worktree add -q --detach "$L" "$PUSHED" 2>/dev/null
mkdir -p "$L/inside"
same "a linked worktree: its own HEAD" "$PUSHED" "$(alone "$L" ref HEAD)"
same "a linked worktree: the comparison" "$(plain "$T" patch)" "$(alone "$L" patch)"
same "a folder inside a linked worktree: the comparison" "$(plain "$T" patch)" "$(alone "$L/inside" patch)"
same "a linked worktree: the merge" "$(plain "$T" merge)" "$(alone "$L" merge)"
same "a linked worktree: the attributes" "$(alone "$T" carried)" "$(alone "$L" carried)"

S256="$TMPROOT/sha256"
if build "$S256" sha256; then
  ids "$S256"
  same "a SHA-256 repository: its ids are 64 long" 64 "${#HEADC}"
  same "a SHA-256 repository: the comparison" "$(plain "$S256" patch)" "$(alone "$S256" patch)"
  same "a SHA-256 repository: the merge" "$(plain "$S256" merge)" "$(alone "$S256" merge)"
  same "a SHA-256 repository: the attributes" "$(plain "$S256" carried)" "$(alone "$S256" carried)"
  same "a SHA-256 repository: a full name" "$MAIN" "$(alone "$S256" main)"
fi
ids "$T"

git clone -q -s --no-checkout "$T" "$TMPROOT/borrows" 2>/dev/null
git clone -q -s --no-checkout "$TMPROOT/borrows" "$TMPROOT/borrows-twice" 2>/dev/null
cp -R "$TMPROOT/borrows" "$TMPROOT/borrows-near"
printf '../../../template/.git/objects\n' > "$TMPROOT/borrows-near/.git/objects/info/alternates"
for w in borrows borrows-twice borrows-near; do
  same "fixture: $w holds no object of its own" "" "$(find "$TMPROOT/$w/.git/objects" -type f ! -path '*/info/*')"
  same "a repository that borrows its objects ($w): the comparison" "$(plain "$T" patch)" "$(alone "$TMPROOT/$w" patch)"
  same "a repository that borrows its objects ($w): the merge" "$(plain "$T" merge)" "$(alone "$TMPROOT/$w" merge)"
done
printf '%s\n' "$TMPROOT/nowhere" > "$TMPROOT/borrows/.git/objects/info/alternates"
got="$(alone "$TMPROOT/borrows" patch)"; rc=$?
unread "a repository whose borrowed objects have gone" "$rc" "$got"

SRC="$TMPROOT/partial-source"
cp -R "$T" "$SRC"
git -C "$SRC" config uploadpack.allowFilter true
git -C "$SRC" config uploadpack.allowAnySHA1InWant true
missing() { git -C "$1" rev-list --objects --missing=print "$PUSHED" "$HEADC" "$MAIN" "$CARRIED" 2>/dev/null | sed -n '/^?/p' | wc -l | tr -d ' '; }
for kind in blob:none tree:0; do
  w="$TMPROOT/partial-${kind%%:*}"
  git clone -q --no-checkout "--filter=$kind" "file://$SRC" "$w" 2>/dev/null
  lacks="$(missing "$w")"
  differs "fixture: a partial clone ($kind) lacks files" 0 "$lacks"
  for question in patch merge carried; do
    got="$(alone "$w" "$question")"; rc=$?
    same "R2 a partial clone ($kind), $question: said as unread" "$PG_UNREAD" "$rc"
    [ "$question" = patch ] || same "R2 a partial clone ($kind), $question: no answer" "" "$got"
  done
  same "a partial clone ($kind): a full name is still resolved" "$MAIN" "$(alone "$w" main)"
  got="$(alone "$w" names)"; rc=$?
  if [ "$kind" = tree:0 ]; then unread "a partial clone ($kind), names" "$rc" "$got"
  else same "a partial clone ($kind): the names, which need no file" "0:bad.sh|note.txt|sub|" "$rc:$got"; fi
  same "R3 a partial clone ($kind): nothing was fetched into it" "$lacks" "$(missing "$w")"
  plain "$w" patch >/dev/null; plain "$w" merge >/dev/null; plain "$w" carried >/dev/null
  same "a partial clone ($kind), once git has fetched what it lacked: the comparison" "$(plain "$T" patch)" "$(alone "$w" patch)"
done

for depth in 1 3; do
  git clone -q --depth "$depth" --no-single-branch --branch feat "file://$SRC" "$TMPROOT/shallow-$depth" 2>/dev/null
  same "fixture: a clone $depth deep is shallow" true "$(git -C "$TMPROOT/shallow-$depth" rev-parse --is-shallow-repository)"
done
got="$(alone "$TMPROOT/shallow-1" patch)"; rc=$?
unread "a shallow clone that lacks the pushed commit" "$rc" "$got"
same "a shallow clone that holds both commits: the comparison" "$(plain "$T" patch)" "$(alone "$TMPROOT/shallow-3" patch)"
got="$(alone "$TMPROOT/shallow-3" merge)"; rc=$?
unread "a shallow clone cut above where the two sides meet, merge" "$rc" "$got"

OLD="$TMPROOT/old-git"
mkdir "$OLD"
printf '#!/bin/sh\nfor word in "$@"; do case "$word" in --write-tree|--source) echo "usage: git" >&2; exit 129 ;; esac; done\nexec "%s" "$@"\n' "$REAL_GIT" > "$OLD/git"
OLDER="$TMPROOT/older-git"
mkdir "$OLDER"
printf '#!/bin/sh\ncase "$*" in *--show-object-format*) printf "%%s\\n" --show-object-format --path-format=absolute .git/objects; exit 0 ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" > "$OLDER/git"
chmod +x "$OLD/git" "$OLDER/git"
same "a git too old for merge-tree --write-tree: the comparison is still read" "$(plain "$T" patch)" "$(PATH="$OLD:$PATH" alone "$T" patch)"
for question in merge carried; do
  got="$(PATH="$OLD:$PATH" alone "$T" "$question")"; rc=$?
  unread "a git too old for merge-tree --write-tree and check-attr --source, $question" "$rc" "$got"
done
got="$(PATH="$OLDER:$PATH" alone "$T" patch 2>/dev/null)"; rc=$?
unread "a git too old to say its object format" "$rc" "$got"
SAYS="$TMPROOT/git-that-says"
mkdir "$SAYS"
{
  printf '#!/bin/sh\n'
  printf 'case "$1 $2" in\n'
  printf '  "merge-base --is-ancestor") echo "error: Could not read 1234" >&2; exit 1 ;;\n'
  printf '  "merge-base --all") printf "a\\000b\\n\\n"; echo "warning: an error: of no account" >&2; exit 1 ;;\n'
  printf 'esac\n'
  printf 'exec "%s" "$@"\n' "$REAL_GIT"
} > "$SAYS/git"
chmod +x "$SAYS/git"
pg_open "$T"
got="$(PATH="$SAYS:$PATH" pg_ask "$PG_DIR" merge-base --is-ancestor "$PUSHED" "$HEADC" 2> "$TMPROOT/said")"; rc=$?
unread "a git that says it could not read and then exits 1" "$rc" "$got"
same "what git says when it could not read reaches the caller" "error: Could not read 1234" "$(cat "$TMPROOT/said")"
PATH="$SAYS:$PATH" pg_ask "$PG_DIR" merge-base --all "$PUSHED" "$HEADC" > "$TMPROOT/answer" 2> "$TMPROOT/said"
same "git's own no stays a no when it comes with a warning" 1 $?
same "a warning reaches the caller" "warning: an error: of no account" "$(cat "$TMPROOT/said")"
printf 'a\0b\n\n' > "$TMPROOT/answer-wanted"
same "an answer's bytes are handed on as they are, nulls and empty lines included" 0 "$(cmp -s "$TMPROOT/answer-wanted" "$TMPROOT/answer"; printf '%s' $?)"
pg_close "$PG_DIR"
same "the Mac's own git: the comparison" "$(plain "$T" patch)" "$(PATH=/usr/bin:/bin alone "$T" patch)"
same "the Mac's own git: the merge" "$(plain "$T" merge)" "$(PATH=/usr/bin:/bin alone "$T" merge)"

D="$TMPROOT/damaged"
cp -R "$T" "$D"
blob="$(git -C "$D" rev-parse "$HEADC:bad.sh")"
rm -f "$D/.git/objects/${blob:0:2}/${blob:2}"
got="$(alone "$D" patch)"; rc=$?
same "R2 a file whose object is gone: said as unread" "$PG_UNREAD" "$rc"
printf 'gitdir: %s\n' "$TMPROOT/nowhere" > "$TMPROOT/kept/.git"
got="$(alone "$TMPROOT/kept" patch 2>/dev/null)"; rc=$?
unread "a folder that is no repository" "$rc" "$got"
got="$(alone "$TMPROOT/nowhere" patch 2>/dev/null)"; rc=$?
unread "a folder that is not there" "$rc" "$got"
said="$(pg_open "$TMPROOT/nowhere" 2>&1 >/dev/null)"
case "$said" in *"$TMPROOT/nowhere"*) ok ;; *) bad "an open that fails names the folder it could not read (got [$said])" ;; esac
pg_open "$TMPROOT/nowhere" 2>/dev/null
same "an open that fails hands back no folder" "" "$PG_DIR"
case "${PG_SAID:-}" in "the repository at $TMPROOT/nowhere could not be read") ok ;; *) bad "#3925 an open that fails leaves its reason in PG_SAID (got [${PG_SAID:-}])" ;; esac
why="$(TMPDIR="$TMPROOT/nowhere"; pg_open "$T" 2>/dev/null; printf '%s' "${PG_SAID:-}")"
case "$why" in "no folder could be made in $TMPROOT/nowhere") ok ;; *) bad "#3925 an open with no place to make a folder leaves that as its reason (got [$why])" ;; esac
pg_open "$T" 2>/dev/null
same "#3925 an open that works leaves no reason from the one before" "" "${PG_SAID-unset}"
pg_close "$PG_DIR"
again="$( ( pg_open "$T" 2>/dev/null; held="$PG_DIR"; . "$LIB" 2>"$TMPROOT/again-said"; printf '%s|%s|%s' "$PG_DIR" "$held" "${PG_SAID:-}"; pg_close "$held" 2>/dev/null ) )"
again_held="${again#|}"; again_held="${again_held%%|*}"
case "$again" in "|$again_held|"*"was loaded again while a reading was open at '$again_held'"*) ok ;; *) bad "#3925 loading the reader again while a reading is open leaves in PG_SAID that the reading is forgotten, and names it (got [$again])" ;; esac
case "$again_held" in */push-git.[0-9]*.*) ok ;; *) bad "(control) the reading loaded over was a real one (got [$again_held])" ;; esac
case "$(cat "$TMPROOT/again-said")" in "push-git: "*"was loaded again while a reading was open at '$again_held'"*) ok ;; *) bad "#3925 and says so where the caller's reader sees it (got [$(cat "$TMPROOT/again-said")])" ;; esac
same "#3925 loading the reader again with no reading open says nothing" "|" "$( ( . "$LIB" 2>&1; printf '%s|%s' "$PG_DIR" "${PG_SAID:-}" ) )"
same "#3925 loading the reader with PG_DIR naming a folder that is no reading says nothing" "|" "$( ( PG_DIR="$TMPROOT"; . "$LIB" 2>&1; printf '%s|%s' "$PG_DIR" "${PG_SAID:-}" ) )"
got="$(TMPDIR="$TMPROOT/nowhere" alone "$T" patch 2>/dev/null)"; rc=$?
unread "no place to make a folder" "$rc" "$got"
NOMKTEMP="$TMPROOT/no-mktemp"
mkdir "$NOMKTEMP"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_GIT" > "$NOMKTEMP/git"
chmod +x "$NOMKTEMP/git"
got="$(PATH="$NOMKTEMP" alone "$T" patch 2>/dev/null)"; rc=$?
unread "no tool to make the folder with" "$rc" "$got"
SPOILS="$TMPROOT/mktemp-that-spoils"
mkdir "$SPOILS"
printf '#!/bin/sh\nmade="$("%s" "$@")" || exit 1\n: > "$made/git"\nprintf "%%s\\n" "$made"\n' "$(command -v mktemp)" > "$SPOILS/mktemp"
chmod +x "$SPOILS/mktemp"
said="$(PATH="$SPOILS:$PATH" alone "$T" patch 2>&1)"; rc=$?
same "R2 a folder that cannot be written: said as unread" "$PG_UNREAD" "$rc"
case "$said" in *"push-git: "*"could not be written"*) ok ;; *) bad "a folder that cannot be written is said as that (got [$said])" ;; esac
case "$said" in *"could not be read"*) bad "a folder that cannot be written is not said as a repository that could not be read (got [$said])" ;; *) ok ;; esac
same "R3 readings that failed left no folder" "" "$(ls -A "$OPENED")"

SAME="$TMPROOT/untouched"
cp -R "$T" "$SAME"
git -C "$SAME" config core.fsmonitor "$TOUCHES"
git -C "$SAME" config core.pager "$TOUCHES"
git -C "$SAME" config diff.external "$TOUCHES"
attributes_line "$SAME" 'conf.sh merge=keep'
git -C "$SAME" config merge.keep.driver "$TOUCHES"
find "$SAME" -exec touch -h -t 202001010000 {} +
record() {
  find "$1" -print0 | LC_ALL=C sort -z | perl -0 -MDigest::MD5 -ne '
    chomp; my @s = lstat($_); my $sum = "-";
    if (-f _) { open my $h, "<", $_ or die "$_: $!"; binmode $h; $sum = Digest::MD5->new->addfile($h)->hexdigest }
    printf "%s %o %d %d %s\n", $_, $s[2], $s[7], $s[9], $sum'
}
before="$(record "$SAME")"
(
  pg_open "$SAME" || exit
  pg_diff "$PG_DIR" "$PUSHED" "$HEADC"
  pg_names "$PG_DIR" "$PUSHED" "$HEADC"
  printf 'gen.sh\0' | pg_attributes "$PG_DIR" "$CARRIED" merge
  pg_commit "$PG_DIR" HEAD
  pg_commit "$PG_DIR" refs/remotes/origin/HEAD
  pg_close "$PG_DIR"
) >/dev/null 2>&1
differs "fixture: the repository's record was taken" "" "$before"
same "R3 nothing in the repository read is changed, its times included" "" "$(diff <(printf '%s\n' "$before") <(record "$SAME"))"
(
  pg_open "$SAME" || exit
  pg_merge "$PG_DIR" "$CARRIED" "$MAIN" > "$TMPROOT/new-tree"
  pg_merge "$PG_DIR" "$PUSHED" "$MAIN"
  pg_merge "$PG_DIR" "$fork" "$MAIN"
  pg_close "$PG_DIR"
) >/dev/null 2>&1
same "fixture: the merge gave a tree" "${#HEADC}" "$(tr -d '\n' < "$TMPROOT/new-tree" | wc -c | tr -d ' ')"
same "R3 the tree a merge makes is not written into the repository read" "not there" \
  "$(git -C "$SAME" cat-file -e "$(cat "$TMPROOT/new-tree")" 2>/dev/null && printf there || printf 'not there')"
but_object_times() { sed -E 's#(/\.git/objects/[0-9a-f]{2}/[0-9a-f]+ [0-7]+ [0-9]+) [0-9]+ #\1 #'; }
same "R3 a merge changes nothing in the repository read but the time on an object it already holds" "" \
  "$(diff <(printf '%s\n' "$before" | but_object_times) <(record "$SAME" | but_object_times))"
same "R3 no program the repository names is run" "not run" "$([ -e "$MARKER" ] && printf run || printf 'not run')"

ready() {
  local tries=300
  while [ ! -e "$TMPROOT/ready" ] && [ "$tries" -gt 0 ]; do tries=$((tries - 1)); sleep 0.1; done
  [ -e "$TMPROOT/ready" ]
}
ended() {
  local row_named="$1" reader="$2" tries=300
  while kill -0 "$reader" 2>/dev/null && [ "$tries" -gt 0 ]; do tries=$((tries - 1)); sleep 0.1; done
  if kill -0 "$reader" 2>/dev/null; then
    bad "$row_named (still running after 30 seconds, so it was killed)"
    kill -s KILL -- "-$reader" 2>/dev/null
    kill -s KILL "$reader" 2>/dev/null
  else
    ok
  fi
  wait "$reader"
} 2>/dev/null
fifo_gate_make "$TMPROOT/never" || bad "fixture: the pipe a held reading waits at could not be made"
for how in KILL TERM HUP INT; do
  rm -f "$TMPROOT/ready"
  set -m
  ( pg_open "$T" || exit; : > "$TMPROOT/ready"; IFS= read -r _ <> "$TMPROOT/never" ) 2>/dev/null &
  held=$!
  set +m
  ready
  kill -s "$how" -- "-$held" 2>/dev/null
  ended "fixture: $how ends a reading" "$held"
  differs "fixture: a reading ended by $how had its folder" "" "$(ls -A "$OPENED")"
  same "R3 the next reading answers after one ended by $how" "$MAIN" "$(alone "$T" main)"
  same "R3 a reading ended by $how leaves no folder once another has run" "" "$(ls -A "$OPENED")"
done
( pg_open "$T"; exit 0 )
alone "$T" main >/dev/null
same "R3 a shell that ends without closing leaves no folder once another has run" "" "$(ls -A "$OPENED")"
for wait_for in 0 0.01 0.02 0.03 0.04 0.05 0.07 0.09 0.12 0.15 0.2 0.3; do
  set -m
  (
    while :; do
      pg_open "$T"
      pg_diff "$PG_DIR" "$PUSHED" "$HEADC"
      pg_merge "$PG_DIR" "$PUSHED" "$MAIN"
      pg_close "$PG_DIR"
    done
  ) >/dev/null 2>&1 &
  held=$!
  set +m
  sleep "$wait_for"
  kill -s KILL -- "-$held" 2>/dev/null
  ended "fixture: readings killed after $wait_for seconds end" "$held"
done
alone "$T" main >/dev/null
same "R3 readings killed at any moment leave no folder once another has run" "" "$(ls -A "$OPENED")"

rm -f "$TMPROOT/ready"
(
  pg_open "$T"
  printf '%s\n' "$PG_DIR" > "$TMPROOT/live"
  : > "$TMPROOT/ready"
  while [ ! -e "$TMPROOT/go" ]; do sleep 0.1; done
  pg_diff "$PG_DIR" "$PUSHED" "$HEADC"
  pg_close "$PG_DIR"
) > "$TMPROOT/live-said" 2>&1 &
held=$!
ready
mkdir "$OPENED/push-git.1.aaaaaa" "$OPENED/push-git.notes.aaaaaa"
for n in 1 2 3; do alone "$T" main >/dev/null; done
same "R3 the cleanup leaves the folder a live reading is using" there "$([ -d "$(cat "$TMPROOT/live")" ] && printf there)"
same "R3 the cleanup leaves a folder whose reader cannot be asked about" there "$([ -d "$OPENED/push-git.1.aaaaaa" ] && printf there)"
same "R3 the cleanup leaves a folder that names no reader" there "$([ -d "$OPENED/push-git.notes.aaaaaa" ] && printf there)"
rmdir "$OPENED/push-git.1.aaaaaa" "$OPENED/push-git.notes.aaaaaa"
: > "$TMPROOT/go"
ended "fixture: the live reading ends once it is told to go on" "$held"
same "R3 the live reading still answers after others have cleaned up" "$(plain "$T" patch)" "$(cat "$TMPROOT/live-said")"

(
  (
    pg_open "$T"
    first="$PG_DIR"
    pg_open "$T"
    pg_close "$first"
    pg_diff "$PG_DIR" "$PUSHED" "$HEADC"
    pg_close "$PG_DIR"
  ) > "$TMPROOT/two-a" 2>&1 &
  for n in 1 2 3 4 5; do alone "$T" merge > "$TMPROOT/two-$n" & done
  alone "$T" range "$fork" "$MAIN" > "$TMPROOT/two-b" &
  wait
)
same "R3 readings at once: one still answers after the other in its shell is closed" "$(plain "$T" patch)" "$(cat "$TMPROOT/two-a")"
same "R3 readings at once: another range" "$(git -C "$T" diff "$fork" "$MAIN")" "$(cat "$TMPROOT/two-b")"
want="$(plain "$T" merge)"
same "R3 readings at once: five merges of one pair" "$want$NL$want$NL$want$NL$want$NL$want" "$(cat "$TMPROOT/two-1" "$TMPROOT/two-2" "$TMPROOT/two-3" "$TMPROOT/two-4" "$TMPROOT/two-5")"

strict="$(
  exec 2>&1
  set -eu -f
  IFS=/
  pg_open "$T"
  pg_ask "$PG_DIR" merge-base --is-ancestor "$HEADC" "$PUSHED" || printf 'no '
  printf 'bad.sh\0' | pg_attributes "$PG_DIR" "$CARRIED" merge | tr '\0' '|'
  pg_commit "$PG_DIR" refs/remotes/origin/main
  pg_close "$PG_DIR"
)"
same "a caller that stops at any error, expands no pattern and splits words its own way" "no bad.sh|merge|unspecified|$MAIN" "$strict"
same "a folder named beside the caller, with CDPATH set" "$(plain "$T" patch)" "$(cd "$TMPROOT" && CDPATH="$DIR" alone template patch)"
same "R3 at the end of the suite no folder is left" "" "$(ls -A "$OPENED")"

if [ -n "${PUSH_GIT_TIMES:-}" ]; then
  TIMEFORMAT=%R
  for where in "$T" "$PUSH_GIT_TIMES"; do
    newest="$(git -C "$where" rev-parse HEAD)"
    older="$(git -C "$where" rev-parse HEAD~2)"
    for n in 1 2 3 4 5 6 7 8 9; do
      : > "$TMPROOT/times"
      { time pg_open "$where"; } 2>> "$TMPROOT/times"
      { time pg_diff "$PG_DIR" "$older" "$newest" >/dev/null; } 2>> "$TMPROOT/times"
      { time pg_close "$PG_DIR"; } 2>> "$TMPROOT/times"
      { time git -C "$where" diff "$older" "$newest" >/dev/null; } 2>> "$TMPROOT/times"
      printf 'TIME %s open, diff, close, plain diff: %s load %s\n' "${where##*/}" "$(tr '\n' ' ' < "$TMPROOT/times")" "$(uptime | sed 's/.*averages*: //')"
    done
  done
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
