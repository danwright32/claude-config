#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pass=0
fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
SCAN="$TMPROOT/scan.py"
cat > "$SCAN" <<'PY'
import os
import re
import sys

READS = "diff|log|show|ls-files|ls-tree|grep|diff-tree|diff-index|diff-files|status|blame|whatchanged|format-patch"
OPTION = r'(?:-C\s+\S+|-c\s+\S+|--[a-z-]+(?:=\S+)?|\$\{[A-Za-z_]+\[@\]\+"\$\{[A-Za-z_]+\[@\]\}"\}|"?\$\{[^}]*\}[^\s"]*"?|"?\$[A-Za-z_]+"?)'
RAW = re.compile(r'(?<![\w./$-])git((?:\s+' + OPTION + r')*)\s+(' + READS + r')(?![\w-])')
PINNED = re.compile(r'(?<![\w./$-])ps_git_read(?:\s+' + OPTION + r')*\s+(diff|show|log)(?![\w-])(.*)')
LISTING = re.compile(r'(?<![\w-])(--name-only|--name-status|--numstat|--shortstat|--stat|--raw|--quiet|--no-patch|-s)(?![\w-])')
PATCH_LOG = re.compile(r'(?<![\w-])(-p|--patch|-U\d*)(?![\w-])')
LOADS = (
    re.compile(r'(?:^|[\s;&|({])(?:\.|source|python3(?:\s+-[A-Za-z]+)*|bash|sh)\s+"?[^\s"]*?/([A-Za-z0-9_.-]+\.(?:sh|py))'),
    re.compile(r'[A-Za-z_]+="?\$\{?[A-Za-z_]+\}?"?/(?:lib/)?([A-Za-z0-9_.-]+\.(?:sh|py))'),
)
WORDS = re.compile(r'\[\s*\\?["\']git\\?["\']\s*,([^\]]*?)\\?["\'](' + READS + r')\\?["\']([^\]]*)')
WORDS_PINNED = re.compile(r'\s*\*GIT_PINNED\s*,\s*$')
WORDS_BLOB = re.compile(r'\s*,\s*\\?["\'][^"\']*:[^"\']*["\']')
WORDS_HANDED = '"${PS_GIT_PINNED[@]}"'
PY_STARTS = re.compile(r'\bsubprocess\b|\bPopen\b|\bos\.(?:system|popen|exec[a-z]*|spawn[a-z]*|posix_spawn[a-z]*)\s*\(')


def code_lines(path):
    with open(path, encoding="utf-8", errors="replace") as handle:
        lines = handle.read().split("\n")
    at = 0
    while at < len(lines):
        number, line = at + 1, lines[at]
        while line.endswith("\\") and at + 1 < len(lines):
            at += 1
            line = line[:-1] + " " + lines[at]
        at += 1
        if line.lstrip().startswith("#"):
            continue
        yield number, line


def files_on_path(root, gates):
    seen = []
    todo = list(gates)
    while todo:
        name = todo.pop()
        if name in seen or not os.path.isfile(os.path.join(root, name)):
            continue
        seen.append(name)
        for _, line in code_lines(os.path.join(root, name)):
            for pattern in LOADS:
                for match in pattern.finditer(line):
                    for candidate in ("lib/" + match.group(1), match.group(1)):
                        if os.path.isfile(os.path.join(root, candidate)):
                            todo.append(candidate)
                            break
    return sorted(seen)


def word_lists(path):
    starts, parts, at = [], [], 0
    for number, line in code_lines(path):
        starts.append((at, number))
        parts.append(line)
        at += len(line) + 1
    text = "\n".join(parts)
    for match in WORDS.finditer(text):
        yield max(number for offset, number in starts if offset <= match.start()), match, text


