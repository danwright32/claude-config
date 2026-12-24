#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
_suite_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_suite_root/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$_suite_root/tests/claude-sync-suite-alone.sh" || {
  echo "FAIL: $(basename "$0"): tests/claude-sync-suite-alone.sh is missing, so this suite cannot run its checks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SCRIPT="$_suite_root/claude-sync"
export SCRIPT

section "== a file left at an earlier release is stale, never a local edit (#638) =="
# 2026-10-04: after PR #636 merged, this Mac's applied marker named the merge while seven mod files
# under ~/.claude were still byte for byte the previous release. The next pull called them local
# edits it "left alone" and the watcher's next send published them, which reverted the merge on
# main. Replaying that exact history with a hold active applied the merge correctly, so the hold
# was not the trigger, and how the marker came to move past the files was not reproduced. So the
# state is set up here by hand, and what is tested is the half that did the damage: a copy equal to
# a version the shared repo has since REPLACED carries no work, so a pull must replace it and a send
# must never publish it (L5, L11).
mkmod638(){   # $1 = a mods directory  $2 = the release marker written into the module
  mkdir -p "$1/guard/.claude-plugin" "$1/guard/hooks"
  printf '{ "name": "guard", "version": "0.1.0", "description": "a test mod" }\n' > "$1/guard/.claude-plugin/plugin.json"
  printf '{ "modules": ["./register.ts"] }\n' > "$1/guard/hooks/hooks.json"
  printf 'export const register = () => {} // %s\n' "$2" > "$1/guard/hooks/register.ts"
  printf '{ "extends": "./.claude-plugin/types/tsconfig.json" }\n' > "$1/guard/tsconfig.json"
}
S38B="$WORK/s638-bare.git"; git init -q --bare -b main "$S38B"
S38A="$WORK/s638-A"; git clone -q "$S38B" "$S38A" 2>/dev/null
S38HA="$WORK/s638-homeA"; mkdir -p "$S38HA/mods"; echo '{"hooks":{}}' > "$S38HA/settings.json"; printf '# rules\n' > "$S38HA/CLAUDE.md"
mkmod638 "$S38HA/mods" release-one
echo 'other-v1' > "$S38HA/mods/guard/hooks/other.ts"
CLAUDE_HOME="$S38HA" SYNC_REPO="$S38A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send >/dev/null 2>&1
S38C="$WORK/s638-B"; git clone -q "$S38B" "$S38C" 2>/dev/null
S38HB="$WORK/s638-homeB"; mkdir -p "$S38HB"; echo '{"hooks":{}}' > "$S38HB/settings.json"
CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#638 the other Mac starts on release one" "grep -q release-one '$S38HB/mods/guard/hooks/register.ts'"
# A pull request merges on the shared repo, from a checkout that is not a sync clone.
S38D="$WORK/s638-dev"; git clone -q "$S38B" "$S38D" 2>/dev/null
sed -i.bak 's/release-one/release-two/' "$S38D/payload/mods/guard/hooks/register.ts"; rm -f "$S38D/payload/mods/guard/hooks/register.ts.bak"
# Its own identity on the commit, as every hand commit in this suite carries: the CI runner has none,
# and there git refused the commit ("Author identity unknown"), so no merge ever reached the repo.
_638merge="$(git -C "$S38D" -c user.name=t -c user.email=t@e commit -q -am 'merge a pull request' 2>&1 && git -C "$S38D" push -q origin main 2>&1)" || _638merge="FAILED: $_638merge"
# Every check below depends on this merge having landed, so a merge that did not land is said here,
# with git's own words, rather than read later as the tool failing to apply it (L177).
_638tip="$(git -C "$S38B" show main:payload/mods/guard/hooks/register.ts 2>/dev/null || true)"
check "#638 fixture: the merge reached the shared repo ($_638merge)" "case \"\$_638tip\" in *release-two*) true ;; *) false ;; esac"
# The control the issue asked for, and the one that ruled the hold out: a held watcher across that
# merge does not stop a pull applying it.
printf '%s %s %s %s\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" host 'a hold across a merge' > "$WORK/s638-hold"
out_638h="$(SYNC_HOLD_FILE="$WORK/s638-hold" CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1)"
check "#638 a pull with a hold in force applies the merge" "grep -q release-two '$S38HB/mods/guard/hooks/register.ts'"
check "#638 and names what it wrote" "line_has \"\$out_638h\" 'updated' 'mods/guard/hooks/register.ts'"
rm -f "$WORK/s638-hold"
# THE STATE OF 2026-10-04: the marker names the merge, the file is still release one, and nobody has
# written it since before the merge (its mtime is older than the merge commit, set rather than
# waited for, L290).
stale638(){
  printf 'export const register = () => {} // release-one\n' > "$S38HB/mods/guard/hooks/register.ts"
  touch -t 202001010000 "$S38HB/mods/guard/hooks/register.ts"
}
stale638
check "#638 fixture: the marker names the merge" "[ \"\$(cat '$S38C/.last-applied')\" = \"\$(git -C '$S38C' rev-parse HEAD)\" ]"
# The pull that called it a local edit.
out_638p="$(CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1)"
check "#638 a pull replaces a file left at the earlier release" "grep -q release-two '$S38HB/mods/guard/hooks/register.ts'"
check "#638 and does not call it a local edit" "! line_has \"\$out_638p\" 'would have reverted' 'mods/guard/hooks/register.ts'"
check "#638 and names it as updated rather than saying up to date" \
  "line_has \"\$out_638p\" 'updated' 'mods/guard/hooks/register.ts' && ! grep -q 'Already up to date' <<< \"\$out_638p\""
# The send that reverted main: the watcher's, with no hold, from the same state.
stale638
out_638s="$(SYNC_IN_WATCH=1 CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1)"
check "#638 a send does not publish a file left at the earlier release" "grep -q release-two '$S38C/payload/mods/guard/hooks/register.ts'"
_638main="$(git -C "$S38B" show main:payload/mods/guard/hooks/register.ts 2>/dev/null || true)"
check "#638 nor push it over the shared repo" "case \"\$_638main\" in *release-two*) true ;; *) false ;; esac"
check "#638 and the send says why it held it back" "line_has \"\$out_638s\" 'NOT publishing' 'mods/guard/hooks/register.ts' 'earlier'"
# Control in the same fixture (L159): a GENUINE local edit, which no release ever held, is still
# kept, and the pull that keeps it does not say nothing here needed changing while it skipped it.
printf 'export const register = () => {} // edited here\n' > "$S38HB/mods/guard/hooks/register.ts"
out_638k="$(CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1)"
check "#638 a genuine local edit is still kept" "grep -q 'edited here' '$S38HB/mods/guard/hooks/register.ts'"
check "#638 and still named as one" "line_has \"\$out_638k\" 'would have reverted' 'mods/guard/hooks/register.ts'"
check "#638 and the pull does not say nothing needed changing while it left a file alone" \
  "! grep -q 'nothing on this Mac needed changing' <<< \"\$out_638k\" && line_has \"\$out_638k\" 'left' 'differ'"
SYNC_IN_WATCH=1 CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send >/dev/null 2>&1
_638main="$(git -C "$S38B" show main:payload/mods/guard/hooks/register.ts 2>/dev/null || true)"
check "#638 and the next send still publishes it" "case \"\$_638main\" in *'edited here'*) true ;; *) false ;; esac"
# And an edit made HERE that puts an earlier release back (a revert, a flag flipped back) is work,
# not a stale copy: the same bytes as release one, written after the repo moved past it.
printf 'export const register = () => {} // release-one\n' > "$S38HB/mods/guard/hooks/register.ts"
SYNC_IN_WATCH=1 CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send >/dev/null 2>&1
_638main="$(git -C "$S38B" show main:payload/mods/guard/hooks/register.ts 2>/dev/null || true)"
check "#638 an earlier version put back by an edit here is still published" "case \"\$_638main\" in *release-one*) true ;; *) false ;; esac"

# CLOCK SKEW between the Macs (review of c9a97de). The other Mac's clock runs two days ahead, so its
# commit carries a time later than anything written here. An edit made here afterwards, putting the
# release before back, is still an edit: staleness is judged on this Mac's own clock alone (L5).
CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
git -C "$S38D" pull -q origin main 2>/dev/null
sed -i.bak 's|// .*|// release-three|' "$S38D/payload/mods/guard/hooks/register.ts"; rm -f "$S38D/payload/mods/guard/hooks/register.ts.bak"
_638ahead="$(( $(date +%s) + 172800 )) +0000"
GIT_COMMITTER_DATE="$_638ahead" GIT_AUTHOR_DATE="$_638ahead" git -C "$S38D" -c user.name=t -c user.email=t@e commit -q -am 'merge from a Mac whose clock is ahead' 2>/dev/null
git -C "$S38D" push -q origin main 2>/dev/null
CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#638 skew fixture: release three arrived" "grep -q release-three '$S38HB/mods/guard/hooks/register.ts'"
printf 'export const register = () => {} // release-one\n' > "$S38HB/mods/guard/hooks/register.ts"
out_638w="$(CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1)"
check "#638 an edit back made here survives a pull when the other Mac's clock is ahead" "grep -q release-one '$S38HB/mods/guard/hooks/register.ts'"
check "#638 and is named as a local edit" "line_has \"\$out_638w\" 'would have reverted' 'mods/guard/hooks/register.ts'"

# A STALE TOP LEVEL RULE FILE is held back too (review of c9a97de): the top level copy reads the same
# list the folder mirrors do, so the message holding it back is true of it.
printf '# rules\n' > "$S38HA/CLAUDE.md"
git -C "$S38D" pull -q origin main 2>/dev/null
printf '# rules from the merge\n' > "$S38D/payload/CLAUDE.md"
git -C "$S38D" -c user.name=t -c user.email=t@e commit -q -am 'merge a rules change' 2>/dev/null
git -C "$S38D" push -q origin main 2>/dev/null
CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#638 top level fixture: the rules change arrived" "grep -q 'from the merge' '$S38HB/CLAUDE.md'"
printf '# rules\n' > "$S38HB/CLAUDE.md"; touch -t 202001010000 "$S38HB/CLAUDE.md"
out_638t="$(SYNC_IN_WATCH=1 CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1)"
_638main="$(git -C "$S38B" show main:payload/CLAUDE.md 2>/dev/null || true)"
check "#638 a stale top level rule file is not published" "case \"\$_638main\" in *'from the merge'*) true ;; *) false ;; esac"
check "#638 and the send names it as held back" "line_has \"\$out_638t\" 'NOT publishing' 'CLAUDE.md' 'earlier'"

# AN UNCHANGED FILE UNDER AN APPLY THAT NO LONGER COPIES TIMES (#754, review finding 7 in #790).
# Since #754 the apply leaves a file whose bytes already match alone, mtime included, so a git
# rebase or checkout in the clone can leave the payload's copy NEWER than an identical one here.
# local_copy_is_past_release must still decide both ways correctly: an identical copy is no local
# edit and no stale copy, and once the repo moves past it, an untouched copy of the old release is
# stale however old its mtime, and is replaced. The control in the same fixture (L159) is the genuine
# edit kept above.
printf 'other-v1\n' > "$S38HB/mods/guard/hooks/other.ts"; touch -t 202001010000 "$S38HB/mods/guard/hooks/other.ts"
# The payload copy already holds the same bytes: release one's other.ts arrived with the first send
# from A, at the top of this section. Asserted rather than assumed, so the touch below can only
# change a time, never create a file (the review of f04f7c0 read it as creating one).
check "#754 fixture: the payload copy holds the same bytes before its mtime moves" "grep -qx 'other-v1' '$S38C/payload/mods/guard/hooks/other.ts'"
touch "$S38C/payload/mods/guard/hooks/other.ts"
_754before="$(_suite_mtime "$S38HB/mods/guard/hooks/other.ts")"
out_754a="$(CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1)"
check "#754 an identical file whose payload copy git rewrote is left alone, mtime included" \
  "grep -qx 'other-v1' '$S38HB/mods/guard/hooks/other.ts' && [ \"\$(_suite_mtime '$S38HB/mods/guard/hooks/other.ts')\" = '$_754before' ]"
