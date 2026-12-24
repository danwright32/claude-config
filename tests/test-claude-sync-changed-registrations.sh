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

section "== a changed field of a registration both sides hold is carried, in both directions (onFailure) =="
# merge_hook_blocks named a registration by its command and nothing else, and kept PRIMARY's copy of
# every command primary held. So a change to any other field of a registration both sides already
# had was invisible to it, and the side that ran first won. On 2026-10-29 PR #1889 added
# "onFailure": "block" to the scanners gate; this Mac had pulled that commit but held it unapplied
# while its tests ran, and at 05:00 the watcher's send merged this Mac's config (primary, without
# the field) over the payload (secondary, with it) and pushed 62f2b1c4, deleting exactly that line
# from main. The #300 and #409 sections above only ever add or remove a whole registration, so
# neither could see it.
#
# The field is carried whatever it is called: a field nothing in claude-sync has heard of travels
# the same way, so the next one Claude Code adds is not dropped either (L620).
unset SYNC_NO_GIT
OFB="$WORK/onfailure-bare.git"; git init -q --bare "$OFB"
OFA_R="$WORK/onfailure-repoA"; git clone -q "$OFB" "$OFA_R" 2>/dev/null
OFA_H="$WORK/onfailure-homeA"; mkdir -p "$OFA_H/hooks"
OFB_R="$WORK/onfailure-repoB"
OFB_H="$WORK/onfailure-homeB"; mkdir -p "$OFB_H/hooks"

# of_settings <home> <scangate entry fields as JSON> <other entry fields as JSON>
#   -> a settings.json with one Bash group holding the scanners gate and one other hook, each the
#      given fields plus its type and command, written with this home's real path as Claude Code has it
of_settings(){
  jq -n --arg h "$1" --argjson s "$2" --argjson o "$3" '{hooks: {PreToolUse: [{matcher: "Bash", hooks: [
      ({type: "command", command: ($h + "/hooks/scangate.sh")} + $s),
      ({type: "command", command: ($h + "/hooks/other.sh")} + $o) ]}]}}' > "$1/settings.json"
}
# of_entry <settings-or-fragment file> <hook file name> -> that entry without its command, compact
of_entry(){
  jq -c --arg c "$2" '[.hooks.PreToolUse[]?.hooks[]? | select((.command // "") | endswith("/hooks/" + $c)) | del(.command)]' "$1" 2>/dev/null
}
of_sync(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1; }
of_pull(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1; }
OF_BASE='{"timeout":180,"statusMessage":"Scanning"}'
OF_NEW='{"timeout":180,"onFailure":"block","statusMessage":"Scanning","futureField":{"nested":[1,2]}}'

# A publishes the base, and B applies it.
of_settings "$OFA_H" "$OF_BASE" '{}'
printf '#!/usr/bin/env bash\n' > "$OFA_H/hooks/scangate.sh"
printf '#!/usr/bin/env bash\n' > "$OFA_H/hooks/other.sh"
of_sync "$OFA_H" "$OFA_R"
git clone -q "$OFB" "$OFB_R" 2>/dev/null
of_pull "$OFB_H" "$OFB_R"
check "onFailure B starts from the published base" \
  "[ \"\$(of_entry '$OFB_H/settings.json' scangate.sh)\" = '[{\"type\":\"command\",\"timeout\":180,\"statusMessage\":\"Scanning\"}]' ]"

# A adds onFailure and a field nobody has invented yet to the gate it already registered, and
# publishes. B's payload is brought forward by git alone, the state a pulled but unapplied commit
# leaves it in.
of_settings "$OFA_H" "$OF_NEW" '{}'
of_sync "$OFA_H" "$OFA_R"
OF_WANT="$(jq -c '[{type: "command"} + .]' <<<"$OF_NEW")"
check "onFailure A's install keeps both fields" \
  "[ \"\$(of_entry '$OFA_H/settings.json' scangate.sh)\" = '$OF_WANT' ]"
check "onFailure A's send carries both fields into the payload unchanged" \
  "[ \"\$(of_entry '$OFA_R/payload/settings.hooks.json' scangate.sh)\" = '$OF_WANT' ]"
OFB_BRANCH="$(git -C "$OFB_R" symbolic-ref --short HEAD 2>/dev/null || echo main)"
git -C "$OFB_R" pull -q --ff-only origin "$OFB_BRANCH" 2>/dev/null
check "onFailure B's payload holds the changed entry its config has not seen" \
  "[ \"\$(of_entry '$OFB_R/payload/settings.hooks.json' scangate.sh)\" = '$OF_WANT' ]"

# B reconciles: the send half runs first, with B's stale copy as primary. This is the incident.
of_sync "$OFB_H" "$OFB_R"
check "onFailure the send leaves the changed entry in the payload unchanged" \
  "[ \"\$(of_entry '$OFB_R/payload/settings.hooks.json' scangate.sh)\" = '$OF_WANT' ]"
check "onFailure and the apply after it installs both fields on B" \
  "[ \"\$(of_entry '$OFB_H/settings.json' scangate.sh)\" = '$OF_WANT' ]"

# THE CONTROL (L324): a field this Mac changed ITSELF is primary's work, not a stale copy, and must
# still win on the send, with the field that arrived from A kept beside it.
jq --arg c "$OFB_H/hooks/scangate.sh" '(.hooks.PreToolUse[].hooks[] | select(.command == $c) | .timeout) = 300' \
  "$OFB_H/settings.json" > "$OFB_H/settings.json.new" && mv "$OFB_H/settings.json.new" "$OFB_H/settings.json"
of_sync "$OFB_H" "$OFB_R"
check "onFailure a field this Mac changed itself still wins on the send" \
  "[ \"\$(of_entry '$OFB_R/payload/settings.hooks.json' scangate.sh)\" = '[{\"type\":\"command\",\"timeout\":300,\"onFailure\":\"block\",\"statusMessage\":\"Scanning\",\"futureField\":{\"nested\":[1,2]}}]' ]"

