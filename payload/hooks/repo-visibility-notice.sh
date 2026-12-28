#!/usr/bin/env bash
#
# repo-visibility-notice.sh
# Claude Code SessionStart hook (every source: startup, resume, /clear, compaction).
#
# Says, once at a session's start, when the repository the session is in is not as visible on
# GitHub as the repository itself says it is meant to be (claude-config#3582).
#
# WHY. On 2026-11-24 the config repository was private for some hours and nobody was told. Two
# things rest on its being public, and neither says so when it stops:
#   * .github/workflows/tests.yml is sized for a public repository's runners, which are 4 cores and
#     free. A private repository gets 2 core runners and is billed for their minutes, so suites
#     sized for 4 cores ran past their limits that afternoon and the account's minutes ran out.
#   * The work names publish gate (work_names_publish_gate.py) judged text posted to a PUBLIC
#     repository and let a private one through unread, so text posted meanwhile was judged by
#     nothing, and was public, unjudged, the moment the repository turned public again. Since Dan's
#     decision of 2026-11-25 the gate judges a repository whose file says public even while it is
#     private, reading the file through the same reader as this hook. That covers the gh commands a
#     session runs; text that reaches the repository any other way is still judged by nothing.
#
# THE EXPECTATION HAS ONE HOME: the file .github/expected-visibility at the repository's root, whose
# first line that is not a comment is public, private or internal. A checkout that does not hold it
# yet, being behind its origin, is judged by the copy on origin's default branch as last fetched. A
# repository with no such file in either place is never asked about, so this costs every other
# project no call and no line. The file has one reader too, lib/expected-visibility.py, which the
# publish gate reads it through as well.
#
# WHAT IT SAYS. Nothing when GitHub agrees with the file (an alert posts only when there is
# something to look into). One notice when it does not, naming the repository, what it is, what
# that costs, and for a repository meant to be public the command to run before it turns public
# again (lib/posted-text-scan.py). And one line when it COULD NOT TELL (gh failed, answered
# something that is no visibility, or outlasted its bound; the file or the origin could not be
# read), because silence here means checked and as expected, never unchecked (L98, L11).
#
# REPO_VISIBILITY_BOUND_SECONDS replaces the bound, for the suite, and is read only under
# HOOK_TESTS_RUNNING=1, so nothing in a real session's environment can hold the hook past its
# timeout.
#
# stdout on exit 0 is added to the session's context. It never blocks: every path exits 0.

BOUND_SECONDS=4
NAME="Repository visibility"

input="$(cat 2>/dev/null || true)"
# Its own folder by parameter expansion, set once and plainly, so every gate that reads this script
# can work out the library it sources. The same folder written in full is only for the notice.
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_SHOWN="$(cd "$HOOK_DIR" 2>/dev/null && pwd)" || HOOK_SHOWN="$HOOK_DIR"
# A lone surrogate escape cleaned, where the library is, as every hook takes its payload
# (claude-config#1944); without the library the payload is read as it came.
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

cwd="$(printf '%s' "$input" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    print(d.get("cwd") or "" if isinstance(d, dict) else "")
except Exception:
    print("")
' 2>/dev/null)"
cwd="${cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}"

cannot_tell() {
  printf '[%s] could not tell whether %s: %s. Nothing was checked, so this is not a statement that it is.\n' "$NAME" "$1" "$2"
  exit 0
}

as_meant="this repository is as visible as it is meant to be"
read_out="$(python3 -B -c '
import runpy, sys
sys.stdout.reconfigure(errors="replace")
co = runpy.run_path(sys.argv[1])["checkout"](sys.argv[2])
if co is None:
    print("norepo")
else:
    state = "unplaced" if co.top is None else co.state
    print("\n".join((state, co.value or "", co.origin_state, co.slug or "")))
