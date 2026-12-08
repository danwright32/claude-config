#!/usr/bin/env bash
# Every send goes through a sync pull request that merges itself once its tests pass, and a send
# that has not landed is reported (claude-config#4675).
#
# main's ruleset requires the suite check and only the admin role may bypass it, so a Mac whose
# GitHub account has write and not admin had every direct push of a sync commit refused with GH013,
# while `claude-sync stuck` blamed a shared repo that moved, and then said nothing at all.
#
# This suite holds:
#   1. Which route a clone sends by is derived from where origin points: GitHub sends through a pull
#      request, anything else (every fixture) pushes.
#   2. A push GitHub's rules refuse is named as that, by the send and by stuck, and stuck keeps
#      saying it while the commits are unsent, whatever a later run printed.
#   3. A send pushes this Mac's commits to its own sync branch and opens one pull request for them;
#      main is never pushed to, on a Mac the rules refuse or one they would let through.
#   4. Run twice: a second run with nothing new pushes nothing and opens nothing.
#   5. A second send while the pull request is open adds to it.
#   6. A pull request whose tests failed is reported, by the run and by stuck and the session notice,
#      and nothing is lost.
#   7. Once the tests pass the next run merges it with a merge commit, keeping every commit and its
#      message, and deletes its branch.
#   8. A pull request still open past two hours is reported by stuck and the session notice.
#   9. A crash between the push and the pull request: said loudly, and the next run opens exactly
#      one pull request without pushing again.
#  10. A gh failure reading or merging the pull request is said, never swallowed.
#  11. main moving while a pull request is open does not push it again, and it still merges.
#  12. Two runs at once open one pull request.
#  13. While a sync pull request is open, every timer wake of the change watcher ticks, so a run comes
#      to merge it without an edit on this Mac.
#
# Everything is a fixture: CLAUDE_HOME and SYNC_REPO are throwaways, the shared repo is a bare repo
# on disk with a pre-receive hook playing main's ruleset, and gh is a stand in that records every
# call and keeps its pull requests in a file. Nothing here reaches GitHub or this Mac's own config.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
HOOK="$HERE/../payload/hooks/sync-stuck-notice.sh"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,25p' | sed 's/^/    /'
  fi
  return 0
}
# Every pattern on ONE line of the output, so two halves of different sentences cannot pass it.
line_has(){   # $1 = output  $2.. = fixed strings
  local cur="$1" p
  [ -n "$cur" ] || return 1
  shift
  for p in "$@"; do cur="$(printf '%s\n' "$cur" | grep -F -- "$p")" || return 1; done
  [ -n "$cur" ]
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-send-pr.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_CLONE_REGISTRY="$WORK/clone-registry"; : > "$SYNC_CLONE_REGISTRY"
export SYNC_ZSHRC="$WORK/zshrc" SYNC_HOLD_FILE="$WORK/hold" SYNC_RETIRED_FILE="$WORK/retired"
export SYNC_WATCH_PID_FILE="$WORK/watch.pid" SYNC_LAUNCHAGENTS="$WORK/no-agents"
export SYNC_RECONCILE_RETRY=0
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_NOTIFY=1
export SYNC_REPO_SLUG="acme/widgets"
# Asked on every run here; the real default spaces the asks out.
export SYNC_PR_ASK_EVERY=0

# ---- the shared repo, with main's ruleset played by a pre-receive hook ----
WB="$WORK/bare.git"; git init -q --bare -b main "$WB"
PUSHES="$WORK/pushes"; : > "$PUSHES"
cat > "$WB/hooks/pre-receive" <<HOOKEOF
#!/usr/bin/env bash
refused=0
while read -r old new ref; do
  if [ -f "$WORK/ruleset-on" ] && [ "\$ref" = refs/heads/main ]; then refused=1; fi
done
if [ "\$refused" = 1 ]; then
  echo "error: GH013: Repository rule violations found for refs/heads/main." >&2
  echo "- Required status check \"suite\" is expected." >&2
  exit 1
fi
exit 0
HOOKEOF
cat > "$WB/hooks/post-receive" <<HOOKEOF
#!/usr/bin/env bash
while read -r old new ref; do printf '%s %s\n' "\$ref" "\$new" >> "$PUSHES"; done
exit 0
HOOKEOF
chmod +x "$WB/hooks/pre-receive" "$WB/hooks/post-receive"
pushes_to(){ grep -c "^refs/heads/$1 " "$PUSHES" 2>/dev/null || true; }   # $1 = branch

# ---- gh: pull requests kept in a file, check states per commit, every call recorded ----
GBIN="$WORK/bin"; mkdir -p "$GBIN"
GSTATES="$WORK/ci-states"; : > "$GSTATES"
GCALLS="$WORK/gh-calls"; : > "$GCALLS"
GPRS="$WORK/prs"; : > "$GPRS"   # "<number> <head branch> <OPEN|MERGED|CLOSED> <head when merged, or ->"
cat > "$GBIN/gh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$GCALLS"
f="$WORK/gh-fail-\$1-\${2:-}"
if [ -f "\$f" ]; then cat "\$f" >&2; exit 1; fi
arg(){ local want="\$1"; shift; while [ \$# -gt 0 ]; do if [ "\$1" = "\$want" ]; then printf '%s' "\${2:-}"; return 0; fi; shift; done; return 1; }
case "\$1" in
  api)
    case " \$* " in
      *" -X DELETE "*)
        for a in "\$@"; do case "\$a" in repos/*/git/refs/heads/*) ref="refs/heads/\${a#*/git/refs/heads/}" ;; esac; done
        git -C "$WB" rev-parse -q --verify "\$ref" >/dev/null || { echo "gh: Reference does not exist (HTTP 422)" >&2; exit 1; }
        git -C "$WB" update-ref -d "\$ref"; exit 0 ;;
    esac
    sha=""
    for a in "\$@"; do case "\$a" in repos/*/commits/*/check-runs) sha="\${a#*/commits/}"; sha="\${sha%%/*}" ;; esac; done
    st="\$(awk -v s="\$sha" '\$1 == s { v = \$2 } END { print v }' "$GSTATES")"
    printf '%s\n' "\${st:-in_progress}"; exit 0 ;;
  pr)
    case "\$2" in
      list)
        h="\$(arg --head "\$@")"
        awk -v h="\$h" '\$2 == h && \$3 == "OPEN" { print \$1 }' "$GPRS"; exit 0 ;;
      create)
        h="\$(arg --head "\$@")"
        n=\$(( \$(wc -l < "$GPRS") + 1 ))
        printf '%s %s OPEN -\n' "\$n" "\$h" >> "$GPRS"
        printf 'https://github.com/acme/widgets/pull/%s\n' "\$n"; exit 0 ;;
      view)
        n="\$3"
        line="\$(awk -v n="\$n" '\$1 == n' "$GPRS")"
        [ -n "\$line" ] || { echo "GraphQL: Could not resolve to a PullRequest with the number of \$n." >&2; exit 1; }
        h="\$(printf '%s' "\$line" | awk '{print \$2}')"; s="\$(printf '%s' "\$line" | awk '{print \$3}')"
        if [ "\$s" = OPEN ]; then oid="\$(git -C "$WB" rev-parse "refs/heads/\$h")"; else oid="\$(printf '%s' "\$line" | awk '{print \$4}')"; fi
        printf '%s %s\n' "\$s" "\$oid"; exit 0 ;;
      merge)
        n="\$3"; want="\$(arg --match-head-commit "\$@")"
        case " \$* " in *" --merge "*) ;; *) echo "this fixture merges only with --merge" >&2; exit 1 ;; esac
        line="\$(awk -v n="\$n" '\$1 == n && \$3 == "OPEN"' "$GPRS")"
        [ -n "\$line" ] || { echo "Pull request #\$n is not open" >&2; exit 1; }
        h="\$(printf '%s' "\$line" | awk '{print \$2}')"
        tip="\$(git -C "$WB" rev-parse "refs/heads/\$h")"
        [ "\$tip" = "\$want" ] || { echo "Head branch was modified. Review and try the merge again." >&2; exit 1; }
        tree="\$(git -C "$WB" merge-tree --write-tree refs/heads/main "\$tip")" || { echo "Pull request is not mergeable" >&2; exit 1; }
        m="\$(git -C "$WB" -c user.name=GitHub -c user.email=noreply@example.invalid commit-tree "\$tree" -p refs/heads/main -p "\$tip" -m "Merge pull request #\$n from acme/\$h")"
        git -C "$WB" update-ref refs/heads/main "\$m"
        awk -v n="\$n" -v t="\$tip" '\$1 == n { \$3 = "MERGED"; \$4 = t } { print }' "$GPRS" > "$GPRS.new" && mv "$GPRS.new" "$GPRS"
        if [ -f "$WORK/gh-deletes-branch" ]; then git -C "$WB" update-ref -d "refs/heads/\$h"; fi
        exit 0 ;;
    esac ;;
