#!/usr/bin/env bash
# Every send goes through a sync pull request that merges itself once its tests pass, and a send
# that has not landed is reported (claude-config#4675).
#
# main's ruleset requires the tested commit status, which only the tests workflow's fan in posts,
# and only the admin role may bypass it, so a Mac whose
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
#   7. Once the fan in's check, suite, passes (another check passing first is not enough) the next run
#      merges it with a merge commit, keeping every commit and its message, and deletes its branch;
#      a run inside a Claude session leaves the merge to the watcher and records nothing as stuck.
#   8. A pull request still open past two hours is reported by stuck and the session notice.
#   9. A crash between the push and the pull request: said loudly, and the next run opens exactly
#      one pull request without pushing again.
#  10. A gh failure reading or merging the pull request is said, never swallowed.
#  11. main moving while a pull request is open does not push it again, and it still merges.
#  12. Two runs at once open one pull request, and a pull request open for the branch that this clone
#      has no record of is used rather than opened again.
#  13. While a sync pull request is open, every timer wake of the change watcher ticks, so a run comes
#      to merge it without an edit on this Mac.
#  14. A pull request that failed is sent again once this clone has taken main in, so it is retested.
#  15. A pull request closed without merging is said, and its commits go out in a new one.
#  16. Two clones on one Mac each send through their own branch; a record that cannot be written is
#      said.
#  17. A send over an untested main whose commits the pull request already holds says nothing sent.
#  18. A pull request that conflicts with main is reported at once.
#  19. A push on the pull request route says where the commits went, never "Pushed.".
#  20. A SYNC_SEND_ROUTE naming no route is said once a run.
#  21. A call to GitHub that does not answer is bounded by SYNC_PR_TIMEOUT, said as that, and never
#      read as an answer: not as no pull request open, and not as merged.
#  22. A sync branch whose state cannot be read is said as that, not as a push git refused.
#
# Everything is a fixture: CLAUDE_HOME and SYNC_REPO are throwaways, the shared repo is a bare repo
# on disk with a pre-receive hook playing main's ruleset, and gh is a stand in that records every
# call and keeps its pull requests in a file. Nothing here reaches GitHub or this Mac's own config.
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
HOOK="$HERE/../payload/hooks/sync-stuck-notice.sh"
. "$HERE/../payload/hooks/lib/shared-turn.sh" || {
  echo "FAIL: $(basename "$0"): lib/shared-turn.sh is missing, so the other Mac's turn cannot be played."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
other(){
  ( SHARED_TURN_HOST=other-mac
    st_open acme/widgets "$WB" "$WORK/other-mac" || exit 2
    st_load "$WORK/other-mac/lease" || true
    case "$1" in
      take) st_take "${2:-$(date +%s)}" "#9 from the other Mac" 600 3600 ;;
      leave) st_leave ;;
    esac; rc=$?
    st_save "$WORK/other-mac/lease"; st_close; exit "$rc" )
}
waiter(){
  ( SHARED_TURN_HOST=other-mac
    st_open acme/widgets "$WB" "$WORK/other-mac-waiter" || exit 2
    case "$1" in
      ask) st_take "$(date +%s)" "#5 from the other Mac" 1200 3600 ;;
      stop) st_read "$(date +%s)" 0 && st_place_leave ;;
    esac; rc=$?
    st_close; exit "$rc" )
}
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite cannot wait on a condition."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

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
# Every run here is outside a Claude session unless a case says otherwise.
unset CLAUDECODE

# ---- the shared repo, with main's ruleset played by a pre-receive hook ----
WB="$WORK/bare.git"; git init -q --bare -b main "$WB"
PUSHES="$WORK/pushes"; : > "$PUSHES"
cat > "$WB/hooks/pre-receive" <<HOOKEOF
#!/usr/bin/env bash
refused=0
while read -r old new ref; do
  if [ -f "$WORK/ruleset-on" ] && [ "\$ref" = refs/heads/main ]; then refused=1; fi
done
if [ -f "$WORK/refuse-other" ]; then
  echo "error: the remote refused this update for a reason of its own" >&2
  exit 1
