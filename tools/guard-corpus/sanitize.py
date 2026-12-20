#!/usr/bin/env python3
"""Strip a refused command of everything private while keeping its shape (claude-config#5329).

An allow list, never a block list. Home, each checkout, each worktree and each GitHub owner are
mapped to one neutral layout first, and each repository's name is replaced whole wherever it
stands, so no word of one is left for being an ordinary word. Then, by where a word sits:

  - in a long quoted run, a heredoc body or a comment (more than FEW words), every word becomes a
    numbered stand in and every figure a row of zeros;
  - in a path, a word is kept only where it is a name the guards look for (STRUCT);
  - in a name somebody made up by joining three or more words with dashes or underscores (a test,
    a branch, a constant), unless the guards' own code holds the name, a word is kept only where it
    is one of those names or a word a secret's name is told by;
  - anywhere else, a word is kept where it is in a public vocabulary (the guards' own code,
    Python's and node's standard names, the programs in /bin and /usr/bin, and a short list of
    generic developer words), less every name names.py reads from this Mac.

A stand in is the same one each time. A guard can read the words of a long run or a path, so
`clean` can be told to keep more for one command: `soft` names the long runs, or the lines of one,
held to the public vocabulary in place of losing every word, and `paths` widens what a path keeps (2 the guards' names,
1 every word of the guards' own code, 0 the public vocabulary). settle.py finds the least each
command needs to keep the verdict its original got.

Imported by settle.py and build_fixture.py. `python3 -I sanitize.py [--paths N] [--soft all|i,j|i:line+line]`
strips standard input; `python3 -I sanitize.py vocab` prints what the allow list holds.
"""
import builtins, glob, importlib.util, keyword, os, re, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import names

# A heredoc's end marker is read as the shell reads it, by lib/shell-words.py.
_spec = importlib.util.spec_from_file_location("shell_words", os.path.join(names.REPO, "payload", "hooks", "lib", "shell-words.py"))
sw = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sw)

HOME = names.HOME
MODS = os.path.join(names.REPO, "payload", "mods")

# ---- the allow list ----

def code_words(path):
    """Words of three letters or more in a TypeScript file's code, its comments left out."""
    text = open(path, encoding="utf-8", errors="replace").read()
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"(^|[^:\\'\"`])//[^\n]*", r"\1 ", text)
    return {w.lower() for w in re.findall(r"[A-Za-z]{3,}", text)}


def parts(name):
    """A name's words: whole runs of letters, and the pieces of a camel case run."""
    out = {w.lower() for w in re.findall(r"[A-Za-z]{3,}", name)}
    return out | {p.lower() for p in re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])", name) if len(p) >= 3}


def python_words():
    import collections, datetime, hashlib, io, itertools, json, pathlib, shutil, subprocess, tempfile, time, argparse, textwrap, functools, csv, sqlite3
    found = set(keyword.kwlist) | set(dir(builtins)) | set(getattr(sys, "stdlib_module_names", ()))
    for obj in (str, bytes, list, dict, set, tuple, int, float, os, os.path, sys, json, re, subprocess, pathlib.Path, shutil, glob, io.TextIOWrapper, datetime, datetime.datetime, collections, itertools, hashlib, time, argparse.ArgumentParser, tempfile, textwrap, functools, csv, sqlite3, re.Match, re.Pattern, subprocess.CompletedProcess):
        found |= set(dir(obj))
    out = set()
    for n in found:
        out |= parts(n)
    return out


NODE = """require console log error warn info readFileSync writeFileSync appendFileSync existsSync readdirSync statSync
mkdirSync unlinkSync renameSync copyFileSync rmSync promises readFile writeFile appendFile readdir stat mkdir unlink rename
JSON parse stringify process argv env exit stdout stderr stdin write path join resolve dirname basename extname relative
child_process execSync execFileSync spawnSync spawn exec fetch await async function const let var return import from export
default new map filter reduce forEach length push pop shift unshift slice splice split trim includes startsWith endsWith
replace replaceAll match matchAll test toString Object keys values entries assign Array isArray Number String Boolean Math
Date now Promise all then catch finally throw try typeof instanceof null undefined true false module exports Buffer utf8
encoding sort concat indexOf find findIndex some every flat flatMap Set Map has get set add delete size clear number string
boolean object symbol bigint void interface type extends implements class constructor this super static public private
readonly node deno bun tsx npx npm pnpm yarn script scripts package lock modules dist build src lib test tests spec
toLowerCase toUpperCase padStart padEnd repeat charAt substring parseInt parseFloat isNaN floor ceil round max min abs
URL URLSearchParams searchParams headers method body status text ok response request url http https localhost
setTimeout setInterval clearTimeout Error TypeError RangeError message stack name code cause reject
""".split()

