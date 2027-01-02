#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no gate to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_make_feat
mpr_gates

SW="$HOOK_DIR/lib/shell-words.py"
STAND="$WORK/stand-in"
mkdir -p "$STAND/bin" "$STAND/where" "$STAND/run/sub"
cat > "$STAND/bin/gh" <<'EOF'
#!/bin/bash
printf '%s' "${0##*/}" >> "$STAND_IN_LOG"
for word in "$@"; do printf ' %s' "$word" >> "$STAND_IN_LOG"; done
printf '\n' >> "$STAND_IN_LOG"
EOF
cp "$STAND/bin/gh" "$STAND/bin/git"
cat > "$STAND/where/gh" <<'EOF'
#!/bin/bash
printf '%s\n' "${PWD##*/}" >> "$STAND_IN_LOG"
EOF
chmod +x "$STAND/bin/gh" "$STAND/bin/git" "$STAND/where/gh"
mkdir -p "$STAND/where-a-push"
cp "$STAND/where/gh" "$STAND/where-a-push/git"

echo "hidden forms: what bash and zsh run of each form, beside the reader's records (#5132, #5153)"

python3 -B - "$SW" "$STAND" > "$WORK/rows.tsv" 2> "$WORK/rows-err.txt" <<'PY'
import sys
sys.dont_write_bytecode = True
import importlib.util
import os
import shutil
import signal
import subprocess
import time

sw_path, stand = sys.argv[1], sys.argv[2]


def load(name, **asked):
    spec = importlib.util.spec_from_file_location(name, sw_path)
    mod = importlib.util.module_from_spec(spec)
    for key, value in asked.items():
        setattr(mod, key, value)
    spec.loader.exec_module(mod)
    return mod


sw = load("shell_words")
names_kept = load("shell_words_names_kept", MODIFIERS_NAME=True, ADDS_NAME=True)


def row(ok, what, why=""):
    print(("ok\t%s" % what) if ok else ("FAIL\t%s\t%s" % (what, why.replace("\t", " ").replace("\n", " "))))


MERGE = ("gh pr merge 7", ("gh", "pr", "merge"), "7")
FORCE = ("git push --force origin x", ("git", "push"), "--force")
SKIP = ("git commit --no-verify -m x", ("git", "commit"), "--no-verify")
MEASURED = {"bash": "3.2.57", "zsh": "5.9"}
SHELL_FLAGS = {"bash": ["-c"], "zsh": ["-f", "-c"]}
SECONDS_A_SHELL_MAY_TAKE = 10


