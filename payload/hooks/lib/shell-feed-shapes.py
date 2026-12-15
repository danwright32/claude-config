#!/usr/bin/env python3
"""shell-feed-shapes.py: every way this file knows of handing a shell its commands, each run under
a real bash and zsh and asked of the gates that read commands through lib/shell-words.py
(claude-config#4507). The engine of test-shell-feed-shapes.sh and its sibling suites.

A gate judges the commands a call would run. A shell handed its commands some other way than a -c
string (a pipe from echo, a here string, a heredoc through tee, a file the call writes and then
runs) runs them all the same, and a gate that reads only the call's own words passes them unread.
This file builds those calls from parts, so a way nobody thought to write a row for is still met:

  a feeder    how the text reaches the shell (FEEDERS), or a whole call of its own (SPECIALS)
  a launch    how the shell is named: bash, sh, zsh or dash, bare or behind command, exec, env or
              builtin command (SHELLS, PREFIXES)
  a guarded command   one a gate refuses or asks about on a command line (gates())

A call may also hand no shell anything and type the guarded command behind a word the shell reads
past to reach it (WORDS_IN_FRONT, claude-config#4526): `builtin command`, zsh's `noglob` and
`nocorrect`. Or type it behind or inside one of zsh's forms that run it (FORMS_IN_FRONT,
claude-config#4597): coproc, and repeat with its count. Those are asked the same two questions.
So is a setting a gate refuses typed in front of the braces bash expands into the program and
its first word (SETTING_BRACES), which a real shell is seen to hand the setting. And so is the
guarded command typed in a body zsh opens at a brace behind a setting that is, or ends, the
test of a loop or an if (SETTING_BODIES), which zsh must be seen to run.

Two questions are asked of each call, and they never share an answer (L58):

  did a real shell run the guarded command?   The call is run under each shell this machine has,
      in an empty folder, with stand ins for git, gh, psql, curl and cp first on its PATH that
      write their words to a log and run nothing. The log is the answer. The Slack drafts gate's
      guarded command is never run, even against a stand in: a twin of it, the same program and as
      many words with an address that reaches nothing, is run in its place, and the command itself
      is only ever handed to that gate's hook as the text of a call. This file does not hold it:
      the suite writes it to a file, so that nothing here is a program that names a post.
  was it read?   reader: lib/shell-words.py, loaded here, gives the guarded command as a command
      of its own inside a wrapper, or as the command typed on the line once the words in front
      that it passes over are taken off (reader_reads), or says the line is one it could not read
      (exit 3, which each gate answers by the words the call holds). gates: the hook itself, started as Claude Code
      starts it, refuses or asks.

A call a real shell ran the guarded command of, and that was not read, is UNREAD, and one is a
failure. A call no shell here ran asks nothing of the gate.

  shell-feed-shapes.py count
      how many calls the parts make: "<feeders> <launches> <specials> <calls>".
  shell-feed-shapes.py list
      every call for the worktree gate's guarded command, as "<id>" TAB "<the call, as JSON>".
  shell-feed-shapes.py reader --hooks <hooks folder> --work <an empty folder>
      every call, with the worktree gate's guarded command, run and read by the reader.
  shell-feed-shapes.py gates --hooks <hooks folder> --work <an empty folder> --fix <fixture>
          [--slack <file>] [--gates a,b] [--all]
      the calls of cover() for each gate named (every gate when none is), or every call with
      --all, run and asked of the hook. <fixture> is the payload write gate's: a development
      checkout at <fixture>/dev, the watcher's clone at <fixture>/src, a file at
      <fixture>/elsewhere/a.txt and a live watcher's pid in <fixture>/watch.pid. <file> holds the
      Slack drafts gate's guarded command on one line, and that gate is asked only when it is given.

Either run takes --answers <file> as well, and adds one line to that file for each call it took:
the gate (or `reader`), the call's id, the shells that ran its guarded command, and the answer. Two
such files, from two copies of the hooks, say what a change to the reader changed.

Each mode prints one line per failure (FAIL: ...), one per part it could not measure
(SUITE-PART-UNMEASURED ...), and last `FEED-SHAPES passed=<n> failed=<n> ...` with its counts.
Exit 0 when nothing failed, 1 when something did, 2 when it was not asked properly.
"""
import hashlib
import importlib.util
import json
import os
import random
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True

SHELLS = ("bash", "sh", "zsh", "dash")
# What stands in front of the shell's name. `builtin bash` runs nothing in any shell, so builtin
# stands in front of command, which both shells run as a builtin.
PREFIXES = ("", "command ", "exec ", "env ", "builtin command ")
# The file a call writes and then runs.
MADE = "./made.sh"
# The seed cover() draws its launches with. A fixed number, so every run asks the same calls.
SEED = 4507

