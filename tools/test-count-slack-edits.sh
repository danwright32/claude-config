#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm 300 || exit $?

TOOL="$HERE/count-slack-edits.py"
HOOK="$ROOT/payload/hooks/slack-message-gate.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n' > "$GIT_CONFIG_GLOBAL"

pass=0
fail=0
check() {
  if [ "$2" = ok ]; then
    pass=$((pass + 1))
    echo "ok: $1"
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}
is() {
  if [ "$3" = "$2" ]; then check "$1" ok; else check "$1" "wanted $2, got $3"; fi
}
says() {
  if grep -q -x -F -- "$2" "$WORK/out"; then check "$1" ok; else check "$1" "no line reads [$2] in: $(tr '\n' '|' < "$WORK/out" | cut -c1-900)"; fi
}
count() {
  python3 -I -B "$TOOL" "$@" > "$WORK/out" 2> "$WORK/err"
  RC=$?
}
row() {
  jq -c -n --arg at "$1" --arg mac "$2" --arg event "$3" --arg id "$4" --argjson more "$5" \
    '{at: $at, mac: $mac, session: "s1", agent: null, event: $event, id: $id, refuses: false} + $more'
}

A="$WORK/personal"
mkdir -p "$A"
printf 'xxxxxxxxxxxx' > "$A/edits-seen"
{
  row 2026-12-27T14:00:00Z mac-one began e1 '{}'
  row 2026-12-27T14:00:01Z mac-one edit e1 '{"repo": "harbor", "why": "listed", "outcome": "skill-not-loaded", "hold": true, "reasons": ["skill-not-loaded"], "skill": null}'
  row 2026-12-27T14:05:00Z mac-one began e2 '{}'
  row 2026-12-27T14:05:01Z mac-one edit e2 '{"repo": "harbor", "why": "sender", "outcome": "skill-loaded", "hold": false, "reasons": [], "skill": "tool"}'
  row 2026-12-27T14:06:00Z mac-one began e3 '{}'
  row 2026-12-27T14:06:01Z mac-one edit e3 '{"repo": "pier", "why": "sender", "outcome": "skill-loaded", "hold": false, "reasons": [], "skill": "read"}'
  row 2026-12-27T15:00:00Z mac-one began c1 '{}'
  row 2026-12-27T15:00:02Z mac-one commit c1 '{"repo": "harbor", "outcome": "judged", "hold": true, "reasons": ["fails-checker", "words-changed-no-listed-file"], "messages": [{"key": "heartbeat-missed", "outcome": "fails-checker", "rules": ["first-line-bold", "link-missing"], "new": false, "waiting": false}, {"key": "queue-backlog", "outcome": "passes", "rules": [], "new": false, "waiting": true}, {"key": "disk-full", "outcome": "waiting-mark-added", "rules": [], "new": false, "waiting": false, "changed": false}]}'
  row 2026-12-27T15:10:00Z mac-one began c2 '{}'
  row 2026-12-27T15:10:01Z mac-one commit c2 '{"repo": "pier", "outcome": "nothing-to-check", "hold": false, "reasons": []}'
  row 2026-12-27T15:20:00Z mac-one began c3 '{}'
  row 2026-12-27T15:20:09Z mac-one commit c3 '{"repo": "harbor", "outcome": "print-failed", "detail": "exit-3", "hold": true, "reasons": ["print-failed"], "messages": []}'
  row 2026-12-27T15:21:00Z mac-one began e4 '{}'
  row 2026-12-27T15:21:01Z mac-one edit e4 '{"repo": "harbor", "why": "sender", "outcome": "transcript-unreadable", "hold": false, "reasons": [], "skill": null}'
  row 2026-12-27T15:22:00Z mac-one began e5 '{}'
  row 2026-12-27T15:22:01Z mac-one edit e5 '{"repo": "harbor", "outcome": "declaration-unreadable", "hold": false, "reasons": []}'
  row 2026-12-27T15:23:00Z mac-one began e6 '{}'
  row 2026-12-27T15:23:01Z mac-one edit e6 '{"repo": "pier", "why": "sender", "outcome": "skill-not-loaded", "hold": true, "reasons": ["skill-not-loaded"], "skill": null, "declaration": "unreadable"}'
  row 2026-12-27T15:24:00Z mac-one began c6 '{}'
  row 2026-12-27T15:24:01Z mac-one commit c6 '{"repo": "harbor", "outcome": "fence-failed", "detail": "fence-70", "hold": false, "reasons": []}'
  row 2026-12-27T15:25:00Z mac-one began c7 '{}'
  row 2026-12-27T15:25:01Z mac-one commit c7 '{"repo": "pier", "outcome": "no-message-changed", "hold": false, "reasons": [], "messages": [], "unread": 3}'
  row 2026-12-27T15:30:00Z mac-one began c4 '{}'
  row 2026-12-27T15:31:00Z mac-one began c5 '{}'
  row 2026-12-27T15:32:40Z mac-one guard c5 '{"outcome": "timed-out", "hold": false}'
  printf '{"at":"2026-12-27T15:40:00Z","mac":"mac-one","event":"guard","outcome":"crashed","hold":false}\n'
  printf 'not a record\n'
} > "$A/log.jsonl"

