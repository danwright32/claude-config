#!/usr/bin/env bash
# The team's copy of the bigger-is-better skill (claude-config#4692): tools/shared-skill/publish.py
# builds it from the shared parts of payload/skills/bigger-is-better/SKILL.md, publishes it to the
# shared plugin repository, and payload/hooks/shared-skill-behind-notice.sh says at session start
# when that copy is behind.
#
# What must always be true, each held here and each seen to fail:
#   R1  the built copy never names a guard tool or step, an issue number or a personal project, and
#       never mentions Dan except in his quote
#   R2  a publish that failed, or a change on main left unpublished past one sync cycle, is said at
#       session start with its reason
#   R3  nothing that fails claude plugin validate is pushed
#   R4  two Macs never publish different text under one version number
#
# Every push goes to a throwaway bare repository made here. The real shared repository is never
# named: SHARED_SKILL_REMOTE is set before any publish, and the publisher refuses its default
# remote under a suite run. Git runs with no system config and a global config of its own that
# holds only an identity, so no setting of this Mac's names a program git would start.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$ROOT/payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so a wait in this suite has no ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

PUBLISH="$ROOT/tools/shared-skill/publish.py"
NOTICE="$ROOT/payload/hooks/shared-skill-behind-notice.sh"
pass=0; fail=0
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); echo "ok: $name"; else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }
say_out(){ printf '%s\n' "$1" | sed -n '1,12p' | cut -c1-300 | sed 's/^/    /'; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-shared-skill-publish.XXXXXX")"
BACKGROUND=""   # every process this suite starts in the background, killed on the way out
trap 'for p in $BACKGROUND; do kill "$p" 2>/dev/null; done; chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

printf '[user]\n\tname = t\n\temail = t@e\n' > "$WORK/gitconfig"
export GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
export CLAUDE_SUITE_RUN_ID="${CLAUDE_SUITE_RUN_ID:-test-shared-skill-publish}"
unset SHARED_SKILL_REMOTE SHARED_SKILL_SLUG SHARED_SKILL_CLONE SHARED_SKILL_GH SHARED_SKILL_CLAUDE SHARED_SKILL_NOW
# The publisher reads this Mac's own project list on the personal MacBook, so every run here names
# a machine and a home of its own and never reads the real Mac's.
export PROJECT_LIST_HOST=suite-mac CLAUDE_HOME="$WORK/home"

# ---- stubs: each calls no git and ends by itself ----
STUBS="$WORK/bin"; mkdir -p "$STUBS"
cat > "$STUBS/gh" <<'STUB'
#!/bin/bash
[ -z "${GH_LOG:-}" ] || echo "$*" >> "$GH_LOG"
case "$*" in
  *permissions.push*)
    # GitHub's own answer for a private repository the account cannot see, measured from gh 2026-12-08.
    [ "${GH_STUB_404:-0}" = 0 ] || {
      printf '%s' '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/repos/repos#get-a-repository","status":"404"}'
      echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "${GH_STUB_RC:-0}" = 0 ] || { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
    echo "${GH_STUB_PUSH:-true}" ;;
  *login*) echo stub-login ;;
  *) echo "gh stub: unexpected $*" >&2; exit 2 ;;
esac
STUB
cat > "$STUBS/claude" <<'STUB'
#!/bin/sh
echo "validate $*" >> "${VALIDATE_LOG:-/dev/null}"
[ "${VALIDATE_RC:-0}" = 0 ] && { echo "Validation passed"; exit 0; }
echo "Validation failed: stub refused $3"; exit 1
STUB
chmod +x "$STUBS/gh" "$STUBS/claude"

