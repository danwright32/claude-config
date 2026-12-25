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


def main():
    root = sys.argv[2]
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
for needed in require-tests-before-push.sh simplify-before-push.sh lib/push-changes.sh lib/push-scope.sh lib/comment-removals.py lib/py-docstring-lines.py lib/stacked-base.sh lib/source-class.sh lib/failure-handling.sh; do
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
FLAGS="$( . "$DIR/lib/push-changes.sh" 2>/dev/null; printf '%s\n' ${PC_DIFF_AS_WRITTEN[@]+"${PC_DIFF_AS_WRITTEN[@]}"} )"
for flag in --src-prefix=a/ --dst-prefix=b/ --no-color --text --no-ext-diff --no-textconv; do
  case $'\n'"$FLAGS"$'\n' in *$'\n'"$flag"$'\n'*) ok ;; *) bad "PC_DIFF_AS_WRITTEN in lib/push-changes.sh does not hold $flag" ;; esac
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
