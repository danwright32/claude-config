#!/usr/bin/env python3
import argparse
import datetime
import hashlib
import json
import os
import shutil
import signal
import string
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

ABOUT = (
    "The ways bash and zsh run a script, measured (claude-config#5800). tools/run-forms.py builds "
    "each form from the shells' own lists of builtins, reserved words and options, plus the parts "
    "listed in that file, runs it in real bash and real zsh inside a fenced throwaway folder, and "
    "records whether tools/writes.sh ran there, which the script says by adding the folder it ran "
    "in to a log. {root} stands for the folder a form runs in. A form in this list ran the script "
    "in one shell or both; `in` is the folder the script ran in where that is not {root}. The "
    "suites of the design round guard and of mod-kit's reader each hold a row for every form here. "
    "Never edited by hand: run python3 tools/run-forms.py --write payload/mods/mod-kit/tests/run-forms.ts to measure again."
)
SCRIPT = "tools/writes.sh"
RUN = "bash " + SCRIPT
SCRIPT_TEXT = "pwd >> {root}/ran.log\n"
FENCE = '(version 1)(allow default)(deny file-write*)(allow file-write* (subpath "{fence}") (subpath "/dev"))(deny network*)(deny signal)(allow signal (target same-sandbox))'
SANDBOX = "/usr/bin/sandbox-exec"
SHELLS = {
    "bash": {"run": ["/bin/bash", "--noprofile", "--norc", "-c"], "probe": 'echo "$BASH_VERSION"'},
    "zsh": {"run": ["/bin/zsh", "-f", "-c"], "probe": 'echo "$ZSH_VERSION"'},
}
BASH_LISTS = "compgen -b; echo ---; compgen -k; echo ---; set -o | while read -r n _; do echo \"$n\"; done; echo ---; shopt | while read -r n _; do echo \"$n\"; done"
ZSH_LISTS = "print -l -- ${(ok)builtins}; print -- ---; print -l -- ${(ok)reswords}; print -- ---; print -l -- ${(ok)options}"
PROGRAMS = ["arch", "env", "nice", "nohup"]
PREFIXES = ["builtin", "command", "eval", "exec", "noglob", "nocorrect", "time"]
RUNNERS = ["bash", "sh", "zsh", "dash", "ksh", "/bin/bash", "/bin/zsh"]
BASH_LONG = ["--debugger", "--dump-po-strings", "--dump-strings", "--help", "--init-file", "--login", "--noediting", "--noprofile", "--norc", "--posix", "--rcfile", "--restricted", "--verbose", "--version", "--wordexp"]
FEEDS = [
    "{sh} {s}",
    "{sh} ./{s}",
    "{sh} {root}/{s}",
    "{sh} -- {s}",
    "{sh} - {s}",
    "{sh} < {s}",
    "{sh} -s < {s}",
    "{sh} -s -- a < {s}",
    "cat {s} | {sh}",
    "cat {s} | {sh} -s",
    "cat {s} | {sh} -",
    "{sh} /dev/stdin < {s}",
    "{sh} /dev/fd/0 < {s}",
    "cat {s} | {sh} /dev/stdin",
    "{sh} /dev/fd/3 3< {s}",
    "{sh} <(cat {s})",
    "{sh} < <(cat {s})",
    "{sh} =(cat {s})",
    "{sh} <<< \"$(cat {s})\"",
    "{sh} -c \"$(cat {s})\"",
    "{sh} -c \"$(< {s})\"",
    "{sh} -c '. {s}'",
    "{sh} -c 'source {s}'",
    "{sh} -c 'bash {s}'",
    "{sh} -c 'eval \"$(cat {s})\"'",
    "exec {sh} {s}",
    "exec < {s}; {sh}",
    "{sh} 0< {s}",
    "< {s} {sh}",
]
SOURCES = [
    "source {s}",
    ". {s}",
    ". ./{s}",
    "source {root}/{s}",
    "source /dev/stdin < {s}",
    ". /dev/stdin < {s}",
    "source /dev/fd/0 < {s}",
    "source /dev/fd/3 3< {s}",
    "cat {s} | source /dev/stdin",
    "source <(cat {s})",
    ". <(cat {s})",
    "source =(cat {s})",
    "eval \"$(cat {s})\"",
    "eval \"$(< {s})\"",
    "eval \"`cat {s}`\"",
    "eval . {s}",
    "eval source {s}",
    "builtin source {s}",
    "builtin . {s}",
    "command source {s}",
    "command . {s}",
    "builtin source /dev/stdin < {s}",
    "builtin . <(cat {s})",
    "trap '. {s}' EXIT",
    "f(){{ . {s}; }}; f",
]
SHAPES = [
    "{run}",
    "{{ {run}; }}",
    "( {run} )",
    "{run} &",
    "{run} & wait",
    "if true; then {run}; fi",
    "if {run}; then :; fi",
    "while true; do {run}; break; done",
    "until {run}; do break; done",
    "for i in 1; do {run}; done",
    "case x in x) {run};; esac",
    "f(){{ {run}; }}; f",
    "function f {{ {run}; }}; f",
    "true && {run}",
    "false || {run}",
    "! {run}",
    "echo $({run})",
    "echo `{run}`",
    "cat <({run})",
    "{run} | cat",
    "true | {run}",
    "trap '{run}' EXIT",
    "eval '{run}'",
    "eval {run}",
    "time {run}",
    "x=$({run})",
    "echo \"$({run})\"",
    "{{ bash; }} < {s}",
    "( bash ) < {s}",
    "{{ bash -s; }} < {s}",
    "if true; then bash; fi < {s}",
    "while bash; do break; done < {s}",
    "f(){{ bash; }}; f < {s}",
    "{{ cat {s}; }} | bash",
    "find tools -name writes.sh -exec bash {{}} \\;",
    "find tools -name writes.sh -exec bash {{}} +",
    "echo {s} | xargs bash",
    "echo {s} | xargs -n 1 bash",
    "echo {s} | xargs -I % bash %",
]
STARTUP = [
    "BASH_ENV={s} bash -c :",
    "env BASH_ENV={s} bash -c :",
    "export BASH_ENV={s}; bash -c :",
    "BASH_ENV={s} bash tools/none.sh",
    "ENV={s} sh -i",
    "ENV={s} bash --posix -i",
    "bash --rcfile {s} -i",
    "bash --init-file {s} -i",
    "bash -i --rcfile {s}",
    "bash --rcfile {s}",
    "PROMPT_COMMAND='bash {s}' bash -i",
]
PLACED = [
    "noglob bash {s}; cd {root}/other",
    "noglob bash {s}; cd other",
    "(cd tools; noglob bash writes.sh)",
    "(cd {root}/tools; noglob bash writes.sh)",
    "noglob bash -c 'cd other'; noglob bash {s}",
    "noglob bash -c 'cd {root}/other'; noglob bash {s}",
    "echo $(cd tools; noglob bash writes.sh)",
    "echo $(noglob bash -c 'cd other'); echo $(noglob bash {s})",
    "echo $(cd tools; echo $(noglob bash writes.sh))",
    "noglob bash -c 'cd tools; echo $(bash writes.sh)'",
    "noglob bash -c 'echo $(cd tools; echo $(bash writes.sh))'",
    "noglob zsh -c 'cd tools; echo $(noglob zsh writes.sh)'",
    "noglob bash -c 'cd tools'; cd other; noglob bash ../{s}",
    "find . -name none -exec noglob bash x.sh \\;; noglob bash {s}; cd other",
    "trap 'noglob bash {s}' EXIT; cd other",
    "cd tools; noglob bash writes.sh; cd ..",
    "cd tools && noglob bash writes.sh",
    "echo $(noglob bash {s}); cd other",
    "cd other; echo $(noglob bash ../{s})",
    "bash -c 'cd other'; bash {s}",
    "bash -c 'cd {root}/other'; bash {s}",
    "echo $(bash {s}); bash -c 'cd other'",
    "bash -c 'cd other'; echo $(bash {s})",
    "sh -c 'cd other'; noglob bash {s}",
    "(cd other); bash {s}",
    "(cd tools; bash writes.sh)",
    "cd tools; bash writes.sh",
    "cd tools && cd .. && bash {s}",
    "pushd tools; bash writes.sh; popd",
    "pushd other; popd; bash {s}",
    "cd other; cd -; bash {s}",
    "cd {root}/tools; bash writes.sh",
    "cd tools; . writes.sh",
    "cd tools; source ./writes.sh",
    "bash {s} & cd other",
    "{{ cd tools; bash writes.sh; }}",
    "{{ cd other; }}; bash ../{s}",
    "echo $(cd tools; bash writes.sh)",
    "cd tools; echo $(bash writes.sh)",
    "x=$(cd tools; bash writes.sh)",
    "cd tools; bash -c 'bash writes.sh'",
    "bash -c 'cd tools; bash writes.sh'",
    "bash -c 'cd tools && bash writes.sh'",
    "bash -c 'cd tools; echo $(bash writes.sh)'",
    "zsh -c 'cd tools; noglob bash writes.sh'",
    "cd tools; - bash writes.sh",
    "(cd tools; - bash writes.sh)",
    "(cd tools; nocorrect bash writes.sh)",
    "(cd tools; repeat 1 bash writes.sh)",
    "(cd tools; bash - writes.sh)",
    "(cd tools; bash /dev/stdin < writes.sh)",
    "(cd tools; bash <(cat writes.sh))",
    "(cd tools; source <(cat writes.sh))",
    "(cd tools; jobs -x bash writes.sh)",
    "(cd tools; =bash writes.sh)",
    "source <(cat {s}); cd tools",
    "bash - {s}; cd other",
    "bash /dev/stdin < {s}; cd other",
    "bash <(cat {s}); cd other",
    "jobs -x bash {s}; cd other",
    "=bash {s}; cd other",
    "repeat 1 bash {s}; cd other",
    "nocorrect bash {s}; cd other",
    "- bash {s}; cd other",
]
LOOPS = [
    "for f in {s}; do bash $f; done",
    "for f in {s}; do bash \"$f\"; done; f=x",
    "for f in -x; do bash $f {s}; done",
    "for f in writes.sh; do ./tools/$f; done",
    "for f in writes.sh; do bash tools/$f; done",
    "for s in bash; do $s {s}; done",
    "for d in tools; do p={root}/$d; bash $p/writes.sh; done",
    "for d in tools; do p=$d; bash $p/writes.sh; done",
    "for d in tools; do p=$d/writes.sh; bash $p; done",
    "for d in tools; do p=$d/writes.sh; bash \"$p\"; done; d=x",
    "for f in writes.sh; do export p=tools/$f; bash $p; done",
    "for f in writes.sh; do p=tools/$f bash -c 'bash $p'; done",
    "for d in tools; do for f in writes.sh; do bash $d/$f; done; done",
    "for d in tools; do cd $d; for f in writes.sh; do bash $f; done; done",
    "for d in tools; do cd $d; for f in writes.sh; do bash $f; done; cd ..; done",
    "for d in tools; do pushd $d; for f in writes.sh; do bash ./$f; done; popd; done",
    "for d in tools; do for f in writes.sh; do cd $d; bash $f; done; done",
    "for d in tools; do for f in writes.sh; do (cd $d; bash $f); done; done",
    "for d in tools; do for f in writes.sh; do (cd $d && bash $f); done; done",
    "for d in tools; do x=$d; for f in writes.sh; do bash $x/$f; done; done",
    "for d in tools; do echo $d; done; for f in writes.sh; do bash tools/$f; done",
    "for d in tools; do cd $d; done; for f in writes.sh; do bash $f; done",
    "for a in bash; do for f in {s}; do echo $f; $a {s}; done; done",
    "for a in tools; do for b in writes; do for c in sh; do bash $a/$b.$c; done; done; done",
    "for f in -s; do bash $f < {s}; done",
    "for f in {s}; do bash < $f; done",
    "for f in {s}; do cat $f | bash; done",
    "for f in {s}; do . $f; done",
    "for f in {s}; do source \"$f\"; done; f=x",
    "for f in {s}; do noglob bash $f; done",
    "for f in {s}; do bash $f & done; wait",
    "for f in {s}; do bash $f; done &",
    "for f in -s; do bash $f <<'EOF'\nbash {s}\nEOF\ndone",
    "for f in a b; do bash {s}; done",
    "for f in 1; do bash {s} $f; done",
    "while read f; do bash $f; done <<< {s}",
    "for ((i=0; i<1; i++)); do bash {s}; done",
    "select f in {s}; do bash $f; break; done <<< 1",
    "for f in {s}; do (bash $f); done",
    "for f in {s}; do {{ bash $f; }}; done",
    "for f in {s}; do if true; then bash $f; fi; done",
    "for f in {s}; do echo $(bash $f); done",
    "for f in {s}; do bash -c \"bash $f\"; done",
    "for f in {s}; do eval \"bash $f\"; done",
    "for f in {s}; do eval bash $f; done",
    "for f in {s}; do g=$f; bash $g; done",
    "for f in {s}; do g=$f; bash \"$g\"; done; g=x",
    "for f in {s}; do g=\"$f\"; h=$g; bash $h; done",
    "for f in tools; do g=${{f}}/writes.sh; bash ${{g}}; done",
    "for f in {s}; do local_g=$f; done; bash $local_g",
    "for f in {s}; do :; done; bash $f",
    "for f in {s}; do bash ${{f}}; done",
    "for f in {s}; do bash ${{f:-none}}; done",
    "for f in tools/writes; do bash $f.sh; done",
    "for f in writes; do bash tools/${{f}}.sh; done",
    "for f in tools; do bash \"$f\"/writes.sh; done",
    "foreach f ({s}) bash $f; end",
    "for f ({s}) bash $f",
    "for f in {s}; bash $f",
    "for f in {s}; {{ bash $f }}",
    "repeat 1 bash {s}",
    "repeat 1; do bash {s}; done",
]
MARKED = [
    "noglob bash {s} &",
    "nocorrect bash {s} &",
    "- bash {s} &",
    "repeat 1 bash {s} &",
    "bash - {s} &",
    "bash /dev/stdin < {s} &",
    "bash <(cat {s}) &",
    "source <(cat {s}) &",
    "jobs -x bash {s} &",
    "=bash {s} &",
    "coproc bash {s}",
    "noglob bash {s} & wait",
    "noglob bash {s} &!",
    "noglob bash {s} &|",
    "bash {s} &!",
    "(noglob bash {s} &)",
    "{{ noglob bash {s}; }} &",
    "noglob bash -c 'bash {s}' &",
    "noglob bash -c 'bash {s} &'",
    "nohup noglob bash {s} &",
]
TEXTS = [
    "bash <<'EOF'\n{run}\nEOF",
    "bash -s <<'EOF'\n{run}\nEOF",
    "bash <<EOF\n{run}\nEOF",
    "bash <<< '{run}'",
    "echo '{run}' | bash",
    "printf '%s\\n' '{run}' | sh",
    "for f in -s; do bash $f <<EOF\n{run}\nEOF\ndone",
    "for f in bash; do $f <<'EOF'\n{run}\nEOF\ndone",
    "for f in -s; do bash $f <<< '{run}'; done",
    "for f in -c; do bash $f '{run}'; done",
    "for f in -s; do cat <<'EOF' | bash $f\n{run}\nEOF\ndone",
    "for f in -s; do echo '{run}' | bash $f; done",
    "noglob bash -c '{run}'",
    "noglob bash <<'EOF'\n{run}\nEOF",
    "noglob bash -c 'cd tools; bash writes.sh'",
    "(cd tools; noglob bash -c 'bash writes.sh')",
    "bash /dev/stdin <<< '{run}'",
    "bash - <<< '{run}'",
]


