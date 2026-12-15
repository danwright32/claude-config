#!/usr/bin/env bash
#
# test-merge-target.sh: lib/merge-target.sh, the four things a merge gate has to
# work out before it can say anything about a pull request.
#
# These used to live inside block-red-merge.sh and were covered only through it.
# They moved out when require-changelog-tag.sh needed the same answers, and
# shared code reached only through its callers is code whose contract nobody
# states: each caller's suite proves the parts that caller happens to use, and
# the parts neither uses are exercised by nothing while both suites read green.
#
# So these are direct. The two gates' own suites still cover the integration.
#
# This suite holds the shared table of merges through the GitHub API, which the scope-modes mod
# is held to as well, where gh stands among a command's words (#4873), and the retried reads of
# GitHub with the record of refused sign ins, whose lines name this suite as what ran them.
#
# test-merge-target.sh held every check of lib/merge-target.sh until it took 607 s and 606 s in two
# merge runs on 2026-12-14, over the 600 s cost ceiling run-all-tests.sh holds every suite to
# (#3575). Its checks are now five suites, each a share dealt by measured cost (claude-config#5172):
# test-merge-target.sh, -commands, -address, -readings and -documents. Every check is as it was, and
# lib/merge-target-harness.sh, which every one of them sources, says which holds what.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The world every suite of lib/merge-target.sh runs it in: the library, the counters, MERGE and the
# result line (lib/merge-target-harness.sh).
. "$HOOK_DIR/lib/merge-target-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-target-harness.sh is missing, so there is no world to run the library in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "merge-target: a merge through the GitHub API (claude-config#1181)"

# THE SHARED TABLE. The overnight judge in the scope-modes mod and these gates are two recognisers of
# one question, in two languages, so they share a table rather than code: every row is held here to
# the gates' answer (`gates` where the two differ on purpose, else `merge`), and mergedeploy.test.ts
# holds the mod to `merge` on the same rows. A route one of them learns and the other does not fails
# a suite (L450). Each row is one line of JSON inside the TypeScript file.
mt_harness_no_gh
API_CASES="$HOOK_DIR/../mods/scope-modes/tests/api-merge-cases.ts"
IFS= read -r -d '' api_rows_prog <<'PY' || true
import json, re, sys
for line in open(sys.argv[1]):
    s = line.strip()
    if not s.startswith('{"command"'):
        continue
    row = json.loads(s.rstrip(","))
    want = row.get("gates", row["merge"])
    # The repository the gates must say the merge is about (#1186, #4873): `gatesRepo` where the row
    # holds them to another than the mod, else `repo`. "-" for a row that holds them to none (it says
    # why instead) and for one that is no merge to the gates, "!" for one that cannot be told, which
    # every gate must refuse, "=" for a merge naming no repository, which is the folder's, else
    # owner/name.
    named = row["gatesRepo"] if "gatesRepo" in row else row.get("repo", "-")
    repo = "-" if named == "-" or not want else ("!" if named is None else ("=" if named == "" else named))
    # A merge to either recogniser whose row neither names its repository nor says why it names none.
    silent = (row["merge"] or row.get("gates")) and "repo" not in row and "gatesRepo" not in row and not row.get("why")
    print(("yes" if want else "no") + "\x1f" + repo + "\x1f" + ("silent" if silent else "said") + "\x1f" + row["command"])
PY
api_rows="$(python3 -c "$api_rows_prog" "$API_CASES" </dev/null 2>&1)"
n_rows="$(printf '%s\n' "$api_rows" | grep -c $'\x1f')"
# The control: a table that read as empty would agree with any recogniser at all (L98).
if [ "$n_rows" -ge 20 ]; then pass; else fail "#1181 the shared table read as $n_rows rows from $API_CASES: $api_rows"; fi
# And the control of the check below that every merge row names its repository: the reader does
# mark a merge row that says nothing, and does not mark one that names a repository or says why.
SILENT_ROWS="$(mktemp)"
printf '%s\n' '  {"command": "gh pr m''erge 7", "merge": true},' '  {"command": "gh pr m''erge 8", "merge": true, "repo": ""},' '  {"command": "gh pr m''erge 9", "merge": false, "gates": true},' '  {"command": "gh pr view 7", "merge": false},' > "$SILENT_ROWS"
eq "$(python3 -c "$api_rows_prog" "$SILENT_ROWS" </dev/null 2>&1 | cut -d $'\x1f' -f 3 | tr '\n' ' ')" "silent said silent said " "#4873 the table's reader marks a merge row that names no repository and says no why, and no other"
rm -f "$SILENT_ROWS"
while IFS= read -r row; do
  [ -n "$row" ] || continue
  want="${row%%$'\x1f'*}"; row="${row#*$'\x1f'}"; want_repo="${row%%$'\x1f'*}"; row="${row#*$'\x1f'}"; said="${row%%$'\x1f'*}"; c="${row#*$'\x1f'}"
  # A row that leaves the repository out holds neither recogniser to where the merge lands (#4873).
  eq "$said" "said" "#4873 a merge row of the shared table names its repository, or says why it can name none: $c"
  # No gh reaches GitHub from here: a GraphQL row's node is never resolved by a question of merge or not.
  got=no; PATH="$NO_GH:$PATH" mt_runs_merge "$c" </dev/null && got=yes
  eq "$got" "$want" "#1181 the gates' recogniser on the shared table row: $c"
  # Every route in the table is a DIRECT merge, so the blocking gates' question answers the same.
  got=no; PATH="$NO_GH:$PATH" mt_is_pr_merge "$c" </dev/null && got=yes
  eq "$got" "$want" "#1181 the direct merge question on the shared table row: $c"
  # The repository the merge is about, where the row names one (#1186): the one the gates read, or a
  # refusal for one that cannot be told, never the checkout's pull request read in its place (L75).
  case "$want_repo" in
    -) ;;
    =)
      got=refused; PATH="$NO_GH:$PATH" mt_api_merge_untold "$c" </dev/null || got=judged
      eq "$got" "judged" "#4873 a merge naming no repository is judged, not refused: $c"
      eq "$(PATH="$NO_GH:$PATH" mt_repo_flag "$c" </dev/null)" "" "#4873 a merge naming no repository is read as naming none: $c" ;;
    !)
      got=judged; PATH="$NO_GH:$PATH" mt_api_merge_untold "$c" </dev/null && got=refused
      eq "$got" "refused" "#1186 a merge naming a repository that cannot be told is refused: $c" ;;
    *)
      got=refused; PATH="$NO_GH:$PATH" mt_api_merge_untold "$c" </dev/null || got=judged
      eq "$got" "judged" "#1186 a merge naming its repository is judged, not refused: $c"
      got="$(PATH="$NO_GH:$PATH" mt_repo_flag "$c" </dev/null | tr '[:upper:]' '[:lower:]')"
      eq "$got" "$want_repo" "#1186 the repository the gates read on the shared table row: $c" ;;
  esac
