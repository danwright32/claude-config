#!/usr/bin/env bash
# send-gate: scans hooks/ skills/ mods/ commands/ agents/
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCANNER="$DIR/lib/inline_program_sizes.py"
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
LIMIT=98304
passed=0; failed=0
eq() { if [ "$2" = "$3" ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAIL: $1"; echo "  wanted: [${2:0:1200}]"; echo "  got:    [${3:0:1200}]"; fi; }

if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  printf 'SUITE-NOT-RUN %s\n' "needs the repository to read its files, and $DIR/.. is not the payload of a claude-config checkout"
  exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
  printf 'SUITE-NOT-RUN %s\n' "the scan is a python3 program, and python3 is not on PATH"
  exit 2
fi
T="$(mktemp -d "${TMPDIR:-/tmp}/inline-program-size.XXXXXXXX")" || T=""
case "${T%/}" in
  ''|/|"${HOME%/}") echo "FAIL: $(basename "$0"): no scratch folder could be made (mktemp gave '$T'). Refusing to run."; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1 ;;
esac
trap 'rm -rf "$T"' EXIT

scan() { python3 -I -B "$SCANNER" "$1" "$2" "$LIMIT" 2>&1; }
lines_of() { printf '%s\n' "$2" | sed -n "s/^$1 \\([^ ]*:[0-9]*\\): .*/\\1/p" | tr '\n' ' '; }

mkdir -p "$T/tree"
python3 -I -B - "$T/tree" "$LIMIT" <<'PY'
import os, sys
root, limit = sys.argv[1], int(sys.argv[2])
over, fits, half = "x" * (limit + 1), "x" * limit, "x" * (limit // 2 + 1)
files = {
    "single.sh": "python3 -c '%s'\npython3 -c '%s'\n" % (over, fits),
    "double.sh": 'python3 -I -B -c "%s"\n' % over,
    "nested.sh": 'bash -c "python3 -c \\"%s\\""\n' % over,
    "several.sh": "perl -e '%s'\nnode -e '%s'\nbash -c '%s'\nawk -v a=b '%s' file\njq -r --arg a b '%s'\n\"$PY\" -c '%s'\nosascript -e '%s'\nperl -ne '%s'\n" % ((over,) * 8),
    "variable.sh": "PROG='%s'\npython3 -c \"$PROG\" one two\n" % over,
    "heredoc.sh": "IFS= read -r -d '' PROG <<'EOF'\n%s\nEOF\npython3 -c \"$PROG\"\n" % over,
    "substituted.sh": "PROG=\"$(cat <<'EOF'\n%s\nEOF\n)\"\npython3 -c \"${PROG}\"\n" % over,
    "joined.sh": "A='%s'\nB='%s'\npython3 -c \"$A$B\"\npython3 -c \"$A\"\n" % (half, half),
    "sourced.sh": ". lib/holds.sh\npython3 -c \"$HELD_PROG\"\n",
    "lib/holds.sh": "HELD_PROG='%s'\n" % over,
    "words.py": "import subprocess, sys\nPROG = '''%s'''\nsubprocess.run(['python3', '-c', PROG])\nsubprocess.run([sys.executable, '-I', '-c', PROG, 'a'])\n" % over,
    "words.ts": "const SCRIPT = [\n  '%s',\n  '%s',\n].join('\\n')\nrun(['/bin/sh', '-c', SCRIPT])\nrun(['bash', '-c', `%s`])\n" % (half, half, over),
    "not-handed.sh": "PROG='%s'\nprintf '%%s' \"$PROG\" | python3 -\npython3 - <<'EOF'\n%s\nEOF\npython3 -c 'exec(open(3).read())' 3<<<\"$PROG\"\n# python3 -c '%s'\n" % (over, over, over),
    "unmeasured.sh": "python3 -c \"$1\"\npython3 -c \"$(cat \"$FILE\")\"\npython3 -c \"$NOWHERE\"\nfor P in a b; do python3 -c \"$P\"; done\npython3 -c 'print(1)'\n",
    "forms.sh": "\"${PROJECT_PY:-python3}\" -c '%s'\nbash -eo pipefail -c '%s'\nosascript -e 'a' -e '%s'\nperl -e 'a' \\\n  -e '%s'\nsed -n -e 'a' -e '%s' file\nsed -i '' '%s' file\nsed -i .bak '%s' file\n" % ((over,) * 7),
    "exit-status.sh": "jq -e --arg a b '%s'\njq -e -s '%s'\njq -e '%s'\nawk -e '%s' file\nsed -e '%s' file\n" % ((over,) * 5),
    "option-prints.sh": "jq --argjson n $(wc -l < f) '%s'\nawk -v n=$(wc -l < f) '%s' file\nawk -vn=`wc -l < f` '%s' file\njq --arg a \"$(cat \"$f\")\" '%s'\nawk -v n=$((1 + 2)) '%s' file\njq --arg now \"$(date \"+%%F %%T\")\" '%s'\njq -n --slurpfile t <(jq -c 'a b' \"$f\") '%s'\njq -n --slurpfile t >(cat) '%s'\n" % ((over,) * 8),
    "option-untold.sh": "awk -v n=%s '%s' file\n" % ("$" + "(wc -l < f", over),
    "continued.sh": "python3 -I \\\n  -c '%s'\nbash \\\n  -c '%s'\nperl \\\n  -e '%s'\n\"$PY\" -B \\\n  -c '%s'\nsed -e \\\n  '%s' file\njq --arg name \\\n  \"$value\" '%s'\nawk -v \\\n  n=1 '%s' file\nsed -i \\\n  .bak '%s' file\n" % ((over,) * 8),
    "many-flags.py": "subprocess.run(['python3', %s'run.py'])\nsubprocess.run(['git', '-c', 'a=b', 'log'])\nsubprocess.run(['python3', '--isolated', '-c', '%s'])\n" % ("'--a', " * 40, over),
    "after-c.sh": "sh -ce '%s'\nbash -cx '%s'\nzsh -cl '%s'\n" % ((over,) * 3),
    "glued.sh": "python3 -c'%s'\nperl -pe'%s'\nbash -c\"%s\"\nperl -e'a' -e'%s'\nsed -e'%s' file\n" % ((over,) * 5),
    "cluster.sh": "\"$SH\" -euc '%s'\n\"$PY\" -Ic '%s'\n\"$BASH\" -lc '%s'\nfind \"$DIR\" -exec true '%s' \\;\n[ \"$n\" -ne '%s' ]\n" % ((over,) * 5),
    "commented.py": "# subprocess.run(['python3', '-c', '%s'])\nsubprocess.run(['python3', '-c', 'pass'])\n" % over,
    "awk-include.sh": "awk -i inplace '%s' file\ngawk -i inplace -v a=b '%s' file\n" % (over, over),
    "named-variable.sh": "\"$sh\" -c '%s'\n$bash -euc '%s'\n\"$node\" -e '%s'\n" % ((over,) * 3),
    "cluster-e.sh": "sed -ne'%s' file\nsed -Ee'%s' file\nsed -ie'x' '%s' file\n" % ((over,) * 3),
    "glued-blank.sh": "bash -c'\n%s'\nperl -ne' %s' file\necho \"the row for bash -c\" '%s'\necho 'the row for perl -e' \"%s\"\n" % ((over,) * 4),
    "upper-cluster.sh": "bash -Ec '%s'\nbash -Eeuc '%s'\nzsh -cE '%s'\n" % ((over,) * 3),
    "run.sh": "HELD='%s'\n" % over,
    "asks.sh": "run_it() { python3 -c \"$HELD\"; }\n",
    "names.sh": ". \"$DIR/run.sh\"\npython3 -c \"$HELD\"\n",
    "held.py": "HELD = '%s'\n" % over,
    "imports.py": "from held import HELD\nsubprocess.run(['python3', '-c', HELD])\n",
    "note.py": "PROG = 'x'  # note\nresult = '%s'\nsubprocess.run(['python3', '-c', PROG])\n" % over,
    "parts.py": "subprocess.run(['python3', '-c', '%s'  # one\n  '%s'])\n" % (half, half),
    "partly.sh": "IFS= read -r -d '' PROG <<'E'OF\n%s\nEOF\npython3 -c \"$PROG\"\nCAT=\"$(cat <<\"E\"OF\n%s\nEOF\n)\"\npython3 -c \"$CAT\"\n" % (over, over),
    "nul.sh": "# \0\npython3 -c '%s'\n" % over,
    "notes.txt": "python3 -c '%s'\n" % over,
}
for name, text in files.items():
    os.makedirs(os.path.dirname(os.path.join(root, name)) or root, exist_ok=True)
    with open(os.path.join(root, name), "w") as f:
        f.write(text)
PY
fixture() { printf '%s\n' "$@" > "$T/list"; scan "$T/tree" "$T/list"; }

echo "inline-program-size: a program over 96 KiB handed as one argument is found in each form it takes (#5221)"
out="$(fixture single.sh)"
eq "one byte over is found and exactly 96 KiB is not" "single.sh:1 " "$(lines_of OVER "$out")"
case "$out" in *"OVER single.sh:1: python3 is handed a program of 98305 bytes"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "FAIL: the finding does not name the file, the line and the size: ${out:0:300}" ;; esac
eq "in double quotes" "double.sh:1 " "$(lines_of OVER "$(fixture double.sh)")"
eq "inside a program that is itself handed over, which is over too" "nested.sh:1 nested.sh:1 " "$(lines_of OVER "$(fixture nested.sh)")"
eq "to perl, node, bash, awk, jq, a program a variable names, osascript, and perl by -ne" \
  "several.sh:1 several.sh:2 several.sh:3 several.sh:4 several.sh:5 several.sh:6 several.sh:7 several.sh:8 " "$(lines_of OVER "$(fixture several.sh)")"
eq "held in a variable" "variable.sh:2 " "$(lines_of OVER "$(fixture variable.sh)")"
eq "read into a variable from a here document" "heredoc.sh:4 " "$(lines_of OVER "$(fixture heredoc.sh)")"
eq "given to a variable by cat from a here document" "substituted.sh:5 " "$(lines_of OVER "$(fixture substituted.sh)")"
eq "in a here document whose end marker is quoted in part, read or given by cat" "partly.sh:4 partly.sh:9 " "$(lines_of OVER "$(fixture partly.sh)")"
eq "in a script that holds a NUL byte" "nul.sh:2 " "$(lines_of OVER "$(fixture nul.sh)")"
eq "made of two variables that each fit" "joined.sh:3 " "$(lines_of OVER "$(fixture joined.sh)")"
eq "held in a file this one sources" "sourced.sh:2 " "$(lines_of OVER "$(fixture sourced.sh lib/holds.sh)")"
eq "in a Python list of words, by python3 and by sys.executable" "words.py:3 words.py:4 " "$(lines_of OVER "$(fixture words.py)")"
eq "in a TypeScript list of words, joined from lines and in a template" "words.ts:5 words.ts:6 " "$(lines_of OVER "$(fixture words.ts)")"
eq "by a program named through an expansion with a default, after an option that takes a word, in a later -e, and past the suffix sed -i takes" \
  "forms.sh:1 forms.sh:2 forms.sh:3 forms.sh:5 forms.sh:6 forms.sh:7 forms.sh:8 " "$(lines_of OVER "$(fixture forms.sh)")"
eq "to jq past -e, its option to exit by what it prints, with --arg, with -s and alone, and to awk and sed as the word -e brings" \
  "exit-status.sh:1 exit-status.sh:2 exit-status.sh:3 exit-status.sh:4 exit-status.sh:5 " "$(lines_of OVER "$(fixture exit-status.sh)")"
eq "past an option's value that a command prints, unquoted, glued to the option in backquotes, quoted, worked out as a sum, quoted with a blank in quotes of its own, and handed over as a file by <( or >(" \
  "option-prints.sh:1 option-prints.sh:2 option-prints.sh:3 option-prints.sh:4 option-prints.sh:5 option-prints.sh:6 option-prints.sh:7 option-prints.sh:8 " "$(lines_of OVER "$(fixture option-prints.sh)")"
eq "past a backslash and a line break before an option of python3, the program flag of bash and of perl, the flag behind a program a variable names, the program sed -e brings, the value of jq --arg and of awk -v, and the suffix sed -i takes" \
  "continued.sh:1 continued.sh:3 continued.sh:5 continued.sh:7 continued.sh:9 continued.sh:11 continued.sh:13 continued.sh:15 " "$(lines_of OVER "$(fixture continued.sh)")"
eq "to a shell whose options go on after the c" "after-c.sh:1 after-c.sh:2 after-c.sh:3 " "$(lines_of OVER "$(fixture after-c.sh)")"
eq "glued to its flag, for python3, perl, bash in double quotes, a later -e and sed -e" \
  "glued.sh:1 glued.sh:2 glued.sh:3 glued.sh:4 glued.sh:5 " "$(lines_of OVER "$(fixture glued.sh)")"
eq "behind a run of options that ends in c after a program a variable names, and never behind the -exec of find or the -ne of a test" \
  "cluster.sh:1 cluster.sh:2 cluster.sh:3 " "$(lines_of OVER "$(fixture cluster.sh)")"
eq "past the word awk -i takes, alone and before another option" "awk-include.sh:1 awk-include.sh:2 " "$(lines_of OVER "$(fixture awk-include.sh)")"
eq "once, behind a variable in small letters that is named like a shell or like node" \
  "named-variable.sh:1 named-variable.sh:2 named-variable.sh:3 " "$(lines_of OVER "$(fixture named-variable.sh)")"
eq "glued to a run of sed options that ends in e, and past a suffix glued to sed -i that begins with e" \
  "cluster-e.sh:1 cluster-e.sh:2 cluster-e.sh:3 " "$(lines_of OVER "$(fixture cluster-e.sh)")"
blank="$(fixture glued-blank.sh)"
eq "glued to its flag where it starts on the next line or with a blank" "glued-blank.sh:1 glued-blank.sh:3 " "$(lines_of OVER "$blank")"
eq "and a quote that closes a string ending in the flag opens no program" "READ files=1 programs=2 unmeasured=0" "$(printf '%s\n' "$blank" | tail -1 | sed 's/ largest=.* un/ un/')"
eq "behind a shell's run of options that holds capital letters, before the c and after it" \
  "upper-cluster.sh:1 upper-cluster.sh:2 upper-cluster.sh:3 " "$(lines_of OVER "$(fixture upper-cluster.sh)")"
printf 'many-flags.py\n' > "$T/list"
bounded="$(python3 -I -B -c 'import subprocess, sys
try:
    done = subprocess.run([sys.executable, "-I", "-B"] + sys.argv[1:], capture_output=True, text=True, timeout=60)
    print(done.stdout + done.stderr, end="")
except subprocess.TimeoutExpired:
    print("NOT DONE in 60 seconds")' "$SCANNER" "$T/tree" "$T/list" "$LIMIT" 2>&1)"
eq "in a list of 40 long flags that names no program, read in bounded time, and behind a long flag in a list that does" "many-flags.py:3 " "$(lines_of OVER "$bounded")$(printf '%s\n' "$bounded" | grep 'NOT DONE')"
eq "held in a file this one names by its whole name" "names.sh:2 " "$(lines_of OVER "$(fixture names.sh run.sh)")"
eq "held in a module this one imports" "imports.py:2 " "$(lines_of OVER "$(fixture imports.py held.py)")"
eq "in two literals with a comment between them" "parts.py:1 " "$(lines_of OVER "$(fixture parts.py)")"

echo "inline-program-size: a program handed over any other way is not a finding (#5221)"
eq "nor is the value after a commented literal, which is measured alone" "READ files=1 programs=1 largest=1 at=note.py:3 unmeasured=0" "$(fixture note.py)"
eq "nor a call in a # comment of a Python file, where the call after it is measured" "READ files=1 programs=1 largest=4 at=commented.py:2 unmeasured=0" "$(fixture commented.py)"
eq "nor a value in a file only a word of this one resembles, which is unmeasured" "UNMEASURED asks.sh:1: python3: HELD is given no value in this file or one it names" "$(fixture asks.sh run.sh | grep '^UNMEASURED ')"
eq "nor one in a file that is no program" "READ files=0 programs=0" "$(fixture notes.txt | sed -n 's/^\(READ files=[0-9]* programs=[0-9]*\).*/\1/p')"
out="$(fixture not-handed.sh)"
eq "on standard input, in a here document, on a descriptor, or in a comment" "" "$(lines_of OVER "$out")"
eq "and the one short program that reads the descriptor is measured" "READ files=1 programs=1 largest=20 at=not-handed.sh:6 unmeasured=0" "$(printf '%s\n' "$out" | tail -1)"

echo "inline-program-size: a program whose size cannot be told is said and counted (#5221)"
out="$(fixture unmeasured.sh)"
eq "an argument, a command's output, a name given no value and a loop's word" "unmeasured.sh:1 unmeasured.sh:2 unmeasured.sh:3 unmeasured.sh:4 " "$(lines_of UNMEASURED "$out")"
eq "and the count is in the last line" "READ files=1 programs=5 unmeasured=4" "$(printf '%s\n' "$out" | tail -1 | sed 's/ largest=.* un/ un/')"
eq "a program behind an option whose value never closes is said, never passed over" \
  "UNMEASURED option-untold.sh:1: awk: an option before it cannot be read to its end" "$(fixture option-untold.sh | grep '^UNMEASURED ')"
out="$(fixture gone.sh)"
case "$out" in *"UNREAD gone.sh"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "FAIL: a file that cannot be read is not said: ${out:0:300}" ;; esac

echo "inline-program-size: the program that failed on Linux in #5181, handed over as it was then, is found (#5221)"
mkdir -p "$T/then"
sed "s/-c 'exec(compile(open(3, \"rb\").*3<<<\"\\\$WRITE_READING_PY\"/-c \"\$WRITE_READING_PY\"/" "$DIR/payload-write-gate.sh" > "$T/then/payload-write-gate.sh"
printf 'payload-write-gate.sh\n' > "$T/list"
as_then='-B -c "[$]WRITE_READING_PY"'
eq "control: the stand in hands that program over as one argument, once" 1 "$(grep -c -e "$as_then" "$T/then/payload-write-gate.sh")"
then_line="$(grep -n -e "$as_then" "$T/then/payload-write-gate.sh" | cut -d: -f1)"
eq "and it is the finding" "payload-write-gate.sh:$then_line " "$(lines_of OVER "$(scan "$T/then" "$T/list")")"

echo "inline-program-size: this machine starts a program of 96 KiB handed as one argument (#5221)"
at_limit="$(python3 -I -B -c 'import subprocess, sys; n = int(sys.argv[1]); print(subprocess.run([sys.executable, "-c", "#" * n]).returncode)' "$LIMIT" 2>&1)"
eq "at the size allowed" 0 "$at_limit"
linux_limit="$(python3 -I -B -c 'import subprocess, sys
try:
    print("starts, exit %d" % subprocess.run([sys.executable, "-c", "#" * 131072]).returncode)
except OSError as e:
    print("does not start: %s" % e.strerror)' 2>&1)"
echo "inline-program-size: a program of 131072 bytes on this machine $linux_limit"
if [ -r /proc/version ]; then eq "Linux refuses one of 131072 bytes" "does not start: Argument list too long" "$linux_limit"; fi

echo "inline-program-size: no file of the repository hands over a program over 96 KiB as one argument (#5221)"
bash "$DIR/lib/repo-files.sh" "$ROOT" > "$T/list" 2>/dev/null
tree="$(scan "$ROOT" "$T/list")"
eq "none is over" "" "$(printf '%s\n' "$tree" | grep '^OVER ')"
eq "every file was read" "" "$(printf '%s\n' "$tree" | grep '^UNREAD ')"
read_line="$(printf '%s\n' "$tree" | tail -1)"
programs="$(printf '%s\n' "$read_line" | sed -n 's/^READ files=[0-9]* programs=\([0-9]*\) .*/\1/p')"
if [ "${programs:-0}" -ge 5000 ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAIL: the scan read ${programs:-no} programs in $ROOT, where 11,589 were read on 2026-12-30, so it is not reading the repository: ${read_line:0:300}"; fi
echo "inline-program-size: $read_line"
echo "inline-program-size: the unmeasured ones above, by why (python3 -I -B payload/hooks/lib/inline_program_sizes.py <root> <list file> $LIMIT names each):"
printf '%s\n' "$tree" | sed -n -E 's/^UNMEASURED [^ ]+ [^ ]+ //p' | sed -E 's/^[^ ]+ is (given|read|added|made) /a variable is \1 /' | sort | uniq -c | sort -rn

printf 'SUITE-RESULT passed=%d failed=%d\n' "$passed" "$failed"
[ "$failed" = 0 ]
