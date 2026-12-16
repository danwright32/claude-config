#!/usr/bin/env bash
# WHOLE-HOOK tests for sync-main-to-dev.sh: feeds it real PostToolUse(Bash) payloads with a fake gh
# on PATH and asserts what it CALLED (the GitHub merges API, or nothing) and what it SAID.
#
# The rule it carries (Denys, trypennie, 2026-10-01): after a merge to main, merge main into dev so
# staging matches production. So the cases that matter are the ones where it must NOT act (another
# repo, a PR into dev, a PR that has not merged yet, a mere mention of a merge) as much as the one
# where it must, and every way the sync can fail must be said rather than swallowed.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/sync-main-to-dev.sh"

pass=0
fail=0

# Two real repos with real remotes, because mt_pr_view refuses an answer that is not about the repo
# the remote names. The fake gh never reaches the network (L2): it answers pr view from a file the
# case writes, and records every api call so a case can assert the merge was or was not requested.
FIXTURE="$(mktemp -d)"
mkdir -p "$FIXTURE/tp" "$FIXTURE/other" "$FIXTURE/bin"
( cd "$FIXTURE/tp" && git init -q && git remote add origin "https://github.com/Studio-Partner/website.git" )
( cd "$FIXTURE/other" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
cat > "$FIXTURE/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    # A per repository record (pr-<owner>_<name>.json, the --repo or -R the call names) wins, so a
    # command merging into two repositories can be answered for each (claude-config#1082).
    repo="" prev=""
    for a in "$@"; do case "$prev" in --repo|-R) repo="$a" ;; esac; prev="$a"; done
    per="$(dirname "$FAKE_PR_JSON")/pr-$(printf '%s' "$repo" | tr '[:upper:]/' '[:lower:]_').json"
    if [ -n "$repo" ] && [ -f "$per" ]; then cat "$per"; else [ -f "$FAKE_PR_JSON" ] && cat "$FAKE_PR_JSON"; fi ;;
  api*)
    printf '%s\n' "$*" >> "$FAKE_API_LOG"
    case "${FAKE_MERGE_STATUS:-201}" in
      201) printf 'HTTP/2.0 201 Created\r\nContent-Type: application/json\r\n\r\n{"sha":"abc1234def"}\n' ;;
      204) printf 'HTTP/2.0 204 No Content\r\n\r\n' ;;
      409) printf 'HTTP/2.0 409 Conflict\r\n\r\n{"message":"Merge conflict"}\n'; exit 1 ;;
      500) printf 'HTTP/2.0 500 Internal Server Error\r\n\r\n{"message":"boom"}\n'; exit 1 ;;
    esac
    ;;
esac
SH
chmod +x "$FIXTURE/bin/gh"
export FAKE_PR_JSON="$FIXTURE/pr.json"
export FAKE_API_LOG="$FIXTURE/api.log"

# The list is each Mac's own ~/.claude/hooks/main-to-dev-repos.local.txt (claude-config#1568): it
# names work repositories, so it left the public payload. A fixture home holds it, in the format the
# tracked file had (comments, one owner/name a line), since the sync moved that file byte for byte.
export CLAUDE_HOME="$FIXTURE/home/.claude"
mkdir -p "$CLAUDE_HOME/hooks"
LIST="$CLAUDE_HOME/hooks/main-to-dev-repos.local.txt"
printf '# Repos where every merge to main is followed by merging main INTO dev.\n#\n# website: who asked and when.\nStudio-Partner/website\n' > "$LIST"

holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
check() {  # $1 = description, then a command that must succeed
  local desc="$1"; shift
  if "$@"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $desc"; fi
}

pr() {  # $1 = slug, $2 = state, $3 = base
  printf '{"number":7,"url":"https://github.com/%s/pull/7","state":"%s","baseRefName":"%s"}' "$1" "$2" "$3" > "$FAKE_PR_JSON"
}

OUT=""
fire() {  # $1 = repo dir, $2 = command, [$3 = env assignment]
  local payload
  rm -f "$FAKE_API_LOG"
  payload="$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$2" "$1")"
  OUT="$(printf '%s' "$payload" | ( cd "$1" && env "PATH=$FIXTURE/bin:$PATH" ${3:+"$3"} "$HOOK" ) 2>/dev/null)"
}
called_merge() { [ -f "$FAKE_API_LOG" ] && holds "$(cat "$FAKE_API_LOG")" "repos/Studio-Partner/website/merges"; }
no_call() { [ ! -s "$FAKE_API_LOG" ]; }
quiet() { [ -z "$OUT" ]; }

TP=Studio-Partner/website

