#!/usr/bin/env bash
# The scanner that keeps the work GitHub organisations out of this public repository (claude-config#1568).
#
# The work's private repositories live under two GitHub organisations, and this repository is
# public. Their names were written into 40 tracked files, counted 2026-10-23 (lists the code reads, test
# fixtures, comments, lesson provenance), and each one tells a stranger exactly where to look.
# payload/hooks/lib/work-names.py is the one scanner that finds them, and this suite holds:
#   2. The scanner can see one: an organisation it is told about by hash is found as an owner, in a
#      URL, inside a longer hyphenated name and in any letter case, and a clean tree is clean.
#   3. The registry half: the owner of every repository in a fixture registry is found, a missing
#      registry is said rather than read as empty, and an unreadable one is refused.
#   4. Nothing the scanner prints repeats a name it found (CI logs of a public repository are
#      public too), only where it is.
#   6. Text that is not a file, a commit message or a pull request's title and description, is read
#      by the same rule from a labelled stream (claude-config#1995), and a stream cut short is refused.
#   7. With --work-repos, that text is also judged against the work repository list read live through
#      a fake gh (claude-config#2111): a listed repository or owner is found in plain prose, and a
#      list that cannot be read, or a read past its budget, is refused rather than passed. It also
#      holds the work MacBook's project list and an organisation's web and email domain
#      (claude-config#2184), with an unreadable project list refused.
#   8. README.md and DESIGN.md at the root are also held to the hashed work MacBook projects and the
#      domains (claude-config#2252), and every other file, a nested README included, is not.
# The two parts that need the repository, (1) nothing this repository publishes names one and (5) a
# send refuses to publish a file naming one, are tests/test-work-names-tree.sh, since this suite is
# also installed beside the hooks, where there is no repository.
#
# The scanner holds the two organisation names only as sha256 hashes, and this suite tests with an
# invented organisation handed in the same way (WORK_NAMES_EXTRA_HASHES). No work organisation or
# repository name belongs in this file.
#
# The scanner honours its test settings (WORK_NAMES_EXTRA_HASHES, WORK_NAMES_REGISTRY_READER,
# WORK_NAMES_PROJECT_HASHES, WORK_NAMES_PROJECT_LIST) only under HOOK_TESTS_RUNNING=1, the marker
# run-all-tests.sh exports to
# every suite (claude-config#2231). It is exported here too, so this suite run on its own behaves as
# it does inside a full run; a case that means to be outside a test run clears it on its own line.
set -uo pipefail
export HOOK_TESTS_RUNNING=1
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/wall-yardstick.sh" || { echo "FAIL: $HERE/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

SCAN="$HERE/lib/work-names.py"
. "$HERE/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# Arming and the runner turn bytecode off for every suite (#2751). This one's #2444 checks are about
# whether its own programs write bytecode into lib/, so it runs them with it on, as a new caller of
# the scanner would. Where that bytecode goes is set once its throwaway folder exists, below.
unset PYTHONDONTWRITEBYTECODE PYTHONPYCACHEPREFIX

pass=0; fail=0
check(){   # $1 = name  $2.. = a command that succeeds when the check holds
  local name="$1"; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi
}
has(){ [[ "$1" == *"$2"* ]]; }
lacks(){ [[ "$1" != *"$2"* ]]; }

for tool in node python3 shasum; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

_tmp="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${_tmp%/}/work-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# Every python3 this suite starts writes its bytecode under $WORK/pyc, mirroring each source's path,
# so the checks at the end (#2444) count only what this suite's own programs wrote. Counting
# lib/__pycache__, even by time since the run started, named a file anything else wrote there: a
# probe run by hand, another suite at the same moment (#2757). None of its programs runs with -I or
# -E, which would drop this and write beside the source unseen; test-lib-bytecode-importers.sh is the
# guard on importers that do.
export PYTHONPYCACHEPREFIX="$WORK/pyc"

# An invented organisation, handed to the scanner by hash exactly as the real two are built in.
FAKE_ORG="Acme-HQ"
FAKE_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
EMPTY_HOME="$WORK/empty-home"; mkdir -p "$EMPTY_HOME"

# ---------------------------------------------------------------- 2. the scanner can see one
T="$WORK/tree"; mkdir -p "$T/sub"
printf 'a clean line about acme/widget#3\n' > "$T/clean.md"
printf 'line one\nsee %s/widget#3 for the story\n' "$FAKE_ORG" > "$T/owner.md"
printf 'url https://github.com/%s/widget/pull/9\n' "$(printf '%s' "$FAKE_ORG" | tr '[:lower:]' '[:upper:]')" > "$T/sub/url.txt"
printf '{"waitOwners": ["studio-%s-partner"]}\n' "$(printf '%s' "$FAKE_ORG" | tr '[:upper:]' '[:lower:]')" > "$T/embedded.json"
printf 'touch "$FAKE/%s_widget"\n' "$FAKE_ORG" > "$T/fixture.sh"
printf 'acmehq and acme hq and acme_hq are other names\n' > "$T/lookalike.md"
printf 'binary\000%s/widget\n' "$FAKE_ORG" > "$T/blob.bin"

scan_tree(){   # $1 = HOME  $2.. = files relative to $T -> output, rc in scan_rc
  local home="$1"; shift
  scan_out="$( cd "$T" && HOME="$home" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" python3 "$SCAN" --root "$T" "$@" 2>&1 )"; scan_rc=$?
}
scan_tree "$EMPTY_HOME" clean.md lookalike.md
check "(control) a tree with no organisation name is clean (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 0 ]
scan_tree "$EMPTY_HOME" owner.md
check "an organisation as an owner is found (exit $scan_rc)" [ "$scan_rc" -eq 1 ]
check "and named by file and line: $scan_out" has "$scan_out" "owner.md:2"
scan_tree "$EMPTY_HOME" sub/url.txt
check "in a URL, in capitals: $scan_out" has "$scan_out" "sub/url.txt:1"
scan_tree "$EMPTY_HOME" embedded.json
check "inside a longer hyphenated owner: $scan_out" has "$scan_out" "embedded.json:1"
scan_tree "$EMPTY_HOME" fixture.sh
check "before an underscore in a fixture name: $scan_out" has "$scan_out" "fixture.sh:1"
scan_tree "$EMPTY_HOME" blob.bin
check "a binary file is not read as text (exit $scan_rc)" [ "$scan_rc" -eq 0 ]
scan_tree "$EMPTY_HOME" clean.md owner.md sub/url.txt embedded.json fixture.sh lookalike.md
check "every hit in one run is reported, and only those: $scan_out" [ "$(grep -c ': a work organisation' <<<"$scan_out")" -eq 4 ]
# 4. What it prints never repeats what it found, in any case.
check "the output never repeats the name it found: $scan_out" lacks "$(printf '%s' "$scan_out" | tr '[:upper:]' '[:lower:]')" "acme-hq"
# Paths come from a NUL separated list as well as from arguments, which is how this suite feeds it.
nul_out="$( cd "$T" && printf 'owner.md\0clean.md\0' | HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" python3 "$SCAN" --root "$T" --files0-from - 2>&1 )"; nul_rc=$?
check "a NUL separated list is read too (exit $nul_rc): $nul_out" [ "$nul_rc" -eq 1 ]
# Without the extra hash, the invented organisation is nobody's: the hit above came from the hash.
plain_out="$( cd "$T" && HOME="$EMPTY_HOME" python3 "$SCAN" --root "$T" owner.md 2>&1 )"; plain_rc=$?
check "(control) the invented organisation is found only because the suite named it: $plain_out" [ "$plain_rc" -eq 0 ]
# A file the list names that is not there is a fault in the list, never a clean file (L98).
scan_tree "$EMPTY_HOME" clean.md missing.md
check "a listed file that cannot be read is refused (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 2 ]