esac
echo "fixture gh: unhandled call: \$*" >&2
exit 1
STUB
chmod +x "$GBIN/gh"
export SYNC_GH="$GBIN/gh"
ci(){ printf '%s %s\n' "$1" "$2" >> "$GSTATES"; }   # $1 = commit  $2 = its check state
gh_count(){ grep -c -- "$1" "$GCALLS" 2>/dev/null || true; }   # $1 = text in a call
pr_count(){ awk 'END { print NR }' "$GPRS"; }

# ---- two Macs ----
RA="$WORK/repoA"; git clone -q "$WB" "$RA" 2>/dev/null
RB="$WORK/repoB"; git clone -q "$WB" "$RB" 2>/dev/null
HA="$WORK/homeA"; mkdir -p "$HA/skills/base"; echo '{"hooks":{}}' > "$HA/settings.json"
HB="$WORK/homeB"; mkdir -p "$HB/skills"; echo '{"hooks":{}}' > "$HB/settings.json"
printf -- '---\nname: base\ndescription: base\n---\nbase\n' > "$HA/skills/base/SKILL.md"
edit(){   # $1 = A or B  $2 = skill  $3 = body
  local h="$HA"; [ "$1" = B ] && h="$HB"
  mkdir -p "$h/skills/$2"
  printf -- '---\nname: %s\ndescription: %s\n---\n%s\n' "$2" "$2" "$3" > "$h/skills/$2/SKILL.md"
}
run(){   # $1 = A or B  $2 = command  [env assignments...] -> stdout and stderr
  local mac="$1" cmd="$2" h="$HA" r="$RA" host=mac-A
  shift 2
  [ "$mac" = B ] && { h="$HB"; r="$RB"; host=mac-B; }
  env CLAUDE_HOME="$h" SYNC_REPO="$r" SYNC_HOSTNAME="$host" "$@" bash "$SCRIPT" "$cmd" 2>&1
}
stuck(){ run "$1" stuck "${@:2}"; }
main_tip(){ git -C "$WB" rev-parse refs/heads/main; }
branch_tip(){ git -C "$WB" rev-parse -q --verify "refs/heads/$1" 2>/dev/null || true; }
unsent(){ git -C "$1" rev-list --count '@{upstream}..HEAD' 2>/dev/null; }   # $1 = clone

