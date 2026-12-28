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
# Then every fetch a sync, a status, a verify and a send held back while behind make in that clone is
# logged, to check none can leave a second line for another run's pull: each holds the sync lock or
# writes no FETCH_HEAD. Then a fetch of the shared repo that fails is said as the shared repo not
# being reached, by a sync and by a typed pull. Last, a head that lands after a run read the shared
# repo is left for the next run, by a typed pull and by a watcher tick (claude-config#5029).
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
# Asked about the commit named, it first has the lander put a newer commit on the shared main, as
# the other Mac's push landing just after this run's test check read its verdict.
if [ -n "${NU_LAND_ON_CHECK:-}" ] && [ "$sha" = "$NU_LAND_ON_CHECK" ]; then "$NU_LANDER" fetch-too; fi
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
# It also notes each count of the commits not yet sent, which the sent stamp and the stuck notice
# read, so their place against the end of run fetch can be checked.
REALGIT="$(command -v git)"
WRAP="$WORK/git-wrap"; mkdir -p "$WRAP"
cat > "$WRAP/git" <<WRAPEOF
#!/bin/sh
case " \$* " in
  *" -C $RB fetch "*)
    if [ -d "$RB/.sync-lock" ]; then held=locked; else held=unlocked; fi
    case " \$* " in *" --no-write-fetch-head "*) fh=no-fetch-head ;; *) fh=fetch-head ;; esac
    printf '%s %s %s\n' "\$held" "\$fh" "\$*" >> "\$NU_FETCHES" ;;
  *" -C $RB rev-list --count @{upstream}..HEAD "*)
    if [ -d "$RB/.sync-lock" ]; then held=locked; else held=unlocked; fi
    printf '%s unsent-count %s\n' "\$held" "\$*" >> "\$NU_FETCHES" ;;
esac
# A run's fetch of the shared repo fails when asked to, as an unreachable repo makes it, and once it
# is over has the lander put a newer commit on the shared main when asked to.
case " \$* " in
  *" -C $RB fetch -q origin ")
    if [ -n "\${NU_FAIL_SHARED:-}" ]; then echo "fatal: unable to access the shared repo (fixture)" >&2; exit 128; fi
    if [ -n "\${NU_LAND_AFTER_FETCH:-}" ]; then "$REALGIT" "\$@"; rc=\$?; "\$NU_LANDER"; exit \$rc; fi ;;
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
  "grep -q ' fetch ' '$F5' && [ -z \"\$(unguarded '$F5')\" ]" "$(cat "$F5")
$o5"
F6="$WORK/fetches-status"; : > "$F6"
o6="$(run B status PATH="$WRAP:$PATH" NU_FETCHES="$F6")"
# Status takes no lock by design, so its fetch is logged unlocked; a status that began taking the
# lock would log it locked and fail here.
check "status still fetches without the lock, and that fetch writes no FETCH_HEAD" \
  "grep -q '^unlocked no-fetch-head ' '$F6' && [ -z \"\$(unguarded '$F6')\" ]" "$(cat "$F6")
$o6"
F7="$WORK/fetches-verify"; : > "$F7"
o7="$(run B verify PATH="$WRAP:$PATH" NU_FETCHES="$F7")"
check "verify fetches the published state without the lock, and that fetch writes no FETCH_HEAD" \
  "grep -q '^unlocked no-fetch-head .* refs/claude-sync-state/' '$F7' && [ -z \"\$(unguarded '$F7')\" ]" "$(cat "$F7")
$o7"