done <<< "$api_rows"
rm -rf "$NO_GH"


# WHERE gh STANDS AMONG THE COMMAND'S WORDS (#4873) is the reader's to say (PS__R_AT), never found
# by looking for its name among them. THE FAILURE PATH: a word in front that spells the program's
# name, or a program whose path holds a =, is one a reading of the words alone takes for the
# program or for a setting, so which words stand in front of gh is not read from such a command and
# its GH_REPO is one that cannot be told.
for c in "env -C /tmp/gh GH_REPO=acme/widget gh pr merge 7" "sudo -u gh GH_REPO=acme/widget gh pr merge 7" \
         "env -u gh GH_REPO=acme/widget gh pr merge 7" "GH_REPO=acme/widget /opt/a=b/gh pr merge 7" \
         "GH_REPO=acme/widget nice -n gh gh pr merge 7" "GH_REPO=acme/widget timeout -s gh 30 gh pr merge 7" \
         "GH_REPO=acme/widget /opt/a=b/gh pr merge gh"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *GH_REPO*"--repo"*) pass ;; *) fail "#4873 the refusal of a GH_REPO among words that spell the program in front of it does not name it and say how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4873 a merge with GH_REPO in front and a word in front of gh that spells gh was judged [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4873 and names no repository a gate could ask about [$c]"
done
# Still possible: a word of gh's own, or a setting's value, that spells the program moves nothing.
for c in "GH_REPO=acme/widget gh pr merge 7 --body gh" "X=gh GH_REPO=acme/widget gh pr merge 7" \
         "GH_REPO=acme/widget X=/usr/bin/gh gh pr merge 7" "GH_REPO=acme/widget /opt/homebrew/bin/gh pr merge 7" \
         "GH_REPO=acme/widget rtk gh pr merge 7" "GH_REPO=acme/widget timeout 30 gh pr merge 7"; do
  eq "$(mt_repo_flag "$c")" "acme/widget" "#4873 GH_REPO is read where no word in front of gh spells it [$c]"
done
# A BRACE BEHIND GH_REPO (#4597). Outside the test of a loop or an if, no shell starts a command
# at a brace behind a setting: bash and dash run a program named for the brace, and zsh gives a
# parse error right behind typed settings. So the setting stays among
# the settings of the merge it was typed in front of, where the reader gives the program no
# place, and the merge is refused as one whose GH_REPO could not be read. THE FAILURE PATH: read
# with a place, the merge would be judged as GH_REPO's pull request on a line no shell merges from.
for c in "GH_REPO=acme/widget {$MERGE 7" "GH_REPO=acme/widget {$MERGE 7}" "GH_REPO=acme/widget { $MERGE 7 }" \
         "GH_REPO=acme/widget { $MERGE 7; }" "env GH_REPO=acme/widget {$MERGE 7}" "GH_REPO=acme/widget noglob {$MERGE 7}" \
         "GH_REPO=acme/widget repeat 2 { $MERGE 7 }" "GH_REPO=acme/widget time { $MERGE 7 }" \
         "GH_REPO=acme/widget env { $MERGE 7 }" "{ GH_REPO=acme/widget { $MERGE 7 } ; }"; do
  if mt_api_merge_untold "$c"; then
    case "$MT_API_WHY" in *"where that setting stands among the command's words could not be read"*"--repo"*) pass ;; *) fail "#4597 the refusal of a merge behind a brace behind GH_REPO does not say the setting's place could not be read and how to name the repository [$c]: $MT_API_WHY" ;; esac
  else fail "#4597 a merge behind a brace behind GH_REPO was judged [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4597 and names no repository a gate could ask about [$c]"
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge behind a brace behind GH_REPO was read as no merge [$c]"; fi
done
# Still judged: a group opened in front of the setting is no word of the command, and a brace
# behind a setting that is not GH_REPO leaves the merge the folder's.
eq "$(mt_repo_flag "{ GH_REPO=acme/widget $MERGE 7; }")" "acme/widget" "#4597 control: GH_REPO inside a group opened in front of it is still read"
if mt_api_merge_untold "NOTE=1 { $MERGE 7 }"; then fail "#4597 control: a merge behind a brace behind a setting that is not GH_REPO was refused: $MT_API_WHY"; else pass; fi
eq "$(mt_pr_number "NOTE=1 { $MERGE 7 }")" "7" "#4597 control: and it still names its pull request"
# WHERE ZSH OPENS A BODY AT THE BRACE (#4597). Behind a setting that is, or ends, the test of a
# while, an until or an if, zsh opens the body at the brace and runs what is in it (measured with
# zsh 5.9: each line below ran its merge). So the merge is a command of its own and is seen. THE
# FAILURE PATH: read as one command named for the brace, the merge is on no record and a merge
# gate passes a line that merges.
for c in "while A=1 { { true } always { $MERGE 7 } ; break }" \
         "while A=1 { if [[ -n \"\" ]] { true } else { $MERGE 7 } ; break }" \
         "if A=1 { { true } always { $MERGE 7 } } else { true }" \
         "if A=\$(false) { true } else { $MERGE 7 }" \
         "until A=\$(false) { { true } always { $MERGE 7 } ; break }" \
         "while true; A=1 { { true } always { $MERGE 7 } ; break }" \
         "while true && A=1 { { true } always { $MERGE 7 } ; break }" \
         "if true; A=\$(false) { true } else { $MERGE 7 }"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge in a body zsh opens behind a setting was read as no merge [$c]"; fi
  eq "$(mt_pr_number "$c")" "7" "#4597 and it names its pull request [$c]"
