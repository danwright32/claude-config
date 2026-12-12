#!/usr/bin/env python3
# merge-selector.py: WHICH pull request, and in WHICH repository, the merge a command runs names,
# read from that merge's own words. Run by lib/merge-target.sh (mt__merge_selector), with the
# command in MT_CMD, never as an argument, so nothing in it is ever read as a flag of this script.
#
# It prints ONE line of seven tab separated fields for the FIRST merge the command runs directly:
#
#   repo    the repository it names as owner/name (a host other than github.com kept in front), or
#             empty when it names none, so gh takes the directory's
#   number  the pull request number it names, or empty
#   route   pr (gh pr merge), rest (gh api on a pull request's merge endpoint), graphql (a GraphQL
#             mutation that merges a pull request), untold (a merge whose pull request or repository
#             cannot be read from the command), or empty when it runs none
#   node    for graphql, the pull request's node id the mutation names; GitHub resolves it
#   pin     the commit the merge is pinned to (--match-head-commit, sha=, expectedHeadOid), or empty
#   why     for untold, which part could not be read: doc, spread, noid, many, endpoint, or for a
#             repository flag gh cannot read, repo (a value that is not [HOST/]OWNER/REPO) and norepo
#             (no value at all), claude-config#1186; and for a GraphQL document read from a file
#             (claude-config#4360), filedoc (it merges a pull request) and nofile (the file could
#             not be read); and address, for a call that names a merge and is sent to an address
#             nothing here can place (claude-config#4599); and for a merge naming no repository
#             itself whose GH_REPO cannot be told (claude-config#4873), envempty (it is set to
#             nothing), envfill (the shell fills its value in), envrepo (its value is no repository
#             gh can read), envdrop (a word after it may keep it from gh), envset (it is set
#             elsewhere in the line), envappend (it is written GH_REPO+=, which adds to a value
#             the command does not show) and envunread (the setting could not be found among the
#             command's words); and hostappend, for a merge with GH_HOST+= written in front,
#             which adds to a host the command does not show; and apirepo, for a merge through
#             gh api carrying a repository flag after `api`, which gh api does not take
#   detail  for untold, the words concerned (the endpoint, the file, the address gh would
#             request), for the sentence a gate says
#
# The line is printed once, at the end, and a run that finished exits 0. A run that ends without
# the line, or with any other exit status, is read by mt__read_selector as a reader that stopped,
# which every gate refuses: never as a command that runs no merge.
#
# One reader for both routes, because gh takes the repository and the number from the one command
# and a gate that reads either without the other asks one repository about another repository's
# pull request (claude-config#470). The gh api routes were added for claude-config#1181: before,
# `gh api -X PUT repos/<o>/<r>/pulls/<n>/merge` and a GraphQL mergePullRequest merged with no gate
# having read anything, while the overnight judge in the scope-modes mod already refused both.
# What counts as a merge through the API is pinned to that judge's own answer by a table both
# suites read (payload/mods/scope-modes/tests/api-merge-cases.ts), because two recognisers in two
# languages cannot share code and drift with nothing reporting it (L450).
#
# The gh pr merge reading is the one that lived inline in merge-target.sh until #1181. Since #1186 it
# finds the subcommand as gh does (gh_path), past flags written in front of it, takes the LAST
# repository flag as gh does, reads short flags clustered, and refuses a repository flag gh cannot read.
# Only the merge's own arguments count: a `gh pr view --repo x` earlier in the same command is about
# that view. A newline starts a new command the way a semicolon does, and the walk stops at the first
# token it cannot read.
import importlib.util
import json
import os
import re
import stat
import sys
import urllib.parse

# A word of the command that is not UTF-8 arrives as text that cannot be encoded again, and the
# answer that names it is still printed, with a mark where that text was.
sys.stdout.reconfigure(errors="replace")

cmd = os.environ.get("MT_CMD", "")
# A newline starts a new command the way a semicolon does, and a backslash before one does not.
# shlex reads both as ordinary whitespace, so they are rewritten before it sees them.
cmd = cmd.replace("\\\n", " ").replace("\n", " ; ")
OPENERS = {";", "&&", "||", "|", "&", "(", "{", "|&", ";;"}
ENDERS = OPENERS | {")", "}"}

# ---- where gh finds its subcommand ------------------------------------------------------------
# gh takes a subcommand's flags written IN FRONT of it: `gh -R o/x pr merge 7`, `gh pr -R o/x merge
# 7`, `gh -X PUT api repos/o/x/pulls/7/merge` (claude-config#1186). Which subcommand a command runs is
# read by lib/shell-words.py (gh_command, gh_path), the one reading of gh every gate asks, the bash
# gates through lib/push-scope.sh's ps_runs_gh (claude-config#1188): it finds the subcommand and
# action as gh's command library does and hands back the flags in front as the subcommand's own. It
# lived here for #1186; a copy here and another in each bash gate is how a flag in front came to be
# read by the merge gates and not by the closing keyword check (L613).
#
# `gh --squash pr merge 7` is a command named merge to gh, which it has none of, and it runs nothing
# (measured: `gh --web pr view 1` answers `unknown command "view"`); the overnight judge refuses it
# anyway, and the shared table says why the two differ there.
# Loaded as a module by its path, never leaving a bytecode cache in the hooks' lib/.
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location(
    "shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py"))
