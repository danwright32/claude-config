#!/usr/bin/env bash
# The work names check for GitHub writes made inside a script (claude-config#2183).
#
# On 2026-11-03 a scrub made 239 GitHub edits as gh calls inside a Python script. The publish gate
# (check-work-names-publish.sh) judges the Bash command the hook sees, which was a python command,
# so it judged none of them. This suite holds the three parts that close that:
#   1. bin/gh, the guard put first on a session's PATH: every gh a script runs reaches it, and it
#      judges the real text with the publish gate's own rule before the real gh runs. A refusal stops
#      the write and fails the call; a clean or private write, and every read, runs the real gh with
#      its exit code and its standard input unchanged. It never names the name it matched, since a
#      script's error output can land in a log.
#   2. gh-guard-path.sh, the SessionStart hook that puts it there through CLAUDE_ENV_FILE, and says
#      so when it cannot.
#   3. The command hook, in a session whose PATH does not carry the guard (every session already
#      running when this ships): it judges exactly what it judged before, refusing nothing new, and
#      says once in that session that gh writes made inside scripts are not checked until a new
#      session starts. Refusing those scripts instead would stop every merge on both Macs, since
#      merge-when-ready.sh is one, until each session restarted. A guarded session hears nothing.
#
# Every name here is invented. This repository is public, and no work organisation or repository name
# belongs in this file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$HERE/check-work-names-publish.sh"
GUARD="$HERE/bin/gh"
GUARD_BIN="$HERE/bin"
. "$HERE/lib/suite-deadline.sh" || {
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

for tool in python3 shasum jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

_tmp="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${_tmp%/}/work-names-scripts.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
BIN="$WORK/bin"; mkdir -p "$BIN"
HOMEDIR="$WORK/home"; mkdir -p "$HOMEDIR"
CALLS="$WORK/gh-calls"
LIST="$WORK/list.json"
VIS="$WORK/visibility"
STDIN_SAVE="$WORK/stdin-seen"
CO="$WORK/checkout"; mkdir -p "$CO/sub"
ENVDIR="$WORK/session-env"; mkdir -p "$ENVDIR"
NOTICED="$WORK/noticed"

# A fake gh: two signed in accounts, a visibility table, the work repository list, and any other call
# recorded as a POST, with what it read on standard input saved, exiting FAKE_POST_RC. Run with FAKE_RUNS
# as its first word, it starts FAKE_RUNS_CMD with the PATH it was given, as the real gh starts a shell
# alias's command, an extension, a pager, an editor or git (measured on gh 2.89.0: a shell alias and
# an extension both get gh's own PATH unchanged, claude-config#2207).
cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
printf '%s|%s\n' "${GH_TOKEN:-}" "$*" >> "$FAKE_CALLS"
if [ -n "${FAKE_RUNS:-}" ] && [ "${1:-}" = "$FAKE_RUNS" ]; then
  printf 'RAN|%s\n' "$FAKE_RUNS_CMD" >> "$FAKE_CALLS"
  exec sh -c "$FAKE_RUNS_CMD"
fi
case "$1 $2" in
  "auth status")
    printf '{"hosts":{"github.com":[{"login":"alice","active":true,"state":"success"}]}}\n'
    exit 0 ;;
  "auth token")
    printf 'tok-alice\n'; exit 0 ;;
  "alias list")
    [ -f "$FAKE_ALIASES" ] || { echo "failed to read the config file" >&2; exit 1; }
    cat "$FAKE_ALIASES"; exit 0 ;;
  "repo view")
    slug=""
    [ "$3" != "--json" ] && slug="$3"
    [ -n "$slug" ] || slug="${GH_REPO:-$(cat "$PWD/.fake-default" 2>/dev/null)}"
    want="$(tr '[:upper:]' '[:lower:]' <<<"$slug")"
    while read -r s v; do
      [ "$(tr '[:upper:]' '[:lower:]' <<<"$s")" = "$want" ] || continue
      printf '{"nameWithOwner":"%s","visibility":"%s"}\n' "$s" "$v"; exit 0
    done < "$FAKE_VIS"
    echo "GraphQL: Could not resolve to a Repository with the name '$slug'." >&2; exit 1 ;;
  "api -H")
    case "$*" in *contents/repos.json*)
      [ -f "$FAKE_LIST" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
      cat "$FAKE_LIST"; exit 0 ;;
    esac ;;
  "api graphql")
    # What a repository's default branch holds at .github/expected-visibility, as GitHub's GraphQL
    # API hands it over (claude-config#3582): a file saying public for a repository FAKE_DECLARED
    # lists, one saying nothing this can understand for one FAKE_GARBLED lists, no such file for
    # any other.
    o=""; n=""
    for a in "$@"; do case "$a" in owner=*) o="${a#owner=}" ;; name=*) n="${a#name=}" ;; esac; done
    object=null
    if grep -qix "$o/$n" "${FAKE_DECLARED:-/dev/null}" 2>/dev/null; then
      object='{"__typename":"Blob","text":"public\n","isBinary":false,"isTruncated":false}'
    elif grep -qix "$o/$n" "${FAKE_GARBLED:-/dev/null}" 2>/dev/null; then
      object='{"__typename":"Blob","text":"sometimes\n","isBinary":false,"isTruncated":false}'
    fi
    printf '{"data":{"repository":{"nameWithOwner":"%s/%s","object":%s}}}\n' "$o" "$n" "$object"; exit 0 ;;
esac
for a in "$@"; do
  case "$a" in -|--input=-|*=@-) cat > "$FAKE_STDIN_SAVE" ;; esac
done
printf 'POST|%s\n' "$*" >> "$FAKE_CALLS"
echo "fake gh ran: $*"
exit "${FAKE_POST_RC:-0}"
SH
chmod +x "$BIN/gh"

printf '%s\n' '{"tokenByOwner":{"Acme-Corp":"X"},"repos":[{"owner":"Acme-Corp","name":"acme-widgets","label":"widgets"},{"owner":"Acme-Corp","name":"zephyr","label":"Zephyr"}]}' > "$LIST"
printf 'danwright-test/public-notes PUBLIC\ndanwright-test/private-notes PRIVATE\n' > "$VIS"
printf 'danwright-test/public-notes' > "$CO/.fake-default"
FAKE_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
PROJECTS="$WORK/CLAUDE.md"
printf '%s' '## Projects

On Dans-MacBook-Pro:
- `~/Apps/Quillfeather`: Next.js

## Writing Style
' > "$PROJECTS"

fixture_env(){   # the environment every run shares, then the command
  # The scanner reads the invented hashes and project list only under the test marker
  # (claude-config#2231), which the runner exports; it is set here too, so this suite run on its own
  # judges the same names.
  env HOOK_TESTS_RUNNING=1 HOME="$HOMEDIR" FAKE_CALLS="$CALLS" FAKE_LIST="$LIST" FAKE_VIS="$VIS" FAKE_STDIN_SAVE="$STDIN_SAVE" \
    WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" WORK_NAMES_PROJECT_LIST="$PROJECTS" WN_SESSION_ENV_DIR="$ENVDIR" \
    WN_SCRIPTS_NOTICE_DIR="$NOTICED" FAKE_ALIASES="$ALIAS_SRC" FAKE_DECLARED="$WORK/declared" \
    FAKE_GARBLED="$WORK/garbled" "$@"
}