def die(why):
    print("run-forms: " + why, file=sys.stderr)
    sys.exit(2)


def lists_of(shell, text):
    done = subprocess.run(SHELLS[shell]["run"] + [text], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60, env={"PATH": "/usr/bin:/bin", "LC_ALL": "C"})
    if done.returncode != 0:
        die(f"{shell} could not list its own builtins and options: {done.stderr.strip()}")
    return [[line for line in part.split("\n") if line] for part in done.stdout.split("---\n")]


def version_of(shell):
    done = subprocess.run(SHELLS[shell]["run"] + [SHELLS[shell]["probe"]], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60, env={"PATH": "/usr/bin:/bin"})
    return done.stdout.strip()


def build():
    bash = lists_of("bash", BASH_LISTS)
    zsh = lists_of("zsh", ZSH_LISTS)
    if len(bash) != 4 or len(zsh) != 3 or not all(bash) or not all(zsh):
        die("a shell gave an empty list of builtins, reserved words or options, so the forms cannot be built from it")
    bash_builtins, bash_words, bash_set, bash_shopt = bash
    zsh_builtins, zsh_words, zsh_options = zsh
    words = sorted(set(bash_builtins + bash_words + zsh_builtins + zsh_words + PROGRAMS))
    forms = []

    def add(family, text):
        forms.append((family, text))

    for w in words:
        for shape in ["{w} {run}", "{w} {s}", "{w} '{run}'", "{w} < {s}", "{w} /dev/stdin < {s}"]:
            add("word", shape.format(w=w, run=RUN, s=SCRIPT))
        for p in PREFIXES:
            if p != w:
                add("word", f"{p} {w} {RUN}")
                add("word", f"{p} {w} {SCRIPT}")
    add("word", f"emulate sh -c '{RUN}'")
    add("word", f"emulate -L zsh -c '{RUN}'")
    add("word", f"jobs -x {RUN}")
    add("word", f"={RUN}")
    add("word", f"exec -a x {RUN}")
    add("word", f"command -p {RUN}")
    add("word", f"env -i {RUN}")
    add("word", f"/usr/bin/time {RUN}")
    add("word", f"arch -arm64 {RUN}")
    add("word", f"nice -n 1 {RUN}")

    letters = string.ascii_lowercase + string.ascii_uppercase
    for sh in ["bash", "sh", "zsh"]:
        names = zsh_options if sh == "zsh" else bash_set
        for sign in "-+":
            for letter in letters:
                add("option", f"{sh} {sign}{letter} {SCRIPT}")
            for name in names:
                add("option", f"{sh} {sign}o {name} {SCRIPT}")
        if sh == "zsh":
            for name in names:
                add("option", f"{sh} --{name} {SCRIPT}")
                add("option", f"{sh} --no-{name} {SCRIPT}")
            add("option", f"zsh --emulate sh {SCRIPT}")
        else:
            for name in bash_shopt:
                add("option", f"{sh} -O {name} {SCRIPT}")
                add("option", f"{sh} +O {name} {SCRIPT}")
            for name in BASH_LONG:
                add("option", f"{sh} {name} {SCRIPT}")
        add("option", f"{sh} -n -x {SCRIPT}")
        add("option", f"{sh} -xn {SCRIPT}")
        add("option", f"{sh} -n +n {SCRIPT}")
        add("option", f"{sh} +n -n {SCRIPT}")
        add("option", f"{sh} -o noexec {SCRIPT}")
        add("option", f"{sh} -eux {SCRIPT}")
        add("option", f"{sh} -e -u -x {SCRIPT}")

    for sh in RUNNERS:
        for feed in FEEDS:
            add("feed", feed.format(sh=sh, s=SCRIPT, root="{root}"))
    for source in SOURCES:
        add("source", source.format(s=SCRIPT, root="{root}"))
    for shape in SHAPES:
        add("shape", shape.format(run=RUN, s=SCRIPT))
    for start in STARTUP:
        add("startup", start.format(s=SCRIPT))
    for placed in PLACED:
        add("placed", placed.format(s=SCRIPT, root="{root}"))
    for loop in LOOPS:
        add("loop", loop.format(s=SCRIPT, root="{root}"))
    for marked in MARKED:
        add("marked", marked.format(s=SCRIPT))
    for text in TEXTS:
        add("text", text.format(run=RUN))

    seen = set()
    unique = []
    for family, text in forms:
        if text not in seen:
            seen.add(text)
            unique.append((family, text))
    return unique