echo "one log is counted"
count "$A"
is "the tool ends with exit 0 on a log it read" 0 "$RC"
says "the log's folder is named" "Log: $A"
says "the Mac the records name is said" "  Macs: mac-one"
says "the period is given in Eastern time" "  Period: 27 Dec 2026, 9:00 AM ET to 27 Dec 2026, 10:40 AM ET"
says "the edits seen are the count kept beside the log" "  Edits seen: 12"
says "the edits judged are only those asked the question, split by why" "  Edits judged: 4 (listed 1, sender 3)"
says "the edits that would have been held are counted" "  Edits that would have been held: 2"
says "they are counted by reason" "    skill-not-loaded: 2"
says "the edits judged and not held are counted" "  Edits judged and not held: 2"
says "a loaded skill is split by how it was loaded" "    skill-loaded: 2 (tool 1, read 1)"
says "the edits that were not judged are said apart" "  Edits not judged: 2"
says "an edit whose transcript could not be read is one of them" "    transcript-unreadable: 1"
says "a row with no why is one of them, and is counted under no made up name" "    declaration-unreadable: 1"
if grep -q 'None' "$WORK/out"; then check "nothing is counted under None" "a line names None"; else check "nothing is counted under None" ok; fi
says "an edit judged where the declaration could not be read is said" "  Edits judged where the declaration could not be read: 1"
says "the commits seen are counted" "  Commits seen: 5"
says "the commits that would have been held are counted" "  Commits that would have been held: 2"
says "a commit held for two reasons is counted under each" "    words-changed-no-listed-file: 1"
says "a failed print is its own reason" "    print-failed: 1"
says "the commits judged and not held are counted by outcome" "  Commits judged and not held: 1"
says "a commit with nothing to judge is said apart" "  Commits with nothing to judge: 1"
says "and named by outcome" "    nothing-to-check: 1"
says "a commit that could not be judged is said apart" "  Commits not judged: 1"
says "a fence that failed is one of them" "    fence-failed: 1"
says "a commit whose changed files were not all read is counted" "  Commits with changed files left unread: 1"
says "the messages whose words changed are counted" "  Messages whose words changed: 2"
says "they are counted by outcome" "    fails-checker: 1"
says "a waiting mark added with the words unchanged is not one of them" "  Waiting marks added with the words unchanged: 1"
says "the rules failed are counted" "  Rules failed: first-line-bold 1, link-missing 1"
says "each repository is given what would have been held of what was judged" "  Repositories (would have been held of judged): harbor 3 of 4, pier 1 of 3"
says "the guard's own failures are counted, a run that never finished among them" "  Guard failures: crashed 1, timed-out 1, no-python 0, did not finish 1"
says "a line that is no record is counted" "  Lines not read: 1"
if grep -q -e heartbeat-missed -e queue-backlog "$WORK/out"; then check "the counts name no message" "a message key is printed"; else check "the counts name no message" ok; fi