SW = importlib.util.module_from_spec(_spec)
# The merge gates read through coproc to the command behind it; the reader is asked before it loads.
SW.COPROC_PAST = True
_spec.loader.exec_module(SW)


# ---- the repository flag -----------------------------------------------------------------------
# gh reads -R and --repo as [HOST/]OWNER/REPO, or as an address when it has a scheme or starts with
# git@ (gh's ghrepo.FromFullName), and refuses anything else outright: measured on gh 2.89.0,
# `-R nonsense`, `-R a//b`, `-R a/b/c/d` and `-R o/r/` each answer `expected the "[HOST/]OWNER/REPO"
# format`. An EMPTY value is no repository to gh, which then reads the folder's (`--repo= pr view`
# answered for the checkout), so it is read here as none. A flag given no value at all (the last
# word) gh refuses too. The two refusals are untold merges (claude-config#1186): read as naming no
# repository, the gates would judge the checkout's pull request in its place (L75).
ADDRESS = re.compile(r"^[^:]+://")
# No repository flag given at all, which is not the same as one given an empty value or none.
MISSING = object()


def repo_flag_problem(value):
    """Why gh cannot read this -R value: "norepo" when the flag has none, "repo" when it is not
    [HOST/]OWNER/REPO; None when gh can read it."""
    if value is None:
        return "norepo"
    if value == "" or ADDRESS.match(value) or value.startswith("git@"):
        return None
    parts = value.split("/", 3)
    if len(parts) not in (2, 3) or "" in parts:
        return "repo"
    return None


def untold_repo(problem, value):
    return {"route": "untold", "why": problem, "detail": value or ""}


# ---- GH_REPO -----------------------------------------------------------------------------------
# gh merges in the repository GH_REPO names whenever the command names none itself: gh pr merge with
# no repository flag and no link, and gh api on an endpoint written with gh's placeholders (measured
# on gh 2.88.1; the flag wins over it, a link wins over both, and an endpoint naming its repository
# and a GraphQL merge are not moved by it). Read as naming no repository, such a merge would be
# judged as the folder's pull request while gh merges another's (claude-config#4873).
#
# The command arrives from its own name on, past its settings, so lib/merge-target.sh writes the
# setting that reaches gh back in front of it (mt__env_repo_front): GH_REPO=<value>, or, when
# whether one reaches gh cannot be told, MT_GH_REPO_UNTOLD=<kind>:<what> (drop and the word that
# may keep it from gh, set, fill, repo for a value that cannot be written here, append, unread).
# Only words written in front of the command are read here, so a word of gh's own that spells a
# setting is never one.
SETTING = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)(\+?)=(.*)$", re.S)
ENV_UNTOLD = {"drop": "envdrop", "set": "envset", "repo": "envrepo", "fill": "envfill", "append": "envappend"}
# What a repository gh can read is spelled with: an owner and a name, a host, an address. A value
# holding anything else is not read as one, whatever gh would make of it.
ENV_SPELLING = re.compile(r"^[A-Za-z0-9_.:/@-]+$")


def env_repo(words):
    """(GH_REPO's value as written in front of the command, or MISSING; the MT_GH_REPO_UNTOLD
    written there, or None). GH_REPO+= adds to a GH_REPO the command does not show, so it is one
    that cannot be told (append) wherever it stands among them."""
    value, untold, appended = MISSING, None, False
    for w in words:
        m = SETTING.match(w)
        if not m:
            break
        if m.group(1) == "GH_REPO":
            if m.group(2):
                appended = True
            else:
                value = m.group(3)
        elif m.group(1) == "MT_GH_REPO_UNTOLD" and not m.group(2):
            untold = m.group(3)
    return value, untold or ("append:" if appended else None)


def host_appended(words):
    """Whether GH_HOST+= stands among the settings written in front of the command, as itself or as
    lib/merge-target.sh marks it there (MT_GH_HOST_UNTOLD, mt__env_host_front). It adds to whatever
    GH_HOST holds in the session, which the command does not show, and gh sends every call that
    names no host of its own to the host GH_HOST names, so a merge behind it is one whose host
    cannot be told, whatever repository it names."""
    for w in words:
        m = SETTING.match(w)
        if not m:
            return False
        if (m.group(1) == "GH_HOST" and m.group(2)) or (m.group(1) == "MT_GH_HOST_UNTOLD" and not m.group(2)):
            return True
    return False


def from_env(found, env):
    """found, with the repository GH_REPO gives a merge that names none itself, or the refusal of one
    whose GH_REPO cannot be told: one that may not reach gh, one the shell fills in as it runs, one
    that is no repository gh can read, and an empty one. gh reads an empty GH_REPO as none and
    merges in the folder's, but an empty value is also what a variable never filled in leaves, so
    it is refused with the rest."""
    value, untold = env
    if not found or found.get("route") not in ("pr", "rest") or found.get("repo"):
        return found
    if untold is not None:
        kind, _, what = untold.partition(":")
        return untold_repo(ENV_UNTOLD.get(kind, "envunread"), what)
    if value is MISSING:
        return found
    if value == "":
        return untold_repo("envempty", "")
    if "$" in value or "`" in value or value.startswith("~"):
        return untold_repo("envfill", value)
    if not ENV_SPELLING.match(value) or repo_flag_problem(value):
        return untold_repo("envrepo", value)
    return dict(found, repo=norm(value))