check "#754 and is not called a local edit" "! line_has \"\$out_754a\" 'would have reverted' 'mods/guard/hooks/other.ts'"
git -C "$S38D" pull -q origin main 2>/dev/null
printf 'other-v2\n' > "$S38D/payload/mods/guard/hooks/other.ts"
git -C "$S38D" -c user.name=t -c user.email=t@e commit -q -am 'merge a change to other.ts' 2>/dev/null
git -C "$S38D" push -q origin main 2>/dev/null
out_754b="$(CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1)"
check "#754 once the repo moves on, the untouched copy of the old release is replaced" "grep -qx 'other-v2' '$S38HB/mods/guard/hooks/other.ts'"
check "#754 and named as updated, not a local edit" \
  "line_has \"\$out_754b\" 'updated' 'mods/guard/hooks/other.ts' && ! line_has \"\$out_754b\" 'would have reverted' 'mods/guard/hooks/other.ts'"

# A SKILL THAT CANNOT LOAD HERE is not named with the pull remedy (review of c9a97de): a pull leaves
# such an entry alone, so "run claude-sync pull" would be advice that cannot work (L11).
mkskill "$S38HA/skills/s638/SKILL.md" 'a skill for the #638 checks'
printf 'helper one\n' > "$S38HA/skills/s638/helper.sh"
git -C "$S38D" pull -q origin main 2>/dev/null
mkdir -p "$S38D/payload/skills/s638"; cp "$S38HA/skills/s638/SKILL.md" "$S38D/payload/skills/s638/SKILL.md"
printf 'helper one\n' > "$S38D/payload/skills/s638/helper.sh"
git -C "$S38D" add payload/skills && git -C "$S38D" -c user.name=t -c user.email=t@e commit -q -m 'add a skill' 2>/dev/null
printf 'helper two\n' > "$S38D/payload/skills/s638/helper.sh"
git -C "$S38D" -c user.name=t -c user.email=t@e commit -q -am 'change the skill' 2>/dev/null
git -C "$S38D" push -q origin main 2>/dev/null
CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#638 skill fixture: the skill arrived" "grep -q 'helper two' '$S38HB/skills/s638/helper.sh'"
printf 'helper one\n' > "$S38HB/skills/s638/helper.sh"; touch -t 202001010000 "$S38HB/skills/s638/helper.sh"
rm -f "$S38HB/skills/s638/SKILL.md"
out_638u="$(SYNC_IN_WATCH=1 CLAUDE_HOME="$S38HB" SYNC_REPO="$S38C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1)"
check "#638 a stale file in a skill that cannot load is not offered the pull remedy" \
  "! line_has \"\$out_638u\" 'earlier version' 'skills/s638'"

section "== the status line and the shared settings are written into each Mac's settings.json (#772, #695) =="
# 2026-10-05: the status bar mod reached Dans-MacBook-Pro and its status line never showed, because
# the statusLine setting naming its script lives in each Mac's own settings.json, which the sync did
# not write, and nothing said it was missing (#772). And Dan chose to have ONE other setting,
# ultracode, carried between the Macs from an allowlisted payload file, without reopening the rule
# that the rest of settings.json stays per Mac (#695).
sx_repo(){   # $1 = a fresh repo dir  $2 = shared settings JSON, or empty for none  $3 = 1 to carry the status bar mod
  git init -q "$1"; mkdir -p "$1/payload"
  [ -n "$2" ] && printf '%s\n' "$2" > "$1/payload/settings.shared.json"
  if [ "${3:-}" = 1 ]; then
    mkdir -p "$1/payload/mods/status-bar"
    printf '#!/usr/bin/env bash\necho status\n' > "$1/payload/mods/status-bar/statusline.sh"
  fi
  return 0
}
sx_pull(){   # $1 = home  $2 = repo -> output
  CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_GIT=1 SYNC_CLAUDE_BIN="$WORK/no-such-claude-here" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true
}
SX_ORIG='{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash x.sh"}]}]},"model":"opus","effortLevel":"high","permissions":{"allow":["Bash(ls)"]}}'

# A FRESH MAC: no statusLine and no ultracode.
SX1R="$WORK/sx1-repo"; sx_repo "$SX1R" '{"ultracode": true}' 1
SX1H="$WORK/sx1-home"; mkdir -p "$SX1H"; printf '%s\n' "$SX_ORIG" > "$SX1H/settings.json"
out_sx1="$(sx_pull "$SX1H" "$SX1R")"
dbg "#772 first pull on a fresh Mac: $out_sx1"
check "#772 fixture: the status bar script arrived" "[ -f '$SX1H/mods/status-bar/statusline.sh' ]"
check "#772 a pull writes statusLine naming this Mac's own copy of the script" \
  "[ \"\$(jq -r '.statusLine.command' '$SX1H/settings.json')\" = 'bash $SX1H/mods/status-bar/statusline.sh' ]"
check "#772 as a command status line" "[ \"\$(jq -r '.statusLine.type' '$SX1H/settings.json')\" = command ]"
check "#695 a pull sets ultracode from the shared settings file" "[ \"\$(jq -r '.ultracode' '$SX1H/settings.json')\" = true ]"
check "#772 #695 every other setting is exactly as it was" \
  "[ \"\$(jq -cS 'del(.statusLine, .ultracode)' '$SX1H/settings.json')\" = \"\$(printf '%s' '$SX_ORIG' | jq -cS .)\" ]"
check "#772 #695 and the pull names what it wrote" "line_has \"\$out_sx1\" 'settings.json' 'status line' && line_has \"\$out_sx1\" 'settings.json' 'ultracode'"

# THE SKILL LISTING CAP IS SHARED TOO (hook trim, 2026-10-15). Every skill Claude can invoke is
# listed with its description on every request, cut at skillListingMaxDescChars characters each; at
# 4096 the longest descriptions went out in full, and a 300 cap removes about 7.7K characters of
# listing per request. It is a setting Dan chose for both Macs, so it travels in the shared file.
SXLR="$WORK/sxl-repo"; sx_repo "$SXLR" '{"skillListingMaxDescChars": 300}' ''
SXLH="$WORK/sxl-home"; mkdir -p "$SXLH"; printf '%s\n' "$SX_ORIG" | jq -c '. + {"skillListingMaxDescChars": 4096}' > "$SXLH/settings.json"
out_sxl="$(sx_pull "$SXLH" "$SXLR")"
dbg "shared skill listing cap: $out_sxl"
check "a pull sets skillListingMaxDescChars from the shared settings file" "[ \"\$(jq -r '.skillListingMaxDescChars' '$SXLH/settings.json')\" = 300 ]"
check "and leaves every other setting as it was" \
  "[ \"\$(jq -cS 'del(.skillListingMaxDescChars)' '$SXLH/settings.json')\" = \"\$(printf '%s' '$SX_ORIG' | jq -cS .)\" ]"
check "and the shared file in this repository carries the 300 cap" "[ \"\$(jq -r '.skillListingMaxDescChars' '$(dirname "$SCRIPT")/payload/settings.shared.json')\" = 300 ]"

# THE OUTPUT STYLE IS SHARED (Dan, 2026-10-30: "can we make this default in all session?
# outputStyle=Explanatory"). /config saves it into one project's .claude/settings.local.json, so it
# travels in the shared file to reach every session on both Macs. Only the built in styles are
# accepted: a custom style is a file under output-styles, which the payload does not carry, so its
# name would land on the other Mac naming nothing.
SXOR="$WORK/sxo-repo"; sx_repo "$SXOR" '{"outputStyle": "Explanatory"}' ''
SXOH="$WORK/sxo-home"; mkdir -p "$SXOH"; printf '%s\n' "$SX_ORIG" > "$SXOH/settings.json"
out_sxo="$(sx_pull "$SXOH" "$SXOR")"
dbg "shared output style: $out_sxo"
check "a pull sets outputStyle from the shared settings file" "[ \"\$(jq -r '.outputStyle' '$SXOH/settings.json')\" = Explanatory ]"
check "and leaves every setting but outputStyle as it was" \
  "[ \"\$(jq -cS 'del(.outputStyle)' '$SXOH/settings.json')\" = \"\$(printf '%s' '$SX_ORIG' | jq -cS .)\" ]"
check "and the shared file in this repository carries Explanatory" "[ \"\$(jq -r '.outputStyle' '$(dirname "$SCRIPT")/payload/settings.shared.json')\" = Explanatory ]"
SXOBR="$WORK/sxob-repo"; sx_repo "$SXOBR" '{"outputStyle": "My Own Style"}' ''
SXOBH="$WORK/sxob-home"; mkdir -p "$SXOBH"; printf '%s\n' "$SX_ORIG" > "$SXOBH/settings.json"
out_sxob="$(sx_pull "$SXOBH" "$SXOBR")"
dbg "shared output style not built in: $out_sxob"
check "an outputStyle that is not a built in style is refused, writing nothing" "[ \"\$(jq -r '.outputStyle // \"none\"' '$SXOBH/settings.json')\" = none ]"
check "and the refusal names the value and the styles it accepts" "line_has \"\$out_sxob\" 'My Own Style' 'Explanatory'"
# A second pull with nothing new leaves the file and its mtime alone: settings.json is a WatchPath,
# and a needless rewrite would trigger the next sync. The mtime is SET into the past rather than
# waited on, so a rewrite in the same second cannot hide (L290).
touch -t 202001010000 "$SX1H/settings.json"; _sx1sum="$(cksum < "$SX1H/settings.json")"
out_sx1b="$(sx_pull "$SX1H" "$SX1R")"
check "#772 #695 a second pull with nothing new leaves settings.json byte for byte" "[ \"\$(cksum < '$SX1H/settings.json')\" = \"\$_sx1sum\" ]"
check "#772 #695 and leaves its mtime untouched" "[ \"\$(_suite_mtime '$SX1H/settings.json')\" -lt 1600000000 ]"
check "#772 #695 and claims to have written nothing there" "! line_has \"\$out_sx1b\" 'settings.json' 'status line' && ! line_has \"\$out_sx1b\" 'settings.json' 'ultracode'"

# ONE ALREADY SET CORRECTLY, with a refresh interval of its own: kept exactly as it is.
SX2H="$WORK/sx2-home"; mkdir -p "$SX2H"
jq -c --arg c "bash $SX2H/mods/status-bar/statusline.sh" '. + {statusLine: {type: "command", command: $c, refreshInterval: 10}, ultracode: true}' <<< "$SX_ORIG" > "$SX2H/settings.json"
_sx2sum="$(cksum < "$SX2H/settings.json")"
sx_pull "$SX2H" "$SX1R" >/dev/null
check "#772 a status line already naming this Mac's script is left byte for byte" "[ \"\$(cksum < '$SX2H/settings.json')\" = \"\$_sx2sum\" ]"

# ONE SET TO SOMETHING ELSE: never overwritten, and named by status.
SX3H="$WORK/sx3-home"; mkdir -p "$SX3H"
jq -c '. + {statusLine: {type: "command", command: "bash /elsewhere/my-line.sh"}}' <<< "$SX_ORIG" > "$SX3H/settings.json"
sx_pull "$SX3H" "$SX1R" >/dev/null
check "#772 a status line pointing somewhere else is not overwritten" \
  "[ \"\$(jq -r '.statusLine.command' '$SX3H/settings.json')\" = 'bash /elsewhere/my-line.sh' ]"
check "#772 #695 while the shared setting still lands beside it" "[ \"\$(jq -r '.ultracode' '$SX3H/settings.json')\" = true ]"
out_sx3s="$(CLAUDE_HOME="$SX3H" SYNC_REPO="$SX1R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
dbg "#772 status with a status line elsewhere: $out_sx3s"
check "#772 status names a status line set to another command" \
  "line_has \"\$out_sx3s\" 'statusLine' '/elsewhere/my-line.sh' && line_has \"\$out_sx3s\" 'statusLine' 'mods/status-bar/statusline.sh'"
# Control (L159): the Mac set correctly gets no such line.
out_sx2s="$(CLAUDE_HOME="$SX2H" SYNC_REPO="$SX1R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#772 and says nothing about a status line that is already right" "! grep -q 'statusLine' <<< \"\$out_sx2s\""

# A MAC WITHOUT THE STATUS BAR MOD gets no status line at all, and a missing shared file sets nothing.
SX4R="$WORK/sx4-repo"; sx_repo "$SX4R" '' ''
SX4H="$WORK/sx4-home"; mkdir -p "$SX4H"; printf '%s\n' "$SX_ORIG" > "$SX4H/settings.json"; _sx4sum="$(cksum < "$SX4H/settings.json")"
sx_pull "$SX4H" "$SX4R" >/dev/null
check "#772 #695 a Mac with neither the mod nor a shared file keeps settings.json byte for byte" "[ \"\$(cksum < '$SX4H/settings.json')\" = \"\$_sx4sum\" ]"

