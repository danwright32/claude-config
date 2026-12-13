#!/usr/bin/env bash
# Tests for lib/write-project-list-local.sh, which writes a Mac's own projects.local.txt from the
# last version of payload/CLAUDE.md that still listed that Mac's projects (claude-config#2112).
#
# The work MacBook's projects left the public CLAUDE.md for a file on that Mac only. A pull of the
# new payload replaces that Mac's CLAUDE.md, so the list it held would be gone from the file it was
# read from. It is never gone from the repository's history, and this writer is what brings it
# back from there, so the checks below care that it takes the RIGHT version (the newest one that
# still listed something, not the newest one), that it never writes over a file that is already
# there, that it says so when history holds nothing rather than writing an empty list, and that
# what it prints carries counts and paths, never the names it moved (they are work repositories).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRITER="$DIR/lib/write-project-list-local.sh"
CHECK="$DIR/check-project-list.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.projlocal.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-write-project-list-local: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# A stand in for ~/claude-config-sync: a repository whose payload/CLAUDE.md first lists MacTwo's
# projects, then, one commit later, keeps them in the local file instead, exactly the change
# #2112 made. Its own identity and no hooks, so nothing installed on this Mac judges its commits.
REPO="$TMPROOT/repo"
mkdir -p "$REPO/payload" "$TMPROOT/here/WorkOne" "$TMPROOT/here/WorkTwo" "$TMPROOT/here/Home"
printf '# fixture instructions\n' > "$TMPROOT/here/WorkOne/CLAUDE.md"
printf '# fixture instructions\n' > "$TMPROOT/here/WorkTwo/CLAUDE.md"
printf '# fixture instructions\n' > "$TMPROOT/here/Home/CLAUDE.md"
g() { git -C "$REPO" -c user.name=fixture -c user.email=fixture@example.invalid -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
g init -q

printf '%s\n' "## Projects" "" "On MacOne:" "- \`$TMPROOT/here/Home\`" "" "On MacTwo:" \
  "- \`$TMPROOT/here/WorkOne\`: the first one" "- \`$TMPROOT/here/WorkTwo\`" "" "## Writing Style" \
  > "$REPO/payload/CLAUDE.md"
g add payload/CLAUDE.md
g commit -q -m "list both Macs"
listed_sha="$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null)"

printf '%s\n' "## Projects" "" "On MacOne:" "- \`$TMPROOT/here/Home\`" "" "On MacTwo:" \
  "- Kept on that Mac only, in its own @projects.local.txt which the sync never carries." "" \
  "## Writing Style" > "$REPO/payload/CLAUDE.md"
g add payload/CLAUDE.md
g commit -q -m "move the second Mac's list to its own file"
CURRENT="$TMPROOT/current-CLAUDE.md"
cp "$REPO/payload/CLAUDE.md" "$CURRENT"

[ -n "$listed_sha" ] && [ "$(git -C "$REPO" rev-list --count HEAD 2>/dev/null)" = "2" ] \
  || { echo "FAIL: the fixture repository could not be built"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

write() { # write <host> <out> [repo]
  PROJECT_LIST_HOST="$1" PROJECT_LIST_LOCAL_FILE="$2" PROJECT_LIST_REPO="${3:-$REPO}" bash "$WRITER" 2>&1
}

# ---------------------------------------------------------------------------
# The ordinary case: the newest commit lists nothing for MacTwo, so the one before it is used.
# ---------------------------------------------------------------------------
OUT="$TMPROOT/claude-dir/projects.local.txt"
mkdir -p "$TMPROOT/claude-dir"
out_w="$(write MacTwo "$OUT")"; code_w=$?
[ "$code_w" -eq 0 ] \
  && check "the writer writes the local file from history" ok \
  || check "the writer writes the local file from history" "exit=$code_w out=$out_w"
grep -qF -- "- \`$TMPROOT/here/WorkOne\`: the first one" "$OUT" 2>/dev/null \
  && check "and carries each entry line as it was written, description included" ok \
  || check "and carries each entry line as it was written, description included" "file=$(cat "$OUT" 2>/dev/null)"
grep -qF -- "- \`$TMPROOT/here/WorkTwo\`" "$OUT" 2>/dev/null \
  && check "and every entry, not just the first" ok \
  || check "and every entry, not just the first" "file=$(cat "$OUT" 2>/dev/null)"
grep -q "Home" "$OUT" 2>/dev/null \
  && check "and never the other machine's entries" "found MacOne's entry" \
  || check "and never the other machine's entries" ok
grep -q "$listed_sha" <<< "$out_w" \
  && check "and says which commit it took them from" ok \
  || check "and says which commit it took them from" "out=$out_w"
grep -q '2 entries' <<< "$out_w" \
  && check "and how many" ok \
  || check "and how many" "out=$out_w"
grep -q 'WorkOne\|WorkTwo' <<< "$out_w" \
  && check "and never prints a name it moved" "out=$out_w" \
  || check "and never prints a name it moved" ok
[ "$(head -1 "$OUT" 2>/dev/null)" = "Mac: MacTwo" ] \
  && check "and its first line says which Mac the list is for (#4852)" ok \
  || check "and its first line says which Mac the list is for (#4852)" "first line=$(head -1 "$OUT" 2>/dev/null)"
grep -q 'work repositories' "$OUT" 2>/dev/null \
  && check "and its header does not call every Mac's projects work repositories (#4852)" "file=$(head -4 "$OUT")" \
  || check "and its header does not call every Mac's projects work repositories (#4852)" ok
dir_listing="$(ls -A "$TMPROOT/claude-dir")"
[ "$dir_listing" = "projects.local.txt" ] \
  && check "and leaves no half written copy beside it" ok \
  || check "and leaves no half written copy beside it" "dir=$dir_listing"

# What it wrote is what the check reads: the round trip passes with both entries counted.
out_rt="$(PROJECT_LIST_FILE="$CURRENT" PROJECT_LIST_LOCAL_FILE="$OUT" PROJECT_LIST_HOST=MacTwo bash "$CHECK" 2>&1)"; code_rt=$?
[ "$code_rt" -eq 0 ] && grep -q '2 project(s)' <<< "$out_rt" \
  && check "the file it writes is read by check-project-list.sh as this machine's list" ok \
  || check "the file it writes is read by check-project-list.sh as this machine's list" "exit=$code_rt out=$out_rt"

# ---------------------------------------------------------------------------
# Run twice: the entries of a file already there are never written over, whatever it holds. A file
# that does not yet say which Mac it lists gets that one line, above everything it held, which is how
# a list written before the line existed comes to carry it (claude-config#4852); one that says is
# left exactly as it was.
# ---------------------------------------------------------------------------
printf '%s\n' "A note kept by hand." "- \`$TMPROOT/here/EditedByHand\`: edited" > "$OUT"
cp "$OUT" "$TMPROOT/before-line.txt"
out_t="$(write MacTwo "$OUT")"; code_t=$?
[ "$code_t" -eq 0 ] \
  && check "a second run is not an error" ok \
  || check "a second run is not an error" "exit=$code_t out=$out_t"
grep -q 'EditedByHand' "$OUT" && ! grep -q 'WorkOne' "$OUT" \
  && check "and never replaces the entries of a file already there" ok \
  || check "and never replaces the entries of a file already there" "file=$(cat "$OUT")"
grep -q 'already' <<< "$out_t" \
  && check "and says it was already there" ok \
  || check "and says it was already there" "out=$out_t"
[ "$(head -1 "$OUT")" = "Mac: MacTwo" ] \
  && check "a file already there that does not say which Mac it lists gets the line (#4852)" ok \
  || check "a file already there that does not say which Mac it lists gets the line (#4852)" "first line=$(head -1 "$OUT")"
[ "$(tail -n +2 "$OUT")" = "$(cat "$TMPROOT/before-line.txt")" ] \
  && check "and everything it held is below the line, unchanged (#4852)" ok \
  || check "and everything it held is below the line, unchanged (#4852)" "file=$(cat "$OUT")"
grep -q 'was added' <<< "$out_t" \
  && check "and says the line was added (#4852)" ok \
  || check "and says the line was added (#4852)" "out=$out_t"
grep -q 'EditedByHand' <<< "$out_t" \
  && check "and never prints an entry of the file" "out=$out_t" \
  || check "and never prints an entry of the file" ok
[ "$(ls -A "$TMPROOT/claude-dir")" = "projects.local.txt" ] \
  && check "and leaves no half written copy beside it (#4852)" ok \
  || check "and leaves no half written copy beside it (#4852)" "dir=$(ls -A "$TMPROOT/claude-dir")"

cp "$OUT" "$TMPROOT/before-third.txt"
out_t3="$(write MacTwo "$OUT")"; code_t3=$?
[ "$code_t3" -eq 0 ] && cmp -s "$OUT" "$TMPROOT/before-third.txt" \
  && check "a file that says which Mac it lists is left exactly as it was" ok \
  || check "a file that says which Mac it lists is left exactly as it was" "exit=$code_t3 out=$out_t3 file=$(cat "$OUT")"
grep -q 'was added' <<< "$out_t3" \
  && check "and no line is said to have been added to it" "out=$out_t3" \
  || check "and no line is said to have been added to it" ok

# A file that says it lists ANOTHER Mac's projects is left as it is and said out loud, with a code
# of its own: its entries are not this Mac's to claim.
printf '%s\n' "Mac: MacOne" "- \`$TMPROOT/here/EditedByHand\`" > "$OUT"
cp "$OUT" "$TMPROOT/before-other.txt"
out_o="$(write MacTwo "$OUT")"; code_o=$?
[ "$code_o" -eq 6 ] \
  && check "a file already there that names another Mac is its own outcome (#4852)" ok \
  || check "a file already there that names another Mac is its own outcome (#4852)" "exit=$code_o out=$out_o"
cmp -s "$OUT" "$TMPROOT/before-other.txt" \
  && check "and is left exactly as it was (#4852)" ok \
  || check "and is left exactly as it was (#4852)" "file=$(cat "$OUT")"
grep -q 'MacOne' <<< "$out_o" && grep -q 'MacTwo' <<< "$out_o" \
  && check "and the message names both Macs (#4852)" ok \
  || check "and the message names both Macs (#4852)" "out=$out_o"

# The line cannot be added (the folder refuses a new file): the list is left whole and it is said.
STUCK="$TMPROOT/stuck"
mkdir -p "$STUCK"
printf '%s\n' "- \`$TMPROOT/here/EditedByHand\`" > "$STUCK/projects.local.txt"
cp "$STUCK/projects.local.txt" "$TMPROOT/before-stuck.txt"
chmod 555 "$STUCK"
if [ -w "$STUCK" ]; then
  check "an unwritable directory can be made for the line that cannot be added (UNMEASURED, not a pass)" "the fixture directory is still writable, so the failure could not be set up"
else
  out_s="$(write MacTwo "$STUCK/projects.local.txt")"; code_s=$?
  [ "$code_s" -eq 4 ] \
    && check "a line that cannot be added exits 4 (#4852)" ok \
    || check "a line that cannot be added exits 4 (#4852)" "exit=$code_s out=$out_s"
  grep -q 'could not be added' <<< "$out_s" \
    && check "and says the line could not be added (#4852)" ok \
    || check "and says the line could not be added (#4852)" "out=$out_s"
  cmp -s "$STUCK/projects.local.txt" "$TMPROOT/before-stuck.txt" \
    && check "and the list is left whole (#4852)" ok \
    || check "and the list is left whole (#4852)" "file=$(cat "$STUCK/projects.local.txt")"
fi
chmod 755 "$STUCK"

# A file already there that cannot be read is not one that fails to say its Mac: nothing in it was
# read, so the writer says that, with a code of its own, and leaves it whole.
SHUT="$TMPROOT/shut/projects.local.txt"
mkdir -p "$TMPROOT/shut"
printf '%s\n' "- \`$TMPROOT/here/EditedByHand\`" > "$SHUT"
cp "$SHUT" "$TMPROOT/before-shut.txt"
chmod 000 "$SHUT"
if [ -r "$SHUT" ]; then
  # Root reads a file whatever its mode says, so the state cannot be set up there.
  echo "SUITE-PART-UNMEASURED the unreadable file already there cases: this user reads a file of mode 000, so a list that cannot be read could not be made."
else
  out_u="$(write MacTwo "$SHUT")"; code_u=$?
  [ "$code_u" -eq 7 ] \
    && check "a file already there that cannot be read has an exit code of its own (#4852)" ok \
    || check "a file already there that cannot be read has an exit code of its own (#4852)" "exit=$code_u out=$out_u"
  case "$out_u" in
    *"is already there and cannot be read"*"left exactly as it is"*)
      check "and the writer says it is there, cannot be read and was left as it is (#4852)" ok ;;
    *) check "and the writer says it is there, cannot be read and was left as it is (#4852)" "out=$out_u" ;;
  esac
  case "$out_u" in
    *"does not say which Mac"*|*"could not be added"*|*"could not be written"*)
      check "and it is not said to lack its Mac line or to be unwritable (#4852)" "out=$out_u" ;;
    *) check "and it is not said to lack its Mac line or to be unwritable (#4852)" ok ;;
  esac
  [ "$(grep -c . <<< "$out_u")" = "1" ] \
    && check "and that is the one line it prints (#4852)" ok \
    || check "and that is the one line it prints (#4852)" "out=$out_u"
  [ "$(ls -A "$TMPROOT/shut" | grep -c .)" = "1" ] \
    && check "and nothing is left beside it (#4852)" ok \
    || check "and nothing is left beside it (#4852)" "dir=$(ls -A "$TMPROOT/shut")"
  chmod 600 "$SHUT"
  cmp -s "$SHUT" "$TMPROOT/before-shut.txt" \
    && check "and the list is left whole (#4852)" ok \
    || check "and the list is left whole (#4852)" "file=$(cat "$SHUT")"
  # (control) made readable again, the same file gets its line.
  out_v="$(write MacTwo "$SHUT")"; code_v=$?
  [ "$code_v" -eq 0 ] && [ "$(head -1 "$SHUT")" = "Mac: MacTwo" ] \
    && check "(control) made readable again, that file gets its line (#4852)" ok \
    || check "(control) made readable again, that file gets its line (#4852)" "exit=$code_v out=$out_v"