# ---------------------------------------------------------------- 3. the registry half
check "with no registry the scan says only the built in names were checked: $plain_out" has "$plain_out" "no dev update registry"
check "and names where it looked" has "$plain_out" "$EMPTY_HOME/.claude/skills/pennie-dev-update/repos.local.json"
RH="$WORK/registry-home"; mkdir -p "$RH/.claude/skills/pennie-dev-update"
printf '{"repos":[{"name":"Widget","repo":"Globex-Work/widget","account":"globex-bot"}]}\n' > "$RH/.claude/skills/pennie-dev-update/repos.local.json"
printf 'the board lives in globex-work/widget\n' > "$T/registry.md"
scan_tree "$RH" clean.md registry.md
check "the owner of a repository in this Mac's registry is found (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 1 ]
check "and the hit says it came from the registry: $scan_out" has "$scan_out" "registry.md:1: a name from this Mac's dev update registry"
check "and never repeats it: $scan_out" lacks "$(printf '%s' "$scan_out" | tr '[:upper:]' '[:lower:]')" "globex-work"
check "and the summary says the registry was read" has "$scan_out" "1 owner from"
scan_tree "$EMPTY_HOME" registry.md
check "(control) without the registry the same file is clean (exit $scan_rc)" [ "$scan_rc" -eq 0 ]
# The coverage check the real registry is held to below can fail: an owner no built in hash covers.
unc_out="$(HOME="$RH" python3 "$SCAN" --uncovered-owners 2>&1)"; unc_rc=$?
check "(control) a registry owner the built in names do not cover is reported (exit $unc_rc): $unc_out" [ "$unc_rc" -eq 1 ]
check "and the report never repeats it" lacks "$unc_out" "globex"
printf '{ not json\n' > "$RH/.claude/skills/pennie-dev-update/repos.local.json"
scan_tree "$RH" clean.md
check "an unreadable registry is refused, never read as empty (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 2 ]
check "and says why" has "$scan_out" "not valid JSON"

# ---------------------------------------------------------------- 6. text that is not a file
# A commit message or a pull request's title and description reaches main in a squash merge without
# ever being a file (claude-config#1995), so the same scanner reads labelled text too: a NUL
# separated stream of label, text, label, text, which `git log -z --format='commit %h%x00%B'`
# writes as it stands. A hit is the label and line, never the text.
# The stream is printf's arguments, piped to the scanner inside the substitution: its exit status is
# the scanner's (printf cannot fail here), and no process substitution is left for bash 3.2 never to
# wait for, whose exit can cut short a line this suite prints (L1035, #1989). A NUL cannot be held in
# a variable, so a here document is no use for this stream.
texts(){   # printf format and arguments making the stream -> output, rc in text_rc
  text_out="$( printf "$@" | HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" python3 "$SCAN" --texts0-from - 2>&1 )"; text_rc=$?
}
texts 'commit 1a2b3c4\0Fix the reader\n\nrefs widget#3\n\0commit 5d6e7f8\0Quote the refusal\n\nseen in %s/widget#4\n' "$FAKE_ORG"
check "a name in a commit message is found (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "and named by its label and line: $text_out" has "$text_out" "commit 5d6e7f8:3: a work organisation name"
check "and only that one: $text_out" lacks "$text_out" "commit 1a2b3c4:"
check "the summary counts messages, not files: $text_out" has "$text_out" "checked 2 messages"
check "and carries the file check's own remedy: $text_out" has "$text_out" "write name#123, never owner/name#123"
check "the output never repeats the name it found: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "acme-hq"
texts 'title\0Add the %s reader\0description\0\0' "$(printf '%s' "$FAKE_ORG" | tr '[:upper:]' '[:lower:]')"
check "a title is found, and an empty description is a text, not a gap: $text_out" has "$text_out" "title:1: a work organisation name"
texts 'commit 1a2b3c4\0Fix the reader\n\nrefs widget#3\n'
check "(control) a clean message passes (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
texts 'commit 1a2b3c4\0Fix the reader\0commit 5d6e7f8'
check "a label with no text is a stream that cannot be read, never a clean one (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
check "and says so: $text_out" has "$text_out" "label with no text"

# ---------------------------------------------------------------- 7. work repositories, in messages
# A squash merge copies every commit message into main, so a message naming a work REPOSITORY is
# published as surely as one naming its organisation (claude-config#2111). With --work-repos the text
# scan also reads the work repository list, live through gh as the publish gate reads it (#2105), and
# refuses when it cannot. The file scan never takes it (#1568 left repository names out of files).
# gh is a fake answering only the list, from $FAKE_LIST; every name is invented.
GHBIN="$WORK/ghbin"; mkdir -p "$GHBIN"
cat > "$GHBIN/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *contents/repos.json*)
    [ -n "${FAKE_GH_HANG:-}" ] && exec sleep 30
    [ -f "$FAKE_LIST" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    cat "$FAKE_LIST"; exit 0 ;;
  "auth status"*) printf '{"hosts":{"github.com":[]}}\n'; exit 0 ;;