# The aliases, in the form gh alias list prints them (measured on gh 2.89.0 with invented aliases).
ALIASES="$WORK/aliases"
ALIAS_SRC="$ALIASES"
printf '%s\n' 'cm: issue comment $1 --repo danwright-test/public-notes --body "$2"' 'co: pr checkout' 'lv: pr view' \
  'ml: |-' '    issue comment 5 --repo danwright-test/public-notes --body "line one' '    the zephyr board"' \
  "sx: '!python3 inner.py'" 'vx: notely' 'vz: ext exec notely' \
  'd1: issue comment 5 --repo danwright-test/public-notes --body "$1"' 'd2: d1' \
  'pp: api graphql --input -' 'ppq: api graphql --input=-' 'ppf: api graphql -F query=@-' \
  'ppn: api graphql --input=body.json' 'gq: api graphql' 'gi: api graphql --input=$1' \
  'gj: api graphql $1-' > "$ALIASES"

# ================================================================ 1. the guard on PATH
guard(){   # $1 = a python script body run with the guard first on PATH; output in out, code in rc
  : > "$CALLS"; rm -f "$STDIN_SAVE"
  printf '%s\n' "$1" > "$CO/scrub.py"
  out="$(cd "$CO" && fixture_env PATH="$GUARD_BIN:$BIN:$PATH" python3 scrub.py 2>&1)"; rc=$?
}
not_posted(){ ! grep -q '^POST|' "$CALLS"; }

check "the guard is an executable file" [ -x "$GUARD" ]

guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "seen in acme-widgets"])
sys.exit(r.returncode)'
check "a comment a script posts to a public repository naming a work repository is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "and the real gh never posts it" not_posted
check "and says why: $out" has "$out" "WORK NAME IN PUBLIC TEXT"
check "and withholds the name it matched, since a script's output can land in a log: $out" lacks "$out" "acme-widgets"
check "and the gate's own reads reached the real gh, not the guard again" has "$(cat "$CALLS")" "repo view"

guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "a work repository showed it"])
sys.exit(r.returncode)'
check "(control) a clean comment from a script posts through the real gh: rc=$rc $out" [ "$rc" -eq 0 ]
check "with its arguments unchanged" has "$(cat "$CALLS")" "POST|issue comment 5 --repo danwright-test/public-notes --body a work repository showed it"

FAKE_POST_RC=4 guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "clean"])
sys.exit(r.returncode)'
check "the real gh's own failure comes back as its exit code, not the guard's: rc=$rc" [ "$rc" -eq 4 ]

# claude-config#4852: the personal MacBook's own projects.local.txt lists the repository its posts
# go to, and is not a list of work names. A script's post there goes through, and the guard adds
# nothing to the call's error output, which a script may capture together with gh's own answer.
PROJECTS_KEPT="$PROJECTS"
mkdir -p "$WORK/local-list"
PROJECTS="$WORK/local-list/CLAUDE.md"
printf '%s' '## Projects

On Daniels-MacBook-Pro-2 (personal MacBook):
- Its projects are listed in that Mac'"'"'s own projects.local.txt, which the sync never carries.

On Dans-MacBook-Pro:
- Its projects are work repositories, so they are listed in that Mac'"'"'s own @projects.local.txt instead.

## Writing Style
' > "$PROJECTS"
CAPTURED_POST='import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "clean"], capture_output=True, text=True)
sys.stdout.write("OUT[" + r.stdout.strip() + "]ERR[" + r.stderr.strip() + "]")
sys.exit(r.returncode)'
printf 'Mac: Daniels-MacBook-Pro-2\n- `~/Apps/public-notes`: this repository\n' > "$WORK/local-list/projects.local.txt"
guard "$CAPTURED_POST"
check "#4852 with the personal MacBook's list, a script's post to that repository goes through: rc=$rc $out" [ "$rc" -eq 0 ]
check "#4852 and is posted by the real gh" has "$(cat "$CALLS")" "POST|issue comment 5 --repo danwright-test/public-notes --body clean"
check "#4852 and the guard writes nothing into the call's error output: $out" has "$out" "]ERR[]"
printf -- '- `~/Apps/public-notes`: this repository\n' > "$WORK/local-list/projects.local.txt"
WORK_NAMES_HOST=Daniels-MacBook-Pro-2 guard "$CAPTURED_POST"
check "#4852 with a list that does not say which Mac it lists, the same post goes through: rc=$rc $out" [ "$rc" -eq 0 ]
check "#4852 and the guard writes nothing into the call's error output there either: $out" has "$out" "]ERR[]"
printf 'Mac: Dans-MacBook-Pro\n- `~/Apps/Lanternwick`: a work app\n' > "$WORK/local-list/projects.local.txt"
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "from the Lanternwick checkout"])
sys.exit(r.returncode)'
check "#4852 (control) the work MacBook's list is read by the guard on gh, and a project on it refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#4852 and never posted" not_posted
printf -- '- `~/Apps/Lanternwick`: a work app\n' > "$WORK/local-list/projects.local.txt"
WORK_NAMES_HOST=Dans-MacBook-Pro guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "from the Lanternwick checkout"])
sys.exit(r.returncode)'
check "#4852 on the work MacBook the guard on gh reads a list with no line, and refuses a project only it holds: rc=$rc $out" [ "$rc" -ne 0 ]
check "#4852 and never posted" not_posted
rm -f "$WORK/local-list/projects.local.txt"
PROJECTS="$PROJECTS_KEPT"

guard 'import subprocess, sys
r = subprocess.run(["gh", "api", "-X", "PATCH", "repos/danwright-test/public-notes/issues/7", "-f", "body=the Zephyr board"])
sys.exit(r.returncode)'
check "a gh api edit of an issue body naming one is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted

guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "edit", "7", "--repo", "danwright-test/public-notes", "--body-file", "-"], input=b"Notes from acme-hq\n")
sys.exit(r.returncode)'
check "a body a script sends on standard input is read and judged: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted

guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "edit", "7", "--repo", "danwright-test/public-notes", "--body-file", "-"], input=b"Clean notes\n")
sys.exit(r.returncode)'
check "(control) a clean body on standard input posts: rc=$rc $out" [ "$rc" -eq 0 ]
check "and the real gh reads the same bytes the script sent" [ "$(cat "$STDIN_SAVE" 2>/dev/null)" = "Clean notes" ]

# claude-config#4606: gh api is told to read standard input in each spelling lib/gh-stdin-words.txt
# lists, and a body a script sends in any of them is read and judged, then handed to the real gh as
# the same bytes.
api_stdin(){   # $1 = the words that tell gh api to read standard input, as python strings ; $2 = the body
  guard 'import subprocess, sys
r = subprocess.run(["gh", "api", "-X", "POST", "repos/danwright-test/public-notes/issues/7/comments", '"$1"'], input=b"'"$2"'\n")
sys.exit(r.returncode)'
}
for form in '"--input", "-"' '"--input=-"' '"-F", "body=@-"'; do
  api_stdin "$form" "Notes from acme-hq"
  check "#4606 a body a script sends gh api on standard input, spelled $form, is read and judged: rc=$rc $out" [ "$rc" -ne 0 ]
  check "#4606 and never posted ($form)" not_posted
  check "#4606 and says why ($form): $out" has "$out" "WORK NAME IN PUBLIC TEXT"
  api_stdin "$form" "Clean notes"
  check "#4606 (control) a clean body on standard input, spelled $form, posts: rc=$rc $out" [ "$rc" -eq 0 ]
  check "#4606 and the real gh reads the same bytes the script sent ($form)" [ "$(cat "$STDIN_SAVE" 2>/dev/null)" = "Clean notes" ]