# The apply direction. B changes a field and does NOT send it; A changes a different registration
# and publishes; B pulls. What arrives is primary and still holds the field as it was, so B's unsent
# change is the secondary side's change and must survive the apply.
#
# A's change is made on its own copy, which has never taken in B's timeout, and goes up in the same
# send that has to keep that timeout. That used to be two sends, one with nothing of A's own in it
# and one after rewriting A's copy with B's timeout already filled in, a whole run of claude-sync
# for nothing the checks below cannot see (#2369). A stale copy that also carries a change of its
# own is the harder of the two for the send, since it cannot simply publish nothing.
jq --arg c "$OFB_H/hooks/scangate.sh" '(.hooks.PreToolUse[].hooks[] | select(.command == $c) | .statusMessage) = "Scanning B"' \
  "$OFB_H/settings.json" > "$OFB_H/settings.json.new" && mv "$OFB_H/settings.json.new" "$OFB_H/settings.json"
check "onFailure (the fixture: A's own copy still holds the timeout B replaced)" \
  "[ \"\$(of_entry '$OFA_H/settings.json' scangate.sh | jq -r '.[0].timeout')\" = 180 ]"
jq --arg c "$OFA_H/hooks/other.sh" '(.hooks.PreToolUse[].hooks[] | select(.command == $c) | .timeout) = 5' \
  "$OFA_H/settings.json" > "$OFA_H/settings.json.new" && mv "$OFA_H/settings.json.new" "$OFA_H/settings.json"
of_sync "$OFA_H" "$OFA_R"
check "onFailure A's own send took B's timeout rather than reverting it" \
  "[ \"\$(of_entry '$OFA_R/payload/settings.hooks.json' scangate.sh | jq -r '.[0].timeout')\" = 300 ]"
of_pull "$OFB_H" "$OFB_R"
check "onFailure the apply really brought A's change in" \
  "[ \"\$(of_entry '$OFB_H/settings.json' other.sh)\" = '[{\"type\":\"command\",\"timeout\":5}]' ]"
check "onFailure the apply keeps this Mac's unsent change to a field" \
  "[ \"\$(of_entry '$OFB_H/settings.json' scangate.sh | jq -r '.[0].statusMessage')\" = 'Scanning B' ]"

section "== a removed or moved registration is not put back, and none is installed without its script (claude-config#1902, #1913) =="
# Two faults in the same merge. #1902: merge_hook_blocks only ever ADDED from the secondary side, so
# a Mac sending while it held a commit unapplied (the window that stripped onFailure twice on
# 2026-10-29, 62f2b1c4 and 7b53f19e) put back a registration the repo had removed, and undid a move
# to another matcher group by putting the old one back and dropping the new one. #1913: since #1899 a
# registration with "onFailure": "block" whose script is missing refuses every call it matches, and
# the apply could leave one: it deleted the old script in the mirror and only afterwards rewrote the
# hooks block, and with no base it kept a local line whose script the mirror had just removed.
unset SYNC_NO_GIT
NRB="$WORK/norestore-bare.git"; git init -q --bare "$NRB"
NRA_R="$WORK/norestore-repoA"; git clone -q "$NRB" "$NRA_R" 2>/dev/null
NRA_H="$WORK/norestore-homeA"; mkdir -p "$NRA_H/hooks"
NRB_R="$WORK/norestore-repoB"
NRB_H="$WORK/norestore-homeB"; mkdir -p "$NRB_H/hooks"
NR_OUT="$WORK/norestore-out"; mkdir -p "$NR_OUT"

# nr_settings <home> <matcher=name,name> ... -> one PreToolUse group per argument, each hook the
#   named script in that home's hooks folder, by its real path as Claude Code holds it
nr_settings(){
  local home="$1"; shift
  python3 - "$home" "$@" <<'PY_NR'
import json, sys
home, specs = sys.argv[1], sys.argv[2:]
groups = []
for spec in specs:
    matcher, names = spec.split("=", 1)
    groups.append({"matcher": matcher,
                   "hooks": [{"type": "command", "command": home + "/hooks/" + n} for n in names.split(",")]})
json.dump({"hooks": {"PreToolUse": groups}}, open(home + "/settings.json", "w"), indent=2)
PY_NR
}
# Each script's content is mostly its own name: files alike enough read to git as renames of one
# another, and the history the apply consults then names only the new path, so the old script is
# kept as if it were this Mac's own edit and the rename below would test nothing.
nr_script(){
  local home="$1" n i; shift
  for n in "$@"; do
    { printf '#!/usr/bin/env bash\n'; for i in 1 2 3 4 5 6 7 8 9 10; do printf '# %s line %s\n' "$n" "$i"; done; } > "$home/hooks/$n"
  done
}
# nr_group_of <settings-or-fragment file> <name> -> the matcher of every group naming it, one per line
nr_group_of(){
  jq -r --arg c "/hooks/$2" '.hooks.PreToolUse[]? | select(any(.hooks[]?; (.command // "") | endswith($c))) | .matcher // "<none>"' "$1" 2>/dev/null
}
nr_sync(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >"$3" 2>&1; }
nr_pull(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >"$3" 2>&1; }
nr_fetch(){ git -C "$1" pull -q --ff-only origin "$(git -C "$1" symbolic-ref --short HEAD 2>/dev/null || echo main)" 2>/dev/null; }
# nr_shared <clone> -> the hooks fragment the shared repo holds, as that clone last saw it, tokenized
nr_shared(){ git -C "$1" show "origin/$(git -C "$1" symbolic-ref --short HEAD 2>/dev/null || echo main):payload/settings.hooks.json" 2>/dev/null; }

