#!/usr/bin/env bash
# Every rebase and pull claude-sync runs names the branch it takes in, so no setting and no other
# fetch in the clone can give it a second one (claude-config#4986).
#
# git pull takes what to combine from FETCH_HEAD, which every fetch in the clone rewrites: a fetch
# running at the same moment leaves a second line marked for merge there, and the pull stops with
# "Cannot rebase onto multiple branches". That is how two runs at once in tests/test-sync-send-pr.sh
# failed on CI. A bare git pull also takes what to combine from branch.<name>.merge, where a second
# entry does the same.
#
# Both are planted on the clone a watcher runs from: a second branch.main.merge entry, and a
# reference-transaction hook that writes a second line marked for merge into FETCH_HEAD whenever a
# ref transaction commits, which a fetch does, as a fetch alongside would. The hook runs cat and
# printf only and ends by itself. A plain git pull in that clone is checked to be refused first, so
# the plant is known to be real on the git this runs on. Then every receive is walked:
#   1. a typed pull, which fast forwards;
#   2. a sync that rebases this Mac's commit onto the shared head the other Mac moved;
#   3. a watcher tick that takes in only the older commit whose tests passed, while this Mac's edit
#      goes up over the untested head;
#   4. the tick after, which adopts what went up over the untested head, then takes the head in.
# Then every fetch a sync and a status make in that clone is logged, to check none can leave a second
# line for another run's pull: each holds the sync lock or writes no FETCH_HEAD.
#
# The closing line names the git and the system it ran on, since CI's git is not this Mac's.
#
# Everything is a fixture: CLAUDE_HOME and SYNC_REPO are throwaways, the shared repo is a bare repo
# on disk, and gh is a stand in that answers each commit's check state from a file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-named-upstream.XXXXXX")"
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
export SYNC_REPO_SLUG="acme/widgets" SYNC_SEND_ROUTE=direct
unset CLAUDECODE

# ---- the shared repo, the other Mac's clone, and the watcher's clone ----
WB="$WORK/bare.git"; git init -q --bare -b main "$WB"
RA="$WORK/repoA"; git clone -q "$WB" "$RA" 2>/dev/null
RB="$WORK/repoB"; git clone -q "$WB" "$RB" 2>/dev/null
HA="$WORK/homeA"; mkdir -p "$HA/skills"; echo '{"hooks":{}}' > "$HA/settings.json"
HB="$WORK/homeB"; mkdir -p "$HB/skills"; echo '{"hooks":{}}' > "$HB/settings.json"
# A gh that answers each commit with the state recorded for it (the last line for a commit wins), and
# in_progress for a commit nothing was recorded for.
GBIN="$WORK/bin"; mkdir -p "$GBIN"
STATES="$WORK/ci-states"; : > "$STATES"
cat > "$GBIN/gh" <<'STUB'
#!/usr/bin/env bash
sha=""
for a in "$@"; do
  case "$a" in repos/*/commits/*/check-runs) sha="${a#*/commits/}"; sha="${sha%%/*}" ;; esac
done
st="$(awk -v s="$sha" '$1 == s { v = $2 } END { print v }' "$NU_STATES" 2>/dev/null)"
printf '%s\n' "${st:-in_progress}"
STUB
chmod +x "$GBIN/gh"

