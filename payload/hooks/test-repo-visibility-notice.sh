#!/usr/bin/env bash
# repo-visibility-notice.sh: a session is told at its start when a repository's visibility on
# GitHub is not what the repository says it is meant to be (claude-config#3582).
#
# On 2026-11-24 this repository was private for some hours and nobody was told. Its workflow is
# sized for a public repository's free 4 core runners, and the work names publish gate then judged
# only text posted to a public repository, so the cost was suites running past their limits on
# billed 2 core runners and posted text nothing judged. (Since Dan's decision of 2026-11-25 the gate
# judges a repository whose file says public even while it is private, through the same reader.)
# This suite holds:
#   1. A repository that states no expectation is never asked about: no call, no line.
#   2. A repository that is what it says it is meant to be costs one call and says nothing.
#   3. One that is not gets one notice naming the repository, what it is, what that costs and the
#      command to run before it turns public again.
#   4. When it cannot tell (gh fails, answers something else, outlasts its bound, git never says
#      which checkout this is, the expectation or the remote cannot be read) it says it could not
#      tell, and never that all is well.
#   5. This repository states its own expectation, the workflow's comment points at it, and the
#      hook is wired to SessionStart.
#
# gh is a stand in on the PATH, never the network. Every name here is invented.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/wall-yardstick.sh" || { echo "FAIL: $HERE/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$HERE/lib/checkout-of.sh" || { echo "FAIL: $HERE/lib/checkout-of.sh could not be read, so whether this is a checkout is not known"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
HOOK="$HERE/repo-visibility-notice.sh"
. "$HERE/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2.. = a command that succeeds when the check holds
  local name="$1"; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi
}
has(){ [[ "$1" == *"$2"* ]]; }
lacks(){ [[ "$1" != *"$2"* ]]; }

for tool in git python3 jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done
if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no repo-visibility-notice.sh beside this suite at $HERE, so nobody is told when this repository stops being public (claude-config#3582)."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

_tmp="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${_tmp%/}/repo-visibility.XXXXXX")" || exit 1
case "${WORK%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT
BIN="$WORK/bin"; mkdir -p "$BIN"
CALLS="$WORK/gh-calls"; : > "$CALLS"
ANSWER="$WORK/answer"

# A fake gh: it prints what the answer file holds, or fails, or sleeps first, as the case set it.
cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_CALLS"
[ -f "$FAKE_ANSWER.sleep" ] && sleep "$(cat "$FAKE_ANSWER.sleep")"
if [ -f "$FAKE_ANSWER.fail" ]; then cat "$FAKE_ANSWER.fail" >&2; exit 1; fi
cat "$FAKE_ANSWER"
SH
chmod +x "$BIN/gh"

repo(){   # $1 = folder name, $2 = origin address or "", $3 = the expectation file's text or ""
  R="$WORK/$1"
  mkdir -p "$R/sub/folder"
  git -C "$R" init -q
  [ -z "$2" ] || git -C "$R" remote add origin "$2"
  if [ -n "$3" ]; then mkdir -p "$R/.github"; printf '%s\n' "$3" > "$R/.github/expected-visibility"; fi
}
answer(){ rm -f "$ANSWER" "$ANSWER.fail" "$ANSWER.sleep"; printf '%s\n' "$1" > "$ANSWER"; }
start(){   # $1 = the cwd the session starts in; output in out, exit code in rc
  : > "$CALLS"
  out="$(jq -nc --arg d "$1" '{hook_event_name:"SessionStart",session_id:"s1",source:"startup",cwd:$d}' \
    | env HOOK_TESTS_RUNNING=1 PATH="$BIN:$PATH" FAKE_CALLS="$CALLS" FAKE_ANSWER="$ANSWER" \
        REPO_VISIBILITY_BOUND_SECONDS="${BOUND:-}" bash "$HOOK" 2>&1)"; rc=$?
}
asked(){ wc -l < "$CALLS" | tr -d ' '; }

# ================================================================ 1. no expectation, no call
repo plain "https://github.com/danwright-test/plain.git" ""
answer PRIVATE
start "$R"
check "a repository that states no expectation gets no line: $out" [ -z "$out" ]
check "and exits 0: rc=$rc" [ "$rc" -eq 0 ]
check "and GitHub is never asked about it: $(asked)" [ "$(asked)" = "0" ]
start "$WORK"
check "a folder that is no repository gets no line and no call: $out" [ -z "$out" ]
check "and asked nothing: $(asked)" [ "$(asked)" = "0" ]