fi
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
# A call GitHub never answers: exec, so the process a time limit ends is the one that hangs.
if [ -f "$WORK/gh-hang-\$1-\${2:-}" ]; then exec sleep 30; fi
arg(){ local want="\$1"; shift; while [ \$# -gt 0 ]; do if [ "\$1" = "\$want" ]; then printf '%s' "\${2:-}"; return 0; fi; shift; done; return 1; }
case "\$1" in
  api)
    case " \$* " in
      *"/contents/.claude/drafts-until-turn.json "*)
        if [ -f "$WORK/dut-fail" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
        if [ -f "$WORK/dut" ]; then echo "A new release of gh is available" >&2; cat "$WORK/dut"; exit 0; fi
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      *" -X DELETE "*)
        for a in "\$@"; do case "\$a" in repos/*/git/refs/heads/*) ref="refs/heads/\${a#*/git/refs/heads/}" ;; esac; done
        git -C "$WB" rev-parse -q --verify "\$ref" >/dev/null || { echo "gh: Reference does not exist (HTTP 422)" >&2; exit 1; }
        git -C "$WB" update-ref -d "\$ref"; exit 0 ;;
    esac
    sha=""
    for a in "\$@"; do case "\$a" in repos/*/commits/*/check-runs) sha="\${a#*/commits/}"; sha="\${sha%%/*}" ;; esac; done
    # One run per check name, the newest state of each; a commit nothing was said of is still running.
    case " \$* " in
      *@tsv*) awk -v s="\$sha" '\$1 == s { n = (\$3 == "" ? "suite" : \$3); if (!(n in v)) o[++k] = n; v[n] = \$2 } END { if (!k) print "suite\tin_progress"; for (i = 1; i <= k; i++) print o[i] "\t" v[o[i]] }' "$GSTATES" ;;
      *) awk -v s="\$sha" '\$1 == s { n = (\$3 == "" ? "suite" : \$3); if (!(n in v)) o[++k] = n; v[n] = \$2 } END { if (!k) print "in_progress"; for (i = 1; i <= k; i++) print v[o[i]] }' "$GSTATES" ;;
    esac
    exit 0 ;;
  pr)
    case "\$2" in
      list)
        h="\$(arg --head "\$@")"
        awk -v h="\$h" '\$2 == h && \$3 == "OPEN" { print \$1 }' "$GPRS"; exit 0 ;;
      create)
        h="\$(arg --head "\$@")"
        n=\$(( \$(wc -l < "$GPRS") + 1 ))
        printf '%s %s OPEN -\n' "\$n" "\$h" >> "$GPRS"
        case " \$* " in *" --draft "*) echo "\$n" >> "$WORK/drafts" ;; esac
        printf 'https://github.com/acme/widgets/pull/%s\n' "\$n"; exit 0 ;;
      ready)
        n="\$3"
        if [ -f "$WORK/gh-fail-pr-ready" ]; then cat "$WORK/gh-fail-pr-ready" >&2; exit 1; fi
        grep -vx "\$n" "$WORK/drafts" > "$WORK/drafts.new" 2>/dev/null; mv "$WORK/drafts.new" "$WORK/drafts"
        case " \$* " in *" --undo "*) echo "\$n" >> "$WORK/drafts" ;; esac
        exit 0 ;;
      view)
        n="\$3"
        line="\$(awk -v n="\$n" '\$1 == n' "$GPRS")"
        [ -n "\$line" ] || { echo "GraphQL: Could not resolve to a PullRequest with the number of \$n." >&2; exit 1; }
        h="\$(printf '%s' "\$line" | awk '{print \$2}')"; s="\$(printf '%s' "\$line" | awk '{print \$3}')"
        if [ "\$s" = OPEN ]; then oid="\$(git -C "$WB" rev-parse "refs/heads/\$h")"; else oid="\$(printf '%s' "\$line" | awk '{print \$4}')"; fi
        case " \$* " in
          *mergeable*)
            mg=MERGEABLE
            if [ "\$s" = OPEN ] && ! git -C "$WB" merge-tree --write-tree refs/heads/main "\$oid" >/dev/null 2>&1; then mg=CONFLICTING; fi
            dr=false; grep -qx "\$n" "$WORK/drafts" 2>/dev/null && dr=true
            printf '%s %s %s %s\n' "\$s" "\$oid" "\$mg" "\$dr" ;;
          *) printf '%s %s\n' "\$s" "\$oid" ;;
        esac
        exit 0 ;;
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
ci(){ printf '%s %s %s\n' "$1" "$2" "${3:-suite}" >> "$GSTATES"; }   # $1 = commit  $2 = its check state  [$3 = the check, suite]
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
check "and does not blame a shared repo that moved" "! grep -q 'moved' <<< \"\$o2\"" "$o2"
s2="$(stuck A SYNC_SEND_ROUTE=direct)"
check "stuck names the rules as the cause, at once, since waiting does not clear it" \
  "line_has \"\$s2\" 'sending' \"GitHub's rules\" '1 commit'" "$s2"
check "and not a shared repo that moved" "! grep -q 'moved' <<< \"\$s2\"" "$s2"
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
  "! grep -q 'moved while' <<< \"\$o2s\" && ! grep -q 'moved while' <<< \"\$s2s\"" "$o2s
---
$s2s"

# ---- 3. the send goes to this Mac's sync branch and one pull request ----
m3="$(main_tip)"
o3="$(run A sync SYNC_SEND_ROUTE=pr)"
BA="$(git -C "$RA" config --get claude-sync.prBranch 2>/dev/null || echo sync/mac-A)"
check "the waiting commits go up to this Mac's own sync branch" "[ \"\$(branch_tip $BA)\" = \"\$(git -C '$RA' rev-parse HEAD)\" ]" "$o3"
check "(control) the shared repo's record of pushes counted that push, so a count that stays put below is a push not made" \
  "[ \"\$(pushes_to $BA)\" = 1 ]" "$(cat "$PUSHES")"
check "one pull request is opened for it, against main" \
  "[ \"\$(pr_count)\" = 1 ] && [ \"\$(gh_count 'pr create')\" = 1 ] && grep -q -- '--base main' '$GCALLS' && grep -q -- '--head $BA' '$GCALLS'" "$o3
$(cat "$GCALLS")"
check "main is not pushed to" "[ \"\$(main_tip)\" = '$m3' ]" "$o3"
check "the run says it sent the commits through the pull request, in the words a later run must not repeat" \
  "line_has \"\$o3\" 'Sent through' 'pull request #1'" "$o3"
check "the run says where the commits went and that the pull request merges itself" \
  "line_has \"\$o3\" 'pull request #1' '$BA' 'merges'" "$o3"
s3="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck stops naming the rules once a send got through to the pull request" \
  "! grep -q \"GitHub's rules\" <<< \"\$s3\"" "$s3"
rm -f "$WORK/ruleset-on"
edit B bnote 'B, whose pushes the rules would let through'
o3b="$(run B sync SYNC_SEND_ROUTE=pr)"
BB="$(git -C "$RB" config --get claude-sync.prBranch 2>/dev/null || echo sync/mac-B)"
check "a Mac the rules would let through sends the same way: its own sync branch and pull request, never main" \
  "[ -n \"\$(branch_tip $BB)\" ] && [ \"\$(main_tip)\" = '$m3' ] && [ \"\$(pr_count)\" = 2 ]" "$o3b"
touch "$WORK/ruleset-on"

# ---- 4. run twice: nothing new, nothing pushed, nothing opened ----
p4="$(pushes_to $BA)"
o4="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a second run with nothing new opens no second pull request" \
  "[ \"\$(gh_count 'pr create')\" = 2 ] && [ \"\$(pr_count)\" = 2 ]" "$o4"
check "and pushes nothing, so the tests already running are not started again" "[ \"\$(pushes_to $BA)\" = '$p4' ]" "$o4"
check "and says the commits wait in the pull request, rather than that it sent them" \
  "line_has \"\$o4\" 'wait in sync pull request #1' && ! grep -q 'Sent through' <<< \"\$o4\"" "$o4"

# ---- 5. a second send while it is open adds to it ----
edit A third 'third edit'
o5="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a second send adds to the open pull request's branch" \
  "[ \"\$(branch_tip $BA)\" = \"\$(git -C '$RA' rev-parse HEAD)\" ]" "$o5"
check "and opens no other" "[ \"\$(gh_count 'pr create')\" = 2 ] && [ \"\$(pr_count)\" = 2 ]" "$o5"

