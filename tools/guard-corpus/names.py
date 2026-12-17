#!/usr/bin/env python3
"""The names this Mac must never publish, read at run time and written in no file of this folder.

They come from the Mac's own project list (~/.claude/projects.local.txt, which the sync never
carries, or the file GUARD_CORPUS_PROJECTS names), from the address each listed checkout was cloned
from, and, where there is one, from two files: private-names.txt (one lower case name to a line), for the
people, vendors, files and figures the list leaves out, and private-slugs.txt (one owner/name to a
line), which build_fixture.py writes for the repositories the commands name that the list does not
hold. Each is read from the work folder and from the folder this Mac keeps them in for good,
~/.claude/state/guard-corpus (or the folder GUARD_CORPUS_PRIVATE names), wherever it is there.
A Mac with no project list builds nothing: with no names to scrub, nothing it wrote could be
trusted to be clean.
"""
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# Words a project's path shares with ordinary code: scrubbing them would change what a guard reads.
# A repository's name is replaced whole wherever it stands, so none of these is left from one.
GENERIC = set("app apps web new pro the try project projects claude plugins agent config sync documents and for".split())
# The repository these files are in, which is public, keeps its name.
PUBLIC = {"claude-config"}

# Where a command names a repository: after these comes owner/name, or the owner alone.
SPOT = re.compile(
    r"(?P<head>(?<![A-Za-z0-9_.-])repos/|--repo[ =]|(?<![A-Za-z0-9-])-R |github\.com[/:](?!repos/)|githubusercontent\.com/"
    r"|\bgh repo [a-z]+ (?:-\S+ )*|(?<![A-Za-z0-9_.-])orgs/|--owner[ =])"
    r"(?P<quote>[\"']?)(?P<owner>[A-Za-z0-9][A-Za-z0-9_.-]*)(?:/(?P<name>[A-Za-z0-9_.-]+))?"
)
# What follows an owner's stand in is a repository, but for the members of an organization's own page.
AFTER_OWNER = re.compile(r"(?<!orgs/)\b(org\d+)/([A-Za-z0-9_.-]*[A-Za-z0-9_-])")
GH_BEFORE =re.compile(r"(?:^|[;&|\n(]\s*)(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*gh\b[^;&|\n]*$")


def spots(text):
    """Each place `text` names a repository: (the match, the owner, the name or None)."""
    for m in SPOT.finditer(text):
        head = m.group("head")
        # -R is the repository only for gh: grep, cp and ls give the letter other meanings.
        if head == "-R " and not GH_BEFORE.search(text[:m.start()]):
            continue
        name = m.group("name")
        if head in ("orgs/", "--owner ", "--owner="):
            name = None
        elif head.startswith("gh repo ") and name is None:
            continue
        yield m, m.group("owner"), name


def core(name):
    """A repository's name without the .git or the full stop a command can end it with: (name, the rest)."""
    m = re.fullmatch(r"(.*?)((?:\.git)?\.*)", name)
    return m.group(1), m.group(2)


def words(slug):
    return [w for w in re.split(r"[-_.]+", slug) if w]


def pieces(slug, parts=True):
    """The patterns a name of several words is found by: the whole name and, with `parts`, each two
    words of it that stand together."""
    ws = words(slug)
    if len(ws) < 2:
        return []
    out = ["[-_.]".join(re.escape(w) for w in ws)]
    if parts and len(ws) > 2:
        out += [re.escape(a) + "[-_]" + re.escape(b) for a, b in zip(ws, ws[1:])]
    return [p for p in out if not any(re.fullmatch(p, pub, flags=re.I) for pub in PUBLIC)]


def found_by(slugs, learned):
    """Each pattern with the name it stands for: a listed name whole and by its parts, a learned one
    whole only, since two ordinary words of a repository nobody listed are found in any command."""
    out = {}
    for slug in slugs:
        for p in pieces(slug):
            out.setdefault(p, slug)
    for slug in learned:
        for p in pieces(slug, parts=False):
            out.setdefault(p, slug)
    return out


def work():
    """The private folder the raw commands are read from and written to, outside the repository."""
    w = os.environ.get("GUARD_CORPUS_WORK", "")
    if not w or not os.path.isdir(w):
        sys.exit("set GUARD_CORPUS_WORK to a private folder: the raw commands are written there")
    if os.path.realpath(w).startswith(os.path.realpath(REPO) + os.sep):
        sys.exit("GUARD_CORPUS_WORK is inside the repository: the raw commands must stay out of it")
    return w


def origin(checkout):
    """owner/name of the address a listed checkout was cloned from, or None where it has none."""
    path = os.path.join(HOME, checkout)
    if not os.path.isdir(path):
        return None
    try:
        got = subprocess.run(["git", "-C", path, "config", "--get", "remote.origin.url"], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired) as err:
        sys.exit(f"cannot ask git where {checkout} was cloned from ({err}): its repository's name would go unscrubbed")
    m = re.search(r"[/:]([A-Za-z0-9][A-Za-z0-9_.-]*)/([A-Za-z0-9_.-]+?)(?:\.git)?/?\s*$", got.stdout)
    return f"{m.group(1)}/{m.group(2)}" if m else None


def kept_lines(name):
    """The lines of one private file, from the work folder and from the folder kept for good."""
    folders = [os.environ.get("GUARD_CORPUS_WORK", ""), os.environ.get("GUARD_CORPUS_PRIVATE") or os.path.join(HOME, ".claude", "state", "guard-corpus")]
    out = []
    for folder in folders:
        path = os.path.join(folder, name)
        if folder and os.path.isfile(path):
            out += [l.strip() for l in open(path, encoding="utf-8") if l.strip() and not l.startswith("#")]
    return out


READ = None


def read():
    """(checkouts, orgs, names, slugs, learned): each project's folder under home, each GitHub
    owner, each word to scrub, each listed repository's name, and each name private-slugs.txt adds."""
    global READ
    if READ is not None:
        return READ
    path = os.environ.get("GUARD_CORPUS_PROJECTS") or os.path.join(HOME, ".claude", "projects.local.txt")
    try:
        text = open(path, encoding="utf-8").read()
    except OSError as err:
        sys.exit(f"cannot read the project list ({err}): with no names to scrub, nothing is built")
    checkouts = re.findall(r"^- `~/([^`]+)`", text, flags=re.M)
    listed = re.findall(r"\brepo ([A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)?)", text)
    listed += [o for o in (origin(c) for c in checkouts) if o]
    learned = [l for l in kept_lines("private-slugs.txt") if "/" in l]
    orgs = sorted({s.split("/")[0] for s in listed if "/" in s}, key=lambda o: (-len(o), o))
    names = set()
    for s in checkouts + listed + re.findall(r"`~/([^`]+)`", text) + [os.path.basename(HOME)]:
        names |= {w.lower() for w in re.findall(r"[A-Za-z]{3,}", s)}
    names -= GENERIC
    names |= {l.lower() for l in kept_lines("private-names.txt")}
    if not checkouts or not names:
        sys.exit(f"the project list at {path} names no project: with no names to scrub, nothing is built")
    slugs = {s.split("/")[-1].lower() for s in listed} - PUBLIC
    more = {s.split("/")[-1].lower() for s in learned} - PUBLIC - slugs
    READ = (checkouts, orgs, sorted(names), sorted(slugs), sorted(m for m in more if not any(p in m for p in PUBLIC)))
    return READ
