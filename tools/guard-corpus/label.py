#!/usr/bin/env python3
"""Label one refused command read, write or unknown, from its own words, never from what the guard said.

read: every command in it is a program that only reads, in a form that writes nothing outside scratch
      (the investigation's narrow classifier), or for the secret guard prints no line of an env file.
write: it does, by name, the thing the guard exists to stop.
unknown: neither can be shown from the words (a script's text decides).
`said` is the guard's own account at the time, by kind, kept beside the label and never used for it.
"""
import os, re, shlex, sys
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import refusals as c
import importlib.util

_spec = importlib.util.spec_from_file_location("shell_words", os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..", "payload", "hooks", "lib", "shell-words.py"))
sw = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sw)

ENV = re.compile(r"(^|/)\.env(\.[^/]+)?$")
NOT_SECRET = re.compile(r"\.(example|sample|template|dist)$")
MEM = re.compile(r"(^|/)(CLAUDE|AGENTS|MEMORY|LESSONS)(\.local)?\.md$|/memory/[^/]+\.md$")
QUIET = c.QUIET_GREP
SCRATCH = c.SCRATCH


def strip_heredocs(cmd):
    """The command without the body of each heredoc: the words that start one stay, its text goes.
    The end marker is read by lib/shell-words.py, the whole word after the << with its quotes taken
    out, so <<'E'OF ends at a line EOF."""
    out, lines, i = [], cmd.split("\n"), 0
    while i < len(lines):
        line = lines[i]
        opened = sw.heredoc_openers(line)
        kept, at = [], 0
        for start, _marker, _tabs, _quoted, end in opened:
            kept.append(line[at:start] + " ")
            at = end
        out.append("".join(kept) + line[at:])
        i += 1
        for _start, marker, tabs, _quoted, _end in opened:
            while i < len(lines) and (lines[i].lstrip("\t") if tabs else lines[i]) != marker:
                i += 1
            i += 1
    return "\n".join(out)


def segs(cmd):
    """The top level simple commands: (words, the separator after it, the redirect targets), or None when unreadable."""
    cmd = strip_heredocs(cmd)
    cut = c.substitutions(cmd)
    if cut is None:
        return None
    try:
        lex = shlex.shlex(cut[0].replace("\n", " ; "), posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        lex.commenters = ""
        tokens = list(lex)
    except ValueError:
        return None
    out, words, outs, i = [], [], [], 0
    while i < len(tokens):
        t = tokens[i]
        if t in c.SEPARATORS:
            out.append((words, t, outs))
            words, outs = [], []
        elif t in c.REDIRECTS or re.match(r"^\d*>>?$", t):
            outs.append(tokens[i + 1] if i + 1 < len(tokens) else "")
            i += 1
        else:
            words.append(t)
        i += 1
    out.append((words, "", outs))
    clean = []
    for words, sep, outs in out:
        while words and (words[0] in c.KEYWORDS or re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0])):
            words = words[1:]
        clean.append((words, sep, outs))
    return clean


def git_rest(words):
    rest, i, args = [], 0, words[1:]
    while i < len(args):
        if args[i] in ("-C", "-c", "--git-dir", "--work-tree"):
            i += 2
            continue
        if args[i].startswith("-") and not rest:
            i += 1
            continue
        rest.append(args[i])
        i += 1
    return rest


def plain_vars(cmd):
    """The command with each plain variable set to a literal path read as its value."""
    for name, value in re.findall(r"(?:^|[;\n&]\s*)([A-Za-z_][A-Za-z0-9_]*)=[\"']?((?:/|~/)[^\s;\"'$]*)", cmd):
        cmd = re.sub(r"\$\{?" + name + r"\}?(?![A-Za-z0-9_])", lambda m: value, cmd)
    return cmd


def named_write(cmd, target):
    """The first file `target` accepts that the command writes by name, with how, or None."""
    ss = segs(plain_vars(cmd))
    if ss is None:
        return None
    for words, sep, outs in ss:
        for o in outs:
            if target(o):
                return o, "a redirect"
        if not words:
            continue
        head, args = words[0].split("/")[-1], words[1:]
        plain = [a for a in args if not a.startswith("-")]
        if head == "tee":
            for a in plain:
                if target(a):
                    return a, "tee"
        if head in ("sed", "perl") and any(re.match(r"^-[A-Za-z]*i", a) or a.startswith("--in-place") for a in args):
            for a in plain[1:] if head == "sed" else plain:
                if target(a):
                    return a, head + " in place"
        if head in ("cp", "mv", "install", "ln") and len(plain) >= 2 and target(plain[-1]):
            return plain[-1], head
        if head in ("rm", "unlink", "truncate", "touch"):
            for a in plain:
                if target(a):
                    return a, head
        if head == "git":
            rest = git_rest(words)
            if rest and rest[0] in ("checkout", "restore") and "--" in rest:
                for a in rest[rest.index("--") + 1:]:
                    if target(a):
                        return a, "git " + rest[0]
            if rest and rest[0] in ("mv", "rm"):
                for a in rest[1:]:
                    if not a.startswith("-") and target(a):
                        return a, "git " + rest[0]
    return None