# Every registration in a home's settings.json whose script, under that home, is not on disk. A
# file of its own because the rsync stand in below runs it too, in the middle of an apply.
NR_SHIM="$WORK/norestore-shim"; mkdir -p "$NR_SHIM"
cat > "$NR_SHIM/dangling.sh" <<'NR_DANGLING'
#!/usr/bin/env bash
home="$1"
[ -f "$home/settings.json" ] || exit 0
jq -r '.hooks // {} | to_entries[] | .value[]? | .hooks[]? | .command // empty' "$home/settings.json" 2>/dev/null |
while IFS= read -r cmd; do
  case "$cmd" in *"$home/"*) ;; *) continue ;; esac
  rest="${cmd#*"$home"/}"; rest="${rest%% *}"; rest="${rest%[\"\']}"
  [ -f "$home/$rest" ] || printf '%s\n' "$cmd"
done
NR_DANGLING
chmod +x "$NR_SHIM/dangling.sh"

# nr_level <clone> -> the clone's HEAD is the shared repo's tip, so a pull there would take in nothing
nr_level(){
  local b; b="$(git -C "$1" symbolic-ref --short HEAD 2>/dev/null || echo main)"
  [ "$(git -C "$1" rev-parse HEAD 2>/dev/null)" = "$(git -C "$1" ls-remote origin "refs/heads/$b" 2>/dev/null | cut -f1)" ]
}

# A publishes the base: four Bash gates. keep2.sh is there for the controls further down, which
# used to add it with a publish and an apply of their own, two runs of claude-sync each (#2369).
nr_script "$NRA_H" keep.sh gone.sh moved.sh keep2.sh
nr_settings "$NRA_H" "Bash=keep.sh,gone.sh,moved.sh,keep2.sh"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a1"
git clone -q "$NRB" "$NRB_R" 2>/dev/null
nr_pull "$NRB_H" "$NRB_R" "$NR_OUT/b1"
check "#1902 B starts from the published base" \
  "[ \"\$(nr_group_of '$NRB_H/settings.json' gone.sh)\" = Bash ] && [ \"\$(nr_group_of '$NRB_H/settings.json' moved.sh)\" = Bash ]"

# A removes one gate outright and moves another to a different matcher group, and publishes. B's
# clone is brought forward by git alone: pulled, not yet applied, the window of the incident.
rm -f "$NRA_H/hooks/gone.sh"
nr_settings "$NRA_H" "Bash=keep.sh,keep2.sh" "Edit|Write=moved.sh"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a2"
nr_fetch "$NRB_R"
check "#1902 B's payload holds the removal and the move its config has not seen" \
  "[ -z \"\$(nr_group_of '$NRB_R/payload/settings.hooks.json' gone.sh)\" ] && [ \"\$(nr_group_of '$NRB_R/payload/settings.hooks.json' moved.sh)\" = 'Edit|Write' ]"

# B reconciles: the send half runs first, with B's stale config as primary.
nr_sync "$NRB_H" "$NRB_R" "$NR_OUT/b2"
check "#1902 the send does not put back a registration the repo removed" \
  "[ -z \"\$(nr_group_of '$NRB_R/payload/settings.hooks.json' gone.sh)\" ]"
check "#1902 the send keeps a moved registration in its new group, and only there" \
  "[ \"\$(nr_group_of '$NRB_R/payload/settings.hooks.json' moved.sh)\" = 'Edit|Write' ]"
check "#1902 and what the shared repo holds agrees" \
  "[ -z \"\$(nr_shared '$NRB_R' | jq -r '.. | .command? // empty' | grep gone.sh)\" ]"
check "#1902 the apply after it leaves B with the removal and the move" \
  "[ -z \"\$(nr_group_of '$NRB_H/settings.json' gone.sh)\" ] && [ \"\$(nr_group_of '$NRB_H/settings.json' moved.sh)\" = 'Edit|Write' ]"
check "#1902 a gate nobody touched is still registered on both sides" \
  "[ \"\$(nr_group_of '$NRB_R/payload/settings.hooks.json' keep.sh)\" = Bash ] && [ \"\$(nr_group_of '$NRB_H/settings.json' keep.sh)\" = Bash ]"

# THE CONTROLS (L324). A registration B CHANGED itself, which the repo removed meanwhile, is B's
# work rather than a stale copy, so it is kept: a removal never beats an unsent edit (L5). And a
# registration B added and has not sent still goes up. B has held keep2.sh since the base, applied
# and unchanged, which is the state the repo's removal of it now meets.
check "#1902 (the fixture: B holds keep2.sh, applied and unchanged, before the repo removes it)" \
  "[ \"\$(nr_group_of '$NRB_H/settings.json' keep2.sh)\" = Bash ] && [ \"\$(jq -r --arg c '/hooks/keep2.sh' '[.hooks.PreToolUse[].hooks[] | select(.command | endswith(\$c)) | .timeout // \"none\"] | join(\",\")' '$NRB_H/settings.json')\" = none ]"
nr_settings "$NRA_H" "Bash=keep.sh" "Edit|Write=moved.sh"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a4"
nr_fetch "$NRB_R"
jq --arg c "$NRB_H/hooks/keep2.sh" '(.hooks.PreToolUse[].hooks[] | select(.command == $c) | .timeout) = 42' \
  "$NRB_H/settings.json" > "$NRB_H/settings.json.new" && mv "$NRB_H/settings.json.new" "$NRB_H/settings.json"
nr_script "$NRB_H" mine.sh
jq --arg c "$NRB_H/hooks/mine.sh" '.hooks.PreToolUse[0].hooks += [{type: "command", command: $c}]' \
  "$NRB_H/settings.json" > "$NRB_H/settings.json.new" && mv "$NRB_H/settings.json.new" "$NRB_H/settings.json"
nr_sync "$NRB_H" "$NRB_R" "$NR_OUT/b4"
check "#1902 a registration this Mac changed itself is kept, though the repo removed it" \
  "[ \"\$(jq -r --arg c '/hooks/keep2.sh' '[.hooks.PreToolUse[].hooks[] | select(.command | endswith(\$c)) | .timeout] | join(\",\")' '$NRB_R/payload/settings.hooks.json')\" = 42 ]"
check "#1902 a registration this Mac added and has not sent still goes up" \
  "[ \"\$(nr_group_of '$NRB_R/payload/settings.hooks.json' mine.sh)\" = Bash ]"