SHELL = """if then else elif fi for while until do done case esac function in select time coproc echo printf read cd pwd
export unset set shift source alias unalias exit return break continue trap wait exec eval true false test local declare
typeset readonly let getopts command builtin type hash ulimit umask kill jobs bg fg disown history dirs pushd popd shopt
git gh jq rg fd node python python3 pip pip3 uv ruby perl bash zsh sh dash awk gawk sed grep egrep fgrep cat head tail wc
sort uniq cut tr tee xargs find ls stat mkdir rmdir rm cp mv ln touch chmod chown diff cmp comm curl wget tar gzip gunzip
zip unzip open pbcopy pbpaste osascript defaults launchctl plutil sqlite3 psql make cmake docker brew date sleep basename
dirname realpath readlink mktemp shasum md5 base64 xxd od strings file which whereis env printenv nohup timeout watch
status log show branch checkout switch commit add push pull fetch merge rebase reset stash worktree remote origin main
master head tag clone init config restore revert cherry pick bisect blame grep describe apply patch format am
issue list view create edit close reopen comment api repo run release auth token search label labels state open closed
all json limit body title name only oneline stat numstat cached staged hard soft force delete verbose quiet count
recursive include exclude maxdepth mindepth print null dev output input help version dry yes no and not empty exists
tmp private var folders usr bin etc opt local share home users root library application support caches logs
scratchpad claude projects memory state session notes hooks lib skills mods payload tools docs fixtures worktrees
readme changelog license makefile dockerfile gitignore github workflows actions node_modules
ascii utf line lines word words char chars bytes byte size length total sum max min first last next prev top end start
begin middle before after above below left right up down old new tmp temp bak backup copy orig draft final done todo
error errors warning warnings fail failed failure pass passed ok success skip skipped pending running stopped
file files folder folders dir dirs directory path paths name names key keys value values item items row rows col cols
column columns field fields entry entries record records data text content contents result results report summary
number numbers num index idx offset page pages per each any none some both either neither other others same different
true false yes no on off enable enabled disable disabled default custom auto manual
test tests testing check checks checked verify verified validate valid invalid lint format build run start stop restart
install update upgrade remove clean reset sync deploy publish release
get set put post patch delete head options method field raw paginate jq template silent include
january february march april may june july august september october november december
monday tuesday wednesday thursday friday saturday sunday today yesterday tomorrow now
the and for with from into onto this that these those have has had not but are was were will would should could can
does did done use used using make made see say said one two three four five six seven eight nine ten
""".split()

# Names the guards look for, kept whatever the project list holds.
STRUCT = set("""claude memory projects users dev work home tmp private var folders scratchpad state session notes
md env local example test production development staging txt json jsonl yml yaml toml sql css html mjs cjs lock log csv
tsx jsx ts js py sh agents lessons https http www com org git github worktrees node modules repos orgs config""".split())
STRUCT_RE = re.compile(r"^(?:org\d+|repo\d+|app\d+|ccwt\d+|wt\d+|[wWX]\d+|CLAUDE|MEMORY|AGENTS|LESSONS|HOME)$")
# A quoted run, heredoc body or comment of more words than this is prose or a script, never a flag's value.
FEW = 2
# The words a guard tells a secret's name by, kept in a made up name so a key still reads as one.
KEYS = set("secret token api key password passwd private".split())
# git's own commands of three joined words, which the guards' code names by no list of its own.
JOINED = set("for-each-ref for-each-repo check-ref-format merge-one-file".split())


def build_allow():
    """What a path keeps at each level: [the public vocabulary, the guards' own code, the guards' names]."""
    private = set(names.read()[2])
    guards = set()
    for folder in ("mod-kit", "secret-guard", "ask-before-saving", "collision-guard", "area-check"):
        for path in glob.glob(os.path.join(MODS, folder, "hooks", "*.ts")):
            guards |= code_words(path)
            JOINED.update(j.lower() for j in JOIN.findall(open(path, encoding="utf-8", errors="replace").read()))
    allow = guards | python_words()
    for w in NODE + SHELL:
        allow |= parts(w) | {w.lower()}
    for d in ("/bin", "/usr/bin", "/sbin"):
        for n in os.listdir(d):
            allow |= {x.lower() for x in re.findall(r"[A-Za-z]{3,}", n)}
    return [(allow - private) | STRUCT, (guards - private) | STRUCT, STRUCT]