mkskill(){   # $1 = path to a SKILL.md  $2 = body line
  mkdir -p "$(dirname "$1")"
  printf -- '---\nname: %s\ndescription: a fixture skill for the suite\n---\n%s\n' "$(basename "$(dirname "$1")")" "$2" > "$1"
}
ci(){ printf '%s %s\n' "$1" "$2" >> "$STATES"; }   # $1 = commit  $2 = its check state
publish(){   # $1 = skill  $2 = body -> a commit lands on the shared main with git alone; the new head is printed
  git -C "$RA" fetch -q origin 2>/dev/null
  git -C "$RA" reset -q --hard origin/main
  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"
  git -C "$RA" add "payload/skills/$1/SKILL.md"
  git -C "$RA" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "add the $1 skill"
  # Taken into the shared repo by a fetch there rather than pushed, the same commit landing either way.
  git -C "$WB" fetch -q "$RA" refs/heads/main:refs/heads/main 2>/dev/null
  git -C "$WB" rev-parse main
}
run(){   # $1 = A or B  $2 = command  [env assignments...] -> stdout and stderr
  local mac="$1" cmd="$2" h="$HA" r="$RA"
  shift 2
  [ "$mac" = B ] && { h="$HB"; r="$RB"; }
  env NU_STATES="$STATES" SYNC_GH="$GBIN/gh" CLAUDE_HOME="$h" SYNC_REPO="$r" SYNC_HOSTNAME="mac-$mac" "$@" bash "$SCRIPT" "$cmd" 2>&1
}
runs_has(){ grep -q "$2" "$HB/skills/$1/SKILL.md" 2>/dev/null; }   # $1 = skill  $2 = text Mac B runs
shared_has(){   # $1 = skill  $2 = text -> does the shared repo's main hold it
  local body; body="$(git -C "$WB" show "main:payload/skills/$1/SKILL.md" 2>/dev/null || true)"
  case "$body" in *"$2"*) return 0 ;; *) return 1 ;; esac
}
two_upstreams(){ grep -q 'multiple branches' <<< "$1"; }   # $1 = output
at_shared_head(){ [ "$(git -C "$RB" rev-parse HEAD)" = "$(git -C "$WB" rev-parse main)" ]; }

mkskill "$HA/skills/base/SKILL.md" 'base'
run A sync >/dev/null
run B sync >/dev/null
BASE="$(git -C "$WB" rev-parse main)"

# ---- the plant ----
git -C "$WB" update-ref refs/heads/upstream-decoy "$BASE"
git -C "$RB" config --add branch.main.merge refs/heads/upstream-decoy
cat > "$RB/.git/hooks/reference-transaction" <<HOOKEOF
#!/bin/sh
# Stands in for a second fetch in this clone writing FETCH_HEAD at the same moment.
cat > /dev/null
[ "\$1" = committed ] || exit 0
printf '%s\t\tbranch upstream-decoy of %s\n' "$BASE" "$WB" >> "$RB/.git/FETCH_HEAD"
exit 0
HOOKEOF
chmod +x "$RB/.git/hooks/reference-transaction"
ctl_rebase="$(git -C "$RB" pull --rebase -q origin main 2>&1)"
ctl_ff="$(git -C "$RB" pull --ff-only -q 2>&1)"
check "(fixture) B has the base, and a plain git pull --rebase in its clone is refused as two upstreams" \
  "runs_has base 'base' && two_upstreams \"\$ctl_rebase\"" "$ctl_rebase"
check "(fixture) and so is a plain git pull --ff-only, from the second branch.main.merge" \
  "two_upstreams \"\$ctl_ff\"" "$ctl_ff"

# ---- 1. a typed pull ----
c1="$(publish first 'N1')"
o1="$(run B pull)"
check "a typed pull takes in the shared main with a second upstream planted" \
  "runs_has first 'N1' && [ \"\$(git -C '$RB' rev-parse HEAD)\" = '$c1' ] && ! two_upstreams \"\$o1\"" "$o1"

# ---- 2. a sync that rebases this Mac's commit ----
publish second 'N2' >/dev/null
mkskill "$HB/skills/mine/SKILL.md" 'M1'
o2="$(run B sync)"
check "a sync rebases this Mac's commit onto the shared head with a second upstream planted" \
  "runs_has second 'N2' && shared_has mine 'M1' && shared_has second 'N2' && at_shared_head && ! two_upstreams \"\$o2\"" "$o2"