done

# claude-config#2909: a body file's path is not posted, so a notes folder named after a work project
# does not refuse it; its text still does, and a file that cannot be read is refused for that.
mkdir -p "$CO/notes/acme-widgets"
printf 'Clean notes\n' > "$CO/notes/acme-widgets/clean.md"
printf 'Notes from the zephyr board\n' > "$CO/notes/acme-widgets/named.md"
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "create", "--repo", "danwright-test/public-notes", "--title", "x", "--body-file", "notes/acme-widgets/clean.md"])
sys.exit(r.returncode)'
check "#2909 a clean body file in a folder named after a work repository posts through the guard: rc=$rc $out" [ "$rc" -eq 0 ]
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "create", "--repo", "danwright-test/public-notes", "--title", "x", "--body-file", "notes/acme-widgets/named.md"])
sys.exit(r.returncode)'
check "#2909 the same folder with a body naming one is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2909 and never posted" not_posted
check "#2909 withholding the file's path, which names one too: $out" lacks "$out" "acme-widgets"
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "create", "--repo", "danwright-test/public-notes", "--title", "x", "--body-file", "notes/acme-widgets/nowhere.md"])
sys.exit(r.returncode)'
check "#2909 a body file the guard cannot read is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2909 saying it could not be read: $out" has "$out" "could not be read"
check "#2909 and withholding its path, which can hold the name: $out" lacks "$out" "acme-widgets"

guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/private-notes", "--body", "acme-widgets"])
sys.exit(r.returncode)'
check "a private repository passes: rc=$rc $out" [ "$rc" -eq 0 ]
check "#3582 after its declaration was looked for on GitHub" grep -q 'api graphql' "$CALLS"

# A private repository that declares itself public is judged by the guard as by the command hook
# (claude-config#3582): the write a script makes is refused before it runs.
printf 'danwright-test/meant-public PRIVATE\ndanwright-test/garbled PRIVATE\n' >> "$VIS"
printf 'danwright-test/meant-public\n' > "$WORK/declared"
printf 'danwright-test/garbled\n' > "$WORK/garbled"
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/meant-public", "--body", "seen in acme-widgets"])
sys.exit(r.returncode)'
check "#3582 a script's comment naming a work repository, to a private repository that declares itself public, is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#3582 and never posted" not_posted
check "#3582 it says the repository's own declaration is why: $out" has "$out" "expected-visibility"
check "#3582 and withholds the name, as the guard does: $out" lacks "$out" "acme-widgets"
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/meant-public", "--body", "nothing to see"])
sys.exit(r.returncode)'
check "#3582 (control) clean text to it is posted: rc=$rc $out" [ "$rc" -eq 0 ]
check "#3582 (control) by the real gh" grep -q '^POST|' "$CALLS"
guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/garbled", "--body", "nothing to see"])
sys.exit(r.returncode)'
check "#3582 a declaration that cannot be understood refuses a script's write, whatever its text: rc=$rc $out" [ "$rc" -ne 0 ]
check "#3582 and never posted" not_posted
check "#3582 saying it could not tell: $out" has "$out" "could not tell"

guard 'import subprocess, sys
r = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/nowhere", "--body", "clean"])
sys.exit(r.returncode)'
check "a repository whose visibility cannot be read is refused, never passed: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted

guard 'import subprocess, sys
r = subprocess.run(["gh", "release", "list"])
sys.exit(r.returncode)'
check "a gh command that writes no public text runs the real gh at once: rc=$rc" [ "$rc" -eq 0 ]
check "and asks GitHub nothing first" [ "$(grep -c -v '^POST|' "$CALLS")" = "1" ]

# gh aliases: judged as the command they expand to.
guard 'import subprocess, sys
r = subprocess.run(["gh", "cm", "5", "seen in acme-widgets"])
sys.exit(r.returncode)'
check "an alias a script runs that expands to a comment naming a work repository is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted
check "and says it went through the alias: $out" has "$out" "gh alias cm"
check "and withholds the name: $out" lacks "$out" "acme-widgets"
guard 'import subprocess, sys
r = subprocess.run(["gh", "ml"])
sys.exit(r.returncode)'
check "an alias written as a block over several lines is read and judged: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted
guard 'import subprocess, sys
r = subprocess.run(["gh", "lv", "5"])
sys.exit(r.returncode)'
check "(control) an alias to a read only command runs the real gh: rc=$rc $out" [ "$rc" -eq 0 ]
check "with the alias as the script wrote it, for gh to expand" has "$(cat "$CALLS")" "POST|lv 5"
ALIAS_SRC="$WORK/no-such-aliases"
guard 'import subprocess, sys
r = subprocess.run(["gh", "cm", "5", "clean"])
sys.exit(r.returncode)'
check "a word that could be an alias, when the aliases cannot be read, is refused as cannot tell: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted
check "and says the aliases could not be read: $out" has "$out" "aliases could not be read"
guard 'import subprocess, sys
r = subprocess.run(["gh", "pr", "view", "5"])
sys.exit(r.returncode)'
check "(control) gh's own commands still run when the aliases cannot be read: rc=$rc $out" [ "$rc" -eq 0 ]
ALIAS_SRC="$ALIASES"

# What an alias runs, as the guard on gh asks it for the merge gates before this judge
# (claude-config#4360): the same reader's answer, as the command a shell would be typed.
alias_of(){ (cd "$CO" && fixture_env PATH="$BIN:$PATH" python3 "$HERE/work_names_publish_gate.py" --alias -- "$@" 2>&1); }
check "#4360 a plain alias is the gh command it runs, with the arguments after it: $(alias_of co 5)" \
  [ "$(alias_of co 5)" = $'plain\nco\n-\ngh pr checkout 5' ]
check "#4360 a placeholder takes its argument, as one word: $(alias_of cm 5 'two words')" \
  [ "$(alias_of cm 5 'two words')" = $'plain\ncm\n-\ngh issue comment 5 --repo danwright-test/public-notes --body \'two words\'' ]
check "#4360 a shell alias is sh -c with its text, and its arguments stand after --: $(alias_of sx a 'b c')" \
  [ "$(alias_of sx a 'b c')" = $'shell\nsx\n-\nsh -c \'python3 inner.py\' -- a \'b c\'' ]
check "#4360 a shell alias given no arguments is sh -c with its text alone: $(alias_of sx)" \
  [ "$(alias_of sx)" = $'shell\nsx\n-\nsh -c \'python3 inner.py\'' ]
check "#4360 a plain alias whose own words read standard input says so: $(alias_of pp)" \
  [ "$(alias_of pp)" = $'plain\npp\nstdin\ngh api graphql --input -' ]
check "#4360 and so does one that writes the flag and the dash as one word: $(alias_of ppq)" \
  [ "$(alias_of ppq)" = $'plain\nppq\nstdin\ngh api graphql --input=-' ]
check "#4360 and one whose field reads it: $(alias_of ppf)" \
  [ "$(alias_of ppf)" = $'plain\nppf\nstdin\ngh api graphql -F query=@-' ]
check "#4360 (control) a plain alias whose --input names a file does not: $(alias_of ppn)" \
  [ "$(alias_of ppn)" = $'plain\nppn\n-\ngh api graphql --input=body.json' ]