echo "two logs are counted each and together"
B="$WORK/work"
mkdir -p "$B"
printf 'xxx' > "$B/edits-seen"
{
  row 2026-12-28T02:00:00Z mac-two began w1 '{}'
  row 2026-12-28T02:00:01Z mac-two edit w1 '{"repo": "quay", "why": "sender", "outcome": "skill-not-loaded", "hold": true, "reasons": ["skill-not-loaded"], "skill": null}'
} > "$B/log.jsonl"
count "$A" "$B"
is "the tool ends with exit 0 on two logs" 0 "$RC"
says "the second log is named" "Log: $B"
says "the second log's Mac is said" "  Macs: mac-two"
says "a time after midnight UTC is still the evening before in Eastern time" "  Period: 27 Dec 2026, 9:00 PM ET to 27 Dec 2026, 9:00 PM ET"
says "the logs are added up" "All 2 logs together"
says "the edits seen are added up" "  Edits seen: 15"
says "the edits that would have been held are added up" "  Edits that would have been held: 3"
is "one log alone prints no total" 0 "$(count "$A"; grep -c '^All ' "$WORK/out")"

echo "no log is said, never counted as zero"
count "$WORK/absent"
is "the tool ends with exit 1 when it read no log" 1 "$RC"
says "a folder with no log is said" "No log: $WORK/absent holds no log.jsonl, so nothing was counted there. That is not a count of zero."
if grep -q 'Edits' "$WORK/out"; then check "no count is printed for a log that is not there" "a count was printed"; else check "no count is printed for a log that is not there" ok; fi
count "$A" "$WORK/absent"
is "the tool ends with exit 1 when one of the logs it was asked for is not there" 1 "$RC"
says "the log that is there is still counted" "  Edits seen: 12"
mkdir -p "$WORK/uncounted"
cp "$B/log.jsonl" "$WORK/uncounted/log.jsonl"
count "$WORK/uncounted"
says "a log with no count of edits beside it says so" "  Edits seen: not counted (no edits-seen file beside the log)"
mkdir -p "$HOME/.claude/state/slack-message-gate"
cp "$B/log.jsonl" "$HOME/.claude/state/slack-message-gate/log.jsonl"
count
says "with no folder named, this Mac's own log is read" "Log: $HOME/.claude/state/slack-message-gate"

echo "what the guard held is counted only where refusing was on and the call was held"
says "with refusing off for every record, none was held" "Refusing was off for every one of these records, so the guard held none of these calls (claude-config#5091)."
C="$WORK/switched"
mkdir -p "$C"
{
  row 2026-12-28T03:00:00Z mac-two began r1 '{}'
  row 2026-12-28T03:00:01Z mac-two edit r1 '{"repo": "quay", "why": "sender", "outcome": "skill-not-loaded", "hold": true, "reasons": ["skill-not-loaded"], "skill": null}'
  row 2026-12-28T03:01:00Z mac-two began r2 '{}'
  row 2026-12-28T03:01:01Z mac-two edit r2 '{"repo": "quay", "why": "sender", "outcome": "skill-loaded", "hold": false, "reasons": [], "skill": "tool"}'
} | jq -c '.refuses = true' > "$C/log.jsonl"
count "$C"
says "with refusing on, a call that was not held is not counted as held" "Refusing was on for 2 of these records, and the guard held 1 of those calls."