ALLOW = None        # the three vocabularies, widest first
STAND = {}          # lowercased private word -> its number
KEPT = {}           # kept word -> how often


def stand_in(atom):
    n = STAND.setdefault(atom.lower(), len(STAND) + 1)
    if atom.isupper() and len(atom) > 1:
        return f"X{n}"
    return f"W{n}" if atom[0].isupper() else f"w{n}"


def atom(a, allow):
    """One run of letters and digits, kept where `allow` holds it."""
    if a.isdigit():
        return a if len(a) < 7 else str(1000000 + STAND.setdefault("#" + a, len(STAND) + 1))
    if STRUCT_RE.match(a) or len(a) <= 2:
        return a
    letters = sum(c.isalpha() for c in a)
    if a.lower() in allow and letters == len(a):
        KEPT[a.lower()] = KEPT.get(a.lower(), 0) + 1
        return a
    # A short word with digits in it (utf8, sha256, python3, p50) is kept where its letters are.
    if letters < len(a):
        head = re.fullmatch(r"([A-Za-z]+)(\d{1,4})", a)
        if head and (len(head.group(1)) <= 2 or head.group(1).lower() in allow):
            return a
        if re.fullmatch(r"(\d{1,4})([A-Za-z]{1,2})", a):
            return a
    return stand_in(a)


JOIN = re.compile(r"(?<![A-Za-z0-9_$-])[A-Za-z0-9]+(?:[-_]+[A-Za-z0-9]+){2,}(?![A-Za-z0-9_-])")


def joined(name, is_hard):
    """A name of three or more joined words. Where the guards' own code holds it, it is judged a
    word at a time like any other text; a made up one keeps only the guards' names and KEYS."""
    if is_hard:
        return re.sub(r"[A-Za-z0-9]+", lambda a: hard(a.group(0)), name)
    made_up = name.lower() not in JOINED and sum(1 for w in re.split(r"[-_]+", name) if w.isalpha() and len(w) >= 3) >= 2
    if not made_up:
        return re.sub(r"[A-Za-z0-9]+", lambda a: atom(a.group(0), ALLOW[0]), name)
    return re.sub(r"[A-Za-z0-9]+", lambda a: a.group(0) if a.group(0).lower() in STRUCT | KEYS else hard(a.group(0)), name)


def hard(a):
    """One run of letters and digits inside a long run: no word and no figure is kept."""
    if STRUCT_RE.match(a):
        return a
    if sum(c.isalpha() for c in a) >= 3:
        return stand_in(a)
    return re.sub(r"\d", "0", a)


# ---- the layout ----

ROOTS = {}
WT = {}
LAYOUT = None


def root_name(real):
    if real not in ROOTS:
        kind = "ccwt" if real.startswith("claude-config-wt/") else "app"
        ROOTS[real] = "claude-config" if real == "claude-config-sync" else kind + str(sum(1 for v in ROOTS.values() if v.startswith(kind)) + 1)
    return ROOTS[real]


def key_of(path):
    path = path.replace("\\ ", " ")
    return path[5:] if path.startswith("Apps/") else path


def plan():
    """The patterns of this Mac's layout, built once from its project list."""
    global LAYOUT
    if LAYOUT is None:
        checkouts, orgs = names.read()[:2]
        known = sorted(set(checkouts) | {"claude-config-sync"}, key=lambda c: (-len(c), c))
        # A folder as a command spells it: a space plain or behind a backslash.
        folder = "|".join([re.escape(c).replace("\\ ", "\\\\? ") + r"(?![A-Za-z0-9_-])" for c in known] + [r"Apps/[A-Za-z0-9_.-]+", r"claude-config-wt/[A-Za-z0-9_.-]+"])
        dashed = {re.sub(r"[^A-Za-z0-9]", "-", c): c for c in known}
        dash = "|".join([re.escape("-" + d) for d in sorted(dashed, key=lambda d: (-len(d), d))] + [r"-Apps-[A-Za-z0-9]+", r"-claude-config-wt-[A-Za-z0-9]+(?:-[0-9]+)?"])
        LAYOUT = (folder, dash, dashed, orgs)
    return LAYOUT