# A FRAGMENT NOBODY CAN READ IS HELD, NEVER READ AS EMPTY. Both directions read an unparseable
# settings.hooks.json as an empty block. The send then published this Mac's block over it, losing
# whatever the shared copy held that this Mac had not applied (#300's loss by another door), and with
# the new rule would have dropped every line it holds unchanged; the apply then merged nothing over
# this Mac's settings.json and unregistered every line the base held. So each direction now holds the
# block back and says so, as the send already did for an unreadable settings.json. Driven in the
# shape it would arrive in: a broken fragment committed to the shared repo, which B takes in.
NR_BROKEN="$WORK/norestore-broken.json"; printf 'this is not json\n' > "$NR_BROKEN"
nr_fetch "$NRA_R"
cp "$NR_BROKEN" "$NRA_R/payload/settings.hooks.json"
# With an identity of its own, as every other fixture commit in this file has: a Mac makes one up
# from its host name, and the Linux runner refuses with "Author identity unknown" (CI run
# 40946753111 printed exactly that in the check below).
NR_GIT_SAID="$(git -C "$NRA_R" -c user.name=t -c user.email=t@t commit -qm "a broken hooks fragment" -- payload/settings.hooks.json 2>&1)"
NR_BROKEN_SHA="$(git -C "$NRA_R" rev-parse HEAD)"
NR_GIT_SAID="$NR_GIT_SAID $(git -C "$NRA_R" push -q origin HEAD 2>&1)"
check "#1902 (the fixture's broken commit reached the shared repo; git said: $(printf '%s' "$NR_GIT_SAID" | tr '\n' ' ' | cut -c1-300))" \
  "nr_shared '$NRA_R' | cmp -s - '$NR_BROKEN'"
nr_fetch "$NRB_R"
NRB_BEFORE="$(jq -c '.hooks' "$NRB_H/settings.json")"
nr_sync "$NRB_H" "$NRB_R" "$NR_OUT/b5"
check "#1902 the send holds the hooks block back when the shared copy cannot be read" \
  "nr_shared '$NRB_R' | cmp -s - '$NR_BROKEN'"
check "#1902 and says why" \
  "grep -q 'settings.hooks.json could not be read as JSON, so this Mac.s hooks block was NOT published over it' '$NR_OUT/b5'"
check "#1902 and the apply leaves this Mac's hooks exactly as they were" \
  "[ \"\$(jq -c '.hooks' '$NRB_H/settings.json')\" = '$NRB_BEFORE' ]"
check "#1902 and the apply says why" \
  "grep -q 'the hooks section of settings.json was left exactly as it was' '$NR_OUT/b5'"
# Repaired in the shared repo, as a person would.
nr_fetch "$NRA_R"
git -C "$NRA_R" -c user.name=t -c user.email=t@t revert --no-edit "$NR_BROKEN_SHA" >/dev/null 2>&1
git -C "$NRA_R" push -q origin HEAD 2>/dev/null
check "#1902 (the fixture's repair reached the shared repo)" \
  "git -C '$NRA_R' show origin/\$(git -C '$NRA_R' symbolic-ref --short HEAD):payload/settings.hooks.json | jq -e . >/dev/null"
nr_sync "$NRB_H" "$NRB_R" "$NR_OUT/b5b"
check "#1902 once repaired, B's registrations are all in the shared copy" \
  "[ \"\$(nr_shared '$NRB_R' | jq -r '[.. | .command? // empty | select(endswith(\"/hooks/keep.sh\") or endswith(\"/hooks/moved.sh\") or endswith(\"/hooks/mine.sh\"))] | length')\" = 3 ]"

# #1913. A registers a gate whose script it never wrote, so the payload carries the line and no
# script. The apply must not install it, must say so, and must not then send its own refusal back
# as a removal, which would unregister it for the Mac whose script is merely late.
# A takes in what B sent first, as its own sync would, so its edit is made on the current block.
nr_pull "$NRA_H" "$NRA_R" "$NR_OUT/a5"
nr_settings "$NRA_H" "Bash=keep.sh,nofile.sh" "Edit|Write=moved.sh"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a6"
nr_pull "$NRB_H" "$NRB_R" "$NR_OUT/b6"
check "#1913 the apply does not install a registration whose script is not on disk" \
  "[ -z \"\$(nr_group_of '$NRB_H/settings.json' nofile.sh)\" ]"
check "#1913 and says so, naming it" \
  "grep -q 'nofile.sh' '$NR_OUT/b6' && grep -q 'NOT registered' '$NR_OUT/b6'"
check "#1913 every registration B holds has its script" \
  "[ -z \"\$('$NR_SHIM/dangling.sh' '$NRB_H')\" ]"
nr_pull "$NRB_H" "$NRB_R" "$NR_OUT/b7"
check "#1913 an unchanged refusal is said once, not on every pull" \
  "! grep -q 'nofile.sh' '$NR_OUT/b7'"
nr_sync "$NRB_H" "$NRB_R" "$NR_OUT/b8"
check "#1913 the refusal is not sent back as a removal" \
  "[ \"\$(nr_shared '$NRB_R' | jq -r '[.. | .command? // empty | select(endswith(\"/hooks/nofile.sh\"))] | length')\" = 1 ]"
# A pull on A here took in nothing, and cost a run of claude-sync (#2369): B's send above held its
# refusal back, so A's own last sync is still the shared tip. Asserted rather than assumed.
check "#1913 (the fixture: A is level with the shared repo, so it has nothing to take in first)" "nr_level '$NRA_R'"
nr_script "$NRA_H" nofile.sh
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a9"
nr_pull "$NRB_H" "$NRB_R" "$NR_OUT/b9"
check "#1913 once the script arrives the registration is installed" \
  "[ \"\$(nr_group_of '$NRB_H/settings.json' nofile.sh)\" = Bash ]"