# ---- gh pr merge -------------------------------------------------------------------------------
# The flags gh pr merge takes a VALUE for. A value is neither a flag nor the pull request, so
# without this list a commit sha or a message would be read as the thing being merged.
VALUED = {"--repo", "-R", "--body", "-b", "--body-file", "-F", "--subject", "-t",
          "--match-head-commit", "--author-email", "-A"}
# Its short flags that take a value, for a cluster such as `-sR owner/x` or `-sb 42`, which gh reads
# as pflag does: each letter a flag until one that takes a value, which takes the rest of the word or
# the next word (claude-config#1186; mod-kit's gh.ts reads `pr merge` with the same letters).
PR_MERGE_SHORT_VALUES = set("RbFtA")
LINK = re.compile(r"^(?:[a-z]+://)?([^/\s]+[.][^/\s]+)/([^/\s]+)/([^/\s]+)/pull/([0-9]+)(?:[/?#].*)?$")


def norm(v):
    v = re.sub(r"^[a-z]+://", "", v.strip())
    v = re.sub(r"[.]git$", "", v.rstrip("/"))
    if v.lower().startswith("github.com/"):
        v = v[len("github.com/"):]
    return v


def read_pr_merge(args):
    # The repository flag's value as written, or MISSING when no -R or --repo is given. gh takes the
    # LAST one (measured on gh 2.89.0: `-R a -R b` reads b), so each overwrites the one before.
    raw, link_repo, number, pin = MISSING, "", "", ""
    j, n = 0, len(args)
    while j < n:
        a = args[j]
        # The commit the merge is pinned to, read here as well as by block-red-merge.sh's own scan of
        # the typed text, which looks for gh at the head of a command and so cannot see the flag of a
        # merge behind env or sudo (claude-config#1181).
        if a == "--match-head-commit" and j + 1 < n:
            pin = pin or args[j + 1]
        elif a.startswith("--match-head-commit="):
            pin = pin or a[len("--match-head-commit="):]
        if a in ("--repo", "-R"):
            raw = args[j + 1] if j + 1 < n else None
            j += 2
            continue
        if a.startswith("--repo="):
            raw = a[len("--repo="):]
        elif a in VALUED:
            j += 2
            continue
        elif a.startswith("--"):
            pass
        elif a.startswith("-") and len(a) > 1:
            # A cluster of short flags, read as gh reads it.
            for k in range(1, len(a)):
                if a[k] in PR_MERGE_SHORT_VALUES:
                    value = a[k + 1:]
                    if not value:
                        value = args[j + 1] if j + 1 < n else None
                        j += 1
                    if a[k] == "R":
                        raw = value
                    break
        else:
            m = LINK.match(a)
            if m and not link_repo:
                host, owner, name = m.group(1), m.group(2), re.sub(r"[.]git$", "", m.group(3))
                link_repo = owner + "/" + name
                if host.lower() != "github.com":
                    link_repo = host + "/" + link_repo
                number = number or m.group(4)
            elif a.isdigit() and not number:
                number = a
        j += 1
    repo = ""
    if raw is not MISSING:
        problem = repo_flag_problem(raw)
        if problem:
            return untold_repo(problem, raw)
        repo = norm(raw)
    return {"repo": link_repo or repo, "number": number, "route": "pr", "pin": pin}


# ---- gh api ------------------------------------------------------------------------------------
# Read as gh reads its flags (pflag), as the mods' one reader of gh does (mod-kit/hooks/gh.ts): a
# value attached (-XPUT, --method=PUT) or apart, short flags clustered until one taking a value.
API_SHORT_VALUES = set("XfFHpqt")
API_LONG_VALUES = {"--method", "--field", "--raw-field", "--header", "--input", "--jq", "--preview",
                   "--cache", "--hostname", "--template"}
FIELD_FLAGS = {"-f", "-F", "--field", "--raw-field"}
API = "https://api.github.com/"
PLACEHOLDER = re.compile(r"^(?:\{owner\}|:owner|\{repo\}|:repo)$")
# The mutations that merge a PULL REQUEST, now or once its checks pass. mergeBranch merges one branch
# into another with no pull request, so no gate has a pull request to read for it; the overnight
# judge refuses it as a merge all the same, and the shared table says why the two differ there.
PR_MERGE_MUTATION = re.compile(r"^(?:mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest)$")
IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def api_flags(args):
    flags, plain = [], []
    j, n = 0, len(args)
    while j < n:
        a = args[j]
        if a == "--":
            plain.extend(args[j + 1:])
            break
        if a.startswith("--"):
            if "=" in a:
                name, value = a.split("=", 1)
                flags.append((name, value))
            elif a in API_LONG_VALUES and j + 1 < n:
                flags.append((a, args[j + 1]))
                j += 1
            else:
                flags.append((a, True))
        elif a.startswith("-") and len(a) > 1:
            for k in range(1, len(a)):
                letter = a[k]
                if letter in API_SHORT_VALUES:
                    attached = a[k + 1:]
                    if attached:
                        flags.append(("-" + letter, attached))
                    elif j + 1 < n:
                        flags.append(("-" + letter, args[j + 1]))
                        j += 1
                    else:
                        flags.append(("-" + letter, True))
                    break
                flags.append(("-" + letter, True))
        else:
            plain.append(a)
        j += 1
    return flags, plain


