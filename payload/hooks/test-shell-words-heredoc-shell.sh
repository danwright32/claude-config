#!/usr/bin/env bash
# The shared command reader (lib/shell-words.py _records) hands back the commands of a heredoc a
# shell reads its commands from (claude-config#4497).
#
# `bash <<'EOF'`, a line holding a command, `EOF` runs that command in bash and zsh, and so does
# `cat <<'EOF' | bash`. A gate that judges each command reads them through this reader, so the
# body's commands must be among the commands it hands back.
#
# What this suite holds:
#   R1  the body of a heredoc a shell reads its commands from is handed back as commands of their
#       own, right after the shell's record and one wrapper deeper, and a real bash and zsh run
#       the same command, so each row is a shape the shells really run (L48); where only zsh
#       runs it (several inputs to one command), it is read all the same;
#   R2  the shell's record keeps the reason it always had, so whoever refused it still does;
#   R3  a heredoc no shell reads as commands (a program's data, a script file's input, another
#       descriptor) hands back nothing, and a real bash and zsh run nothing from it;
#   R4  an unquoted body is read as the shell hands it on, its backslashes taken out as the shell
#       takes them out;
#   R5  a body that cannot be read to its end makes the whole reading a crude one.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SW="$DIR/lib/shell-words.py"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/heredoc-shell.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

echo "the reader: a heredoc a shell reads its commands from is handed back as commands (claude-config#4497)"

# One line for each check: "ok<TAB>description" or "FAIL<TAB>description<TAB>why",
# "unmeasured<TAB>what" for a part this machine cannot measure, and last "rows<TAB>how many
# checks were written", so a comparison cut short is told from one that ran to its end.
python3 -B - "$SW" "$T" > "$T/rows.tsv" <<'PY'
import importlib.util
import os
import re
import subprocess
import sys

sw_path, work = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("shell_words", sw_path)
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)

HOME, BIN, RUN, LOG = (os.path.join(work, n) for n in ("home", "bin", "run", "git.log"))
for d in (HOME, BIN, RUN):
    os.makedirs(d)
# A stand in for git that records its words and runs nothing, and one for sudo that runs its
# command as it is, so no row asks for a password.
for name, body in (("git", 'printf \'%s\\n\' "$*" >> "$GITLOG"\nexit 0\n'), ("sudo", 'exec "$@"\n')):
    with open(os.path.join(BIN, name), "w") as f:
        f.write("#!/bin/sh\n" + body)
    os.chmod(os.path.join(BIN, name), 0o755)
SHELLS = [s for s in ("/bin/bash", "/bin/zsh") if os.path.exists(s)]
for s in ("/bin/bash", "/bin/zsh"):
    if s not in SHELLS:
        print("unmeasured\t%s is not on this machine, so no row was run under it" % s)

W = "git worktree add /tmp/x -b y"
ROWS = [0]


def row(what, why=""):
    ROWS[0] += 1
    what = what.replace("\t", " ").replace("\n", "\\n")
    why = why.replace("\t", " ").replace("\n", "\\n")
    sys.stdout.write(("FAIL\t%s\t%s\n" % (what, why)) if why else ("ok\t%s\n" % what))