def found_shells():
    found = {}
    for name in MEASURED:
        path = shutil.which(name)
        if not path:
            continue
        said = subprocess.run([path, "--version"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              timeout=SECONDS_A_SHELL_MAY_TAKE).stdout.decode("utf-8", "replace")
        found[name] = (path, MEASURED[name] in said.splitlines()[0] if said else False)
    return found


SHELLS = found_shells()


NOT_JUDGED = []


def ran(shell, line, stand_ins="bin", seconds=SECONDS_A_SHELL_MAY_TAKE):
    log = os.path.join(stand, "run", "calls.log")
    open(log, "w").close()
    env = {"PATH": os.path.join(stand, stand_ins) + ":/usr/bin:/bin", "STAND_IN_LOG": log, "HOME": os.path.join(stand, "run")}
    shell_of_its_own_group = subprocess.Popen([SHELLS[shell][0]] + SHELL_FLAGS[shell] + [line], cwd=os.path.join(stand, "run"),
                                              env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                              stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        shell_of_its_own_group.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        NOT_JUDGED.append((shell, line))
        try:
            os.killpg(shell_of_its_own_group.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        shell_of_its_own_group.wait()
    with open(log) as calls:
        return calls.read().splitlines()


def ended(pid, within=5.0):
    until = time.monotonic() + within
    while time.monotonic() < until:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        time.sleep(0.05)
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        return True
    return False


def records(reader, line):
    text, code = reader.read(line)
    return [rec.split("\x1c") for rec in text.split("\x1e") if rec], code


def reads(reader, line, marker):
    _, head, flag = marker
    found, _ = records(reader, line)
    for rec in found:
        field = rec[7].split("\x1d")
        if tuple(field[:len(head)]) == head and flag in field[-1].split("\x1f"):
            return True
    return False


def unreadable(reader, line):
    found, code = records(reader, line)
    return code != 0 or any(rec[8].partition("\x1d")[2] for rec in found)


RUN_BY_BOTH, RUN_BY_BASH, RUN_BY_ZSH, RUN_BY_NEITHER = "bash zsh", "bash", "zsh", ""

NAMED = [
    ("bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("A[1]=x @C@", RUN_BY_BOTH),
    ("while A[1]=x { @C@; break }", RUN_BY_ZSH),
    ("if true; { true } ( @C@ )", RUN_BY_ZSH),
    ('if [[ -n "" ]] { : } elif [[ -n x ]] ( @C@ )', RUN_BY_ZSH),
]

A_STRING_OPENING_ON_A_REDIRECTION = [
    ("sh -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ('bash -c "2>/dev/null @C@"', RUN_BY_BOTH),
    ("bash -c -- '2>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -ec '2>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -o errexit -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("/bin/sh -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '> /dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '2> /dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '</dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '< /dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '>>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '&>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '&> /dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '2>&1 @C@'", RUN_BY_BOTH),
    ("bash -c '>&2 @C@'", RUN_BY_BOTH),
    ("bash -c '<>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '<<<x @C@'", RUN_BY_BOTH),
    ("bash -c '<<< x @C@'", RUN_BY_BOTH),
    ("bash -c '3>/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '2>/dev/null >/dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '2>/dev/null > /dev/null </dev/null @C@'", RUN_BY_BOTH),
    ("bash -c '2>/dev/null A=1 @C@'", RUN_BY_BOTH),
    ("bash -c '2>\"/dev/null\" @C@'", RUN_BY_BOTH),
    ("bash -c '2>/dev/null @C@; echo done'", RUN_BY_BOTH),
    ("bash -c '2>/dev/null; @C@'", RUN_BY_BOTH),
    ("bash -c '2>/dev/null @C@' arg0 arg1", RUN_BY_BOTH),
    ("bash -c \"bash -c '2>/dev/null @C@'\"", RUN_BY_BOTH),
    ("sh -c 'sh -c \"2>/dev/null @C@\"'", RUN_BY_BOTH),
    ("2>/dev/null bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("command bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("env bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("exec bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("time bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("true && bash -c '2>/dev/null @C@'", RUN_BY_BOTH),
    ("( bash -c '2>/dev/null @C@' )", RUN_BY_BOTH),
    ("echo $(bash -c '2>/dev/null @C@')", RUN_BY_BOTH),
    ("find . -maxdepth 0 -exec sh -c '2>/dev/null @C@' \\;", RUN_BY_BOTH),
    ("bash 2>/dev/null -c '@C@'", RUN_BY_BOTH),
    ("bash -c 2>/dev/null '@C@'", RUN_BY_BOTH),
    ("bash -c '@C@' 2>/dev/null", RUN_BY_BOTH),
    ("bash -c '@C@' '2>/dev/null'", RUN_BY_BOTH),
    ("eval '2>/dev/null @C@'", RUN_BY_BOTH),
]

A_SUBSCRIPTED_SETTING = [
    ("A[1]+=x @C@", RUN_BY_BOTH),
    ("A[1]= @C@", RUN_BY_BOTH),
    ("_A[1]=x @C@", RUN_BY_BOTH),
    ("A[1]=x B[2]=y @C@", RUN_BY_BOTH),
    ("A=1 B[2]=y @C@", RUN_BY_BOTH),
    ("B[2]=y A=1 @C@", RUN_BY_BOTH),
    ("A[1]=x 2>/dev/null @C@", RUN_BY_BOTH),
    ("2>/dev/null A[1]=x @C@", RUN_BY_BOTH),
    ('A["1"]=x @C@', RUN_BY_BOTH),
    ("A[$((1+1))]=x @C@", RUN_BY_BOTH),
    ("A[${i:-1}]=x @C@", RUN_BY_BOTH),
    ("A[$(echo 1)]=x @C@", RUN_BY_BOTH),
    ("A[`echo 1`]=x @C@", RUN_BY_BOTH),
    ("A[(1+1)]=x @C@", RUN_BY_BOTH),
    ("A[(r)x]=y @C@", RUN_BY_BOTH),
    ("A[1,2]=x @C@", RUN_BY_BOTH),
    ("A[-1]=x @C@", RUN_BY_BOTH),
    ("A[@]=x @C@", RUN_BY_BOTH),
    ('A[1]="x y" @C@', RUN_BY_BOTH),
    ("A[1]=$(echo x) @C@", RUN_BY_BOTH),
    ("A[1]=(x y) @C@", RUN_BY_BOTH),
    ("A[1]=x command @C@", RUN_BY_BOTH),
    ("A[1]=x env @C@", RUN_BY_BOTH),
    ("A[1]=x bash -c '@C@'", RUN_BY_BOTH),
    ("A[1]=x eval '@C@'", RUN_BY_BOTH),
    ("bash -c 'A[1]=x @C@'", RUN_BY_BOTH),
    ("eval 'A[1]=x @C@'", RUN_BY_BOTH),
    ("if A[1]=x @C@; then :; fi", RUN_BY_BOTH),
    ("true && A[1]=x @C@", RUN_BY_BOTH),
    ("( A[1]=x @C@ )", RUN_BY_BOTH),
    ("echo $(A[1]=x @C@)", RUN_BY_BOTH),
    ("{ A[1]=x @C@; }", RUN_BY_BOTH),
    ("! A[1]=x @C@", RUN_BY_BOTH),
    ("for i in 1; do A[1]=x @C@; done", RUN_BY_BOTH),
    ("A[1]=x GH_REPO=acme/widget @C@", RUN_BY_BOTH),
    ("A[1]=x noglob @C@", RUN_BY_ZSH),
    ("A[1 + 1]=x @C@", RUN_BY_BASH),
    ("A[ 1 ]=x @C@", RUN_BY_BASH),
    ('A["a b"]=x @C@', RUN_BY_BASH),
    ("A['a b']=x @C@", RUN_BY_BASH),
    ("A[a[1 2]]=x @C@", RUN_BY_BASH),
    ("A[1 2]+=x @C@", RUN_BY_BASH),
    ("B=1 A[1 2]=x @C@", RUN_BY_BASH),
    ("A[;]=x @C@", RUN_BY_BASH),
    ("A[1;2]=x @C@", RUN_BY_BASH),
    ("A[1|2]=x @C@", RUN_BY_BASH),
    ("A[1&&1]=x @C@", RUN_BY_BASH),
    ("A[1<2]=x @C@", RUN_BY_BASH),
    ("A[1>0]=x @C@", RUN_BY_BASH),
    ("A[1 # 2]=x @C@", RUN_BY_BASH),
    ("A[1]=x A[;]=y @C@", RUN_BY_BASH),
    ("if A[1 2]=x @C@; then :; fi", RUN_BY_BASH),
    ("{ A[1 2]=x @C@; }", RUN_BY_BASH),
    ("( A[;]=x @C@ )", RUN_BY_BASH),
    ("bash -c 'A[;]=x @C@'", RUN_BY_BOTH),
    ("env A[1]=x @C@", RUN_BY_BASH),
    ("A[;]=x A[;]=y @C@", RUN_BY_BASH),
    ("A[;]=x B[;]=y C[;]=z @C@", RUN_BY_BASH),
    ("A[1;2]=x B=2 A[3;4]+=y @C@", RUN_BY_BASH),
    ("A[;]=x >|o @C@", RUN_BY_BASH),
]

BEHIND_THE_WORD_THAT_CLOSES_A_COMPOUND = [
    ("if true; { true } (@C@)", RUN_BY_ZSH),
    ("if true; { true; } ( @C@ )", RUN_BY_ZSH),
    ("if true; { true }\t( @C@ )", RUN_BY_ZSH),
    ("if true; { (true) } ( @C@ )", RUN_BY_ZSH),
    ("if true; { { true } } ( @C@ )", RUN_BY_ZSH),
    ("if { true } ( @C@ )", RUN_BY_ZSH),
    ("if true; { true } ( @C@ ) 2>/dev/null", RUN_BY_ZSH),
    ("if true; { true } ( ( @C@ ) )", RUN_BY_ZSH),
    ("if true; { true } ( { @C@ } )", RUN_BY_ZSH),
    ("if true; { true } ( A=1 @C@ )", RUN_BY_ZSH),
    ("if true; { true } ( A[1]=x @C@ )", RUN_BY_ZSH),
    ("if true; { true } ( bash -c '@C@' )", RUN_BY_ZSH),
    ("if true; { true } ( bash -c '2>/dev/null @C@' )", RUN_BY_ZSH),
    ("if true; { true } ( echo a; @C@ )", RUN_BY_ZSH),
    ("if true; { true } ( @C@ ); echo after", RUN_BY_ZSH),
    ("if true; { true } ( @C@ ) | cat", RUN_BY_ZSH),
    ("if true; { true } ( @C@ ) && echo and", RUN_BY_ZSH),
    ("! if true; { true } ( @C@ )", RUN_BY_ZSH),
    ("true && if true; { true } ( @C@ )", RUN_BY_ZSH),
    ("( if true; { true } ( @C@ ) )", RUN_BY_ZSH),
    ("{ if true; { true } ( @C@ ) }", RUN_BY_ZSH),
    ("case x in x) if true; { true } ( @C@ );; esac", RUN_BY_ZSH),
    ("f() { if true; { true } ( @C@ ) }; f", RUN_BY_ZSH),
    ("zsh -c 'if true; { true } ( @C@ )'", RUN_BY_BOTH),
    ("eval 'if true; { true } ( @C@ )'", RUN_BY_ZSH),
    ('if [[ -n "" ]] { : } elif (true) ( @C@ )', RUN_BY_ZSH),
    ('if [[ -n "" ]] { : } elif true; { true } ( @C@ )', RUN_BY_ZSH),
    ("if false; then :; elif true; { true } ( @C@ )", RUN_BY_ZSH),
    ("if false; { false } { echo no } elif { true } ( @C@ )", RUN_BY_ZSH),
    ("if true; { true } always { true } ( @C@ )", RUN_BY_ZSH),
    ("if true; { true } 2>/dev/null ( @C@ )", RUN_BY_ZSH),
    ("if true; { true } @C@", RUN_BY_ZSH),
    ("if { true } @C@", RUN_BY_ZSH),
    ("if true; { true } then @C@; fi", RUN_BY_ZSH),
    ("if { true } then @C@; fi", RUN_BY_ZSH),
    ("while { true } do @C@; break; done", RUN_BY_ZSH),
    ("while true; { true } @C@ && break", RUN_BY_ZSH),
    ("if true; { true } A=1 @C@", RUN_BY_ZSH),
    ("if true; { true } A[1]=x @C@", RUN_BY_ZSH),
    ("if true; { true } 2>/dev/null @C@", RUN_BY_ZSH),
    ("if true; { true } 2>/dev/null A=1 @C@", RUN_BY_ZSH),
    ("if true; { true } noglob @C@", RUN_BY_ZSH),
    ("if true; { true } command @C@", RUN_BY_ZSH),
    ("if true; { true } ! @C@", RUN_BY_ZSH),
    ("if true; { true } bash -c '@C@'", RUN_BY_ZSH),
    ("if true; { true } eval '@C@'", RUN_BY_ZSH),
    ("if { true } always { true } @C@", RUN_BY_ZSH),
    ("if false; { false } { echo no } elif { true } @C@", RUN_BY_ZSH),
    ("if if true; then true; fi @C@", RUN_BY_ZSH),
    ("if case x in x) true;; esac ( @C@ )", RUN_BY_ZSH),
    ("if case x in x) true;; esac @C@", RUN_BY_ZSH),
    ("if for i in 1; do true; done @C@", RUN_BY_ZSH),
    ("if for i in 1; do { true } done @C@", RUN_BY_ZSH),
    ("if for i in 1; do case y in y) true;; esac done @C@", RUN_BY_ZSH),
    ("if if true; then { true } fi @C@", RUN_BY_ZSH),
    ("if if true; then case y in y) true;; esac fi @C@", RUN_BY_ZSH),
    ("if case x in x) { true } esac @C@", RUN_BY_ZSH),
    ("if case x in x) case y in y) true;; esac esac @C@", RUN_BY_ZSH),
    ("if for i in 1; do { { true } } done @C@", RUN_BY_ZSH),
    ("if for i in 1; do { case y in y) true;; esac } done @C@", RUN_BY_ZSH),
    ("if for i in 1; do { true } done 2>/dev/null @C@", RUN_BY_ZSH),
    ("if for i in 1; do { true } done noglob @C@", RUN_BY_ZSH),
    ("if for i in 1; do { true } done bash -c '@C@'", RUN_BY_ZSH),
    ("if for i in 1; do { true }  done\t@C@", RUN_BY_ZSH),
    ("while for i in 1; do { true } done @C@ && break", RUN_BY_ZSH),
    ("zsh -c 'if for i in 1; do { true } done @C@'", RUN_BY_BOTH),
    ("if case x in x) { true } esac ( @C@ )", RUN_BY_ZSH),
    ("if case x in x) case y in y) true;; esac esac ( @C@ )", RUN_BY_ZSH),
    ("if case x in x) { { true } } esac ( @C@ )", RUN_BY_ZSH),
    ("if case x in x) { true } esac 2>/dev/null ( @C@ )", RUN_BY_ZSH),
    ("if for i in 1; do for j in 1; do true; done done @C@", RUN_BY_NEITHER),
    ("if if true; then if true; then true; fi fi @C@", RUN_BY_NEITHER),
    ("if for i in 1; do { true } done ( @C@ )", RUN_BY_NEITHER),
]

BEHIND_A_REDIRECTION_THAT_ENDS_ON_A_BAR = [
    (">|o @C@", RUN_BY_BOTH),
    (">| o @C@", RUN_BY_BOTH),
    ("2>|o @C@", RUN_BY_BOTH),
    ("3>| o @C@", RUN_BY_BOTH),
    (">|/dev/null @C@", RUN_BY_BOTH),
    (">|o 2>|p @C@", RUN_BY_BOTH),
    (">|o A=1 @C@", RUN_BY_BOTH),
    ("A=1 >|o @C@", RUN_BY_BOTH),
    ("A[1]=x >|o @C@", RUN_BY_BOTH),
    ("true && >|o @C@", RUN_BY_BOTH),
    ("true; >|o @C@; true", RUN_BY_BOTH),
    ("true | >|o @C@", RUN_BY_BOTH),
    (">|o @C@ | cat", RUN_BY_BOTH),
    ("( >|o @C@ )", RUN_BY_BOTH),
    ("{ >|o @C@; }", RUN_BY_BOTH),
    ("echo $(>|o @C@)", RUN_BY_BOTH),
    ("if true; then >|o @C@; fi", RUN_BY_BOTH),
    ("if true; { true } >|o @C@", RUN_BY_ZSH),
    ("bash -c '>|o @C@'", RUN_BY_BOTH),
    ("bash -c '>| o @C@'", RUN_BY_BOTH),
    ("bash -c '2>|o @C@'", RUN_BY_BOTH),
    ("bash -c '>|/dev/null @C@'", RUN_BY_BOTH),
    ("sh -c '>|o @C@'", RUN_BY_BOTH),
    ('bash -c ">|o @C@"', RUN_BY_BOTH),
    ("bash -c '2>/dev/null >|o @C@'", RUN_BY_BOTH),
    ("eval '>|o @C@'", RUN_BY_BOTH),
    ("zsh -c '>|o @C@'", RUN_BY_BOTH),
    ("zsh -c '&>|o @C@'", RUN_BY_BOTH),
    ("zsh -c '&>| o @C@'", RUN_BY_BOTH),
    ("zsh -c '>>|o @C@'", RUN_BY_BOTH),
    ("zsh -c '>>| o @C@'", RUN_BY_BOTH),
    ("zsh -c '>&|o @C@'", RUN_BY_BOTH),
    ("zsh -c '&>>|o @C@'", RUN_BY_BOTH),
    ("zsh -c '>>&|o @C@'", RUN_BY_BOTH),
    ("zsh -c '2>>|o @C@'", RUN_BY_BOTH),
]

A_BAR_REDIRECTION_AMONG_THE_WORDS = [
    ("gh >|o pr merge 7", RUN_BY_BOTH),
    ("gh >| o pr merge 7", RUN_BY_BOTH),
    ("gh pr >|o merge 7", RUN_BY_BOTH),
    ("gh pr >| o merge 7", RUN_BY_BOTH),
    ("gh pr merge >|o 7", RUN_BY_BOTH),
    ("gh pr merge >| o 7", RUN_BY_BOTH),
    ("gh pr merge 7 >|o", RUN_BY_BOTH),
    ("gh pr merge 7 >| o", RUN_BY_BOTH),
    ("gh pr 2>|o merge 7", RUN_BY_BOTH),
    ("gh>|o pr merge 7", RUN_BY_BOTH),
    ("bash -c 'gh >| o pr merge 7'", RUN_BY_BOTH),
    ("zsh -c 'gh >>| o pr merge 7'", RUN_BY_BOTH),
    ("zsh -c 'gh &>| o pr merge 7'", RUN_BY_BOTH),
]

STILL_READ_WHERE_NO_SHELL_RUNS_IT = [
    "echo x >| @C@",
    "echo x \\>| @C@",
    "bash -c '2>/dev/null true' '@C@'",
    "bash -c '2>/dev/null' '@C@'",
    "bash '2>/dev/null' -c '@C@'",
    "find . -maxdepth 0 -exec '>x' @C@ \\;",
    "if true; { true }; ( @C@ )",
    "if true; { true } { @C@ }",
    "A[; @C@; ]=x true",
    "A[1]=x; @C@",
]

NEVER_READ_AS_THE_COMMAND = [
    "A[1][2]=x @C@",
    "A[a]b]=x @C@",
    "A[1] =x @C@",
    "A[1=x @C@",
    "1A[1]=x @C@",
    "'A[1]=x' @C@",
    "A\\[1]=x @C@",
    "A['x]=y' @C@",
    "echo '2>/dev/null @C@'",
    "bash -c '2>/dev/null echo @C@'",
    "bash -c 'echo \"2>/dev/null @C@\"'",
    "echo A[1]=x @C@",
    "A[1]=x echo @C@",
    "echo 'A[1]=x @C@'",
    "if true; { true } ( echo @C@ )",
    "echo 'if true; { true } ( @C@ )'",
    "echo fi @C@",
    "echo done @C@",
    "echo esac @C@",
]

families = [("a form the issues name", NAMED, (MERGE, FORCE, SKIP)),
            ("a string opening on a redirection", A_STRING_OPENING_ON_A_REDIRECTION, (MERGE,)),
            ("a subscripted setting", A_SUBSCRIPTED_SETTING, (MERGE,)),
            ("behind the word that closes a compound command", BEHIND_THE_WORD_THAT_CLOSES_A_COMPOUND, (MERGE,)),
            ("behind a redirection that ends on a bar", BEHIND_A_REDIRECTION_THAT_ENDS_ON_A_BAR, (MERGE, FORCE, SKIP)),
            ("a redirection that ends on a bar among the command's words", A_BAR_REDIRECTION_AMONG_THE_WORDS, (MERGE,))]
READ_ITSELF = (BEHIND_A_REDIRECTION_THAT_ENDS_ON_A_BAR, A_BAR_REDIRECTION_AMONG_THE_WORDS)

print("shells\t%s" % " ".join(sorted(SHELLS)))
AS_MEASURED = sorted(name for name, (path, as_measured) in SHELLS.items() if as_measured)
for name in sorted(set(SHELLS) - set(AS_MEASURED)):
    print("unmeasured\t%s\tit is not version %s, which the rows were measured on" % (name, MEASURED[name]))


def a_row_is_compared(the_shells_it_ran, as_measured):
    return bool(as_measured) and set(the_shells_it_ran) <= set(as_measured)


def row_of_the_measured_shells(ok, what, why="", ran_only=()):
    if a_row_is_compared(ran_only, AS_MEASURED):
        row(ok, what, why)
    else:
        print("compared nothing\t%s" % what)


for name, (path, as_measured) in sorted(SHELLS.items()):
    calls = ran(name, MERGE[0])
    row(calls == [MERGE[0]], "control: %s runs the stand in for a merge typed plainly" % name, "it logged %r" % (calls,))

A_LINE_THAT_OUTLASTS_ITS_TIME = "sleep 60 & echo $! > outlasts.pid; wait"
SECONDS_THE_CONTROL_GIVES_IT = 3
for name in sorted(SHELLS):
    kept = os.path.join(stand, "run", "outlasts.pid")
    ran(name, A_LINE_THAT_OUTLASTS_ITS_TIME, seconds=SECONDS_THE_CONTROL_GIVES_IT)
    recorded = NOT_JUDGED.count((name, A_LINE_THAT_OUTLASTS_ITS_TIME))
    NOT_JUDGED[:] = [pair for pair in NOT_JUDGED if pair != (name, A_LINE_THAT_OUTLASTS_ITS_TIME)]
    started = None
    if os.path.exists(kept):
        with open(kept) as said:
            started = int((said.read().split() or ["0"])[0]) or None
        os.remove(kept)
    row(recorded == 1, "control: a line %s does not end inside its time is recorded once as a line not judged" % name,
        "recorded %d times" % recorded)
    row(started is not None and ended(started), "control: what such a line started under %s ends with it" % name,
        "the line started nothing inside %d seconds" % SECONDS_THE_CONTROL_GIVES_IT if started is None
        else "process %d was still running, and the control ended it" % started)

unread_by_the_reader, hidden, misclaimed, run_somewhere = [], [], [], 0
for family, forms, markers in families:
    for form, claimed in forms:
        for marker in markers:
            line = form.replace("@C@", marker[0])
            seen = reads(sw, line, marker) or unreadable(sw, line)
            if not seen:
                unread_by_the_reader.append(line)
            for name, (path, as_measured) in sorted(SHELLS.items()):
                if "zsh -c" in line and "zsh" not in SHELLS:
                    continue
                it_ran = marker[0] in ran(name, line)
                run_somewhere += it_ran
                if it_ran and not seen:
                    hidden.append("%s runs [%s]" % (name, line))
                if as_measured and it_ran != (name in claimed.split()):
                    misclaimed.append("%s %s [%s]" % (name, "runs" if it_ran else "does not run", line))
    row(not [l for l in unread_by_the_reader if any(l == f.replace("@C@", m[0]) for f, _ in forms for m in markers)],
        "the reader reads the command in each of %d lines of %s" % (len(forms) * len(markers), family),
        "; ".join(l for l in unread_by_the_reader if any(l == f.replace("@C@", m[0]) for f, _ in forms for m in markers))[:900])
not_read_itself = [form.replace("@C@", marker[0]) for family, forms, markers in families if forms in READ_ITSELF
                   for form, claimed in forms for marker in markers
                   if not reads(sw, form.replace("@C@", marker[0]), marker)]
row(not not_read_itself, "behind a redirection that ends on a bar the command itself is read, with no mark standing in for it",
    "%d not read, the first: %s" % (len(not_read_itself), "; ".join(not_read_itself[:6])))
row(not hidden, "wherever bash or zsh runs the command, the reader reads it or says the line is unreadable",
    "%d hidden, the first: %s" % (len(hidden), "; ".join(hidden[:4])))
row_of_the_measured_shells(not misclaimed, "each form runs in the shells its row says, on the versions the rows were measured on",
                           "%d differ, the first: %s" % (len(misclaimed), "; ".join(misclaimed[:4])))
row(run_somewhere >= len(SHELLS) * 3, "control: the shells on this machine ran the command in several forms",
    "only %d runs across %d shells, so the rows above compared the reader with nothing" % (run_somewhere, len(SHELLS)))

dropped = [f for f in STILL_READ_WHERE_NO_SHELL_RUNS_IT if not reads(sw, f.replace("@C@", MERGE[0]), MERGE)]
row(not dropped, "a command the reading gave before is still given, in %d lines no shell runs it in" % len(STILL_READ_WHERE_NO_SHELL_RUNS_IT),
    "; ".join(dropped))
taken = [f for f in NEVER_READ_AS_THE_COMMAND if reads(sw, f.replace("@C@", MERGE[0]), MERGE)]
row(not taken, "control: words that only mention the command are no command, in %d lines" % len(NEVER_READ_AS_THE_COMMAND),
    "; ".join(taken))
for name, (path, as_measured) in sorted(SHELLS.items()):
    if not as_measured:
        continue
    spoken = [f for f in NEVER_READ_AS_THE_COMMAND if MERGE[0] in ran(name, f.replace("@C@", MERGE[0]))]
    row(not spoken, "control: %s runs the command in none of those lines" % name, "; ".join(spoken))

FRONTS = ["A[1]=x", "A[;]=x", "A[1 + 1]=x", "A[1;2]+=x", "B=2", ">|o", "2>|o", ">o", "2>/dev/null", "time", "!",
          "noglob", "command", "builtin", "if true; { true }", "if true; then true; fi", "{ true; }"]
TWO_FRONTS_TOGETHER = ["%s %s %s" % (a, b, MERGE[0]) for a in FRONTS for b in FRONTS]
hidden, run_somewhere = [], 0
for line in TWO_FRONTS_TOGETHER:
    seen = reads(sw, line, MERGE) or unreadable(sw, line)
    for name in sorted(SHELLS):
        it_ran = MERGE[0] in ran(name, line)
        run_somewhere += it_ran
        if it_ran and not seen:
            hidden.append("%s runs [%s]" % (name, line))
row(not hidden, "wherever bash or zsh runs the command behind two of these forms together, in %d lines, the reader "
    "reads it or says the line is unreadable" % len(TWO_FRONTS_TOGETHER),
    "%d hidden, the first: %s" % (len(hidden), "; ".join(hidden[:4])))
row(run_somewhere >= len(SHELLS) * 40, "control: the shells on this machine ran the command behind two forms together in many lines",
    "only %d runs across %d shells, so the row above compared the reader with little" % (run_somewhere, len(SHELLS)))
once = [line for line in ("while read x; do true; done < <(git status)", "{ true; } > >(git status)", "if true; { true } < <(git status)")
        if sum(rec[7].startswith("git\x1dstatus") for rec in records(sw, line)[0]) != 1]
row(not once, "a process substitution behind the word that closes a compound command is read once", "; ".join(once))
A_STRING_OF_TWO_READINGS_WITH_A_JOINED_LINE = ["bash -c '2>/dev/null gh pr mer\\\nge 7' x", "bash -c '>x' 'gh pr mer\\\nge 7'",
                                               "bash -c '2>/dev/null gh pr mer\\\nge 7'"]
unjoined = [line for line in A_STRING_OF_TWO_READINGS_WITH_A_JOINED_LINE if MERGE[0] not in (sw.inner_typed(line) or "")]
row(not unjoined, "a line a backslash joins inside a string that opens on a redirection, or inside the word behind one, is "
    "joined in the command as typed, as it is in any other wrapper's string", "; ".join(repr(line) for line in unjoined))


def settings(line):
    found, _ = records(sw, line)
    return [rec[6].split("\n") for rec in found if rec[7].startswith("gh\x1d")]


def answer(what, got, want):
    row(got == want, what, "got %r, not %r" % (got, want))


answer("a subscripted setting and the setting behind it are both the command's",
       settings("A[1]=x GH_REPO=acme/widget gh pr merge 7"), [["A[1]=x", "GH_REPO=acme/widget"]])
answer("a subscripted setting that adds is kept as written", settings("A[1]+=x gh pr merge 7"), [["A[1]+=x"]])
answer("a subscript is kept as written and its value read as any value is",
       settings("A[\"a b\"]='x y' gh pr merge 7"), [['A["a b"]=x y']])
answer("a subscript holding a separator is one setting", settings("A[1;2]=x gh pr merge 7")[-1:], [["A[1;2]=x"]])
answer("a subscript holding blanks is one setting", settings("A[1 + 1]=x gh pr merge 7"), [["A[1 + 1]=x"]])
answer("a subscript holding brackets of its own is one setting",
       settings("A[a[1 2]]+=x gh pr merge 7"), [["A[a[1 2]]+=x"]])
answer("a setting env is handed with a subscript is the command's", settings("env A[1]=x gh pr merge 7"), [["A[1]=x"]])
A_REDIRECTION_THAT_ENDS_ON_A_BAR = (">|o", "2>|o", ">| o", ">>|o", "&>|o", ">&|o")
SETTINGS_THAT_HOLD_A_SEPARATOR = ("A[;]=x", "A[1;2]+=x", "A[1|2]=x", "A[1&2]=x", "A[;]=x B[;]=y", "B=2 A[;]=x", "A[;]=x B=2",
                                  "A[1]=x A[;]=y", "A[;]=x >|p", ">p A[;]=x", "A[;]=x >p B[;]=y")
answer("control: behind a redirection with no bar, a subscripted setting that holds a separator is the command's, in %d lines"
       % len(SETTINGS_THAT_HOLD_A_SEPARATOR),
       [held for held in SETTINGS_THAT_HOLD_A_SEPARATOR
        if settings(">o %s gh pr merge 7" % held)[-1:] != [[word for word in held.split() if "=" in word]]], [])
answer("behind a redirection that ends on a bar such a setting is the command's as well, the reader's own answer whatever "
       "the bash of this machine runs, in %d lines" % (len(A_REDIRECTION_THAT_ENDS_ON_A_BAR) * len(SETTINGS_THAT_HOLD_A_SEPARATOR)),
       ["%s %s" % (bar, held) for bar in A_REDIRECTION_THAT_ENDS_ON_A_BAR for held in SETTINGS_THAT_HOLD_A_SEPARATOR
        if settings("%s %s gh pr merge 7" % (bar, held)) != settings(">o %s gh pr merge 7" % held)
        or not reads(sw, "%s %s gh pr merge 7" % (bar, held), MERGE)], [])
MANY_IN_FRONT = [piece * count + "A[;]=x gh pr merge 7" for piece in (">|o B[1]=y ", ">|o B[;]=y ", "2>|o ")
                 for count in (1, 3, 30, 400)]
answer("behind many such redirections, with a subscripted setting behind each or none, the command is read or the line is "
       "said to be unreadable, in %d lines" % len(MANY_IN_FRONT),
       ["%d characters opening on %s" % (len(line), line[:24]) for line in MANY_IN_FRONT
        if not (reads(sw, line, MERGE) or unreadable(sw, line))], [])
answer("behind one of them and behind three the command itself is read, with no unreadable mark standing in for it",
       [line for line in MANY_IN_FRONT if len(line) < 80 and not reads(sw, line, MERGE)], [])
A_COMMAND_WORD_OR_A_CLOSING_WORD = ("noglob", "command", "builtin", "if true; { true }", "if true; then true; fi", "{ true; }")
answer("of the lines with two of these forms together, the reader gives no command and no unreadable mark only for a setting "
       "that holds a separator behind a command's word or a closing word, whatever the shells of this machine run",
       [line for line in TWO_FRONTS_TOGETHER if not (reads(sw, line, MERGE) or unreadable(sw, line))],
       ["%s %s %s" % (front, held, MERGE[0]) for front in A_COMMAND_WORD_OR_A_CLOSING_WORD for held in ("A[;]=x", "A[1;2]+=x")])


def rests(line):
    return [rec[5].strip() for rec in records(sw, line)[0]]


STILL_NAMED_AS_BEFORE = [
    ("A[1]=x gh pr merge 7", "A[1]=x gh pr merge 7"),
    ("A[1 + 1]=x gh pr merge 7", "A[1 + 1]=x gh pr merge 7"),
    ("A[;]=x gh pr merge 7", "]=x gh pr merge 7"),
    ("while A[1]=x { gh pr merge 7; break }", "A[1]=x { gh pr merge 7"),
    ("if true; { true } gh pr merge 7", "} gh pr merge 7"),
    ("if true; { true } ( gh pr merge 7 )", "} ( gh pr merge 7 )"),
    ('if [[ -n "" ]] { : } elif [[ -n x ]] ( gh pr merge 7 )', "} elif [[ -n x ]] ( gh pr merge 7 )"),
    ("if if true; then true; fi gh pr merge 7", "fi gh pr merge 7"),
    ("find . -exec 'true &>| o cd sub ;' \\;", "'true ' &>'| o cd sub ;'"),
    ("script -q /dev/null 'git >>| o commit --no-verify -m x'", "'git ' >>'| o commit --no-verify -m x'"),
]
renamed = ["%s gives no record %r" % (line, before) for line, before in STILL_NAMED_AS_BEFORE if before not in rests(line)]
row(not renamed, "the record a gate refuses by its name is given as before, in %d lines" % len(STILL_NAMED_AS_BEFORE),
    "; ".join(renamed))
answer("the command behind a subscripted setting is a second record, after the one named for the setting",
       [(rec[5], rec[9]) for rec in records(sw, "A[1]=x gh pr merge 7")[0]],
       [("A[1]=x gh pr merge 7", "0"), ("gh pr merge 7", "1")])
answer("a setting alone makes no second record", rests("A[1]=x"), ["A[1]=x"])
answer("a group closed in front of a redirection alone makes no second record",
       rests("{ gh pr view 7; } 2>/dev/null"), ["gh pr view 7", "} 2>/dev/null"])
answer("the split every caller is handed reads a subscripted word as it did",
       sw.split("A[1]=x gh pr merge 7"), ([], "A[1]=x gh pr merge 7"))


def read_to_its_end(line):
    try:
        return "marked unreadable" if unreadable(sw, line) else "read as sure"
    except RecursionError:
        return "never read to its end"


A_QUOTE_THAT_NEVER_CLOSES_IN_FRONT_OF_BUILTIN = [
    "x | 'builtin cd sub",
    "bash -c \"2>/dev/null 'builtin cd sub\"",
    "bash -c \">| 'builtin cd sub\"",
    "A[1]=x 'builtin cd sub",
    "if true; { true } \"builtin cd sub",
]
unended = ["%s is %s" % (line, got) for line, got in
           ((line, read_to_its_end(line)) for line in A_QUOTE_THAT_NEVER_CLOSES_IN_FRONT_OF_BUILTIN)
           if got != "marked unreadable"]
row(not unended, "a quote that never closes in front of builtin is marked unreadable, in %d lines"
    % len(A_QUOTE_THAT_NEVER_CLOSES_IN_FRONT_OF_BUILTIN), "; ".join(unended))


def placed(line):
    found, code = records(sw, line)
    folders = [rec[0] for rec in found if rec[7].startswith("gh\x1dpr\x1dmerge")]
    named = code != 0 or any(len(rec) > 10 and rec[10].startswith(("S:", "M:")) for rec in found)
    return (folders[0] if folders else None), named


HERE, SUB, NOWHERE = "run", "sub", None
READ_IN = {HERE: "", SUB: "sub"}
A_CD_BOTH_SHELLS_MOVE_FOR = [
    ("A[1]=x cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]+=x cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x B=2 cd sub; gh pr merge 7", SUB, SUB),
    ("B=2 A[1]=x cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x B[2]=y cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x builtin cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x cd sub && gh pr merge 7", SUB, SUB),
    ("if A[1]=x cd sub; then gh pr merge 7; fi", SUB, SUB),
    ("{ A[1]=x cd sub; gh pr merge 7; }", SUB, SUB),
    ("true && A[1]=x cd sub; gh pr merge 7", SUB, SUB),
    ("time A[1]=x cd sub; gh pr merge 7", SUB, SUB),
    ("! A[1]=x cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x cd -P sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x cd>/dev/null sub; gh pr merge 7", SUB, SUB),
    ("cd sub >|o; gh pr merge 7", SUB, SUB),
    ("cd sub 2>|o; gh pr merge 7", SUB, SUB),
    ("cd sub >| o; gh pr merge 7", SUB, SUB),
    ("cd >|o sub; gh pr merge 7", SUB, SUB),
    ("cd sub >|o 2>|e; gh pr merge 7", SUB, SUB),
    ("cd sub &>|o; gh pr merge 7", NOWHERE, SUB),
    ("A[1]=x cd sub >|o; gh pr merge 7", SUB, SUB),
    ("bash -c 'cd sub >|o; gh pr merge 7'", SUB, SUB),
    ("cd &>|o sub; gh pr merge 7", NOWHERE, SUB),
    ("cd &>o sub; gh pr merge 7", SUB, SUB),
    ("cd &> o sub; gh pr merge 7", SUB, SUB),
    ("cd &>>o sub; gh pr merge 7", NOWHERE, SUB),
    ("cd &>>|o sub; gh pr merge 7", NOWHERE, SUB),
    ("cd &>o &>p sub; gh pr merge 7", SUB, SUB),
    ("cd &>o sub &>p; gh pr merge 7", SUB, SUB),
    ("cd -P &>o sub; gh pr merge 7", SUB, SUB),
    ("builtin cd &>o sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x cd &>o sub; gh pr merge 7", SUB, SUB),
    ("( cd &>o sub; gh pr merge 7 )", SUB, SUB),
    ("bash -c 'cd &>o sub; gh pr merge 7'", SUB, SUB),
    (">o cd sub; gh pr merge 7", SUB, SUB),
    ("> o cd sub; gh pr merge 7", SUB, SUB),
    (">|o cd sub; gh pr merge 7", SUB, SUB),
    (">| o cd sub; gh pr merge 7", SUB, SUB),
    ("2>o cd sub; gh pr merge 7", SUB, SUB),
    ("2> o cd sub; gh pr merge 7", SUB, SUB),
    ("&>o cd sub; gh pr merge 7", SUB, SUB),
    ("&> o cd sub; gh pr merge 7", SUB, SUB),
    (">>o cd sub; gh pr merge 7", SUB, SUB),
    ("<>o cd sub; gh pr merge 7", SUB, SUB),
    ("2>&1 cd sub; gh pr merge 7", SUB, SUB),
    ("<<<x cd sub; gh pr merge 7", SUB, SUB),
    (">/dev/null cd sub; gh pr merge 7", SUB, SUB),
    ("</dev/null cd sub; gh pr merge 7", SUB, SUB),
    (">| builtin cd sub; gh pr merge 7", SUB, SUB),
    (">|builtin cd sub; gh pr merge 7", SUB, SUB),
    (">o builtin cd sub; gh pr merge 7", SUB, SUB),
    ("builtin >o cd sub; gh pr merge 7", SUB, SUB),
    (">o 2>e cd sub; gh pr merge 7", SUB, SUB),
    (">o A=1 cd sub; gh pr merge 7", SUB, SUB),
    ("A=1 >o cd sub; gh pr merge 7", SUB, SUB),
    (">o cd -P sub; gh pr merge 7", SUB, SUB),
    (">o cd >p sub; gh pr merge 7", SUB, SUB),
    (">o cd sub && gh pr merge 7", SUB, SUB),
    ("( >o cd sub; gh pr merge 7 )", SUB, SUB),
    ("bash -c '>|o cd sub; gh pr merge 7'", SUB, SUB),
    ("bash -c '2>/dev/null cd sub; gh pr merge 7'", SUB, SUB),
    (">'o' cd sub; gh pr merge 7", SUB, SUB),
    ('>"o" cd sub; gh pr merge 7', SUB, SUB),
    ("> 'o' cd sub; gh pr merge 7", SUB, SUB),
    (">\\o cd sub; gh pr merge 7", SUB, SUB),
    (">o 'cd' sub; gh pr merge 7", SUB, SUB),
    ("'builtin' >o cd sub; gh pr merge 7", SUB, SUB),
    ("A='1' cd sub; gh pr merge 7", SUB, SUB),
    ("A=1 'cd' sub; gh pr merge 7", SUB, SUB),
    ("'builtin' cd sub; gh pr merge 7", SUB, SUB),
    (">&o cd sub; gh pr merge 7", SUB, SUB),
    (">& o cd sub; gh pr merge 7", SUB, SUB),
    ("1>&o cd sub; gh pr merge 7", SUB, SUB),
    (">&/dev/null cd sub; gh pr merge 7", SUB, SUB),
    ("1>&/dev/null cd sub; gh pr merge 7", SUB, SUB),
    ("2>&- cd sub; gh pr merge 7", SUB, SUB),
    ("<&- cd sub; gh pr merge 7", SUB, SUB),
    ("3<&1 cd sub; gh pr merge 7", SUB, SUB),
    ("2>>&o cd sub; gh pr merge 7", NOWHERE, SUB),
    (">p cd sub >&o; gh pr merge 7", SUB, SUB),
    (">&1- cd sub; gh pr merge 7", SUB, SUB),
    (">& 1- cd sub; gh pr merge 7", SUB, SUB),
    ("1>&2- cd sub; gh pr merge 7", SUB, SUB),
    (">p cd sub >&1-; gh pr merge 7", SUB, SUB),
]
A_CD_THE_READING_DOES_NOT_FOLLOW = [
    ("2>&o cd sub; gh pr merge 7", HERE, SUB),
    ("2>& o cd sub; gh pr merge 7", HERE, SUB),
    ("0>&o cd sub; gh pr merge 7", HERE, SUB),
    ("3>&o cd sub; gh pr merge 7", HERE, SUB),
    ("2>&/dev/null cd sub; gh pr merge 7", HERE, SUB),
    ("0>&/dev/null cd sub; gh pr merge 7", HERE, SUB),
    ("3>& /dev/null cd sub; gh pr merge 7", HERE, SUB),
    ("<&/dev/null cd sub; gh pr merge 7", HERE, NOWHERE),
    ("0<&/dev/null cd sub; gh pr merge 7", HERE, NOWHERE),
    ("2<& /dev/null cd sub; gh pr merge 7", HERE, NOWHERE),
    ("01>&o cd sub; gh pr merge 7", SUB, HERE),
    (">p cd sub 2>&o; gh pr merge 7", HERE, SUB),
    (">p cd sub 2>&/dev/null; gh pr merge 7", HERE, SUB),
    (">p cd sub <&/dev/null; gh pr merge 7", HERE, NOWHERE),
    (">p cd 2>&o sub; gh pr merge 7", HERE, SUB),
    ("bash -c '2>&o cd sub; gh pr merge 7'", HERE, HERE),
    (">&9- cd sub; gh pr merge 7", HERE, SUB),
    (">& 9- cd sub; gh pr merge 7", HERE, SUB),
    ("1>&9- cd sub; gh pr merge 7", HERE, SUB),
    ("2>&9- cd sub; gh pr merge 7", HERE, SUB),
    ("<&9- cd sub; gh pr merge 7", HERE, NOWHERE),
    (">&o- cd sub; gh pr merge 7", HERE, SUB),
    (">&1-- cd sub; gh pr merge 7", HERE, SUB),
    (">&-x cd sub; gh pr merge 7", HERE, SUB),
    (">& -x cd sub; gh pr merge 7", HERE, SUB),
    (">p cd sub >&9-; gh pr merge 7", HERE, SUB),
    (">p cd >&9- sub; gh pr merge 7", HERE, SUB),
    ("bash -c '>&9- cd sub; gh pr merge 7'", HERE, HERE),
    ("'A=1' cd sub; gh pr merge 7", HERE, HERE),
    ('"A=1" cd sub; gh pr merge 7', HERE, HERE),
    ("A'=1' cd sub; gh pr merge 7", HERE, HERE),
    ("A\\=1 cd sub; gh pr merge 7", HERE, HERE),
    ("B=2 'A=1' cd sub; gh pr merge 7", HERE, HERE),
    ("'A=1' builtin cd sub; gh pr merge 7", HERE, HERE),
    ("'time' cd sub; gh pr merge 7", HERE, HERE),
    ("\\time cd sub; gh pr merge 7", HERE, HERE),
    ('"time" A=1 cd sub; gh pr merge 7', HERE, HERE),
    ("'!' cd sub; gh pr merge 7", HERE, HERE),
    ("'>o' cd sub; gh pr merge 7", HERE, HERE),
    ('">o" cd sub; gh pr merge 7', HERE, HERE),
    ("\\>o cd sub; gh pr merge 7", HERE, HERE),
    ("$'>o' cd sub; gh pr merge 7", HERE, HERE),
    ("'>'o cd sub; gh pr merge 7", HERE, HERE),
    ("2'>'o cd sub; gh pr merge 7", HERE, HERE),
    ("'>' o cd sub; gh pr merge 7", HERE, HERE),
    ("'2>/dev/null' cd sub; gh pr merge 7", HERE, HERE),
    ("2\\>/dev/null cd sub; gh pr merge 7", HERE, HERE),
    ("'<<<x' cd sub; gh pr merge 7", HERE, HERE),
    (">o 'A=1' cd sub; gh pr merge 7", HERE, HERE),
    ("'A=1' >o cd sub; gh pr merge 7", HERE, HERE),
    ("'time' >o cd sub; gh pr merge 7", HERE, HERE),
    (">o cd '>p' sub; gh pr merge 7", HERE, HERE),
    (">o cd sub '>p'; gh pr merge 7", SUB, HERE),
    ("bash -c \"'>o' cd sub; gh pr merge 7\"", HERE, HERE),
    ("bash -c '\">o\" cd sub; gh pr merge 7'", HERE, HERE),
    ("<missing cd sub; gh pr merge 7", HERE, HERE),
    ("<missing cd sub && gh pr merge 7", NOWHERE, NOWHERE),
    (">nodir/o cd sub; gh pr merge 7", HERE, HERE),
    (">&9 cd sub; gh pr merge 7", HERE, HERE),
    (">| cd sub; gh pr merge 7", HERE, HERE),
    ("> cd sub; gh pr merge 7", HERE, HERE),
    (">o cd sub | cat; gh pr merge 7", HERE, HERE),
    (">o ! cd sub; gh pr merge 7", HERE, NOWHERE),
    (">o time cd sub; gh pr merge 7", HERE, SUB),
    ("2>/dev/null time builtin cd sub; gh pr merge 7", HERE, SUB),
    (">. cd sub; gh pr merge 7", HERE, HERE),
    (">sub cd sub; gh pr merge 7", HERE, HERE),
    (">sub cd ./sub; gh pr merge 7", HERE, HERE),
    (">o >sub cd sub/; gh pr merge 7", HERE, HERE),
    (">/dev/nope cd sub; gh pr merge 7", HERE, HERE),
    (">o A[1]=x cd sub; gh pr merge 7", SUB, SUB),
    (">o noglob cd sub; gh pr merge 7", HERE, SUB),
    ("nocorrect <>o cd sub; gh pr merge 7", HERE, SUB),
    (">o cd sub <missing; gh pr merge 7", HERE, HERE),
    (">o cd <missing sub; gh pr merge 7", HERE, HERE),
    (">o cd sub >sub; gh pr merge 7", HERE, HERE),
    (">o cd sub extra; gh pr merge 7", SUB, HERE),
    ("builtin >o A=1 cd sub; gh pr merge 7", HERE, HERE),
    (">o builtin A=1 cd sub; gh pr merge 7", HERE, HERE),
    ("! time >o cd sub; gh pr merge 7", HERE, SUB),
    ("A=1 time >o cd sub; gh pr merge 7", HERE, NOWHERE),
    ("time time >o cd sub; gh pr merge 7", HERE, HERE),
    ("cd sub >|o | cat; gh pr merge 7", HERE, HERE),
    ("echo x >| cd sub; gh pr merge 7", HERE, HERE),
    ("10>o cd sub; gh pr merge 7", SUB, HERE),
    ("10>>o cd sub; gh pr merge 7", SUB, HERE),
    ("10> o cd sub; gh pr merge 7", SUB, HERE),
    ("10</dev/null cd sub; gh pr merge 7", SUB, HERE),
    ("10>&1 cd sub; gh pr merge 7", SUB, HERE),
    ("10>&- cd sub; gh pr merge 7", SUB, HERE),
    ("10<<<x cd sub; gh pr merge 7", SUB, HERE),
    ("01>o cd sub; gh pr merge 7", SUB, HERE),
    ("100>/dev/null cd sub; gh pr merge 7", SUB, HERE),
    ("A=1 10>o cd sub; gh pr merge 7", SUB, HERE),
    (">p 10>o cd sub; gh pr merge 7", SUB, HERE),
    (">p cd sub 10>o; gh pr merge 7", SUB, HERE),
    (">p cd 10>o sub; gh pr merge 7", SUB, HERE),
    ("A[1]=x cd sub 10>o; gh pr merge 7", SUB, HERE),
    ("bash -c '10>o cd sub; gh pr merge 7'", SUB, SUB),
    ("A[;]=x cd sub; gh pr merge 7", SUB, NOWHERE),
    ("A[1;2]+=x cd sub >|o; gh pr merge 7", SUB, NOWHERE),
    ("A[1]=x noglob cd sub; gh pr merge 7", HERE, SUB),
    ("A[1]=x nocorrect cd sub; gh pr merge 7", HERE, SUB),
    ("A[1]=x command cd sub; gh pr merge 7", SUB, HERE),
    ("A[1]=x eval cd sub; gh pr merge 7", SUB, SUB),
    ("A[1]=x 2>/dev/null cd sub; gh pr merge 7", SUB, SUB),
    ("noglob A[1]=x cd sub; gh pr merge 7", HERE, HERE),
    ("nocorrect A[1]=x cd sub; gh pr merge 7", HERE, SUB),
    ("A[1]=x builtin builtin cd sub; gh pr merge 7", SUB, SUB),
    ("builtin A[1]=x cd sub; gh pr merge 7", HERE, NOWHERE),
    ("command A[1]=x cd sub; gh pr merge 7", HERE, NOWHERE),
    ("noglob A[1]=x B=2 cd sub; gh pr merge 7", HERE, HERE),
    ("B=2 noglob A[1]=x cd sub; gh pr merge 7", HERE, HERE),
    ("A[1]=x time cd sub; gh pr merge 7", HERE, NOWHERE),
    ("A[1]=x ! cd sub; gh pr merge 7", HERE, NOWHERE),
    ("A[1]=x if cd sub; gh pr merge 7", HERE, NOWHERE),
    ("if true; { true } cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if true; { true } builtin cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if true; { true } A[1]=x cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if true; { true } A=1 cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if true; { true } noglob A=1 cd sub; gh pr merge 7", NOWHERE, HERE),
    ("if true; { true } noglob A[1]=x cd sub; gh pr merge 7", NOWHERE, HERE),
    ("if true; { true } command cd sub; gh pr merge 7", NOWHERE, HERE),
    ("() { true } cd sub; gh pr merge 7", NOWHERE, HERE),
    ("until true; { true } cd sub; gh pr merge 7", NOWHERE, HERE),
    ("while true; { break } cd sub; gh pr merge 7", NOWHERE, HERE),
    ("repeat 1 { true } cd sub; gh pr merge 7", HERE, NOWHERE),
    ("for i in 1; { true } cd sub; gh pr merge 7", NOWHERE, NOWHERE),
    ("{ true } cd sub; gh pr merge 7", NOWHERE, NOWHERE),
    ("f() { true } cd sub; gh pr merge 7", NOWHERE, NOWHERE),
    ("if true; then true; fi cd sub; gh pr merge 7", NOWHERE, NOWHERE),
    ("for i in 1; do true; done cd sub; gh pr merge 7", NOWHERE, NOWHERE),
    ("case x in x) true;; esac cd sub; gh pr merge 7", NOWHERE, NOWHERE),
    ("if if true; then true; fi cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if for i in 1; do { true } done cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if case x in x) { true } esac cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if if true; then { true } fi cd sub; gh pr merge 7", NOWHERE, SUB),
    ("if for i in 1; do case y in y) true;; esac done builtin cd sub; gh pr merge 7", NOWHERE, SUB),
]
A_CD_IN_FRONT_OF_A_MERGE = A_CD_BOTH_SHELLS_MOVE_FOR + A_CD_THE_READING_DOES_NOT_FOLLOW
misplaced, misclaimed, placed_somewhere = [], [], 0
for line, in_bash, in_zsh in A_CD_IN_FRONT_OF_A_MERGE:
    folder, named = placed(line)
    for name, (path, as_measured) in sorted(SHELLS.items()):
        claimed = {"bash": in_bash, "zsh": in_zsh}[name]
        where = (ran(name, line, "where") or [NOWHERE])[0]
        if as_measured and where != claimed:
            misclaimed.append("%s runs the merge of [%s] in %s, not %s" % (name, line, where, claimed))
        if where is NOWHERE:
            continue
        placed_somewhere += 1
        if folder != READ_IN[where] and not named:
            misplaced.append("%s runs the merge of [%s] in %s and the reader places it in %r, with no change of folder named"
                             % (name, line, where, folder))
row(not misplaced, "wherever bash or zsh runs a merge behind a cd, in %d lines, the reader places it in the folder it "
    "ran in or names a change of folder it does not follow" % len(A_CD_IN_FRONT_OF_A_MERGE),
    "%d misplaced, the first: %s" % (len(misplaced), "; ".join(misplaced[:4])))
row_of_the_measured_shells(not misclaimed, "each of those merges runs in the folder its row says, on the versions the rows were measured on",
                           "%d differ, the first: %s" % (len(misclaimed), "; ".join(misclaimed[:4])))
row(placed_somewhere >= len(SHELLS) * 10, "control: the shells on this machine ran the merge behind a cd in several lines",
    "only %d runs across %d shells, so the rows above compared the reader with nothing" % (placed_somewhere, len(SHELLS)))
answer("the reader places each of those merges in a folder its row says a measured shell ran it in, or names a change of "
       "folder it does not follow, whatever the shells of this machine run",
       [line for line, in_bash, in_zsh in A_CD_IN_FRONT_OF_A_MERGE for where in (in_bash, in_zsh)
        if where is not NOWHERE and placed(line) not in ((READ_IN[where], False), (READ_IN[where], True), ("", True))], [])
answer("a cd in these forms moves the commands after it only where no shell stays, in %d lines of %d"
       % (len(A_CD_BOTH_SHELLS_MOVE_FOR), len(A_CD_IN_FRONT_OF_A_MERGE)),
       [line for line, _, _ in A_CD_IN_FRONT_OF_A_MERGE if placed(line)[0] == "sub"],
       [line for line, _, _ in A_CD_BOTH_SHELLS_MOVE_FOR])
TAILS = ["", ">|o", "2>|o", ">| o", ">o", "2>/dev/null", "&>o", "&>|o", ">&|o", ">>|o", "| cat", "&", "|| true", "&& true",
         ">|o 2>|e", ">|o | cat"]
FRONTS_OF_A_CD = [""] + [front for front in FRONTS if front != "noglob"]
A_DRESSED_CD = [("%s cd sub %s; gh pr merge 7" % (front, tail)).strip() for front in FRONTS_OF_A_CD for tail in TAILS]
A_DRESSED_CD += [("%s cd %s sub; gh pr merge 7" % (front, tail)).strip() for front in FRONTS_OF_A_CD
                 for tail in (">|o", "2>|o", ">| o", ">o", "&>o", "&>|o", ">>|o", ">|o 2>|e")]
A_REDIRECTION_IN_FRONT = [">o", "> o", ">|o", "2>/dev/null", "&>o", "2>&1", "<<<x", "</dev/null", "<missing", ">nodir/o", ">&9", ">."]
A_DRESSED_CD += sorted(set("%s %s cd sub; gh pr merge 7" % pair for a in A_REDIRECTION_IN_FRONT
                           for b in FRONTS_OF_A_CD[1:] + A_REDIRECTION_IN_FRONT for pair in ((a, b), (b, a))))
A_DRESSED_CD += ["%s cd %s; gh pr merge 7" % (front, rest) for front in A_REDIRECTION_IN_FRONT
                 for rest in ("sub <missing", "<missing sub", "sub >sub", "sub >nodir/p", "sub 2>&9", "sub extra", "-P sub >p",
                              "sub </dev/null", "sub 2>&1 >p")]
TWO_WORDS_A_CD_STAYS_IN_THE_SHELL_BEHIND = ("builtin", "B=2", "time", "!")
A_DRESSED_CD += sorted(set("%s cd sub; gh pr merge 7" % " ".join(three) for redirection in (">o", "2>/dev/null")
                           for x in TWO_WORDS_A_CD_STAYS_IN_THE_SHELL_BEHIND for y in TWO_WORDS_A_CD_STAYS_IN_THE_SHELL_BEHIND
                           for three in ((redirection, x, y), (x, redirection, y), (x, y, redirection))))
misplaced, placed_somewhere = [], 0
for line in A_DRESSED_CD:
    folder, named = placed(line)
    for name in sorted(SHELLS):
        where = (ran(name, line, "where") or [NOWHERE])[0]
        if where is NOWHERE:
            continue
        placed_somewhere += 1
        if folder != READ_IN[where] and not named:
            misplaced.append("%s runs the merge of [%s] in %s and the reader places it in %r, with no change of folder named"
                             % (name, line, where, folder))
row(not misplaced, "wherever bash or zsh runs a merge behind a cd with one of these forms in front of it and one behind, or "
    "with a redirection and one of them in front of it in either order, in "
    "%d lines, the reader places it in the folder it ran in or names a change of folder it does not follow" % len(A_DRESSED_CD),
    "%d misplaced, the first: %s" % (len(misplaced), "; ".join(misplaced[:4])))
row(placed_somewhere >= len(SHELLS) * 100, "control: the shells on this machine ran the merge behind such a cd in many lines",
    "only %d runs across %d shells, so the row above compared the reader with little" % (placed_somewhere, len(SHELLS)))
EACH_OPERATOR_IN_FRONT = ("&>", "&>>", ">>&", ">&", ">>", "<>", "<<<", "<<", "<<-", "<&", "<", ">")
A_CD_BEHIND_EACH_REDIRECTION = ["%s%s%s cd sub; gh pr merge 7" % (descriptor, operator, target)
                                for operator in EACH_OPERATOR_IN_FRONT
                                for descriptor in (("",) if operator.startswith("&") else ("", "0", "1", "2", "3", "10"))
                                for target in ("o", "/dev/null", "1", "-", "9-", "1-", "o-", "-x")]
misplaced, placed_somewhere, followed = [], 0, 0
for line in A_CD_BEHIND_EACH_REDIRECTION:
    folder, named = placed(line)
    followed += folder == "sub"
    for name in sorted(SHELLS):
        where = (ran(name, line, "where") or [NOWHERE])[0]
        if where is NOWHERE:
            continue
        placed_somewhere += 1
        if folder != READ_IN[where] and not named:
            misplaced.append("%s runs the merge of [%s] in %s and the reader places it in %r, with no change of folder named"
                             % (name, line, where, folder))
row(not misplaced, "wherever bash or zsh runs a merge behind a cd with a redirection in front of it, for each operator with no "
    "descriptor and, but for the two that open on an ampersand, with 0, 1, 2, 3 and 10, to a name, to /dev/null, to a "
    "descriptor, to a dash, to a descriptor or a name with a dash behind it and to a name behind a dash, in %d lines, the reader "
    "places it in the folder it ran in or names a change of folder it does not follow" % len(A_CD_BEHIND_EACH_REDIRECTION),
    "%d misplaced, the first: %s" % (len(misplaced), "; ".join(misplaced[:4])))
row(placed_somewhere >= len(SHELLS) * 100 and followed >= 50,
    "control: the shells ran the merge behind many of those redirections, and the reader follows the cd behind many",
    "%d runs across %d shells and %d lines followed, so the row above compared little" % (placed_somewhere, len(SHELLS), followed))
A_CHANGE_OF_FOLDER_BEHIND_SUCH_A_SETTING = ("cd sub", "builtin cd sub", "pushd sub", "{ cd sub }")
answer("a change of folder behind a setting that holds a separator, behind a redirection that ends on a bar, is named as one "
       "the reading does not follow, as it is behind a redirection with no bar: the reader's own answer, in %d lines"
       % ((1 + len(A_REDIRECTION_THAT_ENDS_ON_A_BAR)) * 2 * len(A_CHANGE_OF_FOLDER_BEHIND_SUCH_A_SETTING)),
       [(front, held, move) for held in ("A[;]=x", "A[1;2]+=x") for move in A_CHANGE_OF_FOLDER_BEHIND_SUCH_A_SETTING
        for front in (">o",) + A_REDIRECTION_THAT_ENDS_ON_A_BAR
        if placed("%s %s %s; gh pr merge 7" % (front, held, move)) != ("", True)], [])
A_CD_NO_MEASURED_SHELL_RUNS = ("A[1 + 1]=x cd sub &>|o", "A[1 + 1]=x cd sub >&|o", "A[1 + 1]=x cd sub >>|o",
                               "A[1 + 1]=x cd &>|o sub", "A[1 + 1]=x cd >>|o sub")
answer("a cd behind a setting only bash reads, with a redirection only zsh reads behind it or in front of its folder, is "
       "followed as it is with either alone: the reader's own answer, in %d lines of those that dress a cd, which no "
       "measured shell runs" % len(A_CD_NO_MEASURED_SHELL_RUNS),
       [placed(line + "; gh pr merge 7") for line in A_CD_NO_MEASURED_SHELL_RUNS
        if line + "; gh pr merge 7" in A_DRESSED_CD], [("sub", False)] * len(A_CD_NO_MEASURED_SHELL_RUNS))
answer("of the lines that dress a cd, the reader places the merge where the line started with no change of folder named only "
       "behind a cd that a pipe or an ampersand ends, and of those with each redirection in front only behind a heredoc "
       "named cd, whatever the shells of this machine run",
       [line for line in A_DRESSED_CD + A_CD_BEHIND_EACH_REDIRECTION if placed(line) in (("", False), (None, False))
        and not (" | cat; " in line or " &; " in line or "<<- cd sub; " in line)], [])


def push_folder(line):
    return [rec[0] for rec in records(sw, line)[0] if rec[7].startswith("git\x1dpush")]


def eval_reason(line):
    return [rec[8].partition("\x1d")[2] for rec in records(sw, line)[0] if rec[8].startswith("eval\x1d")]


answer("a push behind a cd with a redirection of both streams in front of its folder is read in that folder, and "
       "behind such a cd with no folder at home",
       [push_folder(line) for line in ("cd &>o sub && git push", "cd &> o sub && git push", "cd &>>o sub && git push",
                                       "cd &>|o sub && git push", "cd &>o && git push")],
       [["sub"]] * 4 + [[os.path.expanduser("~")]])
answer("an eval of a cd with a redirection of both streams in front of its folder is marked as changing folder "
       "in the shell around it, like an eval of any other cd",
       (eval_reason("eval 'cd &>o sub' && git push"), eval_reason("eval 'cd sub' && git push")),
       ([sw.WHY_EVAL_CD], [sw.WHY_EVAL_CD]))
A_PUSH_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT = (
    ">o cd sub && git push", "> o cd sub && git push", ">|o cd sub && git push", ">| o cd sub && git push",
    "2>o cd sub && git push", "&>o cd sub && git push", ">>o cd sub; git push", "2>&1 cd sub; git push",
    "<<<x cd sub; git push", ">/dev/null cd sub; git push", "</dev/null cd sub; git push", ">| builtin cd sub; git push",
    ">|builtin cd sub; git push",
    ">o 2>e builtin cd sub; git push", "A=1 >o cd sub; git push", "builtin >o cd sub; git push",
    "bash -c '2>/dev/null cd sub; git push'")
answer("a push behind a cd with redirections in front of it is read in the folder the cd names, and behind such a cd "
       "with no folder at home",
       [push_folder(line) for line in A_PUSH_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT + (">o cd; git push",)],
       [["sub"]] * len(A_PUSH_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT) + [[os.path.expanduser("~")]])
A_CD_NOT_FOLLOWED_PAST_WHAT_IS_IN_FRONT_OF_IT = (
    ">| cd sub; git push", "> cd sub; git push", "echo x >| cd sub; git push", "<i cd sub; git push", "< i cd sub; git push",
    "<missing cd sub && git push", ">nodir/o cd sub; git push", ">/srv/o cd sub; git push",
    ">$F cd sub; git push", ">~/o cd sub; git push", ">&9 cd sub; git push", "2>&7 cd sub; git push",
    "> >(cat) cd sub; git push", "< <(true) cd sub; git push", ">o cd sub | cat; git push", ">o ! cd sub; git push",
    ">o time cd sub; git push", ">. cd sub; git push", ">.. cd sub; git push", ">sub cd sub; git push",
    ">sub cd ./sub; git push", ">/dev/tty cd sub; git push", ">/dev/nope cd sub; git push", "</dev/stdin cd sub; git push",
    ">1 cd sub; git push", ">'o p' cd sub; git push", ">*.txt cd sub; git push", ">o noglob cd sub; git push",
    "nocorrect <>o cd sub; git push", ">o cd sub <missing; git push", ">o cd <missing sub; git push",
    ">o cd sub >sub; git push", ">o cd sub extra; git push", ">o cd sub >nodir/p; git push")
A_CD_BEHIND_A_DESCRIPTOR_JOINED_TO_A_FILE = (
    "2>&o cd sub; git push", "2>& o cd sub; git push", "2>&/dev/null cd sub; git push", "0>&o cd sub; git push",
    "3>&o cd sub; git push", "3>& /dev/null cd sub; git push", "<&/dev/null cd sub; git push", "2<&/dev/null cd sub; git push",
    "<&o cd sub; git push", "01>&o cd sub; git push", ">p cd sub 2>&o; git push", ">p cd 2>&o sub; git push",
    ">p cd sub <&/dev/null; git push", "bash -c '2>&o cd sub; git push'")
answer("a cd behind a redirection that joins a descriptor other than the standard output to a file, which bash refuses, "
       "or that reads from a file as if it were a descriptor, is not followed",
       [push_folder(line) for line in A_CD_BEHIND_A_DESCRIPTOR_JOINED_TO_A_FILE],
       [[""]] * len(A_CD_BEHIND_A_DESCRIPTOR_JOINED_TO_A_FILE))
answer("a cd behind a redirection that sends the standard output and the errors to a file, or joins or closes a "
       "standard descriptor, is followed",
       [push_folder(line) for line in (">&o cd sub && git push", "1>&o cd sub && git push", ">&/dev/null cd sub; git push",
                                       "1>& /dev/null cd sub; git push", "2>&1 cd sub; git push", "2>&- cd sub; git push",
                                       "<&- cd sub; git push", ">p cd sub >&o; git push")],
       [["sub"]] * 8)
A_CD_BEHIND_A_DASH_BASH_MOVES_OR_CLOSES_A_DESCRIPTOR_AT = (
    ">&9- cd sub; git push", ">& 9- cd sub; git push", "1>&9- cd sub; git push", ">&12- cd sub; git push",
    ">&o- cd sub; git push", ">&1-- cd sub; git push", ">&-x cd sub; git push", ">& -x cd sub; git push", ">&-1 cd sub; git push",
    "1>&-o cd sub; git push", ">p cd sub >&9-; git push", ">p cd >&9- sub; git push", "bash -c '>&9- cd sub; git push'")
answer("a cd behind a redirection whose target ends on a dash, at which bash moves a descriptor and refuses one that is not "
       "open, or opens on a dash, at which bash closes the output and takes the rest for the command, is not followed",
       [push_folder(line) for line in A_CD_BEHIND_A_DASH_BASH_MOVES_OR_CLOSES_A_DESCRIPTOR_AT],
       [[""]] * len(A_CD_BEHIND_A_DASH_BASH_MOVES_OR_CLOSES_A_DESCRIPTOR_AT))
answer("a cd behind a redirection that moves a standard descriptor, or closes one, is followed",
       [push_folder(line) for line in (">&1- cd sub; git push", ">& 1- cd sub; git push", "1>&2- cd sub && git push",
                                       ">&0- cd sub; git push", ">p cd sub >&1-; git push", ">&- cd sub; git push")],
       [["sub"]] * 6)
A_PUSH_BASH_RUNS_WHERE_THE_LINE_STARTED = (">&9- cd sub; git push", ">& 9- cd sub; git push", "1>&9- cd sub; git push",
                                           ">&o- cd sub; git push", ">&-x cd sub; git push", ">p cd sub >&9-; git push")
A_PUSH_BASH_RUNS_IN_SUB = (">&1- cd sub; git push", "1>&2- cd sub; git push")
misplaced, pushed_in = [], []
for line in A_PUSH_BASH_RUNS_WHERE_THE_LINE_STARTED + A_PUSH_BASH_RUNS_IN_SUB:
    where = (ran("bash", line, "where-a-push") or [NOWHERE])[0] if "bash" in SHELLS else NOWHERE
    pushed_in.append(where)
    if where is not NOWHERE and push_folder(line) != [READ_IN[where]]:
        misplaced.append("bash runs the push of [%s] in %s and the reader places it in %r" % (line, where, push_folder(line)))
row(not misplaced, "the reader places a push behind a cd with a redirection that moves a descriptor, or opens on a dash, in the "
    "folder bash runs it in, in %d lines" % len(pushed_in), "; ".join(misplaced))
row_of_the_measured_shells(pushed_in == [HERE] * len(A_PUSH_BASH_RUNS_WHERE_THE_LINE_STARTED) + [SUB] * len(A_PUSH_BASH_RUNS_IN_SUB),
                           "bash runs each of those pushes where the line started when the descriptor it moves is not open or the "
                           "target opens on a dash, and in sub when it moves a standard one", "it ran them in %r" % (pushed_in,),
                           ran_only=("bash",))
answer("a row that says what one shell ran is compared only where that shell is the version the row was measured on, "
       "and a row that names no shell wherever any shell is",
       [a_row_is_compared(the_shells_it_ran, as_measured) for the_shells_it_ran, as_measured in
        ((("bash",), ["zsh"]), (("bash",), ["bash", "zsh"]), (("bash",), ["bash"]), (("bash", "zsh"), ["bash"]),
         (("bash",), []), ((), ["zsh"]), ((), []))],
       [False, True, True, False, False, True, False])
A_CD_MAIN_DOES_NOT_FOLLOW_WITH_A_DESCRIPTOR_OF_MORE_THAN_ONE_DIGIT = (
    "10>o cd sub; git push", "10>>o cd sub; git push", "10>|o cd sub; git push", "10> o cd sub; git push",
    "10>/dev/null cd sub; git push", "10</dev/null cd sub; git push", "10<>o cd sub; git push", "10>&1 cd sub; git push",
    "10<&0 cd sub; git push", "10>&- cd sub; git push", "10<<<x cd sub; git push", "12>o cd sub; git push",
    "100>o cd sub; git push", "00>o cd sub; git push", "01>o cd sub; git push", "A=1 10>o cd sub; git push",
    "10>o A=1 cd sub; git push", ">p 10>o cd sub; git push", "10>o >p cd sub; git push", "builtin 10>o cd sub; git push",
    ">p cd sub 10>o; git push", ">p cd 10>o sub; git push", "A[1]=x cd sub 10>o; git push", "A[1]=x 10>o cd sub; git push",
    "bash -c '10>o cd sub; git push'")
answer("a cd with a redirection whose descriptor is longer than one digit is not followed where main follows none: with "
       "that redirection in front of the cd, or anywhere in it behind another redirection or a subscripted setting in front",
       [(line, push_folder(line)) for line in A_CD_MAIN_DOES_NOT_FOLLOW_WITH_A_DESCRIPTOR_OF_MORE_THAN_ONE_DIGIT
        if push_folder(line) != [""]], [])
A_CD_MAIN_FOLLOWS_WITH_A_DESCRIPTOR_OF_MORE_THAN_ONE_DIGIT = (
    "cd sub 10>o; git push", "cd sub 10>>o; git push", "cd sub 10> o; git push", "cd sub 10>/dev/null; git push",
    "cd sub 10</dev/null; git push", "cd sub 10>&1; git push", "cd sub 10>&-; git push", "cd sub 10<<<x; git push",
    "cd sub 01>o; git push", "cd sub 2>e 10>o; git push", "cd sub 10>o && git push", "cd 10>o sub; git push",
    "cd 10> o sub; git push", "cd 10</dev/null sub; git push", "cd -P 10>o sub; git push", "cd 2>e 10>o sub; git push",
    "bash -c 'cd sub 10>o; git push'")
answer("a cd with such a redirection behind it or in front of its folder, and nothing in front of the cd, is followed as "
       "on main, where bash moves and zsh stays",
       [push_folder(line) for line in A_CD_MAIN_FOLLOWS_WITH_A_DESCRIPTOR_OF_MORE_THAN_ONE_DIGIT],
       [["sub"]] * len(A_CD_MAIN_FOLLOWS_WITH_A_DESCRIPTOR_OF_MORE_THAN_ONE_DIGIT))
answer("a cd with a redirection whose descriptor is one digit, and one with digits that are no descriptor, is followed",
       [push_folder(line) for line in ("9>o cd sub; git push", "3>/dev/null cd sub; git push", "cd sub 9>o; git push",
                                       "cd 9>o sub; git push", ">p cd sub 9>o; git push", "cd sub 2>/dev/null; git push",
                                       "cd sub10>o; git push", "cd sub/10>o; git push", "cd 10; git push",
                                       "cd '10>o'; git push", "cd 10\\>o; git push")],
       [["sub"]] * 6 + [["sub10"], ["sub/10"], ["10"], ["10>o"], ["10>o"]])
A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS = ("cd sub 10>o", "cd 10>o sub", "cd -P 10>o sub", "cd sub 10>/dev/null",
                                              "cd sub 10>&1", "cd 10> o sub", "builtin cd sub 10>o", "A=1 cd sub 10>o")
A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_NAMES = ("10>o cd sub", "10>/dev/null cd sub", "A=1 10>o cd sub", "10>o cd sub 10>o",
                                            "10>o cd 10>o sub", ">p cd sub 10>o", ">p cd 10>o sub", "A[1]=x cd sub 10>o")
AS_MAIN_GIVES = ["sub"] * len(A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS) + [None] * len(A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_NAMES)
answer("cd_target gives the folder bash enters for a cd with a descriptor longer than one digit behind its folder or in "
       "front of it, as on main, and none with one in front of the cd or with anything main does not pass over in front "
       "of the cd, as on main; a reader loaded to name builtin gives none behind that word, as on main",
       [reader.cd_target(text) for reader in (sw, names_kept)
        for text in A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS + A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_NAMES],
       AS_MAIN_GIVES + [None if text.startswith("builtin ") else folder for text, folder in zip(
           A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS + A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_NAMES, AS_MAIN_GIVES)])
answer("the reading follows each of those as cd_target answers: a merge and a push behind one cd_target gives a folder "
       "for are placed in it with no change of folder named, and behind one it gives none for in the session's folder "
       "with the change named",
       [(placed(text + "; gh pr merge 7"), push_folder(text + "; git push"))
        for text in A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS + A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_NAMES],
       [(("sub", False), ["sub"])] * len(A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS)
       + [(("", True), [""])] * len(A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_NAMES))
answer("the crude cut follows the ones cd_target gives a folder for",
       [folder for text in A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS
        for folder, _ in sw.crude_commands(text + "; git push", "")],
       ["", "sub"] * len(A_CD_ONLY_BASH_MOVES_FOR_THAT_MAIN_FOLLOWS))
A_PUSH_ONLY_BASH_RUNS_IN_SUB =("10>o cd sub; git push", "10</dev/null cd sub; git push", "cd sub 10>o; git push",
                                "cd 10>o sub; git push", ">p cd sub 10>o; git push")
A_PUSH_MAIN_JUDGES_IN_SUB_WHERE_ZSH_STAYS = ("cd sub 10>o; git push", "cd 10>o sub; git push")
misplaced, pushed_in = [], {}
for name in sorted(SHELLS):
    pushed_in[name] = [(ran(name, line, "where-a-push") or [NOWHERE])[0] for line in A_PUSH_ONLY_BASH_RUNS_IN_SUB]
    misplaced += ["%s runs the push of [%s] where the line started and the reader places it in %r" % (name, line, push_folder(line))
                  for line, where in zip(A_PUSH_ONLY_BASH_RUNS_IN_SUB, pushed_in[name])
                  if where == HERE and push_folder(line) != [""] and line not in A_PUSH_MAIN_JUDGES_IN_SUB_WHERE_ZSH_STAYS]
row(not misplaced, "the reader follows no cd with a redirection whose descriptor is longer than one digit in front of it, or "
    "behind it with another redirection in front, where a shell on this machine runs the push behind it where the line "
    "started, in %d lines" % (len(A_PUSH_ONLY_BASH_RUNS_IN_SUB) - len(A_PUSH_MAIN_JUDGES_IN_SUB_WHERE_ZSH_STAYS)),
    "; ".join(misplaced))
row_of_the_measured_shells(pushed_in == {"bash": [SUB] * len(A_PUSH_ONLY_BASH_RUNS_IN_SUB), "zsh": [HERE] * len(A_PUSH_ONLY_BASH_RUNS_IN_SUB)},
                           "bash runs each of those pushes in sub and zsh runs each where the line started",
                           "they ran them in %r" % (pushed_in,), ran_only=("bash", "zsh"))
answer("a cd that is the file a redirection writes, or that stands behind a redirection that fails where its file, its "
       "folder or its descriptor is missing, is not followed",
       [push_folder(line) for line in A_CD_NOT_FOLLOWED_PAST_WHAT_IS_IN_FRONT_OF_IT],
       [[""]] * len(A_CD_NOT_FOLLOWED_PAST_WHAT_IS_IN_FRONT_OF_IT))
A_WORD_THAT_ONLY_LOOKS_LIKE_A_REDIRECTION_IN_FRONT_OF_A_CD = (
    "'>o' cd sub; git push", '">o" cd sub; git push', "\\>o cd sub; git push", "$'>o' cd sub; git push",
    "'>'o cd sub; git push", "2'>'o cd sub; git push", "'>' o cd sub; git push", "'2>/dev/null' cd sub; git push",
    "2\\>/dev/null cd sub; git push", "'<<<x' cd sub; git push", ">o 'A=1' cd sub; git push", "'A=1' >o cd sub; git push",
    "'time' >o cd sub; git push", ">o cd '>p' sub; git push", ">o cd sub '>p'; git push",
    "bash -c \"'>o' cd sub; git push\"", "bash -c '\">o\" cd sub; git push'")
answer("a word in front of a cd that only looks like a redirection, its operator quoted or escaped, is the name of the "
       "command, and the cd behind it moves nothing",
       [push_folder(line) for line in A_WORD_THAT_ONLY_LOOKS_LIKE_A_REDIRECTION_IN_FRONT_OF_A_CD],
       [[""]] * len(A_WORD_THAT_ONLY_LOOKS_LIKE_A_REDIRECTION_IN_FRONT_OF_A_CD))
answer("a redirection in front of a cd whose target alone is quoted or escaped is passed over",
       [push_folder(line) for line in (">'o' cd sub && git push", '>"o" cd sub && git push', "> 'o' cd sub; git push",
                                       ">\\o cd sub; git push", ">o 'cd' sub; git push")],
       [["sub"]] * 5)
answer("a quoted or escaped word behind a cd that only looks like a redirection is the folder the cd names",
       [push_folder(line) for line in ("cd '&>o' sub && git push", "cd '>o' sub && git push", "cd \\>o sub; git push",
                                       'cd "2>o" sub; git push')],
       [["&>o"], [">o"], [">o"], ["2>o"]])
answer("a cd behind a redirection that can fail is named as a change of folder the reading does not follow",
       [placed(line) for line in ("<i cd sub; gh pr merge 7", "<missing cd sub; gh pr merge 7", ">nodir/o cd sub; gh pr merge 7",
                                  ">&9 cd sub; gh pr merge 7")],
       [("", True)] * 4)
answer("an eval of a cd with a redirection in front of it is marked as changing folder in the shell around it",
       eval_reason("eval '>o cd sub' && git push"), [sw.WHY_EVAL_CD])
answer("a cd behind the word that closes a compound command moves no command after it, and is named as a change of "
       "folder the reading does not follow",
       placed("if true; { true } cd /usr && gh pr merge 7"), ("", True))
answer("control: a merge behind no cd is placed in the session's folder with no change of folder named",
       (placed("gh pr merge 7"), placed("A[1]=x gh pr merge 7"), placed(">|o gh pr merge 7")), (("", False),) * 3)
answer("a cd behind a subscripted setting moves the commands after it",
       [rec[0] for rec in records(sw, "A[1]=x cd /usr && gh pr merge 7")[0] if rec[7]], ["/usr"])
answer("a caller that keeps a word that adds as the command's name keeps a subscripted one too",
       (names_kept.split("A[1]=x gh pr merge 7"), reads(names_kept, "A[1]=x gh pr merge 7", MERGE)),
       (([], "A[1]=x gh pr merge 7"), False))


def texts_of_every_command(reader, line):
    return [text for _, text, _, _, _ in reader.every_command(line)]


def a_caller_of_every_command_reads(reader, line):
    found = []
    for text in texts_of_every_command(reader, line):
        passed = []
        found.append((reader.command_rest(text, passed)[0], [name for name, _ in passed]))
    return found


DROPS = "psql -c 'DROP TABLE t'"
A_COMMAND_BEHIND_WHAT_NAMES_IT = [
    ("A[1]=x " + DROPS, []),
    ("A[1]+=x " + DROPS, []),
    ("A[1]=x B=2 " + DROPS, []),
    ("B=2 A[1]=x C=3 " + DROPS, []),
    ("A[1]=x sudo -u me " + DROPS, ["sudo"]),
    ("A[1]=x B[2]=y env C=3 " + DROPS, ["env"]),
    ("if true; { true } " + DROPS, []),
    ("if true; { true } B=2 " + DROPS, []),
    ("if true; { true } sudo -u me " + DROPS, ["sudo"]),
    ("if true; { true } A[1]=x " + DROPS, []),
    ("if true; then A[1]=x " + DROPS + "; fi", []),
    ("( A[1]=x " + DROPS + " )", []),
]
unseen = [line for line, runners in A_COMMAND_BEHIND_WHAT_NAMES_IT
          if not any(rest.rstrip(" )") == DROPS and passed == runners
                     for rest, passed in a_caller_of_every_command_reads(sw, line))]
row(not unseen, "a caller of every_command reads the command behind a subscripted setting or a closing word from one of "
    "the texts it is handed, with the runners in front of it, in %d lines" % len(A_COMMAND_BEHIND_WHAT_NAMES_IT),
    "; ".join(unseen))
answer("the text every_command hands for the command behind starts at it, after the text as it is written",
       (texts_of_every_command(sw, "A[1]=x " + DROPS), texts_of_every_command(sw, "B=2 A[1]=x sudo -u me " + DROPS),
        texts_of_every_command(sw, "if true; { true } B=2 " + DROPS)[2:],
        texts_of_every_command(sw, "if true; then A[1]=x " + DROPS + "; fi")[1:3]),
       (["A[1]=x " + DROPS, DROPS], ["B=2 A[1]=x sudo -u me " + DROPS, "B=2 sudo -u me " + DROPS],
        ["} B=2 " + DROPS, "B=2 " + DROPS, " { true } B=2 " + DROPS],
        [" then A[1]=x " + DROPS, "then " + DROPS]))
answer("control: every_command hands a command behind none of these forms as it is written, and one behind a "
       "redirection that ends on a bar as it did",
       [texts_of_every_command(sw, line) for line in (DROPS, "B=2 " + DROPS, "echo 'A[1]=x' " + DROPS, ">|o " + DROPS)],
       [[DROPS], ["B=2 " + DROPS], ["echo 'A[1]=x' " + DROPS], [">", "o " + DROPS, ">|o " + DROPS]])
answer("a caller that keeps a word that adds as the command's name is handed a subscripted one as the name, once",
       texts_of_every_command(names_kept, "A[1]=x " + DROPS), ["A[1]=x " + DROPS])
answers_kept = load("shell_words_answers_kept")
ANSWERS_KEPT_BY_THEIR_ARGUMENTS = {}


def rest_kept_by_its_arguments(text, passed, *more, plain=answers_kept._command_rest):
    if (text,) + more not in ANSWERS_KEPT_BY_THEIR_ARGUMENTS:
        runners = []
        ANSWERS_KEPT_BY_THEIR_ARGUMENTS[(text,) + more] = (plain(text, runners, *more), runners)
    rest, runners = ANSWERS_KEPT_BY_THEIR_ARGUMENTS[(text,) + more]
    if passed is not None:
        passed.extend(runners)
    return rest


answers_kept._command_rest = rest_kept_by_its_arguments
answer("a caller that keeps _command_rest's answers by its arguments, as the screenshot gate does, is handed the command "
       "behind a subscripted setting and behind a closing word all the same",
       (texts_of_every_command(answers_kept, "A[1]=x " + DROPS), texts_of_every_command(answers_kept, "A[1]=x " + DROPS),
        texts_of_every_command(answers_kept, "B=2 A[1]=x sudo -u me " + DROPS),
        texts_of_every_command(answers_kept, "if true; { true } B=2 " + DROPS)[2:]),
       (["A[1]=x " + DROPS, DROPS], ["A[1]=x " + DROPS, DROPS], ["B=2 A[1]=x sudo -u me " + DROPS, "B=2 sudo -u me " + DROPS],
        ["} B=2 " + DROPS, "B=2 " + DROPS, " { true } B=2 " + DROPS]))
with sw._past_subscripted_settings_and_closers():
    PLAIN_ASKED_INSIDE_THE_FURTHER_READING = sw._command_rest("A[1]=x " + DROPS, None, True)
answer("_command_rest makes the reading its arguments ask for, whichever reading is being made around it",
       (PLAIN_ASKED_INSIDE_THE_FURTHER_READING, sw._command_rest("A[1]=x " + DROPS, None, True),
        sw._command_rest("A[1]=x " + DROPS, None, True, True, True), sw._command_rest("} " + DROPS, None, True, True, True)[0],
        names_kept._command_rest("A[1]=x " + DROPS, None, True, True, True)),
       (("A[1]=x " + DROPS, ""), ("A[1]=x " + DROPS, ""), (DROPS, "A[1]=x"), DROPS, ("A[1]=x " + DROPS, "")))
A_PIPE_INTO_A_SHELL_FROM_BEHIND_WHAT_NAMES_IT = [
    "A[1]=x echo 'git push --force origin x' | bash",
    "A[1]+=x B=2 echo 'gh pr merge 7' | sh",
    "if true; { true } echo 'gh pr merge 7' | bash",
    "A[1]=x echo 'gh pr merge 7' > f.sh; bash f.sh",
]
answer("what a command behind a subscripted setting or a closing word hands a shell is not told, and the reading says "
       "so of the whole line, as it does of a pipe from a program it does not know",
       [records(sw, line)[1] for line in A_PIPE_INTO_A_SHELL_FROM_BEHIND_WHAT_NAMES_IT + ["frob 'gh pr merge 7' | bash"]],
       [3] * (len(A_PIPE_INTO_A_SHELL_FROM_BEHIND_WHAT_NAMES_IT) + 1))
answer("control: what an echo typed plainly, or behind a plain setting, pipes into a shell is read as that shell's commands",
       [(records(sw, line)[1], reads(sw, line, MERGE)) for line in ("echo 'gh pr merge 7 --admin' | bash",
                                                                   "A=1 echo 'gh pr merge 7 --admin' | bash")],
       [(0, True)] * 2)
answer("a -c string opening on a redirection is the string",
       sw.wrapped("bash -c '2>/dev/null gh pr merge 7'"), ("bash -c", "2>/dev/null gh pr merge 7", ""))
answer("the word the reading took for the string before is still read, in a shell of its own, ahead of the string",
       sw.wrapped("bash -c '2>/dev/null true' 'gh pr merge 7'"),
       ("bash -c", "(\ngh pr merge 7\n)\n2>/dev/null true", ""))
STRING_THAT_COULD_TAKE_THE_WORD_AFTER_IT = [
    "bash -c '2>/dev/null true' 'gh pr merge 7'",
    "bash -c '>x ( {' 'gh pr merge 7'",
    "bash -c '>x if true; then' 'gh pr merge 7'",
    "bash -c '>x cat <<EOF' 'gh pr merge 7'",
    "bash -c '>x echo \\' 'gh pr merge 7'",
    "bash -c '>x echo \"' 'gh pr merge 7'",
    "parallel '>x done } esac ( true && { ( cd /usr ; fi' 'gh pr merge 7'",
    "find . -exec '>x' gh pr merge 7 \\;",
]
taken = [line for line in STRING_THAT_COULD_TAKE_THE_WORD_AFTER_IT
         if not reads(sw, line, MERGE) and not unreadable(sw, line)]
row(not taken, "the word read as the string before is read whatever the string in front of it holds, in %d lines"
    % len(STRING_THAT_COULD_TAKE_THE_WORD_AFTER_IT), "; ".join(taken))
answer("the string and the word read as the string before are each read alone, the word of before first",
       getattr(sw.wrapped("bash -c '2>/dev/null true' 'gh pr merge 7'")[1], "readings", None),
       ("gh pr merge 7", "2>/dev/null true"))
answer("both are commands of the line, the word of before first",
       [rec[5] for rec in records(sw, "bash -c '2>/dev/null gh pr view 7' 'gh pr merge 7'")[0][1:]],
       ["gh pr merge 7", "gh pr view 7"])
answer("a word of before that could close the shell it is put in is given as it stands, and the reading says so",
       sw.wrapped("bash -c '>x' 'git push ) --force'")[1:], ("git push ) --force\n>x", sw.WHY_REDIRECTION_WORD))
answer("a word of before that does not read alone is given alone, and the reading says so",
       sw.wrapped("bash -c '>x' '( gh pr merge 7'")[1:], ("( gh pr merge 7", sw.WHY_REDIRECTION_WORD))
answer("the words of a force push split by a parenthesis in the word of before are one command's as before",
       reads(sw, "bash -c '>x' 'git push ) --force origin x'", FORCE), True)
WORD_BEFORE_THAT_DOES_NOT_READ_ALONE = [
    "bash -c '>x' '( gh pr merge 7'",
    "sh -c '2>/dev/null true' '( A[1 # 2]=x gh pr merge 7'",
    "zsh -c '<in' '( true && case x in x) true;; esac gh pr merge 7'",
]
sure = [line for line in WORD_BEFORE_THAT_DOES_NOT_READ_ALONE if not unreadable(sw, line)]
row(not sure, "a word read as the string before that does not read alone leaves the line unreadable, in %d lines"
    % len(WORD_BEFORE_THAT_DOES_NOT_READ_ALONE), "; ".join(sure))
SUBSHELL_BEHIND_A_CLOSER_THAT_NEVER_CLOSES = [
    "if true; { true } ( gh pr merge 7",
    "if true; { true } ( # 'x; )",
    "if true; { true } ( gh pr merge 7 # )",
    "if true; { true } ( echo 'a )",
]
sure = [line for line in SUBSHELL_BEHIND_A_CLOSER_THAT_NEVER_CLOSES if records(sw, line)[1] != 3]
row(not sure, "a subshell behind the word that closes a compound command that never closes is unreadable, in %d lines"
    % len(SUBSHELL_BEHIND_A_CLOSER_THAT_NEVER_CLOSES), "; ".join(sure))
answer("the commands of a subshell behind a closer are records right after the one named for the closer",
       rests("if true; { true } ( gh pr merge 7 )")[2:4], ["} ( gh pr merge 7 )", "gh pr merge 7"])
def depths(line):
    return [(text.strip(), depth) for _, text, _, _, depth in sw.every_command(line)]


answer("the commands of a subshell behind a closer carry the depth of the command around them, as an ordinary subshell's "
       "do, and a wrapper in one is one deeper",
       (depths("( gh pr merge 7 )"), depths("if true; { true } ( gh pr merge 7 )")[3],
        depths("if true; { true } ( bash -c 'gh pr merge 7' )")[3:5],
        depths("bash -c 'if true; { true } ( gh pr merge 7 )'")[4]),
       ([("gh pr merge 7", 0)], ("gh pr merge 7", 0),
        [("bash -c 'gh pr merge 7'", 0), ("gh pr merge 7", 1)], ("gh pr merge 7", 1)))


def nest_of_subshells_behind_closers(levels):
    line = "gh pr merge 7"
    for _ in range(levels):
        line = "if true; { true } ( %s )" % line
    return line


answer("a nest of such subshells is read as deep as the reader follows a wrapper, with every record at the depth of the "
       "line, and one deeper ends and is marked unreadable",
       [(reads(sw, nest_of_subshells_behind_closers(levels), MERGE), records(sw, nest_of_subshells_behind_closers(levels))[1],
         sorted({depth for _, depth in depths(nest_of_subshells_behind_closers(levels))}))
        for levels in (sw.MAX_DEPTH, sw.MAX_DEPTH + 1, 40)],
       [(True, 0, [0]), (False, 3, [0]), (False, 3, [0])])
answer("a cd in a subshell behind a closer moves the commands in it and none after it",
       [(rec[0], rec[5].strip()) for rec in records(sw, "if true; { true } ( cd /usr && gh pr merge 7 ) && gh pr view 7")[0]
        if rec[7]], [("/usr", "gh pr merge 7"), ("", "gh pr view 7")])
answer("a parenthesis behind a closer that a case pattern closes leaves the commands after it read as before",
       reads(sw, "while true; { true } ( true \n case x in x) true;; esac; git commit --no-verify -m x", SKIP), True)
answer("a comment sign in a subshell behind a closer leaves the commands after it read as before",
       reads(sw, "if true; { true } ( A[1 # 2]=x true ) ; git commit --no-verify -m x", SKIP), True)
answer("control: a redirection written bare among a shell's words is passed over",
       (sw.wrapped("bash 2>/dev/null -c 'gh pr merge 7'"), sw.wrapped("bash -c 2> /dev/null 'gh pr merge 7'")),
       (("bash -c", "gh pr merge 7", ""),) * 2)
answer("control: a shell handed a quoted word that opens on a redirection and no -c reads its input as before",
       sw.wrapped("bash '2>/dev/null'"), ("bash", None, sw.WHY_INPUT))
answer("an escaped operator is no redirection",
       sw.wrapped("bash -c 2\\>/dev/null\\ gh\\ pr\\ merge\\ 7"), ("bash -c", "2>/dev/null gh pr merge 7", ""))


def least_pair(short_of, long_of, n=3):
    shorts, longs = [], []
    for _ in range(n):
        shorts.append(short_of())
        longs.append(long_of())
    return min(shorts), min(longs)


def read_time(text):
    def once():
        t0 = time.process_time()
        sw.read(text)
        return time.process_time() - t0
    return once


GROWS = [
    ("a subscript of many characters", lambda n: "A[" + "1+" * n + "1]=x true", 20000),
    ("a subscript of many brackets", lambda n: "A" + "[" * n + "]" * n + "=x true", 20000),
    ("a subscript that never closes", lambda n: "A[" + "a " * n, 20000),
    ("a subscript of many quoted pieces", lambda n: "A[" + "'a'" * n + "]=x true", 20000),
    ("a subscript that never closes, holding many separators", lambda n: "A[" + "a; " * n, 5000),
    ("many subscripts that never close, each holding a separator", lambda n: "A[a; " * n, 1000),
    ("a word of many opening brackets behind a name", lambda n: "A[1]=x true " + "A[" * n, 20000),
    ("a -c string opening on a redirection with many words behind it",
     lambda n: "bash -c '2>/dev/null echo " + "a " * n + "'", 20000),
    ("a shell handed many quoted words", lambda n: "bash -c '2>/dev/null true' " + "'>a' " * n, 5000),
    ("many lines of a group and then a subshell", lambda n: "if true; { true } ( true )\n" * n, 400),
    ("a group and then a subshell, one inside another", lambda n: "if true; { true } ( " * n + " )" * n, 400),
    ("many commands each behind a subscripted setting", lambda n: "A[1]=x true\n" * n, 400),
    ("many lines of a cd behind a subscripted setting", lambda n: "A[1]=x cd sub\n" * n, 400),
    ("many commands each behind a redirection that ends on a bar", lambda n: ">|o true\n" * n, 400),
    ("one command of many redirections that end on a bar", lambda n: "true " + ">|o " * n, 2000),
    ("a word of many # signs behind an opening bracket", lambda n: "[ " + "a#" * n, 5000),
    ("many subscripted settings that each hold a separator, in front of one command", lambda n: "A[;]=x " * n + "true", 400),
    ("one cd of many redirections that end on a bar", lambda n: "cd sub " + ">|o " * n, 2000),
    ("many lines of a setting that holds a separator behind a redirection that ends on a bar",
     lambda n: ">|o A[;]=x true\n" * n, 400),
    ("one command of many redirections that end on a bar, each with a word that opens a bracket behind it",
     lambda n: ">|o y x[ " * n + "true", 8000),
]
for what, text_of, n in GROWS:
    small, big = least_pair(read_time(text_of(n)), read_time(text_of(4 * n)))
    ratio = big / max(small, 1e-6)
    row(ratio < 8, "%s, four times as long, is read in about four times the time" % what,
        "%.0f ms at %d and %.0f ms at %d, %.1f times" % (small * 1000, n, big * 1000, 4 * n, ratio))
row(not NOT_JUDGED, "every line a shell was handed ended inside its %d seconds, so none of the rows above passed a line "
    "no shell was seen to finish" % SECONDS_A_SHELL_MAY_TAKE,
    "%d did not, the first: %s" % (len(NOT_JUDGED), "; ".join("%s [%s]" % pair for pair in NOT_JUDGED[:4])))
PY
rows_rc=$?
if [ "$rows_rc" -eq 0 ]; then pass; else fail "the comparison did not run to its end: python exited $rows_rc: $(tail -3 "$WORK/rows-err.txt" | tr '\n' ' ')"; fi
rows=0
shells_read=""
while IFS=$'\t' read -r verdict what why; do
  [ -n "$verdict" ] || continue
  if [ "$verdict" = shells ]; then shells_read="$what"; continue; fi
  if [ "$verdict" = unmeasured ]; then echo "SUITE-PART-UNMEASURED which shells run each form as its row says, for $what, because $why: the rows that say what $what runs were compared with nothing"; continue; fi
  if [ "$verdict" = "compared nothing" ]; then continue; fi
  rows=$((rows + 1))
  if [ "$verdict" = ok ]; then pass; else fail "$what ($why)"; fi
done < "$WORK/rows.tsv"
case " $shells_read " in
  *" bash "*) pass ;;
  *) fail "no bash was found on this machine, so no form was measured against a shell" ;;
esac
case " $shells_read " in
  *" zsh "*) ;;
  *) echo "SUITE-PART-UNMEASURED what zsh runs of each form, because there is no zsh on this machine: the forms only zsh runs were compared with no shell, and the others with bash alone" ;;
esac
if [ "$rows" -ge 40 ]; then pass; else fail "the comparison printed only $rows rows of the 40 or more it makes"; fi

echo "hidden forms: an agent's commit that skips its hooks and its force push, at the two gates (#5132, #5153)"

agent_asks() {
  local payload
  payload="$(python3 -c '
import json, sys
print(json.dumps({"session_id": "s-5132", "transcript_path": "/tmp/s-5132.jsonl", "cwd": "/tmp",
                  "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": sys.argv[1]},
                  "tool_use_id": "toolu_01", "agent_id": "a1b2c3d4", "agent_type": "general-purpose"}))
' "$2")"
  AGENT_WAS_TOLD="$(printf '%s' "$payload" | bash "$HOOK_DIR/$1" 2>&1)"
}
agent_refused() {
  agent_asks "$1" "$2"; local rc=$?
  if [ "$rc" -eq 2 ]; then pass; else fail "$1 answered an agent's [$2] with exit $rc, not a refusal"; fi
}
agent_allowed() {
  agent_asks "$1" "$2"; local rc=$?
  if [ "$rc" -eq 0 ]; then pass; else fail "control: $1 answered an agent's [$2] with exit $rc, not 0: $(printf '%s' "$AGENT_WAS_TOLD" | head -c 400 | tr '\n' ' ')"; fi
}

SKIPS='git commit --no-verify -m x'
FORCES='git push --force origin x'
agent_refused no-verify-gate.sh "$SKIPS"
agent_refused amend-force-push-gate.sh "$FORCES"
agent_allowed no-verify-gate.sh 'git commit -m x'
agent_allowed amend-force-push-gate.sh 'git push origin x'

HIDING_FORMS=(
  "bash -c '2>/dev/null @C@'"
  "sh -c '> /dev/null @C@'"
  "bash -c '2>/dev/null >/dev/null @C@'"
  'A[1]=x @C@'
  'A[1]+=x @C@'
  'A[1 + 1]=x @C@'
  'while A[1]=x { @C@; break }'
  'if true; { true } ( @C@ )'
  'if [[ -n "" ]] { : } elif [[ -n x ]] ( @C@ )'
  'if true; { true } @C@'
  '>|o @C@'
  '>| o @C@'
  "bash -c '>|o @C@'"
  "bash -c '2>|o @C@'"
  "zsh -c '&>|o @C@'"
  "zsh -c '>>|o @C@'"
  'A[1]=x >|o @C@'
  'if true; { true } >|o @C@'
  'if for i in 1; do { true } done @C@'
  'if case x in x) { true } esac ( @C@ )'
)
for form in "${HIDING_FORMS[@]}"; do
  agent_refused no-verify-gate.sh "${form//@C@/$SKIPS}"
  agent_refused amend-force-push-gate.sh "${form//@C@/$FORCES}"
  agent_allowed no-verify-gate.sh "${form//@C@/git commit -m x}"
  agent_allowed amend-force-push-gate.sh "${form//@C@/git push origin x}"
done

echo "hidden forms: a merge in each form, as every merge gate judges the same merge typed plainly (#5132, #5153)"

REFUSED_BY_NAME_BEFORE=(
  'A[1]=x gh pr merge 7'
  'A[1]+=x gh pr merge 7'
  'A[1]=x GH_REPO=acme/other gh pr merge 7'
  'GH_REPO[1]=x gh pr merge 7'
  'while A[1]=x { gh pr merge 7; break }'
  'if true; { true } ( gh pr merge 7 )'
  'if [[ -n "" ]] { : } elif [[ -n x ]] ( gh pr merge 7 )'
  'if true; { true } gh pr merge 7'
)
for c in "${REFUSED_BY_NAME_BEFORE[@]}"; do
  MT_API_WHY=""
  if mt_api_merge_untold "$c" && holds "$MT_API_WHY" "no gate reads"; then pass; else fail "the merge gates refused [$c] for the word it is named by before this reading, and no longer do: [$MT_API_WHY]"; fi
done
MT_API_WHY=""
if mt_api_merge_untold 'gh pr merge 7'; then fail "control: the merge gates' reader cannot tell the merge typed plainly: [$MT_API_WHY]"; else pass; fi

MERGES='gh pr merge 7'
MERGING_FORMS=(
  "bash -c '2>/dev/null @C@'"
  "sh -c '> /dev/null @C@'"
  'A[1]=x @C@'
  'A[1]+=x @C@'
  'while A[1]=x { @C@; break }'
  'if true; { true } ( @C@ )'
  'if [[ -n "" ]] { : } elif [[ -n x ]] ( @C@ )'
  'if true; { true } @C@'
  '>|o @C@'
  "bash -c '>|o @C@'"
  "zsh -c '&>| o @C@'"
)
for form in "${MERGING_FORMS[@]}"; do
  if mt_is_pr_merge "${form//@C@/$MERGES}" "$FEAT"; then pass; else fail "the merge gates' reader did not read a merge in [${form//@C@/$MERGES}]"; fi
  if mt_is_pr_merge "${form//@C@/gh pr view 7}" "$FEAT"; then fail "control: the merge gates' reader read a merge in [${form//@C@/gh pr view 7}]"; else pass; fi
done

n_gates="$(printf '%s\n' "$merge_gates" | grep -c .)"
if [ "$n_gates" -ge 6 ]; then pass; else fail "control: only $n_gates merge gates are listed, so the rows below were asked of few gates or none: [$merge_gates]"; fi
refusing=0
for g in $merge_gates; do
  typed="$(gate "$g" "$FEAT" "$MERGES")"
  read_only="$(gate "$g" "$FEAT" 'gh pr view 7')"
  if refused "$read_only"; then fail "control: $g refused a read of the pull request, so its refusals below say nothing: $read_only"; else pass; fi
  refused "$typed" || continue
  refusing=$((refusing + 1))
  for form in "${MERGING_FORMS[@]}"; do
    out="$(gate "$g" "$FEAT" "${form//@C@/$MERGES}")"
    if refused "$out"; then pass; else fail "$g refuses the merge typed plainly and not [${form//@C@/$MERGES}]: $out"; fi  # row-may-skip: asked only of a gate that refuses the plain merge in this world
  done
done
if [ "$refusing" -ge 1 ]; then pass; else fail "control: no merge gate refused the merge typed plainly in this world, so no form was compared with it"; fi

echo "hidden forms: one merge with a redirection that ends on a bar behind it is one merge at the merge gates (#5132)"

merges_more_than_one() { mt_merge_span_why "$1" "$FEAT" >/dev/null 2>&1; }
if merges_more_than_one 'gh pr merge --squash'; then fail "control: the merge gates count more than one pull request in the merge typed plainly"; else pass; fi
if merges_more_than_one 'gh pr merge --squash; gh pr merge --squash'; then pass; else fail "control: the merge gates count one pull request in two merges that name no number, so the rows below say nothing"; fi
ONE_MERGE_WITH_ONLY_REDIRECTIONS_BEHIND_THE_BAR=(
  'gh pr merge --squash >| merge.log'
  'gh pr merge --squash >|merge.log'
  'gh pr merge "$N" 2>|err.log'
  'gh pr merge --squash >| out 2>| err'
  'gh pr merge --squash >| out 2>&1'
  'gh pr merge --squash &>| merge.log'
  'gh pr merge --squash >| "$LOG"'
  '{ gh pr merge --squash >| merge.log; }'
  'if true; then gh pr merge --squash >| merge.log; fi'
  'gh pr merge --squash >| merge.log && gh pr view 7'
  "bash -c 'gh pr merge --squash >| merge.log'"
  "zsh -c 'gh pr merge --squash >>| merge.log'"
)
for c in "${ONE_MERGE_WITH_ONLY_REDIRECTIONS_BEHIND_THE_BAR[@]}"; do
  if mt_is_pr_merge "$c" "$FEAT"; then pass; else fail "the merge gates' reader did not read a merge in [$c]"; fi
  if merges_more_than_one "$c"; then fail "the merge gates count more than one pull request in the one merge of [$c]"; else pass; fi
done
TWO_MERGES_WITH_SUCH_A_REDIRECTION=(
  'gh pr merge 7 >| merge.log; gh pr merge 8 >| merge.log'
  'gh pr merge --squash >| merge.log; gh pr merge --squash >| merge.log'
  'gh pr merge 7 >| merge.log && gh pr merge 8 2>| err.log'
  'gh pr merge --squash >| merge.log | gh pr merge --squash'
  'gh pr merge --squash >| "$(gh pr merge 8)"'
)
for c in "${TWO_MERGES_WITH_SUCH_A_REDIRECTION[@]}"; do
  if merges_more_than_one "$c"; then pass; else fail "the merge gates count one pull request in the two merges of [$c]"; fi
done
COUNTED_AS_TWO_ON_MAIN_AND_STILL='gh pr merge 7 >| gh pr merge 8'
if merges_more_than_one "$COUNTED_AS_TWO_ON_MAIN_AND_STILL"; then pass; else fail "the merge gates counted two pull requests in [$COUNTED_AS_TWO_ON_MAIN_AND_STILL] before this reading, and no longer do"; fi
MORE_THAN_ONE='merges more than one pull request'
out="$(gate block-red-merge.sh "$FEAT" "${TWO_MERGES_WITH_SUCH_A_REDIRECTION[0]}")"
if holds "$out" "$MORE_THAN_ONE"; then pass; else fail "control: block-red-merge.sh does not say [$MORE_THAN_ONE] of [${TWO_MERGES_WITH_SUCH_A_REDIRECTION[0]}], so the rows below say nothing: $out"; fi
for c in "${ONE_MERGE_WITH_ONLY_REDIRECTIONS_BEHIND_THE_BAR[@]:0:3}"; do
  out="$(gate block-red-merge.sh "$FEAT" "$c")"
  if holds "$out" "$MORE_THAN_ONE"; then fail "block-red-merge.sh refuses the one merge of [$c] as more than one pull request: $out"; else pass; fi
done

echo "hidden forms: the braces the merge gates pair to place each command in its function (#5132)"

python3 -B - "$HOOK_DIR" > "$WORK/placed.tsv" 2> "$WORK/placed-err.txt" <<'PY'
import importlib.util
import re
import sys

hooks = sys.argv[1]
spec = importlib.util.spec_from_file_location("shell_words", hooks + "/lib/shell-words.py")
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
source = open(hooks + "/lib/merge-target.sh").read()
pattern = re.search(r"^FDEF = .*\n", source, re.M)
function = re.search(r"^def contexts\(ts\):\n(?:[ \t]+.*\n)+", source, re.M)
if not pattern or not function:
    print("FAIL\tcontexts() or FDEF was not found in lib/merge-target.sh, so no placing was asked of them")
    sys.exit(0)
space = {"re": re}
exec(pattern.group(0) + function.group(0), space)
PLACED = [
    ("control", "f() { true; }; f", ["f", "", ""]),
    ("control", "{ true; }", ["", ""]),
    ("control", "{ true", [None]),
    ("row", "{ A[1]=x true; }", ["", "", ""]),
    ("row", "{ B=1 A[1]=x true; }", ["", "", ""]),
    ("row", "f() { true; }; { A[1]=x true; }; f", ["f", "", "", "", "", ""]),
    ("row", "{ true; } >| out", ["", "", ""]),
    ("row", "{ true; } 2>|out", ["", "", ""]),
    ("row", "f() { true; } >| out; f", ["f", "", "", ""]),
    ("row", "{ true >| out; }", ["", "", ""]),
    ("row", "f() { true >| out; }; f", ["f", "f", "", ""]),
]
for kind, line, placed in PLACED:
    texts = [text.strip() for _, text, _, _, _ in sw.every_command(line)]
    got = space["contexts"](texts)
    print("%s\t%s: the commands of [%s] are placed %r, not %r (its commands: %r)" % (
        "ok" if got == placed else "FAIL", kind, line, got, placed, texts))
AS_BEFORE_THE_TYPED_RECORD = [
    ("gh pr merge --squash >| merge.log", ["gh pr merge --squash >", "merge.log"]),
    ("gh pr merge --squash >| out 2>| err", ["gh pr merge --squash >", "out 2>", "err"]),
    ("{ true; } >| out", ["{ true", "} >", "out"]),
]
for line, pieces in AS_BEFORE_THE_TYPED_RECORD:
    texts = [text.strip() for _, text, _, _, _ in sw.every_command(line)]
    print("%s\trow: [%s], with only redirections behind its bar, is read as %r, not its pieces alone %r" % (
        "ok" if texts == pieces else "FAIL", line, texts, pieces))
PY
placed_rc=$?
if [ "$placed_rc" -eq 0 ]; then pass; else fail "the placing did not run to its end: python exited $placed_rc: $(tail -3 "$WORK/placed-err.txt" | tr '\n' ' ')"; fi
placed_rows=0
while IFS=$'\t' read -r verdict what; do
  [ -n "$verdict" ] || continue
  placed_rows=$((placed_rows + 1))
  if [ "$verdict" = ok ]; then pass; else fail "$what"; fi
done < "$WORK/placed.tsv"
if [ "$placed_rows" -eq 14 ]; then pass; else fail "the placing printed $placed_rows rows, not the 14 it makes"; fi

echo "hidden forms: the folder the merge gates judge a merge in, behind a cd in these forms (#5132)"

mkdir -p "$FEAT/sub"
judged_in() {
  local dir
  dir="$(mt_repo_dir "$1" "$FEAT")" || { printf 'nowhere'; return 0; }
  case "$dir" in */sub) printf 'sub' ;; *) printf 'session' ;; esac
}
judged() {
  local got
  got="$(judged_in "$1")"
  if [ "$got" = "$2" ] || [ "$got" = "${3:-$2}" ]; then pass; else fail "the merge gates judge the merge of [$1] in [$got], not [$2${3:+ or $3}]"; fi
}
judged 'cd sub; gh pr merge 7' sub
judged 'gh pr merge 7' session
judged 'A[1]=x cd sub; gh pr merge 7' sub
judged 'B=2 A[1]=x builtin cd sub && gh pr merge 7' sub
judged 'cd sub >|o; gh pr merge 7' sub
judged 'cd >|o sub; gh pr merge 7' sub
judged 'echo x >| cd sub; gh pr merge 7' session
NO_SHELL_MOVES=(
  'noglob A[1]=x cd sub; gh pr merge 7'
  '() { true } cd sub; gh pr merge 7'
  'until true; { true } cd sub; gh pr merge 7'
  'while true; { break } cd sub; gh pr merge 7'
  'if true; { true } noglob A=1 cd sub; gh pr merge 7'
  'builtin A[1]=x cd sub; gh pr merge 7'
  'A[1]=x time cd sub; gh pr merge 7'
  'repeat 1 { true } cd sub; gh pr merge 7'
)
for c in "${NO_SHELL_MOVES[@]}"; do judged "$c" session nowhere; done
A_SHELL_MOVES_AND_THE_READING_DOES_NOT_FOLLOW=(
  'if true; { true } cd sub; gh pr merge 7'
  'if true; { true } A[1]=x cd sub; gh pr merge 7'
  'A[1]=x noglob cd sub; gh pr merge 7'
  'A[1]=x command cd sub; gh pr merge 7'
  'A[1;2]=x cd sub; gh pr merge 7'
  '<i cd sub; gh pr merge 7'
)
for c in "${A_SHELL_MOVES_AND_THE_READING_DOES_NOT_FOLLOW[@]}"; do judged "$c" nowhere; done
judged 'cd &>o sub; gh pr merge 7' sub
judged 'cd &>|o sub; gh pr merge 7' sub
A_MERGE_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT=(
  '>o cd sub; gh pr merge 7'
  '> o cd sub; gh pr merge 7'
  '>|o cd sub; gh pr merge 7'
  '2>/dev/null cd sub; gh pr merge 7'
  '&>o cd sub; gh pr merge 7'
  '>| builtin cd sub; gh pr merge 7'
  '>o 2>e builtin cd sub; gh pr merge 7'
  "bash -c '2>/dev/null cd sub; gh pr merge 7'"
  "bash -c '>|o cd sub; gh pr merge 7'"
)
for c in "${A_MERGE_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT[@]}"; do judged "$c" sub; done
judged '<missing cd sub; gh pr merge 7' nowhere
judged '>| cd sub; gh pr merge 7' session
NO_GATE_FOLLOWS='a folder change no gate follows'
out="$(gate block-red-merge.sh "$FEAT" '<i cd sub; gh pr merge 7')"
if holds "$out" "$NO_GATE_FOLLOWS"; then pass; else fail "control: block-red-merge.sh does not say [$NO_GATE_FOLLOWS] of a merge behind [<i cd sub], so the row below says nothing: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" '>o cd sub; gh pr merge 7')"
if holds "$out" "$NO_GATE_FOLLOWS"; then fail "block-red-merge.sh refuses the merge behind [>o cd sub] as one beside a change of folder it cannot follow, and both shells run it in sub: $out"; else pass; fi

echo "hidden forms: the folder the push gates judge a push in, behind a cd with a redirection of both streams (#5132)"

pushed_from() {
  local dir rc
  dir="$(ps_repo_dir "$1" "$FEAT" 2>/dev/null)"; rc=$?
  case "$rc:$dir" in
    0:*/sub) printf 'sub' ;;
    0:"$FEAT") printf 'session' ;;
    2:*) printf 'refused' ;;
    *) printf 'exit %s [%s]' "$rc" "$dir" ;;
  esac
}
pushed() {
  local got
  got="$(pushed_from "$1")"
  if [ "$got" = "$2" ]; then pass; else fail "the push gates judge the push of [$1] in [$got], not [$2]"; fi
}
pushed 'git push origin feature' session
pushed 'cd sub && git push origin feature' sub
pushed 'cd nowhere && git push origin feature' refused
A_PUSH_BEHIND_A_CD_BOTH_STREAMS_ARE_SENT_FROM=(
  'cd &>o sub && git push origin feature'
  'cd &> o sub && git push origin feature'
  'cd &>>o sub && git push origin feature'
  'cd &>|o sub && git push origin feature'
  'cd -P &>o sub && git push origin feature'
  'builtin cd &>o sub && git push origin feature'
  'cd &>o &>p sub && git push origin feature'
  "bash -c 'cd &>o sub && git push origin feature'"
  '(cd &>o sub && git push origin feature)'
)
for c in "${A_PUSH_BEHIND_A_CD_BOTH_STREAMS_ARE_SENT_FROM[@]}"; do pushed "$c" sub; done
pushed 'cd &>o nowhere && git push origin feature' refused
for c in 'cd nowhere && git push origin feature' 'cd &>o nowhere && git push origin feature'; do
  out="$(gate push-scope-notice.sh "$FEAT" "$c")"
  if refused "$out"; then pass; else fail "push-scope-notice.sh did not refuse [$c], a push from a folder that is no repository: $out"; fi
