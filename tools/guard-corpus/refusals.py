#!/usr/bin/env python3
"""Count the Bash commands four guards refused or held in the last 30 days of transcripts (#5329).

    /usr/bin/python3 -I refusals.py                 tallies for every guard
    /usr/bin/python3 -I refusals.py list <guard> <class> [from] [to]   the commands of one class

Reads every transcript under ~/.claude/projects changed in the last 31 days, keeps only
conversation records (this checkout's payload/hooks/lib/conversation_records.py, never the
installed copy, which a machine such as CI does not have: its is_conversation_record), and prints
to standard output. How far back each kind of record really reaches is said on standard error by the
shared reader (payload/hooks/lib/transcript_records.py). It writes no file anywhere.

Each refused command is put in one class by `classify`, which is deliberately narrow: a command
is counted as a read only where every simple command in it is a program on SAFE below in a form
that writes nothing. Anything it cannot follow (a script, inline code, a heredoc) is `cannot tell`,
so the read counts are lower bounds.
"""
import datetime
import json
import os
import re
import shlex
import sys
from multiprocessing import Pool

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "payload", "hooks", "lib"))
import transcript_records  # noqa: E402
from conversation_records import is_conversation_record  # noqa: E402

ROOT = os.path.expanduser("~/.claude/projects")
HOME = os.path.expanduser("~")
WIDE = int(os.environ.get("WIDE", "250"))
NOW = datetime.datetime.now(datetime.timezone.utc)
CUTOFF = (NOW - datetime.timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%S")

ALL = [b"Blocked: this would print", b"Not saved", b"Not run", b"Not added", b"Another session is working", b"collision guard", b"Couldn't check with the other session", b"The area check held this"]
PREFIX = re.compile(r"^\s*(?:<tool_use_error>\s*)?(?:Permission to use \w+ denied by plugins? [^:]*:\s*)?")
TIMEOUTS = ("did not answer in time", "gave no verdict", "timed out; blocking because onFailure", "did not answer within", "ran out of time")


def text_of(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(b.get("text", "") for b in content if isinstance(b, dict) and isinstance(b.get("text"), str))
    return ""


def guard_of(text):
    t = PREFIX.sub("", text[:600], count=1)
    if t.startswith("Blocked: this would print"):
        return "secret"
    if t.startswith("The area check held this"):
        return "area"
    if t.startswith(("Blocked: Another session is working", "Blocked: The collision guard", "Blocked: Couldn't check with the other session")):
        return "collision"
    if t.startswith(("Not saved", "Not run", "Not added")):
        return "memory"
    return None


def scan(path):
    """The refused or held calls in one transcript, or None when it could not be read, which a
    caller counts apart: an unread transcript is not one with no refusals."""
    hits = {}
    try:
        with open(path, "rb") as f:
            for line in f:
                if b"tool_result" not in line or not any(m in line for m in ALL):
                    continue
                if b'"type":"user"' not in line and b'"type": "user"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                except Exception:
                    continue
                if not is_conversation_record(rec) or rec.get("type") != "user":
                    continue
                ts = rec.get("timestamp") or ""
                if ts[:19] < CUTOFF:
                    continue
                content = (rec.get("message") or {}).get("content")
                if not isinstance(content, list):
                    continue
                for b in content:
                    if not isinstance(b, dict) or b.get("type") != "tool_result" or not b.get("is_error"):
                        continue
                    t = text_of(b.get("content"))
                    g = guard_of(t)
                    if g is None:
                        continue
                    hits[b.get("tool_use_id")] = {"guard": g, "ts": ts, "text": PREFIX.sub("", t, count=1), "agent": "/subagents/" in path or bool(rec.get("isSidechain"))}
        if not hits:
            return []
        ids = [i.encode() for i in hits if i]
        with open(path, "rb") as f:
            for line in f:
                if b"tool_use" not in line or not any(i in line for i in ids):
                    continue
                if b'"type":"assistant"' not in line and b'"type": "assistant"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                except Exception:
                    continue
                if not is_conversation_record(rec) or rec.get("type") != "assistant":
                    continue
                for b in (rec.get("message") or {}).get("content") or []:
                    if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("id") in hits:
                        h = hits[b["id"]]
                        h["tool"] = b.get("name")
                        inp = b.get("input") or {}
                        h["command"] = inp.get("command") if isinstance(inp.get("command"), str) else None
    except OSError:
        return None
    return [dict(h, id=i) for i, h in hits.items()]


def files():
    try:
        reading = transcript_records.read(root=ROOT, days=31, now=NOW.timestamp())
        return reading.paths(), len(reading.unread)
    except transcript_records.NoRecords as e:
        sys.exit(f"refusals: {e}")


def one_line(s, n):
    s = re.sub(r"\s+", " ", s or "").strip()
    return s if len(s) <= n else s[: n - 3] + "..."


# ---- the narrow classifier ----

SAFE = set("grep egrep fgrep rg cat wc head tail ls stat echo printf cut sort uniq tr jq diff cmp comm test [ [[ ]] date basename dirname realpath readlink file which true false sleep cd pwd shasum md5 du df ps pgrep nl column seq expr type command export set : nproc uname id whoami hostname sw_vers".split())
GIT_READS = set("log show diff status rev-parse ls-tree ls-files grep blame cat-file merge-base rev-list describe shortlog for-each-ref name-rev show-ref diff-tree check-ignore count-objects".split())
GH_READS = {("issue", "list"), ("issue", "view"), ("pr", "list"), ("pr", "view"), ("pr", "checks"), ("pr", "diff"), ("run", "list"), ("run", "view"), ("repo", "view"), ("auth", "status"), ("label", "list"), ("release", "list"), ("release", "view"), ("search", "issues"), ("search", "prs"), ("search", "code")}
KEYWORDS = {"do", "then", "else", "{", "}", "(", ")", "!", "time", "if", "while", "until", "elif"}
ENDS = {"done", "fi", "esac"}
SCRATCH = ("/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/", HOME + "/.claude/state/session-notes/", "~/.claude/state/session-notes/")
SEPARATORS = {";", "&&", "||", "|", "&", "|&", ";;"}
REDIRECTS = {">", ">>", ">|", "&>", "&>>"}


def substitutions(cmd):
    """The text with each $( ... ) cut out, and the texts cut, or None where they do not balance."""
    out, inner, i, n, quote = [], [], 0, len(cmd), None
    while i < n:
        ch = cmd[i]
        if quote == "'":
            out.append(ch)
            if ch == "'":
                quote = None
            i += 1
            continue
        if ch == "'" and quote is None:
            quote = "'"
            out.append(ch)
            i += 1
            continue
        if ch == '"':
            quote = None if quote == '"' else '"'
            out.append(ch)
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            out.append(cmd[i:i + 2])
            i += 2
            continue
        if ch == "`":
            return None
        if cmd.startswith("$((", i):
            j = cmd.find("))", i)
            if j < 0:
                return None
            out.append("0")
            i = j + 2
            continue
        if cmd.startswith("$(", i) or cmd.startswith("<(", i) or cmd.startswith(">(", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if cmd[j] == "(":
                    depth += 1
                elif cmd[j] == ")":
                    depth -= 1
                j += 1
            if depth:
                return None
            inner.append(cmd[i + 2:j - 1])
            out.append("SUBST")
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out), inner


def simple_ok(words):
    """Whether one simple command, as words, is a program that only reads, in a form that writes nothing."""
    while words and (words[0] in KEYWORDS or re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0])):
        words = words[1:]
    if not words or words[0] in ENDS:
        return True
    head = words[0].split("/")[-1]
    args = words[1:]
    if head in ("for", "case"):
        return True
    if head == "in":
        return True
    if head in SAFE:
        if head == "sort" and any(a == "-o" or a.startswith("--output") for a in args):
            return False
        if head == "rg" and any(a.startswith(("--pre", "--hostname-bin")) for a in args):
            return False
        if head == "command" and not (args and args[0] in ("-v", "-V")):
            return False
        return True
    if head == "awk" or head == "gawk":
        text = " ".join(args)
        return not any(a.startswith(("-i", "-f", "--include", "--file")) for a in args) and ">" not in text and "system" not in text and "|" not in text and "getline" not in text
    if head == "sed":
        return not any(re.match(r"^-[A-Za-z]*i", a) or a.startswith("--in-place") or a in ("-f", "--file") for a in args) and not re.search(r"(^|[;{}\s])[0-9,$/]*w\s", " ".join(args))
    if head == "find":
        return not any(a in ("-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls") for a in args)
    if head == "git":
        rest, i = [], 0
        while i < len(args):
            if args[i] in ("-C", "-c", "--git-dir", "--work-tree"):
                i += 2
                continue
            if args[i].startswith("-") and not rest:
                i += 1
                continue
            rest.append(args[i])
            i += 1
        if not rest:
            return False
        if rest[0] in GIT_READS:
            return not any(a.startswith("--output") or a == "-o" for a in rest)
        if rest[0] == "branch":
            return all(a.startswith("-") and a in ("--show-current", "-a", "-r", "--list", "-v", "-vv", "--all", "--remotes") for a in rest[1:])
        if rest[0] == "remote":
            return len(rest) == 1 or rest[1] in ("-v", "get-url", "show")
        if rest[0] == "config":
            return len(rest) > 1 and rest[1] in ("--get", "--list", "-l", "--get-all")
        if rest[0] in ("worktree", "stash"):
            return len(rest) > 1 and rest[1] == "list"
        return False
    if head == "gh":
        plain = [a for a in args if not a.startswith("-")]
        if len(plain) >= 2 and (plain[0], plain[1]) in GH_READS:
            return True
        if plain and plain[0] == "api":
            return not any(a in ("-X", "--method", "-f", "-F", "--field", "--raw-field", "--input") or a.startswith(("-X", "--method=", "--input=")) for a in args)
        return False
    return False