esac
echo "fake gh: unexpected call: $*" >&2
exit 1
SH
chmod +x "$GHBIN/gh"
LIST="$WORK/list.json"
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"},{"owner":"Globex-Corp","name":"zephyr-app"},{"owner":"Globex-Corp","name":"globex.site"}]}\n' > "$LIST"
# The work MacBook's project list (claude-config#2184), one invented project on it.
PROJECTS="$WORK/projects-CLAUDE.md"
printf '## Projects\n\nOn Daniels-MacBook-Pro-2 (personal MacBook):\n- `~/Apps/home-garden`\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Quillfeather`: a work app\n\n## Writing Style\n' > "$PROJECTS"
repo_texts(){   # printf format and arguments making the stream -> output, rc in text_rc
  text_out="$( printf "$@" | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" \
    WORK_NAMES_PROJECT_LIST="$PROJECTS" HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_HASHES="" \
    python3 "$SCAN" --texts0-from - --work-repos 2>&1 )"; text_rc=$?
}
STREAM_REPO='commit 1a2b3c4\0Fix the reader\n\nrefs widget#3\n\0commit 5d6e7f8\0Quote the refusal\n\nfrom the Halcyon#12 checkout\n'
repo_texts "$STREAM_REPO"
check "a listed work repository in a commit message is found (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "and named by its label and line: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
check "and only that one: $text_out" lacks "$text_out" "commit 1a2b3c4:"
check "the output never repeats the repository it found: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "halcyon"
check "the remedy says how to write it instead: $text_out" has "$text_out" "a work repository"
check "the summary says the list was read, by count only: $text_out" has "$text_out" "5 work repository and owner names"
texts "$STREAM_REPO"
check "(control) without --work-repos the same messages pass, so the hit came from the list (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
repo_texts 'commit 5d6e7f8\0Move it\n\nto globex-corp/thing\n'
check "a listed owner is found: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
repo_texts 'commit 5d6e7f8\0Move it\n\nthe zephyr-app-extra fork\n'
check "a listed hyphenated name inside a longer one is found: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
repo_texts 'commit 5d6e7f8\0Move it\n\nline two\nsee globex.site for it\n'
check "a listed name that is not one plain token is found by its line: $text_out" has "$text_out" "commit 5d6e7f8:4: a work repository or owner name"
check "and never repeated: $text_out" lacks "$text_out" "globex.site"
repo_texts 'commit 5d6e7f8\0Move it\n\na halcyonic day, and prehalcyon too\n'
check "(control) a listed name inside a longer word is no match (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
repo_texts 'commit 5d6e7f8\0Move it\n\nfrom %s/widget\n' "$FAKE_ORG"
check "an organisation is still found with the list read: $text_out" has "$text_out" "commit 5d6e7f8:3: a work organisation name"
# claude-config#2184: the work MacBook's project list, and an organisation's web and email domain.
repo_texts 'commit 5d6e7f8\0Move it\n\nfrom the QuillFeather checkout\n'
check "a project on the work MacBook's list is found: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
check "and never repeated: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "quillfeather"
repo_texts 'commit 5d6e7f8\0Move it\n\nfrom the home-garden checkout\n'
check "(control) a project on the personal MacBook's list passes (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
repo_texts 'commit 5d6e7f8\0Move it\n\nline two\nask ops@acmehq.com, or see acmehq.io\n'
check "an organisation without its hyphen as an email or web domain is found by its line: $text_out" has "$text_out" "commit 5d6e7f8:4: a work organisation's web or email domain"
check "and never repeated: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "acmehq"
repo_texts 'commit 5d6e7f8\0Move it\n\nthe acmehq notes, and acmehqs.com\n'
check "(control) the same letters as a bare word or another domain pass (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
# claude-config#2190: a work MacBook project folder spelled as an organisation's login without its
# hyphens is a work project, so it is refused as a plain word wherever it is written, not only as a
# domain. The spelling is derived from the invented organisation here, never written down.
FAKE_PLAIN="$(printf '%s' "$FAKE_ORG" | tr -d '-')"
FAKE_PLAIN_LOWER="$(printf '%s' "$FAKE_PLAIN" | tr '[:upper:]' '[:lower:]')"
PROJECTS_ORG="$WORK/projects-org-CLAUDE.md"
printf '## Projects\n\nOn Daniels-MacBook-Pro-2 (personal MacBook):\n- `~/Apps/home-garden`\n\nOn Dans-MacBook-Pro:\n- `~/Apps/%s`: a work app\n\n## Writing Style\n' "$FAKE_PLAIN_LOWER" > "$PROJECTS_ORG"
org_texts(){   # printf format and arguments -> text_out, text_rc, with that project listed
  text_out="$( printf "$@" | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" \
    WORK_NAMES_PROJECT_LIST="$PROJECTS_ORG" HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_HASHES="" \
    python3 "$SCAN" --texts0-from - --work-repos 2>&1 )"; text_rc=$?
}
org_texts 'commit 5d6e7f8\0Move it\n\nthe %s notes are done\n' "$FAKE_PLAIN"
check "#2190 a listed project spelled as an organisation without its hyphens is refused as a plain word (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "#2190 and named as a work repository by its line: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
check "#2190 and never repeated: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "$FAKE_PLAIN_LOWER"
org_texts 'commit 5d6e7f8\0Move it\n\nline two\nask ops@%s.com\n' "$FAKE_PLAIN_LOWER"
check "#2190 written in an email address it is refused by its line too (exit $text_rc): $text_out" has "$text_out" "commit 5d6e7f8:4:"
org_texts 'commit 5d6e7f8\0Move it\n\nfrom %s/widget\n' "$FAKE_ORG"
check "#2190 (control) the hyphenated organisation login is still an organisation name: $text_out" has "$text_out" "commit 5d6e7f8:3: a work organisation name"
org_texts 'commit 5d6e7f8\0Move it\n\nthe %ss notes, and pre%s too\n' "$FAKE_PLAIN_LOWER" "$FAKE_PLAIN_LOWER"
check "#2190 (control) a longer word holding the same letters passes (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
org_texts 'commit 5d6e7f8\0Move it\n\nan ordinary sentence about the widget\n'
check "#2190 (control) an unrelated message passes with that project listed (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
mv "$PROJECTS" "$PROJECTS.away"
repo_texts 'commit 1a2b3c4\0clean\n'
check "an unreadable project list is refused, never read as clean (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
check "and says the project list could not be read: $text_out" has "$text_out" "project list"
mv "$PROJECTS.away" "$PROJECTS"
# claude-config#2112: the work MacBook's block lists no project in the public CLAUDE.md. It imports
# that Mac's own projects.local.txt inside a sentence instead, and the names are matched through a
# committed set of hashes (WORK_PROJECTS in work-names.py, built as BUILT_IN is), with the local
# file an extra source where it exists. WORK_NAMES_PROJECT_HASHES replaces the committed set, and is
# honoured only under HOOK_TESTS_RUNNING=1. Every name here is invented.
LOCALDIR="$WORK/local-list"; mkdir -p "$LOCALDIR"
PROJECTS_LOCAL="$LOCALDIR/CLAUDE.md"
printf '## Projects\n\nOn Daniels-MacBook-Pro-2 (personal MacBook):\n- `~/Apps/home-garden`\n\nOn Dans-MacBook-Pro:\n- Its projects are kept in that Mac'"'"'s own @projects.local.txt instead, which the sync never carries.\n\n## Writing Style\n' > "$PROJECTS_LOCAL"
INKWELL_HASH="$(printf '%s' "inkwellcove" | shasum -a 256 | cut -d' ' -f1)"
OTHER_HASH="$(printf '%s' "nothing-named-this" | shasum -a 256 | cut -d' ' -f1)"
# Outside a test run the scanner ignores WORK_NAMES_PROJECT_LIST and reads the CLAUDE.md two folders
# above itself, with the projects.local.txt beside it. Run from the installed copy that is the Mac's
# own ~/.claude, and on the work MacBook its projects.local.txt added that Mac's projects to the
# count, so the case failed there and passed everywhere else (claude-config#2626, L411). So the
# "unset" case runs a copy of the scanner placed the installed way under $WORK, beside a CLAUDE.md
# this suite writes, and never reads the Mac's own list. That the real payload/CLAUDE.md block reads
# is tests/test-work-names-tree.sh's check, where the repository is.
. "$HERE/lib/placement-copy.sh" || {
  echo "FAIL: $(basename "$0"): lib/placement-copy.sh is missing, so the case outside a test run cannot be kept off this Mac's own project list."
  printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$((fail + 1))"
  exit 1
}
PLACED="$(placement_copy installed "$WORK/placed" "$HERE/.." hooks/lib/work-names.py hooks/lib/dev-update-registry.js)" \
  && cp "$PROJECTS_LOCAL" "$PLACED/CLAUDE.md" || {
  echo "FAIL: $(basename "$0"): the scanner could not be placed beside a fixture CLAUDE.md under $WORK, so the case outside a test run would read this Mac's own project list."
  printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$((fail + 1))"
  exit 1
}
PLACED_SCAN="$PLACED/hooks/lib/work-names.py"
local_texts(){   # <hashes or "unset"> <printf format and arguments> -> text_out, text_rc
  local h="$1"; shift
  if [ "$h" = unset ]; then
    text_out="$( printf "$@" | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" \
      WORK_NAMES_PROJECT_LIST="$PROJECTS_LOCAL" HOOK_TESTS_RUNNING=0 WORK_NAMES_PROJECT_HASHES="" \
      python3 "$PLACED_SCAN" --texts0-from - --work-repos 2>&1 )"; text_rc=$?
  else
    text_out="$( printf "$@" | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" \
      WORK_NAMES_PROJECT_LIST="$PROJECTS_LOCAL" HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_HASHES="$h" \
      python3 "$SCAN" --texts0-from - --work-repos 2>&1 )"; text_rc=$?
  fi
}
INKWELL_TEXT='commit 5d6e7f8\0Move it\n\nfrom the InkwellCove checkout\n'
local_texts "$INKWELL_HASH" "$INKWELL_TEXT"
check "#2112 a hashed project is found with no entry in the block and no local file (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "and named as a work repository by its line: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
check "and never repeated: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "inkwellcove"
local_texts "$INKWELL_HASH" 'commit 5d6e7f8\0Move it\n\nthe inkwellcove-tools fork\n'
check "#2112 a hashed project inside a hyphenated name is found, as a listed one is: $text_out" has "$text_out" "commit 5d6e7f8:3: a work repository or owner name"
local_texts "$OTHER_HASH" "$INKWELL_TEXT"
check "#2112 (control) with that hash absent the same text passes, so the hit came from the hash (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
local_texts "" 'commit 1a2b3c4\0clean\n'
check "#2112 no hash and no local file is refused, never read as clean (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
check "and says the project list lists no project: $text_out" has "$text_out" "lists no project"
# The local file says which Mac it lists on a "Mac:" line (claude-config#4852), and these are the work
# MacBook's.
printf -- 'Mac: Dans-MacBook-Pro\n- `~/Apps/Lanternwick`: a work app\n' > "$LOCALDIR/projects.local.txt"
local_texts "" 'commit 5d6e7f8\0Move it\n\nfrom the Lanternwick checkout\n'
check "#2112 a project in the local file beside the CLAUDE.md is found with no hash (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "and never repeated: $text_out" lacks "$(printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]')" "lanternwick"
# claude-config#2190: the work MacBook's own shape, its local file listing the project spelled as an
# organisation without its hyphens.
printf -- 'Mac: Dans-MacBook-Pro\n- `~/Apps/%s`: a work app\n' "$FAKE_PLAIN" > "$LOCALDIR/projects.local.txt"
local_texts "" 'commit 5d6e7f8\0Move it\n\nthe %s notes are done\n' "$FAKE_PLAIN_LOWER"
check "#2190 that project in the local file is refused as a plain word (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
printf 'Mac: Dans-MacBook-Pro\nnothing listed\n' > "$LOCALDIR/projects.local.txt"
local_texts "" 'commit 1a2b3c4\0clean\n'
check "#2112 a local file listing nothing, with no hash, is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
rm -f "$LOCALDIR/projects.local.txt"
local_texts unset 'commit 1a2b3c4\0clean\n'
check "#2112 outside a test run the seam is ignored and the committed hashes make the list readable (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "and the six committed hashes are counted beside the list's four names: $text_out" has "$text_out" "10 work repository and owner names"
# claude-config#2626: what moved that count on the work MacBook, set here instead of found there. A
# projects.local.txt beside the placed CLAUDE.md is read outside a test run, and its projects are
# counted on top of the ten and found in a message.
printf -- 'Mac: Dans-MacBook-Pro\n- `~/Apps/Thistledown`: a work app\n- `~/Apps/Marrowgate`: another\n' > "$PLACED/projects.local.txt"
local_texts unset 'commit 1a2b3c4\0clean\n'
check "#2626 outside a test run the placed copy's own projects.local.txt is read (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "and its two projects are counted beside the ten: $text_out" has "$text_out" "12 work repository and owner names"
local_texts unset 'commit 5d6e7f8\0Move it\n\nfrom the Thistledown checkout\n'
check "#2626 and a project it lists is found in a message (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
# claude-config#4852: the same placed list saying it is the personal MacBook's. Its projects are not
# work names, and the six committed hashes, the real set outside a test run, are counted all the same.
printf -- 'Mac: Daniels-MacBook-Pro-2\n- `~/Apps/Thistledown`: an app\n- `~/Apps/Marrowgate`: another\n' > "$PLACED/projects.local.txt"
local_texts unset 'commit 5d6e7f8\0Move it\n\nfrom the Thistledown checkout\n'
check "#4852 outside a test run a list naming the personal MacBook is not read as work names (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "#4852 and the six committed hashes are still counted beside the list's four names, with none of the file's: $text_out" has "$text_out" "10 work repository and owner names"
rm -f "$PLACED/projects.local.txt"