def ran(command):
    """The shells among SHELLS that, running command, reach the stand in git with W's words."""
    hit = []
    for shell in SHELLS:
        if os.path.exists(LOG):
            os.remove(LOG)
        env = {"HOME": HOME, "PATH": BIN + ":/usr/bin:/bin", "GITLOG": LOG}
        subprocess.run([shell, "-c", command], cwd=RUN, env=env, stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        if os.path.exists(LOG) and "worktree add /tmp/x -b y" in open(LOG).read():
            hit.append(shell)
    return hit


def named(command):
    """Whether every shell the command names is on this machine."""
    return all(os.path.exists("/bin/" + n) for n in ("sh", "dash", "ksh", "zsh")
               if re.search(r"(?<![\w./-])%s(?![\w.-])" % n, command))


def shown(records):
    return "; ".join("%d:%s%s" % (depth, text.strip(), " [" + wrap.split("\x1d")[0] + "]" if wrap else "")
                     for _, text, wrap, _, _, _, depth in records)


def inner(command):
    """(records, crude, the index of W's record or None)."""
    records, crude = sw._records(command, "", 0)
    at = next((k for k, r in enumerate(records) if r[1].strip() == W), None)
    return records, crude, at


# ---- R1 and R2: a heredoc a shell reads its commands from ----
FED = [
    ("a quoted heredoc to bash", "bash <<'EOF'\n%s\nEOF"),
    ("an unquoted heredoc to bash", "bash <<EOF\n%s\nEOF"),
    ("a quoted heredoc to sh", "sh <<'EOF'\n%s\nEOF"),
    ("an unquoted heredoc to zsh", "zsh <<EOF\n%s\nEOF"),
    ("a quoted heredoc to dash", "dash <<'EOF'\n%s\nEOF"),
    ("a quoted heredoc to ksh", "ksh <<'EOF'\n%s\nEOF"),
    ("a quoted heredoc to cat piped to bash", "cat <<'EOF' | bash\n%s\nEOF"),
    ("an unquoted heredoc to cat piped to sh", "cat <<EOF | sh\n%s\nEOF"),
    ("a heredoc to cat - piped to sh -e", "cat - <<EOF | sh -e\n%s\nEOF"),
    ("a heredoc to cat piped to bash -s with arguments", "cat <<'EOF' | bash -s one two\n%s\nEOF"),
    ("a tab stripped heredoc (<<-) to bash", "bash <<-'EOF'\n\t%s\n\tEOF"),
    ("a heredoc to bash by its path, on descriptor 0", "/bin/bash 0<<EOF\n%s\nEOF"),
    ("a heredoc to bash -s with arguments, behind sudo", "sudo bash -s one two <<EOF\n%s\nEOF"),
    ("a heredoc to bash with options", "bash -e -o pipefail <<'EOF'\n%s\nEOF"),
    ("a heredoc to bash with a command after the opener on its line", "bash <<'EOF' && echo done\n%s\nEOF"),
    ("a heredoc to bash whose output is piped on", "bash <<'EOF' 2>&1 | tail -3\n%s\nEOF"),
    ("the last of two heredocs to bash", "bash <<'A' <<'B'\necho one\nA\n%s\nB"),
    ("a heredoc to bash after other lines of its body", "bash <<'EOF'\necho a\n%s\necho b\nEOF"),
    ("a heredoc to bash inside a subshell", "( bash <<'EOF'\n%s\nEOF\n)"),
    ("a heredoc to bash holding a heredoc to bash", "bash <<'OUT'\nbash <<'IN'\n%s\nIN\nOUT"),
    ("a heredoc to bash holding a bash -c string", "bash <<'EOF'\nbash -c '%s'\nEOF"),
]
for label, shape in FED:
    command = shape % W
    records, crude, at = inner(command)
    row("R1 %s: its body's command is a record of its own" % label,
        "" if at is not None and not crude else "the reading was %s (crude %s)" % (shown(records), crude))
    if at is not None:
        row("R1 %s: that record is inside a wrapper" % label,
            "" if records[at][6] >= 1 else "its depth was %d" % records[at][6])
    wraps = [r[2] for r in records if r[2].split("\x1d")[0] in sw.SHELLS]
    row("R2 %s: the shell's record keeps its reason" % label,
        "" if wraps and wraps[0].split("\x1d")[1:] == [sw.WHY_INPUT] else "the wrappers were %r" % (wraps,))
    listed = [t.strip() for _, t, _, _, _ in sw.every_command(command)]
    row("R1 %s: every_command lists it" % label, "" if W in listed else "it listed %r" % (listed,))
    if not named(command):
        print("unmeasured\ta shell that %s names is not on this machine, so it was not run" % label)
    elif SHELLS:
        hit = ran(command)
        row("R1 %s: a real shell runs it" % label, "" if hit == SHELLS else "only %r ran it" % (hit,))

# The flattened form the push hooks read, a line break written as "; ".
FLAT_OPENER = "bash <<'EOF'"
records, crude, at = inner("; ".join([FLAT_OPENER, W, "EOF"]))
row("R1 the flattened form: its body's command is a record of its own",
    "" if at is not None and records[at][6] == 1 else "the reading was %s" % shown(records))
# Where the shell runs is where its body's commands run.
records, _ = sw._records("cd /opt/x && bash <<'EOF'\n%s\nEOF" % W, "", 0)
dirs = [d for d, t, _, _, _, _, _ in records if t.strip() == W]
row("R1 the body's commands run where the shell does", "" if dirs == ["/opt/x"] else "their directories were %r" % (dirs,))
p = subprocess.run([sys.executable, "-B", sw_path, "read"], input=("bash <<'EOF'\n%s\nEOF" % W).encode(),
                   stdout=subprocess.PIPE, timeout=30)
texts = [rec.split("\x1c")[1].strip() for rec in p.stdout.decode().split("\x1e") if rec]
row("R1 the read mode prints the body's command", "" if texts == ["bash <<'EOF'", W] and p.returncode == 0
    else "it printed %r and exited %d" % (texts, p.returncode))
p = subprocess.run([sys.executable, "-B", sw_path, "read-lists", "0", "0", "bytes"],
                   input=("bash <<'EOF'\n%s\nEOF" % W).encode(), stdout=subprocess.PIPE, timeout=30)
blocks = [block.split("\x1e") for block in p.stdout.decode().split("\x1c")]
texts = [t.strip() for t in blocks[2][:int(blocks[0][1])]] if blocks[0][0] == "lists" else blocks[0]
row("R1 the read-lists mode prints the body's command", "" if texts == ["bash <<'EOF'", W] and p.returncode == 0
    else "it printed %r and exited %d" % (texts, p.returncode))

# ---- R3: a heredoc no shell reads as commands ----
NOT_FED = [
    ("a heredoc to cat alone", "cat <<'EOF'\n%s\nEOF"),
    ("a heredoc to a script file bash runs", "bash ./none.sh <<'EOF'\n%s\nEOF"),
    ("a heredoc beside a -c string", "bash -c 'cat' <<'EOF'\n%s\nEOF"),
    ("a heredoc on descriptor 3", "bash 3<<'EOF'\n%s\nEOF"),
    ("a heredoc to cat with a file, piped to bash", "cat ./none.txt <<'EOF' | bash\n%s\nEOF"),
    ("a heredoc to cat piped through wc to bash", "cat <<'EOF' | wc -c | bash\n%s\nEOF"),
    ("a heredoc to cat piped to a script file bash runs", "cat <<'EOF' | bash ./none.sh\n%s\nEOF"),
    ("a heredoc to cat piped to a -c string", "cat <<'EOF' | bash -c 'cat'\n%s\nEOF"),
    ("a heredoc to cat, then bash after a ;", "cat <<'EOF' ; bash\n%s\nEOF"),
    ("a heredoc to a program that is no shell", "tr a-z A-Z <<'EOF'\n%s\nEOF"),
]
# Here bash runs what a file the line does not write holds, or a filter's output, so the reading
# also says it may leave a command out (claude-config#4507).
FED_UNTOLD = ("a heredoc to cat with a file, piped to bash", "a heredoc to cat piped through wc to bash")
for label, shape in NOT_FED:
    command = shape % W
    records, crude, at = inner(command)
    row("R3 %s: its body is nobody's command" % label,
        "" if at is None and crude == (label in FED_UNTOLD) else "the reading was %s (crude %s)" % (shown(records), crude))
    if SHELLS:
        hit = ran(command)
        row("R3 %s: no real shell runs it" % label, "" if not hit else "%r ran it" % (hit,))

# ---- R1, where the shells differ: zsh reads every input a command is given, one after another ----
# bash gives the shell the last input redirection alone, so it runs none of these; zsh runs each.
# A reader that followed bash would miss what zsh runs, so each is read.
ZSH_FED = [
    ("the first of two heredocs to bash", "bash <<'A' <<'B'\n%s\nA\necho two\nB"),
    ("a heredoc to bash before a file redirected into it", "bash <<'EOF' < ./empty.sh\n%s\nEOF"),
    ("the first of two heredocs to cat piped to bash", "cat <<'A' <<'B' | bash\n%s\nA\necho two\nB"),
    ("a heredoc to cat piped to a bash that has a heredoc of its own", "cat <<'A' | bash <<'B'\n%s\nA\necho two\nB"),
]
open(os.path.join(RUN, "empty.sh"), "w").close()
ZSH = [s for s in SHELLS if s.endswith("zsh")]
# zsh runs what ./empty.sh holds after the body, a file the line does not write, so that reading
# also says it may leave a command out (claude-config#4507).
ZSH_UNTOLD = ("a heredoc to bash before a file redirected into it",)
for label, shape in ZSH_FED:
    command = shape % W
    records, crude, at = inner(command)
    row("R1 %s: its body's command is a record of its own" % label,
        "" if at is not None and crude == (label in ZSH_UNTOLD) else "the reading was %s (crude %s)" % (shown(records), crude))
    if ZSH:
        hit = ran(command)
        row("R1 %s: zsh runs it and bash does not" % label, "" if hit == ZSH else "%r ran it" % (hit,))

# ---- R4: an unquoted body is read as the shell hands it on ----
B = "\\"
# Three backslashes and a ; in an unquoted body: the shell hands on one backslash pair less, so the
# ; ends the command and the next one runs. In a quoted body the ; stays escaped and nothing runs.
loose, tight = "bash <<EOF\necho a %s; %s\nEOF" % (B * 3, W), "bash <<'EOF'\necho a %s; %s\nEOF" % (B * 3, W)
row("R4 an unquoted body: a ; its backslashes no longer escape ends the command",
    "" if inner(loose)[2] is not None else "the reading was %s" % shown(inner(loose)[0]))
row("R4 a quoted body: the same ; stays escaped", "" if inner(tight)[2] is None else "the reading was %s" % shown(inner(tight)[0]))
if SHELLS:
    row("R4 a real shell runs the command after that ; in the unquoted body", "" if ran(loose) == SHELLS else "only %r ran it" % (ran(loose),))
    row("R4 no real shell runs it in the quoted body", "" if not ran(tight) else "%r ran it" % (ran(tight),))
# A backslash joining two lines of an unquoted body is taken out before the shell reads it.
joined = "bash <<EOF\ngit worktree %s\nadd /tmp/x -b y\nEOF" % B
texts = [t.strip() for _, t, _, _, _, _, d in sw._records(joined, "", 0)[0] if d]
row("R4 an unquoted body: a backslash and a line break join two lines", "" if texts == [W] else "the body's commands were %r" % (texts,))
# A dollar sign the body escapes is the inner shell's to fill in, and one it does not is left as written.
texts = [t.strip() for _, t, _, _, _, _, d in sw._records("bash <<EOF\necho %s$HOME $USER\nEOF" % B, "", 0)[0] if d]
row("R4 an unquoted body: an escaped dollar sign loses its backslash, and a live one is left as written",
    "" if texts == ["echo $HOME $USER"] else "the body's commands were %r" % (texts,))

# ---- R5: a body that cannot be read to its end ----
records, crude, at = inner("bash <<'EOF'\necho \"never closes\n%s\nEOF" % W)
row("R5 a body holding a quote that never closes makes the reading a crude one", "" if crude else "the reading was %s" % shown(records))
row("R5 the commands the crude cut finds in that body are still handed back",
    "" if any("worktree" in r[1] for r in records) else "the reading was %s" % shown(records))
records, crude, _ = inner("bash <<'EOF'\necho fine\nEOF")
row("R5 control: a body that reads to its end leaves the reading a trusted one", "" if not crude else "it was crude")

# ---- wrapping deeper than the reader follows ----
def nested(n):
    return "\n".join(["bash <<'E%d'" % k for k in range(n)] + [W] + ["E%d" % k for k in reversed(range(n))])
records, crude, at = inner(nested(3))
row("three heredocs deep, the command is read", "" if at is not None and records[at][6] == 3 else "the reading was %s" % shown(records))
records, crude, at = inner(nested(sw.MAX_DEPTH + 2))
row("deeper than MAX_DEPTH, the reading stops at that depth",
    "" if at is None and max(r[6] for r in records) == sw.MAX_DEPTH else "the reading was %s" % shown(records))
row("deeper than MAX_DEPTH, the body left unread makes the reading a crude one", "" if crude else "the reading was a trusted one")
records, crude, at = inner(nested(sw.MAX_DEPTH))
row("control: at MAX_DEPTH the command is read and the reading is a trusted one",
    "" if at is not None and not crude else "crude was %r and the reading %s" % (crude, shown(records)))

# ---- wrapped() answers as it did for every shell command ----
WRAPPED = [
    ("bash -c 'git push'", ("bash -c", "git push", "")),
    ("bash", ("bash", None, sw.WHY_INPUT)),
    ("bash -s", ("bash", None, sw.WHY_INPUT)),
    ("bash -s ./x.sh", ("bash", None, sw.WHY_INPUT)),
    ("bash ./x.sh", ("bash", None, sw.WHY_FILE % "./x.sh")),
    ("bash ./x.sh < in.txt", ("bash", None, sw.WHY_INPUT)),
    ("sh -e -o pipefail ./x.sh", ("sh", None, sw.WHY_FILE % "./x.sh")),
    ("zsh --version", None),
    ("bash -c", None),
    ("bash --rcfile ./rc -c 'git push' name", ("bash -c", "git push", "")),
    ("bash <<< 'git push'", ("bash", None, sw.WHY_INPUT)),
]
for text, want in WRAPPED:
    got = sw.wrapped(text)
    row("wrapped() answers %r as it did" % text, "" if got == want else "it gave %r" % (got,))
print("rows\t%d" % ROWS[0])
PY
py_rc=$?
check "the python comparison ran to its end" "$([ "$py_rc" -eq 0 ] && echo ok || echo "it exited $py_rc")"

wrote="" read_rows=0
while IFS=$'\t' read -r verdict what why; do
  case "$verdict" in
    ok) read_rows=$((read_rows + 1)); check "$what" ok ;;
    FAIL) read_rows=$((read_rows + 1)); check "$what" "$why" ;;
    rows) wrote="$what" ;;
    unmeasured) echo "SUITE-PART-UNMEASURED $what" ;;
    *) check "a row of the comparison is one this suite reads" "got: $verdict" ;;
  esac
done < "$T/rows.tsv"

# A run that compared nothing, or was cut short, must not read as a pass.
if [ -n "$wrote" ] && [ "$wrote" -gt 0 ] && [ "$read_rows" -eq "$wrote" ]; then
  check "every check the comparison wrote was read, and it wrote some" ok
else
  check "every check the comparison wrote was read, and it wrote some" "it said it wrote '${wrote:-nothing}' and $read_rows were read"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