def findings(root, name):
    path = os.path.join(root, name)
    for number, match, text in word_lists(path):
        read, shown = match.group(2), " ".join(match.group(0).split())[:120]
        if not WORDS_PINNED.match(match.group(1)):
            yield "%s:%d: git %s, run from a list of words, does not carry the pinned settings (*GIT_PINNED right after the word git): %s" % (name, number, read, shown)
        elif WORDS_HANDED not in text:
            yield "%s:%d: git %s, run from a list of words, names GIT_PINNED in a file that never hands over PS_GIT_PINNED: %s" % (name, number, read, shown)
        elif read not in ("ls-files", "ls-tree", "grep") and not (read == "show" and WORDS_BLOB.match(match.group(3))):
            yield "%s:%d: git %s, run from a list of words, can print a patch, where PC_DIFF_AS_WRITTEN cannot be checked: %s" % (name, number, read, shown)
    for number, line in code_lines(path):
        if name.endswith(".py"):
            if PY_STARTS.search(line):
                yield "%s:%d: a Python file on the gate's path starts a program, so a git read made there is judged by nothing: %s" % (name, number, line.strip()[:120])
            continue
        for match in RAW.finditer(line):
            yield "%s:%d: git %s is not read through ps_git_read: %s" % (name, number, match.group(2), line.strip()[:120])
        for match in PINNED.finditer(line):
            rest = match.group(2)
            if "PC_DIFF_AS_WRITTEN" in rest:
                continue
            if match.group(1) == "log" and not PATCH_LOG.search(rest):
                continue
            if match.group(1) != "log" and LISTING.search(rest):
                continue
            yield "%s:%d: ps_git_read %s prints a patch without PC_DIFF_AS_WRITTEN: %s" % (name, number, match.group(1), line.strip()[:120])


HOLDS = "show|log|ls-tree|grep|diff-tree|diff-index|blame|whatchanged|format-patch|rev-list|cat-file|archive"
IN_CHECKOUT = re.compile(r'(?<![\w./$-])(?:git|ps_git_read)((?:\s+' + OPTION + r')*)\s+(diff|' + HOLDS + r')(?![\w-])(.*)')
ENDS = re.compile(r'\s\d*[<>]|[)|;&]')
STARTS = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*)\(\)\s*[({]')
RUNS = re.compile(r'(?:^|[\s;&|({])(?:python3(?:\s+-[A-Za-z]+)*|bash|sh)\s+"?[^\s"]*?/([A-Za-z0-9_.-]+\.(?:sh|py))"?([^|;&)]*)')
HANDED = re.compile(r'"\$\{?(?:PC_READING|PC__DIR|PG_DIR|reading)\}?"')


def names_a_commit(rest):
    before = rest.split(" -- ")[0]
    before = ENDS.split(before)[0]
    words = before.split()
    if "--cached" in words or "--no-index" in words:
        return False
    for word in words:
        if word.startswith("-") or "[@]" in word:
            continue
        if word.strip('"') != "HEAD":
            return True
    return False


def scoped_lines(root, entry):
    name, _, function = entry.partition("::")
    path = os.path.join(root, name)
    if not os.path.isfile(path):
        return name, function, None
    lines, inside, seen = [], not function, not function
    for number, line in code_lines(path):
        if function:
            start = STARTS.match(line)
            if start and start.group(1) == function:
                inside, seen = True, True
                continue
            if inside and line in ("}", ")"):
                inside = False
                continue
        if inside:
            lines.append((number, line))
    return name, function, (lines if seen else None)


def checkout_reads(lines):
    for number, line in lines:
        for match in IN_CHECKOUT.finditer(line):
            read = match.group(2)
            if read == "diff" and not names_a_commit(match.group(3)):
                continue
            yield number, "git " + read, line
        if WORDS.search(line):
            yield number, "git run from a list of words", line


def helpers_run(root, line):
    for match in RUNS.finditer(line):
        for candidate in ("lib/" + match.group(1), match.group(1)):
            if os.path.isfile(os.path.join(root, candidate)):
                yield candidate, match.group(2)
                break


def committed_findings(root, entry):
    name, function, lines = scoped_lines(root, entry)
    where = name + ("::" + function if function else "")
    if lines is None:
        yield "%s: is not there, so no read in it was judged" % where
        return
    text = "\n".join(line for _, line in lines)
    if not function and not ("pg_open" in text and "pg_close" in text):
        yield "%s: never opens a reading of the commits (pg_open) and closes it (pg_close)" % where
    for number, read, line in checkout_reads(lines):
        if read.endswith("words"):
            yield "%s:%d: git run from a list of words reads in the checkout, and not through the one reader in lib/push-git.sh: %s" % (name, number, line.strip()[:120])
        else:
            yield "%s:%d: %s reads what the commits hold in the checkout, where its settings can answer for git, and not through the one reader (pg_diff, pg_names or pg_ask in lib/push-git.sh): %s" % (name, number, read, line.strip()[:120])
    for number, line in lines:
        for helper, handed in helpers_run(root, line):
            helper_lines = list(code_lines(os.path.join(root, helper)))
            reads = list(checkout_reads(helper_lines))
            if not reads:
                continue
            through = any("pg_ask " in helper_line for _, helper_line in helper_lines)
            if through and HANDED.search(handed):
                continue
            yield "%s:%d: runs %s, which reads what the commits hold in the checkout (%s:%d, %s) %s: %s" % (
                name, number, helper, helper, reads[0][0], reads[0][1],
                "and is handed no open reading to read them through" if through else "and has no way to read them through the one reader (pg_ask in lib/push-git.sh)",
                line.strip()[:120])


def main():
    root = sys.argv[2]
    if sys.argv[1] == "committed":
        found = [finding for entry in sys.argv[3:] for finding in committed_findings(root, entry)]
        print("\n".join(found))
        return 1 if found else 0
    names = files_on_path(root, sys.argv[3:])
    if sys.argv[1] == "files":
        print("\n".join(names))
        return 0
    found = [finding for name in names for finding in findings(root, name)]
    print("\n".join(found))
    return 1 if found else 0


sys.exit(main())
PY

scan() { python3 "$SCAN" "$@"; }
GATES=(require-tests-before-push.sh simplify-before-push.sh)

real_files="$(scan files "$DIR" "${GATES[@]}")"
for needed in require-tests-before-push.sh simplify-before-push.sh lib/push-changes.sh lib/push-scope.sh lib/sealed-design-pages.sh lib/comment-removals.py lib/py-docstring-lines.py lib/stacked-base.sh lib/source-class.sh lib/failure-handling.sh; do
  case $'\n'"$real_files"$'\n' in *$'\n'"$needed"$'\n'*) ok ;; *) bad "(control) the scan did not follow the gates to $needed, so a git read there is judged by nothing: [$(printf '%s' "$real_files" | tr '\n' ' ')]" ;; esac