# A KEY OUTSIDE THE ALLOWLIST is refused by name and nothing from the file is written, so the file
# cannot become a back door for the model (effort travels only per model, checked further down).
SX5R="$WORK/sx5-repo"; sx_repo "$SX5R" '{"ultracode": true, "model": "haiku"}' ''
SX5H="$WORK/sx5-home"; mkdir -p "$SX5H"; printf '%s\n' "$SX_ORIG" > "$SX5H/settings.json"; _sx5sum="$(cksum < "$SX5H/settings.json")"
out_sx5="$(sx_pull "$SX5H" "$SX5R")"
dbg "#695 a shared file carrying a key outside the allowlist: $out_sx5"
check "#695 a key outside the allowlist is refused, naming it" "line_has \"\$out_sx5\" 'settings.shared.json' 'model'"
check "#695 and nothing from that file is written" "[ \"\$(cksum < '$SX5H/settings.json')\" = \"\$_sx5sum\" ]"

# OFF IS false, never a deletion: a shared false turns a local true off.
SX6R="$WORK/sx6-repo"; sx_repo "$SX6R" '{"ultracode": false}' ''
SX6H="$WORK/sx6-home"; mkdir -p "$SX6H"; jq -c '. + {ultracode: true}' <<< "$SX_ORIG" > "$SX6H/settings.json"
sx_pull "$SX6H" "$SX6R" >/dev/null
check "#695 a shared false turns ultracode off" "[ \"\$(jq -r '.ultracode' '$SX6H/settings.json')\" = false ]"

# AN UNREADABLE settings.json fails loud and is left exactly as it was.
SX7H="$WORK/sx7-home"; mkdir -p "$SX7H"; printf '{ not json\n' > "$SX7H/settings.json"; _sx7sum="$(cksum < "$SX7H/settings.json")"
out_sx7="$(sx_pull "$SX7H" "$SX1R")"
check "#695 #772 an unreadable settings.json is left exactly as it was" "[ \"\$(cksum < '$SX7H/settings.json')\" = \"\$_sx7sum\" ]"
check "#695 #772 and the pull says the settings could not be written" "line_has \"\$out_sx7\" 'settings.json' 'ultracode' 'could not'"

# APPLIED IS JUDGED BY THE VALUE, not by a file of that name: settings.shared.json never lands under
# its own name, so a byte comparison would call it unapplied for ever (the comment above
# payload_path_applied). Seen through status, which lists what this clone holds and has not applied.
SX8B="$WORK/sx8-bare.git"; git init -q --bare -b main "$SX8B"
SX8D="$WORK/sx8-dev"; git clone -q "$SX8B" "$SX8D" 2>/dev/null; mkdir -p "$SX8D/payload"; printf '# rules\n' > "$SX8D/payload/CLAUDE.md"
git -C "$SX8D" add payload && git -C "$SX8D" -c user.name=t -c user.email=t@e commit -q -m base 2>/dev/null && git -C "$SX8D" push -q origin main 2>/dev/null
SX8C="$WORK/sx8-clone"; git clone -q "$SX8B" "$SX8C" 2>/dev/null
SX8H="$WORK/sx8-home"; mkdir -p "$SX8H"; printf '%s\n' "$SX_ORIG" > "$SX8H/settings.json"
CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
printf '{"ultracode": true}\n' > "$SX8D/payload/settings.shared.json"
git -C "$SX8D" add payload && git -C "$SX8D" -c user.name=t -c user.email=t@e commit -q -m 'share ultracode' 2>/dev/null && git -C "$SX8D" push -q origin main 2>/dev/null
# The clone moves to the new commit WITHOUT an apply, which is the state status reports on.
git -C "$SX8C" pull -q origin main 2>/dev/null
check "#695 fixture: the clone holds the shared file and the Mac has not applied it" \
  "[ -f '$SX8C/payload/settings.shared.json' ] && [ \"\$(jq -r '.ultracode' '$SX8H/settings.json')\" = null ]"
out_sx8a="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#695 before the value is in settings.json, status lists the shared file as not applied" \
  "line_has \"\$out_sx8a\" 'settings.shared.json' 'has not applied'"
jq -c '. + {ultracode: true}' <<< "$SX_ORIG" > "$SX8H/settings.json"
out_sx8b="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#695 once the value is there, status no longer lists it" "! line_has \"\$out_sx8b\" 'settings.shared.json' 'has not applied'"
# And a send never publishes the shared file from settings.json, nor mirrors it away: it is edited in
# the repo only. Applied first, so the Mac is not behind and the send really stages and publishes
# (review of #775: a send refused for being behind proved nothing, L159).
CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
jq -c '. + {ultracode: false}' <<< "$SX_ORIG" > "$SX8H/settings.json"
printf '# rules, edited on this Mac\n' > "$SX8H/CLAUDE.md"
CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
_sx8main="$(git -C "$SX8B" show main:payload/CLAUDE.md 2>/dev/null || true)"
check "#695 fixture: the send really published" "case \"\$_sx8main\" in *'edited on this Mac'*) true ;; *) false ;; esac"
check "#695 a send leaves the shared file in the shared repo as the repo holds it" \
  "[ \"\$(git -C '$SX8B' show main:payload/settings.shared.json 2>/dev/null | jq -r '.ultracode')\" = true ]"
# A SHARED FILE THE APPLY REFUSES has nothing to apply, so status must not list it as unapplied for
# ever: no pull can ever satisfy it, and the refusal is already said by the apply (review of #775).
git -C "$SX8D" pull -q origin main 2>/dev/null
printf '{"ultracode": "yes"}\n' > "$SX8D/payload/settings.shared.json"
git -C "$SX8D" add payload && git -C "$SX8D" -c user.name=t -c user.email=t@e commit -q -m 'a bad shared value' 2>/dev/null && git -C "$SX8D" push -q origin main 2>/dev/null
git -C "$SX8C" pull -q origin main 2>/dev/null
check "#695 fixture: the clone holds the refused shared file" "[ \"\$(jq -r '.ultracode' '$SX8C/payload/settings.shared.json')\" = yes ]"
out_sx8c="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#695 a shared file the apply refuses is not listed as unapplied" "! line_has \"\$out_sx8c\" 'settings.shared.json' 'has not applied'"

# AN ALLOWED KEY OF THE WRONG TYPE is refused by name too (review of #775): ultracode is a boolean,
# and "yes" or null written into settings.json is a value Claude Code may read either way.
SX9R="$WORK/sx9-repo"; sx_repo "$SX9R" '{"ultracode": "yes"}' ''
SX9H="$WORK/sx9-home"; mkdir -p "$SX9H"; printf '%s\n' "$SX_ORIG" > "$SX9H/settings.json"; _sx9sum="$(cksum < "$SX9H/settings.json")"
out_sx9="$(sx_pull "$SX9H" "$SX9R")"
check "#695 an allowed key of the wrong type is refused, naming it" "line_has \"\$out_sx9\" 'settings.shared.json' 'ultracode' 'boolean'"
check "#695 and nothing from a file with a wrong type is written" "[ \"\$(cksum < '$SX9H/settings.json')\" = \"\$_sx9sum\" ]"

# A MAC WITH NO settings.json gets one only when a write succeeds (review of #775): a stub left by a
# failed write is a file the Mac did not have. A failed write is forced by a jq that always fails.
SX10H="$WORK/sx10-home"; mkdir -p "$SX10H/bin"
printf '#!/usr/bin/env bash\ncase "$*" in *statusLine*) exit 5 ;; esac\nexec %s "$@"\n' "$(command -v jq)" > "$SX10H/bin/jq"; chmod +x "$SX10H/bin/jq"
SX10R="$WORK/sx10-repo"; sx_repo "$SX10R" '' 1
# Only the write's own filter mentions statusLine as an assignment target, so only that call fails.
PATH="$SX10H/bin:$PATH" CLAUDE_HOME="$SX10H" SYNC_REPO="$SX10R" SYNC_NO_GIT=1 SYNC_CLAUDE_BIN="$WORK/no-such-claude-here" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#772 a failed write on a Mac with no settings.json leaves none behind" "[ ! -e '$SX10H/settings.json' ]"
SX11H="$WORK/sx11-home"; mkdir -p "$SX11H"
sx_pull "$SX11H" "$SX10R" >/dev/null
check "#772 and a write that succeeds there creates it with the status line" \
  "[ \"\$(jq -r '.statusLine.command' '$SX11H/settings.json' 2>/dev/null)\" = 'bash $SX11H/mods/status-bar/statusline.sh' ]"

# EFFORT IS SHARED PER MODEL (2026-10-06). Dan chose to have both Macs start every session at one
# effort level. Claude Code (2.1.291) reads a user's effort from modelSettings.<model>.effortLevel,
# which is where /effort saves it; the top level effortLevel in user settings is a legacy key it
# applies only to older models, so a shared top level value would land and change nothing (L402).
# The sync carries the per model field and writes only that leaf, never the rest of the entry.
SX12R="$WORK/sx12-repo"; sx_repo "$SX12R" '{"ultracode": false, "modelSettings": {"claude-opus-5-5": {"effortLevel": "high"}}}' ''
SX12H="$WORK/sx12-home"; mkdir -p "$SX12H"
jq -c '. + {ultracode: true, modelSettings: {"claude-opus-5-5": {effortLevel: "xhigh", autoCompactWindow: 400000}, "claude-sonnet-5-5": {effortLevel: "low"}}}' <<< "$SX_ORIG" > "$SX12H/settings.json"
out_sx12="$(sx_pull "$SX12H" "$SX12R")"
dbg "shared effort, first pull: $out_sx12"
check "shared effort: a pull sets a model's effort from the shared settings file" \
  "[ \"\$(jq -r '.modelSettings[\"claude-opus-5-5\"].effortLevel' '$SX12H/settings.json')\" = high ]"
check "shared effort: and keeps that model's other settings" \
  "[ \"\$(jq -r '.modelSettings[\"claude-opus-5-5\"].autoCompactWindow' '$SX12H/settings.json')\" = 400000 ]"
check "shared effort: and leaves a model the file does not name as it was" \
  "[ \"\$(jq -r '.modelSettings[\"claude-sonnet-5-5\"].effortLevel' '$SX12H/settings.json')\" = low ]"
check "shared effort: and the same file turns ultracode off" "[ \"\$(jq -r '.ultracode' '$SX12H/settings.json')\" = false ]"
check "shared effort: every other setting is exactly as it was, the top level effortLevel included" \
  "[ \"\$(jq -cS 'del(.ultracode, .modelSettings)' '$SX12H/settings.json')\" = \"\$(printf '%s' '$SX_ORIG' | jq -cS .)\" ]"
check "shared effort: and the pull names the effort it wrote" "line_has \"\$out_sx12\" 'settings.json' 'claude-opus-5-5' 'effortLevel'"
# A false value is still a value written: jq's paths(scalars) drops it, because the filter's output
# (false) is what decides, so the line named the effort and not ultracode (seen 2026-10-06).
check "shared effort: and names a setting it turned off as well" "line_has \"\$out_sx12\" 'shared settings' 'ultracode'"
# Applied is judged on the leaf, not the whole entry: the Mac's entry keeps a field the file does
# not carry, so comparing whole entries would rewrite settings.json on every pull.
touch -t 202001010000 "$SX12H/settings.json"; _sx12sum="$(cksum < "$SX12H/settings.json")"
out_sx12b="$(sx_pull "$SX12H" "$SX12R")"
check "shared effort: a second pull leaves settings.json byte for byte" "[ \"\$(cksum < '$SX12H/settings.json')\" = \"\$_sx12sum\" ]"
check "shared effort: and leaves its mtime untouched" "[ \"\$(_suite_mtime '$SX12H/settings.json')\" -lt 1600000000 ]"
check "shared effort: and claims to have written nothing there" "! line_has \"\$out_sx12b\" 'settings.json' 'effortLevel'"

