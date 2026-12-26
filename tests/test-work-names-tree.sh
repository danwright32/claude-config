#!/usr/bin/env bash
# Nothing this public repository publishes names a work GitHub organisation (claude-config#1568).
#
# payload/hooks/test-work-names.sh proves the scanner, hooks/lib/work-names.py, on fixtures, and runs
# beside the hooks on every Mac. This suite needs the repository, so it lives here:
#   1. The whole tree: every file git would publish, tracked or not yet committed, is clean. Read
#      with the real HOME, so a Mac with the dev update registry also checks its owners, and CI,
#      which has none, checks the two built in organisation names and says so.
#   2. A send refuses to publish a file naming one. A lesson written on a Mac reaches the shared
#      repository through claude-sync with no pull request, so the whole tree check would only see
#      it after it was public (L280). The refusal names the file and line, never the name, and a
#      send the scan cannot judge (an unreadable registry) is refused too.
#   3. A scan of nothing is no pass: the send scan, cut out of the script by name, refuses a file
#      listing git could not produce and one that found nothing, and passes a clean one.
# The suite tests with an invented organisation handed to the scanner by hash
# (WORK_NAMES_EXTRA_HASHES), as the real two are built in. No work organisation or repository name
# belongs in this file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
SCAN="$ROOT/payload/hooks/lib/work-names.py"
SCRIPT="$ROOT/claude-sync"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2.. = a command that succeeds when the check holds
  local name="$1"; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi
}
has(){ [[ "$1" == *"$2"* ]]; }
lacks(){ [[ "$1" != *"$2"* ]]; }

for tool in git node python3 rsync shasum; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

_tmp="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${_tmp%/}/work-names-tree.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAKE_ORG="Acme-HQ"
FAKE_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"

# ---------------------------------------------------------------- 1. the whole tree
# Every file git would publish: tracked, and untracked but not ignored, so a file written a moment
# ago is judged before it is committed (L456).
tree_out="$(git -C "$ROOT" ls-files --cached --others --exclude-standard -z \
  | python3 "$SCAN" --root "$ROOT" --files0-from - 2>&1)"; tree_rc=$?
check "no file this repository publishes names a work organisation (exit $tree_rc): $tree_out" [ "$tree_rc" -eq 0 ]
check "and the scan said what it checked: $tree_out" has "$tree_out" "work organisation"
# The same listing does see one: in a throwaway repository, a file naming the invented organisation
# and not yet committed is found by it (L1).
PLANTED="$WORK/planted"; git init -q "$PLANTED"
printf 'clean\n' > "$PLANTED/clean.md"; git -C "$PLANTED" add clean.md
printf 'see %s/widget#3\n' "$FAKE_ORG" > "$PLANTED/new.md"
plant_out="$(git -C "$PLANTED" ls-files --cached --others --exclude-standard -z \
  | HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" python3 "$SCAN" --root "$PLANTED" --files0-from - 2>&1)"; plant_rc=$?
check "(control) the same listing finds a name in a file not yet committed (exit $plant_rc)" [ "$plant_rc" -eq 1 ]
check "and names that file: $plant_out" has "$plant_out" "new.md:1"