def layout(text):
    """Home, the checkouts, the worktrees and the GitHub owners, mapped to one neutral layout."""
    folder, dash, dashed, orgs = plan()
    user = os.path.basename(HOME)
    for i, org in enumerate(orgs):
        text = re.sub("(?i)" + re.escape(org), f"org{i + 1}", text)

    # A project's folder under ~/.claude/projects is its path with every other character a dash.
    def project(m):
        tail = m.group(1) or ""
        t = re.match(dash, tail)
        if not t:
            return "-Users-dev" + tail
        real = dashed.get(t.group(0)[1:])
        if real is None:
            real = t.group(0)[1:]
            real = "claude-config-wt/" + real[len("claude-config-wt-"):] if real.startswith("claude-config-wt-") else real.replace("-", "/", 1)
        # More after a listed folder's name is another folder, with a name of its own to lose.
        return "-Users-dev-work-" + root_name(key_of(real) + tail[t.end():])

    text = re.sub(r"-Users-" + re.escape(user) + r"((?:-[A-Za-z0-9]+)*)", project, text)
    home = r"(?:" + re.escape(HOME) + r"|~|\$HOME|\$\{HOME\})"
    text = re.sub(r"(" + home + r")/(" + folder + r")", lambda m: m.group(1) + "/work/" + root_name(key_of(m.group(2))), text)
    text = re.sub(r"(?<![\w/.-])(Apps/[A-Za-z0-9_.-]+)", lambda m: "work/" + root_name(key_of(m.group(1))), text)
    text = text.replace(HOME, "/Users/dev")
    text = re.sub(r"/Users/" + re.escape(user) + r"\b", "/Users/dev", text)
    return re.sub(r"(\.claude/worktrees/)([A-Za-z0-9_.+-]+)", lambda m: m.group(1) + "wt" + str(WT.setdefault(m.group(2), len(WT) + 1)), text)


SHAPED = re.compile(r"((?:secret|token|api[_-]?key|password|private[_-]?key|passwd)[A-Za-z0-9_-]*[\"']?\s*[:=]\s*[\"']?)([A-Za-z0-9_+/-]{24,})", re.I)


# ---- the repositories ----

ORG = {}            # lowercased owner the project list does not hold -> its number
REPOS = {}          # lowercased repository name -> its number
SEEN = {}           # lowercased owner/name a command names where a repository goes -> as written
WHOLE = None        # the patterns of every known name, and how many names they were built from


def learn(text):
    """Remember each repository `text` names where one goes, so its name is replaced wherever else it stands."""
    for _, owner, name in names.spots(text):
        name = names.core(name)[0] if name else ""
        SEEN.setdefault(f"{owner}/{name}".lower(), f"{owner}/{name}")


def org_of(owner):
    if re.fullmatch(r"org\d+", owner):
        return owner
    listed = [o.lower() for o in names.read()[1]]
    if owner.lower() in listed:
        return f"org{listed.index(owner.lower()) + 1}"
    return f"org{len(listed) + ORG.setdefault(owner.lower(), len(ORG) + 1)}"


def repo_of(name):
    name, rest = names.core(name)
    if name.lower() in names.PUBLIC or re.fullmatch(r"repo\d+", name):
        return name + rest
    return f"repo{REPOS.setdefault(name.lower(), len(REPOS) + 1)}" + rest


def whole():
    """(pattern, what it stands for, whether an owner) for each name made of several words, longest first."""
    global WHOLE
    if WHOLE is None or WHOLE[1] != len(SEEN):
        orgs = names.read()[1]
        found = {}
        # The layout pass has already put orgN where a listed owner stood, inside a name too.
        def after(s):
            for i, org in enumerate(orgs):
                s = re.sub("(?i)" + re.escape(org), f"org{i + 1}", s)
            return s
        listed = set(names.read()[3])
        learned = (set(names.read()[4]) | {s.split("/")[1] for s in SEEN if s.split("/")[1]}) - listed - names.PUBLIC
        learned = {s for s in learned if not any(p in s for p in names.PUBLIC)}
        for p, slug in names.found_by({after(s) for s in listed}, {after(s) for s in learned}).items():
            found.setdefault(p, (slug, False))
        for owner in {s.split("/")[0] for s in SEEN}:
            if re.fullmatch(r"org\d+", after(owner)):
                continue
            for p in names.pieces(owner)[:1]:
                found.setdefault(p, (owner, True))
        WHOLE = ([(re.compile(r"(?i)(?<![A-Za-z0-9])" + p + r"(?![A-Za-z0-9])"), what, is_owner) for p, (what, is_owner) in sorted(found.items(), key=lambda x: (-len(x[0]), x[0]))], len(SEEN))
    return WHOLE[0]