# A MAC WITH NO modelSettings AT ALL gets the entry made.
SX13H="$WORK/sx13-home"; mkdir -p "$SX13H"; printf '%s\n' "$SX_ORIG" > "$SX13H/settings.json"
sx_pull "$SX13H" "$SX12R" >/dev/null
check "shared effort: a Mac with no per model settings gets the model's entry" \
  "[ \"\$(jq -c '.modelSettings' '$SX13H/settings.json')\" = '{\"claude-opus-5-5\":{\"effortLevel\":\"high\"}}' ]"

# WHAT THE FILE MAY NOT CARRY is refused by name, and nothing from it is written. max is session only
# (Claude Code never saves it), a per model key other than effortLevel would carry a setting nobody
# chose to share, the top level effortLevel is the legacy key that changes nothing on current models,
# and an alias like "opus" sits under the full model name Claude Code reads first, so it would land
# and change nothing either.
sx_refused(){   # $1 = a name for the case  $2 = shared settings JSON -> output; the home is left byte for byte or the check fails
  local r="$WORK/sxr-$1-repo" h="$WORK/sxr-$1-home" sum out
  sx_repo "$r" "$2" ''
  mkdir -p "$h"; jq -c '. + {modelSettings: {"claude-opus-5-5": {effortLevel: "xhigh"}}}' <<< "$SX_ORIG" > "$h/settings.json"
  sum="$(cksum < "$h/settings.json")"
  out="$(sx_pull "$h" "$r")"
  [ "$(cksum < "$h/settings.json")" = "$sum" ] || out="$out
SETTINGS.JSON WAS CHANGED"
  printf '%s' "$out"
}
out_sx14="$(sx_refused max '{"modelSettings": {"claude-opus-5-5": {"effortLevel": "max"}}}')"
check "shared effort: max is refused, naming the model and the value" "line_has \"\$out_sx14\" 'settings.shared.json' 'claude-opus-5-5' 'max'"
check "shared effort: and nothing from that file is written" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx14\""
out_sx15="$(sx_refused extra '{"modelSettings": {"claude-opus-5-5": {"effortLevel": "high", "maxEffortLevel": "high"}}}')"
check "shared effort: a per model key other than effortLevel is refused, naming it" "line_has \"\$out_sx15\" 'settings.shared.json' 'maxEffortLevel'"
check "shared effort: and nothing from that file is written either" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx15\""
out_sx16="$(sx_refused top '{"effortLevel": "high"}')"
check "shared effort: the top level effortLevel is refused as a key the sync does not share" "line_has \"\$out_sx16\" 'settings.shared.json' 'carries effortLevel'"
check "shared effort: and nothing is written for it" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx16\""
out_sx17="$(sx_refused alias '{"modelSettings": {"opus": {"effortLevel": "high"}}}')"
check "shared effort: a model alias is refused, naming it" "line_has \"\$out_sx17\" 'settings.shared.json' 'opus' 'full model name'"
check "shared effort: and nothing is written for an alias" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx17\""

# STATUS judges the per model value too, through the same clone the #695 checks above use.
git -C "$SX8D" pull -q origin main 2>/dev/null
printf '{"ultracode": false, "modelSettings": {"claude-opus-5-5": {"effortLevel": "high"}}}\n' > "$SX8D/payload/settings.shared.json"
git -C "$SX8D" add payload && git -C "$SX8D" -c user.name=t -c user.email=t@e commit -q -m 'share effort' 2>/dev/null && git -C "$SX8D" push -q origin main 2>/dev/null
git -C "$SX8C" pull -q origin main 2>/dev/null
check "shared effort fixture: the clone holds the per model shared file" \
  "[ \"\$(jq -r '.modelSettings[\"claude-opus-5-5\"].effortLevel' '$SX8C/payload/settings.shared.json')\" = high ]"
jq -c '. + {ultracode: false, modelSettings: {"claude-opus-5-5": {effortLevel: "xhigh", autoCompactWindow: 400000}}}' <<< "$SX_ORIG" > "$SX8H/settings.json"
out_sx8d="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "shared effort: while the model's effort differs, status lists the shared file as not applied" \
  "line_has \"\$out_sx8d\" 'settings.shared.json' 'has not applied'"
jq -c '. + {ultracode: false, modelSettings: {"claude-opus-5-5": {effortLevel: "high", autoCompactWindow: 400000}}}' <<< "$SX_ORIG" > "$SX8H/settings.json"
out_sx8e="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "shared effort: once the effort matches, status no longer lists it, whatever else the entry holds" \
  "! line_has \"\$out_sx8e\" 'settings.shared.json' 'has not applied'"

# THE DEFAULT SUBAGENT MODEL IS SHARED (#2645). An agent that names no model inherits the session's
# model, so the day the session model changed (2026-11-09) every such agent changed with it. Measured
# 2026-11-10 on Claude Code 2.1.322 with a headless run that starts one agent and names no model: the
# agent ran on the session's model, and on opus once settings.json carried
# env.CLAUDE_CODE_SUBAGENT_MODEL, while a call naming sonnet still ran on sonnet. The env block is
# otherwise each Mac's own and can hold a credential, so the sync writes that ONE variable and
# refuses a shared file carrying any other, naming the variable and never printing its value.
SX19R="$WORK/sx19-repo"; sx_repo "$SX19R" '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus"}}' ''
SX19H="$WORK/sx19-home"; mkdir -p "$SX19H"
jq -c '. + {env: {CLAUDE_CODE_PLUGIN_DIRS: "/this/mac/mods", CLAUDE_CODE_SUBAGENT_MODEL: "haiku"}}' <<< "$SX_ORIG" > "$SX19H/settings.json"
out_sx19="$(sx_pull "$SX19H" "$SX19R")"
dbg "shared subagent model, first pull: $out_sx19"
check "#2645 a pull sets the default subagent model from the shared settings file" \
  "[ \"\$(jq -r '.env.CLAUDE_CODE_SUBAGENT_MODEL' '$SX19H/settings.json')\" = opus ]"
check "#2645 and keeps the rest of this Mac's env block" \
  "[ \"\$(jq -r '.env.CLAUDE_CODE_PLUGIN_DIRS' '$SX19H/settings.json')\" = /this/mac/mods ]"
check "#2645 and leaves every setting outside env exactly as it was" \
  "[ \"\$(jq -cS 'del(.env)' '$SX19H/settings.json')\" = \"\$(printf '%s' '$SX_ORIG' | jq -cS .)\" ]"
check "#2645 and the pull names the variable it wrote" "line_has \"\$out_sx19\" 'settings.json' 'CLAUDE_CODE_SUBAGENT_MODEL'"
touch -t 202001010000 "$SX19H/settings.json"; _sx19sum="$(cksum < "$SX19H/settings.json")"
out_sx19b="$(sx_pull "$SX19H" "$SX19R")"
check "#2645 a second pull leaves settings.json byte for byte" "[ \"\$(cksum < '$SX19H/settings.json')\" = \"\$_sx19sum\" ]"
check "#2645 and claims to have written nothing there" "! line_has \"\$out_sx19b\" 'settings.json' 'CLAUDE_CODE_SUBAGENT_MODEL'"
# A Mac with no env block gets one holding only that variable, and a full model name is accepted.
SX20R="$WORK/sx20-repo"; sx_repo "$SX20R" '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "claude-opus-5-5"}}' ''
SX20H="$WORK/sx20-home"; mkdir -p "$SX20H"; printf '%s\n' "$SX_ORIG" > "$SX20H/settings.json"
sx_pull "$SX20H" "$SX20R" >/dev/null
check "#2645 a Mac with no env block gets one holding only that variable, here a full model name" \
  "[ \"\$(jq -c '.env' '$SX20H/settings.json')\" = '{\"CLAUDE_CODE_SUBAGENT_MODEL\":\"claude-opus-5-5\"}' ]"
# WHAT env MAY NOT CARRY. Any other variable is refused by NAME, and its value stays out of the
# message: the refusal reaches a log and a notification, and the value may be a credential.
out_sx21="$(sx_refused envkey '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus", "SOME_SERVICE_TOKEN": "do-not-print-me"}}')"
dbg "shared subagent model, another variable under env: $out_sx21"
check "#2645 any other variable under env is refused, naming it" "line_has \"\$out_sx21\" 'settings.shared.json' 'SOME_SERVICE_TOKEN'"
check "#2645 and its value is never printed" "! grep -q 'do-not-print-me' <<< \"\$out_sx21\""
check "#2645 and nothing from that file is written" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx21\""
out_sx22="$(sx_refused envval '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "the best one"}}')"
dbg "shared subagent model, a value that is not a model: $out_sx22"
check "#2645 a value that is neither an alias nor a full model name is refused, naming it" \
  "line_has \"\$out_sx22\" 'settings.shared.json' 'CLAUDE_CODE_SUBAGENT_MODEL' 'the best one'"
check "#2645 and nothing is written for it" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx22\""
out_sx23="$(sx_refused envshape '{"env": "opus"}')"
dbg "shared subagent model, env of the wrong shape: $out_sx23"
check "#2645 an env that is not an object of variables is refused" "line_has \"\$out_sx23\" 'settings.shared.json' 'env is not an object'"
check "#2645 and nothing is written for that either" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx23\""
# A VARIABLE THE FILE SETS TO null IS REMOVED (#2949). On 2026-11-14 Dan chose to stop setting a
# default subagent model, so an agent naming no model runs on the session's again. Taking the key out
# of the file leaves each Mac's value in place for ever, so the file says the variable is unset with
# null, and the pull deletes exactly that leaf. Every other env variable is this Mac's own and may be
# a credential, so it stays byte for byte and its value is never printed.
SX24R="$WORK/sx24-repo"; sx_repo "$SX24R" '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": null}}' ''
SX24H="$WORK/sx24-home"; mkdir -p "$SX24H"
jq -c '. + {env: {CLAUDE_CODE_PLUGIN_DIRS: "/this/mac/mods", SOME_SERVICE_TOKEN: "keep-me-unprinted", CLAUDE_CODE_SUBAGENT_MODEL: "opus"}}' <<< "$SX_ORIG" > "$SX24H/settings.json"
out_sx24="$(sx_pull "$SX24H" "$SX24R")"
dbg "shared subagent model removed, first pull: $out_sx24"
check "#2949 a pull removes a variable the shared file sets to null" \
  "jq -e '.env | has(\"CLAUDE_CODE_SUBAGENT_MODEL\") | not' '$SX24H/settings.json' >/dev/null"
check "#2949 and keeps every other env variable exactly as it was" \
  "[ \"\$(jq -cS '.env' '$SX24H/settings.json')\" = '{\"CLAUDE_CODE_PLUGIN_DIRS\":\"/this/mac/mods\",\"SOME_SERVICE_TOKEN\":\"keep-me-unprinted\"}' ]"
check "#2949 and leaves every setting outside env exactly as it was" \
  "[ \"\$(jq -cS 'del(.env)' '$SX24H/settings.json')\" = \"\$(printf '%s' '$SX_ORIG' | jq -cS .)\" ]"
check "#2949 and the pull says it removed the variable" "line_has \"\$out_sx24\" 'settings.json' 'CLAUDE_CODE_SUBAGENT_MODEL' 'removed'"
check "#2949 and never prints another variable's value" "! grep -q 'keep-me-unprinted' <<< \"\$out_sx24\""
touch -t 202001010000 "$SX24H/settings.json"; _sx24sum="$(cksum < "$SX24H/settings.json")"
out_sx24b="$(sx_pull "$SX24H" "$SX24R")"
check "#2949 a second pull leaves settings.json byte for byte" "[ \"\$(cksum < '$SX24H/settings.json')\" = \"\$_sx24sum\" ]"
check "#2949 and claims to have removed nothing there" "! line_has \"\$out_sx24b\" 'settings.json' 'CLAUDE_CODE_SUBAGENT_MODEL'"
# A Mac that never had the variable, or any env block, is not given an empty one.
SX25H="$WORK/sx25-home"; mkdir -p "$SX25H"; printf '%s\n' "$SX_ORIG" > "$SX25H/settings.json"
out_sx25="$(sx_pull "$SX25H" "$SX24R")"
check "#2949 a Mac with no env block is not given one by a removal" "jq -e 'has(\"env\") | not' '$SX25H/settings.json' >/dev/null"
check "#2949 and the pull claims no removal there" "! line_has \"\$out_sx25\" 'settings.json' 'CLAUDE_CODE_SUBAGENT_MODEL'"
# null is the only removal: a variable off the allowlist set to null is still refused by name.
out_sx26="$(sx_refused envnull '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": null, "SOME_SERVICE_TOKEN": null}}')"
check "#2949 a null for a variable the sync does not share is refused, naming it" "line_has \"\$out_sx26\" 'settings.shared.json' 'SOME_SERVICE_TOKEN'"
check "#2949 and nothing from that file is written" "! grep -q 'SETTINGS.JSON WAS CHANGED' <<< \"\$out_sx26\""
# STATUS judges a removal through the same definition: unapplied while the variable is still there.
git -C "$SX8D" pull -q origin main 2>/dev/null
printf '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": null}}\n' > "$SX8D/payload/settings.shared.json"
git -C "$SX8D" add payload && git -C "$SX8D" -c user.name=t -c user.email=t@e commit -q -m 'unset subagent model' 2>/dev/null && git -C "$SX8D" push -q origin main 2>/dev/null
git -C "$SX8C" pull -q origin main 2>/dev/null
check "#2949 fixture: the clone holds the removal" "jq -e '.env | has(\"CLAUDE_CODE_SUBAGENT_MODEL\")' '$SX8C/payload/settings.shared.json' >/dev/null"
jq -c '. + {env: {CLAUDE_CODE_PLUGIN_DIRS: "/this/mac/mods", CLAUDE_CODE_SUBAGENT_MODEL: "opus"}}' <<< "$SX_ORIG" > "$SX8H/settings.json"
out_sx8f="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#2949 while the variable is still set, status lists the shared file as not applied" \
  "line_has \"\$out_sx8f\" 'settings.shared.json' 'has not applied'"