# THE ORDER. A renames a gate, script and line together. The apply used to delete the old script in
# the mirror while settings.json still registered it, and fix the line only afterwards, so for that
# window a blocking gate refused every call. An rsync stand in reads settings.json after every real
# rsync, which is exactly the window, and records any registration whose script is missing.
NR_REAL_RSYNC="$(command -v rsync)"
cat > "$NR_SHIM/rsync" <<NR_RSYNC
#!/usr/bin/env bash
"$NR_REAL_RSYNC" "\$@"; rc=\$?
printf 'ran\n' >> "$NR_OUT/shim-ran"
"$NR_SHIM/dangling.sh" "\${NR_WATCH_HOME:-/nonexistent}" >> "$NR_OUT/shim-dangling"
exit \$rc
NR_RSYNC
chmod +x "$NR_SHIM/rsync"
check "#1913 (the fixture: A is still level with the shared repo before the rename)" "nr_level '$NRA_R'"
nr_script "$NRA_H" renamed.sh
rm -f "$NRA_H/hooks/keep.sh"
nr_settings "$NRA_H" "Bash=renamed.sh,nofile.sh" "Edit|Write=moved.sh"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a10"
: > "$NR_OUT/shim-dangling"; : > "$NR_OUT/shim-ran"
PATH="$NR_SHIM:$PATH" NR_WATCH_HOME="$NRB_H" CLAUDE_HOME="$NRB_H" SYNC_REPO="$NRB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >"$NR_OUT/b10" 2>&1
check "#1913 the rsync stand in really ran during the apply" \
  "[ -s '$NR_OUT/shim-ran' ]"
check "#1913 the renamed gate's script really was removed and its successor installed" \
  "[ ! -e '$NRB_H/hooks/keep.sh' ] && [ -f '$NRB_H/hooks/renamed.sh' ]"
check "#1913 at no point in the apply was a registration left pointing at a missing script" \
  "[ ! -s '$NR_OUT/shim-dangling' ]"
check "#1913 and the rename landed" \
  "[ -z \"\$(nr_group_of '$NRB_H/settings.json' keep.sh)\" ] && [ \"\$(nr_group_of '$NRB_H/settings.json' renamed.sh)\" = Bash ]"

# WITH NO BASE. A Mac that has never applied cannot tell a line the other Mac removed from one it
# added itself, so it keeps local lines, and the mirror, which holds nothing back without a base,
# removes local scripts the shared copy lacks. Whatever the mirror leaves, no line may outlive its
# script.
NRC_R="$WORK/norestore-repoC"; git clone -q "$NRB" "$NRC_R" 2>/dev/null
NRC_H="$WORK/norestore-homeC"; mkdir -p "$NRC_H/hooks"
nr_script "$NRC_H" orphan.sh
nr_settings "$NRC_H" "Bash=orphan.sh"
nr_pull "$NRC_H" "$NRC_R" "$NR_OUT/c1"
check "#1913 with no base, every registration the apply leaves has its script" \
  "[ -z \"\$('$NR_SHIM/dangling.sh' '$NRC_H')\" ]"
check "#1913 with no base, the arriving registrations are still installed" \
  "[ \"\$(nr_group_of '$NRC_H/settings.json' renamed.sh)\" = Bash ]"

# A SETTINGS.JSON THAT LOST ITS HOOKS IS STILL HEALED BY A PULL (#300, #409). The send's new rule
# reads a line missing from the secondary side as removed; on the apply that side is this Mac's
# settings.json, so the same rule there would read lines lost from it as this Mac removing them, and
# a pull would leave it without them. Lost all at once and lost in part are both driven, since only
# the partial loss can tell the rule from the empty side guard.
jq '.hooks.PreToolUse |= map(select(.matcher != "Bash"))' "$NRB_H/settings.json" > "$NRB_H/settings.json.new" && mv "$NRB_H/settings.json.new" "$NRB_H/settings.json"
nr_pull "$NRB_H" "$NRB_R" "$NR_OUT/b11"
check "#1902 a pull puts back registrations this Mac's settings.json lost part of" \
  "[ \"\$(nr_group_of '$NRB_H/settings.json' renamed.sh)\" = Bash ] && [ \"\$(nr_group_of '$NRB_H/settings.json' moved.sh)\" = 'Edit|Write' ]"
jq 'del(.hooks)' "$NRB_H/settings.json" > "$NRB_H/settings.json.new" && mv "$NRB_H/settings.json.new" "$NRB_H/settings.json"
nr_pull "$NRB_H" "$NRB_R" "$NR_OUT/b12"
check "#1902 a pull puts back every registration when settings.json lost them all" \
  "[ \"\$(nr_group_of '$NRB_H/settings.json' renamed.sh)\" = Bash ] && [ \"\$(nr_group_of '$NRB_H/settings.json' moved.sh)\" = 'Edit|Write' ]"

# ONE MAC LOSING ITS HOOKS DOES NOT TAKE THE OTHER'S WITH THEM. A Mac whose settings.json lost its
# hooks publishes an empty block, as it always has. The other Mac's send then meets an empty shared
# block: read as the repo removing every line it holds unchanged, the drop would publish that and
# its own apply would empty it too. An empty secondary side drops nothing, so it publishes its block
# back instead.
check "#1902 (the fixture: A is level with the shared repo, since only pulls ran after its send)" "nr_level '$NRA_R'"
jq 'del(.hooks)' "$NRA_H/settings.json" > "$NRA_H/settings.json.new" && mv "$NRA_H/settings.json.new" "$NRA_H/settings.json"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a14"
check "#1902 a Mac that lost its hooks publishes an empty block (the case below is real)" \
  "[ \"\$(nr_shared '$NRA_R' | jq -r '[.. | .command? // empty] | length')\" = 0 ]"
nr_fetch "$NRB_R"
nr_sync "$NRB_H" "$NRB_R" "$NR_OUT/b14"
check "#1902 the other Mac keeps its registrations" \
  "[ \"\$(nr_group_of '$NRB_H/settings.json' renamed.sh)\" = Bash ] && [ \"\$(nr_group_of '$NRB_H/settings.json' moved.sh)\" = 'Edit|Write' ]"