# ---- 6. a send that ends behind keeps the record, and fetches only under the lock ----
# B holds a commit of its own and the shared repo has moved. The record of skipped sends says the
# reconcile was just refused, so with a retry window of an hour the send is held off and the record
# stays: the run ends not caught up. Its end of run fetch is made, and must hold the lock with no
# second one after the release. The sent stamp and the stuck notice must read the shared branch
# before that fetch.
mkskill "$HB/skills/byhand/SKILL.md" 'made in the clone'
mkskill "$RB/payload/skills/byhand/SKILL.md" 'made in the clone'
git -C "$RB" add payload/skills/byhand/SKILL.md
git -C "$RB" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "add the byhand skill"
publish sixth 'N6' >/dev/null
now8="$(date +%s)"
printf '1 %s %s %s ci-red\n' "$now8" "$now8" "$now8" > "$RB/.behind-skips"
F8="$WORK/fetches-send"; : > "$F8"
o8="$(run B send SYNC_RECONCILE_RETRY=3600 PATH="$WRAP:$PATH" NU_FETCHES="$F8")"
last_line(){ grep -n -- "$2" "$1" | tail -1 | cut -d: -f1; }   # $1 = a log  $2 = a pattern -> its last line number
check "a send held back while this Mac is behind keeps the record of skipped sends" \
  "[ -e '$RB/.behind-skips' ] && ! shared_has byhand 'made in the clone'" "$o8"
check "and every fetch it made held the lock or wrote no FETCH_HEAD, with none after the release" \
  "grep -q ' fetch ' '$F8' && [ -z \"\$(unguarded '$F8')\" ]" "$(cat "$F8")
$o8"
check "and the sent stamp and stuck notice read what is unsent before the end of run fetch" \
  "f=\$(last_line '$F8' ' fetch -q origin\$'); c=\$(last_line '$F8' ' unsent-count '); [ -n \"\$f\" ] && [ -n \"\$c\" ] && [ \"\$c\" -lt \"\$f\" ]" "$(cat "$F8")"

# ---- 7. a fetch of the shared repo that fails is said as that, not as git refusing to combine ----
# The run's first and only refusal is this one, so it was not also reported as git refusing to combine.
unreached(){   # $1 = output
  local refusals first
  refusals="$(grep '^claude-sync: ' <<< "$1")"
  first="${refusals%%$'\n'*}"
  [ "$refusals" = "$first" ] || return 1
  case "$first" in *'could not reach the shared repo, so nothing was'*) return 0 ;; esac
  return 1
}
o9="$(run B sync PATH="$WRAP:$PATH" NU_FETCHES="$WORK/fetches-fail" NU_FAIL_SHARED=1)"
check "a sync whose fetch of the shared repo fails says the shared repo was not reached" \
  "unreached \"\$o9\" && ! runs_has sixth 'N6'" "$o9"
run B sync >/dev/null
publish seventh 'N7' >/dev/null
o10="$(run B pull PATH="$WRAP:$PATH" NU_FETCHES="$WORK/fetches-fail" NU_FAIL_SHARED=1)"
check "and so does a typed pull" \
  "runs_has sixth 'N6' && unreached \"\$o10\" && ! runs_has seventh 'N7'" "$o10"

# ---- 8. a head that lands after a run read the shared repo is left for the next run (#5029) ----
# A receive takes in the head its own fetch found, the one its test check passed, and never a newer
# one that lands while it runs. The lander puts a commit staged in the shared repo onto its main,
# once: after a typed pull's fetch, and, for a watcher tick, once the tick's test check has read its
# verdict, when it also fetches that commit into B's clone as a status run alongside does.
stage(){   # $1 = skill  $2 = body -> a commit is made on the shared main's head and kept off main; printed
  git -C "$RA" fetch -q origin 2>/dev/null
  git -C "$RA" reset -q --hard origin/main
  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"
  git -C "$RA" add "payload/skills/$1/SKILL.md"
  git -C "$RA" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "add the $1 skill"
  git -C "$WB" fetch -q "$RA" "refs/heads/main:refs/heads/staged-$1" 2>/dev/null
  git -C "$WB" rev-parse "staged-$1"
}
LAND="$WORK/lander"
cat > "$LAND" <<LANDEOF
#!/bin/sh
# Moves the shared main to NU_LAND_COMMIT once; with fetch-too, also fetches it into B's clone.
[ -e "\$NU_LAND_DONE" ] && exit 0
: > "\$NU_LAND_DONE"
"$REALGIT" -C "$WB" update-ref refs/heads/main "\$NU_LAND_COMMIT" || exit 1
[ "\${1:-}" = fetch-too ] || exit 0
exec "$REALGIT" -C "$RB" fetch -q --no-write-fetch-head origin
LANDEOF
chmod +x "$LAND"
B_HEAD(){ git -C "$RB" rev-parse HEAD; }
in_b(){ git -C "$RB" merge-base --is-ancestor "$1" HEAD 2>/dev/null; }   # $1 = a commit