done

real_found="$(scan check "$DIR" "${GATES[@]}")"; real_rc=$?
if [ "$real_rc" -eq 0 ] && [ -z "$real_found" ]; then ok; else
  bad "a git read on the path of the push test gate or the simplify gate is not in the pinned form (ps_git_read in lib/push-scope.sh, with PC_DIFF_AS_WRITTEN where it prints a patch), so a setting of the repository under review can change what the gate reads:$(printf '\n%s' "$real_found" | sed '2,$s/^/  /')"
fi

FX="$TMPROOT/fixture"; mkdir -p "$FX/lib"
fixture() {
  rm -rf "$FX"; mkdir -p "$FX/lib"
  printf '%s\n' '. "$HOOK_DIR/lib/reads.sh"' 'python3 "$HOOK_DIR/lib/reader.py" < "$in"' > "$FX/gate.sh"
  printf '%s\n' "$1" > "$FX/lib/reads.sh"
  printf '%s\n' "${2:-import sys}" > "$FX/lib/reader.py"
}
found_in() {
  fixture "$2" "${3:-}"
  local out rc
  out="$(scan check "$FX" gate.sh)"; rc=$?
  if [ "$rc" -eq 1 ] && [ -n "$out" ]; then ok; else bad "the scan passed $1: [$out] (exit $rc)"; fi
}
clean_in() {
  fixture "$2" "${3:-}"
  local out rc
  out="$(scan check "$FX" gate.sh)"; rc=$?
  if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok; else bad "the scan refused $1: [$out] (exit $rc)"; fi
}