done
# A GH_REPO that is such a test is set in the shell, never handed to the merge, so it is not
# taken for the merge's repository.
c="while GH_REPO=acme/widget { { true } always { $MERGE 7 } ; break }"
if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge in a body behind GH_REPO as a loop's test was read as no merge"; fi
if mt_api_merge_untold "$c"; then pass; else fail "#4597 a merge in a body behind GH_REPO as a loop's test was judged"; fi
eq "$(mt_repo_flag "$c")" "" "#4597 and that GH_REPO names no repository a gate could ask about"
# Behind a brace that stands behind a setting, a later brace starts a command. No shell runs these
# lines, and the merge in them goes on being seen. THE FAILURE PATH: the merge is a word handed to
# a command named for the first brace, and no gate sees it.
for c in "GH_REPO=acme/widget { true } always { $MERGE 7 }" "A=1 { true } always { $MERGE 7 }" "A=1 { true } { $MERGE 7 }" \
         "GH_REPO=acme/widget {} { $MERGE 7 }" "GH_REPO=acme/widget { } {$MERGE 7}" \
         "GH_REPO=acme/widget { ( $MERGE 7 ) }" "GH_REPO=acme/widget noglob {($MERGE 7)}"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4597 a merge behind a later brace of a command with a brace behind its setting was read as no merge [$c]"; fi
  case "$c" in GH_REPO=*)
    if mt_api_merge_untold "$c"; then pass; else fail "#4597 and with GH_REPO in front of the first brace it was judged [$c]"; fi
    eq "$(mt_repo_flag "$c")" "" "#4597 and names no repository a gate could ask about [$c]" ;;
  esac
done
# A FUNCTION'S BODY (#4597). The { that opens it stands in front of the setting, as a group's
# does, so GH_REPO typed in front of a merge inside the body is that merge's, as every shell runs
# it. THE FAILURE PATH: taken for a brace behind a setting, an ordinary merge is refused.
for c in "f() { GH_REPO=acme/widget $MERGE 7; }; f" "function f { GH_REPO=acme/widget $MERGE 7 --squash; }; f" \
         "f () { GH_REPO=acme/widget $MERGE 7; }"; do
  if mt_api_merge_untold "$c"; then fail "#4597 a merge with GH_REPO in front of it inside a function's body was refused [$c]: $MT_API_WHY"; else pass; fi
  eq "$(mt_repo_flag "$c")" "acme/widget" "#4597 and its GH_REPO is the repository asked about [$c]"
done
# THE LINES THE READER GIVES NO PLACE FOR, ASKED OF THE GATES (#4873, #4597). test-gh-reader.sh
# holds the reader to giving no place for a command of settings alone and for a name with a ( or
# a { glued to it, and asks as the gates do. Here each of those lines is asked of the reading the
# gates hold and of the two functions a merge gate calls, so a row there and the consumer of the
# place here cannot come to read one line in two ways. merge_record gives, for the record that
# runs the merge, its place and its settings as that reading holds them.
merge_record() {  # $1 = command ; prints <place>|<settings>, or "no merge"
  local i end rc=0
  ps__read "$1" || rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then printf 'not read: %s' "$rc"; return 0; fi
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    if ps_runs_at gh "$i" pr merge; then printf '%s|%s' "${PS__R_AT[$i]-absent}" "${PS__R_ASSIGNS[$i]-}"; return 0; fi
    i=$((i + 1))
  done
  printf 'no merge'
}
# Settings alone: no merge, so nothing to judge and nothing to refuse.
eq "$(merge_record "GH_REPO=acme/widget")" "no merge" "#4873 a command of settings alone holds no merge in the reading the gates hold"
if mt_runs_merge "GH_REPO=acme/widget" </dev/null; then fail "#4873 a command of settings alone was read as a merge"; else pass; fi
eq "$(mt_repo_flag "GH_REPO=acme/widget")" "" "#4873 a command of settings alone names no repository"
if mt_api_merge_untold "GH_REPO=acme/widget"; then fail "#4873 a command of settings alone was refused as a merge: $MT_API_WHY"; else pass; fi
# A { glued to the name: one record, the setting on it and no place, so its GH_REPO is refused as
# one that could not be read. With a setting that is not GH_REPO the merge is the folder's.
eq "$(merge_record "GH_REPO=acme/widget {$MERGE 7")" "|GH_REPO=acme/widget" "#4597 a merge with a { glued to it keeps the setting in front of it and has no place"
if mt_api_merge_untold "GH_REPO=acme/widget {$MERGE 7"; then
  case "$MT_API_WHY" in *"could not be read"*"--repo"*) pass ;; *) fail "#4597 the refusal of GH_REPO in front of a { glued to the merge does not say it could not be read: $MT_API_WHY" ;; esac
