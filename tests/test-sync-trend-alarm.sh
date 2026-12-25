#!/usr/bin/env bash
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
check(){
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,25p' | sed 's/^/    /'
  fi
  return 0
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-trend-alarm.XXXXXX")"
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
export SYNC_RECONCILE_RETRY=0 SYNC_OWN_PUSH_ASK_EVERY=0
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_NOTIFY=1
export SYNC_REPO_SLUG="acme/widgets" SYNC_SEND_ROUTE=direct
unset CLAUDECODE

WB="$WORK/bare.git"; git init -q --bare -b main "$WB"
RA="$WORK/repoA"; git clone -q "$WB" "$RA" 2>/dev/null
RB="$WORK/repoB"; git clone -q "$WB" "$RB" 2>/dev/null
HA="$WORK/homeA"; mkdir -p "$HA/skills"; echo '{"hooks":{}}' > "$HA/settings.json"
HB="$WORK/homeB"; mkdir -p "$HB/skills"; echo '{"hooks":{}}' > "$HB/settings.json"

GBIN="$WORK/bin"; mkdir -p "$GBIN"
STATUSES="$WORK/statuses.json"
READS="$WORK/status-reads"; : > "$READS"
cat > "$GBIN/gh" <<'STUB'
#!/usr/bin/env bash
want="" jq="" sha=""
while [ $# -gt 0 ]; do
  case "$1" in
    repos/*/commits/*/check-runs) want=checks; sha="${1%/check-runs}"; sha="${sha##*/}" ;;
    repos/*/commits/*/status) want=status; sha="${1%/status}"; sha="${sha##*/}" ;;
    --jq) jq="$2"; shift ;;
  esac
  shift
done
case "$want" in
  checks) [ -z "${TA_LOW:-}" ] || { . "$TA_LOW"; gha_fake_log core 100; }; [ "$sha" != "$TA_PENDING" ] || { echo in_progress; exit 0; }; [ "$TA_CHECKS" != unreadable ] || { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }; printf '%s\n' "$TA_CHECKS" ;;
  status) [ -z "${TA_STALL:-}" ] || { printf '%s\n' "$$" > "$TA_STALL"; exec sleep 300; }; printf '%s\n' "$sha" >> "$TA_READS"; [ ! -e "$SYNC_REPO/.sync-lock" ] || printf '%s\n' "$sha" >> "$TA_READS.locked"; [ ! -f "$TA_STATUSES.$sha" ] || TA_STATUSES="$TA_STATUSES.$sha"; [ -f "$TA_STATUSES" ] || { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }; jq -r "$jq" "$TA_STATUSES" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$GBIN/gh"

WHY="a drafts gate cost row is near its limit or unanswered too long"
alarm_is(){
  case "$1" in
    red) printf '{"state":"failure","statuses":[{"context":"tested","state":"success","description":"every part passed"},{"context":"cost trend","state":"failure","description":"%s"}]}\n' "$WHY" > "$STATUSES" ;;
    clear) printf '{"state":"success","statuses":[{"context":"tested","state":"failure","description":"another status"},{"context":"cost trend","state":"success","description":"every cost trend is within its line"}]}\n' > "$STATUSES" ;;
    absent) printf '{"state":"pending","statuses":[]}\n' > "$STATUSES" ;;
    unreadable) rm -f "$STATUSES" ;;
  esac
}
run(){
  local h="$HA" r="$RA" mac="$1" cmd="$2"
  shift 2
  [ "$mac" = B ] && { h="$HB"; r="$RB"; }
  env TA_READS="$READS" TA_PENDING="${PENDING:-none}" TA_STATUSES="$STATUSES" TA_CHECKS="${CHECKS:-success}" SYNC_GH="$GBIN/gh" CLAUDE_HOME="$h" SYNC_REPO="$r" SYNC_HOSTNAME="mac-$mac" "$@" bash "$SCRIPT" "$cmd" 2>&1
}
publish(){
  git -C "$RA" fetch -q origin 2>/dev/null
  git -C "$RA" reset -q --hard origin/main
  mkdir -p "$RA/payload/skills/base"
  printf -- '---\nname: base\ndescription: a fixture skill for the suite\n---\n%s\n' "$1" > "$RA/payload/skills/base/SKILL.md"
  git -C "$RA" add payload/skills/base/SKILL.md
  git -C "$RA" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "set the base skill to $1"
  git -C "$WB" fetch -q "$RA" refs/heads/main:refs/heads/main 2>/dev/null
}
applied(){ grep -qx "$1" "$HB/skills/base/SKILL.md" 2>/dev/null; }
tick(){ run B sync SYNC_IN_WATCH=1; }
RECORD="$RB/.trend-alarm"
silent_now(){ case "$(run B stuck)" in *trend-alarm*) return 1 ;; esac; }
head_of(){ git -C "$WB" rev-parse refs/heads/main; }