# gh runs an alias with the call's own arguments after it, so standard input spelled there is
# read by the command the alias runs as much as when the alias spells it.
check "#4360 a plain alias handed --input - after it reads standard input: $(alias_of gq --input -)" \
  [ "$(alias_of gq --input -)" = $'plain\ngq\nstdin\ngh api graphql --input -' ]
check "#4360 and handed --input=-: $(alias_of gq --input=-)" \
  [ "$(alias_of gq --input=-)" = $'plain\ngq\nstdin\ngh api graphql --input=-' ]
check "#4360 and handed a field that reads it: $(alias_of gq -F query=@-)" \
  [ "$(alias_of gq -F query=@-)" = $'plain\ngq\nstdin\ngh api graphql -F query=@-' ]
check "#4360 and one whose placeholder is filled with the dash: $(alias_of gi -)" \
  [ "$(alias_of gi -)" = $'plain\ngi\nstdin\ngh api graphql --input=-' ]
check "#4360 and one whose placeholder makes the spelling with the alias's own text: $(alias_of gj --input=)" \
  [ "$(alias_of gj --input=)" = $'plain\ngj\nstdin\ngh api graphql --input=-' ]
check "#4360 (control) the same alias handed a file's name does not: $(alias_of gq --input body.json)" \
  [ "$(alias_of gq --input body.json)" = $'plain\ngq\n-\ngh api graphql --input body.json' ]
check "#4360 one of gh's own commands is no alias: $(alias_of pr view 5)" [ "$(alias_of pr view 5)" = $'none\n\n-' ]
check "#4360 a first word that is no alias is none: $(alias_of notely 5)" [ "$(alias_of notely 5)" = $'none\n\n-' ]
ALIAS_SRC="$WORK/no-such-aliases"
out="$(alias_of co 5)"
check "#4360 a word that could be an alias, when the aliases cannot be read, is answered cannot: $out" [ "${out%%$'\n'*}" = "cannot" ]
check "#4360 and the answer says the aliases could not be read: $out" has "$out" "aliases could not be read"
check "#4360 (control) one of gh's own commands is still none when the aliases cannot be read: $(alias_of pr view 5)" [ "$(alias_of pr view 5)" = $'none\n\n-' ]
ALIAS_SRC="$ALIASES"

# claude-config#4606: the spellings of standard input come from one list, lib/gh-stdin-words.txt,
# which the guard reads for the merge gates too. With no list to read, or one it cannot use, the
# judge refuses a call holding a word that could be a spelling, and the alias reader answers cannot.
cat > "$WORK/with-list.py" <<'PY'
import importlib.util, sys
s = importlib.util.spec_from_file_location("g", sys.argv[1]); g = importlib.util.module_from_spec(s); s.loader.exec_module(g)
g.STDIN_WORDS_FILE = sys.argv[2]
if sys.argv[3] == "gh":
    sys.exit(g.gh_main(sys.argv[4], sys.argv[5:]))
sys.exit(g.alias_main(sys.argv[4:]))
PY
with_list(){   # $1 = the list's file, $2 = gh or alias, the rest = gh's arguments ; output in out, code in rc
  local list="$1" mode="$2"; shift 2
  : > "$CALLS"
  if [ "$mode" = gh ]; then set -- gh "$BIN/gh" "$@"; else set -- alias "$@"; fi
  out="$(cd "$CO" && GATE_DIR="$HERE" fixture_env PATH="$BIN:$PATH" python3 -B "$WORK/with-list.py" "$HERE/work_names_publish_gate.py" "$list" "$@" 2>&1 <<<"Clean notes")"; rc=$?
}
printf '# no spelling\n\n' > "$WORK/list-empty.txt"
printf '%s\n' '-' '--input=-' '*=@-' '--input' > "$WORK/list-no-dash.txt"
with_list "$HERE/lib/gh-stdin-words.txt" gh api -X POST repos/danwright-test/public-notes/issues/7/comments --input=-
check "#4606 (control) with the real list, a clean body sent as --input=- posts: rc=$rc $out" [ "$rc" -eq 0 ]
check "#4606 (control) and it was posted" has "$(cat "$CALLS")" "POST|api -X POST repos/danwright-test/public-notes/issues/7/comments --input=-"
for list in "$WORK/no-such-list.txt" "$WORK/list-empty.txt" "$WORK/list-no-dash.txt"; do
  for form in "--input -" "--input=-" "-F body=@-"; do
    # shellcheck disable=SC2086 # the form is one or two words by design
    with_list "$list" gh api -X POST repos/danwright-test/public-notes/issues/7/comments $form
    check "#4606 with ${list##*/} for the list of standard input spellings, a call that may read it ($form) is refused: rc=$rc $out" [ "$rc" -eq 1 ]
    check "#4606 and never posted (${list##*/}, $form)" not_posted
    check "#4606 and names the list (${list##*/}, $form): $out" has "$out" "${list##*/}"
  done
  with_list "$list" gh issue comment 5 --repo danwright-test/public-notes --body "a clean comment"
  check "#4606 (control) with ${list##*/}, a call with no word that could be a spelling still posts: rc=$rc $out" [ "$rc" -eq 0 ]
  with_list "$list" alias gq --input -
  check "#4606 with ${list##*/}, an alias handed --input - is answered cannot: $out" [ "${out%%$'\n'*}" = "cannot" ]
  check "#4606 and the answer names the list (${list##*/}): $out" has "$out" "${list##*/}"
  with_list "$list" alias co 5
  check "#4606 (control) with ${list##*/}, an alias with no word that could be a spelling is still read: $out" [ "$out" = $'plain\nco\n-\ngh pr checkout 5' ]
done

# Programs gh starts itself (claude-config#2207). gh runs a shell alias's command, an extension, a
# pager, an editor and git with its own PATH, so the real gh the guard hands a command to must get the
# guard back first on PATH, or every gh those programs run is the real one, unjudged. An extension, and
# the Copilot CLI gh copilot starts, can write to GitHub with no gh in between, so they are refused.
inner(){ printf 'import subprocess, sys\nr = subprocess.run(["gh", "issue", "comment", "5", "--repo", "danwright-test/public-notes", "--body", "%s"])\nsys.exit(r.returncode)\n' "$1" > "$CO/inner.py"; }
posted_comment(){ grep -q '^POST|issue comment' "$CALLS"; }
guard_args(){   # like guard, but the script is handed gh's arguments
  : > "$CALLS"; rm -f "$STDIN_SAVE"
  printf '%s\n' 'import subprocess, sys' 'r = subprocess.run(["gh"] + sys.argv[1:])' 'sys.exit(r.returncode)' > "$CO/scrub.py"
  out="$(cd "$CO" && fixture_env PATH="$GUARD_BIN:$BIN:$PATH" python3 scrub.py "$@" 2>&1)"; rc=$?
}