jq -c '. + {env: {CLAUDE_CODE_PLUGIN_DIRS: "/this/mac/mods"}}' <<< "$SX_ORIG" > "$SX8H/settings.json"
out_sx8g="$(CLAUDE_HOME="$SX8H" SYNC_REPO="$SX8C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#2949 once it is gone, status no longer lists it" "! line_has \"\$out_sx8g\" 'settings.shared.json' 'has not applied'"
check "#2949 the shared file in this repository removes the default subagent model (Dan, 2026-11-14)" \
  "jq -e '.env | has(\"CLAUDE_CODE_SUBAGENT_MODEL\") and .CLAUDE_CODE_SUBAGENT_MODEL == null' '$(dirname "$SCRIPT")/payload/settings.shared.json' >/dev/null"

# THE SHIPPED FILE is one the sync accepts: every value it carries lands. Asserts no particular
# value, so changing the shared setting later needs no test change (L252).
SX18R="$WORK/sx18-repo"; sx_repo "$SX18R" "$(cat "$(dirname "$SCRIPT")/payload/settings.shared.json")" ''
SX18H="$WORK/sx18-home"; mkdir -p "$SX18H"; printf '%s\n' "$SX_ORIG" > "$SX18H/settings.json"
out_sx18="$(sx_pull "$SX18H" "$SX18R")"
dbg "the shipped shared file: $out_sx18"
check "the shipped shared settings file is accepted and every value in it lands" \
  "jq -en --slurpfile s '$SX18R/payload/settings.shared.json' --slurpfile c '$SX18H/settings.json' '[\$s[0] | paths(type | . != \"object\" and . != \"array\") as \$p | (\$s[0] | getpath(\$p)) == (\$c[0] | getpath(\$p))] | (length > 0 and all)' >/dev/null"

section "== status names a Mac whose model has no shared effort entry (#828) =="
# Effort is shared per FULL model name, and settings.json names an alias ("opus"). The day the alias
# moves to a newer model, that model has no entry, runs at its own default, and nothing said so. The
# alias is resolved by the claude command itself, never a hand kept list: `claude -p --bare "/model"`
# is answered locally (measured on 2.1.291: a synthetic reply, total_cost_usd 0), and its init line
# carries the full model the session resolved to. The stub below speaks that same stream (L2: no
# real Claude Code), resolving whatever --model it is given through ME_MAP, and logs every call.
ME="$WORK/me828"; mkdir -p "$ME"
ME_FAKE="$ME/claude"; ME_LOG="$ME/calls"
cat > "$ME_FAKE" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$ME_LOG"
[ -n "${ME_FAIL:-}" ] && { echo "boom" >&2; exit 3; }
m=""; prev=""
for a in "$@"; do [ "$prev" = "--model" ] && m="$a"; prev="$a"; done
[ -n "$m" ] || m=default
full="$(printf '%s\n' "$ME_MAP" | tr ',' '\n' | awk -F= -v k="$m" '$1 == k && !got { print $2; got = 1 }')"
[ -n "$full" ] || exit 0
printf '{"type":"system","subtype":"init","model":"%s"}\n' "$full"
printf '{"type":"result","subtype":"success","result":"Current model","total_cost_usd":0}\n'
STUB
chmod +x "$ME_FAKE"
# Its own fixtures, so the section runs alone (SECTION_ONLY) as well as after the one above.
me_repo(){ mkdir -p "$1/payload"; printf '%s\n' "$2" > "$1/payload/settings.shared.json"; }
ME_ORIG='{"model":"opus","permissions":{"allow":["Bash(ls)"]}}'
ME_R="$WORK/me828-repo"; me_repo "$ME_R" '{"ultracode": false, "modelSettings": {"claude-opus-5-5": {"effortLevel": "high"}}}'
ME_H="$WORK/me828-home"; mkdir -p "$ME_H"
jq -c '. + {modelSettings: {"claude-opus-5-5": {effortLevel: "high"}}}' <<< "$ME_ORIG" > "$ME_H/settings.json"
me_status(){   # extra env as arguments -> status output
  : > "$ME_LOG"
  env ME_LOG="$ME_LOG" "$@" CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true
}

# The control first: the alias resolves to the model the file names, so nothing is said.
out_me1="$(me_status SYNC_CLAUDE_BIN="$ME_FAKE" ME_MAP='opus=claude-opus-5-5')"
dbg "#828 alias on the shared model: $out_me1"
check "#828 the alias was resolved through the claude command, with settings.json's model" \
  "grep -q -- '--model opus' '$ME_LOG' && grep -q -- '/model' '$ME_LOG'"
check "#828 asked in print mode, bare, so no hook, plugin or session file is touched" \
  "grep -q -- '-p ' '$ME_LOG' && grep -q -- '--bare' '$ME_LOG' && grep -q -- '--no-session-persistence' '$ME_LOG'"
check "#828 a model the shared file names is not reported" "! grep -q 'no shared effort' <<< \"\$out_me1\""

# The alias moved: the newer model has no entry, so it runs at its own default.
out_me2="$(me_status SYNC_CLAUDE_BIN="$ME_FAKE" ME_MAP='opus=claude-opus-6')"
dbg "#828 alias moved: $out_me2"
check "#828 a model with no shared effort entry is named, with the alias it came from" \
  "line_has \"\$out_me2\" 'no shared effort' 'claude-opus-6' 'opus'"
check "#828 and the line says the shared level does not apply to it" \
  "line_has \"\$out_me2\" 'claude-opus-6' 'its own default'"
check "#828 and names the entry to add, at the level the file already shares" \
  "line_has \"\$out_me2\" '\"claude-opus-6\"' 'effortLevel' 'high' 'settings.shared.json'"
# A context window suffix is part of how the session names its model, not of the settings key.
out_me3="$(me_status SYNC_CLAUDE_BIN="$ME_FAKE" ME_MAP='opus=claude-opus-5-5[1m]')"
check "#828 a model carrying a context suffix is matched on its full name" "! grep -q 'no shared effort' <<< \"\$out_me3\""

# A settings.json naming no model runs the default, so no --model is passed and the default is resolved.
jq -c 'del(.model)' <<< "$ME_ORIG" > "$ME_H/settings.json"
out_me4="$(me_status SYNC_CLAUDE_BIN="$ME_FAKE" ME_MAP='default=claude-sonnet-6')"
check "#828 with no model in settings.json, no --model is passed" "! grep -q -- '--model' '$ME_LOG'"
check "#828 and the default model is the one judged" "line_has \"\$out_me4\" 'no shared effort' 'claude-sonnet-6' 'default'"
printf '%s\n' "$ME_ORIG" > "$ME_H/settings.json"

# Every way the question cannot be answered is said as that, never as the model being fine (L98, L11).
out_me5="$(me_status SYNC_CLAUDE_BIN="$WORK/no-such-claude-here")"
check "#828 with no claude command it says the check could not run" \
  "line_has \"\$out_me5\" 'could not check' 'shared effort' 'no claude command'"
out_me6="$(me_status SYNC_CLAUDE_BIN="$ME_FAKE" ME_FAIL=1)"
check "#828 a claude that fails is said as that, with its exit code" \
  "line_has \"\$out_me6\" 'could not check' 'shared effort' 'exit 3'"
out_me7="$(me_status SYNC_CLAUDE_BIN="$ME_FAKE" ME_MAP='')"
check "#828 an answer naming no model is said as that" \
  "line_has \"\$out_me7\" 'could not check' 'shared effort' 'named no model'"
# Status itself still finishes after any of them.
# Judged by status's exit code, since `status` runs under set -e: a report returning non zero stops
# every report after it and exits non zero, while no heading is certain to print after this one.
: > "$ME_LOG"
env SYNC_CLAUDE_BIN="$ME_FAKE" ME_FAIL=1 ME_LOG="$ME_LOG" CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status >/dev/null 2>&1; _me6_rc=$?
check "#828 and status still finishes cleanly after a failed check" "[ '$_me6_rc' -eq 0 ] && [ -s '$ME_LOG' ]"

# A shared file with no per model effort asks nothing at all.
ME_R2="$WORK/me828-repo2"; me_repo "$ME_R2" '{"ultracode": false}'
: > "$ME_LOG"
out_me8="$(SYNC_CLAUDE_BIN="$ME_FAKE" ME_LOG="$ME_LOG" ME_MAP='opus=claude-opus-6' CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_R2" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#828 with no shared effort to apply, claude is not asked" "[ ! -s '$ME_LOG' ]"
check "#828 and nothing is said" "! grep -q 'shared effort' <<< \"\$out_me8\""

# The REAL shared file covers the model Dan made his default on 2026-11-09 (#2547), as well as the
# one it replaced, so status says nothing on a Mac running either. Read from this checkout's payload,
# never a fixture, since the fixture would only prove what this suite wrote.
ME_R3="$WORK/me828-repo3"; mkdir -p "$ME_R3/payload"
cp "$(dirname "$SCRIPT")/payload/settings.shared.json" "$ME_R3/payload/settings.shared.json"
for me_m in claude-fable-5-2 claude-opus-5-5; do
  : > "$ME_LOG"
  out_me9="$(SYNC_CLAUDE_BIN="$ME_FAKE" ME_LOG="$ME_LOG" ME_MAP="opus=$me_m" CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_R3" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
  check "#2547 the shared settings file shares an effort for $me_m, so status asks and says nothing" \
    "[ -s '$ME_LOG' ] && ! grep -q 'no shared effort' <<< \"\$out_me9\""
done
check "#2547 and the effort it shares for Fable is high, as Dan approved" \
  "[ \"\$(jq -r '.modelSettings[\"claude-fable-5-2\"].effortLevel' '$ME_R3/payload/settings.shared.json')\" = high ]"

# The builder tiers (#2652): the orchestrate skill dispatches builders on sonnet, fable or opus, and
# Claude Code runs an agent on another model at THAT model's own saved effort. So status also asks
# which full model each alias the tiers name resolves to, and says when one has no shared effort.
ME_TIER_MAP='opus=claude-opus-5-5,fable=claude-fable-5-2,sonnet=claude-sonnet-5-5'
ME_T1="$WORK/me2652-repo"; me_repo "$ME_T1" '{"modelSettings": {"claude-opus-5-5": {"effortLevel": "high"}, "claude-fable-5-2": {"effortLevel": "high"}}}'
mkdir -p "$ME_T1/payload/skills/orchestrate"
cat > "$ME_T1/payload/skills/orchestrate/SKILL.md" <<'TIERS'
- Sonnet, with `model: "sonnet"` on the Agent call, for three kinds.
- Fable, with `model: "fable"`, for design.
- Opus, with `model: "opus"`, for everything else.
TIERS
: > "$ME_LOG"
out_t1="$(SYNC_CLAUDE_BIN="$ME_FAKE" ME_LOG="$ME_LOG" ME_MAP="$ME_TIER_MAP" CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_T1" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
dbg "#2652 sonnet has no shared effort: $out_t1"
check "#2652 a tier model with no shared effort is named, with its alias" \
  "line_has \"\$out_t1\" 'no shared effort' 'claude-sonnet-5-5' 'sonnet'"