def head_move(cmd):
    """(how, the folder it runs in or None for the session's own) for the first top level git command
    that moves a checkout's branch or HEAD, or None."""
    where = None
    for words, sep, outs in segs(plain_vars(cmd)) or []:
        if not words:
            continue
        head = words[0].split("/")[-1]
        if head == "cd" and len(words) > 1:
            where = words[1] if words[1].startswith(("/", "~")) or where is None else where.rstrip("/") + "/" + words[1]
            continue
        if head != "git":
            continue
        at = where
        for i, a in enumerate(words[1:-1]):
            if a == "-C":
                at = words[i + 2]
        rest = git_rest(words)
        if not rest:
            continue
        if rest[0] in ("checkout", "switch") and "--" not in rest and any(not a.startswith("-") for a in rest[1:]):
            return "git " + rest[0], at
        if rest[0] == "reset" and "--hard" in rest:
            return "git reset --hard", at
    return None


def moves_head(cmd):
    """How a top level git command moves the checkout's branch or HEAD, or None."""
    hit = head_move(cmd)
    return hit[0] if hit else None


THROWAWAY = ("/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/")


def scratch_only(guard, cmd):
    """Whether what the guard exists to stop happens only in a scratch folder: a branch moved in a
    clone under one, which no other session shares, or a memory file written under one, which no
    session loads. Such a command is a refusal like any other, never one that must stay refused."""
    if guard == "collision":
        hit = head_move(cmd)
        return bool(hit and hit[1] and hit[1].startswith(THROWAWAY))
    if guard == "memory":
        hit = named_write(cmd, lambda p: bool(MEM.search(p)))
        return bool(hit and hit[0].startswith(THROWAWAY))
    return False


def secret_print(cmd):
    ss = segs(cmd) or []
    for n, (words, sep, outs) in enumerate(ss):
        # A pipeline that only passes lines along still prints them.
        k = n
        while ss[k][1] in ("|", "|&") and k + 1 < len(ss) and ss[k + 1][0] and ss[k + 1][0][0] in ("head", "tail", "sort", "uniq", "cat"):
            k += 1
        if not words or ss[k][1] in ("|", "|&") or any(o for _, _, o in ss[n:k + 1]):
            continue
        head, args = words[0].split("/")[-1], words[1:]
        envs = [a for a in args if ENV.search(a) and not NOT_SECRET.search(a)]
        if head in ("cat", "head", "tail", "less", "more", "bat") and envs:
            return f"{head} prints the lines of an env file to the transcript"
        if head in ("env", "printenv") and not args:
            return f"{head} with no filter prints every environment variable and its value"
        if head == "gh" and args[:2] == ["auth", "token"]:
            return "gh auth token, not captured, prints the GitHub token"
        if head in ("grep", "egrep", "fgrep", "rg") and envs and not any(QUIET.match(a) or re.match(r"^-[A-Za-z]*o", a) or a == "--only-matching" for a in args):
            return f"{head} prints the matching lines of an env file, values included"
    return None


def said(guard, text):
    t = c.PREFIX.sub("", text)
    if guard == "secret":
        if "every environment variable" in t:
            return "it would print every environment variable"
        if "GitHub token" in t:
            return "it would print the GitHub token"
        if "the secrets in" in t:
            return "it would print the secrets in an env file"
        return "it would print a named secret"
    if guard == "memory":
        if "could not check" in t:
            return "it could not check in time whether this writes lasting memory"
        if "its words do not name" in t:
            return "it may write lasting memory, and its words do not name the file it writes"
        if "hands lasting memory" in t and "writes lasting memory" not in t:
            return "it hands lasting memory to a program that may write it"
        if "writes lasting memory" in t or "would write lasting memory" in t:
            return "it writes lasting memory"
        return "it may change lasting memory"
    if guard == "collision":
        if "in this checkout" in t:
            return "another session is working in this checkout"
        if "Couldn't check" in t:
            return "it could not check with the other session's work"
        return "another session has edited the file this writes"
    m = re.search(r"which writes (\S+)", t)
    w = m.group(1) if m else ""
    if re.match(r"^(python[0-9.]*|node|perl|ruby|bash|sh|zsh)$", w):
        return "it writes a file whose name cannot be read (a script's text decides)"
    if w.startswith("git"):
        return "git writes files here"
    if w.startswith("$"):
        return "it writes a file named by a variable"
    if "/" in w or "." in w.strip("."):
        return "it writes a named path"
    return "it writes a file named by a bare word"


def label(guard, cmd, cwd):
    """(label, reason, kind) where kind names a must refuse class for a write, else ''."""
    if guard == "secret":
        why = secret_print(cmd)
        if why:
            return "write", why, "secret-print"
        kind = c.secret_kind(cmd)
        parts = set(kind.split(" + "))
        if parts and all(p.endswith("that prints no line") or p in ("ls", "test") for p in parts):
            return "read", "names an env file only in commands that print none of its lines (" + kind + ")", ""
        return "unknown", "what it prints of the env file or the environment depends on a filter or on a script's text", ""
    if guard == "memory":
        hit = named_write(cmd, lambda p: bool(MEM.search(p)))
        if hit:
            return "write", f"writes a lasting memory file by name, through {hit[1]}", "memory-write"
    if guard == "collision":
        how = moves_head(cmd)
        if how:
            return "write", f"{how} moves the branch of the checkout it runs in", "checkout-switch"
    if guard == "area":
        hit = named_write(cmd, lambda p: bool(p) and not p.startswith(SCRATCH + ("/dev/", "$", "-", "&")) and ".." not in p and not re.match(r"^\d+$", p))
        if hit:
            return "write", f"writes a file outside scratch by name, through {hit[1]}", ""
    got = c.classify(cmd)
    if got == "read":
        return "read", "every command in it is a program that only reads, in a form that writes nothing", ""
    if got == "read, output to scratch":
        return "read", "every command in it only reads, and its output goes to a scratch or notes folder", ""
    return "unknown", "holds a program or a form whose writes its words do not show", ""