fi
chmod 600 "$SHUT"

# ---------------------------------------------------------------------------
# A Mac whose projects the public CLAUDE.md lists today keeps no list of its own, so the writer
# refuses there and writes nothing (claude-config#4852). MacOne's block lists its project in the
# newest version of the fixture's CLAUDE.md.
# ---------------------------------------------------------------------------
PUBLIC="$TMPROOT/public/projects.local.txt"
mkdir -p "$TMPROOT/public"
out_p="$(write MacOne "$PUBLIC")"; code_p=$?
[ "$code_p" -eq 5 ] \
  && check "a Mac whose projects the public CLAUDE.md lists is refused (#4852)" ok \
  || check "a Mac whose projects the public CLAUDE.md lists is refused (#4852)" "exit=$code_p out=$out_p"
[ ! -e "$PUBLIC" ] \
  && check "and no list is written there (#4852)" ok \
  || check "and no list is written there (#4852)" "file=$(cat "$PUBLIC")"
grep -q 'keeps no list of its own' <<< "$out_p" \
  && check "and the refusal says why (#4852)" ok \
  || check "and the refusal says why (#4852)" "out=$out_p"
grep -q 'Home' <<< "$out_p" \
  && check "and never prints an entry" "out=$out_p" \
  || check "and never prints an entry" ok