run B sync >/dev/null
c11="$(publish eighth 'N8')"
n11="$(stage ninth 'N9, landed after the fetch')"
o11="$(run B pull PATH="$WRAP:$PATH" NU_FETCHES="$WORK/fetches-landed" NU_LAND_AFTER_FETCH=1 NU_LANDER="$LAND" \
  NU_LAND_COMMIT="$n11" NU_LAND_DONE="$WORK/landed-pull")"
check "a typed pull takes in the head its fetch found, and leaves the one that landed after that fetch" \
  "[ -e '$WORK/landed-pull' ] && [ \"\$(git -C '$WB' rev-parse main)\" = '$n11' ] && runs_has eighth 'N8' && [ ! -e '$HB/skills/ninth/SKILL.md' ] && [ \"\$(B_HEAD)\" = '$c11' ]" "$o11"
o12="$(run B pull)"
check "and the next pull takes it in" \
  "runs_has ninth 'N9' && at_shared_head" "$o12"

ci "$n11" success
c13="$(publish tenth 'N10, its tests passed')"
ci "$c13" success
n13="$(stage eleventh 'N11, landed after the test check')"
mkskill "$HB/skills/mine/SKILL.md" 'M3'
o13="$(run B sync SYNC_IN_WATCH=1 NU_LAND_ON_CHECK="$c13" NU_LANDER="$LAND" NU_LAND_COMMIT="$n13" NU_LAND_DONE="$WORK/landed-tick")"
check "a tick takes in the head its test check passed, and leaves the one that landed after the check" \
  "[ -e '$WORK/landed-tick' ] && [ \"\$(git -C '$RB' rev-parse origin/main)\" = '$n13' ] && runs_has tenth 'N10' && [ ! -e '$HB/skills/eleventh/SKILL.md' ] && in_b '$c13' && ! in_b '$n13'" "$o13"
check "and this Mac's edit is not sent on top of the head nobody checked" \
  "! shared_has mine 'M3' && [ \"\$(git -C '$WB' rev-parse main)\" = '$n13' ]" "$o13"
ci "$n13" success
o14="$(run B sync SYNC_IN_WATCH=1)"
check "and the next tick, once that head has passed, takes it in and sends this Mac's edit" \
  "runs_has eleventh 'N11' && runs_has mine 'M3' && shared_has mine 'M3' && at_shared_head" "$o14"

# ---- 9. a commit of this Mac's already on the shared head under another id is not replayed ----
# As git pull --rebase does: B's commit makes the same change as one the shared repo already holds,
# and a later shared commit changes the same line again. Replaying B's commit would conflict, or add
# the change a second time; it is left out as already there.
run B sync >/dev/null
publish dup 'one' >/dev/null
run B sync >/dev/null
mkskill "$HB/skills/dup/SKILL.md" 'two'
mkskill "$RB/payload/skills/dup/SKILL.md" 'two'
git -C "$RB" add payload/skills/dup/SKILL.md
git -C "$RB" -c user.name=fixture-b -c user.email=b@example.invalid commit -q -m "the dup skill says two, from B"
publish dup 'two' >/dev/null
c15="$(publish dup 'three')"
o15="$(run B sync)"
check "a sync leaves out this Mac's commit whose change the shared head already holds, with no conflict and no second copy" \
  "[ \"\$(B_HEAD)\" = '$c15' ] && [ \"\$(git -C '$WB' rev-parse main)\" = '$c15' ] && shared_has dup 'three' && [ ! -d '$RB/.git/rebase-merge' ] && [ ! -d '$RB/.git/rebase-apply' ]" "$o15"

echo ""
echo "git $("$REALGIT" --version 2>/dev/null | awk '{print $3}') on $(uname -s)"
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
