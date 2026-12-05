#!/usr/bin/env bash
# deferral-edit-check.sh says nothing about a file nothing will ever push (claude-config#3987).
#
# The edit check's remedy is an issue number beside the line, and its backstop is the push gate.
# Neither means anything for a memory note or a draft in a folder that is no repository, so the
# hook stays quiet there. It still speaks for a file inside a git work tree, and for a file in an
# installed config that claude-sync sends from, whose push never passes the push gate. Whenever it
# cannot tell which of those a file is, it judges the edit.
#
# The REAL hook is driven with PostToolUse payloads on stdin, against a stand in home and throwaway
# folders built here. Every clean row sits beside a refused row of the same shape, so a hook that
# stopped reading would fail the refused one rather than passing both. The rest of the edit check
# is covered by test-check-deferrals.sh.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EDIT_HOOK="$DIR/deferral-edit-check.sh"
DETECTOR="$DIR/lib/deferrals.py"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
finish() {
  echo
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [[ "$fail" -eq 0 ]]
}

INSTALLED_FILES=(deferral-edit-check.sh lib/deferrals.py lib/deferral-phrases.txt lib/push-scope.sh
                 lib/synced-trees.sh lib/unmanaged-skills.sh)
for f in "${INSTALLED_FILES[@]}"; do
  [ -f "$DIR/$f" ] || { check "$f is beside this suite" "missing, so nothing can be driven"; finish; exit 1; }
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.deferral-edit.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "test-deferral-edit-check: refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

# Every row that expects quiet needs a folder git itself calls no repository, all the way up. A
# temporary folder inside a checkout, or on a mount git will not look above, would turn each of
# them into a refusal for a reason that is not the hook's.
probe="$(LC_ALL=C git -C "$WORK" rev-parse --is-inside-work-tree 2>&1)"; probe_rc=$?
if [ "$probe_rc" -ne 128 ] || [[ "$probe" != *"not a git repository (or any of the parent directories)"* ]]; then
  printf 'SUITE-UNMEASURED %s\n' "git does not call the throwaway folder $WORK outside every repository (exit $probe_rc: $probe), so no row here can be measured"
  exit 3
fi

# A stand in home holding an installed config: the hook and the libraries it loads, as a pull
# leaves them, beside what a Mac keeps for itself.
HOME_DIR="$WORK/home"
CFG="$HOME_DIR/.claude"
mkdir -p "$CFG/hooks/lib"
for f in "${INSTALLED_FILES[@]}"; do cp "$DIR/$f" "$CFG/hooks/$f"; done
INSTALLED_HOOK="$CFG/hooks/deferral-edit-check.sh"

run_hook() {  # run_hook <hook file> <home> <json payload> -> RC, MSG
  MSG="$(printf '%s' "$3" | env HOME="$2" bash "$1" 2>&1 >/dev/null)"; RC=$?
}
run_edit() { run_hook "$INSTALLED_HOOK" "$HOME_DIR" "$1"; }
want_rc() {  # want_rc <expected> <desc>
  if [ "$RC" = "$1" ]; then check "$2" ok; else check "$2" "expected exit $1, got $RC; said: ${MSG:0:300}"; fi
}
want_says() {  # want_says <needle> <desc>
  case "$MSG" in *"$1"*) check "$2" ok ;; *) check "$2" "message did not say [$1], said: ${MSG:0:300}" ;; esac
}
want_silent() {  # want_silent <desc>
  if [ -z "$MSG" ]; then check "$1" ok; else check "$1" "expected nothing on stderr, got: ${MSG:0:200}"; fi
}
edit_payload() {  # edit_payload <tool> <file> <new_string or content> [old_string]
  python3 - "$1" "$2" "$3" "${4:-}" <<'PY'
import json, sys
tool, path, new, old = sys.argv[1:5]
if tool == "Write":
    tool_input = {"file_path": path, "content": new}
else:
    tool_input = {"file_path": path, "old_string": old, "new_string": new}
sys.stdout.write(json.dumps({"tool_name": tool, "tool_input": tool_input, "tool_response": {"success": True}}))
PY
}
write_file() {  # write_file <path> <text>: the file as the tool left it
  mkdir -p "$(dirname "$1")"
  printf '%s' "$2" > "$1"
}
# One Write of <text> to <path>, with the file on disk as the tool would have left it.
wrote() {  # wrote <path> <text> -> RC, MSG
  write_file "$1" "$2"
  run_edit "$(edit_payload Write "$1" "$2")"
}