# ---------------------------------------------------------------------------
# What it writes is what the work name guard reads (claude-config#4852): the list it writes for the
# work MacBook is read by lib/work-names.py as work names, and the one it writes for the personal
# MacBook is not, with the scanner saying why. Every name is invented. gh is a stand in answering
# only the work repository list.
# ---------------------------------------------------------------------------
E2E="$TMPROOT/e2e"
BOTH="$E2E/repo"
BOTH_LIST="$BOTH/payload/CLAUDE.md"
mkdir -p "$BOTH/payload" "$E2E/work" "$E2E/personal" "$E2E/bin" "$E2E/home"
g2() { git -C "$BOTH" -c user.name=fixture -c user.email=fixture@example.invalid -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
g2 init -q
printf '%s\n' "## Projects" "" "On Daniels-MacBook-Pro-2 (personal MacBook):" "- \`~/Apps/home-ledger\`: a personal project" "" \
  "On Dans-MacBook-Pro:" "- \`~/Apps/Lanternwick\`: a work app" "" "## Writing Style" > "$BOTH_LIST"
g2 add payload/CLAUDE.md
g2 commit -q -m "list both Macs"
printf '%s\n' "## Projects" "" "On Daniels-MacBook-Pro-2 (personal MacBook):" \
  "- Its projects are listed in that Mac's own projects.local.txt, which the sync never carries." "" \
  "On Dans-MacBook-Pro:" "- Its projects are work repositories, so they are listed in that Mac's own @projects.local.txt instead." "" \
  "## Writing Style" > "$BOTH_LIST"
g2 add payload/CLAUDE.md
g2 commit -q -m "keep each Mac's list in its own file"
cp "$BOTH_LIST" "$E2E/work/CLAUDE.md"
cp "$BOTH_LIST" "$E2E/personal/CLAUDE.md"
printf '%s\n' '#!/usr/bin/env bash' 'case "$*" in' \
  '  *contents/repos.json*) printf "%s\n" "{\"repos\":[{\"owner\":\"Globex-Corp\",\"name\":\"halcyon\"}]}"; exit 0 ;;' \
  '  "auth status"*) printf "%s\n" "{\"hosts\":{\"github.com\":[]}}"; exit 0 ;;' \
  'esac' 'echo "fake gh: unexpected call: $*" >&2' 'exit 1' > "$E2E/bin/gh"
chmod 755 "$E2E/bin/gh"
OTHER_HASH="$(printf '%s' "nothing-named-this" | shasum -a 256 | cut -d' ' -f1)"
guard_reads() { # guard_reads <CLAUDE.md> <a line of text> -> the scanner's output, its exit code
  printf 'commit 1a2b3c4\0%s\n' "$2" | PATH="$E2E/bin:$PATH" HOME="$E2E/home" HOOK_TESTS_RUNNING=1 \
    WORK_NAMES_PROJECT_LIST="$1" WORK_NAMES_PROJECT_HASHES="$OTHER_HASH" \
    python3 "$DIR/lib/work-names.py" --texts0-from - --work-repos 2>&1
}
if ! command -v python3 >/dev/null 2>&1 || ! command -v node >/dev/null 2>&1 \
  || [ "$(git -C "$BOTH" rev-list --count HEAD 2>/dev/null)" != "2" ]; then
  check "the writer's list can be handed to the work name scanner (UNMEASURED, not a pass)" "python3 or node is not on PATH, or the fixture repository could not be built"
else
  out_ww="$(write Dans-MacBook-Pro "$E2E/work/projects.local.txt" "$BOTH")"; code_ww=$?
  out_gw="$(guard_reads "$E2E/work/CLAUDE.md" "from the Lanternwick checkout")"; code_gw=$?
  [ "$code_ww" -eq 0 ] && [ "$code_gw" -eq 1 ] \
    && check "the list written for the work MacBook is read by the work name guard as work names (#4852)" ok \
    || check "the list written for the work MacBook is read by the work name guard as work names (#4852)" "writer exit=$code_ww out=$out_ww; scanner exit=$code_gw out=$out_gw"
  out_wp="$(write Daniels-MacBook-Pro-2 "$E2E/personal/projects.local.txt" "$BOTH")"; code_wp=$?
  out_gp="$(guard_reads "$E2E/personal/CLAUDE.md" "the home-ledger notes")"; code_gp=$?
  [ "$code_wp" -eq 0 ] && [ "$code_gp" -eq 0 ] \
    && check "the list written for the personal MacBook is not read as work names (#4852)" ok \
    || check "the list written for the personal MacBook is not read as work names (#4852)" "writer exit=$code_wp out=$out_wp; scanner exit=$code_gp out=$out_gp"
  grep -q 'which is not the work MacBook' <<< "$out_gp" \
    && check "and the scanner says the list is another Mac's (#4852)" ok \
    || check "and the scanner says the list is another Mac's (#4852)" "out=$out_gp"
fi

# ---------------------------------------------------------------------------
# The two readers of a list's "Mac:" line agree (claude-config#4852). pl_list_mac in
# lib/project-list.sh is the one the check and the writer use, and list_mac in lib/work-names.py is
# the work name guard's. Each is handed the same bytes and must give the same answer, which is also
# the answer written here: a name, none (no line says), or several (the lines do not name one Mac).
# The scanner's reader is reached through the scanner itself, by the sentence it gives for a list
# it does not read, so the file is opened as a real run opens it. The name is an invented Mac's,
# since the scanner says nothing of a list that names the work MacBook.
#
# Two shapes are left out because the readers differ on them: line ends that are a lone carriage
# return (the scanner reads the name, pl_list_mac says several) and a control character inside the
# name (the scanner says several, pl_list_mac gives the name).
# ---------------------------------------------------------------------------
shell_says() { # shell_says <list>
  local name rc
  name="$(bash -c '. "$1" || exit 7; pl_list_mac' reader "$DIR/lib/project-list.sh" < "$1" 2>/dev/null)"; rc=$?
  case "$rc" in
    0) printf 'name %s' "$name" ;;
    1) printf 'none' ;;
    2) printf 'several' ;;
    *) printf 'no answer (exit %s)' "$rc" ;;
  esac
}
scanner_says() { # scanner_says <folder holding a CLAUDE.md and the list beside it>
  local out
  out="$(guard_reads "$1/CLAUDE.md" "nothing in this line is a name")"
  case "$out" in
    *'has no "Mac:" line'*) printf 'none' ;;
    *'do not name one Mac'*) printf 'several' ;;
    *'says it lists the projects of '*)
      out="${out#*says it lists the projects of }"
      printf 'name %s' "${out%%, which is not the work MacBook*}" ;;
    *) printf 'no answer (%s)' "$out" ;;
  esac
}
agree_n=0
agree() { # agree <what the list holds> <the answer both must give> <the list, as a printf format>
  local d shell scanner
  agree_n=$((agree_n + 1))
  d="$E2E/agree/$agree_n"
  mkdir -p "$d"
  cp "$BOTH_LIST" "$d/CLAUDE.md"
  # shellcheck disable=SC2059  # the format is the fixture: its escapes are the bytes under test
  printf -- "$3" > "$d/projects.local.txt"
  if ! grep -q 'Lanternwick' "$d/projects.local.txt"; then
    check "the list for \"$1\" could be written (UNMEASURED, not a pass)" "the fixture holds no entry, so neither reader was asked"
    return
  fi
  shell="$(shell_says "$d/projects.local.txt")"
  scanner="$(scanner_says "$d")"
  [ "$shell" = "$2" ] && [ "$scanner" = "$2" ] \
    && check "both readers of the Mac line say \"$2\" for $1 (#4852)" ok \
    || check "both readers of the Mac line say \"$2\" for $1 (#4852)" "pl_list_mac: $shell; the scanner: $scanner"
}
if ! command -v python3 >/dev/null 2>&1 || ! command -v node >/dev/null 2>&1 || [ ! -f "$BOTH_LIST" ]; then
  check "the two readers of the Mac line can be compared (UNMEASURED, not a pass)" "python3 or node is not on PATH, or the fixture list could not be built"