def slugs(text):
    """Each repository's name, replaced whole: where a command names one, after an owner, and wherever a known name stands."""
    def spot(m, owner, name):
        return m.group("head") + m.group("quote") + org_of(owner) + ("/" + repo_of(name) if name else ("/" + m.group("name") if m.group("name") else ""))
    out, at = [], 0
    for m, owner, name in names.spots(text):
        out.append(text[at:m.start()] + spot(m, owner, name))
        at = m.end()
    text = "".join(out) + text[at:]
    for pattern, what, is_owner in whole():
        text = pattern.sub(lambda m: org_of(what) if is_owner else repo_of(what), text)
    return names.AFTER_OWNER.sub(lambda m: m.group(1) + "/" + repo_of(m.group(2)), text)


# ---- the long runs and the paths ----


def runs(text):
    """The spans of `text` that are a long quoted run, heredoc body or comment, in order and apart."""
    spans, bodies, i, n, quote = [], [], 0, len(text), None
    while i < n:
        if bodies and i >= bodies[0][0]:
            start, dash, word = bodies.pop(0)
            j = start
            while j < n:
                end = text.find("\n", j)
                end = n if end < 0 else end
                line = text[j:end]
                if (line.lstrip("\t") if dash else line) == word:
                    break
                j = end + 1
            spans.append((start, min(j, n)))
            i = min(j, n) + len(word)
            # A second heredoc opened on the same line starts after the first one's last line.
            bodies = [(max(s, i + 1), d, w) for s, d, w in bodies]
            continue
        c = text[i]
        if c == "\\":
            i += 2
        elif c == '"':
            if quote is None:
                quote = i + 1
            else:
                spans.append((quote, i))
                quote = None
            i += 1
        elif c == "'" and quote is None:
            j = text.find("'", i + 1)
            j = n if j < 0 else j
            spans.append((i + 1, j))
            i = j + 1
        elif c == "#" and quote is None and (i == 0 or text[i - 1] in " \t\n;"):
            j = text.find("\n", i)
            j = n if j < 0 else j
            spans.append((i + 1, j))
            i = j
        elif c == "<" and text.startswith("<<", i) and not text.startswith("<<<", i) and (op := sw.heredoc_opener(text, i, marker_start=True)):
            word, dash, _quoted, word_end = op
            line_end = text.find("\n", word_end)
            if line_end >= 0:
                bodies.append((line_end + 1, dash, word))
            i = word_end
        else:
            i += 1
    if quote is not None:
        spans.append((quote, n))
    # A heredoc body inside a quoted run is its own run: the quoted run is what is left around it.
    flat = []
    for a, b in sorted(set(spans)):
        inner = [(x, y) for x, y in spans if (x, y) != (a, b) and a <= x and y <= b]
        at = a
        for x, y in sorted(inner):
            if x > at:
                flat.append((at, x))
            at = max(at, y)
        if b > at:
            flat.append((at, b))
    out, last = [], 0
    for a, b in sorted(set(flat)):
        a = max(a, last)
        if b > a and len(re.findall(r"[A-Za-z]{2,}", text[a:b])) > FEW:
            out.append((a, b))
            last = b
    return out