HELD="$WORK/held"; git init -q "$HELD"; mkdir -p "$HELD/payload/hooks/lib" "$HELD/other" "$HELD/hooks/lib"
HOLD_LIST_FILE="payload/hooks/lib/pr-opening-hold.tsv"
held_line="$(printf '%s/widget\t2026-12-23\t0123456789abcdef0123456789abcdef01234567\t3' "$FAKE_ORG")"
scan_held(){
  held_out="$(git -C "$HELD" ls-files --cached --others --exclude-standard -z \
    | HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" python3 "$SCAN" --root "$HELD" --files0-from - 2>&1)"; held_rc=$?
}
printf 'acme/widget\t2026-12-23\t0123456789abcdef0123456789abcdef01234567\t1\n%s\n' "$held_line" > "$HELD/$HOLD_LIST_FILE"
scan_held
check "a repository's own line in the list of held repositories may name a work organisation (#5694, exit $held_rc): $held_out" [ "$held_rc" -eq 0 ]
held_out="$(cd "$HELD" && printf '%s\0' "$HOLD_LIST_FILE" | HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" python3 "$SCAN" --files0-from - 2>&1)"; held_rc=$?
check "a file of that path under no named root is still refused (exit $held_rc): $held_out" [ "$held_rc" -eq 1 ]
printf '%s\n' "$held_line" > "$HELD/other/pr-opening-hold.tsv"
scan_held
check "the same line in a file of the same name elsewhere is still refused (exit $held_rc)" [ "$held_rc" -eq 1 ]
check "and that file is the one named: $held_out" has "$held_out" "other/pr-opening-hold.tsv:1"
check "and the list is not: $held_out" lacks "$held_out" "$HOLD_LIST_FILE"
rm -f "$HELD/other/pr-opening-hold.tsv"
printf '%s\n' "$held_line" > "$HELD/hooks/lib/pr-opening-hold.tsv"
scan_held
check "and in the same folders one level up (exit $held_rc): $held_out" has "$held_out" "hooks/lib/pr-opening-hold.tsv:1"
rm -f "$HELD/hooks/lib/pr-opening-hold.tsv"
printf '%s\n' "$held_line" > "$HELD/notes.tsv"
scan_held
check "the same line in any other file is still refused (exit $held_rc): $held_out" has "$held_out" "notes.tsv:1"
rm -f "$HELD/notes.tsv"
printf '%s\nsee %s/widget for more\n' "$held_line" "$FAKE_ORG" > "$HELD/$HOLD_LIST_FILE"
scan_held
check "a line of the list that is not a repository's line is still refused (exit $held_rc)" [ "$held_rc" -eq 1 ]
check "by its own line number: $held_out" has "$held_out" "$HOLD_LIST_FILE:2"
check "and the repository's line beside it is not: $held_out" lacks "$held_out" "$HOLD_LIST_FILE:1"
printf '%s\tkept for %s\n' "$held_line" "$FAKE_ORG" > "$HELD/$HOLD_LIST_FILE"
scan_held
check "a repository's line with more written after it is refused: $held_out" has "$held_out" "$HOLD_LIST_FILE:1"
printf '%s by %s\t2026-12-23\t0123456789abcdef0123456789abcdef01234567\t3\n' "$FAKE_ORG/widget" "$FAKE_ORG" > "$HELD/$HOLD_LIST_FILE"
scan_held
check "and so is one whose first field is more than a repository: $held_out" has "$held_out" "$HOLD_LIST_FILE:1"

# ---------------------------------------------------------------- 2. a send refuses to publish one
BARE="$WORK/shared.git"; git init -q --bare -b main "$BARE"
RA="$WORK/cloneA"; git clone -q "$BARE" "$RA" 2>/dev/null
HA="$WORK/macA"; CA="$HA/.claude"
mkdir -p "$CA/skills/fixture-skill" "$WORK/sync-home-A"
printf '{"hooks":{}}\n' > "$CA/settings.json"
printf -- '---\nname: fixture-skill\ndescription: a fixture skill for the suite\n---\nbody\n' > "$CA/skills/fixture-skill/SKILL.md"
SENV=(SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_CLAUDE_BIN="$WORK/no-claude")
syncA(){ env "${SENV[@]}" HOME="$WORK/sync-home-A" CLAUDE_HOME="$CA" SYNC_REPO="$RA" SYNC_HOSTNAME=fixtureMacA \
  HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" bash "$SCRIPT" "$@" 2>&1; }
main_tree(){ git -C "$BARE" ls-tree -r --name-only main 2>/dev/null; }
out_first="$(syncA sync)"
check "(control) a clean skill is sent: $out_first" has "$(main_tree)" "payload/skills/fixture-skill/SKILL.md"
printf -- '---\nname: fixture-skill\ndescription: a fixture skill for the suite\n---\nbody, from %s/widget#4\n' "$FAKE_ORG" > "$CA/skills/fixture-skill/SKILL.md"
out_named="$(syncA sync)"
check "a send carrying an organisation name is refused: $out_named" has "$out_named" "names a work organisation"
check "and names the file and line" has "$out_named" "skills/fixture-skill/SKILL.md:5"
check "and the shared repository never received it" lacks "$(git -C "$BARE" show main:payload/skills/fixture-skill/SKILL.md 2>/dev/null)" "widget#4"
check "and the refusal never repeats the name" lacks "$(printf '%s' "$out_named" | tr '[:upper:]' '[:lower:]')" "acme-hq"
# A send alone ends at the refusal and leaves the staged edit uncommitted in the clone. The refusal
# is recorded where the secret scan records its own, as this scan's, and the sentence a later pull
# gives for leftover edits names this scan, never the secret scan (L11). That sentence is read from
# the script's own function, cut out by name.
out_send="$(syncA send)"
check "a send alone is refused too: $out_send" has "$out_send" "names a work organisation"
record="$(cat "$RA/.send-refused" 2>/dev/null)"
check "the refusal is recorded as this scan's: $record" has "$record" "work-names"
check "with where it found the name" has "$record" "skills/fixture-skill/SKILL.md:5"
cause="$( SEND_REFUSED_FILE="$RA/.send-refused" SYNC_REPO="$RA"
  eval "$(sed -n '/^age_in_words(){/,/^}/p;/^pending_edits_cause(){/,/^}/p' "$SCRIPT")"
  pending_edits_cause )"
