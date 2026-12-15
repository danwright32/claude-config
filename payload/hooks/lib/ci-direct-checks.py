#!/usr/bin/env python3
"""ci-direct-checks.py <checkout>: the scripts a pull request workflow runs on the pull request.

Prints one line a script, `<path in the checkout><TAB><how many arguments>`, sorted, for
lib/pr-opening-check.sh to run before a pull request opens (claude-config#5136). They are read
from .github/workflows, never listed, so a check a workflow gains is run from the day it lands.

A script is one of them when all of this holds:
  the workflow runs on pull requests (its `on:` names pull_request);
  the step reads the pull request: its condition, environment or commands name
    github.event.pull_request, or compare github.event_name with pull_request;
  a command line of the step is `bash <script> <arguments>`, alone on its line, the script a
    file the checkout holds, with one or two arguments that are each one shell variable.

One argument is the pull request's base, and two are its base and then its head: the order the
workflows here hand them in. A step that reads the pull request and runs a script on files, on a
count or with no argument is the workflow's own machinery (a cache, a deal, a report), and is
left out: nothing here could say what to hand it.

Read as text, a line at a time, with no YAML library: Python ships none, and a hook reads with
what every Mac and runner has. A comment line is dropped before anything is read, in the YAML and
in a step's shell alike. A workflow that cannot be read is an error, exit 1, never an empty list.
"""
import os
import re
import sys

READS_PR = re.compile(r"github\.event\.pull_request|github\.event_name\s*==\s*['\"]pull_request['\"]")
ON_INLINE = re.compile(r"^on:\s*(\[[^\]]*\bpull_request\b[^\]]*\]|pull_request)\s*$")
ON_KEY = re.compile(r"^\s+pull_request(_target)?:")
STEP = re.compile(r"^(\s*)- ")
VARIABLE = r"\"?\$\{?[A-Za-z_][A-Za-z0-9_]*\}?\"?|\"?\$[0-9]\"?"
COMMAND = re.compile(r"^bash\s+([A-Za-z0-9_./-]+\.sh)((?:\s+(?:%s))+)$" % VARIABLE)


def code_lines(text):
    return [line for line in text.split("\n") if line.strip() and not line.lstrip().startswith("#")]


def on_pull_requests(lines):
    return any(ON_INLINE.match(line) or ON_KEY.match(line) for line in lines)


def steps(lines):
    """Each step's lines: from a list item to the next line indented no deeper than its dash."""
    out, current, depth = [], None, 0
    for line in lines:
        indent = len(line) - len(line.lstrip())
        found = STEP.match(line)
        if current is not None and indent <= depth and not (found and indent == depth):
            out.append(current)
            current = None
        if found and (current is None or indent == depth):
            if current is not None:
                out.append(current)
            current, depth = [line], indent
        elif current is not None:
            current.append(line)
    if current is not None:
        out.append(current)
    return out


def direct_checks(root):
    folder = os.path.join(root, ".github", "workflows")
    found = set()
    if not os.path.isdir(folder):
        return found
    for name in sorted(os.listdir(folder)):
        if not name.endswith((".yml", ".yaml")):
            continue
        with open(os.path.join(folder, name), encoding="utf-8", errors="replace") as handle:
            lines = code_lines(handle.read())
        if not on_pull_requests(lines):
            continue
        for step in steps(lines):
            if not READS_PR.search("\n".join(step)):
                continue
            for line in step:
                command = COMMAND.match(re.sub(r"^(- )?run:\s*", "", line.strip()))
                if not command:
                    continue
                path, count = command.group(1), len(command.group(2).split())
                if path.startswith("/") or ".." in path.split("/") or count > 2:
                    continue
                if os.path.isfile(os.path.join(root, path)):
                    found.add((path, count))
    return found


def main(argv):
    if len(argv) != 1:
        sys.stderr.write("usage: ci-direct-checks.py <checkout>\n")
        return 2
    try:
        found = direct_checks(argv[0])
    except OSError as error:
        sys.stderr.write("ci-direct-checks: a workflow could not be read: %s\n" % error)
        return 1
    for path, count in sorted(found):
        sys.stdout.write("%s\t%d\n" % (path, count))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