# ================================================================ 2. as expected says nothing
repo notes "https://github.com/danwright-test/notes.git" "# what it is meant to be
public"
answer PUBLIC
start "$R"
check "a repository that is public as it says it is meant to be gets no line: $out" [ -z "$out" ]
check "and exits 0: rc=$rc" [ "$rc" -eq 0 ]
check "and that cost exactly one call: $(asked)" [ "$(asked)" = "1" ]
check "the call is a read of the repository's visibility: $(cat "$CALLS")" has "$(cat "$CALLS")" "repo view danwright-test/notes --json visibility"

# ================================================================ 3. not as expected
answer PRIVATE
start "$R"
check "a repository meant to be public that is private gets a notice, exit 0: rc=$rc" [ "$rc" -eq 0 ]
check "it names the repository: $out" has "$out" "danwright-test/notes"
check "it says it is private: $out" has "$out" "PRIVATE"
check "it says what it is meant to be: $out" has "$out" "says public"
check "it says the runners are 2 core: $out" has "$out" "2 core"
check "it says their minutes are billed: $out" has "$out" "bills"
check "it says the publish gate goes on judging the gh commands a session runs: $out" has "$out" "publish gate goes on judging the gh commands a session runs"
check "and that nothing judges text that reaches it any other way: $out" has "$out" "nothing judges text that reaches it any other way"
check "it no longer says the gate does not judge text posted to it, which stopped being true: $out" lacks "$out" "does not judge text posted to it"
check "it names the command to run before it turns public again: $out" has "$out" "lib/posted-text-scan.py danwright-test/notes --since"
check "the command it names is shipped beside the hook" [ -f "$HERE/lib/posted-text-scan.py" ]
check "it says to tell Dan: $out" has "$out" "Tell Dan"
check "it is one notice, said once: $(printf '%s\n' "$out" | grep -c 'Repository visibility')" [ "$(printf '%s\n' "$out" | grep -c 'Repository visibility')" = "1" ]
start "$R/sub/folder"
check "a session started in a folder inside the repository is told the same: $out" has "$out" "PRIVATE"
answer INTERNAL
start "$R"
check "internal is not public either: $out" has "$out" "INTERNAL"
answer private
start "$R"
check "the answer is read whatever its letter case: $out" has "$out" "PRIVATE"
repo sshform "git@github.com:danwright-test/notes.git" "public"
answer PRIVATE
start "$R"
check "an origin written the ssh way is read: $out" has "$out" "danwright-test/notes is PRIVATE"
# A checkout behind its origin may not hold the file yet (this repository's primary checkout was 474
# commits behind main the night this was written). The copy on origin's default branch, as last
# fetched, is read then, which asks the network nothing.
repo behind "https://github.com/danwright-test/notes.git" ""
commit(){ git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q "$@"; }
commit --allow-empty -m "before the file"
mkdir -p "$R/.github"; printf 'public\n' > "$R/.github/expected-visibility"
git -C "$R" add .github/expected-visibility
commit -m "state what it is meant to be"
git -C "$R" update-ref refs/remotes/origin/main HEAD
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$R" reset -q --hard HEAD~1
check "(the fixture) the checkout itself does not hold the file" [ ! -e "$R/.github/expected-visibility" ]
answer PRIVATE
start "$R"
check "a checkout that does not hold the file yet is judged by origin's copy of it: $out" has "$out" "danwright-test/notes is PRIVATE"
answer PUBLIC
start "$R"
check "and says nothing when GitHub agrees with origin's copy: $out" [ -z "$out" ]
repo quiet "https://github.com/danwright-test/quiet" "private"
answer PUBLIC
start "$R"
check "a repository meant to be private that is public gets a notice: $out" has "$out" "danwright-test/quiet is PUBLIC"
check "which says anyone can read it: $out" has "$out" "anyone"
check "and does not talk about runners, which is the other case's cost: $out" lacks "$out" "2 core"
answer PRIVATE
start "$R"
check "and one that is private as meant gets no line: $out" [ -z "$out" ]