# ---- 6. tests failed: reported, and nothing lost ----
t6="$(branch_tip $BA)"; ci "$t6" failure
o6="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a run reports the pull request whose tests failed" "line_has \"\$o6\" 'pull request #1' 'failed'" "$o6"
s6="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck reports it, with the reason and how to look at it" \
  "line_has \"\$s6\" 'sync-pr-failed' '#1' 'failed' 'gh pr checks 1 --repo acme/widgets'" "$s6"
check "nothing is lost: the commits are in the clone and on the branch, and main has none of them" \
  "[ \"\$(branch_tip $BA)\" = '$t6' ] && git -C '$RA' merge-base --is-ancestor '$t6' HEAD && ! git -C '$WB' merge-base --is-ancestor '$t6' main && [ \"\$(gh_count 'pr merge')\" = 0 ]" "$o6"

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
t7="$(branch_tip $BA)"
check "(fixture) the fix went into the same pull request" "[ \"\$t7\" = \"\$(git -C '$RA' rev-parse HEAD)\" ] && [ \"\$(pr_count)\" = 2 ]" "$o7a"
# Another check passing is not the required one: deal finishes before suite has a verdict.
ci "$t7" success deal
o7d="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a pull request whose other checks passed is not merged before its suite check passes" \
  "[ \"\$(gh_count 'pr merge')\" = 0 ] && [ \"\$(awk -F '\t' 'NR == 1 { print \$5 }' '$RA/.sync-pr')\" = open ]" "$o7d
$(cat "$RA/.sync-pr")"
ci "$t7" success
# Inside a Claude session gh is the session's guard, whose merge gates may refuse; played here by a
# merge that fails. The session leaves the merge to the watcher, so nothing is refused or reported.
printf 'merge-gate: this merge is refused in a session\n' > "$WORK/gh-fail-pr-merge"
o7s="$(run A sync SYNC_SEND_ROUTE=pr CLAUDECODE=1)"
rm -f "$WORK/gh-fail-pr-merge"
check "a run inside a Claude session does not try the merge" "[ \"\$(gh_count 'pr merge')\" = 0 ]" "$o7s"
check "and says the watcher merges it" "line_has \"\$o7s\" 'pull request #1' 'passed its tests' 'watcher'" "$o7s"
s7s="$(stuck A SYNC_SEND_ROUTE=pr)"
check "and nothing is recorded or reported as stuck for it" \
  "[ \"\$(awk -F '\t' 'NR == 1 { print \$5 }' '$RA/.sync-pr')\" = open ] && ! grep -q 'sync-pr' <<< \"\$s7s\"" "$s7s
$(cat "$RA/.sync-pr")"
o7="$(run A sync SYNC_SEND_ROUTE=pr)"
check "the run after the tests pass merges it, as a merge commit, only at the commit that passed" \
  "grep -q -- \"pr merge 1 --repo acme/widgets --merge --match-head-commit $t7\" '$GCALLS'" "$o7
$(cat "$GCALLS")"
check "every commit it carried is on main, under its own message" \
  "git -C '$WB' merge-base --is-ancestor '$t7' main && [ \"\$(grep -c '^sync from' <<< \"\$(git -C '$WB' log --format=%s main)\")\" -ge 4 ]" "$(git -C "$WB" log --oneline main)"
check "its branch is deleted" "[ -z \"\$(branch_tip $BA)\" ]" "$o7"
check "and the run says it merged" "line_has \"\$o7\" 'pull request #1' 'merged'" "$o7"
s7="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck has nothing more to say about it" "! grep -q -E 'sync-pr|sending' <<< \"\$s7\"" "$s7"
n7="$(notice s6)"
check "and the session told of the failure hears that it has cleared" "line_has \"\$n7\" 'pull request' 'merged'" "$n7"
run A sync SYNC_SEND_ROUTE=pr >/dev/null
check "and the clone that sent it is level with main afterwards" "[ \"\$(unsent '$RA')\" = 0 ]" "$(git -C "$RA" log --oneline -5)"

# ---- 8. open past two hours: reported ----
edit A fifth 'waits a long time'
run A sync SYNC_SEND_ROUTE=pr >/dev/null
check "(fixture) a new pull request is open for it" "[ \"\$(pr_count)\" = 3 ] && [ -f '$RA/.sync-pr' ]" "$(cat "$GPRS")"
s8a="$(stuck A SYNC_SEND_ROUTE=pr)"
check "a pull request open for less than two hours is not reported" "! grep -q 'sync-pr' <<< \"\$s8a\"" "$s8a"
now8="$(date +%s)"
awk -F '\t' -v OFS='\t' -v t="$(( now8 - 7300 ))" 'NR == 1 { $4 = t } { print }' "$RA/.sync-pr" > "$RA/.sync-pr.new" && mv "$RA/.sync-pr.new" "$RA/.sync-pr"
s8="$(stuck A SYNC_SEND_ROUTE=pr)"
check "one open past two hours is, saying how long and why it has not merged" \
  "line_has \"\$s8\" 'sync-pr-waiting' '#3' 'has not merged'" "$s8"
n8="$(notice s8)"
check "and a session starting now is told" "line_has \"\$n8\" 'pull request #3' 'has not merged'" "$n8"
ci "$(branch_tip $BA)" success
run A sync SYNC_SEND_ROUTE=pr >/dev/null

# ---- 9. a crash between the push and the pull request ----
printf 'HTTP 502: Bad Gateway (https://api.github.com/graphql)\n' > "$WORK/gh-fail-pr-create"
edit A sixth 'crash before the pull request'
o9="$(run A sync SYNC_SEND_ROUTE=pr)"
p9="$(pushes_to $BA)"
check "a pull request that could not be opened is said, with gh's own words" \
  "line_has \"\$o9\" 'pull request' 'could not be opened' 'HTTP 502'" "$o9"
check "(fixture) the branch went up and no pull request is open" "[ -n \"\$(branch_tip $BA)\" ] && [ \"\$(pr_count)\" = 3 ]" "$o9"
s9="$(stuck A SYNC_SEND_ROUTE=pr)"
check "stuck says the commits are not sent and why" "line_has \"\$s9\" 'could not be opened'" "$s9"
n9="$(notice s9)"
check "and a session starting now is told at once, since waiting does not open it" "line_has \"\$n9\" 'could not be opened'" "$n9"
rm -f "$WORK/gh-fail-pr-create"
o9b="$(run A sync SYNC_SEND_ROUTE=pr)"
check "the next run opens exactly one pull request" "[ \"\$(pr_count)\" = 4 ]" "$o9b
$(cat "$GPRS")"
check "without pushing the branch again" "[ \"\$(pushes_to $BA)\" = '$p9' ]" "$o9b"