found_in "a plain git diff in a library the gate loads" 'names="$(git diff --name-only HEAD 2>/dev/null)"'
found_in "a git log" 'commits="$(git log --format=%H -n 3 2>/dev/null)"'
found_in "a git show" 'git show HEAD:file.txt'
found_in "a git ls-files" 'untracked="$(git ls-files --others --exclude-standard)"'
found_in "a git ls-tree" 'meta="$(git ls-tree "$tree" -- "$f")"'
found_in "a git grep" 'hits="$(git grep -l -F needle "$tree")"'
found_in "a git status" 'git status --porcelain'
found_in "a read behind -C" 'git -C "$dir" diff --stat'
found_in "a read behind a setting of its own" 'git -c core.quotePath=false diff --numstat "$1" HEAD'
found_in "a read behind an array of settings" 'git "${PC_GIT_AS_WRITTEN[@]}" diff --name-only "$1" HEAD'
found_in "a read behind a guarded array of settings" 'git ${OPTS[@]+"${OPTS[@]}"} diff "$base" HEAD'
found_in "a read behind the command builtin" 'command git diff HEAD'
found_in "a read split over two lines" 'git \
  diff --name-only'
found_in "a read after another command on its line" 'cd "$top" && git ls-files'
found_in "a pinned diff that prints a patch without the flags" 'ps_git_read diff "$from" HEAD -- "$@"'
found_in "a pinned show that prints a patch without the flags" 'ps_git_read show HEAD'
found_in "a pinned log that prints patches without the flags" 'ps_git_read log -p -n 1'
found_in "a Python reader that runs git from a list" 'x=1' 'subprocess.run(["git", "diff"])'
found_in "a Python reader that runs git from one string" 'x=1' 'os.system("git diff HEAD")'

clean_in "the pinned form itself" 'ps_git_read() { git "${PS_GIT_PINNED[@]}" "$@"; }'
clean_in "a pinned listing" 'names="$(ps_git_read diff --name-only --diff-filter=ACMR "$1" HEAD 2>/dev/null)"'
found_in "a pinned patch behind a setting of its own, without the flags" 'ps_git_read -c core.quotePath=false diff "$1" HEAD'
clean_in "a pinned count of lines" 'ps_git_read -c core.quotePath=false diff --no-renames --numstat "$1" HEAD'
clean_in "a pinned patch with the flags" 'ps_git_read diff "${PC_DIFF_AS_WRITTEN[@]}" "$from" HEAD -- "$@"'
found_in "a pinned diff that only sets its exit code beside the patch" 'ps_git_read diff --exit-code "$from" HEAD'
found_in "a pinned show with a format of its own, which still prints the patch" 'ps_git_read show --format=%H HEAD'
clean_in "a pinned show with a format and no patch" 'ps_git_read show -s --format=%H HEAD'
clean_in "a pinned diff that prints nothing" 'ps_git_read diff --quiet "$from" HEAD'
clean_in "a pinned log of names" 'ps_git_read log --format=%H -n 3'
clean_in "a pinned ls-files" 'ps_git_read ls-files --others --exclude-standard --full-name'
clean_in "a git call that reads no content" 'top="$(git rev-parse --show-toplevel)"; git merge-base --is-ancestor "$a" "$b"'
clean_in "a comment that names a read" '# git diff HEAD shows the pending files'
clean_in "a message that names git and a read apart" 'NOTE="git could not show the diff of the tests"'
found_in "a Python reader that starts a program from a list held in a name" 'x=1' 'from subprocess import run'
clean_in "a Python reader that names git only in its words" 'x=1' 'print("reads a git diff on stdin")'
clean_in "a Python reader that reads which program a command runs" 'x=1' 'if name == "git": return ("git", sub)'

HANDED='GIT_PINNED="$(printf "%s\n" "${PS_GIT_PINNED[@]}")" python3 -c "'
found_in "Python inside a shell file that runs git show from a list of words" "$HANDED"'
r = subprocess.run(["git", "show", "HEAD:" + path], capture_output=True)"'
found_in "a list of words with no spaces" "$HANDED"'
r = subprocess.run(["git","show","HEAD:" + path])"'
found_in "a list of words in single quotes" 'python3 - <<PY
out = subprocess.check_output(['"'git'"', '"'ls-files'"'])
PY'
found_in "a list of words written over several lines" "$HANDED"'
r = subprocess.run(
    ["git",
     "-C", top,
     "diff", "--name-only"])"'