# ---- 3. a watcher tick while the head is still being tested ----
ci "$(git -C "$WB" rev-parse main)" success
c3="$(publish third 'N3, its tests passed')"
c4="$(publish fourth 'N4, still being tested')"
ci "$c3" success
mkskill "$HB/skills/mine/SKILL.md" 'M2'
o3="$(run B sync SYNC_IN_WATCH=1)"
check "a tick takes in only the commit whose tests passed, with a second upstream planted" \
  "runs_has third 'N3' && [ ! -e '$HB/skills/fourth/SKILL.md' ] && git -C '$RB' merge-base --is-ancestor '$c3' HEAD && ! git -C '$RB' merge-base --is-ancestor '$c4' HEAD && ! two_upstreams \"\$o3\"" "$o3"
check "and this Mac's edit went up over the untested head" \
  "shared_has mine 'M2' && shared_has fourth 'N4' && [ -f '$RB/.sent-over-untested' ]" "$o3"

# ---- 4. the tick after, once the head has passed ----
ci "$c4" success
ci "$(git -C "$WB" rev-parse main)" success
o4="$(run B sync SYNC_IN_WATCH=1)"
check "the tick after adopts what went up and takes in the shared head, with a second upstream planted" \
  "runs_has fourth 'N4' && runs_has mine 'M2' && [ ! -f '$RB/.sent-over-untested' ] && at_shared_head && ! two_upstreams \"\$o4\"" "$o4"

# ---- 5. no fetch in the clone can leave a second line for somebody else's pull ----
# A git on PATH ahead of the real one notes, for every fetch in B's clone, whether the sync lock was
# held and whether the fetch writes FETCH_HEAD, then runs the real git. A fetch that holds neither
# guard is one that can land in the middle of another run's receive, as the end of run fetch did.
REALGIT="$(command -v git)"
WRAP="$WORK/git-wrap"; mkdir -p "$WRAP"
cat > "$WRAP/git" <<WRAPEOF
#!/bin/sh
case " \$* " in
  *" -C $RB fetch "*)
    if [ -d "$RB/.sync-lock" ]; then held=locked; else held=unlocked; fi
    case " \$* " in *" --no-write-fetch-head "*) fh=no-fetch-head ;; *) fh=fetch-head ;; esac
    printf '%s %s %s\n' "\$held" "\$fh" "\$*" >> "\$NU_FETCHES" ;;
esac
exec "$REALGIT" "\$@"
WRAPEOF
chmod +x "$WRAP/git"
unguarded(){ grep '^unlocked fetch-head ' "$1" 2>/dev/null; }   # $1 = a fetch log

publish fifth 'N5' >/dev/null
ci "$(git -C "$WB" rev-parse main)" success
now5="$(date +%s)"
printf '1 %s %s %s %s\n' "$now5" "$now5" "$now5" 'the fixture' > "$RB/.behind-skips"
F5="$WORK/fetches-sync"; : > "$F5"
o5="$(run B sync PATH="$WRAP:$PATH" NU_FETCHES="$F5")"
check "a sync that ends caught up clears the record of skipped sends" \
  "runs_has fifth 'N5' && [ ! -e '$RB/.behind-skips' ]" "$o5"
check "and every fetch it made in its clone held the lock or wrote no FETCH_HEAD, the one at its end included" \
  "[ -s '$F5' ] && [ -z \"\$(unguarded '$F5')\" ]" "$(cat "$F5")
$o5"
F6="$WORK/fetches-status"; : > "$F6"
o6="$(run B status PATH="$WRAP:$PATH" NU_FETCHES="$F6")"
# Status takes no lock by design, so its fetch is logged unlocked; a status that began taking the
# lock would log it locked and fail here.
check "status still fetches without the lock, and that fetch writes no FETCH_HEAD" \
  "grep -q '^unlocked no-fetch-head ' '$F6' && [ -z \"\$(unguarded '$F6')\" ]" "$(cat "$F6")
$o6"

echo ""
echo "git $("$REALGIT" --version 2>/dev/null | awk '{print $3}') on $(uname -s)"
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