# The fixture's starting point: both Macs synced through the plain push this fixture's origin gets.
run A sync >/dev/null; run B sync >/dev/null

# ---- 1. the route comes from where origin points ----
SLUGR="$WORK/slugrepo"; git init -q "$SLUGR"
route_of(){   # $1 = origin url -> the route the tool derives
  git -C "$SLUGR" remote remove origin 2>/dev/null || true
  git -C "$SLUGR" remote add origin "$1"
  SYNC_SEND_ROUTE= SYNC_REPO="$SLUGR" CLAUDE_HOME="$HA" bash "$SCRIPT" send-route 2>/dev/null || printf none
}
check "an https GitHub origin sends through a pull request" "[ \"\$(route_of https://github.com/acme/widgets.git)\" = pr ]"
check "an ssh GitHub origin sends through a pull request" "[ \"\$(route_of git@github.com:acme/widgets.git)\" = pr ]"
check "an origin that is not GitHub, where no pull request exists, pushes" "[ \"\$(route_of /some/bare/repo.git)\" = direct ]"

# ---- 2. a push the rules refuse is named as that, and stuck keeps saying it ----
touch "$WORK/ruleset-on"
edit A first 'first edit'
o2="$(run A sync SYNC_SEND_ROUTE=direct)"
check "(fixture) the rules refused the direct push and main did not move" "[ \"\$(unsent '$RA')\" = 1 ]" "$o2"
check "the sync names GitHub's rules as why it was not sent, with the rule they gave" \
  "line_has \"\$o2\" \"GitHub's rules\" 'Required status check \"suite\" is expected'" "$o2"