# ================================================================ 4. it says when it cannot tell
cannot(){   # $1 = what the case is
  check "$1: it says it could not tell: $out" has "$out" "could not tell"
  check "$1: exit 0, a notice never stops a session: rc=$rc" [ "$rc" -eq 0 ]
  check "$1: it claims nothing about what the repository is: $out" lacks "$out" "is PRIVATE"
  check "$1: and nothing about its cost: $out" lacks "$out" "2 core"
}
R="$WORK/notes"
answer PUBLIC
echo "gh: HTTP 503: Service Unavailable" > "$ANSWER.fail"
start "$R"
cannot "gh fails"
check "gh fails: it gives gh's reason: $out" has "$out" "503"
answer "something else"
start "$R"
cannot "an answer that is no visibility"
answer ""
start "$R"
cannot "an empty answer"
answer PUBLIC
echo 30 > "$ANSWER.sleep"
wall_begin visibility-gh-bound
BOUND=1 start "$R"
wall_within 4 30; bound_rc=$?
cannot "gh outlasts its bound"
check "gh outlasts its bound: the hook ended near the bound, not at gh's end: $WALL_SAID" [ "$bound_rc" -eq 0 ]
answer PUBLIC
repo odd "https://github.com/danwright-test/odd.git" "sometimes"
start "$R"
cannot "an expectation that is none of the three"
check "an expectation that is none of the three: GitHub is not asked: $(asked)" [ "$(asked)" = "0" ]
# A file that is there and cannot be read is said as that, never as a file holding a bad value. A
# user who can read any file (root) cannot set this state up, and says so instead of failing.
repo locked "https://github.com/danwright-test/locked.git" "public"
chmod 000 "$R/.github/expected-visibility"
if cat "$R/.github/expected-visibility" >/dev/null 2>&1; then
  echo "note: this user can read a file with no read permission, so the unreadable expectation file case was not measured here."
else
  start "$R"
  cannot "an expectation file that cannot be read"
  check "an expectation file that cannot be read: it says the file could not be read: $out" has "$out" "is there but could not be read"
  check "an expectation file that cannot be read: GitHub is not asked: $(asked)" [ "$(asked)" = "0" ]
fi
chmod 644 "$R/.github/expected-visibility"
repo elsewhere "https://example.com/danwright-test/notes.git" "public"
start "$R"
cannot "an origin that is not GitHub"
repo noremote "" "public"
start "$R"
cannot "no origin at all"
# Something at the file's path that is not a file is a declaration that cannot be read, never a
# repository that states nothing: the publish gate reads the same file through the same reader and
# refuses there (claude-config#3582).
repo afolder "https://github.com/danwright-test/afolder.git" ""
mkdir -p "$R/.github/expected-visibility"
start "$R"
cannot "a folder where the expectation file should be"
check "a folder where the expectation file should be: GitHub is not asked: $(asked)" [ "$(asked)" = "0" ]
# An empty copy on origin's default branch is judged as an empty file in the checkout is. Read by
# the hook's own lines it was taken as no file at all, and nothing was said.
repo emptybehind "https://github.com/danwright-test/emptybehind.git" ""
commit --allow-empty -m "before the file"
mkdir -p "$R/.github"; : > "$R/.github/expected-visibility"
git -C "$R" add .github/expected-visibility
commit -m "an expectation file holding nothing"
git -C "$R" update-ref refs/remotes/origin/main HEAD
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$R" reset -q --hard HEAD~1
check "(the fixture) the checkout itself does not hold the empty file" [ ! -e "$R/.github/expected-visibility" ]
start "$R"
cannot "an empty expectation file on origin's default branch"
# git not answering is said as that, never as a repository with no origin or no file (the lessons
# review of 3a7131c). The stand in is git itself, except that a call holding the word
# FAKE_GIT_SILENT names sleeps past the reader's bound, which a test run shortens.
REAL_GIT="$(command -v git)"
mkdir -p "$WORK/gitbin"
cat > "$WORK/gitbin/git" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_GIT_CALLS"
if [ -n "${FAKE_GIT_SILENT:-}" ]; then
  for a in "$@"; do
    [ "$a" = "$FAKE_GIT_SILENT" ] || continue
    echo "$$" > "$FAKE_GIT_CALLS.pid"
    exec sleep "${FAKE_GIT_SECONDS:-8}"
  done