else fail "#4597 a merge with GH_REPO in front of a { glued to it was judged"; fi
eq "$(mt_repo_flag "GH_REPO=acme/widget {$MERGE 7")" "" "#4597 and names no repository a gate could ask about"
eq "$(merge_record "A=1 {$MERGE 7")" "|A=1" "#4873 the reader suite's own line: one record, its setting on it, no place"
if mt_runs_merge "A=1 {$MERGE 7" </dev/null; then pass; else fail "#4873 a merge with a { glued to it behind a setting was read as no merge"; fi
if mt_api_merge_untold "A=1 {$MERGE 7"; then fail "#4873 a merge with a { glued to it behind a setting that is not GH_REPO was refused: $MT_API_WHY"; else pass; fi
eq "$(mt_repo_flag "A=1 {$MERGE 7")" "" "#4873 and it names no repository, so it is judged as the folder's"
eq "$(mt_pr_number "A=1 {$MERGE 7")" "7" "#4873 and names its pull request"
# A ( glued to the name: one record, the setting on it and no place. bash, zsh and dash each
# refuse such a line as a syntax error, so no merge runs from it. The gates read the merge inside
# the parentheses and judge it as the folder's, and never take GH_REPO for its repository.
eq "$(merge_record "A=1 ($MERGE 7)")" "|A=1" "#4873 the reader suite's own line with a ( glued to the name: one record, its setting on it, no place"
eq "$(merge_record "GH_REPO=acme/widget ($MERGE 7)")" "|GH_REPO=acme/widget" "#4873 and the same with GH_REPO as the setting"
for c in "A=1 ($MERGE 7)" "GH_REPO=acme/widget ($MERGE 7)"; do
  if mt_runs_merge "$c" </dev/null; then pass; else fail "#4873 a merge with a ( glued to it behind a setting was read as no merge [$c]"; fi
  eq "$(mt_repo_flag "$c")" "" "#4873 a setting in front of a ( glued to the merge is never taken for its repository [$c]"
  eq "$(mt_pr_number "$c")" "7" "#4873 and the merge names its pull request [$c]"
done
if mt_api_merge_untold "A=1 ($MERGE 7)"; then fail "#4873 a merge with a ( glued to it behind a setting that is not GH_REPO was refused: $MT_API_WHY"; else pass; fi
# The place is kept with each record of a reading, for a command read within its line and for the
# same command read on its own, which is answered from the reading already held.
ps__read "cd /tmp && GH_REPO=acme/widget env -u A gh pr merge 7"
eq "${PS__R_AT[$((PS__M_FIRST[PS__HIT] + 1))]-unset}" "4" "#4873 a reading keeps the place of each command's own name among its words"
ps__read "GH_REPO=acme/widget env -u A gh pr merge 7"
eq "${PS__R_AT[${PS__M_FIRST[$PS__HIT]}]-unset}" "4" "#4873 and keeps it for a command of the line read on its own"


echo "merge-target: mt_retry_read asks again only on a transient failure, inside its deadline (claude-config#1081)"
tries_left=0; calls=0
flaky(){ calls=$((calls + 1)); if [ "$tries_left" -gt 0 ]; then tries_left=$((tries_left - 1)); return 2; fi; return 0; }
refused(){ calls=$((calls + 1)); return 1; }
slept=""; fake_sleep(){ slept="$slept $1"; }
tries_left=1; calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" flaky; eq "$?|$calls|$slept" "0|2| 5" "a read failing once is asked again after one wait, then answers"
tries_left=9; calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" flaky; eq "$?|$calls|$slept" "2|3| 5 5" "a read that keeps failing is tried three times in all, then reported failed"
calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" refused; eq "$?|$calls|$slept" "1|1|" "a refusal is believed the first time"
tries_left=9; calls=0; slept=""
mt_retry_read 3 5 fake_sleep "$SECONDS" "" flaky; eq "$?|$calls|$slept" "2|1|" "no retry is made whose wait would end past the deadline"

echo "merge-target: a sign in GitHub refused is its own outcome, asked again with a fresh token read (claude-config#1615)"
# On 2026-10-23, at load averages up to 342, merge-when-ready.sh 1606 stopped three times on "HTTP 401:
# Requires authentication (https://api.github.com/graphql)", which GitHub answers to a request that
# carried NO token (a token it will not take is "Bad credentials"), and a read seconds later worked.
# gh reads its token from the keyring on every run, so a 401 is asked again, as its own outcome
# (MT_SIGNIN_RC), never as a transport fault and never believed the first time.
for e in \
  'HTTP 401: Requires authentication (https://api.github.com/graphql)' \
  'gh: Requires authentication (HTTP 401)'; do
  mt_gh_read_class "$e"; eq "$?" "$MT_SIGNIN_RC" "a refused sign in is its own outcome: $e"
done
# A token GitHub looked at and refused does not change in seconds, and pr-review.sh has believed it the
# first time since #1161, so it stays an answer to believe.
mt_gh_read_class 'HTTP 401: Bad credentials (https://api.github.com/graphql)'; eq "$?" "1" "bad credentials are believed the first time"
# A transport fault was transient here until claude-config#1735 made every network failure the
# connection outcome; that is tested below, with the shapes measured on this Mac.
mt_gh_read_class 'HTTP 502: Bad Gateway (https://api.github.com/graphql)'; eq "$?" "2" "GitHub's own server failing stays transient"
mt_gh_read_class 'gh: Not Found (HTTP 404)'; eq "$?" "1" "an answer GitHub gave is believed"
mt_gh_read_class ''; eq "$?" "1" "an empty error is believed"
eq "$MT_SIGNIN_RC" "6" "the sign in outcome is 6, a code no reader or caller already gives a meaning"

echo "merge-target: a GitHub this Mac could not connect to is its own outcome, asked again (claude-config#1675)"
# On 2026-10-24 merge-when-ready.sh stopped #1640 at 41m 36s on "could not read pull request #1640 ...
# (error connecting to api.github.com). Nothing was merged." with no retry line. That is what gh prints
# when it could not reach the host at all, with no HTTP status (gh 2.89 carries "error connecting to
# %s", then "check your internet connection or https://githubstatus.com"), and none of
# mt_gh_transient's transport words appear in it, so it was believed the first time. It is now its own
# outcome (L35), asked again by the same loop, and said as such when it outlasts the tries (L11).
CONNECT_ERR=$'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com'
mt_gh_read_class "$CONNECT_ERR"; eq "$?" "${MT_CONNECT_RC:-unset}" "a connection gh could not make is its own outcome"
mt_gh_read_class 'error connecting to api.github.com'; eq "$?" "${MT_CONNECT_RC:-unset}" "its first line alone is read the same"
eq "${MT_CONNECT_RC:-unset}" "7" "the connection outcome is 7, a code no reader or caller already gives a meaning"
mt_gh_read_class 'HTTP 401: Requires authentication (https://api.github.com/graphql)'; eq "$?" "$MT_SIGNIN_RC" "a refused sign in is still its own outcome beside it"
unreachable(){ calls=$((calls + 1)); if [ "$tries_left" -gt 0 ]; then tries_left=$((tries_left - 1)); return 7; fi; return 0; }
tries_left=1; calls=0; slept=""
mt_retry_read 4 5 fake_sleep "" "" unreachable; eq "$?|$calls|$slept|${MT_CONNECT_FAILS:-unset}" "0|2| 5|1" "a connection that fails once is asked again after one wait, then answers, counted"
tries_left=9; calls=0; slept=""
mt_retry_read 4 5 fake_sleep "" "" unreachable; eq "$?|$calls|$slept|${MT_CONNECT_FAILS:-unset}" "7|4| 5 5 5|4" "a connection that keeps failing is tried four times in all, then reported as the connection"
tries_left=9; calls=0; slept=""
mt_retry_read 4 5 fake_sleep "$SECONDS" "" unreachable; eq "$?|$calls|$slept" "7|1|" "no connection retry is made whose wait would end past the deadline"
said="$(MT_CONNECT_FAILS=4 mt_connect_said "pull request #7 in acme/widget" "error connecting to api.github.com" 2>&1)"
case "$said" in *"could not connect to GitHub 4 times reading pull request #7 in acme/widget (error connecting to api.github.com)"*) pass ;; *) fail "the give up sentence names the connection, the count and what was read: [$said]" ;; esac
case "$said" in *"never answered"*) pass ;; *) fail "and says GitHub never answered, not that it refused: [$said]" ;; esac
case "$said" in *"refused the sign in"*|*"could not read"*) fail "and is never said as a refused sign in or an unreadable answer: [$said]" ;; *) pass ;; esac