# ---- a fixture claude-config: its own origin, so origin/main is a real ref ----
SKILL_PATH="payload/skills/bigger-is-better/SKILL.md"
fixture_skill(){   # $1 = the line put inside the second shared block, $2 = a line kept out of it
  cat <<EOF
---
name: bigger-is-better
description: Use before any job that changes files.
---

<!-- shared:begin -->
# Bigger is better

Dan's request, in his words (2026-12-02): "If I ask you for x you should 10x it."

So show the user two versions.
<!-- shared:end -->

Here the user is Dan.

<!-- shared:begin -->
## Classify the job

${1:-Name the kind of work.}
<!-- shared:end -->

### With the guard

${2:-Make the offer with \`mcp__bigger-is-better__offer\` (#4185).}

<!-- shared:insert plugin-only.md -->
EOF
}
# Main is a repository of its own that commits land in; a Mac's clone sees them once it fetches.
# This suite moves commits only by fetching, never by pushing.
make_config(){   # $1 = name -> prints the clone path; its main is "$WORK/$1-origin"
  local origin="$WORK/$1-origin" clone="$WORK/$1"
  git init -q -b main "$origin"
  mkdir -p "$origin/payload/skills/bigger-is-better" "$origin/tools/shared-skill/bigger-is-better"
  cat > "$origin/tools/shared-skill/personal-projects.txt" <<'EOF'
# A comment line, and a blank one, are not names.

Overture
NurseDex
claude-config-sync
EOF
  fixture_skill > "$origin/$SKILL_PATH"
  printf '## Ask with a picker\n\nShow the two versions as one picker.\n' > "$origin/tools/shared-skill/bigger-is-better/plugin-only.md"
  cp "$PUBLISH" "$origin/tools/shared-skill/publish.py"
  git -C "$origin" add -A && git -C "$origin" commit -q -m seed
  git clone -q "$origin" "$clone" 2>/dev/null
  printf '%s' "$clone"
}
commit_skill(){   # $1 = clone, $2 = inside line: land a new skill text on its main, and fetch it
  local origin="$1-origin"
  fixture_skill "$2" > "$origin/$SKILL_PATH"
  git -C "$origin" add "$SKILL_PATH" && git -C "$origin" commit -q -m "change skill"
  git -C "$1" fetch -q origin
}

# ---- a fixture shared plugin repository, laid out as the real one is ----
make_shared(){   # $1 = name -> prints the bare repository path; its seed is "$WORK/$1-seed"
  local bare="$WORK/$1.git" seed="$WORK/$1-seed"
  git init -q -b main "$seed"
  mkdir -p "$seed/.claude-plugin" "$seed/plugins/bigger-is-better/.claude-plugin" "$seed/plugins/bigger-is-better/skills/bigger-is-better"
  cat > "$seed/.claude-plugin/marketplace.json" <<'EOF'
{
  "$schema": "https://anthropic.com/claude-code/marketplace.schema.json",
  "name": "acme-plugins",
  "description": "Claude Code plugins shared with the team",
  "owner": {
    "name": "acme"
  },
  "plugins": [
    {
      "name": "bigger-is-better",
      "description": "Offers two versions",
      "version": "1.0.0",
      "source": "./plugins/bigger-is-better",
      "category": "productivity"
    }
  ]
}
EOF
  cat > "$seed/plugins/bigger-is-better/.claude-plugin/plugin.json" <<'EOF'
{
  "name": "bigger-is-better",
  "description": "Offers two versions",
  "version": "1.0.0",
  "author": {
    "name": "acme"
  }
}
EOF
  printf -- '---\nname: bigger-is-better\ndescription: old\n---\n\n# Old text\n' > "$seed/plugins/bigger-is-better/skills/bigger-is-better/SKILL.md"
  printf '# team-plugins\n' > "$seed/README.md"
  git -C "$seed" add -A && git -C "$seed" commit -q -m seed
  git clone -q --bare "$seed" "$bare" 2>/dev/null
  printf '%s' "$bare"
}
reseed(){ git -C "$WORK/$1.git" fetch -q "$WORK/$1-seed" +main:main; }   # $1 = name: the seed's main into the shared repo
shared_head(){ git -C "$1" rev-parse main 2>/dev/null; }
shared_file(){ git -C "$1" show "main:$2" 2>/dev/null; }

publish(){   # $1 = config clone, $2 = state dir, $3 = shared bare repo
  SHARED_SKILL_REMOTE="$3" SHARED_SKILL_SLUG="test-owner/test-plugins" SHARED_SKILL_GH="$STUBS/gh" \
    SHARED_SKILL_CLAUDE="${CLAUDE_BIN:-$STUBS/claude}" \
    python3 "$1/tools/shared-skill/publish.py" publish --repo "$1" --state "$2" 2>&1
}
status_of(){ sed -n "s/^$2	//p" "$1/status" 2>/dev/null; }
# The session start hook's stdout, stderr and exit code are kept apart, so a hook that is missing
# or crashes is never read as one that chose to say nothing.
printf '{"session_id":"s1","hook_event_name":"SessionStart"}' > "$WORK/notice-input"
N_OUT=""; N_ERR=""; N_RC=0
notice(){   # $1 = config clone, $2 = state dir, $3 = now (epoch) -> N_OUT, N_ERR, N_RC
  CLAUDE_SHARED_SKILL_REPO="$1" CLAUDE_SHARED_SKILL_STATE="$2" CLAUDE_SHARED_SKILL_NOW="${3:-}" \
    bash "$NOTICE" < "$WORK/notice-input" > "$WORK/notice-out" 2> "$WORK/notice-err"
  N_RC=$?; N_OUT="$(cat "$WORK/notice-out")"; N_ERR="$(cat "$WORK/notice-err")"
}
notice_silent(){ test "$N_RC" -eq 0 -a -z "$N_OUT" -a -z "$N_ERR"; }
notice_says(){ test "$N_RC" -eq 0 && has "$N_OUT" "$1"; }   # stdout is what Claude Code reads
say_notice(){ printf '    exit %s, stdout [%s], stderr [%s]\n' "$N_RC" "${N_OUT:0:300}" "${N_ERR:0:300}"; }
# A silent case and its control: the same record with its outcome made failed, which the hook must
# say, so a harness that cannot run the hook fails the pair. No record gets a failed one.
quiet_pair(){   # $1 = case, $2 = config clone, $3 = state dir, $4 = now
  notice "$2" "$3" "$4"
  check "$1: exit 0, nothing on stdout or stderr" notice_silent
  notice_silent || say_notice
  mkdir -p "$3-control"
  if [ -e "$3/status" ]; then
    awk -F'\t' '$1 == "outcome" { $0 = "outcome\tfailed" } { print }' "$3/status" > "$3-control/status"
  else
    printf 'outcome\tfailed\n' > "$3-control/status"
  fi
  notice "$2" "$3-control" "$4"
  check "$1, control: the same record with outcome failed speaks" notice_says "could not be published"
  notice_says "could not be published" || say_notice
}

[ -f "$PUBLISH" ] || check "the publisher exists at tools/shared-skill/publish.py" false
[ -f "$NOTICE" ] || check "the session start notice exists at payload/hooks/shared-skill-behind-notice.sh" false

# The suite never reaches the real shared repository: with no remote set the publisher refuses
# under a suite run rather than falling back to it.
cfg0="$(make_config guard0)"
mkdir -p "$WORK/state0"; printf 'acme/team-plugins\n' > "$WORK/state0/target"
out="$(SHARED_SKILL_GH="$STUBS/gh" SHARED_SKILL_CLAUDE="$STUBS/claude" python3 "$PUBLISH" publish --repo "$cfg0" --state "$WORK/state0" 2>&1)"; rc=$?
check "under a suite run, a publish with no remote set refuses instead of using the real one" \
  test "$rc" -ne 0 -a -n "$(grep -F 'test suite' <<< "$out")"
check "and writes nothing into the state folder, not even its lock" test ! -e "$WORK/state0/publish.lock" -a ! -e "$WORK/state0/status"
[ "$rc" -ne 0 ] || say_out "$out"

# ==== R1: the real skill builds into a copy that names nothing it must not ====
BUILT="$WORK/real-built"
out="$(python3 "$PUBLISH" build --repo "$ROOT" --from-tree --out "$BUILT" 2>&1)"; rc=$?
check "R1: the real skill builds" test "$rc" -eq 0 -a -s "$BUILT/SKILL.md"
[ "$rc" -eq 0 ] || say_out "$out"
if [ -s "$BUILT/SKILL.md" ]; then
  # Read here on its own terms, never through the builder's own check (L721).
  body="$(cat "$BUILT/SKILL.md")"
  quote="$(awk '/^# /{h=1; next} h && /^$/ && p {exit} h && NF {p=1; print}' "$BUILT/SKILL.md")"
  rest="$(awk '/^# /{h=1; next} h && /^$/ && p && !done {done=1; next} h && NF {p=1} done {print}' "$BUILT/SKILL.md")"
  check "R1: the quote paragraph is Dan's" has "$quote" "Dan's request"
  check "R1: names no tool of the guard" lacks "$body" "mcp__"
  check "R1: says nothing of a guard" test -z "$(grep -iwE 'guard|guards|offer tool|pairing|ToolSearch|removesPaths' <<< "$body")"
  check "R1: names no issue number" test -z "$(grep -E '#[0-9]+' <<< "$body")"
  projects="$(grep -v '^#' "$ROOT/tools/shared-skill/personal-projects.txt" | grep -v '^[[:space:]]*$')"
  check "R1: the committed list of personal projects names at least the eleven it was written with" \
    test "$(printf '%s\n' "$projects" | grep -c .)" -ge 11 -a -n "$(grep -x 'Overture' <<< "$projects")"
  named=""
  for p in $projects; do grep -qiw -- "$p" <<< "$body" && named="$named $p"; done
  check "R1: names no personal project ($(printf '%s ' $projects))" test -z "$named"
  [ -z "$named" ] || echo "    named:$named"
  check "R1: the rest of the copy is not empty" test -n "$rest"
  check "R1: mentions Dan only in his quote" test -z "$(grep -wE "Dan|Dan's|he|him|his" <<< "$rest")"
  check "R1: carries the plugin's own picker section" has "$body" "## Ask with a picker"
  check "R1: and its worked example" has "$body" "## An example (invented)"
  check "R1: keeps every thinking section" test "$(grep -cE '^## (Classify the job|When the picker cannot come first|Find the ceiling|Write the two versions|A better idea found mid-build)$' "$BUILT/SKILL.md")" -eq 5
  check "R1: holds no build marker" lacks "$body" "shared:"
  check "R1: starts with the skill's frontmatter" test "$(head -1 "$BUILT/SKILL.md")" = "---"
fi

# ==== R1: the builder refuses a shared block that names what it must not ====
cfg="$(make_config r1)"
r1_refuses(){   # $1 = case name, $2 = inside line, $3 = what the refusal must name
  fixture_skill "$2" > "$cfg/$SKILL_PATH"
  local out rc
  out="$(python3 "$PUBLISH" build --repo "$cfg" --from-tree --out "$WORK/r1-out" 2>&1)"; rc=$?
  check "R1: refuses a shared block that $1" test "$rc" -ne 0 -a -n "$(grep -F -- "$3" <<< "$out")"
  [ "$rc" -ne 0 ] || say_out "$out"
}
r1_refuses "names a guard tool" 'Call `mcp__bigger-is-better__claim` first.' "mcp__bigger-is-better__claim"
r1_refuses "says the guard" 'Leave it to the guard.' "guard"
r1_refuses "names the field that says what kind a cost is" 'Say its recurringCostKind beside it.' "recurringCostKind"
r1_refuses "names an issue number" 'As decided on #4185.' "#4185"
r1_refuses "names a personal project" 'As Overture does it.' "Overture"
r1_refuses "mentions Dan outside his quote" 'Ask Dan first.' "Dan"
r1_refuses "says his outside the quote" 'Build what the user asked, as is his way.' "his"
fixture_skill 'Name the kind of work.' > "$cfg/$SKILL_PATH"
out="$(python3 "$PUBLISH" build --repo "$cfg" --from-tree --out "$WORK/r1-ok" 2>&1)"; rc=$?
check "R1: the same fixture with a clean shared block builds" \
  test "$rc" -eq 0 -a -n "$(grep -F 'Name the kind of work.' "$WORK/r1-ok/SKILL.md" 2>/dev/null)"
[ "$rc" -eq 0 ] || say_out "$out"
check "R1: the guard step outside the shared blocks is not in the copy, which was built" \
  test -s "$WORK/r1-ok/SKILL.md" -a -z "$(grep -F 'mcp__' "$WORK/r1-ok/SKILL.md" 2>/dev/null)"
printf -- '---\nname: x\n---\n\n<!-- shared:begin -->\n# X\n\ntext\n' > "$cfg/$SKILL_PATH"
out="$(python3 "$PUBLISH" build --repo "$cfg" --from-tree --out "$WORK/r1-open" 2>&1)"; rc=$?
check "R1: refuses a shared block that is never closed" test "$rc" -ne 0 -a -n "$(grep -F 'never closed' <<< "$out")"
fixture_skill 'Name the kind of work.' > "$cfg/$SKILL_PATH"

# ==== R1: the personal project names come from the committed list, checked against the personal MacBook's own ====
r1_build(){   # $1 = host, $2 = home -> sets out and rc
  out="$(PROJECT_LIST_HOST="$1" CLAUDE_HOME="$2" python3 "$PUBLISH" build --repo "$cfg" --from-tree --out "$WORK/r1-list" 2>&1)"; rc=$?
}
mkdir -p "$WORK/home-known" "$WORK/home-new" "$WORK/home-empty"
printf -- '- `~/Apps/Overture`: one\n- `~/claude-config-sync`\n' > "$WORK/home-known/projects.local.txt"
printf -- '- `~/Apps/Overture`: one\n- `~/Apps/BrandNewThing`: added on that Mac only\n' > "$WORK/home-new/projects.local.txt"
r1_build Daniels-MacBook-Pro-2 "$WORK/home-known"
check "R1: on the personal MacBook, a local list holding only committed names builds" test "$rc" -eq 0
[ "$rc" -eq 0 ] || say_out "$out"
r1_build Daniels-MacBook-Pro-2 "$WORK/home-new"
check "R1: on the personal MacBook, a project its own list holds and the committed list lacks refuses, naming it" \
  test "$rc" -ne 0 -a -n "$(grep -F 'BrandNewThing' <<< "$out")" -a -n "$(grep -F 'personal-projects.txt' <<< "$out")"
[ "$rc" -ne 0 ] || say_out "$out"
r1_build Daniels-MacBook-Pro-2 "$WORK/home-empty"
check "R1: on the personal MacBook with no local list, the build refuses rather than check half the names" \
  test "$rc" -ne 0 -a -n "$(grep -F 'projects.local.txt' <<< "$out")"
[ "$rc" -ne 0 ] || say_out "$out"
r1_build Dans-MacBook-Pro "$WORK/home-new"
check "R1: on another Mac, its own list is never read, so a name in it neither refuses nor is printed" \
  test "$rc" -eq 0 -a -z "$(grep -F 'BrandNewThing' <<< "$out")"
[ "$rc" -eq 0 ] || say_out "$out"
fixture_skill 'As BrandNewThing does it.' > "$cfg/$SKILL_PATH"
r1_build Dans-MacBook-Pro "$WORK/home-new"
check "R1: and a name only in another Mac's own list is not one the copy is checked for" test "$rc" -eq 0
fixture_skill 'Name the kind of work.' > "$cfg/$SKILL_PATH"
mv "$cfg/tools/shared-skill/personal-projects.txt" "$WORK/r1-list-aside"
r1_build suite-mac "$WORK/home"
check "R1: with no committed list, the build refuses rather than check for no names" \
  test "$rc" -ne 0 -a -n "$(grep -F 'personal-projects.txt' <<< "$out")"
printf '# only a comment\n\n' > "$cfg/tools/shared-skill/personal-projects.txt"
r1_build suite-mac "$WORK/home"
check "R1: and a committed list holding no name refuses the same way" \
  test "$rc" -ne 0 -a -n "$(grep -F 'personal-projects.txt' <<< "$out")"
mv "$WORK/r1-list-aside" "$cfg/tools/shared-skill/personal-projects.txt"

# ==== R4: two Macs building one text get one version and one text ====
cfg_a="$(make_config mac-a)"
cfg_b="$WORK/mac-b"; git clone -q "$WORK/mac-a-origin" "$cfg_b" 2>/dev/null
va="$(python3 "$PUBLISH" build --repo "$cfg_a" --out "$WORK/a1" 2>&1)"; rca=$?
vb="$(python3 "$PUBLISH" build --repo "$cfg_b" --out "$WORK/b1" 2>&1)"; rcb=$?
check "R4: both Macs build" test "$rca" -eq 0 -a "$rcb" -eq 0
[ "$rca" -eq 0 ] || say_out "$va"
check "R4: two Macs at one commit compute one version" test -n "$va" -a "$va" = "$vb"
check "R4: and build the same bytes" cmp -s "$WORK/a1/SKILL.md" "$WORK/b1/SKILL.md"
commit_skill "$cfg_a" "Name the kind of work, then what it is for."
va2="$(python3 "$PUBLISH" build --repo "$cfg_a" --out "$WORK/a2" 2>&1)"
v1="$(cut -f1 <<< "$va")"; v2="$(cut -f1 <<< "$va2")"
check "R4: a change to the shared text raises the version ($v1 to $v2)" \
  python3 -c 'import sys; a=[int(x) for x in sys.argv[1].split(".")]; b=[int(x) for x in sys.argv[2].split(".")]; sys.exit(0 if b > a else 1)' "$v1" "$v2"
vb_again="$(python3 "$PUBLISH" build --repo "$cfg_b" --out "$WORK/b2" 2>&1)"
check "R4: the Mac that has not fetched still builds the old version" test "$vb_again" = "$vb"

# ==== publish: the Mac that can push publishes, once ====
shared="$(make_shared shared1)"
st_a="$WORK/state-a"
out="$(publish "$cfg_a" "$st_a" "$shared")"; rc=$?
check "publish: a Mac that can push publishes the new text" test "$rc" -eq 0 -a "$(status_of "$st_a" outcome)" = ok
[ "$rc" -eq 0 ] || say_out "$out"
check "publish: the shared repo holds the built text" test "$(shared_file "$shared" plugins/bigger-is-better/skills/bigger-is-better/SKILL.md)" = "$(cat "$WORK/a2/SKILL.md" 2>/dev/null)"
check "publish: plugin.json carries the built version" has "$(shared_file "$shared" plugins/bigger-is-better/.claude-plugin/plugin.json)" "\"version\": \"$v2\""
check "publish: marketplace.json carries the same version" has "$(shared_file "$shared" .claude-plugin/marketplace.json)" "\"version\": \"$v2\""
check "publish: the sync log line names the version" has "$out" "$v2"
head1="$(shared_head "$shared")"
out="$(publish "$cfg_a" "$st_a" "$shared")"; rc=$?
check "publish: a second run with nothing new pushes nothing" test "$rc" -eq 0 -a "$(shared_head "$shared")" = "$head1"
check "publish: and exits 0 saying nothing, its record still ok (the first run, above, said its line)" \
  test "$rc" -eq 0 -a -z "$out" -a "$(status_of "$st_a" outcome)" = ok

# ==== R4: a Mac whose main is older never publishes its text over a newer one ====
st_b="$WORK/state-b"
out="$(publish "$cfg_b" "$st_b" "$shared")"; rc=$?
check "R4: a Mac behind main pushes nothing over the newer version" test "$(shared_head "$shared")" = "$head1"
check "R4: and records why" has "$(status_of "$st_b" reason)" "older"
# Under one version number, a different text already published is refused and said.
st_c="$WORK/state-c"; shared_c="$(make_shared shared-c)"
seed_c="$WORK/shared-c-seed"
python3 - "$seed_c" "$v2" <<'PY'
import json, sys, pathlib
seed, v = pathlib.Path(sys.argv[1]), sys.argv[2]
for p in [seed / "plugins/bigger-is-better/.claude-plugin/plugin.json", seed / ".claude-plugin/marketplace.json"]:
    d = json.loads(p.read_text())
    if "plugins" in d: d["plugins"][0]["version"] = v
    else: d["version"] = v
    p.write_text(json.dumps(d, indent=2) + "\n")
PY
git -C "$seed_c" commit -q -am "same version, other text" && reseed shared-c
headc="$(shared_head "$shared_c")"
out="$(publish "$cfg_a" "$st_c" "$shared_c")"; rc=$?
check "R4: a different text already published under this version is refused, not overwritten" \
  test "$rc" -ne 0 -a "$(shared_head "$shared_c")" = "$headc" -a "$(status_of "$st_c" outcome)" = failed
check "R4: the refusal names the version" has "$(status_of "$st_c" reason)" "$v2"

# ==== R3: nothing that fails validate is pushed ====
cfg_v="$(make_config mac-v)"; shared_v="$(make_shared shared-v)"; st_v="$WORK/state-v"
headv="$(shared_head "$shared_v")"
out="$(VALIDATE_RC=1 publish "$cfg_v" "$st_v" "$shared_v")"; rc=$?
check "R3: a copy validate refuses is not pushed" test "$rc" -ne 0 -a "$(shared_head "$shared_v")" = "$headv"
check "R3: the failure is recorded with validate's words" has "$(status_of "$st_v" reason)" "stub refused"
check "R3: the sync log says it was not published" has "$out" "not published"
: > "$WORK/validate.log"
out="$(VALIDATE_LOG="$WORK/validate.log" publish "$cfg_v" "$st_v" "$shared_v")"; rc=$?
check "R3: the next sync tries again and publishes once validate passes" test "$rc" -eq 0 -a "$(shared_head "$shared_v")" != "$headv"
check "R3: validate ran on the marketplace and on the plugin" test "$(grep -c '^validate plugin validate' "$WORK/validate.log")" -eq 2
# The real validator, where this Mac has one, refuses a genuinely bad marketplace by its exit code
# (L404): a marketplace name with a space, which Claude Code refuses.
REAL_CLAUDE="$(command -v claude 2>/dev/null || true)"
[ -n "$REAL_CLAUDE" ] || { [ -x "$HOME/.local/bin/claude" ] && REAL_CLAUDE="$HOME/.local/bin/claude"; }
if [ -n "$REAL_CLAUDE" ] && "$REAL_CLAUDE" plugin validate --help >/dev/null 2>&1; then
  cfg_r="$(make_config mac-r)"; shared_r="$(make_shared shared-r)"; seed_r="$WORK/shared-r-seed"
  sed -i.bak 's/"name": "acme-plugins"/"name": "acme plugins"/' "$seed_r/.claude-plugin/marketplace.json" \
    && rm "$seed_r/.claude-plugin/marketplace.json.bak"   # GNU and BSD sed both take -i.bak
  git -C "$seed_r" commit -q -am "a name validate refuses" && reseed shared-r
  headr="$(shared_head "$shared_r")"
  out="$(CLAUDE_CONFIG_DIR="$WORK/claude-config-dir" CLAUDE_BIN="$REAL_CLAUDE" publish "$cfg_r" "$WORK/state-r" "$shared_r")"; rc=$?
  check "R3: the real claude plugin validate refuses a bad marketplace and nothing is pushed" \
    test "$rc" -ne 0 -a "$(shared_head "$shared_r")" = "$headr"
  [ "$rc" -ne 0 ] || say_out "$out"
  shared_r2="$(make_shared shared-r2)"
  out="$(CLAUDE_CONFIG_DIR="$WORK/claude-config-dir" CLAUDE_BIN="$REAL_CLAUDE" publish "$cfg_r" "$WORK/state-r2" "$shared_r2")"; rc=$?
  check "R3: the real validate passes the built copy, which is then pushed" test "$rc" -eq 0 -a "$(status_of "$WORK/state-r2" outcome)" = ok
  [ "$rc" -eq 0 ] || say_out "$out"
else
  echo "SUITE-PART-UNMEASURED the real claude plugin validate cases: no claude command on this machine"
fi

# ==== a failed push is recorded, and nothing is half done ====
cfg_p="$(make_config mac-p)"; shared_p="$(make_shared shared-p)"; st_p="$WORK/state-p"
headp="$(shared_head "$shared_p")"
chmod -R a-w "$shared_p"
out="$(publish "$cfg_p" "$st_p" "$shared_p")"; rc=$?
chmod -R u+w "$shared_p"
check "a refused push is recorded as failed" test "$rc" -ne 0 -a "$(status_of "$st_p" outcome)" = failed -a "$(shared_head "$shared_p")" = "$headp"
check "and its reason says the push" has "$(status_of "$st_p" reason)" "the push to"

# ==== an error the publisher did not foresee is still recorded as failed ====
# plugin.json is read with its own refusal, so the malformed file is the marketplace, which only
# set_version parses; json raises JSONDecodeError, a ValueError.
cfg_x="$(make_config mac-x)"; shared_x="$(make_shared shared-x)"; st_x="$WORK/state-x"
printf '{ not json\n' > "$WORK/shared-x-seed/.claude-plugin/marketplace.json"
git -C "$WORK/shared-x-seed" commit -q -a -m "break the marketplace"; reseed shared-x
headx0="$(shared_head "$shared_x")"
out="$(publish "$cfg_x" "$st_x" "$shared_x")"; rc=$?
check "unforeseen error: nothing is pushed and the run is a failure" test "$rc" -eq 1 -a "$(shared_head "$shared_x")" = "$headx0"
check "unforeseen error: recorded as failed" test "$(status_of "$st_x" outcome)" = failed
check "unforeseen error: the reason names the exception" has "$(status_of "$st_x" reason)" "JSONDecodeError"
check "unforeseen error: the sync log gets the one failure line" has "$out" "was not published"
: > "$WORK/state-file"
out="$(publish "$cfg_x" "$WORK/state-file" "$shared_x")"; rc=$?
check "a record that cannot be written: the run fails and says so" test "$rc" -eq 1
check "a record that cannot be written: and says why" has "$out" "could not be written"

# ==== the shared repository is named only by this Mac's own target file ====
# The repository is public and the shared one is not, so its name lives in <state>/target, which
# the sync never carries. A Mac without the file skips and asks GitHub nothing.
publish_target(){   # $1 = config clone, $2 = state dir: the target file decides the repository
  SHARED_SKILL_REMOTE_BASE="$WORK/remotes/" SHARED_SKILL_GH="$STUBS/gh" GH_LOG="$WORK/gh-t.log" \
    SHARED_SKILL_CLAUDE="$STUBS/claude" python3 "$1/tools/shared-skill/publish.py" publish --repo "$1" --state "$2" 2>&1
}
cfg_t="$(make_config mac-t)"; st_t="$WORK/state-t"; : > "$WORK/gh-t.log"
out="$(publish_target "$cfg_t" "$st_t")"; rc=$?
check "no target file: recorded as skipped, not a failure" test "$rc" -eq 0 -a "$(status_of "$st_t" outcome)" = skipped
check "no target file: the reason says no shared repository is set on this Mac" has "$(status_of "$st_t" reason)" "no shared repository is set on this Mac"
check "no target file: the sync log says so once" has "$out" "no shared repository is set on this Mac"
check "no target file: GitHub is asked nothing" test ! -s "$WORK/gh-t.log"
out="$(publish_target "$cfg_t" "$st_t")"; rc=$?
check "no target file: a second run exits 0, is quiet, stays skipped and asks GitHub nothing" \
  test "$rc" -eq 0 -a -z "$out" -a ! -s "$WORK/gh-t.log" -a "$(status_of "$st_t" outcome)" = skipped
shared_t="$(make_shared remotes/acme/team-plugins)"; headt="$(shared_head "$shared_t")"
printf 'acme/team-plugins\n' > "$st_t/target"
out="$(publish_target "$cfg_t" "$st_t")"; rc=$?
check "target file: GitHub is asked about the repository it names" has "$(cat "$WORK/gh-t.log")" "repos/acme/team-plugins"
check "target file: once set, main unchanged, the copy is pushed to that repository" \
  test "$rc" -eq 0 -a "$(status_of "$st_t" outcome)" = ok -a "$(shared_head "$shared_t")" != "$headt"
[ "$rc" -eq 0 ] || say_out "$out"
printf 'not a repository\n' > "$WORK/state-t2-target"; mkdir -p "$WORK/state-t2"; mv "$WORK/state-t2-target" "$WORK/state-t2/target"
out="$(publish_target "$cfg_t" "$WORK/state-t2")"; rc=$?
check "a target file that is not owner/name is a failure naming the file" \
  test "$rc" -eq 1 -a "$(status_of "$WORK/state-t2" outcome)" = failed -a -n "$(grep -F 'target' <<< "$(status_of "$WORK/state-t2" reason)")"

# ==== two publishes never overlap: a second run waits its turn, then publishes main as it is then ====
# Two receives (the watch daemon's and a manual sync) can start the publisher at once. They would
# share one working copy and one record, and the first built from the main it read when it started.
# The holder is started by a subshell that ends at once, so it is never this script's child; its
# pid is kept in a file, and it is killed by that pid here and on the way out.
hold_lock(){   # $1 = lock file, $2 = file written once it is held, $3 = pid file. Holds until killed, at most 1200 s.
  ( python3 -c 'import fcntl, signal, sys
signal.alarm(1200)
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close()
signal.pause()' "$1" "$2" </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$3" ) </dev/null >/dev/null 2>&1
  holder="$(cat "$3")"
  BACKGROUND="$BACKGROUND $holder"
}
cfg_l="$(make_config mac-l)"; shared_l="$(make_shared shared-l)"; st_l="$WORK/state-l"; mkdir -p "$st_l"
hold_lock "$st_l/publish.lock" "$WORK/lock-held-a" "$WORK/holder-a.pid"
hang_wait '[ -e "$WORK/lock-held-a" ]'
check "lock: the test's holder took the lock" test -e "$WORK/lock-held-a"
( SHARED_SKILL_LOCK_WAITING="$WORK/waiting-a" publish "$cfg_l" "$st_l" "$shared_l" > "$WORK/out-a" 2>&1
  echo "$?" > "$WORK/rc-a" ) >/dev/null 2>&1 &
waiter=$!; BACKGROUND="$BACKGROUND $waiter"
hang_wait '[ -e "$WORK/waiting-a" ]'
check "lock held: the second run waits rather than leaving" test -e "$WORK/waiting-a" -a ! -e "$WORK/rc-a"
commit_skill "$cfg_l" "Newer text landed while the publish waited."
kill "$holder" 2>/dev/null
wait "$waiter" 2>/dev/null
check "lock released: the waiting run publishes, and exits 0" \
  test "$(cat "$WORK/rc-a" 2>/dev/null)" = 0 -a "$(status_of "$st_l" outcome)" = ok
check "lock released: what it publishes is main as it is once it holds the lock" \
  has "$(shared_file "$shared_l" "plugins/bigger-is-better/skills/bigger-is-better/SKILL.md")" "Newer text landed while the publish waited."
[ "$(cat "$WORK/rc-a" 2>/dev/null)" = 0 ] || say_out "$(cat "$WORK/out-a" 2>/dev/null)"
st_b="$WORK/state-lb"; mkdir -p "$st_b"
hold_lock "$st_b/publish.lock" "$WORK/lock-held-b" "$WORK/holder-b.pid"
hang_wait '[ -e "$WORK/lock-held-b" ]'
out="$(SHARED_SKILL_LOCK_SECONDS=1 publish "$cfg_l" "$st_b" "$shared_l")"; rc=$?
kill "$holder" 2>/dev/null
check "lock never released: the run gives up, recorded as failed, and exits 1" \
  test "$rc" -eq 1 -a "$(status_of "$st_b" outcome)" = failed
check "lock never released: the reason says another publish held the lock, and for how long" \
  has "$(status_of "$st_b" reason)" "another publish held the lock for 1 seconds"
check "lock never released: the sync log gets the one failure line" has "$out" "was not published"

# ==== the Mac that cannot push skips, with its reason, never silently ====
cfg_n="$(make_config mac-n)"; shared_n="$(make_shared shared-n)"; st_n="$WORK/state-n"
headn="$(shared_head "$shared_n")"
out="$(GH_STUB_PUSH=false publish "$cfg_n" "$st_n" "$shared_n")"; rc=$?
check "cannot push: nothing is pushed and the run is not a failure" test "$rc" -eq 0 -a "$(shared_head "$shared_n")" = "$headn"
check "cannot push: recorded as skipped" test "$(status_of "$st_n" outcome)" = skipped
check "cannot push: the reason names the account and the repository" has "$(status_of "$st_n" reason)" "stub-login cannot push to test-owner/test-plugins"
check "cannot push: the sync log says so" has "$out" "cannot push"
out="$(GH_STUB_PUSH=false publish "$cfg_n" "$st_n" "$shared_n")"; rc=$?
check "cannot push: said once per text, not on every sync (exit 0, quiet, still skipped)" \
  test "$rc" -eq 0 -a -z "$out" -a "$(status_of "$st_n" outcome)" = skipped
out="$(GH_STUB_RC=1 publish "$cfg_n" "$WORK/state-n2" "$shared_n")"; rc=$?
check "an unreadable permission is a failure, never a skip" test "$rc" -ne 0 -a "$(status_of "$WORK/state-n2" outcome)" = failed
# A private repository the account is not a collaborator on answers 404, never "false".
out="$(GH_STUB_404=1 publish "$cfg_n" "$WORK/state-n3" "$shared_n")"; rc=$?
check "cannot see the repository (404): nothing is pushed and the run is not a failure" test "$rc" -eq 0 -a "$(shared_head "$shared_n")" = "$headn"
check "cannot see the repository (404): recorded as skipped" test "$(status_of "$WORK/state-n3" outcome)" = skipped
check "cannot see the repository (404): the reason names the account and the repository" has "$(status_of "$WORK/state-n3" reason)" "stub-login cannot see test-owner/test-plugins"
check "cannot see the repository (404): the sync log says so once" has "$out" "cannot see"
out="$(GH_STUB_404=1 publish "$cfg_n" "$WORK/state-n3" "$shared_n")"; rc=$?
check "cannot see the repository (404): a second receive with main unchanged exits 0, prints nothing, stays skipped" \
  test "$rc" -eq 0 -a -z "$out" -a "$(status_of "$WORK/state-n3" outcome)" = skipped

# ==== the publisher commits as the user, from the config repository's own git identity ====
# The rest of this suite exports an identity, which would hide a commit made with none.
: > "$WORK/empty-gitconfig"
cfg_i="$(make_config mac-i)"; shared_i="$(make_shared shared-i)"
git -C "$cfg_i" config user.name "Local Person"
git -C "$cfg_i" config user.email "local@example.test"
out="$(unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL EMAIL
       export GIT_CONFIG_GLOBAL="$WORK/empty-gitconfig"; publish "$cfg_i" "$WORK/state-i" "$shared_i")"; rc=$?
check "identity: the shared commit carries the config repository's user.name and user.email" \
  test "$(git -C "$shared_i" log -1 --format='%an <%ae>|%cn <%ce>' main 2>/dev/null)" = "Local Person <local@example.test>|Local Person <local@example.test>"
[ "$rc" -eq 0 ] || say_out "$out"
cfg_j="$(make_config mac-j)"; shared_j="$(make_shared shared-j)"; headj="$(shared_head "$shared_j")"
out="$(unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL EMAIL
       export GIT_CONFIG_GLOBAL="$WORK/empty-gitconfig"; publish "$cfg_j" "$WORK/state-j" "$shared_j")"; rc=$?
check "identity: with none set anywhere, nothing is pushed and the run is recorded as failed" \
  test "$rc" -ne 0 -a "$(status_of "$WORK/state-j" outcome)" = failed -a "$(shared_head "$shared_j")" = "$headj"
check "identity: the reason names each missing value and where to set it" \
  has "$(status_of "$WORK/state-j" reason)" "user.name and user.email"
check "identity: and how to set it" has "$(status_of "$WORK/state-j" reason)" "git config --global user.email"

# ==== R2: what the session start line says ====
now="$(date +%s)"
quiet_pair "R2: no record, no line" "$cfg_v" "$WORK/no-state" "$now"
notice "$cfg_p" "$st_p" "$now"
check "R2: a failed push gives the behind line" notice_says "could not be published"
check "R2: with the reason" notice_says "the push to"
VALIDATE_RC=1 publish "$cfg_v" "$WORK/state-v2" "$(make_shared shared-v2)" >/dev/null
notice "$cfg_v" "$WORK/state-v2" "$now"
check "R2: a failed validate gives the behind line" notice_says "could not be published"
quiet_pair "R2: published and current, no line" "$cfg_a" "$st_a" "$now"
quiet_pair "R2: a Mac that cannot push says nothing at session start" "$cfg_n" "$st_n" "$now"
quiet_pair "R2: a Mac whose account cannot see the repository says nothing at session start" "$cfg_n" "$WORK/state-n3" "$now"
mkdir -p "$WORK/state-hand"
printf 'outcome\tfailed\nreason\tthe push was refused:\tremote  said no\nreason\ta later line\nbehind_since\t1\n' > "$WORK/state-hand/status"
notice "$cfg_v" "$WORK/state-hand" "$now"
check "R2: a recorded reason with a tab and spaces is said whole" notice_says "remote  said no"
first_reason_only(){ notice_says "remote  said no" && lacks "$N_OUT" "a later line"; }
check "R2: and only from the first line that holds it" first_reason_only
# A change that landed on main and was never published: no line within the cycle, a line after it.
commit_skill "$cfg_a" "Name the kind of work, and say it."
landed="$(git -C "$cfg_a" log -1 --format=%ct origin/main)"
notice "$cfg_a" "$st_a" "$(( landed + 600 ))"
check "R2: a change on main ten minutes old is not yet behind (exit 0, nothing on stdout or stderr)" notice_silent
notice_silent || say_notice
notice "$cfg_a" "$st_a" "$(( landed + 7200 ))"
check "R2: the same change two hours old, unpublished past one sync cycle, gives the line" notice_says "behind"
check "R2: and says no publish has run since it landed" notice_says "no publish has run"
publish "$cfg_a" "$st_a" "$shared" >/dev/null
quiet_pair "R2: once published, the line is gone" "$cfg_a" "$st_a" "$(( landed + 7200 ))"

# ==== R4: a publisher whose working copy differs from main's publishes nothing ====
commit_skill "$cfg_a" "Name the kind of work, and say it twice."
printf '\n# a local change\n' >> "$cfg_a/tools/shared-skill/publish.py"
headx="$(shared_head "$shared")"
out="$(publish "$cfg_a" "$st_a" "$shared")"; rc=$?
check "R4: a publisher that differs from main's copy publishes nothing" test "$rc" -ne 0 -a "$(shared_head "$shared")" = "$headx"
check "R4: and says why" has "$(status_of "$st_a" reason)" "differs from main"

# ==== R2: claude-sync runs the publisher after a receive, and only for the user's own sync clone ====
H="$WORK/sync-home"; R="$WORK/sync-repo"; C="$WORK/sync-dot-claude"
mkdir -p "$H" "$R/payload" "$C"
echo '{"hooks":{}}' > "$C/settings.json"
cat > "$WORK/publisher-stub.py" <<'PY'
import os, sys
open(os.environ["STUB_LOG"], "a").write(" ".join(sys.argv[1:]) + " claude=" + os.environ.get("SHARED_SKILL_CLAUDE", "") + "\n")
print("stub publisher said its line")
sys.exit(int(os.environ.get("STUB_RC", "0")))
PY
sync_pull(){   # extra environment as arguments, then the pull
  env HOME="$H" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 \
    SYNC_CLAUDE_BIN="$WORK/no-such-claude-here" CLAUDE_HOME="$C" SYNC_REPO="$R" STUB_LOG="$WORK/stub.log" "$@" \
    bash "$ROOT/claude-sync" pull 2>&1
}
: > "$WORK/stub.log"
out="$(sync_pull SYNC_SHARED_SKILL_PUBLISHER="$WORK/publisher-stub.py")"; rc=$?
check "claude-sync: a pull runs the publisher after the payload lands" has "$(cat "$WORK/stub.log")" "publish --repo $R --state $C/state/shared-skill"
check "claude-sync: and hands it the claude command the sync uses" has "$(cat "$WORK/stub.log")" "claude=$WORK/no-such-claude-here"
check "claude-sync: the publisher's line is in the pull's output" has "$out" "stub publisher said its line"
[ "$rc" -eq 0 ] || say_out "$out"
out="$(sync_pull SYNC_SHARED_SKILL_PUBLISHER="$WORK/publisher-stub.py" STUB_RC=1)"; rc=$?
check "claude-sync: a failed publish does not fail the pull" test "$rc" -eq 0
: > "$WORK/stub.log"
out="$(sync_pull SYNC_SHARED_SKILL_PUBLISHER="$WORK/no-such-publisher.py")"; rc=$?
check "claude-sync: a missing publisher does not fail the pull, says it was not checked naming the path, and runs nothing" \
  test "$rc" -eq 0 -a ! -s "$WORK/stub.log" \
    -a -n "$(grep -F "the team's copy of the bigger-is-better skill was not checked, because $WORK/no-such-publisher.py is missing." <<< "$out")"
[ "$rc" -eq 0 ] || say_out "$out"
out="$(sync_pull)"; rc=$?
check "claude-sync: a pull of a fixture home under a suite run exits 0 and says nothing of the skill" \
  test "$rc" -eq 0 -a -z "$(grep -F 'bigger-is-better' <<< "$out")"
[ "$rc" -eq 0 ] || say_out "$out"

# The guards in front of the real publisher, run on their own. A whole pull cannot reach them with
# this user's own config under a suite run (the pull refuses before the payload lands), and each
# guard hides the others, so each is turned on alone here against a control that passes all three.
guard_fn="$(sed -n '/^publish_shared_skill(){/,/^}/p' "$ROOT/claude-sync")"
own_fn="$(grep '^claude_home_is_users_own()' "$ROOT/claude-sync")"
GHOME="$WORK/guard-home"
mkdir -p "$GHOME/claude-config-sync/tools/shared-skill" "$R/tools/shared-skill"
cp "$WORK/publisher-stub.py" "$GHOME/claude-config-sync/tools/shared-skill/publish.py"
cp "$WORK/publisher-stub.py" "$R/tools/shared-skill/publish.py"
# What the guard printed and its exit code are kept beside what a publisher that ran logged, so a
# guard that is missing or fails is never read as one that declined.
guard_run(){   # $1 = suite run id, $2 = CLAUDE_HOME, $3 = SYNC_REPO -> what a publisher that ran logged
  : > "$WORK/guard.log"
  ( unset SYNC_SHARED_SKILL_PUBLISHER
    HOME="$GHOME" CLAUDE_HOME="$2" SYNC_REPO="$3" CLAUDE_SUITE_RUN_ID="$1"
    export STUB_LOG="$WORK/guard.log"
    sync_claude_bin(){ printf 'no-claude-here'; }
    eval "$own_fn"; eval "$guard_fn"
    publish_shared_skill > "$WORK/guard.out" 2>&1; echo "$?" > "$WORK/guard.rc" )
  cat "$WORK/guard.log"
}
guard_declined(){   # $1..$3 as guard_run: the guard ran, exited 0, printed nothing, and no publisher ran
  local logged; logged="$(guard_run "$@")"
  test -z "$logged" -a "$(cat "$WORK/guard.rc" 2>/dev/null)" = 0 -a ! -s "$WORK/guard.out"
}
check "claude-sync guard control: the user's own home and sync clone, outside a suite run, runs the publisher" \
  has "$(guard_run "" "$GHOME/.claude" "$GHOME/claude-config-sync")" "publish --repo $GHOME/claude-config-sync"
check "claude-sync guard: under a suite run, the real publisher never runs" \
  guard_declined "suite" "$GHOME/.claude" "$GHOME/claude-config-sync"
check "claude-sync guard: a config that is not the user's own ~/.claude never runs it" \
  guard_declined "" "$C" "$GHOME/claude-config-sync"
check "claude-sync guard: a repository other than ~/claude-config-sync never runs it" \
  guard_declined "" "$GHOME/.claude" "$R"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