found_in "a list of words that spreads some other name" "$HANDED"'
r = subprocess.run(["git", *OTHER, "ls-files"])"'
found_in "a pinned list of words in a file never handed the pinned settings" 'python3 -c "
r = subprocess.run([\"git\", *GIT_PINNED, \"show\", \"HEAD:\" + path])"'
found_in "a pinned list of words that prints a diff" "$HANDED"'
r = subprocess.run(["git", *GIT_PINNED, "diff", base, "HEAD"])"'
found_in "a pinned list of words that shows a commit, patch and all" "$HANDED"'
r = subprocess.run(["git", *GIT_PINNED, "show", sha])"'
clean_in "a pinned list of words that shows one file of a commit" "$HANDED"'
r = subprocess.run(["git", *GIT_PINNED, "show", "HEAD:" + path], capture_output=True)"'
clean_in "a pinned list of words that lists files" "$HANDED"'
r = subprocess.run(["git", *GIT_PINNED, "ls-files", "--others"])"'
clean_in "a list of words that reads no content" 'python3 -c "
top = subprocess.run([\"git\", \"rev-parse\", \"--show-toplevel\"])"'

fixture 'x=1'
printf '%s\n' 'git diff HEAD' > "$FX/lib/unloaded.sh"
out="$(scan check "$FX" gate.sh)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok; else bad "the scan judged a file the gate neither loads nor runs: [$out]"; fi
printf '%s\n' '_LIB="$HOOK_DIR/lib"' '. "$_LIB/deeper.sh"' > "$FX/lib/reads.sh"
printf '%s\n' 'git diff HEAD' > "$FX/lib/deeper.sh"
out="$(scan check "$FX" gate.sh)"; rc=$?
case "$out" in *"lib/deeper.sh:1:"*) ok ;; *) bad "the scan did not follow a library to the library it loads: [$out] (exit $rc)" ;; esac

PINS="$( . "$DIR/lib/push-scope.sh" 2>/dev/null; printf '%s\n' ${PS_GIT_PINNED[@]+"${PS_GIT_PINNED[@]}"} )"
for pin in core.quotePath=false diff.ignoreSubmodules=untracked diff.autoRefreshIndex=true submodule.recurse=false grep.fullName=false grep.patternType=default grep.extendedRegexp=false grep.lineNumber=false grep.column=false color.ui=false color.diff=false color.grep=false diff.relative=false diff.noprefix=false diff.mnemonicPrefix=false diff.srcPrefix=a/ diff.dstPrefix=b/ diff.suppressBlankEmpty=false diff.renames=true diff.algorithm=myers diff.indentHeuristic=true diff.context=3 diff.interHunkContext=0 diff.submodule=short diff.orderFile=/dev/null log.showSignature=false; do
  case $'\n'"$PINS"$'\n' in *$'\n'"$pin"$'\n'*) ok ;; *) bad "the pinned form in lib/push-scope.sh does not hold $pin" ;; esac
done
READER_GATES=(check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh check-doc-issue-refs.sh lessons-advisory.sh
  lib/push-changes.sh::pc_files_since lib/push-changes.sh::pc_diff_since lib/push-changes.sh::pc_diff require-tests-before-push.sh::branch_tests
  require-tests-before-push.sh::leave_out_sealed_pages)
committed_found="$(scan committed "$DIR" "${READER_GATES[@]}")"; committed_rc=$?
if [ "$committed_rc" -eq 0 ] && [ -z "$committed_found" ]; then ok; else
  bad "#3925 a push gate reads what the commits hold another way than through the one reader (lib/push-git.sh), so a setting of the checkout can change what it reads:$(printf '\n%s' "$committed_found" | sed '2,$s/^/  /')"
fi