inner "seen in acme-widgets"
FAKE_RUNS=sx FAKE_RUNS_CMD="python3 inner.py" guard_args sx
check "#2207 a gh that a shell alias's command runs meets the guard again, so its comment naming a work repository is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and the comment is never posted" bash -c "! grep -q '^POST|issue comment' '$CALLS'"
check "#2207 and the name is withheld: $out" lacks "$out" "acme-widgets"
inner "a clean comment"
FAKE_RUNS=sx FAKE_RUNS_CMD="python3 inner.py" guard_args sx
check "#2207 (control) a clean comment from a shell alias's command posts: rc=$rc $out" [ "$rc" -eq 0 ]
check "#2207 (control) and it was posted" posted_comment
inner "seen in acme-widgets"
FAKE_RUNS=pr FAKE_RUNS_CMD="python3 inner.py" guard_args pr view 5
check "#2207 a gh that a program started by one of gh's judged commands runs (a pager, an editor) meets the guard: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never posts" bash -c "! grep -q '^POST|issue comment' '$CALLS'"
# FAKE_RUNS is never repo, auth, alias or api: the gate's own reads use those, and would start it.
FAKE_RUNS=gist FAKE_RUNS_CMD="python3 inner.py" guard_args gist clone 1234
check "#2207 (control) one started by a command the guard lets skip the judge (git under gh gist clone) meets it too: rc=$rc $out" [ "$rc" -ne 0 ]
: > "$CALLS"
out="$(cd "$CO" && FAKE_RUNS=sx FAKE_RUNS_CMD="python3 inner.py" fixture_env PATH="$BIN:$PATH" "$GUARD" sx 2>&1)"; rc=$?
check "#2207 the guard run by its path, not on PATH, still puts itself in front of what gh starts: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never posts" bash -c "! grep -q '^POST|issue comment' '$CALLS'"
: > "$CALLS"
out="$(cd "$CO" && FAKE_RUNS=gist FAKE_RUNS_CMD="python3 inner.py" fixture_env PATH="$BIN:$PATH" "$GUARD" gist clone 1234 2>&1)"; rc=$?
check "#2207 so does a command it lets skip the judge: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never posts" bash -c "! grep -q '^POST|issue comment' '$CALLS'"

FAKE_RUNS=notely FAKE_RUNS_CMD="echo notely ran" guard_args notely 5
check "#2207 a gh extension, a word that is neither gh's own command nor an alias, is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never runs" bash -c "! grep -q '^RAN|' '$CALLS'"
check "#2207 and says it is an extension: $out" has "$out" "extension"
for form in "extension exec notely 5" "ext exec notely" "extensions exec notely" "extension --help exec notely"; do
  FAKE_RUNS=extension FAKE_RUNS_CMD="echo notely ran" guard_args $form
  check "#2207 gh $form is refused: rc=$rc $out" [ "$rc" -ne 0 ]
  check "#2207 and never reaches the real gh" bash -c "! grep -q -F '|$form' '$CALLS'"
done
guard_args extension list
check "#2207 (control) gh extension list still runs: rc=$rc $out" [ "$rc" -eq 0 ]
FAKE_RUNS=vx FAKE_RUNS_CMD="echo notely ran" guard_args vx
check "#2207 an alias that runs an extension is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never runs it" bash -c "! grep -q '^RAN|' '$CALLS'"
check "#2207 and says which alias: $out" has "$out" "gh alias vx"
guard_args vz
check "#2207 an alias to gh ext exec is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never reaches the real gh" not_posted
guard_args d2 "a clean comment"
check "#2207 an alias naming another alias, which gh 2.89.0 does not expand, is refused as cannot tell: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never reaches the real gh" not_posted
check "#2207 and says it names another alias: $out" has "$out" "another gh alias"
guard_args d1 "a clean comment"
check "#2207 (control) the alias it names, run itself with clean text, runs the real gh: rc=$rc $out" [ "$rc" -eq 0 ]
# An alias behind a flag is not expanded by this check, which says only that (L11, the lessons review
# of #2398): it is not an alias named inside another alias.
guard_args -R danwright-test/public-notes d1 "a clean comment"
check "#2398 an alias behind a flag gh passes over is refused as cannot tell: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2398 and never reaches the real gh" not_posted
check "#2398 and says it stands behind a flag: $out" has "$out" "behind the flag -R"
check "#2398 and never says it is inside an alias: $out" bash -c '[[ "$1" != *"inside an alias"* && "$1" != *"another gh alias"* ]]' _ "$out"
FAKE_RUNS=copilot FAKE_RUNS_CMD="echo copilot ran" guard_args copilot -p "open a pull request"
check "#2207 gh copilot, which starts the Copilot CLI, is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2207 and never runs it" bash -c "! grep -q '^RAN|' '$CALLS'"
FAKE_RUNS=copilot FAKE_RUNS_CMD="echo copilot ran" guard_args copilot
check "#2207 so is gh copilot with nothing after it: rc=$rc $out" [ "$rc" -ne 0 ]
guard_args copilot --help
check "#2207 (control) gh copilot --help, which starts nothing, runs: rc=$rc $out" [ "$rc" -eq 0 ]
for word in cs a11y actions reference agent rs at credits __complete; do
  guard_args "$word" --help
  check "#2207 (control) gh $word, one of gh's own commands under another name, runs the real gh: rc=$rc $out" [ "$rc" -eq 0 ]
done

# The words bin/gh lets skip the judge must all be gh's own commands to the judge as well, and never
# a command that starts a program the guard cannot see into.
cat > "$WORK/skip-list.py" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r'case "\$\{1:-\}" in\n(.*?)\) ;;', t, re.S)
print("\n".join(w for w in re.sub(r"[\s\\]", "", m.group(1)).split("|") if w not in ('""', "-*")) if m else "")
PY
skipped="$(python3 "$WORK/skip-list.py" "$GUARD")"
builtin="$(GATE_DIR="$HERE" python3 -B -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("g", sys.argv[1]); g = importlib.util.module_from_spec(s); s.loader.exec_module(g)
print("\n".join(sorted(g.BUILTIN)))' "$HERE/work_names_publish_gate.py" 2>&1)"
check "#2207 bin/gh's skip list was read: $(printf '%s\n' "$skipped" | grep -c .) words" [ "$(printf '%s\n' "$skipped" | grep -c .)" -ge 25 ]
missing="$(comm -23 <(printf '%s\n' "$skipped" | sort -u) <(printf '%s\n' "$builtin" | sort -u) | tr '\n' ' ')"
check "#2207 every word bin/gh skips is one of gh's own commands to the judge too: missing ${missing:-none}" [ -z "$missing" ]
check "#2207 and bin/gh never lets the extension command or gh copilot skip the judge" bash -c "! printf '%s\n' \"\$1\" | grep -q -x -e extension -e extensions -e ext -e copilot" _ "$skipped"

