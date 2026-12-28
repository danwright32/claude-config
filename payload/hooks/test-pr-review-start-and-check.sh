#!/usr/bin/env bash
# send-gate: scans hooks/lib/ai-review-run.py hooks/lib/ar-review-diff.sh hooks/lib/review-answered.py
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/pr-review-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/pr-review-harness.sh is missing, so there is no reviewer to stand in for claude and no repository to review. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

is_create(){ bash -c ". \"$DIR/lib/push-scope.sh\"; ps_is_gh_pr_create \"\$1\"" _ "$1"; }
for c in 'gh pr create --fill' \
         'GH_TOKEN=$(gh auth token -u danwright32) gh pr create --title x --body y' \
         'cd /tmp/x && gh pr create --base main' \
         'rtk gh pr create --fill' \
         '/opt/homebrew/bin/gh pr create -f' \
         'gh -R o/x pr create --fill' \
         'gh pr -R o/x create --fill' \
         'gh --repo=o/x pr create --fill' \
         'env GH_TOKEN=x gh pr --repo o/x create --fill' \
         'sudo gh -Ro/x pr create --fill'; do
  is_create "$c" && ok || bad "a pull request creation is recognised: $c"
done
for c in 'echo "gh pr create"' \
         'gh pr view 12' \
         'git commit -m "then gh pr create"' \
         $'cat <<EOF > notes.md\ngh pr create --fill\nEOF' \
         'GH_TOKEN=$(gh auth token -u x) gh pr list' \
         'gh -R o/x pr view 12' \
         'gh --fill pr create'; do
  is_create "$c" && bad "a command that only mentions it is not a creation: $c" || ok
done

opened_url(){ awk -F '\t' -v s="$HEAD_SHA" '$5 == s { u = $6 } END { print u }' "$AI_REVIEW_STATE_DIR/pr-opened.tsv" 2>/dev/null; }
opened_rows(){ awk -F '\t' -v s="$HEAD_SHA" '$5 == s { n++ } END { print n + 0 }' "$AI_REVIEW_STATE_DIR/pr-opened.tsv" 2>/dev/null; }
reset_state
out="$(fire_create "gh pr create --fill" 1)"
check "a failed creation starts nothing, and says so" "did not succeed" "$out"
check_eq "a failed creation calls no reviewer" "0" "$(calls)"

out="$(fire_create "gh pr create --fill" 0 $'https://github.com/test-owner/repo/pull/42\n')"
check "a creation says the whole branch review started" "started" "$out"
check "and names the branch range, merge base to head" "${BASE_SHA:0:7}..${HEAD_SHA:0:7}" "$out"
check_not "this Mac is not skipped by the push review's host list" "not one AI_REVIEW_HOSTS names" "$out"
wait_final "$HEAD_SHA" && ok || bad "the review finished and wrote its file"
F="$(final_of "$HEAD_SHA")"
check_eq "the finished review is a pr review" "pr" "$(meta "$F" kind)"
check_eq "and it finished" "ok" "$(meta "$F" status)"
check_eq "with one finding counted" "1" "$(meta "$F" findings)"
check_eq "against the merge base" "$BASE_SHA" "$(meta "$F" base)"
check_eq "#2236 naming the repository, the main checkout's folder for an origin with no owner/name" "repo" "$(meta "$F" repository)"
stdin="$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "the Swift file is in the diff (every file type)" "App/Sync.swift" "$stdin"
check "markdown is in the diff too" "+More." "$stdin"
check "the first commit of the branch is in it, not only the last" "throws" "$stdin"
check "the reviewer is told this is a whole branch" "WHOLE BRANCH" "$(tr '\036' '\n' < "$FAKE_LOG/args")"
python3 - "$FAKE_LOG/args" "$DIR/lib" "$FAKE_LOG/appended" <<'EOF' && ok || bad "#1599 the message ends with the pr scope then the prompt file, and the appended system prompt carries neither"
import os, sys
args = open(sys.argv[1], encoding="utf-8").read().split("\x1e")
scope = open(os.path.join(sys.argv[2], "ai-review-pr-scope.txt"), encoding="utf-8").read().strip()
prompt = open(os.path.join(sys.argv[2], "ai-review-prompt.txt"), encoding="utf-8").read()
if args.count("--append-system-prompt-file") != 1 or "--append-system-prompt" in args:
    sys.exit(1)