check "#2652 and names the entry to add" \
  "line_has \"\$out_t1\" '\"claude-sonnet-5-5\"' 'effortLevel' 'settings.shared.json'"
check "#2652 and the tier models that do have one are not named" \
  "! line_has \"\$out_t1\" 'builder tier model fable' && ! line_has \"\$out_t1\" 'builder tier model opus'"
check "#2652 every alias the tiers name was asked about" \
  "grep -q -- '--model sonnet' '$ME_LOG' && grep -q -- '--model fable' '$ME_LOG'"
# Failure path: an alias the claude command cannot resolve is said as that, never as fine (L98).
out_t2="$(SYNC_CLAUDE_BIN="$ME_FAKE" ME_LOG="$ME_LOG" ME_MAP='opus=claude-opus-5-5' CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_T1" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#2652 a tier alias that resolves to nothing is said as could not check" \
  "line_has \"\$out_t2\" 'could not check' 'sonnet' 'named no model'"
# The REAL files: every model the real tiers use has a shared effort, so status says nothing.
ME_T3="$WORK/me2652-repo3"; mkdir -p "$ME_T3/payload/skills/orchestrate"
cp "$(dirname "$SCRIPT")/payload/settings.shared.json" "$ME_T3/payload/settings.shared.json"
cp "$(dirname "$SCRIPT")/payload/skills/orchestrate/SKILL.md" "$ME_T3/payload/skills/orchestrate/SKILL.md"
out_t3="$(SYNC_CLAUDE_BIN="$ME_FAKE" ME_LOG="$ME_LOG" ME_MAP="$ME_TIER_MAP" CLAUDE_HOME="$ME_H" SYNC_REPO="$ME_T3" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
check "#2652 the shared settings file shares an effort for every real builder tier model" \
  "! grep -q 'no shared effort' <<< \"\$out_t3\" && ! grep -q 'could not check' <<< \"\$out_t3\""
check "#2652 and the effort it shares for Sonnet is high, as Dan approved" \
  "[ \"\$(jq -r '.modelSettings[\"claude-sonnet-5-5\"].effortLevel' '$ME_T3/payload/settings.shared.json')\" = high ]"