reader_gate() {
  rm -rf "$FX"; mkdir -p "$FX"
  printf '%s\n' 'pg_open "$top" || exit 2' 'trap '"'"'pg_close "$reading"'"'"' EXIT' "$1" > "$FX/gate.sh"
}
committed_in() {
  reader_gate "$2"
  local out rc
  out="$(scan committed "$FX" gate.sh)"; rc=$?
  if [ "$rc" -eq 1 ] && [ -n "$out" ]; then ok; else bad "#3925 the scan passed $1: [$out] (exit $rc)"; fi
}
pending_in() {
  reader_gate "$2"
  local out rc
  out="$(scan committed "$FX" gate.sh)"; rc=$?
  if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok; else bad "#3925 the scan refused $1: [$out] (exit $rc)"; fi
}

committed_in "the style gate's read as main has it" 'committed_diff="$(git diff "$from" HEAD -- . "${EXCLUDES[@]}" 2>/dev/null)"'
committed_in "the deferral gate's read as main has it" 'committed_diff="$(git diff "${CTX[@]}" "$from" HEAD -- . "${EXCLUDES[@]}" 2>/dev/null)"'
committed_in "the grep gate's read as main has it" 'diff="$(git diff "$from" HEAD 2>/dev/null)"'
committed_in "the doc gate's list of names as main has it" 'committed_paths="$(git diff --name-only --diff-filter=AMR "$from" HEAD 2>/dev/null)"'
committed_in "the doc gate's read of a file as main has it" 'git show "HEAD:$1" 2>/dev/null | python3 "$SCANNER" --stdin "$1" 2>/dev/null'
committed_in "the doc gate's look for a merge as main has it" 'elif [ -n "$(git rev-list --merges -n 1 "$mb..HEAD" 2>/dev/null)" ]; then'
committed_in "the advisory's read as main has it" 'raw="$(git diff "${diff_opts[@]}" "$from" HEAD 2>/dev/null)"'
committed_in "the list of files in lib/push-changes.sh as main has it" 'ps_git_read diff --name-only --diff-filter=ACMR "$1" HEAD 2>/dev/null'
committed_in "the patch in lib/push-changes.sh as main has it" 'ps_git_read diff ${ctx[@]+"${ctx[@]}"} "${PC_DIFF_AS_WRITTEN[@]}" "$PC_FROM" HEAD -- "$@" "${PC_EXCLUDES[@]}" 2>/dev/null || return 3'
committed_in "the test gate's read of earlier tests as main has it" 'if ! EARLIER_DIFF="$(ps_git_read diff ${PC_DIFF_AS_WRITTEN[@]+"${PC_DIFF_AS_WRITTEN[@]}"} "$BRANCH_BASE" HEAD -- "${EARLIER_TESTS[@]}" "${PC_EXCLUDES[@]}" 2>/dev/null)"; then :; fi'
committed_in "a range written as one word" 'git diff "$from..HEAD"'
committed_in "the working tree compared with a commit before HEAD" 'git diff HEAD~1 -- "$f"'
committed_in "a read behind the command builtin" 'command git diff "$a" "$b"'
committed_in "a git log" 'subject="$(git log -1 --format=%s HEAD)"'
committed_in "a git cat-file" 'git cat-file blob "$id"'
committed_in "a git ls-tree" 'git -C "$top" ls-tree -r HEAD'
committed_in "git run from a list of words" 'python3 -c "import subprocess; subprocess.run([\"git\", \"show\", \"HEAD:\" + path])"'

