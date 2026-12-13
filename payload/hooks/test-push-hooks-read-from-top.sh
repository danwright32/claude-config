#!/usr/bin/env bash
# test-push-hooks-read-from-top.sh: a push hook finds the top of the repository before it reads a
# path in it (claude-config#4050).
#
# ps_repo_dir answers the folder the push runs in, which is a subfolder whenever the push is typed
# in one. Git reads a pathspec, lists a tree and archives one relative to the folder it runs in,
# and a file test on a path written from the top finds nothing there. So a hook that reads before
# it stands at the top judges the subfolder alone, or nothing, and says nothing about it.
#
# WHAT IS SCANNED: every hook in this folder (not a suite, not a library) that asks ps_is_git_push
# and takes ps_repo_dir's answer into a variable. From that line until the hook stands at the top
# (a cd into a variable filled from `git rev-parse --show-toplevel`, or a call of pc_resolve, which
# moves there), or to the end of the file where it never does, no line may:
#   1. run git with a pathspec after `--`, or list, search or archive a tree (ls-files, ls-tree
#      without --full-tree, grep, archive, checkout-index, status), unless the git names a folder of
#      its own with -C that is not the one ps_repo_dir answered;
#   2. test a file by a path written out relative to the working folder (`[ -f tests/x.sh ]`);
#   3. hand the folder ps_repo_dir answered to a program as an option's value (`--repo "$repo_dir"`).
# And a hook that takes ps_pending_files, whose paths are written from the top, must find the top
# somewhere after it asks ps_repo_dir.
#
# One reading goes the other way. pc_resolve reads the paths a git add names in the folder the
# shell stands in, and those are written from the folder the command was typed in. So a hook that
# has moved to the top goes back to the folder it kept (a cd, on a line of its own, into a variable
# filled from "$PWD") before it calls pc_resolve, which moves to the top itself.
#
# A hook that reads ps_pending_files in that folder from where it stands (in a subshell that enters
# it, or through ps_pending_files_in) asks, within the lines that follow, whether it got an answer:
# `[ -n "$list" ] ||`. The reader always prints a verdict line, so an empty answer means the folder
# could not be entered, and a hook that goes on reads it as a commit taking nothing beyond the
# index and lets the push through unjudged.
#
# The same goes for the folder's name. A hook that asks git what the folder it kept is called from
# the top (`git rev-parse --show-prefix` in a subshell that enters it, or ps_folder_from_top) tests
# the answer's exit code on that line, `)" ||`: nothing printed is the answer for the top itself,
# so a folder that could not be entered reads as a push typed at the top, and the folder's own
# reading is dropped with nothing said.
#
# And a hook that has entered a work tree and cannot find its top, or cannot enter it, does not
# exit 0 on that line: it refuses, or says what it did not judge. The line that asks git for the
# top, the test that the answer is not empty and the cd into it are the three read. A stand down
# written any other way is not seen here; each hook's own suite fires it with a git that cannot
# name the top.
#
# WHAT IS NOT: a hook that takes ps_repo_dirs (each folder is handed on with git -C), a hook that
# reads the push some other way than ps_repo_dir, a path read inside a library a hook calls, and a
# path held in a variable. A hook that stands at the top and then reads the folder the command
# runs in does so under a name of its own, which this passes: it is a choice written down, not a
# reading taken from wherever the shell happened to stand.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.pushtop.XXXXXXXX")" || WORKDIR=""
case "${WORKDIR%/}" in
  ''|/|"${HOME%/}") echo "$(basename "${BASH_SOURCE[0]}"): refusing to run: throwaway directory came back as '$WORKDIR'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORKDIR"' EXIT

pass=0
fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }

# One pass over each file. Prints `SCANNED <file>` for every hook it judged and
# `FINDING <file>:<line>: <what>: <the line>` for every line it refuses.
cat > "$WORKDIR/scan.py" <<'PY'
import os
import re
import sys

