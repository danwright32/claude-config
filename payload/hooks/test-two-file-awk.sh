#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/ skills/ mods/
# No two file awk program may tell its files apart by COUNTING records (claude-config#1028).
#
# `awk 'NR == FNR { ...; next } { ... }' first second` reads "the record number overall equals the
# record number in this file" as "this is the first file". That holds only while the first file
# has at least one record. When it is EMPTY, NR and FNR stay equal all the way through the SECOND
# file, so every line of the second is taken for the first. In pr-review-report.sh that made a
# window with no openings read every review as an opening; in claude-sync it let core-set accept
# lesson numbers that are not lessons whenever the library rendered nothing. Both were correct on
# every input their authors tried, which always had something in the first file.
#
# The test that cannot be fooled names the file: FILENAME == ARGV[1]. Every site was converted to
# it, so this is a one way door rather than a ratchet: a new one anywhere fails on the day it
# lands (L30, L613). The comparisons that mean the same thing are caught too, either way round and
# with `!=`, `>` or `<`, because each spelling left out is a spelling exempt from the check (L217).
# Comment lines are skipped, or the prose explaining the rule counts as breaking it.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The checkout this copy is the payload of, found by the one shared test (lib/checkout-root.sh,
# claude-config#1567): a repository above that is not this one (a home folder kept in git) is no
# checkout, so its files are never scanned as this repository's.
ROOT="${TWO_FILE_AWK_ROOT:-$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)}"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

# No repository here is not a failure of this suite's subject, it is a place this suite cannot be
# asked (claude-config#155), said in the one shape the runner reads as NOT RUN.
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "test-two-file-awk: $DIR/.. is not the payload of a claude-config checkout, so there were no files of this repository to read." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository to read its files, and $DIR/.. is not the payload of a claude-config checkout"
  exit 2
fi

# The pattern, ASSEMBLED from pieces so this file holds no occurrence of the thing it forbids and
# cannot report itself (the trick check-style-guide.sh and the pipefail ratchet need).
_N="N""R"; _F="F""N""R"
_CMP='[[:space:]]*([!=]=|[<>])[[:space:]]*'
PATTERN="(^|[^A-Za-z0-9_])(${_N}${_CMP}${_F}|${_F}${_CMP}${_N})([^A-Za-z0-9_]|\$)"

# Every uncommented line holding one, as "<path>:<line>: <text>", for the files named on stdin
# relative to $1. One grep over all of them, never one per file (L297).
sites_in(){   # $1 = root; stdin = repo relative paths
  local root="$1" rel
  local files=()
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case "$rel" in *.sh|*.bash|*.awk|*.py|claude-sync|*/claude-sync) ;; *) continue ;; esac
    [ -f "$root/$rel" ] && files+=("$rel")
  done
  [ "${#files[@]}" -gt 0 ] || return 0
  # -H always, or a single file is printed without its name and the comment filter misreads it.
  (cd "$root" && grep -HnE "$PATTERN" -- "${files[@]}" 2>/dev/null) \
    | awk '{ t = $0; sub(/^[^:]*:[0-9]+:/, "", t); if (t !~ /^[[:space:]]*#/) print }'
  return 0
}

# ---------------------------------------------------------------------------
# The scan has to see one, every spelling of one, and not the fix, before the tree is asked (L1).
# ---------------------------------------------------------------------------
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/two-file-awk.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-two-file-awk: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT
{
  printf '#!/usr/bin/env bash\n'
  printf "awk '%s == %s { a[\$0] = 1; next } (\$0 in a)' one two\n" "$_N" "$_F"
  printf "awk '%s==%s { a[\$0] = 1; next } (\$0 in a)' one two\n" "$_F" "$_N"
  printf "awk '%s != %s { print }' one two\n" "$_N" "$_F"
  printf "awk '%s > %s { print }' one two\n" "$_N" "$_F"
  printf "  # awk '%s == %s' would be wrong here   <- a comment about one, not one\n" "$_N" "$_F"
  printf "awk 'FILENAME == ARGV[1] { a[\$0] = 1; next } (\$0 in a)' one two\n"
  printf "awk 'FNR == 1 && %s > 1 { print }' one\n" "$_N"
  printf "awk 'XNR == FNRX { print }' one\n"
} > "$TMPROOT/probe.sh"
probe="$(printf 'probe.sh\n' | sites_in "$TMPROOT")"
probe_n="$(printf '%s' "$probe" | awk 'END { print NR }')"
[ "$probe_n" = "4" ] \
  && check "the scan sees every spelling of the count test, and not a comment, the fix, or a longer name" ok \
  || check "the scan sees every spelling of the count test, and not a comment, the fix, or a longer name" "it found $probe_n of 4: $probe"