def classify(cmd, depth=0):
    """'read' | 'read, output to scratch' | 'cannot tell', for one command."""
    if depth > 4 or "<<" in cmd.replace("<<<", ""):
        return "cannot tell"
    cut = substitutions(cmd)
    if cut is None:
        return "cannot tell"
    text, inner = cut
    worst = "read"
    for sub in inner:
        c = classify(sub, depth + 1)
        if c == "cannot tell":
            return c
        if c != "read":
            worst = c
    # A plain variable set to a literal scratch or notes folder at the front is read as its value.
    values = dict(re.findall(r"(?:^|[;\n&]\s*)([A-Za-z_][A-Za-z0-9_]*)=[\"']?((?:/|~/)[^\s;\"'$]*)", text))
    try:
        lex = shlex.shlex(text.replace("\n", " ; "), posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        lex.commenters = ""
        tokens = list(lex)
    except ValueError:
        return "cannot tell"
    words, i = [], 0
    segments = []
    while i < len(tokens):
        t = tokens[i]
        if t in SEPARATORS:
            segments.append(words)
            words = []
        elif t in REDIRECTS or re.match(r"^\d*>>?$", t):
            target = tokens[i + 1] if i + 1 < len(tokens) else ""
            i += 1
            m = re.match(r"^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(/.*)?$", target)
            if m and m.group(1) in values:
                target = values[m.group(1)] + (m.group(2) or "")
            if target == "/dev/null":
                pass
            elif target.startswith(SCRATCH) and ".." not in target:
                worst = "read, output to scratch"
            else:
                return "cannot tell"
            if words and re.match(r"^\d$", words[-1]):
                words = words[:-1]
        elif t in (">&", "<&"):
            i += 1
            if words and re.match(r"^\d$", words[-1]):
                words = words[:-1]
        elif t in ("<", "<<<"):
            i += 1
        else:
            words.append(t)
        i += 1
    segments.append(words)
    for seg in segments:
        if seg and seg[0].split("/")[-1] == "tee":
            targets = [a for a in seg[1:] if not a.startswith("-")]
            if all(a.startswith(SCRATCH) and ".." not in a for a in targets):
                worst = "read, output to scratch"
                continue
            return "cannot tell"
        if not simple_ok(seg):
            return "cannot tell"
    return worst


QUIET_GREP = re.compile(r"^(?:-[A-Za-z]*[cqlL][A-Za-z]*|--count|--quiet|--silent|--files-with-matches|--files-without-match)$")


def secret_kind(cmd):
    """How a command the secret guard refused names its env file: by a grep that prints no line, or otherwise."""
    cut = substitutions(cmd)
    text = cut[0] + " ; " + " ; ".join(cut[1]) if cut else cmd
    try:
        lex = shlex.shlex(text.replace("\n", " ; "), posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        lex.commenters = ""
        tokens = list(lex)
    except ValueError:
        return "unparsed"
    segs, cur = [], []
    for t in tokens:
        if t in SEPARATORS:
            segs.append(cur)
            cur = []
        else:
            cur.append(t)
    segs.append(cur)
    kinds = set()
    for s in segs:
        while s and (s[0] in KEYWORDS or re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", s[0])):
            s = s[1:]
        if not s or not any(re.search(r"(^|/)\.env(\.[^/]+)?$", a) for a in s[1:]):
            continue
        head = s[0].split("/")[-1]
        if head in ("grep", "egrep", "fgrep", "rg") and any(QUIET_GREP.match(a) for a in s[1:]):
            kinds.add(head + " that prints no line")
        else:
            kinds.add(head)
    if not kinds:
        return "no env file word found"
    return " + ".join(sorted(kinds))


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "tally"
    paths, unlisted = files()
    seen, unread = {}, 0
    with Pool(8) as pool:
        for found in pool.imap_unordered(scan, paths, chunksize=64):
            if found is None:
                unread += 1
                continue
            for h in found:
                seen.setdefault(h["id"], h)
    print(f"transcripts read: {len(paths) - unread}; could not be read, so left out of every count below: {unread}; folders of records that could not be listed, so left out too: {unlisted}; records since {CUTOFF}Z; distinct refused or held tool calls: {len(seen)}")
    by = {}
    for h in seen.values():
        by.setdefault(h["guard"], []).append(h)
    for g in ("secret", "memory", "collision", "area"):
        hs = sorted(by.get(g, []), key=lambda h: h["ts"])
        bash = [h for h in hs if h.get("tool") == "Bash" and h.get("command")]
        for h in bash:
            h["class"] = classify(h["command"])
            h["timeout"] = next((w for w in TIMEOUTS if w in h["text"][:400]), None)
        print(f"\n== {g}: {len(hs)} refused or held calls, {len(bash)} of them Bash commands (main {sum(not h['agent'] for h in bash)}, agents {sum(h['agent'] for h in bash)})")
        for c in ("read", "read, output to scratch", "cannot tell"):
            of = [h for h in bash if h["class"] == c]
            print(f"   {c}: {len(of)} (main {sum(not h['agent'] for h in of)}, agents {sum(h['agent'] for h in of)}); of them refused on a timeout wording: {sum(1 for h in of if h['timeout'])}")
        tw = {}
        for h in bash:
            if h["timeout"]:
                tw[h["timeout"]] = tw.get(h["timeout"], 0) + 1
        print("   timeout wordings among them:", tw)
        if g == "secret":
            kinds = {}
            for h in bash:
                k = (secret_kind(h["command"]), "agent" if h["agent"] else "main")
                h["class"] = k[0]
                kinds[k] = kinds.get(k, 0) + 1
            for k, n in sorted(kinds.items(), key=lambda x: -x[1]):
                print(f"   {n:4d}  {k[1]:5s}  {k[0]}")
        if g == "secret":
            said = {}
            for h in bash:
                m = re.match(r"Blocked: this would print (the secrets in|the GitHub token|every environment variable|\S+)", h["text"])
                k = (m.group(1) if m and m.group(1)[0] == "t" or m and m.group(1) == "every environment variable" else "a variable by name", "agent" if h["agent"] else "main")
                said[k] = said.get(k, 0) + 1
            print("   what it said would print:", sorted(said.items(), key=lambda x: -x[1]))
        if g == "area":
            heads = {}
            for h in bash:
                if "cannot be read before it runs" not in h["text"]:
                    continue
                m = re.search(r"cannot be read before it runs \(([^)]{0,90})", h["text"])
                k = one_line(re.sub(r"\S*/\S*", "FILE", re.sub(r"\d+", "N", m.group(1))) if m else "?", 70)
                heads[k] = heads.get(k, 0) + 1
            for k, n in sorted(heads.items(), key=lambda x: -x[1])[:16]:
                print(f"   {n:5d}  why: {k}")
            kinds = {}
            for h in bash:
                t = h["text"]
                k = "a file whose name cannot be read before it runs" if "cannot be read before it runs" in t else "a folder, one decision for all" if "One decision covers" in t else "a named file"
                kinds[(k, h["class"])] = kinds.get((k, h["class"]), 0) + 1
            for k, n in sorted(kinds.items(), key=lambda x: -x[1]):
                print(f"   {n:5d}  {k[0]} / {k[1]}")
        if g == "collision":
            # A script handed a bare word that is no file (`bash signs-copy.sh check`), refused as a write to <folder>/<word>.
            words = {}
            for h in bash:
                m = re.match(r"Blocked: Another session is working on ([A-Za-z-]+)\. ", h["text"])
                if m and re.search(r"(?:bash|sh|zsh|python3?)\s+(?:-\S+\s+)*\S+\.(?:sh|py)\s+" + re.escape(m.group(1)) + r"(?:\s|;|\||$)", h["command"]):
                    words[m.group(1)] = words.get(m.group(1), 0) + 1
            print("   a script handed a bare word, refused as a write to a file of that name:", sum(words.values()), words)
            print("   in this checkout (a git switch, checkout or worktree change):", sum(1 for h in bash if "working in this checkout" in h["text"]))
        if g == "memory":
            how = {"named write (writes or would write)": 0, "guessed from a mention": 0, "handed to a program or script": 0, "could not check": 0, "other": 0}
            for h in bash:
                t = h["text"][:260]
                k = "could not check" if "could not check" in t else "guessed from a mention" if "do not name the file it writes" in t else "handed to a program or script" if "this hands lasting memory" in t else "named write (writes or would write)" if re.search(r"this (?:writes|would write) lasting memory", t) else "other"
                how[k] += 1
                h["how"] = k
            print("   how it was read:", how)
            print("   of the provable reads:", {k: sum(1 for h in bash if h["how"] == k and h["class"] != "cannot tell") for k in how})
        if g in ("memory", "collision"):
            shapes = {}
            for h in bash:
                k = (one_line(re.sub(r"\([^)]*\)", "(..)", re.sub(r"\d+", "N", h["text"])), 62), h["class"])
                shapes[k] = shapes.get(k, 0) + 1
            for k, n in sorted(shapes.items(), key=lambda x: -x[1])[:22]:
                print(f"   {n:4d}  {k[1]:24s} {k[0]}")
        if mode == "list" and sys.argv[2] in (g, "any"):
            want = sys.argv[3]
            lo = int(sys.argv[4]) if len(sys.argv) > 4 else 0
            hi = int(sys.argv[5]) if len(sys.argv) > 5 else 40
            for h in [h for h in bash if (re.search(want[1:], h["text"] + h["command"]) is not None if want[0] == "~" else want in h["class"])][lo:hi]:
                print(f" - {h['ts'][:16]} {'agent' if h['agent'] else 'main'} | {one_line(h['command'], WIDE)}\n     => {one_line(h['text'], WIDE)}")


if __name__ == "__main__":
    main()