# claude-config#4852: a projects.local.txt is on each Mac since #4845, and the personal MacBook's
# lists that Mac's own projects, this repository among them. Read as work names, they made the
# guard refuse every post naming this repository. So the list says which Mac it lists, on a line
# "Mac: <name>", and its entries are work names only where that line names the work MacBook. A
# list with no such line, one naming another Mac, or lines that do not name one Mac is not read, and
# the scanner says why. The hashes cover the work MacBook's projects whatever the file says.
LW_TEXT='commit 5d6e7f8\0Move it\n\nfrom the Lanternwick checkout\n'
lower_out(){ printf '%s' "$text_out" | tr '[:upper:]' '[:lower:]'; }
# A list with no line is judged by the Mac it is on, handed in here as WORK_NAMES_HOST, which the
# scanner honors only under HOOK_TESTS_RUNNING=1, so no case depends on the Mac the suite runs on.
printf -- '- `~/Apps/Lanternwick`: an app\n' > "$LOCALDIR/projects.local.txt"
WORK_NAMES_HOST=Daniels-MacBook-Pro-2 local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 a local list that does not say which Mac it lists is not read as work names (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "#4852 and the scanner says why: $text_out" has "$text_out" 'has no "Mac:" line'
check "#4852 and that the hashes still cover the work MacBook: $text_out" has "$text_out" "built in hashes still cover"
check "#4852 and none of its entries is counted: $text_out" has "$text_out" "5 work repository and owner names"
check "#4852 and the entry is never printed: $text_out" lacks "$(lower_out)" "lanternwick"
printf -- 'Mac: Daniels-MacBook-Pro-2\n- `~/Apps/Lanternwick`: an app\n' > "$LOCALDIR/projects.local.txt"
local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 a local list naming the personal MacBook is not read as work names (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "#4852 and the scanner says which Mac it names: $text_out" has "$text_out" "Daniels-MacBook-Pro-2, which is not the work MacBook"
check "#4852 and the entry is never printed: $text_out" lacks "$(lower_out)" "lanternwick"
printf -- 'Mac: Dans-MacBook-Pro\n- `~/Apps/Lanternwick`: a work app\n' > "$LOCALDIR/projects.local.txt"
local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 (control) the same list naming the work MacBook is read, so the line is what decided (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "#4852 and nothing is said about a list that was read: $text_out" lacks "$text_out" "not read as work names"
printf -- 'Mac: Dans-MacBook-Pro\nMac: Daniels-MacBook-Pro-2\n- `~/Apps/Lanternwick`: an app\n' > "$LOCALDIR/projects.local.txt"
local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 two lines naming different Macs are not read as the work MacBook's (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "#4852 and the scanner says they do not name one Mac: $text_out" has "$text_out" "do not name one Mac"
printf -- 'Mac: Dans-MacBook-Pro\nMac: Dans-MacBook-Pro\n- `~/Apps/Lanternwick`: a work app\n' > "$LOCALDIR/projects.local.txt"
local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 the same line twice still names one Mac, so the list is read (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
# On the work MacBook itself a list with no line is that Mac's, written before the line existed, so
# its entries are work names whether or not the writer has been run there to add the line. Only a
# list with no line is judged by the Mac it is on: one naming another Mac,
# or whose lines name no one Mac, stays unread there too.
printf -- '- `~/Apps/Lanternwick`: a work app\n' > "$LOCALDIR/projects.local.txt"
WORK_NAMES_HOST=Dans-MacBook-Pro local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 on the work MacBook a list with no line is read as work names (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
check "#4852 and the scanner says the list has no line and was read all the same: $text_out" has "$text_out" "were read as work names all the same"
check "#4852 and the entry is never printed: $text_out" lacks "$(lower_out)" "lanternwick"
WORK_NAMES_HOST=Dans-MacBook-Pro.lan.example.com local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 and under that Mac's longer network name too (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
WORK_NAMES_HOST="" local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 on a Mac whose name cannot be read a list with no line is not read as work names (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "#4852 and the scanner says the name could not be read: $text_out" has "$text_out" "which Mac this is could not be read"
printf -- 'Mac: Daniels-MacBook-Pro-2\n- `~/Apps/Lanternwick`: an app\n' > "$LOCALDIR/projects.local.txt"
WORK_NAMES_HOST=Dans-MacBook-Pro local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 on the work MacBook a list naming another Mac is still not read (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
printf -- 'Mac: Dans-MacBook-Pro\nMac: Daniels-MacBook-Pro-2\n- `~/Apps/Lanternwick`: an app\n' > "$LOCALDIR/projects.local.txt"
WORK_NAMES_HOST=Dans-MacBook-Pro local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 and so is one whose lines name two Macs (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
# Outside a test run WORK_NAMES_HOST is not believed. The placed copy has no lib/this-mac.sh beside
# it, so which Mac it is on cannot be read, on either Mac, and the list stays unread.
printf -- '- `~/Apps/Thistledown`: an app\n' > "$PLACED/projects.local.txt"
WORK_NAMES_HOST=Dans-MacBook-Pro local_texts unset 'commit 5d6e7f8\0Move it\n\nfrom the Thistledown checkout\n'
check "#4852 outside a test run the Mac handed in is not believed (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
check "#4852 and the scanner says which Mac this is could not be read: $text_out" has "$text_out" "which Mac this is could not be read"
rm -f "$PLACED/projects.local.txt"
# The hashes hold whatever the file says: an invented hashed project is refused with the list on the
# personal MacBook, with a list saying nothing of its Mac, and (above, #2112) with no file at all.
printf -- 'Mac: Daniels-MacBook-Pro-2\n- `~/Apps/InkwellCove`: an app\n' > "$LOCALDIR/projects.local.txt"
local_texts "$INKWELL_HASH" "$INKWELL_TEXT"
check "#4852 a hashed work project is still refused with the list on the personal MacBook, even one listing it (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
printf -- '- `~/Apps/Lanternwick`: an app\n' > "$LOCALDIR/projects.local.txt"
WORK_NAMES_HOST=Daniels-MacBook-Pro-2 local_texts "$INKWELL_HASH" "$INKWELL_TEXT"
check "#4852 and with a list that does not say which Mac it lists (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
# A project the public CLAUDE.md itself lists is public already, so the work MacBook's own list
# naming it too does not make it a work name. The fixture's personal block lists home-garden.
HG_TEXT='commit 5d6e7f8\0Move it\n\nthe home-garden notes\n'
HG_HASH="$(printf '%s' "home-garden" | shasum -a 256 | cut -d' ' -f1)"
printf -- 'Mac: Dans-MacBook-Pro\n- `~/src/home-garden`: a checkout\n- `~/Apps/Lanternwick`: a work app\n' > "$LOCALDIR/projects.local.txt"
local_texts "$OTHER_HASH" "$HG_TEXT"
check "#4852 a project the public CLAUDE.md lists is not a work name though the work MacBook's own list has it (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 (control) a project only that list has is still refused, so the list was read (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
local_texts "$HG_HASH" "$HG_TEXT"
check "#4852 a hashed project stays refused though the public CLAUDE.md lists it (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
# The same for a name the work repository list holds: listing it publicly lets nothing through.
cp "$PROJECTS_LOCAL" "$PROJECTS_LOCAL.kept"
printf '## Projects\n\nOn Daniels-MacBook-Pro-2 (personal MacBook):\n- `~/Apps/halcyon`\n\nOn Dans-MacBook-Pro:\n- Its projects are kept in that Mac'"'"'s own @projects.local.txt instead, which the sync never carries.\n\n## Writing Style\n' > "$PROJECTS_LOCAL"
printf -- 'Mac: Dans-MacBook-Pro\n- `~/src/halcyon`: a checkout\n' > "$LOCALDIR/projects.local.txt"
local_texts "$OTHER_HASH" 'commit 5d6e7f8\0Move it\n\nfrom the Halcyon checkout\n'
check "#4852 a name on the work repository list stays refused though the public CLAUDE.md lists it (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
mv "$PROJECTS_LOCAL.kept" "$PROJECTS_LOCAL"
# The repository the messages belong to (claude-config#4852). A repository's own messages name it,
# and the work MacBook's own list holds a checkout of the repository this configuration lives in.
# So --posted-to hands the scanner that repository, and its name is left out where that list alone
# gave it, by the rule the publish gate applies to the repository a call posts to (posting_to).
# With none handed in nothing changes, and a name anything else holds is found as before.
posted_texts(){   # <repository> <hashes> <printf format and arguments> -> text_out, text_rc
  local to="$1" h="$2"; shift 2
  text_out="$( printf "$@" | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" \
    WORK_NAMES_PROJECT_LIST="$PROJECTS_LOCAL" HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_HASHES="$h" \
    python3 "$SCAN" --texts0-from - --work-repos --posted-to "$to" 2>&1 )"; text_rc=$?
}
TD_TEXT='commit 5d6e7f8\0Move it\n\nfrom the Thistledown checkout\n'
HALCYON_TEXT='commit 5d6e7f8\0Move it\n\nfrom the Halcyon checkout\n'
printf -- 'Mac: Dans-MacBook-Pro\n- `~/Apps/Lanternwick`: a checkout\n- `~/Apps/Thistledown`: a work app\n- `~/Apps/InkwellCove`: a work app\n- `~/src/halcyon`: a checkout\n' > "$LOCALDIR/projects.local.txt"
posted_texts acme/Lanternwick "$OTHER_HASH" "$LW_TEXT"
check "#4852 a message naming only the repository it belongs to passes where the work MacBook's own list holds a checkout of it (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
posted_texts Lanternwick "$OTHER_HASH" "$LW_TEXT"
check "#4852 and the repository can be handed in by its name alone (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
local_texts "$OTHER_HASH" "$LW_TEXT"
check "#4852 with no repository handed in nothing changes, so the name is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
posted_texts "" "$OTHER_HASH" "$LW_TEXT"
check "#4852 and an empty one is none (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
posted_texts acme/Lanternwick "$OTHER_HASH" "$TD_TEXT"
check "#4852 another project only that list holds is still refused in that repository's messages (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
posted_texts Globex-Corp/halcyon "$OTHER_HASH" "$HALCYON_TEXT"
check "#4852 a repository whose name is on the work repository list is still refused in its own messages (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
posted_texts acme/InkwellCove "$INKWELL_HASH" "$INKWELL_TEXT"
check "#4852 and so is one whose name is a hashed work project (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
text_out="$( printf 'commit 1a2b3c4\0clean\n' | HOME="$EMPTY_HOME" HOOK_TESTS_RUNNING=1 python3 "$SCAN" --texts0-from - --posted-to acme/Lanternwick 2>&1 )"; text_rc=$?
check "#4852 --posted-to without --work-repos is refused, since only that mode reads the list it bears on (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
check "#4852 and says which mode it belongs to: $text_out" has "$text_out" "--work-repos"
text_out="$( printf 'commit 1a2b3c4\0clean\n' | HOME="$EMPTY_HOME" HOOK_TESTS_RUNNING=1 python3 "$SCAN" --texts0-from - --work-repos --posted-to 2>&1 )"; text_rc=$?
check "#4852 --posted-to with nothing after it is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
# The push side reads that repository itself: lib/work-names-messages.sh takes its name from the
# checkout's origin. Driven through wnm_push_messages in a checkout made here, with nothing pushed.
# The command handed in matters only for a commit in its chain, which is not what is under test.
PUSHED="$WORK/pushed"
pushed_messages(){   # <origin address or ""> <hashes> <commit message> -> text_out, text_rc
  rm -rf "$PUSHED"; mkdir -p "$PUSHED"
  git -C "$PUSHED" init -q >/dev/null 2>&1
  [ -z "$1" ] || git -C "$PUSHED" remote add origin "$1" >/dev/null 2>&1
  git -C "$PUSHED" -c user.name=fixture -c user.email=fixture@example.invalid -c core.hooksPath=/dev/null \
    -c commit.gpgsign=false commit -q --allow-empty -m "$3" >/dev/null 2>&1
  text_out="$(
    exec 2>&1
    cd "$PUSHED" || exit 9
    export PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH"
    export WORK_NAMES_PROJECT_LIST="$PROJECTS_LOCAL" HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_HASHES="$2"
    set +u
    . "$HERE/lib/push-scope.sh" || exit 9
    . "$HERE/lib/work-names-messages.sh" || exit 9
    wnm_push_messages "git status"; rc=$?
    printf '%s\n' "$WNM_OUT"
    exit "$rc"
  )"; text_rc=$?
}
LW_MESSAGE='Move it

from the Lanternwick checkout'
pushed_messages "https://github.com/acme/Lanternwick.git" "$OTHER_HASH" "$LW_MESSAGE"
check "#4852 a commit message naming only the repository pushed to passes the push side, with that repository on the work MacBook's own list (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
pushed_messages "git@github.com:acme/Lanternwick.git" "$OTHER_HASH" "$LW_MESSAGE"
check "#4852 with the origin written the ssh way (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
pushed_messages "https://someone:made-up@github.com/acme/Lanternwick/" "$OTHER_HASH" "$LW_MESSAGE"
check "#4852 and with no .git, a closing slash and a credential in it (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
pushed_messages "" "$OTHER_HASH" "$LW_MESSAGE"
check "#4852 a checkout with no origin hands nothing over, so the name is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
pushed_messages "https://github.com/acme/Lanternwick.git" "$OTHER_HASH" 'Move it

from the Thistledown checkout'
check "#4852 another project only that list holds is still refused on the push side (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
pushed_messages "https://github.com/Globex-Corp/halcyon.git" "$OTHER_HASH" 'Move it

from the Halcyon checkout'
check "#4852 a repository pushed to whose name is on the work repository list is still refused (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
pushed_messages "https://github.com/acme/InkwellCove.git" "$INKWELL_HASH" 'Move it

from the InkwellCove checkout'
check "#4852 and so is one whose name is a hashed work project (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
rm -f "$LOCALDIR/projects.local.txt"
# Cannot tell is refused, never passed (L98, L345).
rm -f "$LIST"
repo_texts "$STREAM_REPO"
check "an unreadable list is refused, never read as clean (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
check "and says what could not be read: $text_out" has "$text_out" "work repository list"
printf '{"repos":[]}\n' > "$LIST"
repo_texts 'commit 1a2b3c4\0clean\n'
check "an empty list is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
printf '{"repos":[{"owner":"Globex-Corp"}]}\n' > "$LIST"
repo_texts 'commit 1a2b3c4\0clean\n'
check "a list of the wrong shape is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"}]}\n' > "$LIST"
wall_begin work-repos-hung-gh
text_out="$( printf 'commit 1a2b3c4\0clean\n' | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" FAKE_GH_HANG=1 HOME="$EMPTY_HOME" WORK_NAMES_PROJECT_LIST="$PROJECTS" \
  WORK_NAMES_REPOS_BUDGET_SECONDS=3 python3 "$SCAN" --texts0-from - --work-repos 2>&1 )"; text_rc=$?
wall_within 15 30; hung_rc=$?
check "a list that does not answer inside the budget is refused (exit $text_rc): $text_out" [ "$text_rc" -eq 2 ]
check "and the scan stops at its budget, not at gh's own wait ($WALL_SAID)" [ "$hung_rc" -eq 0 ]
file_out="$( cd "$T" && PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" python3 "$SCAN" --root "$T" --work-repos clean.md 2>&1 )"; file_rc=$?
check "the file scan never takes the list (exit $file_rc): $file_out" [ "$file_rc" -eq 2 ]
check "and says it is for text only: $file_out" has "$file_out" "only with --texts0-from"

# ---------------------------------------------------------------- 8. the two published documents
# claude-config#2252: README.md and DESIGN.md at the root are the manual and the design record a
# stranger reads first, so the file scan also matches the hashed work MacBook projects there, and a
# work organisation's web or email domain, where #1568 lets every other file keep a product name as
# vocabulary. The project here is invented and handed in by hash, as WORK_PROJECTS holds the real.
DOCS="$WORK/docs"; mkdir -p "$DOCS/sub"
printf '# Manual\n\nNothing named here.\n' > "$DOCS/README.md"
printf '# Design\n\nA work project, never named.\n' > "$DOCS/DESIGN.md"
printf '# Manual\n\nOn 2026-10-21 the InkwellCove checkout opened every session with a warning.\n' > "$DOCS/named-readme.md"
printf '# Design\n\nmail it to dan@%s.com\n' "$(printf '%s' "$FAKE_ORG" | tr -d '-' | tr '[:upper:]' '[:lower:]')" > "$DOCS/named-design.md"
docs_scan(){   # $1 = hashes  $2.. = files relative to $DOCS -> scan_out, scan_rc
  local h="$1"; shift
  scan_out="$( cd "$DOCS" && HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" HOOK_TESTS_RUNNING=1 \
    WORK_NAMES_PROJECT_HASHES="$h" python3 "$SCAN" --root "$DOCS" "$@" 2>&1 )"; scan_rc=$?
}
docs_scan "$INKWELL_HASH" README.md DESIGN.md
check "#2252 (control) a README and DESIGN.md naming no work project are clean (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 0 ]
check "#2252 and the summary says the two documents were checked for the hashed projects: $scan_out" has "$scan_out" "1 hashed work MacBook project in README.md and DESIGN.md"
cp "$DOCS/named-readme.md" "$DOCS/README.md"
cp "$DOCS/named-design.md" "$DOCS/DESIGN.md"
docs_scan "$INKWELL_HASH" README.md
check "#2252 a README naming a hashed work project is refused (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 1 ]
check "#2252 and named by file and line as a work repository: $scan_out" has "$scan_out" "README.md:3: a work repository or owner name"
check "#2252 and never repeated: $scan_out" lacks "$(printf '%s' "$scan_out" | tr '[:upper:]' '[:lower:]')" "inkwellcove"
docs_scan "$INKWELL_HASH" ./README.md
check "#2252 the README is recognised however its path is spelled (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 1 ]
docs_scan "$INKWELL_HASH" DESIGN.md
check "#2252 DESIGN.md writing a work organisation's domain is refused (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 1 ]
check "#2252 and the hit says it is a domain: $scan_out" has "$scan_out" "DESIGN.md:3: a work organisation's web or email domain"
docs_scan "$OTHER_HASH" README.md
check "#2252 (control) with that hash absent the same README passes, so the hit came from the hash (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 0 ]
cp "$DOCS/named-readme.md" "$DOCS/sub/README.md"
docs_scan "$INKWELL_HASH" named-readme.md named-design.md sub/README.md
check "#2252 (control) any other file, a nested README included, keeps #1568's rule (exit $scan_rc): $scan_out" [ "$scan_rc" -eq 0 ]