# --- The one case it exists for: a PR in a listed repository merged into main ---
pr "$TP" MERGED main; FAKE_MERGE_STATUS=201; export FAKE_MERGE_STATUS
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "a listed merge to main requests the merges API" called_merge
check "it asks to merge main INTO dev, never the reverse" holds "$(cat "$FAKE_API_LOG" 2>/dev/null)" "base=dev"
check "with main as the head" holds "$(cat "$FAKE_API_LOG" 2>/dev/null)" "head=main"
check "and says it merged" holds "$OUT" "merged main into dev"
check "naming the commit it made" holds "$OUT" "abc1234"

# The same merge named with -R from a folder that is not that checkout at all, which is the shape a
# session outside any such checkout produces.
fire "$FIXTURE/other" "gh pr merge 7 -R Studio-Partner/website --squash"
check "a merge named with -R from another folder still syncs" called_merge
fire "$FIXTURE/other" "gh pr merge 7 -R studio-partner/WEBSITE --squash"
check "the slug is matched case insensitively" called_merge

# --- The outcomes it must say apart ---
FAKE_MERGE_STATUS=204
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "already level says so" holds "$OUT" "already"
FAKE_MERGE_STATUS=409
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "a conflict is named as a conflict" holds "$OUT" "CONFLICT"
check "and is not reported as merged" eval '! holds "$OUT" "merged main into dev"'
FAKE_MERGE_STATUS=500
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "any other failure is said, not swallowed" holds "$OUT" "FAILED"
check "with what GitHub answered" holds "$OUT" "500"
FAKE_MERGE_STATUS=201

# --- Where it must not act ---
pr "acme/widget" MERGED main
fire "$FIXTURE/other" "gh pr merge 7 --squash"
check "another repo makes no call" no_call
check "and says nothing" quiet

pr "$TP" MERGED dev
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "a listed PR into dev makes no call" no_call
check "and says nothing" quiet

pr "$TP" OPEN main
fire "$FIXTURE/tp" "gh pr merge 7 --squash --auto"
check "a PR that has not merged yet makes no call" no_call
check "but says dev still needs syncing once it lands" holds "$OUT" "not merged yet"

rm -f "$FAKE_PR_JSON"
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "an unreadable PR makes no call" no_call
check "and says the sync did not happen" holds "$OUT" "did NOT"

pr "$TP" MERGED main
fire "$FIXTURE/tp" 'echo "then gh pr merge 7"'
check "a mere mention of a merge makes no call" no_call
check "and says nothing" quiet
fire "$FIXTURE/tp" "gh pr view 7"
check "viewing a PR makes no call" no_call
fire "$FIXTURE/tp" "SKIP_MAIN_DEV_SYNC=1 gh pr merge 7"
check "the documented override makes no call" no_call

# --- Every merge in a command is acted on, not only the first (claude-config#1082) ---
# The merge gates refuse a command merging more than one pull request (#1072), so this hook sees two
# only under an override, and then it acted on the FIRST alone: a first merge in a repository that is
# not listed made it say nothing, and the second merge's repository was left with dev behind main.
printf '{"number":7,"url":"https://github.com/acme/widget/pull/7","state":"MERGED","baseRefName":"main"}' > "$FIXTURE/pr-acme_widget.json"
printf '{"number":8,"url":"https://github.com/%s/pull/8","state":"MERGED","baseRefName":"main"}' "$TP" > "$FIXTURE/pr-studio-partner_website.json"
fire "$FIXTURE/other" "SKIP_PR_REVIEW=1 gh pr merge 7 -R acme/widget --squash && gh pr merge 8 -R $TP --squash"
check "#1082 the second merge's listed repository is synced" called_merge
check "#1082 naming that pull request" holds "$OUT" "after PR #8"
# Two merges into the listed repository: each is acted on and each outcome is said.
printf '{"number":9,"url":"https://github.com/%s/pull/9","state":"MERGED","baseRefName":"main"}' "$TP" > "$FIXTURE/pr-studio-partner_website.json"
fire "$FIXTURE/other" "SKIP_PR_REVIEW=1 gh pr merge 8 -R $TP --squash; gh pr merge 9 -R acme/widget --squash"
check "#1082 a listed first merge is still synced when a second follows" called_merge
check "#1082 and the unlisted second merge asks for nothing" eval '[ "$(grep -c merges "$FAKE_API_LOG")" = 1 ]'
rm -f "$FIXTURE/pr-acme_widget.json" "$FIXTURE/pr-studio-partner_website.json"