check "and does not blame a shared repo that moved" "! printf '%s\n' \"\$o2\" | grep -q 'moved'" "$o2"
s2="$(stuck A SYNC_SEND_ROUTE=direct)"
check "stuck names the rules as the cause, at once, since waiting does not clear it" \
  "line_has \"\$s2\" 'sending' \"GitHub's rules\" '1 commit'" "$s2"
check "and not a shared repo that moved" "! printf '%s\n' \"\$s2\" | grep -q 'moved'" "$s2"
o2b="$(run A sync SYNC_SEND_ROUTE=direct)"; o2c="$(run A pull SYNC_SEND_ROUTE=direct)"
s2b="$(stuck A SYNC_SEND_ROUTE=direct)"
check "stuck still says it after a second failed sync and a pull that printed nothing of it" \
  "line_has \"\$s2b\" 'sending' \"GitHub's rules\"" "$s2b
--- sync:
$o2b
--- pull:
$o2c"
edit A second 'second edit'
o2s="$(run A send SYNC_SEND_ROUTE=direct SYNC_IN_WATCH=1)"
s2s="$(stuck A SYNC_SEND_ROUTE=direct)"
check "the watcher's send, refused the same way, is not said to be a shared repo that moved" \
  "! printf '%s\n%s\n' \"\$o2s\" \"\$s2s\" | grep -q 'moved while'" "$o2s
---
$s2s"

# ---- 3. the send goes to this Mac's sync branch and one pull request ----
m3="$(main_tip)"
o3="$(run A sync SYNC_SEND_ROUTE=pr)"
check "the waiting commits go up to this Mac's own sync branch" "[ \"\$(branch_tip sync/mac-A)\" = \"\$(git -C '$RA' rev-parse HEAD)\" ]" "$o3"
check "(control) the shared repo's record of pushes counted that push, so a count that stays put below is a push not made" \
  "[ \"\$(pushes_to sync/mac-A)\" = 1 ]" "$(cat "$PUSHES")"
check "one pull request is opened for it, against main" \
  "[ \"\$(pr_count)\" = 1 ] && [ \"\$(gh_count 'pr create')\" = 1 ] && grep -q -- '--base main' '$GCALLS' && grep -q -- '--head sync/mac-A' '$GCALLS'" "$o3
$(cat "$GCALLS")"
check "main is not pushed to" "[ \"\$(main_tip)\" = '$m3' ]" "$o3"
check "the run says where the commits went and that the pull request merges itself" \
  "line_has \"\$o3\" 'pull request #1' 'sync/mac-A' 'merges'" "$o3"
s3="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck stops naming the rules once a send got through to the pull request" \
  "! printf '%s\n' \"\$s3\" | grep -q \"GitHub's rules\"" "$s3"
rm -f "$WORK/ruleset-on"
edit B bnote 'B, whose pushes the rules would let through'
o3b="$(run B sync SYNC_SEND_ROUTE=pr)"
check "a Mac the rules would let through sends the same way: its own sync branch and pull request, never main" \
  "[ -n \"\$(branch_tip sync/mac-B)\" ] && [ \"\$(main_tip)\" = '$m3' ] && [ \"\$(pr_count)\" = 2 ]" "$o3b"
touch "$WORK/ruleset-on"

# ---- 4. run twice: nothing new, nothing pushed, nothing opened ----
p4="$(pushes_to sync/mac-A)"
o4="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a second run with nothing new opens no second pull request" \
  "[ \"\$(gh_count 'pr create')\" = 2 ] && [ \"\$(pr_count)\" = 2 ]" "$o4"
check "and pushes nothing, so the tests already running are not started again" "[ \"\$(pushes_to sync/mac-A)\" = '$p4' ]" "$o4"
check "and says the commits wait in the pull request, rather than that it sent them" \
  "line_has \"\$o4\" 'wait in sync pull request #1' && ! printf '%s\n' \"\$o4\" | grep -q 'Sent through'" "$o4"

# ---- 5. a second send while it is open adds to it ----
edit A third 'third edit'
o5="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a second send adds to the open pull request's branch" \
  "[ \"\$(branch_tip sync/mac-A)\" = \"\$(git -C '$RA' rev-parse HEAD)\" ]" "$o5"