TOOK = re.compile(r'(\w+)="\$\(ps_repo_dir "')
TOP = re.compile(r'(\w+)="\$\(git rev-parse --show-toplevel\b')
GIT = re.compile(r'\bgit\b([^|;)]*)')
LISTS = re.compile(r'(?<![-\w])(ls-files|ls-tree|grep|archive|checkout-index|status)(?![-\w])')
PATHSPEC = re.compile(r'\s--\s+\S')
FILE_TEST = re.compile(r'\[\[?\s+-[fxdersL]\s+"?([^"$/~\s\]][^\s\]"]*)')
MOVES = re.compile(r'(^|[;&|(\s])pc_resolve\b')
KEPT = re.compile(r'(\w+)="\$PWD"')
TAKES = re.compile(r'(\w+)="\$\((?:cd [^&]*&&\s*ps_pending_files|ps_pending_files_in)\b')
ASK_WITHIN = 8
NAMES = re.compile(r'\w+="\$\((?:cd [^&]*&&\s*git rev-parse --show-prefix|ps_folder_from_top)\b')
TESTED = re.compile(r'\)"\s*\|\|')
SILENT = re.compile(r'\|\|\s*exit 0\b')


def scan(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().split("\n")
    text = "\n".join(lines)
    if "ps_is_git_push" not in text:
        return None
    start = folder = None
    for i, line in enumerate(lines):
        if line.lstrip().startswith("#"):
            continue
        m = TOOK.search(line)
        if m:
            start, folder = i, m.group(1)
            break
    if start is None:
        return None
    found = []
    tops = set()
    kept = set()
    found_top = False
    stands = False
    moved = False
    takes_pending = None
    for i in range(start + 1, len(lines)):
        line = lines[i]
        if line.lstrip().startswith("#"):
            continue
        if "ps_pending_files" in line and takes_pending is None:
            takes_pending = i
        if NAMES.search(line) and not TESTED.search(line):
            found.append((i + 1, "names the folder it kept from the top and never asks whether git answered", line.strip()))
        m = TAKES.search(line)
        if m:
            asks = re.compile(r'\[ -n "\$\{?%s\}?" \] \|\|' % re.escape(m.group(1)))
            after = [l for l in lines[i + 1:] if not l.lstrip().startswith("#")][:ASK_WITHIN]
            if not any(asks.search(l) for l in after):
                found.append((i + 1, "takes ps_pending_files in another folder and never asks whether the reading happened", line.strip()))
        silent = False
        if tops and SILENT.search(line):
            names = "|".join(sorted(tops))
            silent = bool(re.match(r'\s*(\[ -n "\$\{?(%s)\}?" \]|cd "\$\{?(%s)\}?"( 2>/dev/null)?) \|\|' % (names, names), line))
        m = TOP.search(line)
        if m:
            tops.add(m.group(1))
            found_top = True
            silent = silent or bool(SILENT.search(line))
        if silent:
            found.append((i + 1, "exits 0 with nothing said when the top of the repository cannot be found or entered", line.strip()))
        m = KEPT.search(line)
        if m:
            kept.add(m.group(1))
        if kept and re.match(r'\s*cd "\$\{?(%s)\}?"' % "|".join(sorted(kept)), line):
            stands = False
            moved = False
        if MOVES.search(line) and "()" not in line:
            if moved:
                found.append((i + 1, "calls pc_resolve from the top, where a path a git add names is not the file the command typed", line.strip()))
            found_top = True
            stands = True
        if tops and re.search(r'\bcd "\$\{?(%s)\}?"' % "|".join(sorted(tops)), line):
            stands = True
            moved = True
        if stands:
            continue
        for g in GIT.finditer(line):
            rest = g.group(1)
            named = re.search(r'-C "\$\{?(\w+)\}?', rest)
            if named and named.group(1) != folder:
                continue
            what = None
            if LISTS.search(rest) and "--full-tree" not in rest:
                what = "lists, searches or archives a tree"
            elif PATHSPEC.search(rest):
                what = "hands git a pathspec"
            if what:
                found.append((i + 1, what + " before the hook stands at the top", line.strip()))
                break
        m = FILE_TEST.search(line)
        if m:
            found.append((i + 1, "tests a file by a path relative to the working folder before the hook stands at the top", line.strip()))
        if re.search(r'--[a-z][a-z-]*[= ]"\$\{?%s\}?"' % re.escape(folder), line):
            found.append((i + 1, "hands the folder the push runs in to a program as the repository", line.strip()))
    if takes_pending is not None and not found_top:
        found.append((takes_pending + 1, "takes ps_pending_files, whose paths are written from the top, and never finds the top", lines[takes_pending].strip()))
    return found


def main(argv):
    folder = argv[1]
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".sh") or name.startswith("test-"):
            continue
        path = os.path.join(folder, name)
        if not os.path.isfile(path):
            continue
        found = scan(path)
        if found is None:
            continue
        print("SCANNED %s" % name)
        for line_no, what, line in found:
            print("FINDING %s:%d: %s: %s" % (name, line_no, what, line))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