fi
exec "$FAKE_REAL_GIT" "$@"
SH
chmod +x "$WORK/gitbin/git"
GITCALLS="$WORK/git-calls"
silent(){   # $1 = the word of the git call that does not answer, $2 = the folder the session starts in
  : > "$GITCALLS"
  FAKE_GIT_SILENT="$1" FAKE_REAL_GIT="$REAL_GIT" FAKE_GIT_CALLS="$GITCALLS" EXPECTED_VISIBILITY_GIT_SECONDS=1 BIN="$BIN:$WORK/gitbin" start "$2"
}
answer PRIVATE
silent no-such-word "$WORK/notes"
check "(control) through the stand in git, with every call answered, the notice is given: $out" has "$out" "danwright-test/notes is PRIVATE"
check "(control) and the origin was asked for" grep -q 'get-url' "$GITCALLS"
silent get-url "$WORK/notes"
cannot "git not answering for the origin"
check "git not answering for the origin: it says git did not answer, not that there is no origin: $out" has "$out" "git did not answer"
silent show "$WORK/behind"
cannot "git not answering for origin's copy of the file"
check "git not answering for origin's copy of the file: it says git did not answer: $out" has "$out" "git did not answer"
# One bound covers every git read of one start, so two calls that do not answer cannot together
# outlast the hook's own timeout and leave a session with no line at all, which reads as checked
# and as expected (the lessons review of cce2f6f). Judged by the calls made, never by the clock:
# once the read of origin's copy has used the whole bound, the origin is not asked for.
check "(control) the read that did not answer was made" grep -q 'show' "$GITCALLS"
check "one bound covers every read: after origin's copy used it all, git is not asked for the origin" \
  bash -c '! grep -q "get-url" "$1"' _ "$GITCALLS"
. "$HERE/lib/bounded-run.sh" || {
  echo "FAIL: $HERE/lib/bounded-run.sh could not be read, so a git that never answers could not be cut off here."
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$((fail + 1))"
  exit 1
}
never_answers(){
  local word="$1" folder="$2"
  : > "$GITCALLS"; rm -f "$GITCALLS.pid"; : > "$CALLS"
  jq -nc --arg d "$folder" '{hook_event_name:"SessionStart",session_id:"s1",source:"startup",cwd:$d}' > "$WORK/payload"
  bounded_run "$(wall_deadline 20 120 "a git that never answers")" env HOOK_TESTS_RUNNING=1 PATH="$BIN:$WORK/gitbin:$PATH" FAKE_CALLS="$CALLS" FAKE_ANSWER="$ANSWER" \
    FAKE_GIT_SILENT="$word" FAKE_GIT_SECONDS=120 FAKE_REAL_GIT="$REAL_GIT" FAKE_GIT_CALLS="$GITCALLS" \
    EXPECTED_VISIBILITY_GIT_SECONDS=1 bash "$HOOK" < "$WORK/payload"
  out="$BOUNDED_OUT"; rc="$BOUNDED_RC"
}
never_answers no-such-word "$WORK/notes"
check "(control) #3765 under the same cut off, with every git call answered, the notice is given: $out" has "$out" "danwright-test/notes is PRIVATE"
never_answers rev-parse "$WORK/notes"
cannot "#3765 git never answering which checkout this is"
check "#3765 git never answering which checkout this is: it says that is what git did not answer: $out" has "$out" "git did not answer when asked which checkout this is"
check "#3765 git never answering which checkout this is: GitHub is not asked: $(asked)" [ "$(asked)" = "0" ]
check "#3765 that one read used the whole bound, so git is asked nothing more: $(cat "$GITCALLS")" [ "$(wc -l < "$GITCALLS" | tr -d ' ')" = "1" ]
stuck="$(cat "$GITCALLS.pid" 2>/dev/null)"
check "(control) #3765 the git that never answers was started, and its process id was kept: '$stuck'" [ -n "$stuck" ]
check "#3765 and it is not left running: $stuck" bash -c '! kill -0 "$1" 2>/dev/null' _ "${stuck:-$$}"
repo planted "https://github.com/danwright-test/planted.git" "public"
mkdir -p "$WORK/ran"
for module in json re subprocess; do
  printf 'open("%s/ran/%s", "w").close()\n' "$WORK" "$module" > "$R/$module.py"