# Text gh posts that is not on its command line (claude-config#2326). Measured on gh 2.89.0 in a
# throwaway repository against a local stand in for GitHub: with no terminal, gh issue comment
# --editor and gh pr comment --editor run the editor and post what it wrote, gh issue create and gh
# pr create refuse --editor, and gh pr create aborts rather than push an unpushed branch. --fill
# posts commit messages, gh pr create can push the branch, gh repo create --push pushes the whole
# history, and gh repo sync with a destination copies another repository's commits into it.
PUB="danwright-test/public-notes"
GITCO="$WORK/gitco"
git_in(){ git -C "$GITCO" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
mkdir -p "$GITCO"
git_in init -q -b main
git_in commit -q --allow-empty -m "first"
git_in update-ref refs/remotes/origin/main HEAD
git_in checkout -q -b tidy
git_in commit -q --allow-empty -m "Tidy the notes" -m "Copied from the acme-widgets checkout."
in_git(){   # like guard_args, run from the git checkout
  : > "$CALLS"
  printf '%s\n' 'import subprocess, sys' 'r = subprocess.run(["gh"] + sys.argv[1:])' 'sys.exit(r.returncode)' > "$GITCO/scrub.py"
  out="$(cd "$GITCO" && fixture_env PATH="$GUARD_BIN:$BIN:$PATH" python3 scrub.py "$@" 2>&1)"; rc=$?
}

for fill in --fill -f --fill-first --fill-verbose; do
  guard_args pr create --repo "$PUB" --head tidy --title "Tidy" "$fill"
  check "#2326 gh pr create $fill, whose body gh fills from commit messages, is refused for a public repository: rc=$rc $out" [ "$rc" -ne 0 ]
  check "#2326 and never posted" not_posted
done
check "#2326 and says the text comes from commit messages: $out" has "$out" "fills from commit messages"
guard_args pr create --repo "$PUB" --head tidy --body "Clean" --fill
check "#2326 so is --fill with a body but no title: rc=$rc $out" [ "$rc" -ne 0 ]
guard_args pr create --repo "$PUB" --head tidy --title "Tidy" --body "Clean notes" --fill
check "#2326 (control) --fill with both a title and a body, which gh uses over it, posts: rc=$rc $out" [ "$rc" -eq 0 ]
guard_args pr create --repo danwright-test/private-notes --head tidy --title "Tidy" --fill
check "#2326 (control) --fill for a private repository posts: rc=$rc $out" [ "$rc" -eq 0 ]

for form in "issue comment 5 --editor" "pr comment 5 --editor" "issue comment 5 -e" "pr comment 5 -e"; do
  guard_args $form --repo "$PUB"
  check "#2326 gh $form, which posts what an editor wrote, is refused for a public repository: rc=$rc $out" [ "$rc" -ne 0 ]
  check "#2326 and never posted" not_posted
done
check "#2326 and says the text comes from an editor: $out" has "$out" "editor"
guard_args issue comment 5 --editor --repo danwright-test/private-notes
check "#2326 (control) --editor for a private repository posts: rc=$rc $out" [ "$rc" -eq 0 ]

in_git pr create --repo "$PUB" --title "Tidy" --body "Clean notes"
check "#2326 gh pr create with no --head, from a branch holding an unpushed commit naming a work repository, is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2326 and never posted" not_posted
check "#2326 and says it read what gh may push: $out" has "$out" "may push"
check "#2326 and withholds the name: $out" lacks "$out" "acme-widgets"
in_git pr create --repo "$PUB" --head tidy --title "Tidy" --body "Clean notes"
check "#2326 (control) the same with --head, which never pushes, posts: rc=$rc $out" [ "$rc" -eq 0 ]
git_in update-ref refs/remotes/origin/tidy HEAD
in_git pr create --repo "$PUB" --title "Tidy" --body "Clean notes"
check "#2326 (control) and once that commit is on a remote, nothing is left to push, so it posts: rc=$rc $out" [ "$rc" -eq 0 ]
git_in checkout -q -b zephyr-notes
in_git pr create --repo "$PUB" --title "Tidy" --body "Clean notes"
check "#2326 a branch whose name names a work repository is refused, since gh would push it under that name: rc=$rc $out" [ "$rc" -ne 0 ]
git_in checkout -q tidy
guard_args pr create --repo "$PUB" --title "Tidy" --body "Clean notes"
check "#2326 (control) gh pr create from a folder that is not a git checkout, where gh can push nothing, posts: rc=$rc $out" [ "$rc" -eq 0 ]

in_git repo create danwright-test/new-notes --public --source=. --push
check "#2326 gh repo create --push of a history holding a message naming a work repository, to a public repository, is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2326 and never posted" not_posted
in_git repo new danwright-test/new-notes --public --source . --push
check "#2326 so is gh repo new, its other name: rc=$rc $out" [ "$rc" -ne 0 ]
in_git repo create danwright-test/new-notes --private --source=. --push
check "#2326 (control) the same to a private repository posts: rc=$rc $out" [ "$rc" -eq 0 ]
in_git repo create danwright-test/new-notes --public --source=.
check "#2326 (control) and without --push, which pushes nothing, posts: rc=$rc $out" [ "$rc" -eq 0 ]
CLEAN="$WORK/cleanco"; mkdir -p "$CLEAN"
git -C "$CLEAN" -c user.name=t -c user.email=t@t init -q -b main >/dev/null 2>&1
git -C "$CLEAN" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Start the notes" >/dev/null 2>&1
in_git repo create danwright-test/new-notes --public --source "$CLEAN" --push
check "#2326 (control) a clean history pushed to a new public repository posts: rc=$rc $out" [ "$rc" -eq 0 ]

guard_args repo sync "$PUB" --source danwright-test/private-notes
check "#2326 gh repo sync into a public repository from a private one, whose commits it cannot read, is refused: rc=$rc $out" [ "$rc" -ne 0 ]
check "#2326 and never posted" not_posted
guard_args repo sync "$PUB" -s danwright-test/private-notes
check "#2326 so is the short -s: rc=$rc $out" [ "$rc" -ne 0 ]
guard_args repo sync "$PUB" --source danwright-test/nowhere
check "#2326 and one whose source's visibility cannot be read: rc=$rc $out" [ "$rc" -ne 0 ]
guard_args repo sync "$PUB" --source danwright-test/public-notes
check "#2326 (control) from a public source, whose commits are already public, posts: rc=$rc $out" [ "$rc" -eq 0 ]
guard_args repo sync "$PUB"
check "#2326 (control) from the destination's own parent posts: rc=$rc $out" [ "$rc" -eq 0 ]
guard_args repo sync danwright-test/private-notes --source danwright-test/nowhere
check "#2326 (control) into a private repository posts: rc=$rc $out" [ "$rc" -eq 0 ]
guard_args repo sync --source danwright-test/private-notes
check "#2326 (control) a local sync, which writes nothing to GitHub, posts: rc=$rc $out" [ "$rc" -eq 0 ]

# A folder holding only bash, which the guard's own line asks for: /usr/bin holds a gh on a CI runner,
# so a PATH of the system folders had a real gh past the guard there and the case never ran.
NOGH="$WORK/nogh"; mkdir -p "$NOGH"; ln -s "$(command -v bash)" "$NOGH/bash"
: > "$CALLS"
out="$(cd "$CO" && fixture_env PATH="$GUARD_BIN:$NOGH" "$GUARD" pr view 5 2>&1)"; rc=$?
check "with no real gh past itself on PATH the guard fails as a missing command: rc=$rc $out" [ "$rc" -eq 127 ]
check "and says so: $out" has "$out" "no gh"

BROKEN="$WORK/broken"; mkdir -p "$BROKEN"
printf '#!/usr/bin/env bash\nexit 3\n' > "$BROKEN/python3"; chmod +x "$BROKEN/python3"
: > "$CALLS"
out="$(cd "$CO" && fixture_env PATH="$BROKEN:$BIN:/usr/bin:/bin" "$GUARD" issue comment 5 --repo danwright-test/public-notes --body clean 2>&1)"; rc=$?
check "a guard whose judge cannot run refuses the write rather than passing it: rc=$rc $out" [ "$rc" -ne 0 ]
check "and never posted" not_posted

# ================================================================ 2. the SessionStart hook
# Every case here starts the hook through a link to this hooks folder, so the folder is reached by a
# spelling that is not the one it resolves to, wherever this checkout sits. The hook names the folder
# it resolves to (pwd -P), so the line expected is derived from that, never from a spelling: a suite
# that expected the spelling it was started by failed 7 checks from a checkout under /var, which is a
# link to /private/var, and passed from a checkout on a real path (measured 2026-11-26, one run each;
# claude-config#3619, PR 3630).
LINKED="$WORK/linked-hooks"; ln -s "$HERE" "$LINKED"
START="$LINKED/gh-guard-path.sh"
REAL_BIN="$(cd "$LINKED/bin" && pwd -P)"
SID="11111111-2222-3333-4444-555555555555"
mkdir -p "$ENVDIR/$SID"
: > "$ENVDIR/$SID/sessionstart-hook-0.sh"
out="$(printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SID" | CLAUDE_ENV_FILE="$ENVDIR/$SID/sessionstart-hook-0.sh" bash "$START" 2>&1)"; rc=$?
check "the SessionStart hook exits cleanly: rc=$rc $out" [ "$rc" -eq 0 ]
env_line="export PATH=\"$REAL_BIN:\$PATH\""
check "the link reaches this hooks folder by another spelling, so the cases below measure the hook's own resolving: $LINKED/bin and $REAL_BIN" [ "$REAL_BIN" = "$(cd "$HERE/bin" && pwd -P)" -a -x "$REAL_BIN/gh" -a "$LINKED/bin" != "$REAL_BIN" ]
check "and puts the guard first on PATH in the session's env file" grep -q -F "$env_line" "$ENVDIR/$SID/sessionstart-hook-0.sh"
# A shell that sources that file must run the guard as gh. The file is one the hook writes while
# this suite runs, so the Slack drafts gate cannot read it before the suite starts, and a shell that
# sourced it here, by a path the gate does not work out, made the whole suite a command that gate
# refuses (claude-config#3316). So the same thing is shown in two halves the gate can read: the
# file, which began empty, holds that one line and nothing else, and a shell that runs that line,
# written here, finds the guard. The file is compared and never run.
env_file="$(cat "$ENVDIR/$SID/sessionstart-hook-0.sh")"
check "and that line is the whole of the file, so nothing else in it can undo the line: $env_file" [ "$env_file" = "$env_line" ]
got_path="$(env -i HOME="$HOMEDIR" PATH="/usr/bin:/bin" bash -c "$env_line; command -v gh")"
check "and a shell that runs that line, as one that sources the file does, runs the guard as gh: $got_path" [ "$got_path" = "$REAL_BIN/gh" ]