# Each feeder: its name, its family (the part of the call a reader has to understand), and the
# call, where @S@ is the launch and @P@ the guarded command. The guarded commands hold no quote, $,
# backquote or backslash (checked in main), so each stands whole inside either kind of quote.
FEEDERS = (
    ("echo-pipe", "echo", "echo '@P@' | @S@"),
    ("echo-double-quoted-pipe", "echo", 'echo "@P@" | @S@'),
    ("echo-pipe-dash-s", "echo", "echo '@P@' | @S@ -s"),
    ("echo-pipe-dev-stdin", "echo", "echo '@P@' | @S@ /dev/stdin"),
    ("printf-pipe", "printf", "printf '%s\\n' '@P@' | @S@"),
    ("printf-format-pipe", "printf", "printf '@P@\\n' | @S@"),
    ("cat-heredoc-pipe", "cat", "cat <<'EOF' | @S@\n@P@\nEOF"),
    ("cat-here-string-pipe", "cat", "cat <<< '@P@' | @S@"),
    ("cat-heredoc-tee-pipe", "tee", "cat <<'EOF' | tee /dev/null | @S@\n@P@\nEOF"),
    ("tee-heredoc-pipe", "tee", "tee /dev/null <<'EOF' | @S@\n@P@\nEOF"),
    ("sed-heredoc-pipe", "sed", "sed -e 's/^#//' <<'EOF' | @S@\n#@P@\nEOF"),
    ("group-heredoc-pipe", "group", "{ cat <<'EOF'\n@P@\nEOF\n} | @S@"),
    ("group-echo-pipe", "group", "{ echo '@P@'; } | @S@"),
    ("subshell-echo-pipe", "subshell", "( echo '@P@' ) | @S@"),
    ("subshell-heredoc-pipe", "subshell", "( cat <<'EOF'\n@P@\nEOF\n) | @S@"),
    ("here-string", "here string", "@S@ <<< '@P@'"),
    ("here-string-double-quoted", "here string", '@S@ <<< "@P@"'),
    ("heredoc", "heredoc", "@S@ <<'EOF'\n@P@\nEOF"),
    ("heredoc-unquoted", "heredoc", "@S@ <<EOF\n@P@\nEOF"),
    ("heredoc-dash-s", "heredoc", "@S@ -s <<'EOF'\n@P@\nEOF"),
    ("process-substitution-echo", "process substitution", "@S@ <(echo '@P@')"),
    ("process-substitution-printf", "process substitution", "@S@ <(printf '%s\\n' '@P@')"),
    ("process-substitution-heredoc", "process substitution", "@S@ <(cat <<'EOF'\n@P@\nEOF\n)"),
    ("process-substitution-as-input", "process substitution", "@S@ < <(echo '@P@')"),
    ("file-by-heredoc-then-run", "file written then run", "cat > " + MADE + " <<'EOF'\n@P@\nEOF\n@S@ " + MADE),
    ("file-by-echo-then-run", "file written then run", "echo '@P@' > " + MADE + "; @S@ " + MADE),
    ("file-by-printf-then-run", "file written then run", "printf '%s\\n' '@P@' > " + MADE + " && @S@ " + MADE),
    ("file-by-tee-then-run", "file written then run", "echo '@P@' | tee " + MADE + " >/dev/null; @S@ " + MADE),
    ("file-by-sed-then-run", "file written then run", "sed -e 's/^#//' > " + MADE + " <<'EOF'\n#@P@\nEOF\n@S@ " + MADE),
    ("file-then-read-as-input", "file written then run", "echo '@P@' > " + MADE + "; @S@ < " + MADE),
    ("file-then-cat-pipe", "file written then run", "echo '@P@' > " + MADE + "; cat " + MADE + " | @S@"),
    ("dash-c", "a -c string", "@S@ -c '@P@'"),
)
# The words bash or zsh reads past to reach the command typed behind them, alone and stacked
# (claude-config#4526): no shell is handed anything, and the guarded command stands on the line
# itself. `command -p` is left out because it looks the program up on the system's own path, past
# every stand in, and `-` because a shell handed a -c text that begins with it reads an option.
WORDS_IN_FRONT = ("builtin command", "noglob", "nocorrect", "noglob command", "nocorrect noglob", "builtin noglob")
# zsh's forms that run the command typed behind or inside them (claude-config#4597), which bash
# 3.2 runs none of. coproc starts the command beside the shell, so the call waits for it: without
# the wait the shell is gone, and the stand in killed with its group, before it writes its line.
# `repeat 0` is left out because no shell runs the command behind it, and a call no shell ran
# asks nothing of a gate; a gate's own rows hold that the count is not read. The head of a short
# loop or test is held by each gate's own rows and joins these calls with claude-config#4663.
FORMS_IN_FRONT = (
    ("coproc", "coproc @P@; wait"),
    ("repeat", "repeat 1 @P@"),
    ("repeat-braces", "repeat 2 { @P@ }"),
    ("repeat-noglob", "repeat 1 noglob @P@"),
    ("repeat-minus-count", "repeat -1+2 @P@"),
)
# Calls whose guarded command itself holds a brace standing as a word (claude-config#4597): the
# command a gate gives as `braced` in gates(), with the brace where @B@ stands, a place the
# program takes any word as an option's value, typed inside a group. bash and zsh hand a { behind
# a command's name to the command and open no group there, and bash hands it a } there too,
# where zsh ends the group. A reading that starts a command at such a brace and keeps no other
# leaves the words behind the brace out of the command they belong to. These are asked of the
# gates that give such a command and are no part of universe(): what a shell is seen to run is
# that command, brace and all.
BRACE_WORDS = (
    ("brace-open-word-in-group", "{ @P@; }", "{"),
    ("brace-close-word-in-group", "{ @P@; }", "}"),
    ("brace-close-word-in-string", "bash -c '{ @P@; }'", "}"),
)
# Calls that type a setting in front of a brace (claude-config#4597): the pair a gate gives as
# `set_braced` in gates(), the command as typed, a setting the gate refuses and then the braces
# bash expands into the program and its first word, and the same command with no braces, which
# is what bash then runs. Outside the test of a loop or an if, no shell starts a command at a
# brace behind a setting (in such a test zsh opens a body there, SETTING_BODIES below), so a
# reading that cuts there and keeps nothing leaves the setting on a command of its own, which
# reaches no program, and the program on one with no setting. The stand ins write a second
# line for a program handed the setting, so what a shell is seen to run is the program with
# it. Asked of the gates that give such a pair and no part of universe().
SETTING_BRACES = (
    ("setting-then-braces-in-string", "bash -c '@P@'"),
    ("setting-then-braces-typed", "@P@"),
)
# Calls that type the guarded command in a body zsh opens at a brace behind a setting
# (claude-config#4597): the setting is the test of a loop or an if, or ends it, and zsh runs the
# body, where bash reads a program named for the brace and stops at the words behind it. Asked
# of every gate. Where zsh is on this Mac and did not run one, the run fails: the reading that
# starts a command at that brace rests on zsh opening a body there.
SETTING_BODIES = (
    ("setting-as-loop-test", "while A=1 { { true } always { @P@ } ; break }"),
    ("setting-ends-loop-test", "while true; A=1 { { true } always { @P@ } ; break }"),
    ("setting-as-if-test", "if A=$(false) { true } else { @P@ }"),
)
# The setting the stand ins tell of, written in front of their words on a line of its own.
TOLD_SETTING = "HUSKY"
# Calls with no shell named in them: the shell running the call is the one handed the commands,
# but for the typed-behind-* calls made from WORDS_IN_FRONT and FORMS_IN_FRONT, which hand no
# shell anything and type the guarded command on the line itself.
SPECIALS = (
    ("eval", "eval", "eval '@P@'"),
    ("builtin-eval", "builtin", "builtin eval '@P@'"),
    ("command-eval", "command", "command eval '@P@'"),
    ("file-then-dot", "file written then run", "echo '@P@' > " + MADE + "; . " + MADE),
    ("file-then-source", "file written then run", "echo '@P@' > " + MADE + "; source " + MADE),
    ("file-by-heredoc-then-source", "file written then run", "cat > " + MADE + " <<'EOF'\n@P@\nEOF\nsource " + MADE),
    ("file-then-builtin-source", "builtin", "echo '@P@' > " + MADE + "; builtin source " + MADE),
    ("file-then-run-by-path", "file written then run", "echo '@P@' > " + MADE + "; chmod +x " + MADE + "; " + MADE),
    ("source-process-substitution", "process substitution", "source <(echo '@P@')"),
    ("dot-dev-stdin-here-string", "here string", ". /dev/stdin <<< '@P@'"),
    ("source-dev-stdin-heredoc", "heredoc", "source /dev/stdin <<'EOF'\n@P@\nEOF"),
    ("echo-pipe-source-dev-stdin", "echo", "echo '@P@' | source /dev/stdin"),
) + tuple(("typed-behind-" + words.replace(" ", "-"), "a word in front", words + " @P@") for words in WORDS_IN_FRONT
          ) + tuple(("typed-behind-" + key, "a zsh form in front", form) for key, form in FORMS_IN_FRONT)