if not os.path.exists(sys.argv[3]):
    sys.exit(1)
fixed = open(sys.argv[3], encoding="utf-8").read()
sent = args[args.index("-p") + 1]
ok = (sent.endswith("\n\n" + scope + "\n\n" + prompt) and fixed.startswith("===== LESSONS")
      and "SCOPE OF THIS REVIEW" not in fixed and "Act as a senior developer" not in fixed)
sys.exit(0 if ok else 1)
EOF
check "the reviewer is asked to report every stale description of one behaviour at once" "every other place that describes the same behaviour" "$(tr '\036' '\n' < "$FAKE_LOG/args")"
check_not "the reviewer did not inherit CLAUDECODE" "CLAUDECODE=" "$(cat "$FAKE_LOG/env")"
check "the cited lesson reached the durable ledger" "L215" "$(cat "$AI_REVIEW_STATE_DIR/citations.tsv" 2>/dev/null)"

LEDGER="$AI_REVIEW_STATE_DIR/pr-reviews.tsv"
line="$(grep -F "$HEAD_SHA" "$LEDGER" 2>/dev/null)"
check "the finished review is in the outcome ledger" "$HEAD_SHA" "$line"
check "with its outcome" $'\tok\t' "$line"
check "the file its finding named" "App/Sync.swift" "$line"
check "the lesson it cited" "L215" "$line"
check "and the Mac it ran on" "$AI_REVIEW_HOST" "$line"
check "the opening is in its own ledger" "$HEAD_SHA" "$(cat "$AI_REVIEW_STATE_DIR/pr-opened.tsv" 2>/dev/null)"
check_eq "the opening records the pull request gh printed" "https://github.com/test-owner/repo/pull/42" "$(opened_url)"

out="$(fire_create "gh pr create --fill" 0)"
check "the same head is not reviewed twice" "already" "$out"
check_eq "and no second reviewer ran" "1" "$(calls)"

before_rows="$(opened_rows)"
fire_create "gh pr create --fill" "" "" $'a pull request for branch "feature" into branch "main" already exists:\nhttps://github.com/test-owner/repo/pull/42\n' >/dev/null
check_eq "the repeat is recorded as an opening" "$((before_rows + 1))" "$(opened_rows)"
check_eq "naming the pull request that already exists" "https://github.com/test-owner/repo/pull/42" "$(opened_url)"

NOJQ="$(path_without nojq jq)"
check_eq "the jq free PATH really has no jq" "" "$(PATH="$NOJQ" bash -c 'command -v jq')"
PATH="$NOJQ" bash -c 'command -v python3' >/dev/null && ok || bad "the jq free PATH keeps python3, which the fallback reads with"
REAL_JQ="$(command -v jq 2>/dev/null)"
JQSPY="$WORKDIR/jqspy"; JQ_RAN="$WORKDIR/jq-ran"
if [ -n "$REAL_JQ" ]; then
  mkdir -p "$JQSPY"
  printf '#!/usr/bin/env bash\nprintf "ran\\n" >> "%s"\nexec "%s" "$@"\n' "$JQ_RAN" "$REAL_JQ" > "$JQSPY/jq"
  chmod +x "$JQSPY/jq"