check "#1902 and publishes them back" \
  "[ \"\$(nr_group_of <(nr_shared '$NRB_R') renamed.sh)\" = Bash ]"

# A SECOND HALF THAT FAILS SAYS WHAT THE FIRST HALF ALREADY DID (#1913, from the lessons review).
# The first half can take lines out before the mirror runs; if the second half then cannot write the
# block, "left exactly as it was" is no longer true, and the person needs the copy from before the
# pull. Driven by an rsync stand in that breaks settings.json right after the real hooks mirror, the
# one moment between the two halves.
nr_pull "$NRA_H" "$NRA_R" "$NR_OUT/a15"
rm -f "$NRA_H/hooks/moved.sh"
nr_settings "$NRA_H" "Bash=renamed.sh,nofile.sh"
nr_sync "$NRA_H" "$NRA_R" "$NR_OUT/a16"
cat > "$NR_SHIM/rsync" <<NR_RSYNC_BREAK
#!/usr/bin/env bash
"$NR_REAL_RSYNC" "\$@"; rc=\$?
dry=""; for a in "\$@"; do case "\$a" in --dry-run|-[!-]*n*) dry=1 ;; esac; done
last="\${@: -1}"
# The hooks mirror is one rsync into the home naming hooks among the mirrored trees (#2614), or, run
# on its own, one into the home's hooks folder.
hooks=""; for a in "\$@"; do case "\$a" in */hooks) hooks=1 ;; esac; done
if [ -z "\$dry" ] && { [ "\$last" = "\$NR_WATCH_HOME/hooks/" ] || { [ "\$last" = "\$NR_WATCH_HOME/" ] && [ -n "\$hooks" ]; }; }; then printf 'broken by the test\n' > "\$NR_WATCH_HOME/settings.json"; printf 'broke\n' >> "$NR_OUT/shim-broke"; fi
exit \$rc
NR_RSYNC_BREAK
chmod +x "$NR_SHIM/rsync"
: > "$NR_OUT/shim-broke"
PATH="$NR_SHIM:$PATH" NR_WATCH_HOME="$NRB_H" CLAUDE_HOME="$NRB_H" SYNC_REPO="$NRB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >"$NR_OUT/b15" 2>&1
check "#1913 (the stand in broke settings.json between the two halves)" \
  "[ -s '$NR_OUT/shim-broke' ]"
check "#1913 a second half that fails says the first half already took lines out" \
  "grep -q 'already taken out' '$NR_OUT/b15'"
check "#1913 and does not claim settings.json was left as it was" \
  "! grep -q 'left exactly as it was' '$NR_OUT/b15'"
check "#1913 and the copy from before the pull it names is there" \
  "jq -e '.hooks' '$NRB_H/settings.json.syncbak' >/dev/null"

section "== a fixed failure can be cleared, by the command the message names (claude-config#305) =="
# record_hook_suite_result is written by hook_suite_verdict and by nothing else, and that runs only
# when an apply actually wrote a file under hooks/. So the record is refreshed by an INCOMING
# change and by nothing a person can do. A Mac that FIXES a failure without a hook arriving keeps
# reporting the old one for ever.
#
# The failure message already said "re-run with: bash ~/.claude/hooks/run-all-tests.sh", and doing
# that changed nothing, because the runner does not write the record. That is a message naming a
# remedy that cannot clear the state it describes, which is the shape of L144 and L111, and the
# remedy people actually reached for on 2026-09-03 was deleting the file by hand.
SYNC_NO_HOOK_TESTS=0
RCK_H="$WORK/recheck-home"; mkdir -p "$RCK_H/hooks"
echo '{"hooks":{}}' > "$RCK_H/settings.json"
RCK_R="$WORK/recheck-repo"; mkdir -p "$RCK_R/payload/hooks"
RCK_VERDICT="$WORK/recheck-verdict"
# A stub runner whose answer this section controls, so what is under test is the recording rather
# than any real suite.
{ printf '#!/usr/bin/env bash\n'
  printf 'cat "%s" 2>/dev/null || echo "ALL 3 SUITES PASSED"\n' "$RCK_VERDICT"
  printf 'exit "${RECHECK_RC:-0}"\n'; } > "$RCK_H/hooks/run-all-tests.sh"
chmod +x "$RCK_H/hooks/run-all-tests.sh"
printf 'ALL 3 SUITES PASSED\n' > "$RCK_VERDICT"

rck(){ # rck <command> [extra env...]
  local cmd="$1"; shift
  env CLAUDE_HOME="$RCK_H" SYNC_REPO="$RCK_R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 "$@" \
      bash "$SCRIPT" "$cmd" 2>&1
}

# A failure recorded, and nothing arriving to refresh it. This is the stuck state.
printf 'outcome=failed\tat=%s\texit=1\tran=?\tnotrun=?\tseconds=9\tnotrun_names=?\n' "$(date +%s)" > "$RCK_R/.hook-tests"
out_rck0="$(rck status)"
check "#305 the stuck state really is reported" \
  "line_has \"\$out_rck0\" 'hook suite' 'FAILED'"
# And the message names the command that settles it, or the reader is left with the one that does
# not (L148: a control whose failure reason names no working remedy).
check "#305 and the message names the command that clears it" \
  "line_has \"\$out_rck0\" 'hook suite' 'claude-sync recheck'"

# Running the suite through that command records what it found.
out_rck1="$(rck recheck)"
dbg "#305 recheck said: $out_rck1"
check "#305 recheck reports the result it just recorded" \
  "line_has \"\$out_rck1\" 'hook suite' 'passed'"
out_rck2="$(rck status)"
check "#305 and the failure is no longer reported" \
  "out_lacks \"\$out_rck2\" 'FAILED'"
check "#305 and status now reports the passing run" \
  "line_has \"\$out_rck2\" 'hook suite' 'passed'"