echo "merge-target: every network failure gh prints is the connection outcome, read in one place (claude-config#1735)"
# On 2026-10-25 merge-when-ready.sh stopped #1732 at 35m 35s, at once and with no retry, on "could not
# read pull request #1732 ... (Post \"https://api.github.com/graphql\": dial tcp 140.82.113.6:443:
# connect: can't assign requested address). Nothing was merged." #1675 was installed (the installed
# lib/merge-target.sh carried MT_CONNECT_RC from 04:46 ET that day), but it knew only "error connecting
# to", and no transport word matched, so the error was believed. The same shape had stopped three
# earlier reads. Measured in the merge helper output this Mac still kept on 2026-10-25, word for word
# but for the local address: the two dial failures, error connecting to, the TLS handshake timeout and
# the reset read. The others are the rest of the shapes Go's network library gives the same failures, which gh
# passes through. Those where no request reached GitHub (a dial, a name lookup, a TLS handshake) are
# said as gh not reaching it; those where a made connection failed before GitHub's answer arrived (a
# reset, a read timeout, a cut off answer) as the connection lost (L11).
for e in \
  'Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address' \
  'Get "https://api.github.com/repos/a/b/compare/main...x?per_page=1": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address' \
  'Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host' \
  'Post "https://api.github.com/graphql": dial tcp 140.82.112.6:443: i/o timeout' \
  'Post "https://api.github.com/graphql": dial tcp 140.82.112.6:443: connect: connection refused' \
  'Post "https://api.github.com/graphql": dial tcp 140.82.112.6:443: connect: network is unreachable' \
  'Get "https://api.github.com/repos/a/b/compare/main...x": net/http: TLS handshake timeout' \
  'Post "https://api.github.com/graphql": net/http: request canceled while waiting for connection (Client.Timeout exceeded while awaiting headers)' \
  "$CONNECT_ERR"; do
  MT_CONNECT_PHASE=""; mt_gh_read_class "$e"
  eq "$?|${MT_CONNECT_PHASE:-unset}" "$MT_CONNECT_RC|unreached" "a request that never reached GitHub is the connection outcome, unreached: $e"
done
for e in \
  'Post "https://api.github.com/graphql": read tcp 10.0.0.2:57411->140.82.112.6:443: read: connection reset by peer' \
  'read tcp 10.0.0.2:51234->140.82.112.6:443: i/o timeout' \
  'Post "https://api.github.com/graphql": write tcp 10.0.0.2:51234->140.82.112.6:443: write: broken pipe' \
  'Post "https://api.github.com/graphql": EOF' \
  'Post "https://api.github.com/graphql": unexpected EOF' \
  'read tcp: connection reset by peer'; do
  MT_CONNECT_PHASE=""; mt_gh_read_class "$e"
  eq "$?|${MT_CONNECT_PHASE:-unset}" "$MT_CONNECT_RC|dropped" "a connection that failed before GitHub answered is the connection outcome, dropped: $e"
done
# GitHub's own server failing, and a request it took but did not answer in time, stay transient: the
# request reached it. An answer GitHub gave is still believed.
for e in \
  'HTTP 502: Bad Gateway (https://api.github.com/graphql)' \
  'gh: Server Error (HTTP 500)' \
  'GraphQL: Something went wrong while executing your query. Please include `ABCD:1234` when reporting this issue.' \
  'Post "https://api.github.com/graphql": context deadline exceeded (Client.Timeout exceeded while awaiting headers)'; do
  mt_gh_read_class "$e"; eq "$?" "2" "a request GitHub took and failed to answer stays transient: $e"
done
mt_gh_read_class 'gh: Not Found (HTTP 404)'; eq "$?" "1" "and a 404 is still believed"
# Every one is still worth asking again, so mt_gh_transient, asked that question, agrees.
if mt_gh_transient 'Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'; then pass; else fail "a dial that failed is not worth asking again"; fi

# The loop counts each kind, and the give up sentence says each in its own words, with its count.
dialfail(){ calls=$((calls + 1)); mt_gh_read_class 'Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'; }
resetfail(){ calls=$((calls + 1)); mt_gh_read_class 'Post "https://api.github.com/graphql": read tcp 10.0.0.2:57411->140.82.112.6:443: read: connection reset by peer'; }
calls=0; slept=""
mt_retry_read 4 5 fake_sleep "" "" dialfail; eq "$?|$calls|$slept|${MT_CONNECT_UNREACHED:-unset}|${MT_CONNECT_DROPPED:-unset}" "7|4| 5 5 5|4|0" "the measured dial failure is asked again four times in all, counted as unreached"
said="$(mt_connect_said "pull request #1732 in acme/widget")"
case "$said" in *"could not connect to GitHub 4 times reading pull request #1732 in acme/widget (Post \"https://api.github.com/graphql\": dial tcp"*"never answered"*) pass ;; *) fail "the dial failure's give up sentence names the connection, the count and the error: [$said]" ;; esac
calls=0; slept=""
mt_retry_read 3 5 fake_sleep "" "" resetfail; eq "$?|$calls|${MT_CONNECT_UNREACHED:-unset}|${MT_CONNECT_DROPPED:-unset}" "7|3|0|3" "a reset connection is asked again, counted as dropped"
said="$(mt_connect_said "pull request #7")"
case "$said" in *"lost the connection to GitHub 3 times reading pull request #7 ("*"connection reset by peer"*) pass ;; *) fail "a dropped connection's give up sentence says it was lost, not never made: [$said]" ;; esac
case "$said" in *"could not connect"*|*"could not reach"*) fail "and never claims gh could not reach GitHub, which a reset does not measure: [$said]" ;; *) pass ;; esac

ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
# The token read gh answers: MT_TOKEN_MODE empty prints nothing (the keyring read came back empty),
# anything else prints a stand in. Every call is logged, so the tests see the fresh read was made.
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MT_GH_LOG"
case "$*" in
  "auth token"*) [ "${MT_TOKEN_MODE:-present}" = empty ] || echo stand-in-token; exit 0 ;;
  "auth status"*) exit 0 ;;