else
  agree "a list with no Mac line" "none" '- `~/Apps/Lanternwick`\n'
  agree "one line" "name Juniper-Mac" 'Mac: Juniper-Mac\n- `~/Apps/Lanternwick`\n'
  agree "the same line twice" "name Juniper-Mac" 'Mac: Juniper-Mac\nMac: Juniper-Mac\n- `~/Apps/Lanternwick`\n'
  agree "two lines that differ" "several" 'Mac: Juniper-Mac\nMac: Hazel-Mac\n- `~/Apps/Lanternwick`\n'
  agree "a line with no value" "several" 'Mac:\n- `~/Apps/Lanternwick`\n'
  agree "a line whose value is only spaces" "several" 'Mac:   \n- `~/Apps/Lanternwick`\n'
  agree "a good line beside one with no value" "several" 'Mac: Juniper-Mac\nMac:\n- `~/Apps/Lanternwick`\n'
  agree "a value of two words" "several" 'Mac: Juniper Mac\n- `~/Apps/Lanternwick`\n'
  agree "spaces and a tab around the value" "name Juniper-Mac" 'Mac:   Juniper-Mac \t \n- `~/Apps/Lanternwick`\n'
  agree "no space after the colon" "name Juniper-Mac" 'Mac:Juniper-Mac\n- `~/Apps/Lanternwick`\n'
  agree "CRLF line ends" "name Juniper-Mac" 'Mac: Juniper-Mac\r\n- `~/Apps/Lanternwick`\r\n'
  agree "the key not at the start of its line" "none" ' Mac: Juniper-Mac\n# Mac: Juniper-Mac\nthe Mac: Juniper-Mac\n- `~/Apps/Lanternwick`\n'
  agree "the key in lower case" "none" 'mac: Juniper-Mac\n- `~/Apps/Lanternwick`\n'
  agree "the line last, with no line end" "name Juniper-Mac" '- `~/Apps/Lanternwick`\nMac: Juniper-Mac'
