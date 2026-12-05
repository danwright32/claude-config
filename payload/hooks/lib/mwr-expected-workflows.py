#!/usr/bin/env python3
"""Which of a head's workflows GitHub runs on its pull request (claude-config#4317).

merge-when-ready.sh asks this before it calls a head green, so a finished check from something else
(Dependabot's, a commit status) is never read as the head's own CI having run.

Usage: mwr-expected-workflows.py <base branch> <folder>, the folder holding workflows.tsv (one line
per workflow file, "<n><TAB><path>", its text in wf<n>), files.txt (the files the pull request
changes, one per line) and disabled.json (an object mapping each workflow GitHub lists as not active
to its state, which the skip line names). Files, not arguments, since a repository's workflows can
outgrow what a system allows one argument to carry.

Prints one line per workflow that runs on pull_request, tab separated: "run" or "skip", its path, its
name (its path when it has none, as GitHub names it), and why ("" for a plain run). A workflow not
triggered by pull_request prints nothing; pull_request_target is left out, since its run belongs to
the base, not the head. Filters are judged as GitHub documents them: branches against the base,
paths against the changed files, types against the events a push to the pull request sends. Only
the top level name and on are read, with a small YAML reader; triggers it cannot read, in a file
that names pull_request, print "run", so a misread waits rather than merges.
"""
import json
import os
import re
import sys

PUSH_TYPES = {"opened", "synchronize", "reopened"}
UNREAD_WHY = "its triggers could not be read here, so it is waited for as if it runs"


class Unread(Exception):
    pass


def strip_comment(line):
    out, quote = [], None
    for i, ch in enumerate(line):
        if quote:
            quote = None if ch == quote else quote
        elif ch in "\"'" and (i == 0 or line[i - 1] in " \t[{,:-"):
            quote = ch
        elif ch == "#" and (i == 0 or line[i - 1] in " \t"):
            break
        out.append(ch)
    return "".join(out).rstrip()