esac
n="$(cat "$MT_401_LEFT" 2>/dev/null || echo 0)"
if [ "$n" -gt 0 ]; then
  echo $((n - 1)) > "$MT_401_LEFT"
  echo 'HTTP 401: Requires authentication (https://api.github.com/graphql)' >&2; exit 1
fi
case "$*" in
  "pr view"*) echo '{"number":7,"state":"OPEN","url":"https://github.com/acme/widget/pull/7"}' ;;
  *"actions/runs"*) echo '{"total_count":0,"workflow_runs":[]}' ;;
  *) echo '{}' ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log" MT_401_LEFT="$ghstub/left"
signin_view(){ envelope="$(mt_pr_view 7 "number,state,url" acme/widget acme/widget)"; mt_view_class "$envelope"; }
signin_api(){ mt_api_read /dev/null "" "repos/acme/widget/contents/x"; }
signin_runs(){ mt_unfinished_runs acme/widget abc123 ""; }
for reader in signin_view signin_api signin_runs; do
  # Refused once, then answered: asked again after one wait, and the answer is taken.
  echo 1 > "$MT_401_LEFT"; : > "$MT_GH_LOG"; slept=""
  PATH="$ghstub:$PATH" mt_retry_read 3 5 fake_sleep "" "" "$reader"; rc=$?
  eq "$rc|$slept|$MT_SIGNIN_REFUSALS" "0| 5|1" "$reader: a sign in refused once is asked again after one wait, then answers"
  # Refused every time: tried three times in all, then reported as the sign in refused, never as
  # an answer, and a token read was made after each refusal.
  echo 9 > "$MT_401_LEFT"; : > "$MT_GH_LOG"; slept=""
  PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty mt_retry_read 3 5 fake_sleep "" "" "$reader"; rc=$?
  eq "$rc|$slept|$MT_SIGNIN_REFUSALS" "$MT_SIGNIN_RC| 5 5|3" "$reader: a sign in refused every time is tried three times, then reported refused"
  eq "$(grep -c '^auth token' "$MT_GH_LOG")" "3" "$reader: a fresh token read after each refusal"
  eq "$MT_SIGNIN_SEEN" "empty, empty, empty" "$reader: what each token read came to, never the token"
done
said="$(mt_signin_said)"
case "$said" in
  "GitHub refused the sign in 3 times"*"Requires authentication"*"token read straight after each came back empty, empty, empty"*) pass ;;
  *) fail "the refused sign in is not said in its own words: $said" ;;
esac
case "$said" in *stand-in-token*) fail "the sentence printed the token: $said" ;; *) pass ;; esac
# A deadline still bounds it: no wait is made that would end past it.
echo 9 > "$MT_401_LEFT"; slept=""
PATH="$ghstub:$PATH" mt_retry_read 3 5 fake_sleep "$SECONDS" "" signin_api; eq "$?|$slept" "$MT_SIGNIN_RC|" "a refused sign in waits for nothing past the deadline"
# An account whose token read comes back empty is the same outcome, said as gh having no token, since
# GitHub was never asked (L11).
echo 0 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty mt_api_read /dev/null someone "repos/acme/widget/contents/x"; rc=$?
eq "$rc" "$MT_SIGNIN_RC" "an account's empty token read is asked again"
case "$MT_READ_ERR" in *"no token for the account someone"*) pass ;; *) fail "an empty token read is not said as one: $MT_READ_ERR" ;; esac
signin_notoken(){ mt_api_read /dev/null someone "repos/acme/widget/contents/x"; }
slept=""
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty mt_retry_read 2 5 fake_sleep "" "" signin_notoken; rc=$?
eq "$rc|$MT_SIGNIN_REFUSALS|$MT_SIGNIN_NOTOKENS" "$MT_SIGNIN_RC|0|2" "empty token reads are counted apart from refusals"
said="$(mt_signin_said)"
case "$said" in
  "gh read no token to sign in with 2 times"*) pass ;;
  *) fail "an empty token read was said as GitHub refusing the sign in, which it never asked: $said" ;;
esac

echo "merge-target: a refused sign in is counted across runs, and a rate past its threshold is said (claude-config#1626)"
# #1615 made a refused sign in an outcome asked again within one run, and nothing counted them across
# runs (L77): a Mac whose keyring read now fails often looked like one where it failed once under
# load, until a merge finally stopped. So mt_retry_read records each one, the one place they are all
# counted, in a ledger of this Mac's, and says the count once it reaches a threshold.
LEDGER="$MT_SIGNIN_LEDGER_DIR/refusals.tsv"
SIGNIN_CLOCK="$SIGNIN_WORK/clock"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$SIGNIN_CLOCK" > "$SIGNIN_WORK/now"; chmod +x "$SIGNIN_WORK/now"
export MT_SIGNIN_CLOCK="$SIGNIN_WORK/now"
printf '2000000' > "$SIGNIN_CLOCK"
rm -rf "$MT_SIGNIN_LEDGER_DIR"
lines(){ if [ -f "$LEDGER" ]; then wc -l < "$LEDGER" | tr -d ' '; else echo 0; fi; }
fields(){ awk -F'\t' -v n="$1" 'NR == n { print $1 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" NF }' "$LEDGER"; }

echo 0 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" mt_retry_read 3 5 fake_sleep "" "" signin_api
eq "$?|$(lines)" "0|0" "#1626 a read GitHub answered at once records nothing"

# Refused twice, then answered: one line per refusal, with what the token read straight after came to.
echo 2 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" CLAUDE_CODE_SESSION_ID="sess/one" MT_SIGNIN_RUN=run-a mt_retry_read 3 5 fake_sleep "" "" signin_api; rc=$?
eq "$rc|$(lines)" "0|2" "#1626 each refusal is one line, and the read still answered"
eq "$(fields 1)" "2000000|sess_one|run-a|test-merge-target.sh|refused|present|7" "#1626 a refusal's line: when, the session, the run, what ran it, the outcome and the token read after"
# An empty token read for an account is recorded as its own outcome (L11).
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty CLAUDE_CODE_SESSION_ID="" MT_SIGNIN_RUN=run-b mt_retry_read 1 5 fake_sleep "" "" signin_notoken
eq "$(fields 3)" "2000000|no-session|run-b|test-merge-target.sh|notoken|empty|7" "#1626 an empty token read is recorded apart, outside any session"
# Nothing private: never the account, the repository, gh's error or the token (L222).
case "$(cat "$LEDGER")" in
  *someone*|*acme*|*widget*|*stand-in-token*|*authentication*) fail "#1626 the ledger names something private: $(cat "$LEDGER")" ;;
  *) pass ;;