# The hook runs at every SessionStart of one session (a start, a resume, a clear, a compaction)
# against the same env file, and one shell was seen carrying the line 33 times (claude-config#3619).
# The line goes in once. The lines are counted with grep -c alone: it prints 0 and exits 1 on none.
start_hook(){   # $1 = the env file; output in out, exit code in rc
  out="$(printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SID" | CLAUDE_ENV_FILE="$1" bash "$START" 2>&1)"; rc=$?
}
line_count(){ grep -c -x -F -e "$env_line" "$1"; }
ONCE="$ENVDIR/once.sh"; : > "$ONCE"
start_hook "$ONCE"; start_hook "$ONCE"
n="$(line_count "$ONCE")"
check "the hook run twice against one env file leaves the line there once, not $n times: $(cat "$ONCE")" [ "$n" = 1 ]
check "and the second run exits cleanly: rc=$rc $out" [ "$rc" -eq 0 ]
check "and says nothing: $out" [ -z "$out" ]
# One folder reached by two spellings is one line: started by the link and then by the folder's own
# path against one env file, the hook leaves its line there once.
SPELLED="$ENVDIR/spelled.sh"; : > "$SPELLED"
start_hook "$SPELLED"
out="$(printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SID" | CLAUDE_ENV_FILE="$SPELLED" bash "$(cd "$LINKED" && pwd -P)/gh-guard-path.sh" 2>&1)"; rc=$?
check "the hook started by a link and then by its own path leaves the line there once: $(cat "$SPELLED")" [ "$(cat "$SPELLED")" = "$env_line" ]
check "and that second run exits cleanly and says nothing: rc=$rc $out" [ "$rc" -eq 0 -a -z "$out" ]

OLDER="$ENVDIR/older.sh"
printf '%s\n' "export SOMETHING_ELSE=1" "$env_line" > "$OLDER"
before="$(cat "$OLDER")"
start_hook "$OLDER"
check "a file already holding the line from an older run is not added to: $(cat "$OLDER")" [ "$(cat "$OLDER")" = "$before" ]

# An older line naming another guard folder is a different line: the newer one goes in after it,
# so it is first on PATH, and the older one is left where it was.
MOVED="$ENVDIR/moved.sh"
moved_line="export PATH=\"/an/older/guard/bin:\$PATH\""
printf '%s\n' "$moved_line" > "$MOVED"
start_hook "$MOVED"
check "a line naming another guard folder gets the newer line after it, and is kept: $(cat "$MOVED")" [ "$(cat "$MOVED")" = "$(printf '%s\n%s' "$moved_line" "$env_line")" ]

# Where the file cannot be read, whether the line is there cannot be known, so it is written as
# before: a session is never left without the guard because of the check.
UNREAD="$ENVDIR/unreadable.sh"
printf '%s\n' "$env_line" > "$UNREAD"; chmod 200 "$UNREAD"
if [ -r "$UNREAD" ]; then
  echo "SUITE-PART-UNMEASURED a file set to write only is still readable here (running as root?), so whether the hook writes the line to a file it cannot read is not measured."
else
  start_hook "$UNREAD"; chmod 600 "$UNREAD"
  n="$(line_count "$UNREAD")"
  check "a file that cannot be read still gets the line, since its presence cannot be checked: $n" [ "$n" = 2 ]
  check "and that run exits cleanly: rc=$rc $out" [ "$rc" -eq 0 ]
fi

# Where the file cannot be written and the line is not in it, the hook says so, as it always has.
NOWRITE="$ENVDIR/readonly.sh"; : > "$NOWRITE"; chmod 400 "$NOWRITE"
if [ -w "$NOWRITE" ]; then
  echo "SUITE-PART-UNMEASURED a file set to read only is still writable here (running as root?), so what the hook says when it cannot write is not measured."
else
  start_hook "$NOWRITE"
  check "a file that cannot be written, without the line, has the hook say the guard is not on PATH: $out" has "$out" "could not write"
  printf '%s\n' "$env_line" > "$ENVDIR/readonly-held.sh"; chmod 400 "$ENVDIR/readonly-held.sh"
  start_hook "$ENVDIR/readonly-held.sh"
  check "and one that already holds the line has nothing to write, so the hook says nothing: rc=$rc $out" [ -z "$out" ]
  chmod 600 "$NOWRITE" "$ENVDIR/readonly-held.sh"
fi

out="$(printf '{"session_id":"%s"}' "$SID" | env -u CLAUDE_ENV_FILE bash "$START" 2>&1)"; rc=$?
check "with no env file the hook still exits cleanly: rc=$rc" [ "$rc" -eq 0 ]
check "and says the guard is not on PATH: $out" has "$out" "not on PATH"
check "and that gh writes inside scripts are not checked, never that they are refused: $out" has "$out" "not checked"