fi
nojq_case(){
  local label="$1" url="$2" rows
  shift 2
  if [ -n "$REAL_JQ" ]; then
    : > "$JQ_RAN"
    rows="$(opened_rows)"
    create_payload "gh pr create --fill" "$@" | PATH="$JQSPY:$PATH" bash "$CREATE_HOOK" >/dev/null 2>&1
    [ -s "$JQ_RAN" ] && ok || bad "$label, jq: the hook really read the payload with jq"
    check_eq "$label, jq: one opening recorded" "$((rows + 1))" "$(opened_rows)"
    check_eq "$label: with jq the URL column is the one gh printed" "$url" "$(opened_url)"
  else
    echo "SUITE-PART-UNMEASURED $label: no jq on this machine, so only the fallback ran and there was nothing to compare it with"
  fi
  rows="$(opened_rows)"
  create_payload "gh pr create --fill" "$@" | PATH="$NOJQ" bash "$CREATE_HOOK" >/dev/null 2>&1
  check_eq "$label, no jq: one opening recorded" "$((rows + 1))" "$(opened_rows)"
  check_eq "$label: without jq the URL column is the same one" "$url" "$(opened_url)"
}
nojq_case "a successful creation" "https://github.com/test-owner/repo/pull/43" 0 $'https://github.com/test-owner/repo/pull/43\n' ""
nojq_case "the already exists refusal" "https://github.com/test-owner/repo/pull/44" "" "" $'a pull request for branch "feature" into branch "main" already exists:\nhttps://github.com/test-owner/repo/pull/44\n'
rows="$(opened_rows)"
out="$(create_payload "gh pr create --fill" 1 "" "pull request create failed" | PATH="$NOJQ" bash "$CREATE_HOOK" 2>&1)"
check "a failed creation without jq says it did not succeed" "did not succeed" "$out"
check_eq "and records no opening" "$rows" "$(opened_rows)"

out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "unread findings refuse the merge" "1" "$rc"
check "the refusal carries the finding itself" "deleteEvent still swallows" "$out"
check "and the count" "1 finding" "$out"
k1="$(key_in "$out")"
[ -n "$k1" ] && ok || bad "the refusal names a read key to merge with: $out"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a second attempt without the key is refused again, the refusal may not have been shown" "1" "$rc"
check "carrying the findings again" "deleteEvent still swallows" "$out"
k2="$(key_in "$out")"
[ -n "$k2" ] && [ "$k2" != "$k1" ] && ok || bad "a second showing issues a fresh key (first $k1, second $k2)"
if grep -rqF "$k1" "$AI_REVIEW_STATE_DIR" 2>/dev/null; then bad "a plain read key is stored on disk"; else ok; fi
[ ! -e "$(final_of "$HEAD_SHA").delivered" ] && ok || bad "a refusal still writes the unread .delivered marker"
out="$(PR_REVIEW_READ=0000dead prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a wrong key is refused" "1" "$rc"
out="$(PR_REVIEW_READ="$k1" prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "the key from the refusal allows the merge" "0" "$rc"
check "and says the findings were read on their key" "read: this merge presented their key" "$out"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "once read, a later check of the same head allows" "0" "$rc"

reset_state
mkdir -p "$AI_REVIEW_STATE_DIR"
printf 'repo=repo\nstatus=ok\nkind=pr\nfindings=1\n\nApp/Sync.swift:3: x (L1). Should be: y.\n' > "$(final_of "$HEAD_SHA")"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a review with no finish stamp refuses" "1" "$rc"
check "and says the review records no finish time" "no finish time" "$out"
check_not "and does not blame the state folder" "could be made in" "$out"

reset_state
FAKE_CLAUDE_OUT="App/Sync.swift:3: x (L1). Should be: y. [severity: major]" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA"
NOOD="$WORKDIR/nood"; mkdir -p "$NOOD"
for t in awk tr git bash cat date mkdir rm grep sed basename dirname env head mv touch wc sort printf python3 claude gh \
         cksum cut uname hostname mktemp ls chmod readlink nohup tail xargs find stat sleep kill ps id ln; do
  p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$NOOD/$t"
done
out="$(PATH="$NOOD" bash "$LIB" check --dir "$REPO" --sha "$HEAD_SHA" 2>&1)"; rc=$?
check_eq "with no od the merge is still refused" "1" "$rc"
check "and the refusal names the missing tool" "od, python3 or /dev/urandom is missing" "$out"
out="$(PR_REVIEW_READ=0123456789abcdef PATH="$NOOD" bash "$LIB" check --dir "$REPO" --sha "$HEAD_SHA" 2>&1)"
check_not "a presented key is not blamed when no key can be checked at all" "not this review's key" "$out"
check_not "and does not send it to re-run the review" "pr-review.sh restart --dir" "$out"
bash -c '. "$1" && ar__helper_secret_make' _ "$DIR/lib/ai-review-common.sh" || bad "#1719 the secret could be made for the no-write cases"
chmod a-w "$AI_REVIEW_STATE_DIR"
if ( : > "$AI_REVIEW_STATE_DIR/.probe" ) 2>/dev/null; then
  rm -f "$AI_REVIEW_STATE_DIR/.probe"; chmod u+w "$AI_REVIEW_STATE_DIR"
  echo "SUITE-PART-UNMEASURED the state folder stayed writable after chmod a-w, so the no-write case was not produced"