echo "a commit the checker never judged is not counted as judged"
D="$WORK/unchecked"
mkdir -p "$D"
{
  row 2026-12-28T04:00:00Z mac-two commit u1 '{"repo": "quay", "outcome": "judged", "hold": false, "reasons": [], "messages": [{"key": "a", "outcome": "checker-not-run", "rules": [], "changed": true}, {"key": "b", "outcome": "checker-not-run", "rules": [], "changed": true}]}'
  row 2026-12-28T04:01:00Z mac-two commit u2 '{"repo": "quay", "outcome": "judged", "hold": false, "reasons": [], "messages": [{"key": "a", "outcome": "passes", "rules": [], "changed": true}, {"key": "b", "outcome": "checker-not-run", "rules": [], "changed": true}]}'
  row 2026-12-28T04:02:00Z mac-two commit u3 '{"repo": "quay", "outcome": "judged", "hold": false, "reasons": [], "messages": [{"key": "a", "outcome": "passes", "rules": [], "changed": true}]}'
  row 2026-12-28T04:03:00Z mac-two commit u4 '{"repo": "quay", "outcome": "judged", "hold": true, "reasons": ["fails-checker"], "messages": [{"key": "a", "outcome": "fails-checker", "rules": ["link-missing"], "changed": true}, {"key": "b", "outcome": "checker-not-run", "rules": [], "changed": true}]}'
} > "$D/log.jsonl"
count "$D"
says "every commit is still seen" "  Commits seen: 4"
says "only the commit whose every changed message was judged is judged and not held" "  Commits judged and not held: 1"
says "the commits with a message the checker never judged are not judged" "  Commits not judged: 2"
says "one where it judged none is counted under that" "    checker-not-run: 1"
says "one where it judged some is counted apart from it" "    checker-not-run-for-some: 1"
says "a commit held for another message is still one that would have been held" "  Commits that would have been held: 1"
says "the messages of all four are counted" "  Messages whose words changed: 7"
says "and so are the ones the checker never judged" "    checker-not-run: 4"
says "the repository's count of judged leaves the two out" "  Repositories (would have been held of judged): quay 1 of 2"

echo "a commit judged against a printed file that is out of date is said apart"
E="$WORK/lagging"
mkdir -p "$E"
{
  row 2026-12-30T04:00:00Z mac-two commit s1 '{"repo": "quay", "outcome": "judged", "hold": true, "reasons": ["fails-checker"], "stale": true, "messages": [{"key": "a", "outcome": "fails-checker", "rules": ["link-missing"], "changed": true, "marked": false}]}'
  row 2026-12-30T04:01:00Z mac-two commit s2 '{"repo": "quay", "outcome": "no-message-changed", "hold": false, "reasons": [], "stale": true, "messages": []}'
  row 2026-12-30T04:02:00Z mac-two commit s3 '{"repo": "quay", "outcome": "judged", "hold": false, "reasons": [], "stale": false, "messages": [{"key": "a", "outcome": "passes", "rules": [], "changed": true, "marked": false}]}'
  row 2026-12-30T04:03:00Z mac-two commit s4 '{"repo": "quay", "outcome": "declaration-removed", "hold": true, "reasons": ["declaration-removed"]}'
  row 2026-12-30T04:04:00Z mac-two commit s5 '{"repo": "quay", "outcome": "judged", "hold": true, "reasons": ["waiting-mark-added"], "stale": false, "messages": [{"key": "a", "outcome": "checker-not-run", "rules": [], "changed": true, "marked": true}]}'
} > "$E/log.jsonl"
count "$E"
says "the commits judged with the printed file out of date are counted, with how many of them would have been held" "  Commits judged with the printed file out of date: 2 (1 would have been held)"
says "a commit that takes the declaration away is counted under its own reason" "    declaration-removed: 1"
says "a commit held for a new mark where the checker never ran is one that would have been held" "  Commits that would have been held: 3"
says "and is not one of the commits not judged" "  Commits not judged: 0"
count "$D"
says "a log with no such commit says none" "  Commits judged with the printed file out of date: 0 (0 would have been held)"