NOTE=$'# Email to the vendor\n\nDan said to leave the old address in place for now.\n'

# ---------------------------------------------------------------------------------------------
# 1. Controls: a file a push will carry is refused, as before.
# ---------------------------------------------------------------------------------------------
REPO="$WORK/repo"
mkdir -p "$REPO/docs"
git init -q "$REPO" >/dev/null 2>&1
wrote "$REPO/docs/plan.md" "$NOTE"
want_rc 2 "a markdown file inside a git repository is refused"
want_says "DEFERRAL WITHOUT AN ISSUE" "and the refusal is named"
want_says "plan.md:3: for now:" "and it names the file, the line and the phrase"

wrote "$REPO/src/a.ts" $'export const a = 1;\n// good enough for now\n'
want_rc 2 "a code comment inside a git repository is refused"

write_file "$REPO/docs/e.md" $'# Plan\n\nThe cap stays at 7 for now.\n'
run_edit "$(edit_payload Edit "$REPO/docs/e.md" 'The cap stays at 7 for now.' 'The cap is 14.')"
want_rc 2 "an Edit inside a git repository is refused"

run_edit "$(edit_payload Edit "$REPO/docs/not-written.md" 'We punt on the widget.' 'old')"
want_rc 2 "an Edit to a file that is not there, under a git repository, is refused"

# A folder reached through a link is judged by where it really is.
ln -s "$REPO/docs" "$WORK/linked-docs"
wrote "$WORK/linked-docs/via-link.md" "$NOTE"
want_rc 2 "a file reached through a linked folder that sits in a git repository is refused"

# ---------------------------------------------------------------------------------------------
# 2. A file nothing pushes: the hook says nothing.
# ---------------------------------------------------------------------------------------------
MEMORY="$CFG/projects/-Users-someone-Apps-thing/memory"
wrote "$MEMORY/feedback_vendor_email.md" "$NOTE"
want_rc 0 "a memory note carrying the phrase is not refused"
want_silent "and nothing is said about it"

wrote "$MEMORY/project_vendor.md" $'# Vendor\n\n## FOLLOW UP on the email\n\nSent Tuesday.\n'
want_rc 0 "a memory note whose heading carries a phrase is not refused"

write_file "$MEMORY/feedback_edit.md" $'# Cap\n\nDan: keep the cap at 7 for now.\n'
run_edit "$(edit_payload Edit "$MEMORY/feedback_edit.md" 'Dan: keep the cap at 7 for now.' 'Dan: the cap is 14.')"
want_rc 0 "an Edit to a memory note is not refused"
want_silent "and nothing is said about it"

wrote "$WORK/drafts/email-to-vendor.md" "$NOTE"
want_rc 0 "a draft in a folder that is no repository is not refused"
want_silent "and nothing is said about it"

wrote "$WORK/drafts/script.sh" $'#!/bin/sh\n# TODO tidy this before sending\n'
want_rc 0 "a script in a folder that is no repository is not refused"

run_edit "$(edit_payload Edit "$WORK/drafts/not-written.md" 'We punt on the widget.' 'old')"
want_rc 0 "an Edit to a file that is not there, under no repository, is not refused"

wrote "$CFG/state/session-notes/project/session/3987/draft.md" "$NOTE"
want_rc 0 "a session note under the config folder, which the sync never carries, is not refused"

# ---------------------------------------------------------------------------------------------
# 3. Controls: the installed config the sync sends from is refused, though it is no repository.
# ---------------------------------------------------------------------------------------------
TREES_LIB="$DIR/lib/synced-trees.sh"
SYNCED_TREES=()
# shellcheck source=payload/hooks/lib/synced-trees.sh
. "$TREES_LIB" 2>/dev/null
if [ "${#SYNCED_TREES[@]}" -ge 6 ]; then
  check "lib/synced-trees.sh names the trees the sync mirrors" ok