else
  out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
  chmod u+w "$AI_REVIEW_STATE_DIR"
  check_eq "with nowhere to write a key the merge is still refused" "1" "$rc"
  check "and the refusal says nothing could be written beside the review" "could not be written" "$out"
  rm -f "$AI_REVIEW_STATE_DIR/helper-keys.secret"
  chmod a-w "$AI_REVIEW_STATE_DIR"
  out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
  chmod u+w "$AI_REVIEW_STATE_DIR"
  check_eq "#1719 with nowhere to make the secret the merge is still refused" "1" "$rc"
  check "#1719 and the refusal says the secret could not be made" "could not be made or read" "$out"
  check_not "#1719 and does not say the key's line could not be written" "could not be written beside" "$out"
fi

reset_state
FAKE_CLAUDE_OUT="No issues found." prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the clean review finished"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a clean review allows the merge" "0" "$rc"
check "and says it found nothing" "0 findings" "$out"

reset_state
HOLD="$WORKDIR/hold-3c"; rm -f "$HOLD"
out="$(FAKE_CLAUDE_HOLD="$HOLD" prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "no review for the head refuses as still to come (3), not as a verdict" "3" "$rc"
check "and starts one" "started" "$out"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a running review refuses, with its own exit code so a waiter can tell it from a verdict" "3" "$rc"
check "and says it is still running, with its elapsed time" "still running" "$out"
check "naming its deadline" "30s" "$out"
: > "$HOLD"
wait_final "$HEAD_SHA" || bad "the started review finished"

reset_state
out="$(PR_REVIEW_DEADLINE_SECONDS=1 FAKE_CLAUDE_SLEEP=20 prr start --dir "$REPO" --sha "$HEAD_SHA")"
wait_final "$HEAD_SHA" || bad "the slow review was recorded as unfinished"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a review that ran out of time refuses" "1" "$rc"
check "in its own words" "did not finish" "$out"
check "naming the one command override" "SKIP_PR_REVIEW=1" "$out"
check "and the way to run it again" "pr-review.sh restart" "$out"

reset_state
FAKE_CLAUDE_EXIT=3 prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the failed review wrote its file"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a failed review refuses" "1" "$rc"
check "saying it failed and why" "claude exited 3" "$out"
check_not "#2982 an ordinary failure is not reported as a refused option" "unknown option" "$out"

reset_state
FAKE_CLAUDE_REFUSE_OPTION=--append-system-prompt-file FAKE_CLAUDE_VERSION=2.1.999 \
  prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "#2982 the refused review wrote its file"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
stored="$(cat "$(final_of "$HEAD_SHA")")"
check_eq "#2982 a review claude refused to start refuses the merge" "1" "$rc"
check "#2982 naming the option claude refused" "refused --append-system-prompt-file as an unknown option" "$out"
check "#2982 and the Claude Code version that refused it" "Claude Code 2.1.999" "$out"
check "#2982 and that no review can start until the runner changes" "no lessons review can start" "$out"
check_not "#2982 never as an ordinary failed review" "no review was read back" "$out"
check "#2982 the stored review records the refused option for any reader" "refused_option=--append-system-prompt-file" "$stored"
check "#2982 and the version" "claude_version=2.1.999" "$stored"
reset_state
FAKE_CLAUDE_REFUSE_OPTION=--exclude-dynamic-system-prompt-sections prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "#2982 the review refusing another option wrote its file"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"
check "#2982 any option the runner passes is named when refused" "refused --exclude-dynamic-system-prompt-sections as an unknown option" "$out"