# It must record a FAILURE just as faithfully, or it becomes a way to make a red record go away
# without fixing anything, which is worse than the stuck state it replaces (L12).
printf 'FAIL: something is genuinely wrong\n1 of 3 SUITES FAILED: test-thing.sh\n' > "$RCK_VERDICT"
out_rck3="$(rck recheck RECHECK_RC=1)"
dbg "#305 recheck over a failing suite said: $out_rck3"
check "#305 a recheck over a failing suite records the failure" \
  "line_has \"\$out_rck3\" 'hook suite' 'FAILED'"
out_rck4="$(rck status)"
check "#305 and status reports it too" \
  "line_has \"\$out_rck4\" 'hook suite' 'FAILED'"

# With no runner there is nothing to run, and that is its own answer rather than a silent success
# or a fabricated record (L98).
rm -f "$RCK_H/hooks/run-all-tests.sh"
out_rck5="$(rck recheck)"
dbg "#305 recheck with no runner said: $out_rck5"
check "#305 with no runner it says so rather than recording anything" \
  "line_has \"\$out_rck5\" 'run-all-tests.sh' '(no|not)'"
SYNC_NO_HOOK_TESTS=1

section "== a checkout that has gone can be forgotten (claude-config#306) =="
# register_this_clone appends to the register and deliberately never prunes: pruning would be a
# read modify write over the one record saying where the other clones are. So a real checkout that
# is deleted or renamed leaves an entry that reports, on every pull and every status, "the clone
# recorded at X is not there any more. Remove the line from ... if it has gone for good."
#
# That names a remedy the tool will not perform, in a file, with no command to do it, and it
# repeats for ever. A notice carrying no action anybody takes, on every run, is what teaches a
# reader to skip the whole report. claude-config#295 silenced DISPOSABLE paths; a real one that
# goes away was still not covered.
# A REAL clone with an upstream: report_other_clones_position asks git for one and returns in
# silence without it, so a fixture with SYNC_NO_GIT set would measure nothing at all (L98).
unset SYNC_NO_GIT
FGC_REG="$WORK/forget-registry"
FGC_H="$WORK/forget-home"; mkdir -p "$FGC_H"; echo '{"hooks":{}}' > "$FGC_H/settings.json"
FGC_BARE="$WORK/forget-bare.git"; git init -q --bare "$FGC_BARE"
FGC_MINE="$WORK/forget-mine"; git clone -q "$FGC_BARE" "$FGC_MINE" 2>/dev/null
mkdir -p "$FGC_MINE/payload"; cp "$SCRIPT" "$FGC_MINE/claude-sync"
CLAUDE_HOME="$FGC_H" SYNC_REPO="$FGC_MINE" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1
FGC_LA="$WORK/forget-agents"; mkdir -p "$FGC_LA"
FGC_GONE="$WORK/forget-gone-checkout"
FGC_KEEP="$WORK/forget-keep-checkout"; mkdir -p "$FGC_KEEP/.git"

fgc(){ # fgc <args...>
  env SYNC_CLONE_REGISTRY="$FGC_REG" SYNC_LAUNCHAGENTS="$FGC_LA" CLAUDE_HOME="$FGC_H" \
      SYNC_REPO="$FGC_MINE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 SYNC_TEMP_ROOTS="/no-such-root" \
      bash "$SCRIPT" "$@" 2>&1
}
# The notice lives on the RECEIVE path, not in status: report_other_clones_position is called by
# do_pull. Pointing this at status measured a command that never asks the question (L100).
fgc_report(){ fgc pull; }
fgc_seed(){ printf '%s\n%s\n' "$FGC_GONE" "$FGC_KEEP" > "$FGC_REG"; }

# The stuck state: an entry naming a directory that is not there, reported with a remedy the tool
# will not carry out.
fgc_seed
out_fgc0="$(fgc_report)"
dbg "#306 a receive with a vanished clone recorded: $out_fgc0"
check "#306 the vanished checkout really is reported" \
  "line_has \"\$out_fgc0\" 'not there any more' '$FGC_GONE'"
check "#306 and the message names the command that removes it" \
  "line_has \"\$out_fgc0\" 'not there any more' 'claude-sync forget-clone'"

out_fgc1="$(fgc forget-clone "$FGC_GONE")"
dbg "#306 forget-clone said: $out_fgc1"
check "#306 forget-clone says what it removed" \
  "line_has \"\$out_fgc1\" 'clone register' 'not be reported again' '$FGC_GONE'"
check "#306 the entry is gone from the register" \
  "! grep -qxF '$FGC_GONE' '$FGC_REG'"
# The one that must SURVIVE, or this is a way to empty the register rather than to answer one
# notice (L5, L211: a cleanup that removes what its read did not mention).
check "#306 and every other entry is untouched" \
  "grep -qxF '$FGC_KEEP' '$FGC_REG'"
out_fgc2="$(fgc_report)"
check "#306 and it stops being reported" \
  "out_lacks \"\$out_fgc2\" 'not there any more'"

# Removing something that is not recorded is a DIFFERENT answer from removing something, or a
# mistyped path reads as a successful removal (L98, L11).
out_fgc3="$(fgc forget-clone "$WORK/never-recorded")"
dbg "#306 forgetting an unrecorded path said: $out_fgc3"
check "#306 a path that was never recorded says so rather than reporting a removal" \
  "line_has \"\$out_fgc3\" 'never-recorded' '(was not|no entry|nothing)'"

# And with no argument there is nothing to act on, which must refuse rather than guess: a
# forget-clone that defaulted to something would remove a line nobody named.
# The USAGE BLOCK is not truncated (claude-config#306). `help` printed a fixed line range, and
# adding two commands to the list pushed the last two off the end of it, so it silently stopped
# naming install-autosync and help itself. A fixed line count from an anchor stops containing what
# it was written about the moment anything above it grows (L518).
#
# Asserted as a COUNT rather than as a list of commands: the block has never named every dispatched
# command, and several are deliberately internal, so requiring completeness would invent a policy
# nobody chose. What is under test is that every line the block HAS reaches the reader.
fgc_help_src="$(grep -c '^#   claude-sync ' "$SCRIPT" || true)"
fgc_help_out="$(fgc help | grep -c '^  claude-sync ' || true)"
dbg "#306 usage lines in the source: $fgc_help_src, printed by help: $fgc_help_out"
# Non-zero first, or two zeroes agree perfectly and the check passes having read nothing (L98).
check "#306 the usage block really was found in the source" "[ \"\${fgc_help_src:-0}\" -ge 10 ]"
check "#306 and help prints every line of it" "[ \"\${fgc_help_out:-0}\" = \"\${fgc_help_src:-0}\" ]"