EXT = "md|env|local|txt|json|jsonl|yml|yaml|toml|sql|css|html|mjs|cjs|lock|log|csv|tsx|jsx|ts|js|py|sh|diff|patch|plist|xml|png|jpg|pdf|zip|bundle"
PIECE = re.compile(
    # The stand in for an address is already one, wherever it sits. A device keeps its name, or a
    # command that throws its output away would read as one that writes a file.
    r"(?P<kept>user@example\.com|(?<![A-Za-z0-9_.~@+%/-])/dev/(?:null|zero|stdin|stdout|stderr|tty|fd/\d+)(?![A-Za-z0-9_.~@+%/-]))"
    r"|(?P<var>\$\{?[A-Za-z_][A-Za-z0-9_]*)"
    r"|(?P<path>[A-Za-z0-9_.~@+%-]*(?:/[A-Za-z0-9_.~@+%-]*)+"
    # A name that starts with a full stop, where a word could start; never a method called on a value.
    r"|(?:^|(?<=[\s\"'=:,\[]))\.[A-Za-z][A-Za-z0-9_.-]*(?![A-Za-z0-9_(])"
    # A bare file name, by its extension; never a call or a member of a value.
    r"|[A-Za-z0-9_@+-]+(?:\.[A-Za-z0-9_@+-]+)*\.(?:" + EXT + r")(?![A-Za-z0-9(]|\.[A-Za-z0-9]))"
    r"|(?P<joined>" + JOIN.pattern + r")"
    r"|(?P<word>[A-Za-z0-9]+)"
)


def words(text, is_hard, paths):
    """One stretch of a command, stripped by where each word sits."""
    def one(m):
        if m.group("kept"):
            return m.group("kept")
        if m.group("var"):
            name = m.group("var").lstrip("${")
            # A variable keeps its words in a long run too, so it reads as the one a command set.
            if len([w for w in re.split(r"[-_]+", name) if w]) >= 3:
                return m.group("var")[:-len(name)] + joined(name, False)
            return re.sub(r"[A-Za-z0-9]+", lambda a: atom(a.group(0), ALLOW[0]), m.group("var"))
        if m.group("path"):
            return re.sub(r"[A-Za-z0-9]+", lambda a: atom(a.group(0), ALLOW[paths]), m.group("path"))
        if m.group("joined"):
            return joined(m.group("joined"), is_hard)
        return hard(m.group("word")) if is_hard else atom(m.group("word"), ALLOW[0])
    return PIECE.sub(one, text)


def prepare(text):
    """A command with its layout and its repositories made neutral, before any word is judged."""
    text = slugs(layout(text))
    text = re.sub(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+", "user@example.com", text)
    return "".join(c if ord(c) < 128 else "x" for c in text)


def keeps(soft):
    """`soft` as clean takes it -> None for every long run, or {a run's place: None for the whole
    run, or the places of its lines that are kept}."""
    if soft == "all":
        return None
    return {s: None for s in soft if isinstance(s, int)} | {s[0]: set(s[1]) for s in soft if not isinstance(s, int)}


def clean(text, soft=(), paths=2):
    """One command or folder, stripped. `soft` is what is kept to the public vocabulary: "all", or
    a list whose members are a long run's place in runs(prepare(text)), or a pair of that place and
    the places of the lines of the run that are kept. `paths` is how much a path keeps."""
    global ALLOW
    if ALLOW is None:
        ALLOW = build_allow()
    learn(text)
    text = prepare(text)
    kept = keeps(soft)
    out, at = [], 0
    for i, (a, b) in enumerate(runs(text)):
        out.append(words(text[at:a], False, paths))
        if kept is None or kept.get(i, ()) is None:
            out.append(words(text[a:b], False, paths))
        else:
            lines = text[a:b].split("\n")
            out.append("\n".join(words(line, j not in kept.get(i, ()), paths) for j, line in enumerate(lines)))
        at = b
    text = "".join(out) + words(text[at:], False, paths)
    # claude-sync's secret scan refuses a send for any key named like a secret that is followed by a
    # long run of identifier characters, whatever the run is, so no such run is left behind one.
    return SHAPED.sub(lambda m: m.group(1) + "V" + str(STAND.setdefault("=" + m.group(2), len(STAND) + 1)), text)


if __name__ == "__main__":
    ALLOW = build_allow()
    args = sys.argv[1:]
    if args == ["vocab"]:
        print(len(ALLOW[0]), "words")
        print(" ".join(sorted(ALLOW[0])))
    else:
        level, kept = 2, ()
        if "--paths" in args:
            level = int(args[args.index("--paths") + 1])
        if "--soft" in args:
            given = args[args.index("--soft") + 1]
            # 0,2 keeps runs 0 and 2 whole; 1:0+3 keeps lines 0 and 3 of run 1.
            kept = "all" if given == "all" else [int(i) if ":" not in i else [int(i.split(":")[0]), [int(j) for j in i.split(":")[1].split("+")]] for i in given.split(",")]
        print(clean(sys.stdin.read(), kept, level), end="")