echo "a merge is said apart, and so is a record that cannot say whether it was one"
F="$WORK/merges"
mkdir -p "$F"
{
  row 2026-12-31T04:00:00Z mac-two commit m1 '{"repo": "quay", "parents": 2, "during": null, "outcome": "judged", "hold": true, "reasons": ["fails-checker"], "stale": false, "messages": [{"key": "a", "outcome": "fails-checker", "rules": ["link-missing"], "changed": true, "marked": false}]}'
  row 2026-12-31T04:01:00Z mac-two commit m2 '{"repo": "quay", "parents": 3, "during": null, "outcome": "nothing-to-check", "hold": false, "reasons": []}'
  row 2026-12-31T04:02:00Z mac-two commit m3 '{"repo": "quay", "parents": 1, "during": "cherry-pick", "outcome": "sender-added-no-declaration", "hold": true, "reasons": ["sender-added-no-declaration"]}'
  row 2026-12-31T04:03:00Z mac-two commit m4 '{"repo": "quay", "parents": 1, "during": "rebase", "outcome": "nothing-to-check", "hold": false, "reasons": []}'
  row 2026-12-31T04:04:00Z mac-two commit m5 '{"repo": "quay", "parents": 1, "during": null, "outcome": "nothing-to-check", "hold": false, "reasons": []}'
  row 2026-12-31T04:05:00Z mac-two commit m6 '{"repo": "quay", "parents": 0, "during": null, "outcome": "nothing-to-check", "hold": false, "reasons": []}'
  row 2026-12-31T04:06:00Z mac-two commit m7 '{"repo": "quay", "parents": null, "outcome": "merge-unread", "hold": false, "reasons": []}'
  row 2026-12-31T04:07:00Z mac-two commit m8 '{"repo": null, "parents": null, "outcome": "not-a-repository", "hold": false, "reasons": []}'
  row 2026-12-30T04:08:00Z mac-two commit o1 '{"repo": "quay", "outcome": "judged", "hold": true, "reasons": ["fails-checker"], "messages": [{"key": "a", "outcome": "fails-checker", "rules": ["link-missing"], "changed": true}]}'
  row 2026-12-30T04:09:00Z mac-two commit o2 '{"repo": "quay", "outcome": "nothing-to-check", "hold": false, "reasons": []}'
  row 2026-12-30T04:10:00Z mac-two commit o3 '{"repo": "quay", "outcome": "sender-added-no-declaration", "hold": true, "reasons": ["sender-added-no-declaration"]}'
  row 2026-12-30T04:11:00Z mac-two commit o4 '{"repo": null, "outcome": "folder-untold", "hold": false, "reasons": []}'
  row 2026-12-30T04:12:00Z mac-two commit o5 '{"repo": null, "outcome": "not-a-repository", "hold": false, "reasons": []}'
  row 2026-12-30T04:13:00Z mac-two commit o6 '{"repo": "quay", "outcome": "changes-unread", "hold": false, "reasons": []}'
} > "$F/log.jsonl"
count "$F"
says "every commit is still seen" "  Commits seen: 14"
says "a record of changes git could not list is a commit not judged" "    changes-unread: 1"
says "a merge judged on what differs from every parent is counted with the rest" "  Commits that would have been held: 4"
says "the commits that ended a merge are said, with how many would have been held" "  Commits that ended a merge: 2 (1 would have been held)"
says "the commits made with something else under way are said" "  Commits made during a rebase, cherry pick, revert, patch or squash: 2 (1 would have been held)"
says "and named by what was under way" "    cherry-pick: 1"
says "a merge whose other parent could not be read is a commit not judged" "    merge-unread: 1"
says "the records that cannot say whether they ended a merge are counted, never guessed at" "  Commits recorded with no word on whether they ended a merge: 3 (2 would have been held)"
says "and what that means for the counts is said" "The 3 commits recorded with no word on whether they ended a merge were compared with their first parent only (claude-config#6079). Any of the 2 that would have been held may be held only for what another branch brought in."
is "a record of a commit in no folder or no repository, or of changes git could not list, was compared with nothing, so it is not one of them" 1 "$(grep -c 'no word on whether they ended a merge: 3 ' "$WORK/out")"
noted() {
  mkdir -p "$WORK/noted"
  for id in "$@"; do grep "\"id\":\"$id\"" "$F/log.jsonl"; done > "$WORK/noted/log.jsonl"
  count "$WORK/noted"
}
FIRST_PARENT_ONLY="with no word on whether they ended a merge were compared with their first parent only (claude-config#6079)."
noted o1
says "one such record, which would have been held, is said as one" "The 1 commit recorded with no word on whether it ended a merge was compared with its first parent only (claude-config#6079). It would have been held, and may be held only for what another branch brought in."
noted o2
says "one such record, which would not have been held, is said as one" "The 1 commit recorded with no word on whether it ended a merge was compared with its first parent only (claude-config#6079). It would not have been held."
noted o1 o2
says "two such records with one that would have been held" "The 2 commits recorded $FIRST_PARENT_ONLY The 1 that would have been held may be held only for what another branch brought in."
noted o2 o6 o2
says "such records with none that would have been held" "The 2 commits recorded $FIRST_PARENT_ONLY None of them would have been held."
count "$A"
says "a log written before merges were told apart says how many commits it cannot tell" "  Commits recorded with no word on whether they ended a merge: 5 (2 would have been held)"
G="$WORK/told"
mkdir -p "$G"
grep -v '"id":"o[0-9]"' "$F/log.jsonl" > "$G/log.jsonl"
count "$G"
says "a log where every commit says is counted as none it cannot tell" "  Commits recorded with no word on whether they ended a merge: 0 (0 would have been held)"
is "and nothing more is said of them" 0 "$(grep -c '^The .* commits recorded with no word' "$WORK/out")"