PY
scan_dir(){ python3 "$WORKDIR/scan.py" "$1" 2>&1; }

# ---------------------------------------------------------------------------------------------
# 1. The scan itself, on small hooks. Each refused shape is the line a real gate held before it
#    was moved to the top, so a scan that stopped seeing one is caught here (L1).
# ---------------------------------------------------------------------------------------------
F="$WORKDIR/fixtures"; mkdir -p "$F"
head_of(){ printf '%s\n' '#!/usr/bin/env bash' 'ps_is_git_push "$cmd" || exit 0' 'repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0' 'cd "$repo_dir" 2>/dev/null || exit 0'; }
to_top(){ printf '%s\n' 'top="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 2' 'cd "$top" 2>/dev/null || exit 2'; }

{ head_of; printf '%s\n' '[ -f payload/hooks/run-all-tests.sh ] || exit 0'; } > "$F/bad-marker.sh"
{ head_of; printf '%s\n' 'committed_diff="$(git diff "$from" HEAD -- . "${EXCLUDES[@]}" 2>/dev/null)"'; } > "$F/bad-pathspec.sh"
{ head_of; printf '%s\n' 'head_roots="$(git ls-tree --name-only HEAD 2>/dev/null | python3 "$DETECTOR" roots 2>/dev/null)"'; } > "$F/bad-list.sh"
{ head_of; printf '%s\n' 'own_record="$(git ls-files -- '"'"'*bundle-budget.txt'"'"' 2>/dev/null | awk '"'"'NR==1'"'"')"'; } > "$F/bad-ls-files.sh"
{ head_of; printf '%s\n' 'out="$(python3 "$SCANNER" --repo "$repo_dir" --head HEAD --base "$from" 2>&1)"'; } > "$F/bad-handed.sh"
{ head_of; printf '%s\n' 'pending_list="$(ps_pending_files "$cmd")"'; } > "$F/bad-pending.sh"
# The top found and never entered: the reading is still taken in the folder the push runs in.
{ head_of; printf '%s\n' 'pending_diff="$(git diff --cached -- . 2>/dev/null)"' 'top="$(git rev-parse --show-toplevel 2>/dev/null)"'; } > "$F/bad-top-late.sh"
# A git that names the folder the push runs in with -C reads there as surely as one run in it.
{ head_of; printf '%s\n' 'tracked="$(git -C "$repo_dir" ls-files 2>/dev/null)"'; } > "$F/bad-dash-c.sh"