# ---------------------------------------------------------------- 9. its test settings, outside a test
# claude-config#2231: the scanner is asked by gates that read Claude Code's own environment, so a
# setting meant for its tests must not be honoured anywhere else. A reader named there that answers
# "nothing registered" would empty the registry half on every real run; the extra hashes are honoured
# under the same marker, so one rule decides every setting.
printf 'require("fs").writeFileSync(process.env.READER_RAN, "ran"); console.log(JSON.stringify({state: "missing", file: "/nowhere/repos.local.json"}))\n' > "$WORK/marking-reader.js"
reader_texts(){   # $1 = the test marker's value -> text_out, text_rc
  rm -f "$WORK/reader-ran"
  text_out="$( printf 'commit 1a2b3c4\0Fix the %s reader\n' "$FAKE_ORG" | HOME="$EMPTY_HOME" WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" \
    WORK_NAMES_REGISTRY_READER="$WORK/marking-reader.js" READER_RAN="$WORK/reader-ran" HOOK_TESTS_RUNNING="$1" \
    python3 "$SCAN" --texts0-from - 2>&1 )"; text_rc=$?
}
reader_texts 1
check "#2231 (control) under the test marker the named registry reader is asked: $text_out" [ -e "$WORK/reader-ran" ]
check "#2231 (control) and the extra hash finds the invented organisation (exit $text_rc): $text_out" [ "$text_rc" -eq 1 ]
reader_texts ""
check "#2231 outside a test run a registry reader named in the environment is never run: $text_out" [ ! -e "$WORK/reader-ran" ]
check "#2231 outside a test run the extra hashes are not honoured (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
reader_texts 0
check "#2231 nor with the marker set to anything but 1: $text_out" [ ! -e "$WORK/reader-ran" ]
check "#2231 and the extra hashes not honoured with it either (exit $text_rc): $text_out" [ "$text_rc" -eq 0 ]
reader_texts ""
check "#2231 outside a test run the default reader reads the registry under HOME: $text_out" has "$text_out" "$EMPTY_HOME/.claude/skills/pennie-dev-update/repos.local.json"
# The project list is a test setting too: a CLAUDE.md named there that lists nothing would take the
# work MacBook's projects out of every real message check. One that cannot be read shows which file
# was asked for, so the case needs no list of its own.
list_texts(){   # $1 = the test marker's value -> text_out, text_rc
  text_out="$( printf 'commit 1a2b3c4\0clean\n' | PATH="$GHBIN:$PATH" FAKE_LIST="$LIST" HOME="$EMPTY_HOME" \
    WORK_NAMES_PROJECT_LIST="$WORK/nowhere/CLAUDE.md" HOOK_TESTS_RUNNING="$1" \
    python3 "$SCAN" --texts0-from - --work-repos 2>&1 )"; text_rc=$?
}
list_texts 1
check "#2231 (control) under the test marker the named project list is read (exit $text_rc): $text_out" has "$text_out" "$WORK/nowhere/CLAUDE.md"
list_texts ""
check "#2231 outside a test run a project list named in the environment is never read: $text_out" lacks "$text_out" "$WORK/nowhere/CLAUDE.md"
list_texts 0
check "#2231 nor with the marker set to anything but 1: $text_out" lacks "$text_out" "$WORK/nowhere/CLAUDE.md"
# The work repository list's budget is not a test setting: check-work-names-merge.sh hands in what is
# left of its own timeout. So it is honoured always, and may only shorten the default of 30, never
# lengthen it, so no value named in the environment can hold the scan past the calling hook.
budget_of(){   # $1 = the value, or "unset" -> the budget the scan would use, or "refused"
  if [ "$1" = unset ]; then
    env -u WORK_NAMES_REPOS_BUDGET_SECONDS -u HOOK_TESTS_RUNNING python3 -B -c "$BUDGET_PY" "$SCAN" 2>&1
  else
    env -u HOOK_TESTS_RUNNING WORK_NAMES_REPOS_BUDGET_SECONDS="$1" python3 -B -c "$BUDGET_PY" "$SCAN" 2>&1
  fi
}
BUDGET_PY='import importlib.util, sys
spec = importlib.util.spec_from_file_location("work_names", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
try:
    print("%g" % mod.repos_budget())
except ValueError:
    print("refused")'
check "#2231 (control) the repository list budget is 30 seconds when unset: $(budget_of unset)" [ "$(budget_of unset)" = 30 ]
check "#2231 (control) a shorter budget handed in is honoured outside a test run: $(budget_of 12)" [ "$(budget_of 12)" = 12 ]
check "#2231 a longer budget named in the environment is capped at 30: $(budget_of 1000)" [ "$(budget_of 1000)" = 30 ]
check "#2231 an infinite budget is capped too: $(budget_of inf)" [ "$(budget_of inf)" = 30 ]
check "#2231 a budget that is not a number is refused, never believed: $(budget_of nan)" [ "$(budget_of nan)" = refused ]
check "#2231 nor is one that is a word: $(budget_of lots)" [ "$(budget_of lots)" = refused ]

# The two built in hashes cover every owner in the registry on a Mac that has one, so the check CI
# runs (with no registry) is the same check for the organisations that matter. Only measurable where
# a registry is, and said plainly where it is not, never failed for it (L411).
cover_out="$(python3 "$SCAN" --uncovered-owners 2>&1)"; cover_rc=$?
case "$cover_out" in
  *"no dev update registry"*) echo "note: this machine has no dev update registry, so whether the built in names cover its owners was not measured here." ;;
  *) check "every owner in this Mac's registry is one the built in names cover (exit $cover_rc): $cover_out" [ "$cover_rc" -eq 0 ] ;;