' "$HOOK_DIR/lib/expected-visibility.py" "$cwd" 2>/dev/null)" \
  || cannot_tell "$as_meant" "its reader, lib/expected-visibility.py beside this hook, is missing or failed"
{ IFS= read -r state; IFS= read -r expected; IFS= read -r origin_state; IFS= read -r slug; } <<EOF
$read_out
EOF
case "$state" in
  none|norepo) exit 0 ;;
  stated) ;;
  unplaced) cannot_tell "$as_meant" "git did not answer when asked which checkout this is" ;;
  unreadable) cannot_tell "$as_meant" "its .github/expected-visibility is there but could not be read" ;;
  unknown) cannot_tell "$as_meant" "the first line of its .github/expected-visibility that is not a comment is not public, private or internal" ;;
  silent) cannot_tell "$as_meant" "git did not answer when asked for its .github/expected-visibility" ;;
  *) cannot_tell "$as_meant" "its reader, lib/expected-visibility.py beside this hook, answered something this cannot read" ;;
esac
case "$expected" in
  public|private|internal) ;;
  *) cannot_tell "$as_meant" "its reader, lib/expected-visibility.py beside this hook, answered something this cannot read" ;;
esac
case "$origin_state" in
  ok) ;;
  none) cannot_tell "this repository is still $expected, as its .github/expected-visibility says" "it has no origin remote to ask GitHub about" ;;
  silent) cannot_tell "this repository is still $expected, as its .github/expected-visibility says" "git did not answer in time for its origin remote to be read" ;;
  *) cannot_tell "this repository is still $expected, as its .github/expected-visibility says" "its origin remote is not a GitHub repository address this can read" ;;
esac
[ -n "$slug" ] \
  || cannot_tell "this repository is still $expected, as its .github/expected-visibility says" "its origin remote is not a GitHub repository address this can read"

bound="$BOUND_SECONDS"
if [ "${HOOK_TESTS_RUNNING:-}" = "1" ] && [ -n "${REPO_VISIBILITY_BOUND_SECONDS:-}" ]; then
  bound="$REPO_VISIBILITY_BOUND_SECONDS"
fi
still="$slug is still $expected, as its .github/expected-visibility says"
# The stand in answers 125, the library's own code for having run nothing.
. "$HOOK_DIR/lib/bounded-run.sh" 2>/dev/null || bounded_run() {
  BOUNDED_RC=125; BOUNDED_OUT="lib/bounded-run.sh is missing beside this hook"; }
command -v gh >/dev/null 2>&1 || cannot_tell "$still" "gh is not on PATH"
bounded_run "$bound" gh repo view "$slug" --json visibility --jq .visibility
case "$BOUNDED_RC" in
  0) ;;
  124) cannot_tell "$still" "gh did not answer within $bound seconds" ;;
  *) cannot_tell "$still" "gh could not read it (exit $BOUNDED_RC): $(printf '%s' "$BOUNDED_OUT" | tr '\n' ' ' | cut -c1-200)" ;;
esac
actual="$(printf '%s' "$BOUNDED_OUT" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
case "$actual" in
  public|private|internal) ;;
  *) cannot_tell "$still" "gh answered with something that is not a visibility" ;;
esac

# As expected: nothing to look into, so nothing is said.
[ "$actual" != "$expected" ] || exit 0

shown="$(printf '%s' "$actual" | tr '[:lower:]' '[:upper:]')"
if [ "$expected" = "public" ]; then
  printf '[%s] %s is %s on GitHub, and its .github/expected-visibility says public. Tell Dan now, before anything else. While it is not public: GitHub Actions gives it 2 core runners and bills their minutes, where a public repository gets 4 cores free, so suites sized for 4 cores run past their limits and the account'"'"'s minutes run down; and the work names publish gate goes on judging the gh commands a session runs, because of that file, but nothing judges text that reaches it any other way (the website, a program that is not gh, a session started before the gate read that file), and a work name posted that way is public the moment it turns public again. Before it does, run `python3 %s/lib/posted-text-scan.py %s --since <when it stopped being public, as an ISO time with its zone>` and act on what it reports (claude-config#3582).\n' \
    "$NAME" "$slug" "$shown" "$HOOK_SHOWN" "$slug"
elif [ "$actual" = "public" ]; then
  printf '[%s] %s is PUBLIC on GitHub, and its .github/expected-visibility says %s. Tell Dan now, before anything else: every file, commit, issue and comment in it can be read by anyone (claude-config#3582).\n' \
    "$NAME" "$slug" "$expected"
else
  printf '[%s] %s is %s on GitHub, and its .github/expected-visibility says %s. Tell Dan: who can read it is not who it was meant for (claude-config#3582).\n' \
    "$NAME" "$slug" "$shown" "$expected"
fi
exit 0