check "and opens no other" "[ \"\$(gh_count 'pr create')\" = 2 ] && [ \"\$(pr_count)\" = 2 ]" "$o5"

# ---- 6. tests failed: reported, and nothing lost ----
t6="$(branch_tip sync/mac-A)"; ci "$t6" failure
o6="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a run reports the pull request whose tests failed" "line_has \"\$o6\" 'pull request #1' 'failed'" "$o6"
s6="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck reports it, with the reason and how to look at it" \
  "line_has \"\$s6\" 'sync-pr-failed' '#1' 'failed' 'gh pr checks 1 --repo acme/widgets'" "$s6"
check "nothing is lost: the commits are in the clone and on the branch, and main has none of them" \
  "[ \"\$(branch_tip sync/mac-A)\" = '$t6' ] && git -C '$RA' merge-base --is-ancestor '$t6' HEAD && ! git -C '$WB' merge-base --is-ancestor '$t6' main && [ \"\$(gh_count 'pr merge')\" = 0 ]" "$o6"

# ---- the session notice, through the hook every prompt runs ----
mkdir -p "$WORK/agents" "$WORK/hookstate" "$WORK/wrapA"
printf '#!/usr/bin/env bash\nexport SYNC_REPO=%q CLAUDE_HOME=%q SYNC_HOSTNAME=mac-A SYNC_SEND_ROUTE=pr\nexec bash %q "$@"\n' "$RA" "$HA" "$SCRIPT" > "$WORK/wrapA/claude-sync"
chmod +x "$WORK/wrapA/claude-sync"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.watch</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>watch</string>\n</array>\n</dict></plist>\n' "$WORK/wrapA" \
  > "$WORK/agents/com.claudesync.watch.plist"
notice(){   # $1 = session id -> what the session is told
  printf '{"session_id":"%s","transcript_path":"/x/%s.jsonl","cwd":".","prompt":"carry on"}' "$1" "$1" \
    | HOME="$WORK" CLAUDE_HOME="$HA" SYNC_LAUNCHAGENTS="$WORK/agents" CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/hookstate" \
      SYNC_NO_NOTIFY=1 bash "$HOOK" 2>&1
}
n6="$(notice s6)"
check "a session starting now is told the sync pull request failed its tests" "line_has \"\$n6\" 'pull request #1' 'failed'" "$n6"

# ---- 7. tests pass: the next run merges it, keeping every commit, and deletes the branch ----
edit A fourth 'the fix'
o7a="$(run A sync SYNC_SEND_ROUTE=pr)"
t7="$(branch_tip sync/mac-A)"
check "(fixture) the fix went into the same pull request" "[ \"\$t7\" = \"\$(git -C '$RA' rev-parse HEAD)\" ] && [ \"\$(pr_count)\" = 2 ]" "$o7a"
ci "$t7" success
o7="$(run A sync SYNC_SEND_ROUTE=pr)"
check "the run after the tests pass merges it, as a merge commit, only at the commit that passed" \
  "grep -q -- \"pr merge 1 --repo acme/widgets --merge --match-head-commit $t7\" '$GCALLS'" "$o7
$(cat "$GCALLS")"
check "every commit it carried is on main, under its own message" \
  "git -C '$WB' merge-base --is-ancestor '$t7' main && [ \"\$(git -C '$WB' log --format=%s main | grep -c '^sync from')\" -ge 4 ]" "$(git -C "$WB" log --oneline main)"
check "its branch is deleted" "[ -z \"\$(branch_tip sync/mac-A)\" ]" "$o7"
check "and the run says it merged" "line_has \"\$o7\" 'pull request #1' 'merged'" "$o7"
s7="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck has nothing more to say about it" "! printf '%s\n' \"\$s7\" | grep -q -E 'sync-pr|sending'" "$s7"
n7="$(notice s6)"
check "and the session told of the failure hears that it has cleared" "line_has \"\$n7\" 'pull request' 'merged'" "$n7"
run A sync SYNC_SEND_ROUTE=pr >/dev/null
check "and the clone that sent it is level with main afterwards" "[ \"\$(unsent '$RA')\" = 0 ]" "$(git -C "$RA" log --oneline -5)"