# ---- 10. a gh failure reading or merging is said ----
printf 'error connecting to api.github.com\n' > "$WORK/gh-fail-pr-view"
o10="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a pull request whose state could not be read is said, with gh's words" \
  "line_has \"\$o10\" 'pull request #4' 'could not be read' 'error connecting'" "$o10"
rm -f "$WORK/gh-fail-pr-view"
t10="$(branch_tip $BA)"; ci "$t10" success
printf 'GraphQL: Pull request is in clean status, but the merge was refused (mergePullRequest)\n' > "$WORK/gh-fail-pr-merge"
o10b="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a merge GitHub refused is said, with gh's words" "line_has \"\$o10b\" 'pull request #4' 'refused' 'merge was refused'" "$o10b"
s10="$(stuck A SYNC_SEND_ROUTE=pr)"
check "and stuck reports it until it merges" "line_has \"\$s10\" 'sync-pr-failed' '#4'" "$s10"
rm -f "$WORK/gh-fail-pr-merge"

# ---- 11. main moves while a pull request is open ----
edit B bfix 'B again'
o11f1="$(run B sync SYNC_SEND_ROUTE=pr)"
ci "$(branch_tip $BB)" success
o11f2="$(run B sync SYNC_SEND_ROUTE=pr)"
mainlog11="$(git -C "$WB" log --format=%s main)"
check "(fixture) B's pull request merged and moved main" "[ -z \"\$(branch_tip $BB)\" ] && line_has \"\$mainlog11\" '$BB'" "$o11f1
---
$o11f2"
ci "$t10" in_progress
p11="$(pushes_to $BA)"
o11="$(run A sync SYNC_SEND_ROUTE=pr)"
check "taking in the moved main does not push the open pull request again" "[ \"\$(pushes_to $BA)\" = '$p11' ]" "$o11"
check "(fixture) A took B's change in" "[ -f '$HA/skills/bfix/SKILL.md' ]" "$o11"
ci "$t10" success
# Run as the watcher's tick, whose CI gate takes in only tested commits: B's merge has passed, and the
# merge this run makes of A's pull request is still being tested.
ci "$(main_tip)" success
o11b="$(run A sync SYNC_SEND_ROUTE=pr SYNC_IN_WATCH=1)"
check "and it still merges once its tests pass" "git -C '$WB' merge-base --is-ancestor '$t10' main && [ -z \"\$(branch_tip $BA)\" ]" "$o11b"
check "and the copies this clone holds of what just merged are not refused as an overlap with it" \
  "! grep -q 'were not sent, because they touch' <<< \"\$o11b\"" "$o11b"

# ---- 12. two runs at once open one pull request ----
edit A seventh 'two runs at once'
creates12="$(gh_count 'pr create')"
run A sync SYNC_SEND_ROUTE=pr > "$WORK/o12a" &
pid12=$!
run A sync SYNC_SEND_ROUTE=pr > "$WORK/o12b"
wait "$pid12"
check "two runs at once open one pull request between them" \
  "[ \"\$(gh_count 'pr create')\" = \"\$(( creates12 + 1 ))\" ] && [ \"\$(awk '\$2 == \"$BA\" && \$3 == \"OPEN\"' '$GPRS' | wc -l | tr -d ' ')\" = 1 ]" \
  "$(cat "$WORK/o12a" "$WORK/o12b" "$GPRS")"

# The lock above keeps the two runs apart, so the row that holds the pull request to one is this: a
# pull request open for the branch that this clone has no record of, as a run that crashed after
# opening it leaves, is found and used rather than opened again.
pr12="$(awk -v b="$BA" '$2 == b && $3 == "OPEN" { print $1 }' "$GPRS")"
rm -f "$RA/.sync-pr"
edit A eighth 'the record of the pull request was lost'
creates12b="$(gh_count 'pr create')"
o12c="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a pull request open for the branch with no record of it here is used, not opened again" \
  "[ -n '$pr12' ] && [ \"\$(gh_count 'pr create')\" = '$creates12b' ] && [ \"\$(awk -F '\t' 'NR == 1 { print \$1 }' '$RA/.sync-pr')\" = '$pr12' ]" "$o12c
$(cat "$GPRS")"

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
hang_wait '[ ! -f "$RA/.sync-lock/pid" ]' || true
check "(fixture) the two runs above have let go of the lock" "[ ! -f '$RA/.sync-lock/pid' ]"
check "(fixture) a sync pull request is open as the watcher starts" "[ -f '$RA/.sync-pr' ]" "$(cat "$GPRS")"
views13="$(gh_count 'pr view')"
watch_until sync-pr "$WORK/w13.out"
w13="$(cat "$WORK/w13.out")"
check "a timer wake with a sync pull request open ticks, and the log says why" \
  "line_has \"\$w13\" 'woke on its timer' 'sync pull request' && [ \"\$(awk -F '\t' 'NR == 1 { print \$2 }' '$RA/.watch-idle')\" = sync-pr ]" "$w13"
check "and the tick asked GitHub whether it can merge" "[ \"\$(gh_count 'pr view')\" -gt '$views13' ]" "$w13"

# ---- 14. a pull request that failed is tested again once this clone has taken main in ----
# A pull request's run tests it merged with main as main was then, so one that went red over what
# main held stays red until it is sent again: content that only moved onto the new main is sent.
spr_state(){ awk -F '\t' 'NR == 1 { print $5 }' "$1/.sync-pr" 2>/dev/null; }   # $1 = clone
t14="$(branch_tip "$BA")"; ci "$t14" failure
run A sync SYNC_SEND_ROUTE=pr >/dev/null
check "(fixture) A's pull request failed its tests" "[ \"\$(spr_state '$RA')\" = failed ]" "$(cat "$RA/.sync-pr")"
edit B bnew 'B while A is red'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
ci "$(branch_tip "$BB")" success
run B sync SYNC_SEND_ROUTE=pr >/dev/null
ci "$(main_tip)" success
p14="$(pushes_to "$BA")"
o14="$(run A sync SYNC_SEND_ROUTE=pr)"
check "(fixture) A took B's change in" "[ -f '$HA/skills/bnew/SKILL.md' ]" "$o14"
check "a pull request that failed is sent again on top of the new main, so its tests run again" \
  "[ \"\$(pushes_to '$BA')\" -gt '$p14' ] && [ \"\$(spr_state '$RA')\" = open ] && git -C '$WB' merge-base --is-ancestor main '$BA'" "$o14