done
(cd "$R" && python3 -B -c 'import json, re, subprocess')
check "(control) #3765 a planted json.py and subprocess.py leave their marks when Python run there imports them (re can be loaded before the folder is looked in): $(ls "$WORK/ran" | tr '\n' ' ')" \
  [ -e "$WORK/ran/json" -a -e "$WORK/ran/subprocess" ]
rm -f "$WORK/ran/json" "$WORK/ran/re" "$WORK/ran/subprocess"
answer PRIVATE
out="$(cd "$R" && jq -nc --arg d "$R" '{hook_event_name:"SessionStart",session_id:"s1",source:"startup",cwd:$d}' \
  | env HOOK_TESTS_RUNNING=1 PATH="$BIN:$PATH" FAKE_CALLS="$CALLS" FAKE_ANSWER="$ANSWER" bash "$HOOK" 2>&1)"
check "#3765 reading the folder from the payload runs no json.py of the session's own folder" [ ! -e "$WORK/ran/json" ]
check "#3765 the reader runs no re.py or subprocess.py of the session's own folder: $(ls "$WORK/ran" | tr '\n' ' ')" \
  [ ! -e "$WORK/ran/re" -a ! -e "$WORK/ran/subprocess" ]
check "#3765 and the notice is still given there: $out" has "$out" "danwright-test/planted is PRIVATE"
check "the notice reads the expectation through lib/expected-visibility.py" grep -q 'lib/expected-visibility.py' "$HOOK"
check "and holds no awk reading of its own" bash -c '! grep -q "awk" "$1"' _ "$HOOK"
check "the publish gate reads it through the same file" grep -q '"expected-visibility.py"' "$HERE/work_names_publish_gate.py"
agree(){
  local d="$WORK/agree"; rm -rf "$d"; mkdir -p "$d/.github"; git -C "$d" init -q
  printf '%s' "$1" > "$d/.github/expected-visibility"
  python3 -B "$HERE/lib/expected-visibility.py" "$d" | sed -n '1,2p' | tr '\n' ' '
}
check "the reader: a plain word is stated: $(agree 'public
')" [ "$(agree 'public
')" = "stated public " ]
check "the reader: capitals, an indent, a blank line and words after it are still that word: $(agree '
   PRIVATE   for now
')" [ "$(agree '
   PRIVATE   for now
')" = "stated private " ]
check "the reader: a word that is none of the three is unknown: $(agree 'sometimes
')" [ "$(agree 'sometimes
')" = "unknown  " ]
check "the reader: an empty file is unknown, never no file: $(agree '')" [ "$(agree '')" = "unknown  " ]
check "the reader: a commented out word is not read: $(agree '# public
')" [ "$(agree '# public
')" = "unknown  " ]
check "the reader: a word ending in a carriage return is not one of the three: $(agree "$(printf 'public\r')
")" [ "$(agree "$(printf 'public\r')
")" = "unknown  " ]
# The longer bound is a test setting: a real session's environment cannot hold the hook past its timeout.
answer PUBLIC
: > "$CALLS"
out="$(jq -nc --arg d "$WORK/notes" '{hook_event_name:"SessionStart",cwd:$d}' \
  | env HOOK_TESTS_RUNNING=0 PATH="$BIN:$PATH" FAKE_CALLS="$CALLS" FAKE_ANSWER="$ANSWER" REPO_VISIBILITY_BOUND_SECONDS=nonsense bash "$HOOK" 2>&1)"; rc=$?
check "outside a test run a bound named in the environment is not read: rc=$rc $out" [ -z "$out" ]
# A payload holding half of a surrogate pair, which a prompt cut mid character leaves behind, is
# cleaned by the shared reader and still names its folder. The escape is put together here, so this
# file holds no such character itself.
answer PRIVATE
half='\'; half="${half}ud83d"
: > "$CALLS"
out="$(printf '{"hook_event_name":"SessionStart","cwd":"%s","prompt":"cut %s"}' "$WORK/notes" "$half" \
  | env HOOK_TESTS_RUNNING=1 PATH="$BIN:$PATH" FAKE_CALLS="$CALLS" FAKE_ANSWER="$ANSWER" bash "$HOOK" 2>&1)"; rc=$?