mkdir -p "$HA/skills/base"
printf -- '---\nname: base\ndescription: a fixture skill for the suite\n---\nstart\n' > "$HA/skills/base/SKILL.md"
alarm_is absent
run A sync > /dev/null
run B sync > /dev/null
check "(fixture) the second Mac holds what the first one sent" "applied start"

alarm_is red
publish one
o="$(tick)"
check "a green head beside a red cost trend alarm is applied" "applied one" "$o"
check "and the run names the alarm" "case \"\$o\" in *'cost trend alarm'*\"\$WHY\"*) true ;; *) false ;; esac" "$o"
s="$(run B stuck)"
check "and the records the session notice reads carry it as a kind of its own, with the reason" \
  "grep -qF 'trend-alarm' <<< \"\$s\" && grep -qF \"\$WHY\" <<< \"\$s\" && [ \"\$(cut -f1 <<< \"\$s\")\" = trend-alarm ]" "$s"
st="$(run B status)"
check "and status says it" "grep -qF \"\$WHY\" <<< \"\$st\"" "$st"

rec_rest="$(cut -d' ' -f2- "$RECORD" 2>/dev/null)"
printf '1000 %s\n' "$rec_rest" > "$RECORD"
publish two
o="$(tick)"
check "a later head with the alarm still red is applied, and the time it was first seen stands" \
  "applied two && [ \"\$(awk 'NR==1{print \$1}' '$RECORD')\" = 1000 ]" "$o"

alarm_is unreadable
publish three
o="$(tick)"
check "a head whose alarm cannot be read is applied, and the run says it could not be read" \
  "applied three && case \"\$o\" in *'cost trend alarm'*'could not be read'*) true ;; *) false ;; esac" "$o"
check "and what was known about the alarm is kept" "[ -s '$RECORD' ]"

alarm_is clear
publish four
o="$(tick)"
check "a head whose alarm has cleared is applied and ends the notice" \
  "applied four && silent_now" "$o"
check "and nothing is said about an alarm then" "! grep -q 'cost trend' <<< \"\$o\"" "$o"

alarm_is red
publish five
CHECKS=failure
o="$(tick)"
check "a head whose suites failed is not applied, whatever the alarm says" \
  "! applied five && case \"\$o\" in *'FAILED its tests'*) true ;; *) false ;; esac" "$o"
CHECKS=unreadable
o="$(tick)"
check "a head whose verdict cannot be read is not applied either" "! applied five" "$o"
CHECKS=success
o="$(tick)"
check "(control) and the same head is applied once its verdict is a pass" "applied five" "$o"

check "(fixture) and its red alarm is on record" "! silent_now"
alarm_is absent
publish six
o="$(tick)"
check "a head whose trends were not measured is applied and leaves the alarm standing" "applied six && ! silent_now" "$o"
alarm_is clear
o="$(tick)"
check "and its answer is read on a later run with nothing new to take in" "silent_now" "$o"

alarm_is absent
publish six-and-a-half
o="$(tick)"
alarm_is red
: > "$READS"
o="$(run B sync SYNC_IN_WATCH=1 SYNC_OWN_PUSH_ASK_EVERY=86400)"
check "a commit with no answer yet is not asked about again inside the interval" \
  "applied six-and-a-half && [ ! -s '$READS' ] && silent_now" "$o$(cat "$READS")"
printf '%s\n' "$(( $(date +%s) + 86400 ))" > "$RECORD-asked"
o="$(run B sync SYNC_IN_WATCH=1 SYNC_OWN_PUSH_ASK_EVERY=60)"
check "and is asked about again where the last time asked is after now, as a clock set back leaves it" \
  "[ -s '$READS' ] && ! silent_now" "$o"
alarm_is clear
publish six-and-three-quarters
printf '1000\n' > "$RECORD-asked"
o="$(run B sync SYNC_IN_WATCH=1 SYNC_OWN_PUSH_ASK_EVERY=60)"
check "and is asked about once the interval is over" "applied six-and-three-quarters && silent_now" "$o"

: > "$READS"
o="$(tick)"
check "a commit whose answer is on record is not asked about again" "[ ! -s '$READS' ]" "$(cat "$READS")"