def endpoint_repo(e):
    """("checkout", "") for gh's own placeholders, ("repo", owner/name), or ("untold", "")."""
    if e.startswith(API):
        path = e[len(API):]
    elif e.startswith("https://"):
        path = None
    else:
        path = e[1:] if e.startswith("/") else e
    if path is not None and path.startswith("repos/"):
        m = re.match(r"^repos/([^/?#]+)/([^/?#]+)", path)
        if not m:
            return ("untold", "")
        owner, name = m.group(1), m.group(2)
        # gh fills both placeholders from the directory's repository; one beside a real name is a
        # repository that cannot be told from here.
        if PLACEHOLDER.match(owner) and PLACEHOLDER.match(name):
            return ("checkout", "")
        if PLACEHOLDER.match(owner) or PLACEHOLDER.match(name):
            return ("untold", "")
        return ("repo", owner + "/" + name)
    return ("untold", "")


def args_after(doc, i):
    """The text of the argument list a field opens at i, or empty when it takes none."""
    n = len(doc)
    while i < n and doc[i] in " \t\r\n,":
        i += 1
    if i >= n or doc[i] != "(":
        return ""
    depth, start, i = 0, i + 1, i
    while i < n:
        c = doc[i]
        if c == '"':
            i += 1
            while i < n and doc[i] != '"':
                if doc[i] == "\\":
                    i += 1
                i += 1
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return doc[start:i]
        i += 1
    return doc[start:]


def operations(doc):
    """The document's operations and their top level fields, as operations() in mod-kit's
    hooks/apimerge.ts reads them, each field with the text of its arguments."""
    out = []
    depth = parens = 0
    pending = None
    op = None
    i, n = 0, len(doc)
    while i < n:
        c = doc[i]
        if c == '"':
            i += 1
            while i < n and doc[i] != '"':
                if doc[i] == "\\":
                    i += 1
                i += 1
        elif c == "#":
            while i < n and doc[i] != "\n":
                i += 1
        elif c == "{":
            # A document's shorthand `{ ... }` is a query.
            if depth == 0:
                op = {"kind": pending or "query", "fields": [], "spreads": False}
                out.append(op)
            pending = None
            depth += 1
        elif c == "}":
            depth -= 1
        elif c == "(":
            parens += 1
        elif c == ")":
            parens -= 1
        elif c == "." and doc.startswith("...", i):
            if depth == 1 and op is not None:
                op["spreads"] = True
            i += 2
            after = re.match(r"\s*(?:on\s+)?[A-Za-z_][A-Za-z0-9_]*", doc[i + 1:])
            if after:
                i += len(after.group(0))
        elif c == "@" and i + 1 < n and re.match(r"[A-Za-z_]", doc[i + 1]):
            i += len(IDENT.match(doc, i + 1).group(0))
        elif re.match(r"[A-Za-z_]", c):
            word = IDENT.match(doc, i).group(0)
            i += len(word) - 1
            if depth == 0 and parens == 0 and word in ("query", "mutation", "subscription", "fragment"):
                pending = word
            # An alias (`a: mergePullRequest`) names the field after it.
            elif depth == 1 and parens == 0 and op is not None and not re.match(r"\s*:", doc[i + 1:]):
                op["fields"].append((word, args_after(doc, i + 1)))
        i += 1
    return out


def arg_value(args, name, variables):
    """A string argument of the mutation's input, written in it or passed as a variable; None when
    it cannot be read."""
    m = re.search(r"\b" + name + r"\s*:\s*(?:\"((?:[^\"\\]|\\.)*)\"|\$([A-Za-z_][A-Za-z0-9_]*))", args)
    if m:
        if m.group(1) is not None:
            return m.group(1)
        return variables.get(m.group(2))
    # The whole input passed as one variable, its keys sent as gh's nested fields (input[key]=value).
    m = re.search(r"\binput\s*:\s*\$([A-Za-z_][A-Za-z0-9_]*)", args)
    if m:
        return variables.get(m.group(1) + "[" + name + "]")
    return None


def api_repo_flag(after):
    """(the first repository flag written after `api`, as written, or None; the words without any).
    Read as gh pr reads one: -R and --repo take the next word, --repo=x and -Rx carry theirs."""
    flagged, stripped = None, []
    j, n = 0, len(after)
    while j < n:
        a = after[j]
        if a in ("-R", "--repo"):
            flagged = flagged or (a + " " + after[j + 1] if j + 1 < n else a)
            j += 2
            continue
        if a.startswith("--repo=") or (a.startswith("-R") and len(a) > 2):
            flagged = flagged or a
        else:
            stripped.append(a)
        j += 1
    return flagged, stripped