section "== status says when the pinned TypeScript compiler is not installed (#833) =="
# The strict mod type check needs the compiler pinned in tools/typescript, installed by hand once
# per checkout, and without it the hook suite's type check says UNMEASURED on every run, which reads
# as background noise. Status names it, against the version the pin asks for, with the command.
TC="$WORK/tc833"; TC_R="$TC/repo"; TC_H="$TC/home"; mkdir -p "$TC_R/tools/typescript" "$TC_H"
printf '{"private": true, "devDependencies": {"typescript": "7.0.2"}}\n' > "$TC_R/tools/typescript/package.json"
tc_status(){ CLAUDE_HOME="$TC_H" SYNC_REPO="$TC_R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true; }
out_tc1="$(tc_status)"
check "#833 a checkout without the pinned compiler is named, with the version it pins" \
  "line_has \"\$out_tc1\" 'TypeScript' '7.0.2' 'not installed'"
check "#833 and the command that installs it, for this checkout" \
  "line_has \"\$out_tc1\" 'not installed' 'npm ci --prefix $TC_R/tools/typescript'"
check "#833 and what goes unchecked meanwhile" "line_has \"\$out_tc1\" 'strict mod type check' 'UNMEASURED'"
check "#1496 and that the check installs it on its first run, so it is unmeasured only where it cannot" \
  "line_has \"\$out_tc1\" 'installs it on its first run' 'only where that cannot'"
mkdir -p "$TC_R/tools/typescript/node_modules/typescript"
printf '{"name": "typescript", "version": "7.0.1"}\n' > "$TC_R/tools/typescript/node_modules/typescript/package.json"
out_tc2="$(tc_status)"
check "#833 a different version installed is named against the pin" "line_has \"\$out_tc2\" '7.0.1' '7.0.2'"
printf '{"name": "typescript", "version": "7.0.2"}\n' > "$TC_R/tools/typescript/node_modules/typescript/package.json"
out_tc3="$(tc_status)"
check "#833 the pinned version installed says nothing" "! grep -q 'pinned TypeScript' <<< \"\$out_tc3\""
rm -rf "$TC_R/tools"
out_tc4="$(tc_status)"
check "#833 a repository with no pin says nothing" "! grep -q 'pinned TypeScript' <<< \"\$out_tc4\""

section "== status names a managed settings file that lets the security default sit first (#876) =="
# Both Macs hold /Library/Application Support/ClaudeCode/managed-settings.json with an empty
# prependPlugins, which keeps Claude Code's built-in security default from seating itself ahead of
# every mod and routing their classic and prompt hooks past them (#875). The sync cannot carry it,
# since it lives outside ~/.claude, so a new Mac, or one where it was lost, says so here. Reads the
# file only: no claude run.
MS="$WORK/ms876"; MS_H="$MS/home"; MS_R="$MS/repo"; mkdir -p "$MS_H" "$MS_R"
MS_F="$MS/managed settings.json"
printf '{"hooks":{}}\n' > "$MS_H/settings.json"
ms_status(){ SYNC_MANAGED_SETTINGS="$MS_F" CLAUDE_HOME="$MS_H" SYNC_REPO="$MS_R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true; }
rm -f "$MS_F"
out_ms1="$(ms_status)"
dbg "#876 status with no managed file: $out_ms1"
check "#876 a missing managed settings file is named, by its path" \
  "line_has \"\$out_ms1\" 'missing' 'ms876/managed settings.json'"
check "#876 with the exact command that creates it" \
  "line_has \"\$out_ms1\" 'sudo' 'prependPlugins\": \[\]' 'ms876/managed settings.json'"
check "#876 and what goes wrong without it" "line_has \"\$out_ms1\" 'security default' 'mod'"
printf '{"prependPlugins": []}\n' > "$MS_F"
out_ms2="$(ms_status)"
check "#876 a good managed settings file says nothing" "! grep -qi 'managed settings' <<< \"\$out_ms2\""
# The positive control for that silence: the same run reached the report beside it.
check "#876 fixture: the quiet run is a real status run" "line_has \"\$out_ms2\" 'plugin' 'per Mac'"
printf '{"prependPlugins": ["sec-default@builtin", "superpowers@superpowers-dev"]}\n' > "$MS_F"
out_ms3="$(ms_status)"
dbg "#876 status with sec-default listed: $out_ms3"
check "#876 a file listing the security default in prependPlugins is named" \
  "line_has \"\$out_ms3\" 'sec-default@builtin' 'ms876/managed settings.json'"
check "#876 with the command that takes it out and keeps the rest" \
  "line_has \"\$out_ms3\" 'sudo' 'jq' 'sec-default' 'ms876/managed settings.json'"
# Managed settings with no prependPlugins at all is the state that SEATS it (any managed settings do).
printf '{"permissions": {}}\n' > "$MS_F"
out_ms4="$(ms_status)"
check "#876 a file with no prependPlugins list is named too" \
  "line_has \"\$out_ms4\" 'prependPlugins' 'ms876/managed settings.json' 'sudo'"
printf '{"prependPlugins": [\n' > "$MS_F"
out_ms5="$(ms_status)"
check "#876 and a file that is not valid JSON" \
  "line_has \"\$out_ms5\" 'not valid JSON' 'ms876/managed settings.json'"

section "== an apply leaves no expanded copy of the payload behind (#641) =="
# apply_source_dir set EXPANDED_ROOT inside a command substitution at every call site, so the parent
# never saw it and cleanup_expanded removed nothing: every apply left a claude-sync-expand copy of the
# tokenized trees in the scratch home, 12 of them found on 2026-10-04. A scratch root of its own, so
# a sibling shard's run cannot put one there while this looks (L134).
E41R="$WORK/e641-repo"; git init -q "$E41R"; mkdir -p "$E41R/payload/hooks" "$E41R/payload/agents"
printf '#!/usr/bin/env bash\n# runs __CLAUDE_HOME__/hooks/x.sh\n' > "$E41R/payload/hooks/tok.sh"
printf 'an agent that reads __CLAUDE_HOME__/agents/notes.md\n' > "$E41R/payload/agents/tok.md"
E41H="$WORK/e641-home"; mkdir -p "$E41H"; echo '{"hooks":{}}' > "$E41H/settings.json"
E41S="$WORK/e641-scratch"; mkdir -p "$E41S"
e641_pull(){ SYNC_SCRATCH_ROOT="$E41S" CLAUDE_HOME="$E41H" SYNC_REPO="$E41R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true; }
e641_pull >/dev/null
# The positive control: the expanded copy really was made and used, or a count of zero proves nothing.
check "#641 fixture: the apply put this Mac's home path into the tokenized files" \
  "grep -qF '$E41H/hooks/x.sh' '$E41H/hooks/tok.sh' && grep -qF '$E41H/agents/notes.md' '$E41H/agents/tok.md'"
check "#641 an apply leaves no claude-sync-expand copy behind" \
  "[ \"\$(find '$E41S' -name 'claude-sync-expand.*' 2>/dev/null | wc -l | tr -d ' ')\" = 0 ]"
e641_pull >/dev/null
check "#641 nor does a second apply with nothing new" \
  "[ \"\$(find '$E41S' -name 'claude-sync-expand.*' 2>/dev/null | wc -l | tr -d ' ')\" = 0 ]"
# And as production runs it, with no SYNC_SCRATCH_ROOT at all, so the root comes from TMPDIR (review
# of #785, which asked whether the guard in cleanup_expanded skips the cleanup when it is unset).
E41T="$WORK/e641-tmpdir"; mkdir -p "$E41T"; rm -rf "$E41H/hooks" "$E41H/agents"
env -u SYNC_SCRATCH_ROOT TMPDIR="$E41T" CLAUDE_HOME="$E41H" SYNC_REPO="$E41R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#641 fixture: with no scratch root set, the apply still expanded the tokenized files" "grep -qF '$E41H/hooks/x.sh' '$E41H/hooks/tok.sh'"
check "#641 and with no scratch root set, it leaves no expanded copy in TMPDIR either" \
  "[ \"\$(find '$E41T' -name 'claude-sync-expand.*' 2>/dev/null | wc -l | tr -d ' ')\" = 0 ]"

section "== a held back hooks block is written to the sync log, naming the hook (#592) =="
# 2026-10-02: Dans-MacBook-Pro showed "held back the hooks block: a hook is registered for tools its
# header does not declare" and the sync log held no matching line, so by the time anyone looked the
# transient fault could not be attributed to any hook. The verdict now goes to the log with a time,
# whichever entry point ran the send.
unset SYNC_NO_GIT
L92B="$WORK/l592-bare.git"; git init -q --bare "$L92B"
L92R="$WORK/l592-repo"; git clone -q "$L92B" "$L92R" 2>/dev/null
L92H="$WORK/l592-home"; mkdir -p "$L92H/hooks"
printf '#!/usr/bin/env bash\n#\n# fencegate.sh\n# Claude Code PreToolUse(Edit|Write) hook: a fixture.\n' > "$L92H/hooks/fencegate.sh"
l592_settings(){ jq -n --arg m "$1" --arg c "$L92H/hooks/fencegate.sh" '{hooks: {PreToolUse: [{matcher: $m, hooks: [{type: "command", command: $c}]}]}}' > "$L92H/settings.json"; }
L92LOG="$WORK/l592.log"; : > "$L92LOG"
l592_push(){ SYNC_LOG_FILE="$L92LOG" CLAUDE_HOME="$L92H" SYNC_REPO="$L92R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1 || true; }
# Control first (L159): a sound block writes nothing to the log.
l592_settings 'Edit|Write'
l592_push >/dev/null
check "#592 a hooks block that is published writes no held back line to the log" "! grep -q 'hooks block' '$L92LOG'"
l592_settings 'Bash'
out_l592="$(l592_push)"
check "#592 fixture: the send held the block back" "line_has \"\$out_l592\" 'hooks block' 'NOT published'"
dbg "#592 log after the held back send: $(cat "$L92LOG")"
_l592log="$(cat "$L92LOG" 2>/dev/null || true)"
check "#592 the held back block is written to the sync log, naming the hook and the tool" \
  "line_has \"\$_l592log\" 'hooks block' 'fencegate.sh' 'Bash'"
# The other ways the block is held back reach the log too (review of #785): an unreadable
# settings.json is the commonest of them.
cp "$L92H/settings.json" "$WORK/l592-settings.good"; printf '{ not json\n' > "$L92H/settings.json"
l592_push >/dev/null
_l592bad="$(cat "$L92LOG" 2>/dev/null || true)"
check "#592 a hooks block held back because settings.json cannot be read is logged too" \
  "line_has \"\$_l592bad\" '^20[0-9][0-9]-' 'hooks block' 'could not be read'"
cp "$WORK/l592-settings.good" "$L92H/settings.json"
check "#592 with a time on the line" "line_has \"\$_l592log\" '^20[0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]' 'hooks block'"

section "== an empty folder on a Mac that never held files there clears nothing from the shared copy (#627) =="
# Found 2026-10-03 testing #606: a Mac whose hooks, agents, commands, audits or mods folder exists
# but is empty mirrored that empty folder over the shared copy with --delete, and the tree was gone
# from the repo until another Mac sent it back. An empty folder is what a fresh Mac has, not a
# deletion: it clears the shared copy only where this Mac held files in that tree before (L5).
unset SYNC_NO_GIT
E27B="$WORK/e627-bare.git"; git init -q --bare -b main "$E27B"
E27A="$WORK/e627-A"; git clone -q "$E27B" "$E27A" 2>/dev/null
E27HA="$WORK/e627-homeA"; mkdir -p "$E27HA/hooks" "$E27HA/agents"; echo '{"hooks":{}}' > "$E27HA/settings.json"; printf '# rules\n' > "$E27HA/CLAUDE.md"
printf '#!/usr/bin/env bash\necho a\n' > "$E27HA/hooks/a.sh"
printf 'an agent\n' > "$E27HA/agents/x.md"
mkskill "$E27HA/skills/s627/SKILL.md" 'a skill for #627'
CLAUDE_HOME="$E27HA" SYNC_REPO="$E27A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#627 fixture: the first Mac's trees reached the shared repo" \
  "git -C '$E27B' show main:payload/hooks/a.sh >/dev/null 2>&1 && git -C '$E27B' show main:payload/agents/x.md >/dev/null 2>&1 && git -C '$E27B' show main:payload/skills/s627/SKILL.md >/dev/null 2>&1"
# A fresh Mac: the folders exist and are empty, and it has never applied or sent anything.
E27C="$WORK/e627-B"; git clone -q "$E27B" "$E27C" 2>/dev/null
E27HB="$WORK/e627-homeB"; mkdir -p "$E27HB/hooks" "$E27HB/agents" "$E27HB/skills"; echo '{"hooks":{}}' > "$E27HB/settings.json"; printf '# rules\n' > "$E27HB/CLAUDE.md"
# Generated output at the TOP of a tree is not content either (review of #785): it never travels.
mkdir -p "$E27HB/agents/.claude-plugin/types" "$E27HB/hooks/__pycache__"
printf 'declare module "x" {}\n' > "$E27HB/agents/.claude-plugin/types/x.d.ts"
printf 'cache\n' > "$E27HB/hooks/__pycache__/notes.txt"
# Nor is a per Mac *.local.json (#675): the send leaves it out, so a tree holding only one is empty.
printf '{}\n' > "$E27HB/hooks/settings.local.json"
# Nor a backup copy of one (#1089), which the send leaves out the same way.
printf '{}\n' > "$E27HB/hooks/settings.local.json.bak-2026-10-12"
out_627="$(CLAUDE_HOME="$E27HB" SYNC_REPO="$E27C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#627 the fresh Mac's send: $out_627"
check "#627 a fresh Mac's empty hooks folder does not clear hooks from the shared repo" "git -C '$E27B' show main:payload/hooks/a.sh >/dev/null 2>&1"
check "#627 nor its empty agents folder the agents" "git -C '$E27B' show main:payload/agents/x.md >/dev/null 2>&1"
check "#627 nor its empty skills folder the skills" "git -C '$E27B' show main:payload/skills/s627/SKILL.md >/dev/null 2>&1"
check "#627 and the send says why it left the tree alone" "line_has \"\$out_627\" 'hooks' 'empty' 'never held'"
# The control (L159): the Mac that DID hold hooks deletes its last one, and that deletion travels.
rm -f "$E27HA/hooks/a.sh"
CLAUDE_HOME="$E27HA" SYNC_REPO="$E27A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1
check "#627 a Mac that held hooks and deleted the last one still clears them from the shared repo" \
  "! git -C '$E27B' show main:payload/hooks/a.sh >/dev/null 2>&1"
check "#627 while its other trees stay where they were" "git -C '$E27B' show main:payload/agents/x.md >/dev/null 2>&1"

section "== a skills folder holding only a nested .trash is empty to the send, as rsync reads the excludes (#2017) =="
# tree_holds_files parsed skill_excludes itself and matched an unanchored name (.trash, a plugin
# skill) only as the FIRST part of a path, while rsync leaves it out at any depth (L263, the same
# split #2004 fixed in payload_path_applied). So a skills folder holding nothing but a .trash folder
# inside a skill read as holding files. The send's own call is saved by the refusal of a folder with
# no SKILL.md, but the record of trees this Mac held (.trees-seen) passes only the shared excludes,
# so it recorded skills as held, and the NEXT send read the empty folder as a deletion and mirrored
# it over the shared copy with --delete, clearing every skill there. It now reads the paths through
# carried_skill_paths, the shared reading.
TS17B="$WORK/t2017-bare.git"; git init -q --bare -b main "$TS17B"
TS17A="$WORK/t2017-A"; git clone -q "$TS17B" "$TS17A" 2>/dev/null
TS17HA="$WORK/t2017-homeA"; mkdir -p "$TS17HA"; echo '{"hooks":{}}' > "$TS17HA/settings.json"; printf '# rules\n' > "$TS17HA/CLAUDE.md"
mkskill "$TS17HA/skills/s2017/SKILL.md" 'a skill for #2017'
CLAUDE_HOME="$TS17HA" SYNC_REPO="$TS17A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#2017 fixture: the first Mac's skill reached the shared repo" \
  "git -C '$TS17B' show main:payload/skills/s2017/SKILL.md >/dev/null 2>&1"
# A fresh Mac whose skills folder holds only a .trash folder inside a skill, below the top of skills/.
TS17C="$WORK/t2017-B"; git clone -q "$TS17B" "$TS17C" 2>/dev/null
TS17HB="$WORK/t2017-homeB"; mkdir -p "$TS17HB/skills/old-skill/.trash/1791477119124-1742-63QYDV/gone"
echo '{"hooks":{}}' > "$TS17HB/settings.json"; printf '# rules\n' > "$TS17HB/CLAUDE.md"
mkskill "$TS17HB/skills/old-skill/.trash/1791477119124-1742-63QYDV/gone/SKILL.md" 'a skill set aside'
out_2017="$(CLAUDE_HOME="$TS17HB" SYNC_REPO="$TS17C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#2017 the fresh Mac's send: $out_2017"
check "#2017 a skills folder holding only a nested .trash does not clear the skills from the shared repo" \
  "git -C '$TS17B' show main:payload/skills/s2017/SKILL.md >/dev/null 2>&1"
check "#2017 and the send says why it left the skills alone" "line_has \"\$out_2017\" 'NOT clearing skills' 'never held'"
check "#2017 and the nested .trash never reaches the shared repo" \
  "! git -C '$TS17B' ls-tree -r --name-only main -- payload/skills | grep -q '\.trash'"
check "#2017 the send does not record the skills folder as one this Mac held files in" \
  "! grep -qx skills '$TS17C/.trees-seen'"
# The next send is where a wrong record bit: the folder read as held, so as a deletion.
out_2017b="$(CLAUDE_HOME="$TS17HB" SYNC_REPO="$TS17C" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#2017 the fresh Mac's second send: $out_2017b"
check "#2017 so a second send from that Mac still leaves the shared skills where they are" \
  "git -C '$TS17B' show main:payload/skills/s2017/SKILL.md >/dev/null 2>&1"
# THE FAILURE PATH. An empty answer from the filter means "nothing here travels", so a filter that
# FAILS (the list unreadable, so the tool's stand in runs and exits) must answer "holds files", or a
# broken reader would read every skills folder as empty. Called directly, as #2004's is: every run
# that reaches skills/ stops first at require_unmanaged_skill_list, so the stand in is the last line.
TS17_TREE="$WORK/t2017-tree/skills"; mkdir -p "$TS17_TREE/old-skill/.trash/x"
echo 'set aside' > "$TS17_TREE/old-skill/.trash/x/SKILL.md"
TS17_FN_OK="$WORK/t2017-fn-ok.sh"; TS17_FN_BAD="$WORK/t2017-fn-bad.sh"
sed -n '/^LOCAL_FILE_GLOBS=/p;/^tree_holds_files(){/,/^}/p' "$SCRIPT" > "$TS17_FN_OK"
sed -n '/^LOCAL_FILE_GLOBS=/p;/^unmanaged_skill_list_unreadable(){/,/^}/p;/^  carried_skill_paths(){ /p;/^tree_holds_files(){/,/^}/p' "$SCRIPT" > "$TS17_FN_BAD"
ts17_rc_ok=0
fn_drive 'set -eo pipefail; . "$1"; . "$2"; tree_holds_files "$3"' \
  "$(dirname "$SCRIPT")/payload/hooks/lib/unmanaged-skills.sh" "$TS17_FN_OK" "$TS17_TREE" >/dev/null 2>&1 || ts17_rc_ok=$?
ts17_rc_bad=0
ts17_err_bad="$(UNMANAGED_SKILLS_LIB=/nowhere fn_drive 'set -eo pipefail; . "$1"; tree_holds_files "$2"' "$TS17_FN_BAD" "$TS17_TREE" 2>&1)" || ts17_rc_bad=$?
dbg "#2017 failure path: ok rc=$ts17_rc_ok, bad rc=$ts17_rc_bad, said: $ts17_err_bad"
check "#2017 fixture: the tool's stand in for an unreadable list was extracted" "grep -q '^  carried_skill_paths(){ ' '$TS17_FN_BAD'"
check "#2017 with the shared list read, a skills folder holding only a nested .trash is empty" "[ \"\$ts17_rc_ok\" -eq 1 ]"
check "#2017 with the list unreadable, it answers holds files rather than empty, and says why" \
  "[ \"\$ts17_rc_bad\" -eq 0 ] && line_has \"\$ts17_err_bad\" 'cannot read the list of skills' 'no skills path was judged'"
# The controls, read the same way: `synced` is anchored to the top of skills/, so a `synced` folder
# inside a real skill is content, while the top level one, the Claude app's downloads, is not.
TS17_SYN="$WORK/t2017-syn/skills"; mkdir -p "$TS17_SYN/real-skill/synced"
echo 'ordinary config in a folder that happens to be called synced' > "$TS17_SYN/real-skill/synced/kept.md"
TS17_TOP="$WORK/t2017-top/skills"; mkdir -p "$TS17_TOP/synced/acct"
echo 'a downloaded skill' > "$TS17_TOP/synced/acct/dl.md"
ts17_rc_syn=0
fn_drive 'set -eo pipefail; . "$1"; . "$2"; tree_holds_files "$3"' \
  "$(dirname "$SCRIPT")/payload/hooks/lib/unmanaged-skills.sh" "$TS17_FN_OK" "$TS17_SYN" >/dev/null 2>&1 || ts17_rc_syn=$?
ts17_rc_top=0
fn_drive 'set -eo pipefail; . "$1"; . "$2"; tree_holds_files "$3"' \
  "$(dirname "$SCRIPT")/payload/hooks/lib/unmanaged-skills.sh" "$TS17_FN_OK" "$TS17_TOP" >/dev/null 2>&1 || ts17_rc_top=$?
check "#2017 a synced folder inside a real skill is content" "[ \"\$ts17_rc_syn\" -eq 0 ]"
check "#2017 while the top level synced folder alone is not" "[ \"\$ts17_rc_top\" -eq 1 ]"
# A held back path is still the caller's own anchored exclude, judged as before.
ts17_rc_held=0
fn_drive 'set -eo pipefail; . "$1"; . "$2"; tree_holds_files "$3" --exclude=/real-skill' \
  "$(dirname "$SCRIPT")/payload/hooks/lib/unmanaged-skills.sh" "$TS17_FN_OK" "$TS17_SYN" >/dev/null 2>&1 || ts17_rc_held=$?
check "#2017 and a skill the caller holds back is still left out" "[ \"\$ts17_rc_held\" -eq 1 ]"
# Those calls hand fn_drive the checkout's own library first, so its driver must land in scratch,
# never beside that library in the payload the sync carries (#2538). The driver prints its own path
# and lists the library's folder while it runs, so a driver written beside the library shows up in
# that listing, and one written outside scratch shows in its path.
ts2538_lib="${SCRIPT%/*}/payload/hooks/lib"
ts2538_before="$(ls -A "$ts2538_lib")"
ts2538_out="$(fn_drive 'printf "%s\n" "$0"; ls -A "${1%/*}"' "$ts2538_lib/unmanaged-skills.sh" 2>/dev/null)"
ts2538_drv="${ts2538_out%%$'\n'*}"
ts2538_during="${ts2538_out#*$'\n'}"
check "#2538 fn_drive writes no driver into the payload folder it is handed" \
  "[ -n \"\$ts2538_before\" ] && [ \"\$ts2538_during\" = \"\$ts2538_before\" ]"
check "#2538 and runs its driver from the suite's scratch" \
  "case \"\$ts2538_drv\" in \"\$SUITE_SCRATCH_HOME\"/*) true ;; *) false ;; esac"

section "== a watcher stops when it has been replaced or orphaned, and a tick is one watcher (#604) =="
# 2026-10-03: status reported 5 claude-sync watch processes, nested up to 4 deep, one of them a root
# running for almost 5 days, where one watcher is expected. The refusal in do_watch (#251) stops a
# second watcher STARTING, but not the loop half of an old one carrying on: killing a watcher's top
# process ends only that process, and the loop subshell it forked around fswatch lives on,
# reparented, reacting to every edit. And a tick is itself nested subshells that all carry the
# watcher's command line, so a healthy watcher in the middle of a send reads 3 or 4 deep.
W04="$WORK/w604"; mkdir -p "$W04/home/hooks"
W04HITS="$W04/hits"; W04GO="$W04/go"; W04DONE="$W04/fswatch-ended"; W04PID="$W04/watch.pid"
# A fake fswatch: one event, then waits (bounded) for the test, then one more event, then keeps
# writing until the loop has stopped reading, which is how the test knows the loop ended.
w604_fswatch(){ cat > "$W04/fswatch" <<FSEOF
#!/usr/bin/env bash
trap '' PIPE
echo one
n=0; while [ ! -e "$W04GO" ] && [ \$n -lt $((HANG_S * 20)) ]; do sleep 0.05; n=\$((n+1)); done
echo two
# Spaced wider than the loop's one second drain, or a loop still reading would keep draining these
# for ever and never reach the send that shows it carried on.
n=0; while [ \$n -lt 12 ]; do sleep 1.5; echo more 2>/dev/null || { echo ended > "$W04DONE"; exit 0; }; n=\$((n+1)); done
FSEOF
chmod +x "$W04/fswatch"; }
w604_wait(){ hang_wait "$1" 0.05; }
# 1. ORPHANED: the top process is killed outright, and the loop carries on.
w604_fswatch; : > "$W04HITS"; rm -f "$W04GO" "$W04DONE" "$W04PID"
SYNC_FSWATCH="$W04/fswatch" SYNC_WATCH_SEND="printf 'x\n' >> '$W04HITS'" SYNC_WATCH_PID_FILE="$W04PID" \
  CLAUDE_HOME="$W04/home" SYNC_REPO="$WORK/watch-repo-unused" SYNC_NO_NOTIFY=1 bash "$SCRIPT" watch > "$W04/out1" 2>&1 &
w04_root=$!
w604_wait "[ -s '$W04HITS' ]"
check "#604 fixture: the watcher made its first send" "[ \"\$(grep -c . '$W04HITS')\" = 1 ]"
kill -9 "$w04_root" 2>/dev/null || true; wait "$w04_root" 2>/dev/null || true
touch "$W04GO"
w604_wait "[ -e '$W04DONE' ]"
check "#604 the loop of a watcher whose top process was killed sends nothing more" "[ \"\$(grep -c . '$W04HITS')\" = 1 ]"
check "#604 and stops reading, so nothing is left running" "[ -e '$W04DONE' ]"
# 2. REPLACED: another live watcher now holds the pid file.
w604_fswatch; : > "$W04HITS"; rm -f "$W04GO" "$W04DONE" "$W04PID"
printf '#!/usr/bin/env bash\nexec -a "claude-sync watch" sleep 60\n' > "$W04/claude-sync"; chmod +x "$W04/claude-sync"
SYNC_FSWATCH="$W04/fswatch" SYNC_WATCH_SEND="printf 'x\n' >> '$W04HITS'" SYNC_WATCH_PID_FILE="$W04PID" \
  CLAUDE_HOME="$W04/home" SYNC_REPO="$WORK/watch-repo-unused" SYNC_NO_NOTIFY=1 bash "$SCRIPT" watch > "$W04/out2" 2>&1 &
w04_root=$!
w604_wait "[ -s '$W04HITS' ]"
bash "$W04/claude-sync" watch >/dev/null 2>&1 &
w04_other=$!
printf '%s\n' "$w04_other" > "$W04PID"
touch "$W04GO"
w604_wait "[ -e '$W04DONE' ]"
wait "$w04_root" 2>/dev/null || true
check "#604 a watcher whose pid file now names another live watcher sends nothing more" "[ \"\$(grep -c . '$W04HITS')\" = 1 ]"
check "#604 and says it stepped down, naming the one that replaced it" "grep -q \"stepped down.*$w04_other\" '$W04/out2'"
check "#604 and leaves the other watcher's pid file alone" "[ \"\$(head -1 '$W04PID')\" = '$w04_other' ]"
kill -9 "$w04_other" 2>/dev/null || true; wait "$w04_other" 2>/dev/null || true
# 3. A TICK IS ONE WATCHER: the loop and the tick's own nested subshells all carry the command line.
W04PSH="$W04/ps-home"; mkdir -p "$W04PSH"; W04PSR="$W04/ps-repo"; mkdir -p "$W04PSR/payload"
cat > "$W04/ps-tick" <<'PSEOF'
  501     1 03:11:02 /bin/bash /Users/x/claude-config-sync/claude-sync watch
  502   501 03:11:02 /bin/bash /Users/x/claude-config-sync/claude-sync watch
  503   502 00:00:02 /bin/bash /Users/x/claude-config-sync/claude-sync watch
  504   503 00:00:01 /bin/bash /Users/x/claude-config-sync/claude-sync watch
  505   504 00:00:01 /bin/bash /Users/x/claude-config-sync/claude-sync watch
PSEOF
_w04_tick="$(SYNC_PS_FIXTURE="$W04/ps-tick" CLAUDE_HOME="$W04PSH" SYNC_REPO="$W04PSR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
check "#604 one watcher in the middle of a send is not reported as several" "! grep -q 'watcher processes the tool left running' <<< \"\$_w04_tick\""
# Control: an orphaned loop is a second root, and is still reported.
printf '  601     1 4-22:01:02 /bin/bash /Users/x/claude-config-sync/claude-sync watch\n' >> "$W04/ps-tick"
_w04_two="$(SYNC_PS_FIXTURE="$W04/ps-tick" CLAUDE_HOME="$W04PSH" SYNC_REPO="$W04PSR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
check "#604 while a second root beside it still is" "grep -q 'watcher processes the tool left running' <<< \"\$_w04_two\""

section "== a file deleted here is not put back by a pull before the next send (#781) =="
# The mirror image of #627, found by the agent working on it on 2026-10-05: the apply protected
# local edits only for files that still exist here, so a file deleted on this Mac was copied back
# from the shared copy by a pull that ran before the next send, and the deletion silently did not
# stick. A file the shared copy held at this Mac's last apply, unchanged since, and gone from here
# now, is a deletion made here (L5, L625).
unset SYNC_NO_GIT
D81B="$WORK/d781-bare.git"; git init -q --bare -b main "$D81B"
D81A="$WORK/d781-A"; git clone -q "$D81B" "$D81A" 2>/dev/null
D81H="$WORK/d781-home"; mkdir -p "$D81H/hooks"; echo '{"hooks":{}}' > "$D81H/settings.json"; printf '# rules\n' > "$D81H/CLAUDE.md"
printf '#!/usr/bin/env bash\necho a\n' > "$D81H/hooks/a.sh"
printf '#!/usr/bin/env bash\necho b\n' > "$D81H/hooks/b.sh"
printf '#!/usr/bin/env bash\necho c\n' > "$D81H/hooks/c.sh"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" sync >/dev/null 2>&1
check "#781 fixture: the three hooks are in the shared repo and applied here" \
  "git -C '$D81B' show main:payload/hooks/b.sh >/dev/null 2>&1 && [ -s '$D81A/.last-applied' ]"
# The other Mac changes c.sh and adds d.sh, from a checkout that is not a sync clone.
D81D="$WORK/d781-dev"; git clone -q "$D81B" "$D81D" 2>/dev/null
printf '#!/usr/bin/env bash\necho c changed\n' > "$D81D/payload/hooks/c.sh"
printf '#!/usr/bin/env bash\necho d\n' > "$D81D/payload/hooks/d.sh"
git -C "$D81D" add payload && git -C "$D81D" -c user.name=t -c user.email=t@e commit -q -m 'the other Mac' 2>/dev/null && git -C "$D81D" push -q origin main 2>/dev/null
# This Mac deletes b.sh and c.sh, then pulls before it sends.
rm -f "$D81H/hooks/b.sh" "$D81H/hooks/c.sh"
out_781="$(CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#781 the pull after a deletion: $out_781"
check "#781 a pull does not put back a file deleted here" "[ ! -e '$D81H/hooks/b.sh' ]"
check "#781 and says it left the deletion alone" "line_has \"\$out_781\" 'left' 'hooks/b.sh'"
check "#781 a file the other Mac added still arrives" "[ -f '$D81H/hooks/d.sh' ]"
# A deletion here and an edit there is not a deletion to carry: the newer version is restored,
# which loses nothing (L5).
check "#781 a file deleted here that the other Mac has since changed is restored, newer version" "grep -q 'c changed' '$D81H/hooks/c.sh'"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#781 and the next send carries the deletion to the shared repo" "! git -C '$D81B' show main:payload/hooks/b.sh >/dev/null 2>&1"
check "#781 while the other hooks stay" "git -C '$D81B' show main:payload/hooks/a.sh >/dev/null 2>&1 && git -C '$D81B' show main:payload/hooks/d.sh >/dev/null 2>&1"
# THE LAST FILE IN A TREE (review of #785). The pull leaves the folder empty, and an apply that then
# recorded the tree as never held made the next send refuse to clear it (#627's guard), so the
# deletion never reached the shared repo. An apply never drops a tree from the record.
mkdir -p "$D81H/agents"; printf 'the only agent\n' > "$D81H/agents/only.md"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" sync >/dev/null 2>&1
check "#781 fixture: the only agent is in the shared repo" "git -C '$D81B' show main:payload/agents/only.md >/dev/null 2>&1"
rm -f "$D81H/agents/only.md"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#781 a pull leaves the last file of a tree deleted" "[ ! -e '$D81H/agents/only.md' ]"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#781 and the next send carries that deletion too" "! git -C '$D81B' show main:payload/agents/only.md >/dev/null 2>&1"
# A MAC THAT UPGRADES has no .trees-seen yet (review of #785). Its record is seeded from the commit it
# last applied, so a tree it really held is still a tree it held, and deleting the last file in it
# still travels.
mkdir -p "$D81H/commands"; printf 'the only command\n' > "$D81H/commands/only.md"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" sync >/dev/null 2>&1
check "#781 upgrade fixture: the only command is in the shared repo" "git -C '$D81B' show main:payload/commands/only.md >/dev/null 2>&1"
rm -f "$D81A/.trees-seen" "$D81H/commands/only.md"
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
CLAUDE_HOME="$D81H" SYNC_REPO="$D81A" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#781 a Mac with no .trees-seen yet still carries the deletion of a tree's last file" "! git -C '$D81B' show main:payload/commands/only.md >/dev/null 2>&1"

suite_alone_result