$(cat "$RA/.sync-pr")"

# ---- 15. a pull request closed without merging is said, and its commits go out in a new one ----
n15="$(awk -F '\t' 'NR == 1 { print $1 }' "$RA/.sync-pr")"
awk -v n="$n15" '$1 == n { $3 = "CLOSED" } { print }' "$GPRS" > "$GPRS.new" && mv "$GPRS.new" "$GPRS"
prs15="$(pr_count)"
o15="$(run A sync SYNC_SEND_ROUTE=pr)"
check "a sync pull request closed without merging is said" "line_has \"\$o15\" \"#$n15\" 'closed without merging'" "$o15"
check "and the commits it carried go out in a new one" \
  "[ \"\$(pr_count)\" = \"\$(( prs15 + 1 ))\" ] && [ \"\$(awk -F '\t' 'NR == 1 { print \$1 }' '$RA/.sync-pr')\" = \"\$(( prs15 + 1 ))\" ]" "$o15
$(cat "$GPRS")"

# ---- 16. two clones on one Mac each send through their own branch ----
RC="$WORK/repoC"; git clone -q "$WB" "$RC" 2>/dev/null
HC="$WORK/homeC"; mkdir -p "$HC/skills"; echo '{"hooks":{}}' > "$HC/settings.json"
runC(){ env CLAUDE_HOME="$HC" SYNC_REPO="$RC" SYNC_HOSTNAME=mac-A SYNC_SEND_ROUTE=pr "$@" bash "$SCRIPT" sync 2>&1; }
runC >/dev/null
mkdir -p "$HC/skills/conly"; printf -- '---\nname: conly\ndescription: conly\n---\nonly in the second clone\n' > "$HC/skills/conly/SKILL.md"
ta16="$(branch_tip "$BA")"
o16="$(runC)"
BC="$(git -C "$RC" config --get claude-sync.prBranch 2>/dev/null || echo sync/mac-A)"
check "a second clone on the same Mac sends through a branch of its own" "[ '$BC' != '$BA' ] && [ -n \"\$(branch_tip '$BC')\" ]" "$o16"
check "and leaves the first clone's pull request branch as it was" "[ \"\$(branch_tip '$BA')\" = '$ta16' ]" "$o16
$(tail -3 "$PUSHES")"
# A record that cannot be written is said: without it no tick comes for the pull request.
rm -f "$RC/.sync-pr"; mkdir "$RC/.sync-pr"
printf -- '---\nname: conly\ndescription: conly\n---\nonly in the second clone, again\n' > "$HC/skills/conly/SKILL.md"
o16w="$(runC)"
rmdir "$RC/.sync-pr"
check "a record of the pull request that cannot be written is said" "line_has \"\$o16w\" 'could not be written'" "$o16w"

# ---- 17. a send over an untested main that finds its commits already in the pull request ----
edit B bthird 'on main and still being tested'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
ci "$(branch_tip "$BB")" success
run B sync SYNC_SEND_ROUTE=pr >/dev/null
edit A a17 'sent over an untested main'
o17a="$(run A sync SYNC_SEND_ROUTE=pr SYNC_IN_WATCH=1)"
check "(fixture) the watcher's send went over the untested main into the pull request" "line_has \"\$o17a\" 'Sent on top'" "$o17a"
rm -f "$RA/.sent-over-untested"
p17="$(pushes_to "$BA")"
o17="$(run A sync SYNC_SEND_ROUTE=pr SYNC_IN_WATCH=1)"
check "a send whose commits the pull request already holds pushes nothing and does not say it sent them" \
  "[ \"\$(pushes_to '$BA')\" = '$p17' ] && ! grep -q 'Sent on top' <<< \"\$o17\"" "$o17"

# ---- 17b. a push refused for a reason other than GitHub's rules, over an untested main ----
# The words rows 2 and 11 must not see, printed where they belong.
edit A a17b 'sent while the shared repo refuses'
: > "$WORK/refuse-other"
o18b="$(run A sync SYNC_SEND_ROUTE=pr SYNC_IN_WATCH=1)"
rm -f "$WORK/refuse-other"
check "a push refused for another reason while sending over an untested main says the shared repo moved while it was sent" \
  "line_has \"\$o18b\" 'not sent' 'moved while'" "$o18b"

# ---- 18. a pull request that conflicts with main is reported at once ----
# GitHub runs no checks on a pull request it cannot merge, so without this it would wait for ever.
# B adds the same skill another way and merges first; that merge is still being tested, so A's
# watcher run does not take it in, and A's pull request now conflicts with main.
edit B a17 'added on the other Mac the other way'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
ci "$(branch_tip "$BB")" success
run B sync SYNC_SEND_ROUTE=pr >/dev/null
o18="$(run A sync SYNC_SEND_ROUTE=pr SYNC_IN_WATCH=1)"
check "(fixture) B's version of the skill is on main" "grep -q 'other way' <<< \"\$(git -C '$WB' show main:payload/skills/a17/SKILL.md 2>/dev/null)\"" "$o18"
check "a sync pull request that conflicts with main is reported as stuck, with why" \
  "[ \"\$(spr_state '$RA')\" = conflict ] && line_has \"\$o18\" 'conflicts'" "$o18
$(cat "$RA/.sync-pr")"
s18="$(stuck A SYNC_SEND_ROUTE=pr)"
check "and stuck says so at once, with what to run" "line_has \"\$s18\" 'sync-pr-failed' 'conflicts' 'claude-sync sync'" "$s18"
check "and the watcher's send over the untested main names the files both change, in the words row 11 must not see" \
  "line_has \"\$o18\" 'were not sent, because they touch' 'a17'" "$o18"


# ---- 19. a push on the pull request route says where the commits went, never "Pushed." ----
run B sync SYNC_SEND_ROUTE=pr >/dev/null
edit B b19 'pushed by hand'
o19="$(run B push SYNC_SEND_ROUTE=pr)"
check "a push through the sync pull request says so" "line_has \"\$o19\" 'sync pull request #'" "$o19"
check "and does not claim it pushed to the shared branch" "! grep -qx 'Pushed.' <<< \"\$o19\"" "$o19"