def read_api(front, after, env):
    """The merge a gh api call makes, as read_api_route reads it from the flags written in front of
    `api` and the words after it, held to a repository flag in front (claude-config#1186) and to
    GH_REPO (from_env). gh api takes no -R and refuses a call carrying one, but the overnight judge
    reads one in front as naming the repository of an endpoint written with gh's placeholders, and
    the shared table holds the two to one answer: that repository when gh can read it, a refusal
    when it cannot.

    A repository flag AFTER `api` is read two ways, since nothing says which a later gh would
    choose: as the words stand, where -R takes no value and the word after it is the endpoint, and
    with the flag and its value taken out. A call that merges under either is a merge whose
    repository cannot be told (claude-config#4873), so no call read as a merge without this is
    read as none with it."""
    flagged, stripped = api_repo_flag(after)
    named, rest = MISSING, []
    j, n = 0, len(front)
    while j < n:
        a = front[j]
        if a in ("-R", "--repo"):
            named = front[j + 1] if j + 1 < n else None
            j += 2
            continue
        if a.startswith("--repo="):
            named = a[len("--repo="):]
        elif a.startswith("-R") and len(a) > 2:
            named = a[2:]
        else:
            rest.append(a)
        j += 1
    found = read_api_route(rest + list(after), named)
    if flagged is not None:
        if found or read_api_route(rest + stripped, named):
            return untold_repo("apirepo", flagged)
        return None
    if found and named is not MISSING:
        problem = repo_flag_problem(named)
        if problem:
            return untold_repo(problem, named)
    return from_env(found, env)


# ---- a document gh reads from a file -------------------------------------------------------------
# gh api reads the request's GraphQL document from a file when told to (-F query=@file, or the whole
# request body with --input file), and the command then names no merge (claude-config#4360).
# merge-target.sh asks for the file to be read (MT_DOC_FILES=1) only for a command that names no
# merge anywhere: one that does was refused before any file was read, and still is, so reading a
# file lets through nothing that was refused without it. MT_DOC_DIR is the folder a relative name
# is read from, empty when the command's gh api calls stand in more than one folder or in one that
# cannot be told. -f sends the text after the equals sign as it is, so it names no file.
READ_DOCS = os.environ.get("MT_DOC_FILES") == "1"
DOC_DIR = os.environ.get("MT_DOC_DIR", "")
# Looked for as plain text anywhere in what the file holds, comments and strings included: a
# fragment a mutation spreads is written in the same document, so a merge reached through one is
# found without following it, and a read of mergeable or mergeStateStatus is not one of these
# names. No edge of a word is asked for on either side, because what stands beside a name is the
# writer's to choose (the last letter of an escape, say). A document that holds a name inside a
# longer word is refused with the rest, which is the safe side to be wrong on.
MERGE_NAMES = ("mergePullRequest", "enablePullRequestAutoMerge", "enqueuePullRequest")
# The most of a document that is read, 1 MiB. A GraphQL document or request body is far smaller,
# and a file over this is refused as unread, since a part of one says nothing about the rest.
DOC_MAX_BYTES = 1048576


def merge_name_in(held):
    """The first merge name `held` holds, text or bytes, or None."""
    for name in MERGE_NAMES:
        if (name if isinstance(held, str) else name.encode("ascii", "strict")) in held:
            return name
    return None


class Pairs(list):
    """A JSON object as the parser read it: its keys and values in the order written, so a key
    written twice keeps both of its values."""


def body_strings(text):
    """Every key and every string a JSON text holds, at any depth, as the parser read them: the
    parser reads the escapes, and no value is dropped for a later one of the same key. Raises
    what the parser raises. It walks with a list of its own, so nesting the parser followed does
    not stop it."""
    out, todo = [], [json.loads(text, object_pairs_hook=Pairs)]
    while todo:
        value = todo.pop()
        if isinstance(value, str):
            out.append(value)
        elif isinstance(value, Pairs):
            for key, inner in value:
                out.append(key)
                todo.append(inner)
        elif isinstance(value, list):
            todo.extend(value)
    return out


def names_device(path):
    """Whether `path` is under /dev or /proc, as written or once its links are followed: a device
    or an open descriptor (/dev/stdin, /dev/fd/0). What this reader would find there is its own,
    which holds nothing when a command is typed, and gh reads the call's. Capitals count as the
    same name, as they do on a disk that does not tell them apart."""
    for p in (os.path.normpath(path), os.path.realpath(path)):
        p = "/" + p.lstrip("/").lower()
        if p in ("/dev", "/proc") or p.startswith(("/dev/", "/proc/")):
            return True
    return False