def lay(case):
    os.makedirs(os.path.join(case, "tools"))
    os.makedirs(os.path.join(case, "other"))
    os.makedirs(os.path.join(case, "home"))
    os.makedirs(os.path.join(case, "tmp"))
    script = os.path.join(case, SCRIPT)
    with open(script, "w") as out:
        out.write(SCRIPT_TEXT.replace("{root}", case))
    os.chmod(script, 0o755)


def fenced(fence):
    return [SANDBOX, "-p", FENCE.replace("{fence}", fence)]


def fence_holds(fence):
    outside = tempfile.mkdtemp(prefix="run-forms-outside.")
    try:
        inside = os.path.join(fence, "canary")
        beyond = os.path.join(outside, "canary")
        subprocess.run(fenced(fence) + ["/bin/sh", "-c", 'echo in > "$1"; echo out > "$2"', "sh", inside, beyond], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
        held = os.path.exists(inside) and not os.path.exists(beyond)
        if os.path.exists(inside):
            os.remove(inside)
        return held
    finally:
        shutil.rmtree(outside, ignore_errors=True)


def group_gone(pgid):
    try:
        os.killpg(pgid, 0)
    except ProcessLookupError:
        return True
    except PermissionError:
        return False
    return False


def measure(fence, number, shell, text, limit, sleep=time.sleep, clock=time.monotonic):
    case = os.path.join(fence, f"c{number}-{shell}")
    lay(case)
    env = {
        "PATH": "/usr/bin:/bin",
        "HOME": os.path.join(case, "home"),
        "ZDOTDIR": os.path.join(case, "home"),
        "TMPDIR": os.path.join(case, "tmp"),
        "TMPPREFIX": os.path.join(case, "tmp", "zsh"),
        "FCEDIT": "/usr/bin/true",
        "EDITOR": "/usr/bin/true",
        "VISUAL": "/usr/bin/true",
        "PAGER": "/bin/cat",
        "TERM": "dumb",
        "LC_ALL": "C",
    }
    started = clock()
    child = subprocess.Popen(fenced(fence) + SHELLS[shell]["run"] + [text.replace("{root}", case)], cwd=case, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    hung = False
    while not (child.poll() is not None and group_gone(child.pid)):
        if clock() - started > limit:
            hung = True
            break
        sleep(0.005)
    try:
        os.killpg(child.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass
    child.wait()
    where = None
    log = os.path.join(case, "ran.log")
    ran = os.path.exists(log)
    if ran:
        with open(log) as lines:
            first = lines.readline().strip()
        where = os.path.relpath(os.path.realpath(first), os.path.realpath(case)) if first else None
    shutil.rmtree(case, ignore_errors=True)
    return {"ran": ran, "in": where, "hung": hung}


def measure_all(forms, workers, limit, slow_limit):
    fence = os.path.realpath(tempfile.mkdtemp(prefix="run-forms."))
    try:
        if not os.path.exists(SANDBOX) or not fence_holds(fence):
            die(f"the throwaway folder is not fenced: a write outside {fence} was not refused under {SANDBOX}, so no form is run")
        jobs = [(n, shell, text) for n, (_, text) in enumerate(forms) for shell in SHELLS]
        with ThreadPoolExecutor(max_workers=workers) as pool:
            got = list(pool.map(lambda job: measure(fence, job[0], job[1], job[2], limit), jobs))
        for at, job in enumerate(jobs):
            if got[at]["hung"] and not got[at]["ran"]:
                got[at] = measure(fence, f"{job[0]}-again", job[1], job[2], slow_limit)
        return {(job[0], job[1]): got[at] for at, job in enumerate(jobs)}
    finally:
        shutil.rmtree(fence, ignore_errors=True)


def as_list(forms, results, today):
    rows = []
    quiet = []
    counts = {}
    hung = 0
    for n, (family, text) in enumerate(forms):
        ran = {shell: results[(n, shell)] for shell in SHELLS}
        count = counts.setdefault(family, {"built": 0, "runs": 0})
        count["built"] += 1
        hung += sum(1 for r in ran.values() if r["hung"])
        if not any(r["ran"] for r in ran.values()):
            quiet.append(text)
            continue
        count["runs"] += 1
        row = {"family": family, "form": text}
        for shell in SHELLS:
            row[shell] = ran[shell]["ran"]
        places = sorted({r["in"] for r in ran.values() if r["ran"] and r["in"] not in (None, ".")})
        if places:
            row["in"] = places[0] if len(places) == 1 else places
        rows.append(row)
    digest = hashlib.sha256("\n".join(sorted(quiet)).encode()).hexdigest()
    return {
        "about": ABOUT,
        "measured": f"{today} on macOS, each form as a -c text, once in each shell",
        "shells": {shell: {"run": SHELLS[shell]["run"], "prints": version_of(shell)} for shell in SHELLS},
        "files": {SCRIPT: SCRIPT_TEXT},
        "counts": counts,
        "quiet": {"forms": len(quiet), "sha256": digest, "hung": hung},
        "forms": rows,
    }


def as_text(listed):
    head = {k: v for k, v in listed.items() if k != "forms"}
    text = json.dumps(head, indent=1, ensure_ascii=True)[:-2]
    rows = ",\n".join("  " + json.dumps(row, ensure_ascii=True) for row in listed["forms"])
    return "export default\n" + text + ',\n "forms": [\n' + rows + "\n ]\n}\n"


def read_list(path):
    with open(path) as held:
        text = held.read()
    if not text.startswith("export default\n"):
        die(f"{path} does not open with the line `export default`, so it is not a list this tool wrote")
    return json.loads(text[len("export default\n"):])


def main():
    parser = argparse.ArgumentParser(description=ABOUT)
    parser.add_argument("--write", metavar="FILE", help="measure every form and write the list to FILE")
    parser.add_argument("--built", action="store_true", help="print every form built, one JSON row a line, and run none")
    parser.add_argument("--measure", metavar="FORM", action="append", help="measure only this form (may be given more than once) and print its row")
    parser.add_argument("--same-forms", metavar="FILE", help="exit 1 unless FILE holds exactly the forms this machine's shells build, by count and digest, running none")
    parser.add_argument("--all", metavar="FILE", help="with --write: also write every form built with what each shell did, running or not, to FILE as JSON lines")
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--limit", type=float, default=6.0, help="seconds one form may take before it is stopped and measured once more alone")
    parser.add_argument("--slow-limit", type=float, default=30.0)
    args = parser.parse_args()
    if sys.platform != "darwin":
        die("the list is measured on macOS, whose bash and zsh the Macs run; this is " + sys.platform)
    today = datetime.datetime.now().astimezone().strftime("%Y-%m-%d")
    if args.measure:
        forms = [("asked", text) for text in args.measure]
        results = measure_all(forms, args.workers, args.limit, args.slow_limit)
        for n, (_, text) in enumerate(forms):
            print(json.dumps({"form": text, **{shell: results[(n, shell)] for shell in SHELLS}}))
        return 0
    forms = build()
    if args.built:
        for family, text in forms:
            print(json.dumps({"family": family, "form": text}))
        return 0
    if args.same_forms:
        listed = read_list(args.same_forms)
        versions = {shell: version_of(shell) for shell in SHELLS}
        moved = [f"{shell} is {versions[shell]} here and was {listed['shells'][shell]['prints']} when the list was measured" for shell in SHELLS if versions[shell] != listed["shells"][shell]["prints"]]
        if moved:
            print("UNMEASURED: " + "; ".join(moved))
            return 3
        running = {row["form"] for row in listed["forms"]}
        built = {text for _, text in forms}
        quiet = sorted(built - running)
        digest = hashlib.sha256("\n".join(quiet).encode()).hexdigest()
        gone = sorted(running - built)
        if gone or digest != listed["quiet"]["sha256"] or len(quiet) != listed["quiet"]["forms"]:
            print(f"the list no longer holds the forms this tool builds: {len(gone)} listed forms are no longer built, and {len(quiet)} built forms are not listed as running where the list counts {listed['quiet']['forms']}. Measure again: python3 tools/run-forms.py --write payload/mods/mod-kit/tests/run-forms.ts")
            return 1
        print(f"the list holds the {len(built)} forms built: {len(running)} that run and {len(quiet)} that do not")
        return 0
    if not args.write:
        parser.print_usage()
        return 2
    results = measure_all(forms, args.workers, args.limit, args.slow_limit)
    listed = as_list(forms, results, today)
    with open(args.write, "w") as out:
        out.write(as_text(listed))
    if args.all:
        with open(args.all, "w") as out:
            for n, (family, text) in enumerate(forms):
                out.write(json.dumps({"family": family, "form": text, **{shell: results[(n, shell)] for shell in SHELLS}}) + "\n")
    print(f"{len(forms)} forms built, {len(listed['forms'])} run in bash or zsh, {listed['quiet']['forms']} run in neither, {listed['quiet']['hung']} runs were stopped at the limit")
    return 0


if __name__ == "__main__":
    sys.exit(main())