else
  check "lib/synced-trees.sh names the trees the sync mirrors" "it named ${#SYNCED_TREES[@]}, so the rows per tree below prove nothing"
fi
for t in ${SYNCED_TREES[@]+"${SYNCED_TREES[@]}"}; do
  wrote "$CFG/$t/thing/notes.md" "$NOTE"
  want_rc 2 "a file under the installed config's $t folder is refused"
done

wrote "$CFG/hooks/some-hook.sh" $'#!/bin/sh\n# TODO wire the retry\n'
want_rc 2 "a hook in the installed config is refused"
want_says "some-hook.sh:2: TODO:" "and the refusal names the line"

wrote "$CFG/CLAUDE.md" $'# Rules\n\nLeave the old rule in place for now.\n'
want_rc 2 "a rule file at the top of the installed config is refused"

# The config a hook was installed into is found from the hook's own place, whatever HOME says, and
# the user's own config is found from HOME, whichever copy of the hook runs.
mkdir -p "$WORK/other-home"
write_file "$CFG/agents/a.md" "$NOTE"
run_hook "$INSTALLED_HOOK" "$WORK/other-home" "$(edit_payload Write "$CFG/agents/a.md" "$NOTE")"
want_rc 2 "the installed hook refuses a file in its own config when HOME names another folder"
write_file "$CFG/commands/c.md" "$NOTE"
run_hook "$EDIT_HOOK" "$HOME_DIR" "$(edit_payload Write "$CFG/commands/c.md" "$NOTE")"
want_rc 2 "the checkout's hook refuses a file in the config under HOME"
run_hook "$EDIT_HOOK" "$HOME_DIR" "$(edit_payload Write "$MEMORY/feedback_vendor_email.md" "$NOTE")"
want_rc 0 "the checkout's hook does not refuse a memory note under HOME"

# The config folder reached through a link is still the config folder.
ln -s "$CFG" "$WORK/config-link"
run_edit "$(edit_payload Write "$WORK/config-link/hooks/some-hook.sh" $'#!/bin/sh\n# TODO wire the retry\n')"
want_rc 2 "a hook in the installed config, named through a linked folder, is refused"

# A path can name a folder in another case than the disk holds it in.
run_edit "$(edit_payload Write "$HOME_DIR/.CLAUDE/Hooks/some-hook.sh" $'#!/bin/sh\n# TODO wire the retry\n')"
want_rc 2 "a hook in the installed config, named in another case, is refused"

# ---------------------------------------------------------------------------------------------
# 4. A check that cannot answer: the edit is judged, as before.
# ---------------------------------------------------------------------------------------------
# Stand ins for git that run no git and end by themselves.
mkdir -p "$WORK/git-fails" "$WORK/git-fatal" "$WORK/git-quiet" "$WORK/git-odd"
printf '%s\n' '#!/bin/sh' 'echo "git: cannot run" >&2' 'exit 1' > "$WORK/git-fails/git"
printf '%s\n' '#!/bin/sh' 'echo "fatal: detected dubious ownership in repository" >&2' 'exit 128' > "$WORK/git-fatal/git"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$WORK/git-quiet/git"
printf '%s\n' '#!/bin/sh' 'echo "fatal: not a git repository (or any of the parent directories): .git" >&2' 'exit 0' > "$WORK/git-odd/git"
chmod +x "$WORK/git-fails/git" "$WORK/git-fatal/git" "$WORK/git-quiet/git" "$WORK/git-odd/git"
run_with_git() {  # run_with_git <folder holding the stand in> <json payload> -> RC, MSG
  MSG="$(printf '%s' "$2" | env HOME="$HOME_DIR" PATH="$1:$PATH" bash "$INSTALLED_HOOK" 2>&1 >/dev/null)"; RC=$?
}
DRAFT_PAYLOAD="$(edit_payload Write "$WORK/drafts/email-to-vendor.md" "$NOTE")"
run_with_git "$WORK/git-fails" "$DRAFT_PAYLOAD"
want_rc 2 "with git failing, a draft outside any repository is refused"
want_says "email-to-vendor.md:3: for now:" "and the refusal names the line"
run_with_git "$WORK/git-fatal" "$DRAFT_PAYLOAD"
want_rc 2 "with git refusing to read the folder for another reason, the draft is refused"
run_with_git "$WORK/git-quiet" "$DRAFT_PAYLOAD"
want_rc 2 "with git answering nothing, the draft is refused"
run_with_git "$WORK/git-odd" "$DRAFT_PAYLOAD"
want_rc 2 "with git saying no repository and reporting success, the draft is refused"
run_with_git "$WORK/git-fails" "$(edit_payload Write "$MEMORY/feedback_vendor_email.md" "$NOTE")"
want_rc 2 "with git failing, a memory note is refused"