def file_document(name, body):
    """What a GraphQL document in the file `name` makes of the call: None when it merges no pull
    request, else an untold merge, `filedoc` for a document that merges one and `nofile` for a file
    that could not be read. Only a regular file of at most DOC_MAX_BYTES is read, links followed:
    a device, an open descriptor, a pipe, a folder and a larger file are each one that could not
    be. `body` is true for --input, whose file is the whole request, JSON: its bytes are
    searched first, then every key and every string a parser reads from it. A body whose JSON
    cannot be parsed is one that could not be read."""
    path = name
    if body and name.startswith("~/"):
        # A word a typed command starts with a tilde is one the shell fills in before gh sees it.
        path = os.path.expanduser(name)
    if not os.path.isabs(path):
        if not DOC_DIR:
            return {"route": "untold", "why": "nofile",
                    "detail": "%s: the folder it is read from cannot be told from the command" % name}
        path = os.path.join(DOC_DIR, path)
    if names_device(path):
        return {"route": "untold", "why": "nofile",
                "detail": "%s: it is a device or an open descriptor, and what gh reads from one is not here to read" % path}
    try:
        # Asked before the open: opening a pipe waits for its writer, and takes what gh was to read.
        if not stat.S_ISREG(os.stat(path).st_mode):
            return {"route": "untold", "why": "nofile",
                    "detail": "%s: it is not a regular file, and only one is read here" % path}
        with open(path, "rb") as f:
            data = f.read(DOC_MAX_BYTES + 1)
    except OSError as e:
        return {"route": "untold", "why": "nofile", "detail": "%s: %s" % (path, e.strerror or "it could not be opened")}
    if len(data) > DOC_MAX_BYTES:
        return {"route": "untold", "why": "nofile",
                "detail": "%s: it holds more than %d bytes, and no more than that is read here" % (path, DOC_MAX_BYTES)}
    # The bytes are searched before anything parses them, so a body no parser gets through is
    # still read.
    found = merge_name_in(data)
    if not found and body:
        # A body that is not JSON this reader can parse (bytes that are not UTF-8, another
        # encoding, nesting past what the parser follows) is one it did not read, whatever kind
        # of error it stops with. Nothing here reads an escape itself: the parser does.
        try:
            strings = body_strings(data.decode("utf-8", "strict"))
        except Exception as e:  # noqa: BLE001
            return {"route": "untold", "why": "nofile",
                    "detail": "%s: it is a request body whose JSON could not be read (%s)" % (path, type(e).__name__)}
        for held in strings:
            found = merge_name_in(held)
            if found:
                break
    if found:
        return {"route": "untold", "why": "filedoc", "detail": "%s: %s" % (path, found)}
    return None


def named_document(flags, fields, has_input):
    """The answer for a GraphQL call whose document is not written in the command, when files are
    read: file_document's for the file it names, and None for a call that names none or reads
    standard input, which is not here to read. The guard on gh reads standard input where the call
    runs and names the file it kept it in (lib/merge-gates.sh)."""
    if has_input:
        names = [v for k, v in flags if k == "--input" and isinstance(v, str)]
        name, body = (names[-1] if names else ""), True
    else:
        q = [v for k, v in fields if v.startswith("query=")]
        name, body = (q[-1][len("query=@"):] if q else ""), False
    if name in ("", "-"):
        return None
    return file_document(name, body)


# ---- where gh sends a gh api call ----------------------------------------------------------------
# gh sends a call wherever its address leads, so what a call does is read from the address gh
# requests, never from one spelling of it (claude-config#4599). Measured on gh 2.89.0, and held to
# the real gh by test-merge-target.sh, which asks it for each spelling against a closed port:
# The bare word graphql is the host's GraphQL address, and the one spelling gh sends as GraphQL
# itself, with every field but the query a variable. An address holding :// is requested as
# written, whatever --hostname says, its scheme in lower case. Anything else is put after the
# host's REST prefix, less one leading slash, so /graphql is GitHub's GraphQL address too, with its
# fields left as the body's own keys. {owner}, {repo}, {branch} and their :name forms are filled in
# from the checkout first, so an address holding one outside repos/{owner}/{repo} ends wherever
# that checkout says.
# What GitHub's servers make of a path that is not written exactly (capitals, a trailing slash,
# an escape, a dot segment, a second slash, a backslash, punctuation after the word, another host
# or port) is not measured, since asking them is a request to GitHub. So an address is PLACED only when it is exactly GitHub's GraphQL
# address or a plainly written merge endpoint, and one that could be either under a looser
# reading is unplaced: a call sent there is refused when it names a merge.
GITHUB_GRAPHQL = ("https", "api.github.com", "/graphql")
FILLED = re.compile(r":(?:owner|repo|branch)\b|\{(?:owner|repo|branch)\}")
# Stand ins for a placeholder in a path: the branch's, which may hold slashes, and a name's.
BRANCH_MARK, NAME_MARK = "\x00", "\x01"
NAME = r"(?!\.{1,2}/)(?:[A-Za-z0-9._-]+|\{owner\}|:owner|\{repo\}|:repo)"
PLAIN_MERGE = re.compile(r"^(?:/api/v3)?/repos/" + NAME + "/" + NAME + r"/pulls/[0-9]+/merge/?$")


def api_bases(host):
    """The REST prefix and the GraphQL address gh uses for --hostname's value, as written."""
    h = host.lower()
    if h == "github.localhost":
        return "http://api.%s/" % host, "http://api.%s/graphql" % host
    if h == "github.com" or h.endswith((".github.com", ".ghe.com")):
        return "https://api.%s/" % host, "https://api.%s/graphql" % host
    return "https://%s/api/v3/" % host, "https://%s/api/graphql" % host


def requested(endpoint, host):
    """The address gh requests for an endpoint, its placeholders left as written. gh sends a
    backslash in a path as its escape."""
    rest, graphql = api_bases(host or "github.com")
    if endpoint == "graphql":
        return graphql
    endpoint = endpoint.replace("\\", "%5C")
    if "://" in endpoint:
        scheme, after = endpoint.split("://", 1)
        return scheme.lower() + "://" + after
    return rest + (endpoint[1:] if endpoint.startswith("/") else endpoint)