# ---- 8. open past two hours: reported ----
edit A fifth 'waits a long time'
run A sync SYNC_SEND_ROUTE=pr >/dev/null
check "(fixture) a new pull request is open for it" "[ \"\$(pr_count)\" = 3 ] && [ -f '$RA/.sync-pr' ]" "$(cat "$GPRS")"
s8a="$(stuck A SYNC_SEND_ROUTE=pr)"
check "a pull request open for less than two hours is not reported" "! printf '%s\n' \"\$s8a\" | grep -q 'sync-pr'" "$s8a"
now8="$(date +%s)"
awk -F '\t' -v OFS='\t' -v t="$(( now8 - 7300 ))" 'NR == 1 { $4 = t } { print }' "$RA/.sync-pr" > "$RA/.sync-pr.new" && mv "$RA/.sync-pr.new" "$RA/.sync-pr"
s8="$(stuck A SYNC_SEND_ROUTE=pr)"
check "one open past two hours is, saying how long and why it has not merged" \
  "line_has \"\$s8\" 'sync-pr-waiting' '#3' 'has not merged'" "$s8"
n8="$(notice s8)"
check "and a session starting now is told" "line_has \"\$n8\" 'pull request #3' 'has not merged'" "$n8"
ci "$(branch_tip sync/mac-A)" success
run A sync SYNC_SEND_ROUTE=pr >/dev/null

# ---- 9. a crash between the push and the pull request ----
printf 'HTTP 502: Bad Gateway (https://api.github.com/graphql)\n' > "$WORK/gh-fail-pr-create"
edit A sixth 'crash before the pull request'
o9="$(run A sync SYNC_SEND_ROUTE=pr)"
p9="$(pushes_to sync/mac-A)"
check "a pull request that could not be opened is said, with gh's own words" \
  "line_has \"\$o9\" 'pull request' 'could not be opened' 'HTTP 502'" "$o9"
check "(fixture) the branch went up and no pull request is open" "[ -n \"\$(branch_tip sync/mac-A)\" ] && [ \"\$(pr_count)\" = 3 ]" "$o9"
s9="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck says the commits are not sent and why" "line_has \"\$s9\" 'sending' 'could not be opened'" "$s9"
rm -f "$WORK/gh-fail-pr-create"
o9b="$(run A sync SYNC_SEND_ROUTE=pr)"
check "the next run opens exactly one pull request" "[ \"\$(pr_count)\" = 4 ]" "$o9b
$(cat "$GPRS")"
check "without pushing the branch again" "[ \"\$(pushes_to sync/mac-A)\" = '$p9' ]" "$o9b"

# ---- 10. a gh failure reading or merging is said ----
printf 'error connecting to api.github.com\n' > "$WORK/gh-fail-pr-view"
o10="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a pull request whose state could not be read is said, with gh's words" \
  "line_has \"\$o10\" 'pull request #4' 'could not be read' 'error connecting'" "$o10"
rm -f "$WORK/gh-fail-pr-view"
t10="$(branch_tip sync/mac-A)"; ci "$t10" success
printf 'GraphQL: Pull request is in clean status, but the merge was refused (mergePullRequest)\n' > "$WORK/gh-fail-pr-merge"
o10b="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a merge GitHub refused is said, with gh's words" "line_has \"\$o10b\" 'pull request #4' 'refused' 'merge was refused'" "$o10b"
s10="$(stuck A SYNC_SEND_ROUTE=pr)"
check "and stuck reports it until it merges" "line_has \"\$s10\" 'sync-pr-failed' '#4'" "$s10"
rm -f "$WORK/gh-fail-pr-merge"