out_fgc4="$(fgc forget-clone 2>&1)"; fgc4_rc=$?
dbg "#306 forget-clone with no argument said: $out_fgc4"
check "#306 with no directory named it refuses" "[ '$fgc4_rc' -ne 0 ]"
check "#306 and says what it needed" \
  "line_has \"\$out_fgc4\" 'forget-clone' 'director'"

section "== the drift report stays silent about a placeholder expansion (claude-config#313) =="
# The "local config vs repo payload" section compared the live tree against the payload's RAW
# bytes, and a tokenized file never equals its payload copy byte for byte: the payload holds
# __CLAUDE_HOME__ and the live copy holds this Mac's own home path, which is that mechanism working
# exactly as designed. Three files reported as differing on every single status because of it
# (skills/plan-council/SKILL.md and both of skills/production-ready/), so the one report that would
# reveal genuine drift permanently carried three false alarms and taught the reader to skip it
# (L36, L182).
#
# The expected set is DERIVED from the substitution rule itself rather than kept as a list of those
# three names beside it (L41, L96), so a fourth tokenized file needs no edit here and a file that
# stops being tokenized stops being excused.
D13H="$WORK/drift313-home"; D13R="$WORK/drift313-repo"
mkdir -p "$D13H/hooks" "$D13R/payload/hooks" "$D13R/payload/skills/tokdrift"
echo '{"hooks":{}}' > "$D13H/settings.json"
# The placeholder mechanism working. Written as the pair it actually is: the payload holds the
# token and the live copy holds this Mac's expansion of it.
mkskill "$D13H/skills/tokdrift/SKILL.md" "scriptPath: $D13H/skills/tokdrift/panel.workflow.js"
mkskill "$D13R/payload/skills/tokdrift/SKILL.md" 'scriptPath: __CLAUDE_HOME__/skills/tokdrift/panel.workflow.js'
# THE POSITIVE CONTROL. Suppressing the false alarms is worthless if it also silences a file that
# has really moved, and a section that says nothing reads the same either way (L98, L159).
echo 'the live version' > "$D13H/hooks/realdrift.sh"
echo 'the payload version' > "$D13R/payload/hooks/realdrift.sh"
# A tokenized file whose text ALSO differs for a real reason. The excuse is granted per file, so a
# file that carries the token and has genuinely moved must still be named: excusing it would make
# the token a way to hide from this report altogether.
mkdir -p "$D13R/payload/skills/tokboth"
mkskill "$D13H/skills/tokboth/SKILL.md" "scriptPath: $D13H/skills/tokboth/panel.workflow.js
and a line only this Mac has"
mkskill "$D13R/payload/skills/tokboth/SKILL.md" 'scriptPath: __CLAUDE_HOME__/skills/tokboth/panel.workflow.js'
out13="$(CLAUDE_HOME="$D13H" SYNC_REPO="$D13R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#313 status said: $(printf '%s' "$out13" | tr '\n' '|')"
check "#313 a difference that is only the placeholder is not called drift" \
  "! grep -q 'tokdrift/SKILL\.md' <<< \"\$out13\""
check "#313 a file that really moved is still named" \
  "line_has \"\$out13\" 'hooks' 'realdrift\.sh'"
check "#313 a tokenized file that ALSO really moved is still named" \
  "line_has \"\$out13\" 'skills' 'tokboth/SKILL\.md'"
# Not silently dropped. A report that quietly stops mentioning files cannot be told from one that
# has stopped looking, so what was excused is counted and said (L98, L11).
check "#313 the excused files are counted out loud" \
  "line_has \"\$out13\" 'differ from the payload only' '__CLAUDE_HOME__'"
check "#313 and the count is the one file that qualified" \
  "line_has \"\$out13\" '\\b1 file' 'differ from the payload only'"
# A file rsync flags for a TIMESTAMP, whose bytes are identical on both sides, is a different fact
# with a different remedy. Excusing it here would file it under a sentence naming the placeholder,
# which is a claim nothing measured (L11). The first cut of this asked only whether the content
# matched and swallowed every one of them.
echo 'byte for byte the same' > "$D13H/hooks/samebytes.sh"
echo 'byte for byte the same' > "$D13R/payload/hooks/samebytes.sh"
touch -t 202001010101 "$D13R/payload/hooks/samebytes.sh"
out13c="$(CLAUDE_HOME="$D13H" SYNC_REPO="$D13R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#313 status with a timestamp-only difference: $(printf '%s' "$out13c" | tr '\n' '|')"
check "#313 a timestamp-only difference is still reported as it always was" \
  "line_has \"\$out13c\" 'hooks' 'samebytes\.sh'"
check "#313 and it is not counted under the placeholder" \
  "line_has \"\$out13c\" '\\b1 file' 'differ from the payload only'"

# A status on a tree with nothing tokenized must not speak at all, or the line becomes the noise it
# was written to remove.
D13H2="$WORK/drift313-home2"; D13R2="$WORK/drift313-repo2"
mkdir -p "$D13H2/hooks" "$D13R2/payload/hooks"
echo '{"hooks":{}}' > "$D13H2/settings.json"
echo 'same on both sides' > "$D13H2/hooks/quiet.sh"
echo 'same on both sides' > "$D13R2/payload/hooks/quiet.sh"
out13b="$(CLAUDE_HOME="$D13H2" SYNC_REPO="$D13R2" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#313 status with nothing tokenized: $(printf '%s' "$out13b" | tr '\n' '|')"
check "#313 nothing tokenized, nothing said about it" \
  "! grep -q 'differ from the payload only' <<< \"\$out13b\""

suite_alone_result