def url_parts(url):
    """An address as (scheme, authority, path), its query and fragment left out."""
    scheme, after = url.split("://", 1)
    cut = min([k for k in (after.find(c) for c in "/?#") if k != -1] or [len(after)])
    return scheme, after[:cut], re.split(r"[?#]", after[cut:], maxsplit=1)[0]


def loose_segments(path):
    """The path's segments as a server reading it loosely might take them: escapes undone,
    capitals lowered, a backslash taken as a slash, spaces at an edge dropped, and empty and dot
    segments resolved. A placeholder gh fills in is a mark, but for {owner} and {repo} standing
    whole where repos/{owner}/{repo} has them, which name a repository and nothing else. None for
    a path whose escapes are nested deeper than this undoes, which was read to no end."""
    text = FILLED.sub(lambda m: BRANCH_MARK if "branch" in m.group(0) else NAME_MARK, path)
    for _ in range(8):
        text = urllib.parse.unquote(text)
    if urllib.parse.unquote(text) != text:
        return None
    segs = []
    for seg in text.lower().replace("\\", "/").split("/"):
        seg = seg.strip()
        if seg == "..":
            del segs[-1:]
        elif seg not in ("", "."):
            segs.append(seg)
    return ["{}" if seg == NAME_MARK and "repos" in segs[max(i - 2, 0):i] else seg
            for i, seg in enumerate(segs)]


def filled(seg):
    """Whether a loosely read segment holds a placeholder, and so is whatever the checkout says."""
    return BRANCH_MARK in seg or NAME_MARK in seg


def could_be(seg, word):
    """Whether a loosely read segment may be `word` to a server: the word, the word with anything
    but a letter or a digit after it (a format after a dot, a parameter after a semicolon), or a
    segment holding a placeholder."""
    return (seg.startswith(word) and not seg[len(word):len(word) + 1].isalnum()) or filled(seg)


def could_be_number(seg):
    """The same for a pull request's number: digits, with anything but a letter or a digit after
    them, or a segment holding a placeholder."""
    digits = re.match(r"[0-9]+", seg)
    return bool(digits and not seg[digits.end():digits.end() + 1].isalnum()) or filled(seg)


def api_address(endpoint, host):
    """Where gh sends the call and what may stand there: the address, then for GitHub's GraphQL
    address and for a pull request's merge endpoint each "placed" (it is exactly that), "unplaced"
    (a looser reading of the address could be that) or "" (it is not that)."""
    url = requested(endpoint, host)
    scheme, authority, path = url_parts(url)
    segs = loose_segments(path)
    if segs is None:
        # A path not read to its end may be either one, and holding an escape it is exactly neither.
        return {"url": url, "graphql": "unplaced", "merge": "unplaced"}
    graphql = merge = ""
    if (scheme, authority.lower(), path) == GITHUB_GRAPHQL:
        graphql = "placed"
    elif segs and could_be(segs[-1], "graphql"):
        graphql = "unplaced"
    if PLAIN_MERGE.match(path):
        merge = "placed"
    elif len(segs) >= 3 and could_be(segs[-3], "pulls") and could_be(segs[-1], "merge") \
            and could_be_number(segs[-2]):
        merge = "unplaced"
    elif segs and BRANCH_MARK in segs[-1] and "pulls" in segs[:-1]:
        # A branch's name may hold slashes, so one filled in last may be the number and the word.
        merge = "unplaced"
    return {"url": url, "graphql": graphql, "merge": merge}


def sent_variables(sent, grouped):
    """The variables gh sends with a document. Sent by the bare word graphql, every field but the
    query is one. Any other spelling leaves the fields as the body's own keys, so only a field
    written under variables[...] is a variable, and a variables field of its own is one string
    nothing here reads."""
    if grouped:
        return {k: v for k, v in sent.items() if k != "query"}
    if "variables" in sent:
        return {}
    out = {}
    for key, value in sent.items():
        m = re.match(r"^variables\[([^\[\]]+)\](.*)$", key)
        if m:
            out[m.group(1) + m.group(2)] = value
    return out


def read_graphql(flags, fields, has_input, sent, grouped):
    """The merge a call sent to GitHub's GraphQL address makes, from its document."""
    # The document, from its query field, as mod-kit's queryOf reads it: none from --input, or
    # from a file through -F query=@file.
    query = None
    if not has_input:
        q = [(k, v) for k, v in fields if v.startswith("query=")]
        if q:
            k, v = q[-1]
            v = v[len("query="):]
            query = None if (k in ("-F", "--field") and v.startswith("@")) else v
    if query is None:
        if READ_DOCS:
            return named_document(flags, fields, has_input)
        detail = ""
        for k, v in fields:
            if v.startswith("query="):
                detail = v[len("query="):]
        return {"route": "untold", "why": "doc", "detail": detail or ("--input" if has_input else "")}
    merges = []
    for op in operations(query):
        if op["kind"] != "mutation":
            continue
        if op["spreads"]:
            return {"route": "untold", "why": "spread"}
        merges.extend(f for f in op["fields"] if PR_MERGE_MUTATION.match(f[0]))
    if not merges:
        return None
    if len(merges) > 1:
        return {"route": "untold", "why": "many"}
    variables = sent_variables(sent, grouped)
    node = arg_value(merges[0][1], "pullRequestId", variables)
    if not node:
        return {"route": "untold", "why": "noid", "detail": merges[0][0]}
    pin = arg_value(merges[0][1], "expectedHeadOid", variables) or ""
    return {"route": "graphql", "node": node, "pin": pin}