check "the leftover edits are put down to the work names scan: $cause" has "$cause" "the work names scan last refused a send"
check "and not to the secret scan" lacks "$cause" "secret scan"
# A registry that cannot be read leaves the scan unable to judge, and that is a refusal, never a pass.
mkdir -p "$WORK/sync-home-A/.claude/skills/pennie-dev-update"
printf '{ not json\n' > "$WORK/sync-home-A/.claude/skills/pennie-dev-update/repos.local.json"
out_unjudged="$(syncA send)"
check "a send the scan cannot judge is refused: $out_unjudged" has "$out_unjudged" "could not judge"
rm -f "$WORK/sync-home-A/.claude/skills/pennie-dev-update/repos.local.json"
printf -- '---\nname: fixture-skill\ndescription: a fixture skill for the suite\n---\nbody, from widget#4\n' > "$CA/skills/fixture-skill/SKILL.md"
out_fixed="$(syncA sync)"
check "once the name is gone the same send goes through: $out_fixed" has "$(git -C "$BARE" show main:payload/skills/fixture-skill/SKILL.md 2>/dev/null)" "from widget#4"

# ---------------------------------------------------------------- 3. a scan of nothing is no pass
# The function itself, cut out of the script by name and run with the send's variables, for the two
# ways its file list can fail to exist: git could not list the clone, and a listing that found
# nothing. Each is a refusal handed back, never a clean pass over zero files (L98).
SWN="$(sed -n '/^scan_work_names(){/,/^}/p' "$SCRIPT")"
check "scan_work_names was cut from claude-sync whole" has "$SWN" 'die "$refusal"'
# With what it calls, cut out the same way (claude-config#2530): the runner it shares with the lesson
# check, the record writer it shares with the secret scan, and is_blank.
SWN_HELPERS="$(sed -n -e '/^work_names_lib(){/p' -e '/^work_names_run(){/,/^}/p' -e '/^record_send_refused(){/,/^}/p' -e '/^is_blank(){/p' "$SCRIPT")"
check "the helpers scan_work_names calls were cut from claude-sync" has "$SWN_HELPERS" 'WORK_NAMES_RC'
SWN="$SWN_HELPERS
$SWN"
run_swn(){   # $1 = SYNC_REPO  $2 = SYNC_NO_GIT -> SEND_REFUSED, or "passed"
  local SYNC_REPO="$1" PAYLOAD="$1/payload" SYNC_SELF_PAYLOAD="$ROOT/payload" SYNC_NO_GIT="$2"
  local SCAN_REFUSAL_DEFERRED=1 SEND_REFUSED="" SEND_REFUSED_FILE=""
  ( die(){ echo "DIED: $*"; exit 1; }
    eval "$SWN"
    scan_work_names
    printf '%s' "${SEND_REFUSED:-passed}" )
}
BROKEN="$WORK/broken-clone"; mkdir -p "$BROKEN/payload"
printf 'x\n' > "$BROKEN/payload/a.md"
printf 'not a gitdir\n' > "$BROKEN/.git"
out_broken="$(run_swn "$BROKEN" 0)"
check "a clone git cannot list is refused, not passed: $out_broken" has "$out_broken" "could not be listed"
EMPTY="$WORK/empty-clone"; mkdir -p "$EMPTY/payload"
out_empty="$(run_swn "$EMPTY" 1)"
check "a listing that found nothing is refused, not passed: $out_empty" has "$out_empty" "found none"
printf 'x\n' > "$EMPTY/payload/a.md"
out_one="$(run_swn "$EMPTY" 1)"
check "(control) the same clone with a clean file in it passes: $out_one" [ "$out_one" = passed ]
# The scratch file the scan makes is one the reaper sweeps (#36 in test-claude-sync.sh derives the
# same from every mktemp; this names the one this scan added).
check "the scan's scratch name is one the reaper sweeps" has "$(grep -E '^SYNC_SCRATCH_NAMES=' "$SCRIPT")" "claude-sync-work-names."