# And the hazard itself, on this machine's awk, so the rule rests on a measurement rather than a
# sentence (L82): with an empty first file the count test claims the second file's line, and the
# named test does not. If this ever stops being true the rule is still right, and the probe says so.
: > "$TMPROOT/empty"
printf 'second\n' > "$TMPROOT/second"
by_count="$(awk "$_N == $_F { print \"first: \" \$0; next } { print \"second: \" \$0 }" "$TMPROOT/empty" "$TMPROOT/second")"
by_name="$(awk 'FILENAME == ARGV[1] { print "first: " $0; next } { print "second: " $0 }' "$TMPROOT/empty" "$TMPROOT/second")"
[ "$by_name" = "second: second" ] \
  && check "naming the first file reads the second as the second when the first is empty" ok \
  || check "naming the first file reads the second as the second when the first is empty" "it read: $by_name"
case "$by_count" in
  "first: second") echo "test-two-file-awk: on this machine's awk, counting records read an empty first file's partner as the first file, which is the fault this guards." ;;
  *) echo "test-two-file-awk: on this machine's awk, counting records gave '$by_count' with an empty first file." ;;
esac
# The same, with the first file read from stdin as `-`, which is how most sites here pass it.
by_stdin="$(printf '' | awk 'FILENAME == ARGV[1] { print "first: " $0; next } { print "second: " $0 }' - "$TMPROOT/second")"
[ "$by_stdin" = "second: second" ] \
  && check "and so does naming it when the first file is stdin" ok \
  || check "and so does naming it when the first file is stdin" "it read: $by_stdin"

# ---------------------------------------------------------------------------
# The real tree: none at all, anywhere.
# ---------------------------------------------------------------------------
FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
# A listing that came back empty read nothing, and the check below would pass over it (L98).
[ -n "$FILES" ] \
  && check "the files to judge were listed" ok \
  || check "the files to judge were listed" "lib/repo-files.sh gave nothing for $ROOT, so nothing below was read"
found="$(printf '%s\n' "$FILES" | sites_in "$ROOT")"
[ -z "$found" ] \
  && check "no two file awk tells its files apart by counting records" ok \
  || check "no two file awk tells its files apart by counting records" "these do, and read an empty first file's partner as the first file:
$found
  Name the first file instead: FILENAME == ARGV[1]."

cat > "$TMPROOT/clash.py" <<'PY'
import re, sys

def split_target(body, at):
    depth, start = 0, None
    for i in range(at, len(body)):
        c = body[i]
        if c == '(':
            depth += 1
        elif c == ')' and depth:
            depth -= 1
        elif c in ',)' and not depth:
            if start is not None:
                return body[start:i].strip()
            if c == ')':
                return ''
            start = i + 1
    return ''

def is_script(body):
    code = re.sub(r'(?m)(^|\s)#\s.*$', '', re.sub(r'"(\\.|[^"\\\n])*"', '""', body))
    if re.search(r'(?<![.\w])(substr|gsub|sub|sprintf|length|split|tolower|match)\(', code):
        return False
    return re.search(r'\b(var|let|const|new|null|undefined|typeof|await)\s|===|=>|[A-Za-z_\])]\.[A-Za-z_]|=\s*\w+\s*\|\|', code) is not None