def read_unplaced(flags, fields, has_input, url):
    """The answer for a call sent where a GraphQL address may stand and nothing here can say: an
    untold merge when what it sends names one, None when it names none. What stands there, and
    how it reads the body, are both unknown, so a name is looked for as plain text in every
    field, and a document from a file is read as it is for GitHub's own address. One that cannot
    be read keeps the refusal that says so."""
    if any(merge_name_in(v) for _, v in fields):
        return {"route": "untold", "why": "address", "detail": url}
    if not has_input and not any(k in ("-F", "--field") and v.startswith("query=@") for k, v in fields):
        return None
    found = read_graphql(flags, fields, has_input, {}, False)
    if found and found.get("why") == "filedoc":
        return {"route": "untold", "why": "address", "detail": url}
    return found


def read_api_route(args, named):
    flags, plain = api_flags(args)
    endpoint = plain[0] if plain else ""
    fields = [(k, v) for k, v in flags if k in FIELD_FLAGS and isinstance(v, str)]
    has_input = any(k == "--input" for k, _ in flags)
    methods = [v for k, v in flags if k in ("-X", "--method") and isinstance(v, str)]
    method = methods[-1].upper() if methods else ("POST" if fields or has_input else "GET")
    named_host = [v for k, v in flags if k == "--hostname" and isinstance(v, str)]
    named_host = named_host[-1] if named_host else ""
    # An address written whole names its own host, and --hostname says nothing about it.
    host = "" if "://" in endpoint else named_host.lower()
    # Each field as the variable or parameter it sends; a -F value read from a file is unknown.
    sent = {}
    for k, v in fields:
        if "=" not in v:
            continue
        key, value = v.split("=", 1)
        sent[key] = None if (k in ("-F", "--field") and value.startswith("@")) else value

    where = api_address(endpoint, named_host)
    if where["graphql"] == "placed":
        return read_graphql(flags, fields, has_input, sent, endpoint == "graphql")
    if where["graphql"] == "unplaced":
        found = read_unplaced(flags, fields, has_input, where["url"])
        if found:
            return found

    # REST: a pull request's merge endpoint, by any method but GET, as the overnight judge reads it.
    if method == "GET" or not where["merge"]:
        return None
    if where["merge"] == "unplaced":
        return {"route": "untold", "why": "address", "detail": where["url"]}
    # The query and the fragment say nothing about which pull request the endpoint names.
    endpoint = re.split(r"[?#]", endpoint, maxsplit=1)[0]
    m = re.search(r"/pulls/([0-9]+)/merge/?$", endpoint)
    kind, repo = endpoint_repo(endpoint)
    # gh's placeholders name the checkout's repository, and a repository flag in front names another.
    if kind == "checkout" and isinstance(named, str) and named:
        kind, repo = "repo", norm(named)
    if kind == "untold" or (kind == "checkout" and host and host != "github.com"):
        return {"route": "untold", "why": "endpoint", "detail": endpoint}
    # --hostname names the host of an owner/name; a repository flag that names its own host
    # (ghe.example.com/o/r) keeps that one, never with this one added in front again.
    if repo and host and host != "github.com" and repo.count("/") == 1:
        repo = host + "/" + repo
    return {"route": "rest", "repo": repo, "number": m.group(1), "pin": sent.get("sha") or ""}


# ---- the walk ----------------------------------------------------------------------------------
# The shared reader's tokens (claude-config#3322), cut as this file's own lexer cut them (a # starts
# a comment, and the walk stops at the first token it cannot read), but for a redirection: its
# descriptor number stays with its operator, and an operator written outside quotes is marked as
# one, so gh_command takes it out with its target. Read by a lexer of this file's own, `gh
# 2>/dev/null pr merge 7` was a subcommand named 2 that named no pull request, `gh pr merge
# 2>/dev/null 7` named pull request 2, and `gh api >/dev/null -X PUT repos/o/x/pulls/7/merge` was
# a call to an endpoint named >, which is no merge.
toks = SW.shell_tokens(cmd, commenters="#", partial=True)

found = None
at_start, i, n = True, 0, len(toks)
while i < n:
    t = toks[i]
    if at_start and t not in ENDERS:
        k = i
        while k < n and toks[k] not in ENDERS:
            k += 1
        # The command from its first word to the next separator, read by the one reading of gh: past
        # its assignments, any rtk, env or sudo, and gh's flags written in front of the subcommand.
        g = SW.gh_command(toks[i:k])
        if g:
            sub, act, front, after = g
            env = env_repo(toks[i:k])
            if sub == "pr" and act == "merge":
                found = from_env(read_pr_merge(front + after), env)
            elif sub == "api":
                found = read_api(front, after, env)
            if found and found.get("route") != "untold" and host_appended(toks[i:k]):
                found = untold_repo("hostappend", "")
            if found:
                break
        i = k
        at_start = False
        continue
    at_start = t in OPENERS
    i += 1


def field(name):
    return str((found or {}).get(name, "")).replace("\t", " ").replace("\n", " ")


print("\t".join(field(f) for f in ("repo", "number", "route", "node", "pin", "why", "detail")), end="")