esac

# #2444: loading lib/work-names.py by path, as the budget checks above do, must never leave bytecode
# in lib/ (the class that broke #2422's CI, #2080). Only a check while this suite's own programs run
# with bytecode on, as a new caller of the scanner would: the runner and arming turn it off for every
# suite (#2751), which would pass a writer here unseen. And only a check where their bytecode lands
# in $WORK/pyc, where it is counted: the standard library they import is written there on the first
# run, the control that the folder is honoured (L322).
bc_flag="$(python3 -c 'import sys; print(sys.flags.dont_write_bytecode, sys.pycache_prefix)' 2>&1)"
check "#2751 this suite's own programs run with bytecode on, written under this run's folder, so the checks below can see a writer in it (flag, folder: $bc_flag)" [ "$bc_flag" = "0 $WORK/pyc" ]
any_pyc="$(find "$WORK/pyc" -name '*.pyc' 2>/dev/null | wc -l | tr -d ' ')"
check "#2757 control: this suite's programs wrote bytecode into its own folder ($any_pyc files)" [ "$any_pyc" -gt 0 ]
wn_pyc="$(find "$WORK/pyc" -name 'work-names*.pyc' 2>/dev/null | sed 's#.*/##' | paste -sd' ' -)"
check "#2444 nothing this suite runs leaves work-names bytecode (found: ${wn_pyc:-none})" [ -z "$wn_pyc" ]
# And for every module in lib/, not work-names.py alone (#2080 checked only shell-words.py), in the
# folder the prefix mirrors lib/ into. Another suite's writes are no longer seen here (#2757): the
# runner's PYTHONDONTWRITEBYTECODE and test-lib-bytecode-importers.sh are what stop those.
lib_pyc="$(find "$WORK/pyc" -path '*/hooks/lib/*' -name '*.pyc' 2>/dev/null | sed 's#.*/##' | paste -sd' ' -)"
check "#2444 no module in lib/ gained bytecode from this suite's programs (found: ${lib_pyc:-none})" [ -z "$lib_pyc" ]

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