alarm_is unreadable
publish seven
o="$(tick)"
alarm_is red
o="$(tick)"
check "an alarm GitHub could not be asked about is read on the next run" "applied seven && ! silent_now" "$o"

alarm_is clear
publish eight
o="$(run B pull)"
check "a pull by hand or by the timer reads the alarm too" "applied eight && silent_now" "$o"

alarm_is red
publish nine
older="$(head_of)"
publish ten
PENDING="$(head_of)"
: > "$READS"
o="$(tick)"
check "an older commit taken in while the newest is still tested is the one whose alarm is read" \
  "applied nine && ! silent_now && grep -qx '$older' '$READS' && ! grep -qx '$PENDING' '$READS'" "$o$(cat "$READS")"
PENDING=""

alarm_is clear
o="$(tick)"
check "(fixture) the newest commit is taken in and its green answer ends the alarm" "applied ten && silent_now" "$o"

publish eleven
taken="$(head_of)"
alarm_is red
mv "$STATUSES" "$STATUSES.$taken"
alarm_is absent
mkdir -p "$HB/skills/own"
printf -- '---\nname: own\ndescription: a skill this Mac made\n---\nmine\n' > "$HB/skills/own/SKILL.md"
o="$(tick)"
check "(fixture) that run sent this Mac's own commit on top of the one it took in" "applied eleven && [ \"\$(head_of)\" != '$taken' ]" "$o"
check "a commit of this Mac's own with no answer yet does not hide the alarm on the one under it" \
  "! silent_now && [ \"\$(awk 'NR==1{print \$2}' '$RECORD')\" = '$taken' ]" "$o"

alarm_is unreadable
publish twelve
o="$(tick)"
alarm_is clear
publish thirteen
CHECKS=failure
o="$(tick)"
check "an answer still owed is read on a run that takes nothing in because the newest commit failed" \
  "applied twelve && ! applied thirteen && silent_now" "$o"
CHECKS=success

alarm_is red
publish fourteen
printf -- '---\nname: own\ndescription: a skill this Mac made\n---\nchanged\n' > "$HB/skills/own/SKILL.md"
o="$(run B send)"
check "an edit sent from a Mac that was behind takes the newer config in and reads its alarm" \
  "applied fourteen && ! silent_now" "$o"

check "no run holds the lock while it asks GitHub about the alarm" "[ -s '$READS' ] && [ ! -e '$READS.locked' ]" "$(cat "$READS.locked" 2>/dev/null)"

alarm_is clear
publish fifteen
: > "$READS"
FLOOR_DIR="$WORK/allowance"; mkdir -p "$FLOOR_DIR"
rm -f "$RECORD-asked"
o="$(run B sync SYNC_IN_WATCH=1 SYNC_OWN_PUSH_ASK_EVERY=86400 GH_ALLOWANCE_STATE_DIR="$FLOOR_DIR" GHA_RUN=alarm TA_LOW="$HERE/../payload/hooks/gh-allowance-fixtures/fake-log.sh")"
check "(fixture) the run took the commit in on the last answer the allowance floor let through" "applied fifteen" "$o"
check "a run stopped at the allowance floor does not ask about the alarm, and says it was not read" \
  "[ ! -s '$READS' ] && ! silent_now && case \"\$o\" in *'cost trend alarm'*'could not be read'*) true ;; *) false ;; esac" "$o$(cat "$READS")"

publish sixteen
STALLED="$WORK/stalled-gh"
o="$(run B sync SYNC_IN_WATCH=1 SYNC_PR_TIMEOUT=8 TA_STALL="$STALLED")"
gone_soon(){ local n=0; while kill -0 "$1" 2>/dev/null; do [ "$n" -lt 100 ] || return 1; sleep 0.1; n=$((n + 1)); done; }
check "a read GitHub never answers is given up, said as not read, and leaves no gh running" \
  "applied sixteen && [ -s '$STALLED' ] && gone_soon \"\$(cat '$STALLED')\" && case \"\$o\" in *'cost trend alarm'*'could not be read'*) true ;; *) false ;; esac" "$o"
[ ! -s "$STALLED" ] || kill "$(cat "$STALLED")" 2>/dev/null

printf 'not a record\n' > "$RECORD"
s="$(run B stuck)"
check "a record that cannot be read is said, never taken for no alarm" "grep -q '^trend-alarm-unreadable' <<< \"\$s\"" "$s"
alarm_is clear
o="$(tick)"
check "and the next sync that reads an answer replaces it" "silent_now" "$o"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