# ---- 11. main moves while a pull request is open ----
edit B bfix 'B again'
o11f1="$(run B sync SYNC_SEND_ROUTE=pr)"
ci "$(branch_tip sync/mac-B)" success
o11f2="$(run B sync SYNC_SEND_ROUTE=pr)"
mainlog11="$(git -C "$WB" log --format=%s main)"
check "(fixture) B's pull request merged and moved main" "[ -z \"\$(branch_tip sync/mac-B)\" ] && line_has \"\$mainlog11\" 'sync/mac-B'" "$o11f1
---
$o11f2"
ci "$t10" in_progress
p11="$(pushes_to sync/mac-A)"
o11="$(run A sync SYNC_SEND_ROUTE=pr)"
check "taking in the moved main does not push the open pull request again" "[ \"\$(pushes_to sync/mac-A)\" = '$p11' ]" "$o11"
check "(fixture) A took B's change in" "[ -f '$HA/skills/bfix/SKILL.md' ]" "$o11"
ci "$t10" success
# Run as the watcher's tick, whose CI gate takes in only tested commits: B's merge has passed, and the
# merge this run makes of A's pull request is still being tested.
ci "$(main_tip)" success
o11b="$(run A sync SYNC_SEND_ROUTE=pr SYNC_IN_WATCH=1)"
check "and it still merges once its tests pass" "git -C '$WB' merge-base --is-ancestor '$t10' main && [ -z \"\$(branch_tip sync/mac-A)\" ]" "$o11b"
check "and the copies this clone holds of what just merged are not refused as an overlap with it" \
  "! printf '%s\n' \"\$o11b\" | grep -q 'were not sent, because they touch'" "$o11b"

# ---- 12. two runs at once open one pull request ----
edit A seventh 'two runs at once'
creates12="$(gh_count 'pr create')"
run A sync SYNC_SEND_ROUTE=pr > "$WORK/o12a" &
pid12=$!
run A sync SYNC_SEND_ROUTE=pr > "$WORK/o12b"
wait "$pid12"
check "two runs at once open one pull request between them" \
  "[ \"\$(gh_count 'pr create')\" = \"\$(( creates12 + 1 ))\" ] && [ \"\$(awk '\$2 == \"sync/mac-A\" && \$3 == \"OPEN\"' '$GPRS' | wc -l | tr -d ' ')\" = 1 ]" \
  "$(cat "$WORK/o12a" "$WORK/o12b" "$GPRS")"

# ---- 13. a sync pull request is open: every timer wake of the watcher ticks, so it can merge ----
# Nothing but a run of claude-sync merges a sync pull request, and a clone whose commits wait in one
# is not level with main, so without this a wake would find nothing to do and the pull request would
# wait for the next edit on this Mac. The watcher runs with a stand in fswatch that reports no change
# and ends once the record the wake writes says what is asked for (a guard, not a wait).
export SYNC_WATCH_LOOP_MAX=100000
watch_until(){   # $1 = the verdict to wait for  $2 = output file
  local want="$1" out="$2" fs="$WORK/fswatch.$RANDOM" since
  since="$(date +%s)"
  cat > "$fs" <<FS
#!/usr/bin/env bash
n=0
while [ "\$n" -lt 600 ]; do
  if awk -F '\t' -v w="$want" -v s="$since" 'NR == 1 && \$2 == w && \$1 >= s { f = 1 } END { exit !f }' "$RA/.watch-idle" 2>/dev/null; then sleep 1; exit 0; fi
  sleep 0.1; n=\$((n + 1))
done
FS
  chmod +x "$fs"
  env SYNC_FSWATCH="$fs" SYNC_WATCH_POLL=1 CLAUDE_HOME="$HA" SYNC_REPO="$RA" SYNC_HOSTNAME=mac-A SYNC_SEND_ROUTE=pr \
    bash "$SCRIPT" watch > "$out" 2>&1 || true
}
wait12=0; while [ -f "$RA/.sync-lock/pid" ] && [ "$wait12" -lt 100 ]; do sleep 0.1; wait12=$((wait12 + 1)); done
check "(fixture) a sync pull request is open as the watcher starts" "[ -f '$RA/.sync-pr' ]" "$(cat "$GPRS")"
views13="$(gh_count 'pr view')"
watch_until sync-pr "$WORK/w13.out"
w13="$(cat "$WORK/w13.out")"
check "a timer wake with a sync pull request open ticks, and the log says why" \
  "line_has \"\$w13\" 'woke on its timer' 'sync pull request' && [ \"\$(awk -F '\t' 'NR == 1 { print \$2 }' '$RA/.watch-idle')\" = sync-pr ]" "$w13"
check "and the tick asked GitHub whether it can merge" "[ \"\$(gh_count 'pr view')\" -gt '$views13' ]" "$w13"

# ---- where the writes landed (L322) ----
check "the records are in the fixture clones, never this checkout" \
  "[ ! -e '$HERE/../.sync-pr' ] && [ ! -e '$HERE/../.send-push-refused' ]"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