def scalar(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "\"'":
        return s[1:-1]
    return None if s in ("", "~", "null") else s


def flow(s):
    s = s.strip()
    if s.startswith("[") and s.endswith("]"):
        inner = s[1:-1].strip()
        return [scalar(x) for x in inner.split(",")] if inner else []
    if s == "{}":
        return {}
    if s[:1] in ("[", "{", "|", ">", "&", "*", "!"):
        raise Unread
    return scalar(s)


KEY = re.compile(r"""^("[^"]*"|'[^']*'|[^\s"'][^:]*?)\s*:(?:\s+(.*))?$""")


def block(lines, i, ind):
    """The mapping or sequence of scalars at indent ind from lines[i], and the index after it."""
    if lines[i][1] == "-" or lines[i][1].startswith("- "):
        seq = []
        while i < len(lines) and lines[i][0] == ind and (lines[i][1] == "-" or lines[i][1].startswith("- ")):
            item = lines[i][1][1:].strip()
            if not item:
                raise Unread
            if KEY.match(item):
                # A mapping as an item (- cron: '0 7 * * *'): its first key sits after the dash, and
                # the lines indented past the dash continue it.
                at = ind + len(lines[i][1]) - len(item)
                sub, i = [(at, item)], i + 1
                while i < len(lines) and lines[i][0] > ind:
                    sub.append(lines[i])
                    i += 1
                val, used = block(sub, 0, at)
                if used != len(sub):
                    raise Unread
                seq.append(val)
                continue
            seq.append(flow(item))
            i += 1
        return seq, i
    out = {}
    while i < len(lines) and lines[i][0] == ind:
        m = KEY.match(lines[i][1])
        if not m:
            raise Unread
        key, rest = scalar(m.group(1)), (m.group(2) or "").strip()
        i += 1
        if rest:
            out[key] = flow(rest)
        elif i < len(lines) and (lines[i][0] > ind or (lines[i][0] == ind and lines[i][1].startswith("-"))):
            out[key], i = block(lines, i, lines[i][0])
        else:
            out[key] = None
    if i < len(lines) and lines[i][0] > ind:
        raise Unread
    return out, i


def top_level(text):
    """name and on, the two top level keys read, as (name, on); on is Unread when it cannot be read."""
    lines = []
    for raw in text.splitlines():
        line = strip_comment(raw)
        if line.strip() and line.strip() != "---":
            lines.append((len(line) - len(line.lstrip(" ")), line.strip()))
    name, on = None, None
    for n, (ind, line) in enumerate(lines):
        m = KEY.match(line) if ind == 0 else None
        if not m:
            continue
        key, rest = scalar(m.group(1)), (m.group(2) or "").strip()
        if key == "name" and rest:
            name = scalar(rest)
        elif key in ("on", "true"):
            try:
                if rest:
                    on = flow(rest)
                elif n + 1 < len(lines) and lines[n + 1][0] > 0:
                    end = n + 1
                    while end < len(lines) and lines[end][0] > 0:
                        end += 1
                    on, used = block(lines[n + 1:end], 0, lines[n + 1][0])
                    if used != end - n - 1:
                        raise Unread
            except Unread:
                on = Unread
    return name, on


def glob(p):
    out, i = "", 0
    while i < len(p):
        if p.startswith("**/", i):
            out, i = out + "(?:.*/)?", i + 3
        elif p.startswith("**", i):
            out, i = out + ".*", i + 2
        elif p[i] == "*":
            out, i = out + "[^/]*", i + 1
        elif p[i] in "?+":
            out, i = out + p[i], i + 1
        elif p[i] == "[":
            j = p.find("]", i)
            if j < 0:
                raise Unread
            out, i = out + p[i:j + 1], j + 1
        elif p[i] == "\\" and i + 1 < len(p):
            out, i = out + re.escape(p[i + 1]), i + 2
        else:
            out, i = out + re.escape(p[i]), i + 1
    try:
        return re.compile(out + r"\Z")
    except re.error:
        raise Unread


def picked(patterns, value):
    """GitHub's reading of a filter with ! patterns: the last pattern matching the value decides."""
    hit = False
    for p in patterns:
        neg = p.startswith("!")
        if glob(p[1:] if neg else p).match(value):
            hit = not neg
    return hit


def listed(v):
    if isinstance(v, str):
        return [v]
    if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
        raise Unread
    return v


def why_skipped(pr, base, files):
    """Why GitHub makes no run of this pull_request trigger, or None when it does."""
    if pr is None or pr == {}:
        return None
    if not isinstance(pr, dict) or ("paths" in pr and "paths-ignore" in pr) or ("branches" in pr and "branches-ignore" in pr):
        raise Unread
    if "types" in pr:
        types = listed(pr["types"])
        if not PUSH_TYPES & set(types):
            return "its types (%s) never include a push to the pull request" % ", ".join(types)
    if "branches" in pr and not picked(listed(pr["branches"]), base):
        return "its branches filter does not include %s" % base
    if "branches-ignore" in pr and any(glob(p).match(base) for p in listed(pr["branches-ignore"])):
        return "its branches-ignore filter includes %s" % base
    if "paths" in pr:
        pats = listed(pr["paths"])
        if not any(picked(pats, f) for f in files):
            return "none of the %d file(s) this pull request changes match its paths filter" % len(files)
    if "paths-ignore" in pr:
        pats = listed(pr["paths-ignore"])
        if all(any(glob(p).match(f) for p in pats) for f in files):
            return "every file this pull request changes matches its paths-ignore filter"
    return None


def judge(wf, base, files, disabled):
    path, text = wf["path"], wf.get("text") or ""
    name, on = top_level(text)
    name = name or path
    if on is not Unread:
        try:
            if isinstance(on, str):
                on = {on: None}
            elif isinstance(on, list):
                on = {x: None for x in listed(on)}
            if not isinstance(on, dict):
                raise Unread
            if "pull_request" not in on:
                return None
            if path in disabled:
                return ("skip", path, name, "GitHub lists it as %s" % disabled[path])
            why = why_skipped(on["pull_request"], base, files)
            return ("skip", path, name, why) if why else ("run", path, name, "")
        except Unread:
            pass
    if not re.search(r"\bpull_request\b(?!_)", "\n".join(strip_comment(x) for x in text.splitlines())):
        return None
    if path in disabled:
        return ("skip", path, name, "GitHub lists it as %s" % disabled[path])
    return ("run", path, name, UNREAD_WHY)


def main():
    sys.stdout.reconfigure(errors="replace")
    base, folder = sys.argv[1], sys.argv[2]
    # Strict: a name with its bytes replaced could miss a paths filter and skip a workflow that
    # runs. A refusal here stops the merge helper, which is the safe outcome.
    with open(os.path.join(folder, "files.txt"), encoding="utf-8", errors="strict") as f:
        files = [x for x in f.read().split("\n") if x]
    with open(os.path.join(folder, "disabled.json"), encoding="utf-8", errors="strict") as f:
        disabled = json.load(f)
    with open(os.path.join(folder, "workflows.tsv"), encoding="utf-8", errors="strict") as f:
        listed_files = [x.split("\t", 1) for x in f.read().split("\n") if x]
    for n, path in listed_files:
        with open(os.path.join(folder, "wf" + n), encoding="utf-8", errors="replace") as f:
            row = judge({"path": path, "text": f.read()}, base, files, disabled)
        if row:
            print("\t".join(x.replace("\t", " ").replace("\n", " ") for x in row))


if __name__ == "__main__":
    main()