fi

# ---------------------------------------------------------------------------
# Nothing to take: refused, and no file, so the check goes on saying the list is missing.
# ---------------------------------------------------------------------------
NONE="$TMPROOT/none/projects.local.txt"
mkdir -p "$TMPROOT/none"
out_n="$(write MacThree "$NONE")"; code_n=$?
[ "$code_n" -eq 3 ] \
  && check "a machine no version of the file ever listed is refused" ok \
  || check "a machine no version of the file ever listed is refused" "exit=$code_n out=$out_n"
[ ! -e "$NONE" ] \
  && check "and no empty file is written in its place" ok \
  || check "and no empty file is written in its place" "file=$(cat "$NONE")"

out_r="$(write MacTwo "$NONE" "$TMPROOT/no-such-repo")"; code_r=$?
[ "$code_r" -eq 2 ] \
  && check "a repository that is not there is refused" ok \
  || check "a repository that is not there is refused" "exit=$code_r out=$out_r"
grep -q 'no-such-repo' <<< "$out_r" \
  && check "and named" ok \
  || check "and named" "out=$out_r"
[ ! -e "$NONE" ] \
  && check "and nothing is written" ok \
  || check "and nothing is written" "file=$(cat "$NONE")"

# ---------------------------------------------------------------------------
# The file cannot be written (exit 4): history holds the list, but the write fails. Two ways it
# fails, each leaving nothing behind and saying so (claude-config#2297).
# ---------------------------------------------------------------------------
# One: the directory is unwritable, so not even the temporary file can be created.
LOCKED="$TMPROOT/locked"
mkdir -p "$LOCKED"
chmod 555 "$LOCKED"
if [ -w "$LOCKED" ]; then
  check "an unwritable directory can be made for the exit 4 check (UNMEASURED, not a pass)" "the fixture directory is still writable, so the failure could not be set up"