# ================================================================ 3. the command hook, for scripts
hook(){   # $1 = the command, $2 = the session id (may be empty); stdout in out, stderr in err, decision in decision
  local payload
  payload="$(jq -nc --arg c "$1" --arg d "$CO" --arg s "${2:-}" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},cwd:$d} + (if $s == "" then {} else {session_id:$s} end)')"
  : > "$CALLS"
  # Stdout alone is what Claude Code parses as the hook's JSON, so it is captured apart from stderr,
  # which carries a refusal's reason and the notice's terminal copy.
  out="$(cd "$CO" && printf '%s' "$payload" | fixture_env PATH="$BIN:$PATH" bash "$GATE" 2>"$WORK/hook-err")"; rc=$?
  err="$(cat "$WORK/hook-err")"
  decision="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
}
refused(){ [ "$rc" -eq 2 ] || [ "$decision" = deny ]; }

printf 'import subprocess\nfor n in (1, 2):\n    subprocess.run(["gh", "issue", "edit", str(n), "--body", "x"])\n' > "$CO/scrub.py"
printf '#!/usr/bin/env bash\ngh pr comment 5 --body "$1"\n' > "$CO/sub/post.sh"; chmod +x "$CO/sub/post.sh"
UNGUARDED="99999999-2222-3333-4444-555555555555"

silent(){ [ "$rc" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ]; }
notice_of(){ printf '%s' "$out" | jq -r '.systemMessage // empty' 2>/dev/null; }
told(){ [ "$rc" -eq 0 ] && [ -z "$decision" ] && [[ "$(notice_of)" == *"not checked"* ]]; }

hook 'python3 scrub.py' "$UNGUARDED"
check "a session without the guard: a python script making gh writes still runs, as it does today: $out" told
check "and the session is told, once, that gh writes inside scripts are not checked: $out" has "$(notice_of)" "inside scripts"
check "and how to get them checked: $out" has "$(notice_of)" "new session"
check "and the notice is the only thing on stdout, one JSON object: $out" [ "$(printf '%s' "$out" | jq -s 'length' 2>/dev/null)" = "1" ]
hook 'python3 scrub.py' "$UNGUARDED"
check "the second command in that session hears nothing more: $out" silent
hook 'cd sub && ./post.sh hello' "$UNGUARDED"
check "nor does a script run by its path: $out" silent
hook 'python3 missing.py' "$UNGUARDED"
check "nor a script that cannot be read, which today's gate never read either: $out" silent

UNGUARDED2="88888888-2222-3333-4444-555555555555"
hook 'gh pr create --repo danwright-test/public-notes --title Tidy --body "the acme-widgets checkout"' "$UNGUARDED2"
check "a command's own gh write naming a work repository is still refused in a session without the guard: $out" refused
hook 'ls -la /tmp && echo zephyr' "$UNGUARDED2"
check "and a refusal does not use up the notice, which the next command carries: $out" told
UNGUARDED3="77777777-2222-3333-4444-555555555555"
hook 'gh pr view 5' "$UNGUARDED3"
check "a gh command the gate clears carries the notice too: $out" told

# A byte that is not UTF-8 in the command, ahead of the session id, under a UTF-8 locale: bash's =~
# matches nothing past it there (claude-config#1885), so read in the session's locale alone the id was
# never found and the session was never told. jq will not write such a byte, so the payload is
# written by hand.
if . "$HERE/lib/test_bad_byte_locale.sh" 2>/dev/null; then
  if bad_byte_measured regex "#1885 the session id behind a byte that is not UTF-8"; then
    BAD_SID="66666666-2222-3333-4444-555555555555"
    printf '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"echo \377 done"},"cwd":"%s","session_id":"%s"}' \
      "$CO" "$BAD_SID" > "$WORK/bad-byte-payload"
    out="$(cd "$CO" && fixture_env LC_ALL="$(bad_byte_locale)" PATH="$BIN:$PATH" bash "$GATE" \
      < "$WORK/bad-byte-payload" 2>"$WORK/hook-err")"; rc=$?
    err="$(cat "$WORK/hook-err")"
    decision="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
    check "#1885 a session id behind a byte that is not UTF-8 is still read, so the session is told: $out" told
  fi
else
  check "lib/test_bad_byte_locale.sh loads, for the case with a byte that is not UTF-8" false
fi

hook 'python3 scrub.py' ""
check "a payload with no session id runs as today and is told nothing, since once per session cannot be kept: $out" silent
hook 'python3 scrub.py' "../$UNGUARDED"
check "a session id that is not one is never used as a path: $out" silent
check "and nothing is written beside the notice folder" [ ! -e "$WORK/$UNGUARDED" ]

GUARDED="22222222-2222-3333-4444-555555555555"
mkdir -p "$ENVDIR/$GUARDED"
printf '%s\n' "export PATH=\"$GUARD_BIN:\$PATH\"" > "$ENVDIR/$GUARDED/sessionstart-hook-0.sh"
hook 'python3 scrub.py' "$GUARDED"
check "a session whose PATH carries the guard runs the script and hears nothing, since the guard judges each write: $out" silent
hook 'gh pr create --repo danwright-test/public-notes --title Tidy --body "the acme-widgets checkout"' "$GUARDED"
check "the command's own gh writes are still judged in a guarded session: $out" refused
hook 'gh pr create --repo danwright-test/public-notes --head tidy --title Tidy --fill' "$GUARDED"
check "#2326 the command hook refuses gh pr create --fill for a public repository too: $out" refused
hook 'gh issue comment 5 --repo danwright-test/public-notes --editor' "$GUARDED"
check "#2326 and gh issue comment --editor: $out" refused
hook "cd '$GITCO' && gh repo create danwright-test/new-notes --public --source=. --push" "$GUARDED"
check "#2326 and gh repo create --push of a history naming a work repository: $out" refused
hook 'gh repo sync danwright-test/public-notes --source danwright-test/private-notes' "$GUARDED"
check "#2326 and gh repo sync from a private source into a public repository: $out" refused
hook 'gh repo sync danwright-test/public-notes' "$GUARDED"
check "#2326 (control) and passes gh repo sync from the parent: $out" silent
hook 'gh cm 5 "seen in acme-widgets"' "$GUARDED"
check "a command running an alias that expands to a comment naming a work repository is refused: $out" refused
check "and says it went through the alias: $out" has "$out" "gh alias cm"
# gh's arguments are the shared reader's words from the program's name on (claude-config#1188), so
# an alias behind an assignment or a runner is found as one written bare is.
hook 'GH_HOST=github.com gh cm 5 "seen in acme-widgets"' "$GUARDED"
check "an alias run behind an assignment is judged as what it expands to: $out" refused
check "through the alias: $out" has "$out" "gh alias cm"
hook 'env GH_HOST=github.com gh cm 5 "seen in acme-widgets"' "$GUARDED"
check "and one run behind env: $out" refused
check "through the alias too: $out" has "$out" "gh alias cm"
hook 'gh lv 5' "$GUARDED"
check "(control) a command running an alias to a read only command passes: $out" silent
ALIAS_SRC="$WORK/no-such-aliases"
hook 'gh cm 5 "seen in acme-widgets"' "$GUARDED"
check "an alias the hook cannot read passes as before, for the guard to refuse when it runs: $out" silent
ALIAS_SRC="$ALIASES"
OTHER="33333333-2222-3333-4444-555555555555"
mkdir -p "$ENVDIR/$OTHER"
printf '%s\n' "export PATH=\"/somewhere/else:\$PATH\"" > "$ENVDIR/$OTHER/sessionstart-hook-0.sh"
hook 'python3 scrub.py' "$OTHER"
check "an env file putting some other folder first is not the guard, so that session is told: $out" told

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