# ---- 20. a SYNC_SEND_ROUTE that names no route is said once a run, however often it is read ----
edit B b20 'a route nobody knows'
o20="$(run B sync SYNC_SEND_ROUTE=sideways)"
check "a route that is neither pr nor direct is said once in the run" \
  "[ \"\$(grep -c 'is neither pr nor direct' <<< \"\$o20\")\" = 1 ]" "$o20"

# ---- 21. a call GitHub does not answer is bounded, said, and never read as an answer ----
# Every one runs while the sync lock is held, so a stalled one would hold every other sync off. The
# limit is set to one second here, and the stand in hangs for thirty.
spr_state_b(){ awk -F '\t' 'NR == 1 { print $5 }' "$RB/.sync-pr" 2>/dev/null; }
run B sync SYNC_SEND_ROUTE=pr >/dev/null
check "(fixture) B has a sync pull request open" "[ -f '$RB/.sync-pr' ]" "$(cat "$GPRS")"
: > "$WORK/gh-hang-pr-view"
o21v="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_TIMEOUT=1)"
rm -f "$WORK/gh-hang-pr-view"
check "a pull request whose state GitHub does not answer for is said as that" \
  "line_has \"\$o21v\" 'did not answer within 1s' && [ \"\$(spr_state_b)\" = unreadable ]" "$o21v
$(cat "$RB/.sync-pr")"
check "and the run let go of the lock" "[ ! -f '$RB/.sync-lock/pid' ]" "$o21v"
edit B b21 'sent while GitHub does not answer the list'
creates21="$(gh_count 'pr create')"; prs21="$(pr_count)"
: > "$WORK/gh-hang-pr-list"
o21l="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_TIMEOUT=1)"
rm -f "$WORK/gh-hang-pr-list"
check "a list of pull requests GitHub does not answer is said, and is never read as none open" \
  "line_has \"\$o21l\" 'did not answer within 1s' && [ \"\$(gh_count 'pr create')\" = '$creates21' ] && [ \"\$(pr_count)\" = '$prs21' ]" "$o21l
$(cat "$GPRS")"
run B sync SYNC_SEND_ROUTE=pr >/dev/null
n21="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
ci "$(branch_tip "$BB")" success
: > "$WORK/gh-hang-pr-merge"
o21m="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_TIMEOUT=1)"
rm -f "$WORK/gh-hang-pr-merge"
check "a merge GitHub does not answer is said as that, and not as merged or refused" \
  "line_has \"\$o21m\" 'did not answer within 1s' && ! grep -q 'merged into main' <<< \"\$o21m\" && [ \"\$(spr_state_b)\" = unreadable ] && [ \"\$(awk -v n='$n21' '\$1 == n { print \$3 }' '$GPRS')\" = OPEN ]" "$o21m
$(cat "$RB/.sync-pr")"
o21n="$(run B sync SYNC_SEND_ROUTE=pr)"
check "and the next run merges it" "line_has \"\$o21n\" \"#$n21\" 'merged into main'" "$o21n"

# ---- 22. the sync branch that cannot be read is said as that, not as a push git refused ----
# Nothing was pushed: where the branch stands is read before the push, and that read failed.
run B sync SYNC_SEND_ROUTE=pr >/dev/null
edit B b22 'sent while the shared repo cannot be reached'
git -C "$RB" remote set-url origin "$WORK/no-such-shared-repo.git"
o22="$(run B push SYNC_SEND_ROUTE=pr)"
git -C "$RB" remote set-url origin "$WB"
check "a sync branch whose state cannot be read is said as the pull request route unreadable, not as a refused push" \
  "line_has \"\$o22\" 'NOT published' 'sync pull request' 'could not be read'" "$o22"

if [ -f "$RB/.sync-pr" ]; then ci "$(branch_tip "$BB")" success; run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null; fi
check "(fixture) B has no sync pull request open" "[ ! -f '$RB/.sync-pr' ]" "$(cat "$GPRS")"
lease_holder(){ git -C "$WB" log -1 --format=%B refs/merge-turn/lease 2>/dev/null | sed -n 's/^holder //p'; }
spr_state_b2(){ awk -F '\t' 'NR == 1 { print $5 }' "$RB/.sync-pr" 2>/dev/null; }
printf '{"enabled": true}' > "$WORK/dut"
edit B b23 'sent where drafts wait for their turn'
o23="$(run B sync SYNC_SEND_ROUTE=pr)"
n23="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
check "R9: where drafts wait for their turn, a sync pull request opens as a draft" \
  "grep -q -- '^pr create .* --draft' '$GCALLS' && grep -qx '$n23' '$WORK/drafts'" "$o23