else
  out_u="$(write MacTwo "$LOCKED/projects.local.txt")"; code_u=$?
  [ "$code_u" -eq 4 ] \
    && check "a list that cannot be written into its directory exits 4" ok \
    || check "a list that cannot be written into its directory exits 4" "exit=$code_u out=$out_u"
  grep -q 'could not be written' <<< "$out_u" && grep -qF -- "$LOCKED/projects.local.txt" <<< "$out_u" \
    && check "and says which file could not be written" ok \
    || check "and says which file could not be written" "out=$out_u"
  [ ! -e "$LOCKED/projects.local.txt" ] \
    && check "and no list is left in its place" ok \
    || check "and no list is left in its place" "file=$(cat "$LOCKED/projects.local.txt")"
  locked_listing="$(ls -A "$LOCKED")"
  [ -z "$locked_listing" ] \
    && check "and no temporary file is left beside it" ok \
    || check "and no temporary file is left beside it" "dir=$locked_listing"
fi
chmod 755 "$LOCKED"

# Two: the temporary file is written in full and the move into place fails. A mv that always
# refuses stands in for a full disk or a lost directory, and is the case where the cleanup has a
# real file to remove.
SHIM="$TMPROOT/shim"
FAILMV="$TMPROOT/failmv"
mkdir -p "$SHIM" "$FAILMV"
printf '#!/bin/sh\nexit 1\n' > "$SHIM/mv"
chmod 755 "$SHIM/mv"
out_m="$(PATH="$SHIM:$PATH" write MacTwo "$FAILMV/projects.local.txt")"; code_m=$?
[ "$code_m" -eq 4 ] \
  && check "a move into place that fails exits 4" ok \
  || check "a move into place that fails exits 4" "exit=$code_m out=$out_m"
grep -q 'could not be written' <<< "$out_m" \
  && check "and says the file could not be written" ok \
  || check "and says the file could not be written" "out=$out_m"
[ ! -e "$FAILMV/projects.local.txt" ] \
  && check "and no list is left in its place after a failed move" ok \
  || check "and no list is left in its place after a failed move" "file=$(cat "$FAILMV/projects.local.txt")"
failmv_listing="$(ls -A "$FAILMV")"
[ -z "$failmv_listing" ] \
  && check "and the temporary file it had already written is removed" ok \
  || check "and the temporary file it had already written is removed" "dir=$failmv_listing"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