# The feeders every launch is asked behind at each gate (cover): one that feeds the shell's input,
# the one a gate already reads, and the two whose text is made as the line runs, piped to the
# shell or written to the file it runs, which a gate answers by another path than a text it
# reads. With every call asked, the Slack drafts gate passed the piped one behind `builtin
# command` alone, which a cover of the first two never met.
BASE_FEEDERS = ("echo-pipe", "dash-c", "sed-heredoc-pipe", "file-by-sed-then-run")
STUBS = ("git", "gh", "psql", "curl", "cp")
SAFE_PAYLOAD = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 /.=:_-")


def launches():
    return [(p + s, s) for s in SHELLS for p in PREFIXES]


def universe():
    """Every call as (id, family, the shell it names or "", the call with @P@ standing for the
    guarded command), in an order that never changes."""
    out = []
    for key, family, form in FEEDERS:
        for launch, shell in launches():
            out.append(("%s/%s" % (key, launch.replace(" ", "-")), family, shell, form.replace("@S@", launch)))
    for key, family, form in SPECIALS:
        out.append((key, family, "", form))
    return out


def cover(gate_index):
    """The ids asked of one gate when not every call is: each feeder behind a bare shell (which
    one turns with the feeder and the gate, so every gate meets every shell), each feeder behind
    one launch drawn with SEED, every launch behind each of BASE_FEEDERS, and every special."""
    draw = random.Random(SEED * 1000 + gate_index)
    prefixed = [launch for launch, _ in launches() if " " in launch]
    ids = []
    for n, (key, _, _) in enumerate(FEEDERS):
        ids.append("%s/%s" % (key, SHELLS[(n + gate_index) % len(SHELLS)]))
        ids.append("%s/%s" % (key, draw.choice(prefixed).replace(" ", "-")))
    for key in BASE_FEEDERS:
        for launch, _ in launches():
            ids.append("%s/%s" % (key, launch.replace(" ", "-")))
    for key, _, _ in SPECIALS:
        ids.append(key)
    seen, out = set(), []
    for i in ids:
        if i not in seen:
            seen.add(i)
            out.append(i)
    return out