echo "the tool only reads"
before="$(cd "$A" && ls -la && cksum ./*)"
count "$A"
is "the log folder is as it was" "$before" "$(cd "$A" && ls -la && cksum ./*)"

echo "the tool reads what the guard writes"
LIVE="$WORK/live"
mkdir -p "$WORK/repo/src" "$WORK/tree/hooks"
git init -q "$WORK/repo"
printf 'client.%s(channel=c, text=t)\n' "$(printf 'chat.%sMessage' post)" > "$WORK/repo/src/sender.py"
git -C "$WORK/repo" add .
git -C "$WORK/repo" commit -q -m first
printf '{"type":"user","message":{"role":"user","content":"hello"}}\n' > "$WORK/t.jsonl"
jq -c -n --arg f "$WORK/repo/src/sender.py" --arg t "$WORK/t.jsonl" '{session_id: "s1", cwd: "/", transcript_path: $t, tool_name: "Edit", tool_input: {file_path: $f, old_string: "a", new_string: "b"}}' > "$WORK/edit.json"
jq -c -n --arg c "$WORK/repo" '{session_id: "s1", cwd: $c, transcript_path: "/none", tool_name: "Bash", tool_input: {command: "git commit -q -m words"}}' > "$WORK/commit.json"
SLACK_MESSAGE_GATE_LOG_DIR="$LIVE" bash "$HOOK" < "$WORK/edit.json" > /dev/null 2>&1
SLACK_MESSAGE_GATE_LOG_DIR="$LIVE" bash "$HOOK" < "$WORK/commit.json" > /dev/null 2>&1
count "$LIVE"
says "an edit the guard recorded is counted as seen" "  Edits seen: 1"
says "an edit the guard recorded is counted as judged" "  Edits judged: 1 (listed 0, sender 1)"
says "its reason is counted" "    skill-not-loaded: 1"
says "a commit the guard recorded is counted" "  Commits seen: 1"
says "its outcome is counted" "    nothing-to-check: 1"
says "nothing the guard wrote went unread" "  Lines not read: 0"
says "the guard finished both" "  Guard failures: crashed 0, timed-out 0, no-python 0, did not finish 0"
says "a commit the guard recorded says whether it ended a merge" "  Commits recorded with no word on whether they ended a merge: 0 (0 would have been held)"
git -C "$WORK/repo" checkout -q -b other
printf 'client.%s(channel=d, text=u)\n' "$(printf 'chat.%sMessage' post)" > "$WORK/repo/src/second.py"
printf 'one = 1\n' > "$WORK/repo/src/app.py"
git -C "$WORK/repo" add .
git -C "$WORK/repo" commit -q -m "the other branch adds a sender"
git -C "$WORK/repo" checkout -q main
printf 'one = 2\n' > "$WORK/repo/src/app.py"
git -C "$WORK/repo" add .
git -C "$WORK/repo" commit -q -m "a change the other branch's conflicts with"
git -C "$WORK/repo" merge -q other > /dev/null 2>&1
printf 'one = 3\n' > "$WORK/repo/src/app.py"
git -C "$WORK/repo" add src/app.py
is "the fixture's merge is waiting to be ended" 1 "$(wc -l < "$WORK/repo/.git/MERGE_HEAD" 2> /dev/null | tr -d ' ')"
SLACK_MESSAGE_GATE_LOG_DIR="$LIVE" bash "$HOOK" < "$WORK/commit.json" > /dev/null 2>&1
count "$LIVE"
says "a merge the guard recorded is counted as one, and held for nothing the other branch brought in" "  Commits that ended a merge: 1 (0 would have been held)"
says "and the commits that would have been held stay as they were" "  Commits that would have been held: 0"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