done
out="$(gate push-scope-notice.sh "$FEAT" 'cd &>o sub && git push origin feature')"
if refused "$out"; then fail "control: push-scope-notice.sh refused a push from a folder of the repository behind [cd &>o sub]: $out"; else pass; fi
for c in "eval 'cd sub' && git push origin feature" "eval 'cd &>o sub' && git push origin feature"; do
  out="$(gate check-wrapped-commands.sh "$FEAT" "$c")"
  if refused "$out"; then pass; else fail "check-wrapped-commands.sh did not refuse [$c], an eval that changes folder beside a push: $out"; fi
done
out="$(gate check-wrapped-commands.sh "$FEAT" 'cd &>o sub && git push origin feature')"
if refused "$out"; then fail "control: check-wrapped-commands.sh refused [cd &>o sub && git push origin feature], which holds no eval: $out"; else pass; fi

echo "hidden forms: the folder the push gates judge a push in, behind a cd with a redirection in front of it (#5132)"

: > "$FEAT/i"
A_PUSH_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT=(
  '>o cd sub && git push origin feature'
  '> o cd sub && git push origin feature'
  '>|o cd sub && git push origin feature'
  '>| o cd sub && git push origin feature'
  '2>o cd sub && git push origin feature'
  '2>/dev/null cd sub && git push origin feature'
  '&>o cd sub && git push origin feature'
  '>| builtin cd sub && git push origin feature'
  '>|builtin cd sub; git push origin feature'
  '>o 2>e builtin cd sub && git push origin feature'
  "bash -c '2>/dev/null cd sub && git push origin feature'"
  '( >o cd sub && git push origin feature )'
)
for c in "${A_PUSH_BEHIND_A_CD_WITH_A_REDIRECTION_IN_FRONT_OF_IT[@]}"; do pushed "$c" sub; done
A_PUSH_THE_SESSION_FOLDER_IS_JUDGED_FOR=(
  '>| cd sub; git push origin feature'
  'echo x >| cd sub; git push origin feature'
  '<i cd sub && git push origin feature'
  '<missing cd sub; git push origin feature'
  '>nodir/o cd sub; git push origin feature'
)
for c in "${A_PUSH_THE_SESSION_FOLDER_IS_JUDGED_FOR[@]}"; do pushed "$c" session; done
A_PUSH_BEHIND_A_WORD_THAT_ONLY_LOOKS_LIKE_A_REDIRECTION=(
  "'>o' cd sub; git push origin feature"
  '">o" cd sub; git push origin feature'
  '\>o cd sub; git push origin feature'
  "\$'>o' cd sub; git push origin feature"
  "'>'o cd sub; git push origin feature"
  "'2>/dev/null' cd sub; git push origin feature"
  "bash -c \"'>o' cd sub; git push origin feature\""
)
for c in "${A_PUSH_BEHIND_A_WORD_THAT_ONLY_LOOKS_LIKE_A_REDIRECTION[@]}"; do pushed "$c" session; done
pushed ">'o' cd sub && git push origin feature" sub
pushed '>"o" cd sub && git push origin feature' sub
pushed "cd '&>o' sub && git push origin feature" refused
pushed "cd '>o' sub && git push origin feature" refused
judged "'>o' cd sub; gh pr merge 7" session
judged '\>o cd sub; gh pr merge 7' session
judged ">'o' cd sub; gh pr merge 7" sub
for c in "'A=1' cd sub; git push origin feature" 'A\=1 cd sub; git push origin feature' "'time' cd sub; git push origin feature" "'!' cd sub; git push origin feature"; do
  pushed "$c" session