pending_in "the reader's own patch" 'committed_diff="$(pg_diff "$reading" "$from" "$head_id" -- . "${EXCLUDES[@]}")" || reading_refusal "what the commits change"'
pending_in "the reader's own names" 'pg_names "$reading" "$from" "$head_id" --diff-filter=AMR > "$WORK/committed-names"'
pending_in "the reader asked for a file" 'if pg_ask "$reading" cat-file blob "$head_id:$1" > "$WORK/doc"; then :; fi'
pending_in "the reader asked for a list with a setting of its own" 'pg_ask "$PC__DIR" -c core.quotePath=false diff --name-only --diff-filter=ACMR "$1" "$PC__HEAD" 2>/dev/null || rc=3'
pending_in "the staged changes" 'pending_diff="$(git diff --cached -- . "${EXCLUDES[@]}" 2>/dev/null)"'
pending_in "a tracked file against HEAD, then against the index" '$(git -C "$top" diff HEAD -- "$f" "${EXCLUDES[@]}" 2>/dev/null || git -C "$top" diff -- "$f" "${EXCLUDES[@]}" 2>/dev/null)"'
pending_in "the whole working tree against HEAD" '$(git diff HEAD 2>/dev/null)"'
pending_in "a new file against nothing" 'git diff --no-index "${CTX[@]}" /dev/null "$1" 2>/dev/null | awk '"'"'NR <= 4000'"'"
pending_in "a pinned read of the working tree" 'ps_git_read diff ${ctx[@]+"${ctx[@]}"} "${PC_DIFF_AS_WRITTEN[@]}" HEAD -- "$@" "${PC_EXCLUDES[@]}" 2>/dev/null || return 4'
pending_in "whether git tracks a file" 'if git -C "$top" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then :; fi'
pending_in "a git call that reads no content" 'top="$(git rev-parse --show-toplevel 2>/dev/null)"; mb="$(git hash-object -t tree /dev/null)"'

helper_gate() {
  reader_gate "$1"
  mkdir -p "$FX/lib"
  printf '%s\n' "$2" > "$FX/lib/sealed-design-pages.sh"
}
helper_found() {
  helper_gate "$2" "$3"
  local out rc
  out="$(scan committed "$FX" gate.sh)"; rc=$?
  case "$rc $out" in "1 gate.sh:3: runs lib/sealed-design-pages.sh, which reads what the commits hold in the checkout (lib/sealed-design-pages.sh:"*"$4"*) ok ;;
    *) bad "#3925 the scan passed $1: [$out] (exit $rc)" ;; esac
}
helper_clean() {
  helper_gate "$2" "$3"
  local out rc
  out="$(scan committed "$FX" gate.sh)"; rc=$?
  if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok; else bad "#3925 the scan refused $1: [$out] (exit $rc)"; fi
}
SEALED_CALL_ON_MAIN='[ "$(printf '"'"'%s\n'"'"' "$f" | bash "$HOOK_DIR/lib/sealed-design-pages.sh" "$tree" 2>/dev/null)" = "$f" ] || continue'
SEALED_CALL_HANDED='[ "$(printf '"'"'%s\n'"'"' "$f" | bash "$HOOK_DIR/lib/sealed-design-pages.sh" "$tree" "$PC_READING" 2>/dev/null)" = "$f" ] || continue'
SEALED_READ_ON_MAIN='answer="$(git cat-file blob "$TREE:$path" 2>/dev/null | python3 -I "$CHECK" --sealed 2>/dev/null)" || continue'
SEALED_READ_EITHER='page_of() { git cat-file blob "$TREE:$1"; }
[ "$#" -lt 2 ] || page_of() { pg_ask "$READING" cat-file blob "$TREE:$1"; }'
helper_found "the test gate's question about a sealed page as main has it, asked by a helper that reads the page in the checkout" \
  "$SEALED_CALL_ON_MAIN" "$SEALED_READ_ON_MAIN" "has no way to read them through the one reader"
helper_found "a reading handed to a helper that can only read in the checkout" \
  "$SEALED_CALL_HANDED" "$SEALED_READ_ON_MAIN" "has no way to read them through the one reader"
helper_found "a helper that can read through the one reader, run as main runs it, with no reading handed to it" \
  "$SEALED_CALL_ON_MAIN" "$SEALED_READ_EITHER" "is handed no open reading"
helper_clean "a helper that reads through the one reader, handed the gate's open reading" "$SEALED_CALL_HANDED" "$SEALED_READ_EITHER"
helper_clean "a helper that reads nothing of the commits, handed no reading" "$SEALED_CALL_ON_MAIN" 'answer="$(python3 -I "$CHECK" --sealed < "$page")"'