read = 0
for rel in sys.stdin.read().splitlines():
    if not re.search(r'(\.(sh|bash|awk|py)|(^|/)claude-sync)$', rel):
        continue
    try:
        text = open(rel, encoding='utf-8').read()
    except (OSError, UnicodeDecodeError):
        continue
    heads = list(re.finditer(r'function\s+(\w+)\s*\(([^)]*)\)\s*\{', text))
    for m, after in zip(heads, [h.start() for h in heads[1:]] + [len(text)]):
        end, depth = m.end(), 1
        while end < after and depth:
            depth += (text[end] == '{') - (text[end] == '}')
            end += 1
        body = text[m.end():end]
        if is_script(body):
            continue
        lists = {split_target(body, c.end()) for c in re.finditer(r'\bsplit\(', body)}
        read += 1
        for name in re.findall(r'\w+', m.group(2)):
            word = r'(?<![\w."$%])' + name
            as_list = name in lists or re.search(word + r'\[', body)
            as_text = re.search(word + r'\s*(=(?![=~])|[-+*/%]=|\+\+|--)', body)
            if as_list and as_text:
                print('%s:%d: %s uses %s as a list and as text' % (rel, text.count('\n', 0, m.start()) + 1, m.group(1), name))
print('READ %d' % read)
PY
clashes_in(){ (cd "$1" && python3 -I "$TMPROOT/clash.py"); }

_X="x"
{
  printf "awk 'function both(t, p, %s) { n = split(t, %s, / +/); %s = p; return n }'\n" "$_X" "$_X" "$_X"
  printf "awk 'function nested(t, %s) { split(substr(t, 1, 3), %s); %s++ }'\n" "$_X" "$_X" "$_X"
  printf "awk 'function indexed(t, %s) { %s[1] = t; %s = t }'\n" "$_X" "$_X" "$_X"
  printf "awk 'function apart(t, parts, %s) { split(t, parts, / +/); %s = parts[1]; return %s }'\n" "$_X" "$_X" "$_X"
  printf "awk 'function divider(t, parts, %s) { %s = \",\"; split(t, parts, %s) }'\n" "$_X" "$_X" "$_X"
  printf "page = '''<script>function script(%s) { %s = %s || 0; return %s[0] }</script>'''\n" "$_X" "$_X" "$_X" "$_X"
  printf "awk 'function worded(t, %s) { split(t, %s); %s = \"=>\" t; if (t ~ /a]=>b/) return 1 }'\n" "$_X" "$_X" "$_X"
  printf "awk 'function first(%s, parts) { %s = tolower(%s); split(%s, parts, / +/) }'\n" "$_X" "$_X" "$_X" "$_X"
} > "$TMPROOT/clash.sh"
clash_probe="$(printf 'clash.sh\n' | clashes_in "$TMPROOT")"
clash_want="clash.sh:1: both uses x as a list and as text
clash.sh:2: nested uses x as a list and as text
clash.sh:3: indexed uses x as a list and as text
clash.sh:7: worded uses x as a list and as text
READ 7"
[ "$clash_probe" = "$clash_want" ] \
  && check "the scan sees an awk function using one name as a list and as text, and no other function or script" ok \
  || check "the scan sees an awk function using one name as a list and as text, and no other function or script" "it said: $clash_probe"

clash_tree="$(printf '%s\n' "$FILES" | clashes_in "$ROOT")"
clash_read="$(printf '%s\n' "$clash_tree" | sed -n 's/^READ //p')"
[ "${clash_read:-0}" -gt 0 ] \
  && check "awk functions were read in the repository" ok \
  || check "awk functions were read in the repository" "none was read, so the check below judged nothing"
clash_found="$(printf '%s\n' "$clash_tree" | grep -v '^READ ' || true)"
[ -z "$clash_found" ] \
  && check "no awk function uses one name as a list and as text" ok \
  || check "no awk function uses one name as a list and as text" "these do, and the awk on Linux refuses the whole program for it while the Mac's runs it:
$clash_found
  Give the list and the text a name each."

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