esac
eq "${MT_SIGNIN_TREND:-}" "" "#1626 three in a day is under the threshold and says nothing"

# The count is over the last day of the injected clock (L524), across every run and session.
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR"
{
  printf '1900000\thost\tsess_old\trun-old\tmerge-when-ready.sh\trefused\tempty\n'
  printf '1990000\thost\tsess_x\trun-x\tmerge-when-ready.sh\trefused\tempty\n'
  printf 'not-a-time\thost\tsess_x\trun-x\tmerge-when-ready.sh\trefused\tempty\n'
  printf '1995000\thost\tsess_x\trun-x\tblock-red-merge.sh\tnotoken\tempty\n'
  printf '1999000\thost\tsess_y\trun-y\tmerge-when-ready.sh\trefused\tpresent\n'
} > "$LEDGER"
echo 1 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" CLAUDE_CODE_SESSION_ID=sess_z MT_SIGNIN_RUN=run-z mt_retry_read 3 5 fake_sleep "" "" signin_api
eq "${MT_SIGNIN_TREND:-}" "" "#1626 four in the last day, the older and the unreadable lines not counted, says nothing"
echo 1 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" MT_TOKEN_MODE=empty CLAUDE_CODE_SESSION_ID=sess_z MT_SIGNIN_RUN=run-z mt_retry_read 3 5 fake_sleep "" "" signin_api
trend="${MT_SIGNIN_TREND:-}"
case "$trend" in
  "Across runs, this Mac has recorded 5 failed GitHub sign ins in the last 24 hours (4 refused by GitHub, 1 with no token gh could read), in 3 runs, at or past the 5 that means gh's sign in is failing often rather than once under load"*) pass ;;
  *) fail "#1626 the fifth in a day is not said as a rate across runs: $trend" ;;
esac
case "$trend" in *"came back empty 3 times and present 2 times"*) pass ;; *) fail "#1626 the token reads after each, the evidence #1615 lacked, are not said: $trend" ;; esac
case "$trend" in *"$LEDGER"*) pass ;; *) fail "#1626 the record is not named: $trend" ;; esac
said="$(mt_signin_said "the thing")"
case "$said" in *"run the same command again. Across runs, this Mac has recorded 5 failed"*) pass ;; *) fail "#1626 a stop on a refused sign in does not carry the count across runs: $said" ;; esac
said="$(MT_SIGNIN_TREND_SAID=1 mt_signin_said "the thing")"
case "$said" in *"Across runs"*) fail "#1626 a count already said in this run is said again: $said" ;; *) pass ;; esac
eq "$(MT_SIGNIN_ALERT_AT=7 mt_signin_trend)" "" "#1626 the threshold is a setting"
eq "$(MT_SIGNIN_ALERT_AT=many mt_signin_trend | cut -c1-48)" "Across runs, this Mac has recorded 5 failed GitH" "#1626 a threshold that is not a number is not believed"

# Recording never changes the read's outcome, and a record that cannot be made is said (L95).
printf 'x' > "$SIGNIN_WORK/a-file"
echo 1 > "$MT_401_LEFT"
PATH="$ghstub:$PATH" MT_SIGNIN_LEDGER_DIR="$SIGNIN_WORK/a-file/ledger" mt_retry_read 3 5 fake_sleep "" "" signin_api; rc=$?
eq "$rc" "0" "#1626 a ledger that cannot be written changes nothing about the read"
case "${MT_SIGNIN_RECORD_NOTE:-}" in
  *"could not be recorded in $SIGNIN_WORK/a-file/ledger/refusals.tsv"*"claude-config#1626"*) pass ;;
  *) fail "#1626 a refusal that could not be recorded is not said: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
esac
case "$(mt_signin_said)" in *"could not be recorded"*) pass ;; *) fail "#1626 a stop does not say its refusal went unrecorded" ;; esac

# A clock that prints anything but a time is not believed: the real one is read instead (L50).
rm -rf "$MT_SIGNIN_LEDGER_DIR"; printf 'soon' > "$SIGNIN_CLOCK"
mt_signin_record refused present
case "$(cut -f1 "$LEDGER")" in ''|*[!0-9]*) fail "#1626 a clock that is not a time was written: $(cut -f1 "$LEDGER")" ;; *) pass ;; esac
printf '2000000' > "$SIGNIN_CLOCK"

# Assume it runs twice: twenty runs recording at once each leave one whole line.
rm -rf "$MT_SIGNIN_LEDGER_DIR"
# Each writer is this suite's own child, kept and reaped by name straight after the loop, and safe to
# keep (L1035, #2040): nothing is printed between their start and that wait.
signin_writers=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  ( MT_SIGNIN_RUN="p$i" mt_signin_record refused present ) &
  signin_writers="$signin_writers $!"
done
wait $signin_writers
eq "$(lines)" "20" "#1626 twenty runs at once leave twenty lines"
eq "$(awk -F'\t' 'NF == 7 && $6 == "refused" && $7 == "present"' "$LEDGER" | cut -f4 | sort -u | wc -l | tr -d ' ')" "20" "#1626 each of them whole and its own"