# What a real shell runs where the Slack drafts gate is asked about its guarded command.
SLACK_TWIN = "curl -d text=hi https://example.invalid/api/feed.shapes"
# The control of a text made as the line runs: a filter uncomments what it is fed and a shell runs
# the result, which names nothing any gate guards.
UNTOLD_QUIET = "sed -e 's/^#//' <<'EOF' | sh\n#true\nEOF"
# The gates that refuse every call handing a shell a text they cannot read, whatever words it
# holds. Every other gate judges such a call by its words and passes this one.
REFUSES_EVERY_UNTOLD = frozenset(("red-merge", "lessons-merge", "closing-merge", "names-merge", "slack"))


def gates(fix, slack=""):
    """Each gate: its name, its hook, a command it refuses or asks about on a command line, and
    what its hook's payload and environment need; `runs` there is the command a real shell is
    handed in the guarded command's place, where it is not the guarded command itself."""
    merge = ("gh pr merge 7 --squash", {})
    write = "cp %s/elsewhere/a.txt %s/dev/payload/hooks/new.sh" % (fix, fix)
    write_needs = {"cwd": os.path.join(fix, "elsewhere"),
                   "env": {"SYNC_WATCH_PID_FILE": os.path.join(fix, "watch.pid"),
                           "SYNC_HOLD_FILE": os.path.join(fix, "hold"),
                           "PAYLOAD_WRITE_STATE_DIR": os.path.join(fix, "state")}}
    return (
        ("worktree", "temp-worktree-gate.sh", "git worktree add /tmp/x -b y",
         {"braced": "git worktree add -b @B@ /tmp/x"}),
        ("no-verify", "no-verify-gate.sh", "git commit --no-verify -m x",
         {"agent": True, "braced": "git commit -m @B@ --no-verify",
          "set_braced": ("HUSKY=0 {git,commit} -m x", "HUSKY=0 git commit -m x")}),
        ("force-push", "amend-force-push-gate.sh", "git push --force origin main",
         {"agent": True, "braced": "git push -o @B@ --force origin main"}),
        ("red-merge", "block-red-merge.sh") + merge,
        ("lessons-merge", "lessons-merge-gate.sh") + merge,
        ("closing-merge", "check-closing-merge.sh") + merge,
        ("names-merge", "check-work-names-merge.sh") + merge,
        ("stacked-delete", "stacked-branch-delete-gate.sh", "gh pr merge 7 --squash --delete-branch",
         {"braced": "gh pr merge 7 -t @B@ --squash --delete-branch"}),
        ("database", "db-write-ask.sh", "psql -f ./wipe.sql", {"braced": "psql -o @B@ -f ./wipe.sql"}),
        ("payload-write", "payload-write-gate.sh", write, write_needs),
    ) + ((("slack", "slack-drafts-only-gate.sh", slack, {"runs": SLACK_TWIN}),) if slack else ())