# --- A merge behind a cd nothing can read is in no repository this can name (claude-config#5151) ---
# It was read as a merge in the session's folder, so from a listed checkout main was merged into
# dev there, whichever repository the merge had run in.
pr "$TP" MERGED main
fire "$FIXTURE/tp" 'cd "$GONE_5151" && gh pr merge 7 --squash'
check "#5151 a merge behind a cd to a variable syncs nothing in the session's repository" no_call
check "#5151 and says the sync did not run" holds "$OUT" "was NOT merged into dev"
check "#5151 saying why" holds "$OUT" "behind a cd that could not be read"
fire "$FIXTURE/tp" "cd $FIXTURE/no-such-folder && gh pr merge 7 -R $TP --squash"
check "#5151 control: a merge naming its listed repository behind a cd to a folder that is not there is still synced" called_merge
fire "$FIXTURE/other" "cd $FIXTURE/tp && gh pr merge 7 --squash"
check "#5151 control: a merge behind a cd that can be read is synced where it ran" called_merge

# --- The list is this Mac's own file (claude-config#1568) ---
# Control: the cases above synced because the repository is on this Mac's list, not for any other
# reason. Taken off it, the same merge asks for nothing.
pr "$TP" MERGED main
printf 'acme/other\n' > "$LIST"
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "a repository this Mac's list does not name is not synced" no_call
check "and nothing is said about it" quiet
# An empty list is the deliberate way to sync nothing on a Mac, and says nothing.
: > "$LIST"
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "an empty list syncs nothing" no_call
check "and says nothing" quiet
# A missing list is not the same fact as an empty one (L11): a merge into main says where the list
# belongs, so a Mac that never got it is told on the first merge rather than skipping silently.
rm -f "$LIST"
fire "$FIXTURE/tp" "gh pr merge 7 --squash"
check "with no list, a merge makes no call" no_call
check "and says this Mac has no list, naming where it goes: $OUT" holds "$OUT" "$LIST"
check "and how to sync nothing on purpose" holds "$OUT" "empty"
fire "$FIXTURE/tp" "gh pr view 7"
check "with no list, a command that merges nothing says nothing" quiet
# The old tracked name beside the hook is never read: only the per Mac file counts.
mkdir -p "$FIXTURE/hooks-copy/lib"
cp "$HOOK" "$FIXTURE/hooks-copy/"
cp "$DIR"/lib/*.sh "$FIXTURE/hooks-copy/lib/" 2>/dev/null
printf '%s\n' "$TP" > "$FIXTURE/hooks-copy/main-to-dev-repos.txt"
pr "$TP" MERGED main
payload="$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "gh pr merge 7 --squash" "$FIXTURE/tp")"
rm -f "$FAKE_API_LOG"
OUT="$(printf '%s' "$payload" | ( cd "$FIXTURE/tp" && env "PATH=$FIXTURE/bin:$PATH" "$FIXTURE/hooks-copy/sync-main-to-dev.sh" ) 2>/dev/null)"
check "a list under the old tracked name beside the hook is not read" no_call

# --- What it says is one valid JSON object whatever the text holds (claude-config#1906) ---
# Without jq it used to build the object by hand, escaping only backslashes, quotes and newlines,
# so a tab in the text (here, in the path of the missing list) made it invalid, and invalid output
# is a hook failure the person never reads. A PATH holding every tool but jq is built for it.
NOJQ="$FIXTURE/nojq"; mkdir -p "$NOJQ"
IFS=: read -r -a path_dirs <<< "$PATH"
for d in "${path_dirs[@]}"; do
  for f in "$d"/*; do
    n="${f##*/}"
    [ "$n" = jq ] && continue
    [ -x "$f" ] && [ ! -e "$NOJQ/$n" ] && ln -s "$f" "$NOJQ/$n"
  done
done
. "$DIR/lib/hook-notice.sh"
odd_home="$FIXTURE/home with	a tab/.claude"
for arm in "$PATH" "$NOJQ"; do
  name="with jq"; [ "$arm" = "$NOJQ" ] && name="without jq"
  rm -f "$FAKE_API_LOG"
  OUT="$(printf '%s' "$payload" | ( cd "$FIXTURE/tp" && env "PATH=$FIXTURE/bin:$arm" "CLAUDE_HOME=$odd_home" "$HOOK" ) 2>/dev/null)"
  check "#1906 $name, a missing list whose path holds a tab is said as one valid systemMessage" \
    test -z "$(hook_notice_verdict "$OUT" 'no list of repositories.*home with\ta tab')"
  ctx="$(printf '%s' "$OUT" | python3 -c 'import json, sys
try: h = json.load(sys.stdin)["hookSpecificOutput"]; print(h["hookEventName"], "no list of repositories" in h["additionalContext"])
except Exception as e: print("broken", e)')"
  check "#1906 $name, and handed to the session as PostToolUse context" test "$ctx" = "PostToolUse True"
done

rm -rf "$FIXTURE"
echo
echo "passed: $pass   failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