echo "merge-target: the refused sign in log keeps 90 days, trimmed safely when it is next written (claude-config#1670)"
# Dan, 2026-10-24: "Keep 90 days". The log is only appended, so the trim writes the kept lines to a
# new file and moves it over the log, and every writer holds the log's lock while it writes, so a line
# appended by another run while one run trims is never lost with the old file.
DAY=86400
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR"
{
  printf '%s\thost\tsess_a\trun-91\tmerge-when-ready.sh\trefused\tempty\n' "$((2000000 + 100 * DAY - 91 * DAY))"
  printf '%s\thost\tsess_a\trun-89\tmerge-when-ready.sh\trefused\tempty\n' "$((2000000 + 100 * DAY - 89 * DAY))"
  printf 'not-a-time\thost\tsess_a\trun-odd\tmerge-when-ready.sh\trefused\tempty\n'
} > "$LEDGER"
printf '%s' "$((2000000 + 100 * DAY))" > "$SIGNIN_CLOCK"
MT_SIGNIN_RECORD_NOTE=""
MT_SIGNIN_RUN=run-now mt_signin_record refused present
runs_left="$(cut -f4 "$LEDGER" | tr '\n' ' ')"
case " $runs_left" in *" run-91 "*) fail "#1670 a line 91 days old was kept after the next write: $runs_left" ;; *) pass ;; esac
case " $runs_left" in *" run-89 "*) pass ;; *) fail "#1670 a line 89 days old was dropped: $runs_left" ;; esac
case " $runs_left" in *" run-now "*) pass ;; *) fail "#1670 the line just written was lost to the trim: $runs_left" ;; esac
# A line whose time cannot be read is never judged old (L50), so it is kept rather than destroyed.
case " $runs_left" in *" run-odd "*) pass ;; *) fail "#1670 a line with no readable time was dropped: $runs_left" ;; esac
eq "$(ls -A "$MT_SIGNIN_LEDGER_DIR" | tr '\n' ' ')" "refusals.tsv " "#1670 the trim leaves no copy or lock behind"
eq "${MT_SIGNIN_RECORD_NOTE:-}" "" "#1670 a trim that worked says nothing"

# A run that appends WHILE another trims is not lost: the trim pauses after writing the kept lines
# (MT_SIGNIN_TRIM_PAUSE, a seam) and starts a second run's append there, then waits until that run
# is either waiting for the lock (its lock sleep was called) or has finished. Without the lock its
# line would land in the old file the move then replaces.
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR"
printf '%s\thost\tsess_a\trun-old\tmerge-when-ready.sh\trefused\tempty\n' "$((2000000))" > "$LEDGER"
WAITED="$SIGNIN_WORK/lock-waited"; rm -f "$WAITED" "$SIGNIN_WORK/racer.pid"
# The second run's lock sleep says it is waiting, then waits on the condition itself, the lock being
# released, polled under the hang ceiling (#1679) rather than for a fixed time (L290). It was 400
# looks 25 ms apart, a ten second ceiling a loaded Mac can reach with nothing broken (a setting,
# not a measurement).
printf '#!/usr/bin/env bash\ntouch "%s"\nt0=$SECONDS\nwhile [ -d "%s" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do sleep 0.025; done\n' "$WAITED" "$LEDGER.lock" > "$SIGNIN_WORK/lock-sleep"; chmod +x "$SIGNIN_WORK/lock-sleep"
signin_trim_pause() {
  # This suite's own child (the seam runs in this shell), kept in SIGNIN_RACER and reaped by name as
  # soon as the trimming run returns, and safe to keep (L1035, #2040): neither run prints anything
  # before that wait.
  ( MT_SIGNIN_TRIM_PAUSE="" MT_SIGNIN_LOCK_SLEEP="$SIGNIN_WORK/lock-sleep" MT_SIGNIN_RUN=run-racer mt_signin_record refused present ) &
  SIGNIN_RACER=$!
  echo "$SIGNIN_RACER" > "$SIGNIN_WORK/racer.pid"
  hang_wait '[ -f "$WAITED" ] || ! kill -0 "$(cat "$SIGNIN_WORK/racer.pid")" 2>/dev/null' 0.025
}
MT_SIGNIN_TRIM_PAUSE=signin_trim_pause MT_SIGNIN_RUN=run-trimmer mt_signin_record refused present
[ -n "${SIGNIN_RACER:-}" ] && wait "$SIGNIN_RACER" 2>/dev/null
runs_left="$(cut -f4 "$LEDGER" | tr '\n' ' ')"
case " $runs_left" in *" run-old "*) fail "#1670 the trim did not run, so the race was not exercised: $runs_left" ;; *) pass ;; esac
case " $runs_left" in *" run-trimmer "*) pass ;; *) fail "#1670 the trimming run's own line was lost: $runs_left" ;; esac
case " $runs_left" in *" run-racer "*) pass ;; *) fail "#1670 a line appended while another run trimmed was lost: $runs_left" ;; esac
eq "$(ls -A "$MT_SIGNIN_LEDGER_DIR" | tr '\n' ' ')" "refusals.tsv " "#1670 the race leaves no copy or lock behind"

# A lock its holder never released (a run killed mid write) is broken once it is stale, rather than
# blocking every later record; a fresh one is waited for, then written past and said.
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock"
touch -t 202001010000 "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock"
MT_SIGNIN_RUN=run-stale MT_SIGNIN_LOCK_SLEEP=true mt_signin_record refused present
case "$(cut -f4 "$LEDGER" 2>/dev/null)" in *run-stale*) pass ;; *) fail "#1670 a stale lock stopped the record" ;; esac
eq "$(ls -A "$MT_SIGNIN_LEDGER_DIR" | tr '\n' ' ')" "refusals.tsv " "#1670 a stale lock is cleared"
rm -rf "$MT_SIGNIN_LEDGER_DIR"; mkdir -p "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock"
MT_SIGNIN_RECORD_NOTE=""
MT_SIGNIN_RUN=run-held MT_SIGNIN_LOCK_SLEEP=true mt_signin_record refused present
case "$(cut -f4 "$LEDGER" 2>/dev/null)" in *run-held*) pass ;; *) fail "#1670 a lock held by another run lost this run's line" ;; esac
case "${MT_SIGNIN_RECORD_NOTE:-}" in
  *"could not take the lock"*"claude-config#1670"*) pass ;;
  *) fail "#1670 a record written without its lock is not said: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
esac
# Written without the lock, the line is not safely recorded: a trim another run makes at that moment
# replaces the file and can drop it, so the note claims no more than that (L11).
case "${MT_SIGNIN_RECORD_NOTE:-}" in
  *"was recorded"*) fail "#1670 a line written without the lock is said to be recorded: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
  *"written without the lock"*"a trim another run makes at the same moment may drop it"*) pass ;;
  *) fail "#1670 the note does not say a trim at the same moment may drop the line: ${MT_SIGNIN_RECORD_NOTE:-}" ;;
esac
rmdir "$MT_SIGNIN_LEDGER_DIR/refusals.tsv.lock" 2>/dev/null
printf '2000000' > "$SIGNIN_CLOCK"
unset MT_SIGNIN_CLOCK
rm -rf "$ghstub"

mt_harness_result