reset_state
SB="sb_secret_FAKEfake0123"
SK="sk-ant-fakeFAKEfake0123456789abcdef"
JWT="eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOjF9.c2lnbmF0dXJl"
BEARER="tokFAKEfake0123456789bearer"
GHP="ghp_FAKEfake0123456789abcd"
FLAGTOK="TARKU4xHlfoL8Ld3pIAvjkaeiElo8X5Y6hvV"
CFTOK="Mu2Q7bFErl22VHXrRzdRySqGZ7eUhA6SpanQFtu0"
cat > "$WORKDIR/stderr-secrets" <<EOS
Warning: permission rule Bash(curl -H "apikey: $SB" https://x.supabase.co/rest/v1/*) uses a wildcard
Settings warning in .claude/settings.local.json: Bash(curl -H "Authorization: Bearer $BEARER" *)
Error: request failed: Authorization: Bearer $BEARER
Error: the key $SK was rejected
Error: a token $JWT and $GHP were seen
Error: wrangler deploy --api-key $FLAGTOK was refused
Error: Cloudflare rejected $CFTOK for this zone
EOS
FAKE_CLAUDE_EXIT=1 FAKE_CLAUDE_STDERR_FILE="$WORKDIR/stderr-secrets" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the failed review with secrets on stderr wrote its file"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
stored="$(cat "$(final_of "$HEAD_SHA")")"
check_eq "a failed review carrying secrets still refuses" "1" "$rc"
check "still saying why it failed" "claude exited 1" "$out"
for secret in "$SB" "$SK" "$JWT" "$BEARER" "$GHP" "$FLAGTOK" "$CFTOK"; do
  check_not "the merge refusal never echoes a secret from the reviewer's stderr (${secret:0:6})" "$secret" "$out"
  check_not "the stored review never holds a secret from the reviewer's stderr (${secret:0:6})" "$secret" "$stored"
done
check_not "a permission rule warning is dropped, not shown" "permission rule" "$out"
check_not "a settings warning is dropped, not shown" "settings.local.json" "$out"
check "a redaction says so" "[REDACTED]" "$out"
f="$(final_of "$HEAD_SHA")"
printf 'repo=x\nstatus=error\nstarted=1\nfinished=2\n\nclaude exited 1 and no review was read back. Its last lines:\nWarning: permission rule Bash(curl -H "apikey: %s" *)\nError: Authorization: Bearer %s\n' "$SB" "$BEARER" > "$f"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"
check "an old raw review still refuses with its reason" "claude exited 1" "$out"
check_not "an old raw review's secret is redacted at display" "$SB" "$out"
check_not "an old raw review's bearer token is redacted at display" "$BEARER" "$out"
plain='at 4dbee97a1c2e3f4a5b6c7d8e9f00112233445566 run_every_hook_against_its_own_suite_now; use --token-file /tmp/x, --token $CF_API_TOKEN, --api-key <your key>, --auth basic'
out="$(printf '%s\n' "$plain" | bash -c '. "$1" && ar_redact' _ "$DIR/lib/ai-review-common.sh")"
check_eq "the redactor leaves a commit id, a long name, and flags without a literal secret alone" "$plain" "$out"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORKDIR/norules" ai-review-common.sh >/dev/null \
  || bad "#2204 ai-review-common.sh could not be installed with what it sources"
printf '%s\n' '. "${BASH_SOURCE[0]%/*}/ai-review-common.sh" && ar_redact' > "$WORKDIR/norules/drive-norules.sh"
out="$(printf 'Error: the key %s\n' "$SK" | bash "$WORKDIR/norules/drive-norules.sh")"; rc=$?
check_eq "a redactor without its rules fails" "1" "$rc"
check_not "a redactor without its rules never passes the text through" "$SK" "$out"
check "and says it withheld it" "withheld" "$out"
reset_state
FAKE_CLAUDE_OUT="I could not review this. The key apikey: $SB is in the diff." prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the unparsed review with a secret wrote its file"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"
check "the unparsed answer is still shown as evidence" "I could not review this" "$out"
check_not "an unparsed answer's secret is redacted" "$SB" "$out"
check_not "the stored unparsed answer holds no secret" "$SB" "$(cat "$(final_of "$HEAD_SHA")")"

reset_state
FAKE_CLAUDE_EMPTY=1 prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the empty review wrote its file"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "an empty answer refuses, never reads as clean" "1" "$rc"
check "in its own words" "answer was empty" "$out"

reset_state
FAKE_CLAUDE_OUT=$'ISSUE REVIEW\n\n1.1 Something about the session, not the diff.\n\nWant me to file that as an issue?' prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the unparsed review wrote its file"
check_eq "an answer in neither allowed shape is its own outcome" "unparsed" "$(meta "$(final_of "$HEAD_SHA")" status)"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "and it refuses, never reads as zero findings" "1" "$rc"
check "saying the answer was not a review" "not in the review's format" "$out"
check "the reviewer runs with every hook switched off" "disableAllHooks" "$(tr '\036' '\n' < "$FAKE_LOG/args")"

reset_state
FAKE_CLAUDE_TOOL=1 prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the tool using reviewer's review wrote its file"
F="$(final_of "$HEAD_SHA")"
check_eq "a reviewer that would answer through the findings tool is never offered it, so it is read" "ok" "$(meta "$F" status)"
check_eq "and its finding is counted" "1" "$(meta "$F" findings)"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "and the gate refuses it as findings to read, not as a failed review" "1" "$rc"
check "carrying the finding line" "App/Sync.swift:3: deleteEvent still swallows" "$out"
check "and a read key" "PR_REVIEW_READ=" "$out"
check_not "never as unparsed" "not in the review's format" "$out"
reset_state
FAKE_CLAUDE_OUT=$'I reported 3 findings through ReportFindings. All three are plausible.\n\n1. **App/Sync.swift:3**, deleteEvent still swallows the error.' prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the prose review wrote its file"
check_eq "an answer that is prose about findings, with no finding line, is still unparsed" "unparsed" "$(meta "$(final_of "$HEAD_SHA")" status)"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "and still refuses" "1" "$rc"
check "as not a review" "not in the review's format" "$out"
check_not "with no read key, since nothing was read back" "PR_REVIEW_READ=" "$out"
reset_state
FAKE_CLAUDE_OUT="No issues found." prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the clean review wrote its file"
check_eq "an answer in the format is read as clean" "ok" "$(meta "$(final_of "$HEAD_SHA")" status)"
check_eq "with no findings" "0" "$(meta "$(final_of "$HEAD_SHA")" findings)"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "and the gate allows it" "0" "$rc"

reset_state
mkdir -p "$AI_REVIEW_STATE_DIR"
printf 'repo=repo\nbranch=feat/sync\nsha=%s\nstarted=%s\ndeadline=30\nkind=pr\n' "$HEAD_SHA" "$(( $(date +%s) - 600 ))" > "$(final_of "$HEAD_SHA").pending"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "an abandoned review refuses" "1" "$rc"
check "saying the runner died" "never finished" "$out"
check_not "and does not repeat the recorded sentence beneath it" "passed with no answer written" "$out"
[ -e "$(final_of "$HEAD_SHA").pending" ] && bad "the abandoned marker is cleared" || ok
check "an abandoned review is in the outcome ledger" $'\tabandoned\t' "$(cat "$AI_REVIEW_STATE_DIR/pr-reviews.tsv" 2>/dev/null)"

reset_state
HOLD="$WORKDIR/hold-3g2"; rm -f "$HOLD"
FAKE_CLAUDE_HOLD="$HOLD" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
check "the pending marker names the repository directory" "dir=$(git -C "$REPO" rev-parse --show-toplevel)" "$(cat "$(final_of "$HEAD_SHA").pending" 2>/dev/null)"
python3 - "$(final_of "$HEAD_SHA").pending" <<'PYEOF'
import re, sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write(re.sub(r"started=\d+", "started=1000", s))
PYEOF
printf '{"session_id":"n9","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
check "the nudge's abandoned row carries the repository directory" $'\t'"$(git -C "$REPO" rev-parse --show-toplevel)"$'\t' "$(grep -F $'\tabandoned\t' "$AI_REVIEW_STATE_DIR/pr-reviews.tsv" 2>/dev/null)"
: > "$HOLD"

reviews_busy(){ bash -c ". \"$DIR/lib/merge-turn.sh\" && . \"$DIR/lib/merge-phase.sh\" && mp_reviews_busy \$(date +%s)"; }
reset_state; rm -rf "$MWR_PHASE_DIR"
HOLD="$WORKDIR/hold-3g3"; rm -f "$HOLD"
FAKE_CLAUDE_HOLD="$HOLD" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
hang_wait 'compgen -G "$MWR_PHASE_DIR/[0-9]*" >/dev/null' || bad "#1730 a running review published no phase record in ${HANG_S}s"
rec_file=""; for rec_file in "$MWR_PHASE_DIR"/[0-9]*; do break; done; rpid="${rec_file##*/}"
rec="$(cat "$rec_file" 2>/dev/null)"
check "#1730 the record says a review is running" "phase review" "$rec"
check "#1730 and which" "what the lessons review of " "$rec"
check "#1730 its pid is the reviewer's own" "ai-review-run.py" "$(ps -o command= -p "$rpid" 2>/dev/null)"
st="$(meta "$(final_of "$HEAD_SHA").pending" started)"
check_eq "#1730 good until its deadline plus the slack, never open ended" "$((st + PR_REVIEW_DEADLINE_SECONDS + 60))" "$(sed -n 's/^until //p' "$rec_file")"
check_eq "#1730 a reader believes it busy, by its pid compared whole (#1959)" "$rpid" "$(reviews_busy | cut -f1)"
: > "$HOLD"
wait_final "$HEAD_SHA" || bad "#1730 the held review did not finish once let go"
hang_wait '! compgen -G "$MWR_PHASE_DIR/[0-9]*" >/dev/null' || bad "#1730 a review that finished left its phase record behind"
check_eq "#1730 and once it has finished nothing is busy" "" "$(reviews_busy)"
reset_state; rm -rf "$MWR_PHASE_DIR"
HOLD="$WORKDIR/hold-3g3b"; rm -f "$HOLD"
FAKE_CLAUDE_HOLD="$HOLD" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
hang_wait 'compgen -G "$MWR_PHASE_DIR/[0-9]*" >/dev/null' || bad "#1730 the second review published no phase record in ${HANG_S}s"
rec_file=""; for rec_file in "$MWR_PHASE_DIR"/[0-9]*; do break; done; rpid="${rec_file##*/}"
check_eq "#1730 control: busy while it runs" "$rpid" "$(reviews_busy | cut -f1)"
kill -KILL "$rpid" 2>/dev/null
gone_pid(){ ! kill -0 "$1" 2>/dev/null || case "$(ps -o stat= -p "$1" 2>/dev/null)" in *Z*) return 0 ;; *) return 1 ;; esac; }
hang_wait 'gone_pid "$rpid"' || bad "#1730 the killed reviewer was still running"
check_eq "#1730 a reviewer killed outright is not believed busy" "" "$(reviews_busy)"
: > "$HOLD"
hang_wait '! compgen -G "$AI_REVIEW_STATE_DIR/*.diff" >/dev/null'
check_eq "#1745 a reviewer killed with SIGKILL leaves no input behind" "" "$(compgen -G "$AI_REVIEW_STATE_DIR/*.diff")"
held_review(){
  rm -rf "$MWR_PHASE_DIR"; rm -f "$1"
  FAKE_CLAUDE_HOLD="$1" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
  hang_wait 'compgen -G "$MWR_PHASE_DIR/[0-9]*" >/dev/null' || return 1
  local f; for f in "$MWR_PHASE_DIR"/[0-9]*; do printf '%s' "${f##*/}"; return 0; done
}
head_input="$AI_REVIEW_STATE_DIR/$(basename "$(final_of "$HEAD_SHA")" .txt).diff"
reset_state; HOLD="$WORKDIR/hold-1745a"
rpid="$(held_review "$HOLD")" || bad "#1745 the held review published no phase record"
rrun="$(ps -o ppid= -p "$rpid" 2>/dev/null | tr -d ' ')"
check "#1745 control: the held review's input is there while it runs" "yes" "$([ -e "$head_input" ] && echo yes)"
kill -KILL "$rrun" "$rpid" 2>/dev/null
hang_wait 'gone_pid "$rpid" && gone_pid "$rrun"' || bad "#1745 the killed review was still running"
check "#1745 control: with its runner killed too, the input is left" "yes" "$([ -e "$head_input" ] && echo yes)"
prr start --dir "$REPO" --sha "$BASE_SHA" >/dev/null
check_eq "#1745 the next review to start sweeps the input of a reviewer that is gone" "no" "$([ -e "$head_input" ] && echo yes || echo no)"
: > "$HOLD"
reset_state; HOLD="$WORKDIR/hold-1745b"
rpid="$(held_review "$HOLD")" || bad "#1745 the second held review published no phase record"
rm -f "$(final_of "$BASE_SHA")"*
prr start --dir "$REPO" --sha "$BASE_SHA" >/dev/null
check "#1745 a running reviewer's input survives another review's sweep" "yes" "$([ -e "$head_input" ] && echo yes)"
rrun="$(ps -o ppid= -p "$rpid" 2>/dev/null | tr -d ' ')"
kill -KILL "$rrun" 2>/dev/null
hang_wait 'gone_pid "$rrun"' || bad "#1745 the runner was still running"
kill -TERM "$rpid" 2>/dev/null
hang_wait 'gone_pid "$rpid"' || bad "#1745 the reviewer did not stop on SIGTERM"
hang_wait '[ ! -e "$head_input" ]'
check_eq "#1745 a reviewer stopped with SIGTERM removes its own input" "no" "$([ -e "$head_input" ] && echo yes || echo no)"
: > "$HOLD"
INT_INPUT="$WORKDIR/int-1745.diff"; : > "$INT_INPUT"
python3 - "$DIR/lib/ai-review-run.py" "$INT_INPUT" > "$WORKDIR/int-1745.out" 2>&1 <<'PY'
import importlib.util, signal, subprocess, sys
child = (
    "import importlib.util, os, signal, sys\n"
    "spec = importlib.util.spec_from_file_location('arr', sys.argv[1])\n"
    "m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)\n"
    "m.remove_input_when_stopped(sys.argv[2])\n"
    "os.kill(os.getpid(), signal.SIGINT)\n"
    "print('survived')\n"
)
p = subprocess.run([sys.executable, "-c", child, sys.argv[1], sys.argv[2]], capture_output=True,
                   preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
print(p.returncode)
PY
check_eq "#1745 a reviewer stopped with SIGINT dies of it" "-2" "$(head -1 "$WORKDIR/int-1745.out")"
check_eq "#1745 and removes its own input" "no" "$([ -e "$INT_INPUT" ] && echo yes || echo no)"

reset_state
NOCLAUDE="$(path_without noclaude claude)"
out="$(PATH="$NOCLAUDE" bash "$LIB" check --dir "$REPO" --sha "$HEAD_SHA" 2>&1)"; rc=$?
check_eq "no claude refuses" "1" "$rc"
check "naming what is missing" "could not run" "$out"
check "and which tool" "claude" "$out"
check "a review that could not run is in the outcome ledger too" $'\tcould-not-run\t' "$(cat "$AI_REVIEW_STATE_DIR/pr-reviews.tsv" 2>/dev/null)"

reset_state
NOPY="$(path_without nopy 'python3*' python)"
out="$(PATH="$NOPY" bash "$LIB" check --dir "$REPO" --sha "$HEAD_SHA" 2>&1)"; rc=$?
check_eq "no python3 refuses" "1" "$rc"
check "naming python3" "python3" "$out"
check_eq "and no reviewer was started without its interpreter" "0" "$(calls)"

reset_state
out="$(PR_REVIEW_MAX_BYTES=10 prr start --dir "$REPO" --sha "$HEAD_SHA")"
out="$(PR_REVIEW_MAX_BYTES=10 prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "a branch over the size cap refuses" "1" "$rc"
check "saying it is too large, with its size" "too large" "$out"
check_eq "and no reviewer ran" "0" "$(calls)"

reset_state
out="$(prr check --dir "$REPO" --sha "$BASE_SHA")"; rc=$?
check_eq "a head with nothing on it beyond the base is allowed" "0" "$rc"
check "and says the diff was empty" "empty" "$out"

for flag in --dir --sha --base-ref --pr; do
  bash "$LIB" check "$flag" >"$WORKDIR/trail.out" 2>&1 &
  pid=$!
  hang_wait '! kill -0 "$pid" 2>/dev/null'
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; bad "$flag given last hangs instead of being refused"
  else
    wait "$pid"; check_eq "$flag given last is a usage error" "64" "$?"
  fi
done
bash "$LIB" check --dir "$REPO" --pr feat/sync >/dev/null 2>&1
check_eq "#1161 a --pr that is not a number is a usage error" "64" "$?"

prv_result