done
pushed "A='1' cd sub && git push origin feature" sub
pushed "'builtin' cd sub && git push origin feature" sub
A_PUSH_BEHIND_A_DESCRIPTOR_JOINED_TO_A_FILE=(
  '2>&o cd sub; git push origin feature'
  '2>&/dev/null cd sub; git push origin feature'
  '0>&o cd sub; git push origin feature'
  '3>& o cd sub; git push origin feature'
  '<&/dev/null cd sub; git push origin feature'
  '>p cd sub 2>&o; git push origin feature'
  "bash -c '2>&o cd sub; git push origin feature'"
)
for c in "${A_PUSH_BEHIND_A_DESCRIPTOR_JOINED_TO_A_FILE[@]}"; do pushed "$c" session; done
pushed '>&o cd sub && git push origin feature' sub
pushed '1>&o cd sub && git push origin feature' sub
for c in '>&9- cd sub; git push origin feature' '>& 9- cd sub; git push origin feature' '>&o- cd sub; git push origin feature' '>&-x cd sub; git push origin feature' '>p cd sub >&9-; git push origin feature'; do pushed "$c" session; done
pushed '>&1- cd sub && git push origin feature' sub
pushed '1>&2- cd sub && git push origin feature' sub
judged '>&9- cd sub; gh pr merge 7' nowhere
judged '>&1- cd sub; gh pr merge 7' sub
judged '2>&o cd sub; gh pr merge 7' nowhere
judged '2>&/dev/null cd sub; gh pr merge 7' nowhere
judged '>&o cd sub; gh pr merge 7' sub
pushed '>o cd nowhere && git push origin feature' refused
out="$(gate push-scope-notice.sh "$FEAT" '>o cd nowhere && git push origin feature')"
if refused "$out"; then pass; else fail "push-scope-notice.sh did not refuse [>o cd nowhere && git push origin feature], a push from a folder that is no repository: $out"; fi
out="$(gate push-scope-notice.sh "$FEAT" '>o cd sub && git push origin feature')"
if refused "$out"; then fail "control: push-scope-notice.sh refused a push from a folder of the repository behind [>o cd sub]: $out"; else pass; fi
for c in "eval '>o cd sub' && git push origin feature" "eval '>| builtin cd sub' && git push origin feature"; do
  out="$(gate check-wrapped-commands.sh "$FEAT" "$c")"
  if refused "$out"; then pass; else fail "check-wrapped-commands.sh did not refuse [$c], an eval that changes folder beside a push: $out"; fi
