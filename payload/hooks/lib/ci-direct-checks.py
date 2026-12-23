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


ON_LINE = re.compile(r"""^(?:on|"on"|'on')\s*:\s*(.*)$""")
FILTERS = ("branches", "branches-ignore", "paths", "paths-ignore")


def uncommented(value):
    return re.sub(r"(?:^|\s+)#.*$", "", value).strip()


def unquoted(value):
    return value.strip().strip("'\"")


def flow_items(value):
    return [unquoted(item) for item in value.strip()[1:-1].split(",") if item.strip()]


def block_events(block):
    events, event, name = {}, None, None
    if not block:
        return events
    depth = len(block[0]) - len(block[0].lstrip())
    for line in block:
        text = uncommented(line.strip())
        if len(line) - len(line.lstrip()) <= depth:
            event, name = unquoted(text.lstrip("- ").partition(":")[0]), None
            events[event] = {}
        elif event is not None and text.startswith("- "):
            if name is not None:
                events[event][name].append(unquoted(text[2:]))
        elif event is not None:
            name, _, value = text.partition(":")
            name, value = unquoted(name), value.strip()
            events[event][name] = flow_items(value) if value.startswith("[") else ([unquoted(value)] if value else [])
    return events


def triggers(lines):
    for at, line in enumerate(lines):
        found = ON_LINE.match(line)
        if not found:
            continue
        rest = uncommented(found.group(1))
        closer = {"[": "]", "{": "}"}.get(rest[:1])
        for below in lines[at + 1:]:
            if closer is None or closer in rest:
                break
            rest += " " + uncommented(below.strip())
        if rest.startswith("["):
            return {name: {} for name in flow_items(rest)}
        if rest.startswith("{"):
            return {name: {} for name in re.findall(r"([A-Za-z_]+)\s*:", rest)}
        if rest:
            return {unquoted(rest): {}}
        block = []
        for below in lines[at + 1:]:
            if below[:1] not in (" ", "\t") and not below.startswith("- "):
                break
            block.append(below)
        return block_events(block)
    return {}


def pattern_regex(pattern):
    out, at = [], 0
    while at < len(pattern):
        char = pattern[at]
        if pattern.startswith("**/", at):
            out.append("(?:.*/)?")
            at += 3
        elif pattern.startswith("**", at):
            out.append(".*")
            at += 2
        elif char == "*":
            out.append("[^/]*")
            at += 1
        elif char in "?+":
            out.append(char)
            at += 1
        elif char == "[" and pattern.find("]", at) > at:
            end = pattern.find("]", at)
            out.append(pattern[at:end + 1])
            at = end + 1
        else:
            out.append(re.escape(char))
            at += 1
    try:
        return re.compile("".join(out))
    except re.error:
        return None


def held(patterns, value, unreadable):
    among = False
    for pattern in patterns:
        negative = pattern.startswith("!")
        regex = pattern_regex(pattern[1:] if negative else pattern)
        if regex is None:
            return unreadable
        if regex.fullmatch(value):
            among = not negative
    return among


def not_started(filters, base, changed):
    if filters.get("types") and "opened" not in filters["types"]:
        return "its pull_request trigger names types, and opened is not among them"
    if base is not None:
        if filters.get("branches") and not held(filters["branches"], base, True):
            return "its pull_request trigger names branches, and %s is not among them" % base
        if filters.get("branches-ignore") and held(filters["branches-ignore"], base, False):
            return "its pull_request trigger ignores branches, and %s is among them" % base
    if changed is not None:
        if filters.get("paths") and not any(held(filters["paths"], path, True) for path in changed):
            return "its pull_request trigger names paths, and none of this branch's changes match them"
        if filters.get("paths-ignore") and all(held(filters["paths-ignore"], path, False) for path in changed):
            return "its pull_request trigger ignores paths, and every one of this branch's changes is among them"
    return ""


def dispatch_plan(root, base, changed):
    folder = os.path.join(root, ".github", "workflows")
    plan = []
    if not os.path.isdir(folder):
        return plan
    for name in sorted(os.listdir(folder)):
        if not name.endswith((".yml", ".yaml")):
            continue
        with open(os.path.join(folder, name), encoding="utf-8", errors="replace") as handle:
            events = triggers(code_lines(handle.read()))
        if "pull_request" not in events:
            continue
        if "workflow_dispatch" not in events:
            plan.append(("unstartable", name, ""))
            continue
        why = not_started(events["pull_request"], base, changed)
        plan.append(("skip" if why else "run", name, why))
    return plan


def dispatch_main(argv):
    root, base, changed, rest = None, None, None, list(argv)
    while rest:
        word = rest.pop(0)
        if word in ("--base", "--changed") and rest:
            value = rest.pop(0)
            if word == "--base":
                base = value
            else:
                if value == "-":
                    listed = sys.stdin.buffer.read().decode("utf-8", errors="replace")
                else:
                    with open(value, encoding="utf-8", errors="replace") as handle:
                        listed = handle.read()
                changed = [line for line in listed.split("\n") if line.strip()]
        elif root is None and not word.startswith("--"):
            root = word
        else:
            root = None
            break
    if root is None:
        sys.stderr.write(USAGE)
        return 2
    for kind, name, why in dispatch_plan(root, base, changed):
        sys.stdout.write("%s\t%s\t%s\n" % (kind, name, why))
    return 0


USAGE = ("usage: ci-direct-checks.py <checkout>\n"
         "       ci-direct-checks.py --dispatch <checkout> [--base <branch>] [--changed <file of paths, or ->]\n")


def main(argv):
    if argv[:1] == ["--dispatch"]:
        try:
            return dispatch_main(argv[1:])
        except OSError as error:
            sys.stderr.write("ci-direct-checks: a workflow could not be read: %s\n" % error)
            return 1
    if len(argv) != 1:
        sys.stderr.write(USAGE)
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