# The list of trees the sync mirrors, missing from beside the hook.
NOLIST="$WORK/no-list/.claude"
mkdir -p "$NOLIST/hooks/lib"
for f in "${INSTALLED_FILES[@]}"; do
  [ "$f" = lib/synced-trees.sh ] || cp "$DIR/$f" "$NOLIST/hooks/$f"
done
run_hook "$NOLIST/hooks/deferral-edit-check.sh" "$WORK/no-list" "$DRAFT_PAYLOAD"
want_rc 2 "with the list of synced trees missing, a draft outside any repository is refused"

# A path that is not absolute names no place to ask git about.
run_edit "$(edit_payload Write "drafts/relative.md" "$NOTE")"
want_rc 2 "a file named by a relative path is refused"

# A path that climbs back out of a folder that is not there cannot be placed by its text.
run_edit "$(edit_payload Write "$WORK/drafts/not-there/../../home/.claude/hooks/some-hook.sh" $'#!/bin/sh\n# TODO wire the retry\n')"
want_rc 2 "a path into the installed config that climbs through a missing folder is refused"

# A file that is itself a link can lead anywhere.
ln -s "$REPO/docs/plan.md" "$WORK/drafts/linked-file.md"
run_edit "$(edit_payload Write "$WORK/drafts/linked-file.md" "$NOTE")"
want_rc 2 "a file that is a link is refused"

# ---------------------------------------------------------------------------------------------
# 5. The quiet is the edit hook's alone: the detector the push gate shares still judges the file.
# ---------------------------------------------------------------------------------------------
out="$(printf '%s' "$NOTE" | python3 "$DETECTOR" --file "$MEMORY/feedback_vendor_email.md")"
case "$out" in *"feedback_vendor_email.md:3: for now:"*) check "the detector still finds the line in a memory note's text" ok ;;
  *) check "the detector still finds the line in a memory note's text" "it printed [$out]" ;; esac
out="$(printf '%s' "$(edit_payload Write "$MEMORY/feedback_vendor_email.md" "$NOTE")" | python3 "$DETECTOR" --edit-payload)"
case "$out" in *"feedback_vendor_email.md:3: for now:"*) check "the detector's reading of an edit still finds it" ok ;;
  *) check "the detector's reading of an edit still finds it" "it printed [$out]" ;; esac

# The path the hook asks about is the one the detector judged.
out="$(printf '%s' "$DRAFT_PAYLOAD" | python3 "$DETECTOR" --edit-path)"; rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "$WORK/drafts/email-to-vendor.md" ]; then check "the detector prints the path an edit names" ok
else check "the detector prints the path an edit names" "exit $rc, printed [$out]"; fi
out="$(printf '%s' '{not json' | python3 "$DETECTOR" --edit-path)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then check "and prints nothing for a payload it cannot read" ok
else check "and prints nothing for a payload it cannot read" "exit $rc, printed [$out]"; fi
out="$(printf '%s' '{"tool_name":"Edit","tool_input":{"file_path":7}}' | python3 "$DETECTOR" --edit-path)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then check "and prints nothing for a path that is not text" ok
else check "and prints nothing for a path that is not text" "exit $rc, printed [$out]"; fi

finish