# ---------------------------------------------------------------- 4. the real project list reads
# The publish gate and the message checks read the work MacBook's project list from the global
# CLAUDE.md (claude-config#2184), and refuse every public text when it cannot be read. So an edit to
# payload/CLAUDE.md that breaks that block is caught here, before it is installed, rather than by
# every gh pr create on every Mac. Only the count is printed: the names are work repositories.
# -B: the scanner is loaded by path from lib/, and -I drops any PYTHONDONTWRITEBYTECODE handed down,
# so without it lib/__pycache__/work-names.*.pyc is left in the hooks' own lib/ (claude-config#2751).
# test-work-names.sh's #2444 check counts only its own programs' bytecode now (#2757), so the guard
# on this load is test-lib-bytecode-importers.sh.
proj_out="$(python3 -I -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("wn", sys.argv[1])
wn = importlib.util.module_from_spec(spec); spec.loader.exec_module(wn)
try:
    names, hashes = wn.work_mac_projects()
except wn.CannotTell as e:
    print("cannot tell: %s" % e); sys.exit(2)
print("projects=%d" % (len(names) + len(hashes)))
' "$SCAN" 2>&1)"; proj_rc=$?
check "the work MacBook's project list in payload/CLAUDE.md reads (exit $proj_rc): ${proj_out:0:300}" [ "$proj_rc" -eq 0 ]
proj_n=0
case "$proj_out" in projects=[0-9]*) proj_n="${proj_out#projects=}" ;; esac
check "and lists at least one project: ${proj_out:0:300}" [ "$proj_n" -ge 1 ]

# ---------------------------------------------------------------- 5. the committed project hashes
# WORK_PROJECTS holds the work MacBook's project folders as hashes since the public CLAUDE.md stopped
# listing them (claude-config#2112), so CI and the personal MacBook refuse them in public text. Every
# folder the last CLAUDE.md that listed them named must be in it, the one spelled as an organisation
# without its hyphens included (claude-config#2190), or that folder passes as a plain word everywhere
# but the work MacBook. Read from history by the scanner's own patterns, counts only. A checkout with
# no history to read says so rather than failing (L411). -B for the reason given in section 4.
hist_out="$(python3 -I -B -c '
import importlib.util, os, subprocess, sys
spec = importlib.util.spec_from_file_location("wn", sys.argv[1])
wn = importlib.util.module_from_spec(spec); spec.loader.exec_module(wn)
root = sys.argv[2]
def git(*a):
    r = subprocess.run(["git", "-C", root] + list(a), capture_output=True, text=True)
    return r.returncode, r.stdout
rc, shallow = git("rev-parse", "--is-shallow-repository")
if rc != 0 or shallow.strip() != "false":
    print("unmeasured: no full history here"); sys.exit(3)
rc, shas = git("log", "--format=%H", "HEAD", "--", "payload/CLAUDE.md")
for sha in shas.split():
    rc, text = git("show", sha + ":payload/CLAUDE.md")
    section = wn.PROJECTS_SECTION.search(text)
    block = section and wn.WORK_BLOCK.search(section.group(1))
    names = {os.path.basename(e.strip().rstrip("/")).strip().lower()
             for e in wn.ENTRY.findall(block.group(1))} - {""} if block else set()
    if names:
        missing = [n for n in names if wn.sha(n) not in wn.WORK_PROJECTS]
        print("listed=%d missing=%d at %s" % (len(names), len(missing), sha[:10]))
        sys.exit(1 if missing else 0)
print("no version of payload/CLAUDE.md in history lists the work MacBook projects"); sys.exit(1)
' "$SCAN" "$ROOT" 2>&1)"; hist_rc=$?
if [ "$hist_rc" -eq 3 ]; then
  echo "note: $hist_out, so the committed project hashes were not checked against it."
else
  check "every project the last listing named is in WORK_PROJECTS (exit $hist_rc): ${hist_out:0:300}" [ "$hist_rc" -eq 0 ]
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