done

echo "hidden forms: a gate that reads every command sees the one behind a subscripted setting or a closing word (#5132)"

decided() {
  local out
  out="$(DB_STANDING_OFF=1 gate "$1" "$FEAT" "$2")"
  case "$out" in
    *'"permissionDecision": "ask"'*) printf 'ask' ;;
    *'"permissionDecision": "deny"'*) printf 'deny' ;;
    "exit=0" | $'\nexit=0') printf 'nothing' ;;
    *) printf 'something else: %s' "$out" ;;
  esac
}
sees_behind() {
  local hook="$1" want="$2" acts="$3" harmless="$4" got form
  got="$(decided "$hook" "$acts")"
  if [ "$got" = "$want" ]; then pass; else fail "control: $hook answered [$acts] typed plainly with [$got], not [$want]"; fi
  for form in "A[1]=x $acts" "A[1]+=x B=2 $acts" "B=2 A[1]=x $acts" "if true; { true } $acts" "if true; { true } A[1]=x $acts"; do
    got="$(decided "$hook" "$form")"
    if [ "$got" = "$want" ]; then pass; else fail "$hook answered [$form] with [$got], not [$want] as it answers the same command typed plainly"; fi
  done
  for form in "$harmless" "A[1]=x $harmless" "if true; { true } $harmless"; do
    got="$(decided "$hook" "$form")"
    if [ "$got" = nothing ]; then pass; else fail "control: $hook answered [$form], which it has nothing to say of, with [$got]"; fi
  done
}
sees_behind db-write-ask.sh ask 'supabase db query --linked "delete from runs"' 'supabase db query --linked "select id from runs"'
for c in "A[1]=x echo 'supabase db query --linked \"delete from runs\"' | bash" "if true; { true } echo 'supabase db query --linked \"delete from runs\"' | bash"; do
  got="$(decided db-write-ask.sh "$c")"
  if [ "$got" = ask ]; then pass; else fail "db-write-ask.sh answered [$c], a write piped into a shell from behind a form the reading of pipes does not follow, with [$got], not [ask]"; fi
done
opens_a_pr() {
  python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("session_open_prs", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print("yes" if mod.creates_pr(sys.argv[2]) else "no")' "$HOOK_DIR/lib/session-open-prs.py" "$1" 2>&1
}
OPENS='gh pr create --title t --body b'
for c in "$OPENS" "A[1]=x $OPENS" "A[1]+=x B=2 $OPENS" "B=2 A[1]=x $OPENS" "if true; { true } $OPENS" "if true; { true } A[1]=x $OPENS"; do
  got="$(opens_a_pr "$c")"
  if [ "$got" = yes ]; then pass; else fail "lib/session-open-prs.py, which reads every command, answered [$got] and not [yes] when asked whether [$c] opens a pull request"; fi
done
for c in 'gh pr view 7' 'A[1]=x gh pr view 7' 'if true; { true } gh pr view 7' "echo 'A[1]=x gh pr create'"; do
  got="$(opens_a_pr "$c")"
  if [ "$got" = no ]; then pass; else fail "control: lib/session-open-prs.py answered [$got] and not [no] when asked whether [$c] opens a pull request"; fi
done

mpr_harness_result