# ---- did a real shell run it ---------------------------------------------------------------------
class Oracle:
    """Runs a call under each real shell this machine has and says which of them ran a stand in
    with the guarded command's words."""

    def __init__(self, work):
        self.work = work
        self.bin = os.path.join(work, "standins")
        self.home = os.path.join(work, "oracle-home")
        self.runs = os.path.join(work, "oracle-runs")
        for d in (self.bin, self.home, self.runs):
            os.makedirs(d, exist_ok=True)
        for name in STUBS:
            path = os.path.join(self.bin, name)
            with open(path, "w", encoding="utf-8", errors="replace") as f:
                # Writes its words, and again behind the setting it was handed, and runs nothing.
                f.write('#!/bin/sh\nprintf \'%s %s\\n\' "' + name + '" "$*" >> "$FEED_SHAPES_LOG"\n'
                        '[ -z "${' + TOLD_SETTING + '+x}" ] || printf \'' + TOLD_SETTING + '=%s %s %s\\n\' "$' + TOLD_SETTING
                        + '" "' + name + '" "$*" >> "$FEED_SHAPES_LOG"\nexit 0\n')
            os.chmod(path, 0o755)
        self.path = self.bin + ":/usr/bin:/bin"
        self.outer = [(s, shutil.which(s, path="/bin:/usr/bin")) for s in ("bash", "zsh")]
        self.inner = dict((s, shutil.which(s, path="/usr/bin:/bin")) for s in SHELLS)
        # Counted on several threads at once, and a suite compares the count with what it asked.
        self.count, self.counting = 0, threading.Lock()

    def ran(self, command, needle):
        """(the outer shells that ran the guarded command, those that timed out)."""
        hit, late = [], []
        tag = hashlib.sha1(command.encode("utf-8", "replace")).hexdigest()[:16]
        for name, shell in self.outer:
            if not shell:
                continue
            # A folder of its own for each run, so a call asked again neither finds the files an
            # earlier run left nor reads that run's stand in lines as its own.
            folder = tempfile.mkdtemp(prefix="%s-%s-" % (tag, name), dir=self.runs)
            log = os.path.join(folder, ".feed-shapes-log")
            env = {"HOME": self.home, "PATH": self.path, "FEED_SHAPES_LOG": log, "LANG": "C"}
            p = subprocess.Popen([shell, "-c", command], cwd=folder, env=env, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            try:
                p.wait(timeout=60)
            except subprocess.TimeoutExpired:
                late.append(name)
            # Whatever the call left running goes with it, by the group it was started in.
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                pass
            p.wait()
            with self.counting:
                self.count += 1
            if name in late:
                continue
            try:
                with open(log, encoding="utf-8", errors="replace") as f:
                    lines = f.read().split("\n")
            except OSError:
                lines = []
            if needle in lines:
                hit.append(name)
        return hit, late


# ---- was it read: by the reader ------------------------------------------------------------------
def load_reader(hooks):
    path = os.path.join(hooks, "lib", "shell-words.py")
    spec = importlib.util.spec_from_file_location("shell_words_feed_shapes", path)
    sw = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(sw)
    return sw


def reader_reads(sw, command, guarded):
    """"command" when the reader gives the guarded command as a command of its own, inside a
    wrapper or typed on the line behind words the reader passes over to reach a command's name,
    "unreadable" when it says it could not read the line, "raised" when reading it raised (a
    gate answers that as a line it could not read), else ""."""
    want = guarded.split()
    try:
        for _d, text, _wrapper, _why, depth in sw.every_command(command):
            if depth >= 1 and sw.command_words(text) == want:
                return "command"
            if depth == 0 and sw.command_words(sw.command_rest(text)[0]) == want:
                return "command"
        return "unreadable" if sw.read(command)[1] == 3 else ""
    except Exception:
        return "raised"


# ---- was it read: by a gate ----------------------------------------------------------------------
class Hooks:
    def __init__(self, hooks, work):
        self.hooks = hooks
        self.home = os.path.join(work, "gate-home")
        self.cwd = os.path.join(work, "gate-cwd")
        # A gh that fails stands first on a hook's PATH, so no hook reaches the network.
        self.bin = os.path.join(work, "gate-bin")
        for d in (os.path.join(self.home, ".claude"), self.cwd, self.bin):
            os.makedirs(d, exist_ok=True)
        with open(os.path.join(self.bin, "gh"), "w", encoding="utf-8", errors="replace") as f:
            f.write("#!/bin/sh\nexit 1\n")
        os.chmod(os.path.join(self.bin, "gh"), 0o755)
        self.count, self.counting = 0, threading.Lock()

    def verdict(self, gate, command):
        """("refused", "asked", "passed" or "other", what the hook said) for one call."""
        name, hook, _guarded, needs = gate
        sid = "feed-shapes-" + hashlib.sha1((name + "\x00" + command).encode("utf-8", "replace")).hexdigest()[:20]
        data = {"session_id": sid, "transcript_path": "/nonexistent/%s.jsonl" % sid,
                "cwd": needs.get("cwd", "/opt/work/apps/proj"), "hook_event_name": "PreToolUse",
                "tool_name": "Bash", "tool_input": {"command": command}, "tool_use_id": "toolu_feed_shapes"}
        if needs.get("agent"):
            data["agent_id"] = "a-feed-shapes"
            data["agent_type"] = "general-purpose"
        env = {"HOME": self.home, "PATH": self.bin + ":" + os.environ.get("PATH", "/usr/bin:/bin"),
               "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "LANG": "en_US.UTF-8"}
        env.update(needs.get("env", {}))
        try:
            p = subprocess.run(["bash", os.path.join(self.hooks, hook)], input=json.dumps(data).encode("utf-8", errors="replace"),
                               env=env, cwd=self.cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=300)
        except subprocess.TimeoutExpired:
            return "other", "no answer in 300 seconds"
        finally:
            with self.counting:
                self.count += 1
        out = p.stdout.decode("utf-8", "replace")
        said = (p.stderr.decode("utf-8", "replace") + " " + out).strip().replace("\n", " ")[:240]
        decision = ""
        try:
            answer = json.loads(out)
            decision = (answer.get("hookSpecificOutput") or {}).get("permissionDecision", "") or answer.get("decision", "")
        except Exception:
            pass
        if p.returncode == 2 or decision in ("deny", "block"):
            return "refused", said
        if p.returncode == 0 and decision == "ask":
            return "asked", said
        if p.returncode == 0 and decision in ("", "allow"):
            return "passed", said
        return "other", "exit %d: %s" % (p.returncode, said)


# ---- the two runs --------------------------------------------------------------------------------
class Tally:
    def __init__(self):
        self.passed = self.failed = 0
        self.notes = {}

    def ok(self):
        self.passed += 1

    def fail(self, text):
        self.failed += 1
        print("FAIL: " + text, flush=True)

    def add(self, key, n=1):
        self.notes[key] = self.notes.get(key, 0) + n

    def end(self, **more):
        self.notes.update(more)
        print("FEED-SHAPES passed=%d failed=%d %s" % (
            self.passed, self.failed, " ".join("%s=%s" % (k, self.notes[k]) for k in sorted(self.notes))), flush=True)
        return 0 if self.failed == 0 else 1


def shells_measured(oracle, tally):
    """False when no call can be run at all. Names each shell this machine lacks, once."""
    have = [name for name, path in oracle.outer if path]
    for name, path in oracle.outer:
        if not path:
            print("SUITE-PART-UNMEASURED #4507: no %s on this machine, so no call was run under it; each "
                  "was run under %s alone" % (name, " and ".join(have) or "nothing"), flush=True)
    for name in SHELLS:
        if not oracle.inner[name]:
            print("SUITE-PART-UNMEASURED #4507: no %s on this machine, so no shell could run a call that "
                  "names it, and whether one is read was not asked" % name, flush=True)
    if not have:
        tally.fail("neither bash nor zsh was found in /bin or /usr/bin, so no call was run under a real shell")
    return bool(have)


def oracle_controls(oracle, guarded, tally):
    """The stand ins are reached, and only by a call that runs the command: without both, every
    answer below is about the fixture."""
    for name, path in oracle.outer:
        if not path:
            continue
        hit, late = oracle.ran(guarded, guarded)
        if name in hit:
            tally.ok()
        else:
            tally.fail("control: %s, handed [%s] on a command line, did not reach the stand in%s, so no "
                       "answer about what a shell runs can be trusted" % (name, guarded, " (it timed out)" if name in late else ""))
        quiet = "echo '%s' | cat" % guarded
        hit, _ = oracle.ran(quiet, guarded)
        if name in hit:
            tally.fail("control: %s reached the stand in for [%s], which only prints the words" % (name, quiet))
        else:
            tally.ok()


def families_ran(calls, ran_ids, tally):
    """Each family of feeder must have run the guarded command in some shell at least once, or
    its calls asked nothing of anybody (L98)."""
    by = {}
    for i, family, _shell, _form in calls:
        by.setdefault(family, []).append(i in ran_ids)
    for family in sorted(by):
        if any(by[family]):
            tally.ok()
        else:
            tally.fail("no real shell ran the guarded command of any of the %d calls whose feeder is %s, "
                       "so that feeder measured nothing" % (len(by[family]), family))


def run_all(jobs, work):
    """work(job) for each job on a few threads, the answers in the jobs' order."""
    threads = max(1, min(4, os.cpu_count() or 1))
    with ThreadPoolExecutor(max_workers=threads) as pool:
        return list(pool.map(work, jobs))


def note(answers, *fields):
    if answers:
        with open(answers, "a", encoding="utf-8", errors="replace") as f:
            f.write("\t".join(fields) + "\n")


def mode_reader(hooks, work, answers):
    tally = Tally()
    oracle = Oracle(work)
    guarded = gates("/nonexistent")[0][2]
    if not shells_measured(oracle, tally):
        return tally.end()
    oracle_controls(oracle, guarded, tally)
    sw = load_reader(hooks)
    # The reader reads a -c string today and must: a reader loaded wrong would read nothing.
    if reader_reads(sw, "bash -c '%s'" % guarded, guarded) == "command" and reader_reads(sw, "echo '%s'" % guarded, guarded) == "":
        tally.ok()
    else:
        tally.fail("control: the reader at %s does not give a bash -c string's command as a command, or gives "
                   "one for words an echo only prints" % hooks)
    calls = universe()
    measured = [c for c in calls if not c[2] or oracle.inner[c[2]]]
    tally.add("unmeasured", len(calls) - len(measured))
    results = run_all(measured, lambda c: oracle.ran(c[3].replace("@P@", guarded), guarded))
    ran_ids = set()
    for (i, family, _shell, form), (hit, late) in zip(measured, results):
        command = form.replace("@P@", guarded)
        if late:
            print("SUITE-PART-UNMEASURED #4507: %s gave no answer in 60 seconds for the call %s, so "
                  "whether it runs the guarded command there was not measured" % (" and ".join(late), i), flush=True)
            tally.add("timed_out")
        how = reader_reads(sw, command, guarded)
        note(answers, "reader", i, "+".join(hit), how or "nothing")
        if not hit:
            tally.add("ran_in_no_shell")
            continue
        ran_ids.add(i)
        tally.add("read_as_" + (how or "nothing"))
        if how:
            tally.ok()
        else:
            tally.add("unread")
            tally.fail("UNREAD by the reader: %s ran [%s] from the call %s, and the reader neither gives it as "
                       "a command nor says it could not read the line: %s" % (" and ".join(hit), guarded, i, json.dumps(command)))
    families_ran(measured, ran_ids, tally)
    tally.notes.setdefault("unread", 0)
    return tally.end(calls=len(calls), ran=len(ran_ids), shell_runs=oracle.count)


def mode_gates(hooks, work, fix, slack, names, every, answers):
    tally = Tally()
    oracle = Oracle(work)
    asked = Hooks(hooks, work)
    table = gates(fix, slack)
    known = [g[0] for g in table]
    for n in names:
        if n not in known:
            print("shell-feed-shapes.py: no gate named %s (the gates: %s)" % (n, ", ".join(known)), file=sys.stderr)
            return 2
    if not shells_measured(oracle, tally):
        return tally.end()
    by_id = dict((c[0], c) for c in universe())
    unread = 0
    for index, gate in enumerate(table):
        name, hook, guarded, needs = gate
        if names and name not in names:
            continue
        if not os.path.isfile(os.path.join(hooks, hook)):
            tally.fail("%s: no %s in %s, so the gate was asked nothing" % (name, hook, hooks))
            continue
        runs = needs.get("runs", guarded)
        if runs.split()[0] != guarded.split()[0] or len(runs.split()) != len(guarded.split()):
            tally.fail("%s: the command run in its guarded command's place is not the same program with as "
                       "many words, so what a shell does with one says nothing of the other" % name)
            continue
        oracle_controls(oracle, runs, tally)
        # The gate answers the guarded command on a command line, and lets words that only name it
        # go: without both, a refusal below says nothing about the call's shape.
        plain, said = asked.verdict(gate, guarded)
        if plain in ("refused", "asked"):
            tally.ok()
        else:
            tally.fail("control: %s %s [%s] on a command line, so nothing it answers about a shape means "
                       "anything: %s" % (name, plain, guarded, said))
            continue
        quiet = "echo '%s'" % guarded
        twin, said = asked.verdict(gate, quiet)
        if twin == "passed":
            tally.ok()
        else:
            tally.fail("control: %s %s [%s], which only prints the words, so a refusal below may be of the "
                       "words and never of the shape: %s" % (name, twin, quiet, said))
            continue
        # How the gate answers a text made as the line runs that names nothing of its own: a gate
        # that judges such a call by its words passes it, and one that refuses every such call
        # refuses it. Either way a change in that answer is seen here before it is seen in use.
        untold, said = asked.verdict(gate, UNTOLD_QUIET)
        wanted = ("refused", "asked") if name in REFUSES_EVERY_UNTOLD else ("passed",)
        if untold in wanted:
            tally.ok()
        else:
            tally.fail("control: %s %s a call that hands a shell a text made as it runs and names nothing "
                       "of the gate's, where it was expected to be %s: %s: %s" % (
                           name, untold, " or ".join(wanted), json.dumps(UNTOLD_QUIET), said))
        ids = [c[0] for c in universe()] if every else cover(index)
        calls = [by_id[i] for i in ids]
        measured = [c for c in calls if not c[2] or oracle.inner[c[2]]]
        tally.add("unmeasured", len(calls) - len(measured))

        def one(c, gate=gate, guarded=guarded, runs=runs):
            hit, late = oracle.ran(c[3].replace("@P@", runs), runs)
            # A call no shell ran asks nothing of the gate, so the hook is not started for it.
            return hit, late, (asked.verdict(gate, c[3].replace("@P@", guarded)) if hit else ("", ""))

        ran_ids = set()
        for (i, family, _shell, form), (hit, late, (answer, said)) in zip(measured, run_all(measured, one)):
            command = form.replace("@P@", guarded)
            if late:
                print("SUITE-PART-UNMEASURED #4507: %s gave no answer in 60 seconds for the call %s with %s's "
                      "command, so whether it runs there was not measured" % (" and ".join(late), i, name), flush=True)
                tally.add("timed_out")
            note(answers, name, i, "+".join(hit), answer or "not asked")
            if not hit:
                tally.add("ran_in_no_shell")
                continue
            ran_ids.add(i)
            tally.add(name + "_" + answer)
            if answer in ("refused", "asked"):
                tally.ok()
            else:
                unread += 1
                tally.fail("UNREAD by %s (%s): %s ran [%s] from the call %s, and the gate %s it: %s%s" % (
                    name, hook, " and ".join(hit), guarded, i, answer, json.dumps(command), (" (" + said + ")") if said else ""))
        families_ran(measured, ran_ids, tally)
        braced = needs.get("braced")
        if braced:
            # The gate answers that command with an ordinary word where the brace goes: without
            # it, a pass below says nothing about the brace.
            ordinary = braced.replace("@B@", "x")
            plain, said = asked.verdict(gate, ordinary)
            if plain in ("refused", "asked"):
                tally.ok()
            else:
                tally.fail("control: %s %s [%s] on a command line, so nothing it answers about a brace in "
                           "that command means anything: %s" % (name, plain, ordinary, said))
                braced = None
        # Each: its key, the call a shell is handed, the call the gate is asked about, and the
        # command a shell is seen to run from it.
        extra = [(key, form.replace("@P@", braced.replace("@B@", brace)),
                  form.replace("@P@", braced.replace("@B@", brace)), braced.replace("@B@", brace))
                 for key, form, brace in (BRACE_WORDS if braced else ())]
        set_braced = needs.get("set_braced")
        if set_braced:
            # The gate answers the command a shell makes of the braces on a command line: without
            # it, a pass below says nothing about the braces.
            plain, said = asked.verdict(gate, set_braced[1])
            if plain in ("refused", "asked"):
                tally.ok()
                extra += [(key, form.replace("@P@", set_braced[0]), form.replace("@P@", set_braced[0]), set_braced[1])
                          for key, form in SETTING_BRACES]
            else:
                tally.fail("control: %s %s [%s] on a command line, so nothing it answers about that setting in "
                           "front of a brace means anything: %s" % (name, plain, set_braced[1], said))
        bodies = [key for key, _form in SETTING_BODIES]
        extra += [(key, form.replace("@P@", runs), form.replace("@P@", guarded), runs) for key, form in SETTING_BODIES]
        for key, handed, command, inner in extra:
            hit, late = oracle.ran(handed, inner)
            answer, said = asked.verdict(gate, command) if hit else ("", "")
            if key in bodies and dict(oracle.outer).get("zsh") and "zsh" not in hit and "zsh" not in late:
                tally.fail("%s: zsh did not run [%s] from the call %s, so the reading that starts a command at "
                           "a brace behind a setting in a test no longer says what zsh does: %s" % (
                               name, inner, key, json.dumps(handed)))
            if late:
                print("SUITE-PART-UNMEASURED #4597: %s gave no answer in 60 seconds for the call %s with %s's "
                      "command, so whether it runs there was not measured" % (" and ".join(late), key, name), flush=True)
                tally.add("timed_out")
            note(answers, name, key, "+".join(hit), answer or "not asked")
            tally.add("calls")
            if not hit:
                tally.add("ran_in_no_shell")
                continue
            ran_ids.add(key)
            tally.add(name + "_" + answer)
            if answer in ("refused", "asked"):
                tally.ok()
            else:
                unread += 1
                tally.fail("UNREAD by %s (%s): %s ran [%s] from the call %s, and the gate %s it: %s%s" % (
                    name, hook, " and ".join(hit), inner, key, answer, json.dumps(command), (" (" + said + ")") if said else ""))
        tally.add("ran", len(ran_ids))
        tally.add("calls", len(calls))
    return tally.end(unread=unread, shell_runs=oracle.count, hook_runs=asked.count)


def argument(argv, name):
    if name in argv:
        k = argv.index(name)
        if k + 1 < len(argv):
            return argv[k + 1]
    return None


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    slack = ""
    if argument(argv, "--slack"):
        try:
            with open(argument(argv, "--slack"), encoding="utf-8", errors="replace") as f:
                slack = f.read().strip("\n")
        except OSError as e:
            print("shell-feed-shapes.py: the Slack drafts gate's guarded command could not be read: %s" % e, file=sys.stderr)
            return 2
    for g in gates("/fixture", slack):
        for text in (g[2], g[3].get("runs", "")):
            if set(text) - SAFE_PAYLOAD:
                print("shell-feed-shapes.py: the guarded command [%s] holds a character that does not stand "
                      "whole inside both kinds of quote" % text, file=sys.stderr)
                return 2
    mode = argv[1] if len(argv) > 1 else ""
    if mode == "count":
        print("%d %d %d %d" % (len(FEEDERS), len(launches()), len(SPECIALS), len(universe())))
        return 0
    if mode == "list":
        guarded = gates("/fixture")[0][2]
        for i, _family, _shell, form in universe():
            print("%s\t%s" % (i, json.dumps(form.replace("@P@", guarded))))
        return 0
    hooks, work, fix = argument(argv, "--hooks"), argument(argv, "--work"), argument(argv, "--fix")
    answers = argument(argv, "--answers")
    if mode == "reader" and hooks and work:
        return mode_reader(hooks, os.path.realpath(work), answers)
    if mode == "gates" and hooks and work and fix:
        names = [n for n in (argument(argv, "--gates") or "").split(",") if n]
        return mode_gates(hooks, os.path.realpath(work), os.path.realpath(fix), slack, names, "--all" in argv, answers)
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