$(grep 'pr create' "$GCALLS")"
other take
o23w="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "R9: while the other Mac holds the turn both Macs share, the draft is not marked ready" \
  "[ \"\$(gh_count 'pr ready')\" = 0 ] && [ \"\$(spr_state_b2)\" = waiting-turn ] && [ \"\$(lease_holder)\" = '#9 from the other Mac' ]" "$o23w
$(cat "$RB/.sync-pr")"
check "R9: and the run says who holds it" "line_has \"\$o23w\" 'turn both Macs share' '#9 from the other Mac'" "$o23w"
s23="$(stuck B SYNC_SEND_ROUTE=pr)"
check "R9: a sync pull request waiting for the turn is not reported as failed" "! grep -q 'sync-pr-failed' <<< \"\$s23\"" "$s23"
awk -F '\t' -v OFS='\t' -v t="$(( $(date +%s) - 3 * 3600 ))" 'NR == 1 { $4 = t } { print }' "$RB/.sync-pr" > "$RB/.sync-pr.new" && mv "$RB/.sync-pr.new" "$RB/.sync-pr"
s23l="$(stuck B SYNC_SEND_ROUTE=pr)"
check "R9: one waiting past two hours is reported as waiting for that turn, naming who holds it" \
  "line_has \"\$s23l\" 'sync-pr-waiting' 'turn both Macs share' '#9 from the other Mac'" "$s23l"
o23x="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 HOOK_TESTS_RUNNING=1 SYNC_TURN_NOW=$(( $(date +%s) + 700 )))"
check "R2: a lease the other Mac stopped renewing is taken over once it lapses, and the draft marked ready" \
  "[ \"\$(lease_holder)\" = 'sync from mac-B #$n23' ] && grep -q -- '^pr ready $n23' '$GCALLS' && ! grep -qx '$n23' '$WORK/drafts'" "$o23x
$(cat "$GCALLS" | tail -5)"
check "R9: and the run says it took the turn" "line_has \"\$o23x\" 'Took the turn both Macs share'" "$o23x"
ci "$(branch_tip "$BB")" cancelled
o23c="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "R9: the draft's canceled suite just after it is marked ready is waited past, not reported as failed" \
  "[ \"\$(spr_state_b2)\" = turn ] && [ \"\$(lease_holder)\" = 'sync from mac-B #$n23' ]" "$o23c
$(cat "$RB/.sync-pr")"
ci "$(branch_tip "$BB")" in_progress
: > "$WORK/refuse-other"
o23f="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
rm -f "$WORK/refuse-other"
check "M1: a renewal that could not be written keeps the record of holding the turn, and says why" \
  "[ -f '$RB/.sync-pr-turn' ] && [ \"\$(spr_state_b2)\" = unreadable ] && [ \"\$(lease_holder)\" = 'sync from mac-B #$n23' ]" "$o23f
$(cat "$RB/.sync-pr")"
o23f2="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "M1: and the next run renews its own lease rather than waiting on itself" \
  "[ \"\$(spr_state_b2)\" = turn ] && [ \"\$(lease_holder)\" = 'sync from mac-B #$n23' ] && ! line_has \"\$o23f2\" 'waits for the turn'" "$o23f2
$(cat "$RB/.sync-pr")"
ci "$(branch_tip "$BB")" failure
o23r="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "R9: a sync pull request that fails at its turn gives the turn back and is a draft again" \
  "[ \"\$(spr_state_b2)\" = failed ] && [ -z \"\$(lease_holder)\" ] && grep -qx '$n23' '$WORK/drafts'" "$o23r
$(cat "$RB/.sync-pr")"
edit B b23b 'the fix, sent while the other Mac holds the turn'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
other take
ci "$(branch_tip "$BB")" success
merges23="$(gh_count 'pr merge')"
o23g="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "R9: a sync pull request whose tests passed does not merge while the other Mac holds the turn" \
  "[ \"\$(gh_count 'pr merge')\" = '$merges23' ] && [ \"\$(spr_state_b2)\" = waiting-turn ]" "$o23g
$(cat "$RB/.sync-pr")"
other leave
o23s="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 CLAUDECODE=1)"
check "R9: a run inside a Claude session never takes the turn or marks the draft ready" \
  "[ -z \"\$(lease_holder)\" ] && grep -qx '$n23' '$WORK/drafts' && [ \"\$(gh_count 'pr merge')\" = '$merges23' ]" "$o23s"
printf '%s\n%s\n' "- - 1800 1000 1000 1111111111111111111111111111111111111111" "sync from mac-B #$n23" > "$RB/.sync-pr-turn"
t23now="$(date +%s)"; o23t="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 HOOK_TESTS_RUNNING= SYNC_TURN_NOW=1000)"
check "R9: the next run takes the turn and marks it ready, merging nothing yet" \
  "[ \"\$(lease_holder)\" = 'sync from mac-B #$n23' ] && ! grep -qx '$n23' '$WORK/drafts' && [ \"\$(gh_count 'pr merge')\" = '$merges23' ]" "$o23t"
check "n2: a try that never landed is said to be no longer the lease on GitHub, never taken over by another" \
  "line_has \"\$o23t\" 'is no longer the one on GitHub' && ! line_has \"\$o23t\" 'another took it over'" "$o23t"
t23since="$(git -C "$WB" log -1 --format=%B refs/merge-turn/lease 2>/dev/null | sed -n 's/^since //p')"
check "c1: without the test marker the sync's injected clock is ignored, so the lease carries the real time" \
  "[ -n '$t23since' ] && [ '$t23since' -ge '$t23now' ]" "since $t23since, the run started at $t23now"
o23m="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "R9: once its tests pass holding the turn it merges, and gives the turn back" \
  "line_has \"\$o23m\" \"#$n23\" 'merged into main' && [ -z \"\$(lease_holder)\" ] && [ ! -f '$RB/.sync-pr-turn' ]" "$o23m"
edit B b23q 'sent while a run on the other Mac is first in line'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
n23q="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
other take; waiter ask
o23h="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "#5935: while the holder's lease runs, the wait names the holder and when its lease lapses" \
  "line_has \"\$o23h\" '#9 from the other Mac on other-mac holds' 'lease lapses at' ' ET'" "$o23h"
o23l="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 HOOK_TESTS_RUNNING=1 SYNC_TURN_NOW=$(( $(date +%s) + 700 )))"
check "#5935: once the holder's lease has lapsed, the wait names the run that goes next, never the holder that stopped" \
  "line_has \"\$o23l\" 'goes next to #5 on other-mac' && ! grep -q '#9\|lease lapses' <<< \"\$o23l\"" "$o23l"
other leave
o23q="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "#5935: a sync pull request does not take a free turn ahead of a run that asked first" \
  "[ -z \"\$(lease_holder)\" ] && grep -qx '$n23q' '$WORK/drafts' && [ \"\$(spr_state_b2)\" = waiting-turn ]" "$o23q
$(cat "$RB/.sync-pr")"
check "#5935: and says which run goes next and when its place lapses, naming no holder and no lease" \
  "line_has \"\$o23q\" 'goes next to #5 on other-mac' 'loses its place at' ' ET' && ! grep -q 'waits for the turn .*\( holds \|lease\)' <<< \"\$o23q\"" "$o23q"
check "#5935: and the record says the same" "grep -q 'goes next to #5 on other-mac' '$RB/.sync-pr' && ! grep -q ' holds \|lease' '$RB/.sync-pr'" "$(cat "$RB/.sync-pr")"
waiter stop
other take
check "#5935: its own place is kept between its looks, so a later run of the other Mac waits behind it" "[ -z \"\$(lease_holder)\" ]" "$(git -C "$WB" for-each-ref refs/merge-turn)"
o23q2="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "#5935: and it takes the turn at its next look" "[ \"\$(lease_holder)\" = 'sync from mac-B #$n23q' ]" "$o23q2"
ci "$(branch_tip "$BB")" success
o23q3="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "#5935: then merges, leaving no lease and no place of its own" \
  "line_has \"\$o23q3\" \"#$n23q\" 'merged into main' && [ -z \"\$(lease_holder)\" ] && ! git -C '$WB' for-each-ref refs/merge-turn | grep -q mac-B" "$o23q3
$(git -C "$WB" for-each-ref refs/merge-turn)"
other take; other leave
check "(fixture) the line is empty again" "[ -z \"\$(git -C '$WB' for-each-ref refs/merge-turn)\" ]" "$(git -C "$WB" for-each-ref refs/merge-turn)"
line_of_b(){ git -C "$WB" for-each-ref --format='%(refname)' refs/merge-turn/line | grep mac-B; }
edit B b23w 'sent, then closed while it waits for the turn'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
n23w="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
other take
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
check "(fixture) the sync pull request waits in line, holding no lease" "[ -n \"\$(line_of_b)\" ] && [ ! -f '$RB/.sync-pr-turn' ]" "$(git -C "$WB" for-each-ref refs/merge-turn)"
awk -v n="$n23w" -v h="$(branch_tip "$BB")" '$1 == n { $3 = "CLOSED"; $4 = h } { print }' "$GPRS" > "$GPRS.new" && mv "$GPRS.new" "$GPRS"
o23v="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "#5948: a sync pull request closed while it waits gives up its place in line at once" \
  "! grep -q '_${n23w}_' <<< \"\$(line_of_b)\"" "$o23v
$(git -C "$WB" for-each-ref refs/merge-turn)"
check "#5948: and says so" "line_has \"\$o23v\" '#$n23w' 'gave up its place in line'" "$o23v"
check "#5948: leaving the other Mac's lease alone" "[ \"\$(lease_holder)\" = '#9 from the other Mac' ]" "$(lease_holder)"
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
n23x="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
check "(fixture) the pull request that replaced it waits in line" "grep -q '_${n23x}_' <<< \"\$(line_of_b)\"" "$(git -C "$WB" for-each-ref refs/merge-turn)"
awk -v n="$n23x" '$1 == n { $3 = "CLOSED" } { print }' "$GPRS" > "$GPRS.new" && mv "$GPRS.new" "$GPRS"
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
o23y="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
n23y="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
check "#5948: one closed before a send saw it leaves no place under its number for the next to wait in" \
  "[ '$n23y' != '$n23x' ] && [ \"\$(line_of_b | grep -c .)\" = 1 ] && grep -q '_${n23y}_' <<< \"\$(line_of_b)\"" "$o23y
$(git -C "$WB" for-each-ref refs/merge-turn)"
other leave
edit B b23c 'sent while the switch cannot be read'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
ci "$(branch_tip "$BB")" success
: > "$WORK/dut-fail"
merges23u="$(gh_count 'pr merge')"
o23u="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
rm -f "$WORK/dut-fail"
check "R9: a drafts switch that cannot be read merges nothing and says so" \
  "[ \"\$(gh_count 'pr merge')\" = '$merges23u' ] && [ \"\$(spr_state_b2)\" = unreadable ] && line_has \"\$o23u\" 'drafts switch'" "$o23u"
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
rm -f "$WORK/dut"
check "(fixture) the last one merged once the switch read again" "[ ! -f '$RB/.sync-pr' ] && [ -z \"\$(lease_holder)\" ]" "$(cat "$GPRS")"
printf '{"enabled": true}' > "$WORK/dut"
edit B b23d 'sent as a draft, then the switch is turned off'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
n23d="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
check "(fixture) it opened as a draft" "grep -qx '$n23d' '$WORK/drafts'" "$(cat "$GPRS")"
other take
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
other leave
check "(fixture) it waits in line" "[ -n \"\$(line_of_b)\" ]" "$(git -C "$WB" for-each-ref refs/merge-turn)"
rm -f "$WORK/dut"
ci "$(branch_tip "$BB")" cancelled
printf 'cut short\n' > "$RB/.sync-pr-turn"
o23o="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "M2: with the switch off, a draft sync pull request is marked ready, taking no turn" \
  "! grep -qx '$n23d' '$WORK/drafts' && [ -z \"\$(lease_holder)\" ] && line_has \"\$o23o\" 'marked ready'" "$o23o
$(cat "$RB/.sync-pr")"
check "#5948: and one waiting when the switch went off gives up its place in line" "[ -z \"\$(line_of_b)\" ] && line_has \"\$o23o\" '#$n23d' 'gave up its place in line'" "$o23o
$(git -C "$WB" for-each-ref refs/merge-turn)"
check "b: a lease record that cannot be read is said to be unread, never given back" \
  "line_has \"\$o23o\" 'could not be read, so nothing was given back' && ! line_has \"\$o23o\" 'Gave back the turn' && [ ! -f '$RB/.sync-pr-turn' ]" "$o23o"
o23o1="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "M2: and the skipped suite read just after is waited past, not reported as failed" \
  "[ \"\$(spr_state_b2)\" != failed ]" "$o23o1
$(cat "$RB/.sync-pr")"
ci "$(branch_tip "$BB")" success
o23o2="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0)"
check "M2: and it merges once its tests pass" "line_has \"\$o23o2\" \"#$n23d\" 'merged into main'" "$o23o2"
printf '{"enabled": true}' > "$WORK/dut"
edit B b23e 'fails at its turn, seen from a session'
run B sync SYNC_SEND_ROUTE=pr >/dev/null
n23e="$(awk -F '\t' 'NR == 1 { print $1 }' "$RB/.sync-pr")"
run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 >/dev/null
check "(fixture) it holds the turn and was marked ready" "[ \"\$(lease_holder)\" = 'sync from mac-B #$n23e' ] && ! grep -qx '$n23e' '$WORK/drafts'" "$(cat "$RB/.sync-pr")"
ci "$(branch_tip "$BB")" failure
o23e="$(run B sync SYNC_SEND_ROUTE=pr SYNC_PR_ASK_EVERY=0 CLAUDECODE=1)"
check "m6: a failure read inside a Claude session gives the turn back and makes it a draft again" \
  "[ \"\$(spr_state_b2)\" = failed ] && [ -z \"\$(lease_holder)\" ] && grep -qx '$n23e' '$WORK/drafts'" "$o23e
$(cat "$RB/.sync-pr")"
rm -f "$WORK/dut"

# ---- where the writes landed (L322) ----
check "the records are in the fixture clones, never this checkout" \
  "[ ! -e '$HERE/../.sync-pr' ] && [ ! -e '$HERE/../.send-push-refused' ]"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