{ head_of; to_top; printf '%s\n' '[ -f payload/hooks/run-all-tests.sh ] || exit 0' 'committed_diff="$(git diff "$from" HEAD -- . 2>/dev/null)"' 'tracked="$(git ls-files 2>/dev/null)"'; } > "$F/good-top-first.sh"
{ head_of; printf '%s\n' 'pc_resolve "$cmd"' 'tracked="$(git ls-files 2>/dev/null)"'; } > "$F/good-pc-resolve.sh"
{ head_of; printf '%s\n' 'repo_dir="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 2' 'cd "$repo_dir" 2>/dev/null || exit 2' '[ -x tests/run-on-linux.sh ] || exit 0'; } > "$F/good-same-name.sh"
# No path is read at all, so there is nothing the folder could cut.
{ head_of; printf '%s\n' 'diff="$(git diff "$from" HEAD 2>/dev/null)"' 'names="$(git diff --name-status "$from" HEAD 2>/dev/null)"' '[ -n "$diff" ] || exit 0' '[ -f "$DETECTOR" ] || exit 0'; } > "$F/good-no-path.sh"
# The top is named on each git instead of entered.
{ head_of; printf '%s\n' 'repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 2' 'pending_list="$(ps_pending_files "$cmd")"' 'one="$(git -C "$repo_root" diff -- "$f" 2>/dev/null)"' '[ -f "$repo_root/$f" ] || exit 0'; } > "$F/good-dash-c-top.sh"
# The folder the command runs in, read on purpose under a name of its own, after the top.
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'out="$(python3 "$SCANNER" --repo "$run_dir" 2>&1)"'; } > "$F/good-named-folder.sh"
# pc_resolve called once the hook has moved to the top reads a git add's paths there, and called
# after going back to the folder the hook kept, it reads them where they were typed.
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' '[ -f payload/hooks/run-all-tests.sh ] || exit 0' 'pc_resolve "$cmd"'; } > "$F/bad-pc-resolve-at-top.sh"
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' '[ -f payload/hooks/run-all-tests.sh ] || exit 0' 'cd "$run_dir" 2>/dev/null || exit 0' 'pc_resolve "$cmd"'; } > "$F/good-pc-resolve-back.sh"
# Back in the folder it kept, the hook no longer stands at the top, so a path read there is refused.
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'cd "$run_dir" 2>/dev/null || exit 0' '[ -f payload/hooks/run-all-tests.sh ] || exit 0' 'pc_resolve "$cmd"'; } > "$F/bad-read-after-back.sh"
# The add's paths read in the folder the hook kept, with the answer never asked for: a folder that
# cannot be entered then reads as a commit taking nothing. Either spelling, and the one that asks.
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'pending_list="$(cd "$run_dir" 2>/dev/null && ps_pending_files "$cmd")"' '[ "${pending_list%%WIDENED*}" = "" ] && scope_unknown=1'; } > "$F/bad-pending-unasked.sh"
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'pending_list="$(ps_pending_files_in "$run_dir" "$cmd")"' '[ "${pending_list%%WIDENED*}" = "" ] && scope_unknown=1'; } > "$F/bad-pending-in-unasked.sh"
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'pending_list="$(ps_pending_files_in "$run_dir" "$cmd")"' '# An empty answer is a reading that did not happen.' '[ -n "$pending_list" ] || exit 2' '[ "${pending_list%%WIDENED*}" = "" ] && scope_unknown=1'; } > "$F/good-pending-asked.sh"
# The kept folder's name from the top, with the answer's exit code never tested: a folder that
# cannot be entered then reads as the top. Either spelling, and the one that tests it.
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'sub="$(cd "$run_dir" 2>/dev/null && git rev-parse --show-prefix 2>/dev/null)"' '[ -z "$sub" ] && exit 0'; } > "$F/bad-name-untested.sh"
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'sub="$(ps_folder_from_top "$run_dir")"' '[ -z "$sub" ] && exit 0'; } > "$F/bad-name-in-untested.sh"
{ head_of; printf '%s\n' 'run_dir="$PWD"'; to_top; printf '%s\n' 'sub="$(ps_folder_from_top "$run_dir")" || exit 2' '[ -z "$sub" ] && exit 0'; } > "$F/good-name-tested.sh"
# A top that cannot be found, an empty answer, or a top that cannot be entered, each exiting 0 with
# nothing said: the hook has entered a work tree, so this is a push it could not judge.
{ head_of; printf '%s\n' 'top="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0' 'cd "$top" 2>/dev/null || exit 2'; } > "$F/bad-top-silent.sh"
{ head_of; printf '%s\n' 'top="$(git rev-parse --show-toplevel 2>/dev/null)"' '[ -n "$top" ] || exit 0' 'cd "$top" 2>/dev/null || exit 2'; } > "$F/bad-top-empty-silent.sh"
{ head_of; printf '%s\n' 'top="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 2' 'cd "$top" 2>/dev/null || exit 0'; } > "$F/bad-top-cd-silent.sh"
# Not a push hook, and a push hook that never asks ps_repo_dir: neither is judged.
printf '%s\n' '#!/usr/bin/env bash' 'repo_dir="$(ps_repo_dir "$cmd" "$cwd" ps_is_git_add)" || exit 0' '[ -f payload/x ] || exit 0' > "$F/other-action.sh"
printf '%s\n' '#!/usr/bin/env bash' 'ps_is_git_push "$cmd" || exit 0' '[ -f payload/x ] || exit 0' > "$F/no-folder.sh"
# A suite is never scanned, whatever it holds.
{ head_of; printf '%s\n' '[ -f payload/hooks/run-all-tests.sh ] || exit 0'; } > "$F/test-a-suite.sh"