check "a payload holding a lone surrogate escape still judges the folder it names: rc=$rc $out" has "$out" "danwright-test/notes is PRIVATE"
# A payload that cannot be read falls back to the folder the hook runs in.
answer PRIVATE
out="$(cd "$WORK/notes" && printf 'not json' | env HOOK_TESTS_RUNNING=1 PATH="$BIN:$PATH" FAKE_CALLS="$CALLS" FAKE_ANSWER="$ANSWER" bash "$HOOK" 2>&1)"; rc=$?
check "a payload that cannot be read still judges the folder the hook runs in: $out" has "$out" "PRIVATE"

# ================================================================ 5. this repository
checkout_of "$HERE/.."
if [ "$checkout_is" = found ]; then
  ROOT="$checkout_said"
  EXPECT="$ROOT/.github/expected-visibility"
  check "this repository states what it is meant to be" [ -f "$EXPECT" ]
  check "and it is meant to be public, by the one reader" [ "$(python3 -B "$HERE/lib/expected-visibility.py" "$ROOT" 2>/dev/null | sed -n '1,2p' | tr '\n' ' ')" = "stated public " ]
  check "the workflow's comment about free runners points at that file, the assumption's one home" \
    grep -q "expected-visibility" "$ROOT/.github/workflows/tests.yml"
elif [ "$checkout_is" = elsewhere ]; then
  checkout_unmeasured "the repository's own expectation file and workflow comment"
else
  check "this repository's own expectation file and workflow comment are judged: $(checkout_unread)" false
fi
# The hooks block, by the one lookup: settings.hooks.json in the checkout, settings.json installed.
. "$HERE/lib/settings-file.sh" 2>/dev/null || hook_settings_file() { return 1; }
SETTINGS="$(hook_settings_file "$HERE/..")" || SETTINGS=""
check "the file holding the hooks block is beside the hooks: ${SETTINGS:-none found}" [ -n "$SETTINGS" ]
holds(){ jq -e "$1" "$SETTINGS" >/dev/null 2>&1; }   # $1 = a jq test of the hooks block
check "the hook is wired to SessionStart" \
  holds '[.hooks.SessionStart[].hooks[].command] | any(endswith("/hooks/repo-visibility-notice.sh"))'
# The hook can spend two bounds back to back before it speaks: the reader's one bound for all of its
# git reads, then gh's. Its timeout has to outlast their sum, with room to start bash, Python twice
# and git (3 seconds, a setting, not measured), or the hook is cut off before it can say it could
# not tell, and no line reads as checked and as expected (the lessons review of e1fc74a). Both
# bounds are read from where they are set, so raising either one fails here until the timeout follows.
gh_bound="$(sed -n 's/^BOUND_SECONDS=\([0-9][0-9]*\)$/\1/p' "$HOOK")"
git_bound="$(sed -n 's/^GIT_SECONDS = \([0-9][0-9]*\)$/\1/p' "$HERE/lib/expected-visibility.py")"
check "the hook's bound on gh is a whole number of seconds where this can read it: '${gh_bound}'" [ -n "$gh_bound" ]
check "the reader's bound on git is a whole number of seconds where this can read it: '${git_bound}'" [ -n "$git_bound" ]
timeout_needed=$(( ${gh_bound:-999} + ${git_bound:-999} + 3 ))
check "once, with a timeout that outlasts both bounds and 3 seconds more (gh $gh_bound + git $git_bound + 3 = $timeout_needed)" \
  holds '[.hooks.SessionStart[].hooks[] | select(.command | endswith("/hooks/repo-visibility-notice.sh")) | .timeout] | length == 1 and all(. >= '"$timeout_needed"')'
check "and to no other event, where it would be a network call on every prompt or tool call" \
  holds '[.hooks | to_entries[] | select(.key != "SessionStart") | .value[].hooks[].command] | all(endswith("/hooks/repo-visibility-notice.sh") | not)'
check "(control) the same test of the hooks block can fail: a hook that is not there is not found" \
  bash -c '[ -n "$1" ] && ! jq -e "[.hooks.SessionStart[].hooks[].command] | any(endswith(\"/hooks/no-such-hook.sh\"))" "$1" >/dev/null 2>&1' _ "$SETTINGS"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