rm -rf "$FX"; mkdir -p "$FX"
printf '%s\n' 'committed_diff="$(some_reader "$from")"' > "$FX/gate.sh"
out="$(scan committed "$FX" gate.sh)"; rc=$?
case "$out" in *"never opens a reading"*) ok ;; *) bad "#3925 the scan passed a gate that opens no reading: [$out] (exit $rc)" ;; esac
out="$(scan committed "$FX" gone.sh)"; rc=$?
case "$rc $out" in "1 "*"is not there"*) ok ;; *) bad "#3925 the scan passed a gate file that is not there: [$out] (exit $rc)" ;; esac
printf '%s\n' 'one() {' '  git diff "$1" HEAD' '}' 'two() {' '  git diff HEAD' '}' > "$FX/lib.sh"
out="$(scan committed "$FX" lib.sh::one)"; rc=$?
case "$rc $out" in "1 lib.sh:2:"*) ok ;; *) bad "#3925 the scan passed a read of the commits inside the one function it was pointed at: [$out] (exit $rc)" ;; esac
out="$(scan committed "$FX" lib.sh::two)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok; else bad "#3925 the scan judged a function by the function before it: [$out] (exit $rc)"; fi
out="$(scan committed "$FX" lib.sh::three)"; rc=$?
case "$rc $out" in "1 "*"is not there"*) ok ;; *) bad "#3925 the scan passed a function that is not there: [$out] (exit $rc)" ;; esac

CAPTURING=(check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh lessons-advisory.sh require-tests-before-push.sh simplify-before-push.sh)
raw_captures() {
  local in="$1"
  shift
  ( cd "$in" && LC_ALL=C grep -n -E '\$\(([A-Z_]+="[^"]*" +)?(pg_diff|pc_diff|pc_diff_since) ' "$@" )
}
rm -rf "$FX"; mkdir -p "$FX"
printf '%s\n' 'committed_diff="$(pg_diff "$reading" "$from" "$head_id" -- .)" || exit 2' \
  'f_diff="$(PC_DIFF_CONTEXT="$DOCS_ONLY_CONTEXT" pc_diff "$f")" || exit 2' \
  'if ! EARLIER_DIFF="$(pc_diff_since "$BRANCH_BASE" "${EARLIER_TESTS[@]}")"; then :; fi' \
  'kept="$(pg_without_nulls pg_diff "$reading" "$from" "$head_id")" || exit 2' > "$FX/gate.sh"
case "$(raw_captures "$FX" gate.sh | cut -d: -f1 | tr '\n' ' ')" in
  "1 2 3 ") ok ;;
  *) bad "(control) the look for a patch captured with its null bytes did not find the three written main's way and pass the one taken without them: [$(raw_captures "$FX" gate.sh)]" ;;
esac
raw="$(raw_captures "$DIR" "${CAPTURING[@]}")"
if [ -z "$raw" ]; then ok; else
  bad "#3925 a push gate captures a patch with its null bytes still in it, which bash 4.4 and later answers with a warning of its own inside the gate's words (take it through pg_without_nulls):$(printf '\n%s' "$raw" | cut -c1-160 | sed '2,$s/^/  /')"
fi
for capturing in "${CAPTURING[@]}"; do
  if LC_ALL=C grep -q -E '\$\(([A-Z_]+="[^"]*" +)?pg_without_nulls (pg_diff|pc_diff|pc_diff_since) ' "$DIR/$capturing"; then ok
  else bad "#3925 $capturing captures no patch through pg_without_nulls, so the row above read nothing of it"; fi
done

FLAGS="$( . "$DIR/lib/push-changes.sh" 2>/dev/null; printf '%s\n' ${PC_DIFF_AS_WRITTEN[@]+"${PC_DIFF_AS_WRITTEN[@]}"} )"
for flag in --src-prefix=a/ --dst-prefix=b/ --no-color --text --no-ext-diff --no-textconv; do
  case $'\n'"$FLAGS"$'\n' in *$'\n'"$flag"$'\n'*) ok ;; *) bad "PC_DIFF_AS_WRITTEN in lib/push-changes.sh does not hold $flag" ;; esac
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