out="$(scan_dir "$F")"
want_finding(){  # $1 = fixture, $2 = words its finding must carry
  case "$out" in
    *"FINDING $1:"*"$2"*) ok ;;
    *) bad "the scan must refuse $1 ($2); it said: $(printf '%s\n' "$out" | grep -F "$1" | tr '\n' ' ')" ;;
  esac
}
want_clean(){  # $1 = fixture
  case $'\n'"$out"$'\n' in
    *"FINDING $1:"*) bad "the scan must pass $1; it said: $(printf '%s\n' "$out" | grep -F "FINDING $1:" | tr '\n' ' ')" ;;
    *$'\n'"SCANNED $1"$'\n'*) ok ;;
    *) bad "the scan must have judged $1, and did not list it as scanned" ;;
  esac
}
want_unjudged(){  # $1 = fixture
  case "$out" in
    *"$1"*) bad "the scan must leave $1 alone; it said: $(printf '%s\n' "$out" | grep -F "$1" | tr '\n' ' ')" ;;
    *) ok ;;
  esac
}
want_finding bad-marker.sh "tests a file by a path relative to the working folder"
want_finding bad-pathspec.sh "hands git a pathspec"
want_finding bad-list.sh "lists, searches or archives a tree"
want_finding bad-ls-files.sh "lists, searches or archives a tree"
want_finding bad-handed.sh "hands the folder the push runs in to a program"
want_finding bad-pending.sh "never finds the top"
want_finding bad-top-late.sh "hands git a pathspec"
want_finding bad-dash-c.sh "lists, searches or archives a tree"
want_finding bad-pc-resolve-at-top.sh "calls pc_resolve from the top"
want_finding bad-pending-unasked.sh "never asks whether the reading happened"
want_finding bad-pending-in-unasked.sh "never asks whether the reading happened"
want_finding bad-name-untested.sh "never asks whether git answered"
want_finding bad-name-in-untested.sh "never asks whether git answered"
want_finding bad-top-silent.sh "exits 0 with nothing said when the top"
want_finding bad-top-empty-silent.sh "exits 0 with nothing said when the top"
want_finding bad-top-cd-silent.sh "exits 0 with nothing said when the top"
want_finding bad-read-after-back.sh "tests a file by a path relative to the working folder"
want_clean good-top-first.sh
want_clean good-pc-resolve.sh
want_clean good-same-name.sh
want_clean good-no-path.sh
want_clean good-dash-c-top.sh
want_clean good-named-folder.sh
want_clean good-pc-resolve-back.sh
want_clean good-pending-asked.sh
want_clean good-name-tested.sh
want_unjudged other-action.sh
want_unjudged no-folder.sh
want_unjudged test-a-suite.sh

# ---------------------------------------------------------------------------------------------
# 2. The hooks beside this suite.
# ---------------------------------------------------------------------------------------------
real="$(scan_dir "$DIR")"
scanned="$(printf '%s\n' "$real" | grep -c '^SCANNED ' || true)"
findings="$(printf '%s\n' "$real" | grep '^FINDING ' || true)"
# A scan that judged nothing reads the same as one that judged everything clean (L98), so the hooks
# this was written for must be among the ones it judged.
for must in check-duplication.sh check-style-guide.sh check-deferrals.sh scanners-before-push.sh linux-sections-before-push.sh; do
  case $'\n'"$real"$'\n' in
    *$'\n'"SCANNED $must"$'\n'*) ok ;;
    *) bad "the scan did not judge $must, a push hook that takes ps_repo_dir's answer, so its clean result covers less than it reads as covering" ;;
  esac
done
if [ -z "$findings" ]; then
  ok
else
  bad "a push hook reads a path in the repository before it stands at the top, so a push typed in a subfolder is judged on that folder alone, or not at all. After the hook's cd into the folder ps_repo_dir answered, ask git for the top (git rev-parse --show-toplevel), cd there, and read from there; keep the folder the command runs in under a name of its own for what is written relative to it (the paths a git add names), and cd back into it on a line of its own before a call of pc_resolve, which reads those paths where the shell stands and then moves to the top itself. A hook that reads ps_pending_files in that folder from the top asks for it through ps_pending_files_in and refuses, or says it skipped, when the answer is empty: a folder that could not be entered is not a commit that takes nothing. And a hook that names that folder from the top asks through ps_folder_from_top and tests its exit code on the same line: nothing printed is the answer for the top, so an unanswered question reads as a push typed there. A hook that cannot find the top, or enter it, refuses or says what it did not judge, and never exits 0 on that line."
  printf '%s\n' "$findings" | sed 's/^FINDING /  /'
fi
echo "push hooks judged: $scanned"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
