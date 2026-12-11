#!/usr/bin/env python3
"""gh-call-check.py: holds the gh calls the suites really made against what gh-bulk-scan.py sees
(claude-config#4946). run-all-tests.sh runs it after the suites, over the files
payload/hooks/lib/gh-call-record.sh wrote:

    gh-call-check.py <repository root> <record file>...

Each recorded call is put down to the file that started it: the nearest of the stand-in's parent and
up whose command line names a tracked file, under the root or as a copy of one elsewhere (a suite's
own HOME/.claude), matched by its last two or more path parts. It is then one of:

  listed     gh-bulk-scan.py --callers lists that file running gh with the call's first word, or
             with words built apart from gh (*)
  test code  the file is a test (a suite running gh itself, or a library function it sourced
             running gh in the suite's own shell), which the scan does not judge
  miss       anything else: the scan does not see this call, or no tracked file started it

Each miss is printed as `MISS: <path> ran gh <word> (<n> calls)`, and the check exits 1 when there is
any, 0 when none, 2 when called wrongly. A file of records that is missing or empty counts no call,
and a run with none says nothing was checked rather than passing quietly (L98).
"""

import importlib.util
import os
import re
import sys

sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("gh_bulk_scan", os.path.join(_here, "gh-bulk-scan.py"))
scan = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(scan)


def read_records(paths):
    calls = []
    for p in paths:
        try:
            # Split on newlines alone: splitlines() also splits on \036, the record's own separator.
            with open(p, encoding="utf-8", errors="replace") as f:
                lines = f.read().split("\n")
        except OSError:
            continue
        for line in lines:
            parts = line.split("\t")
            if len(parts) != 4:
                continue
            debug, standin, args, chain = parts
            calls.append({
                "args": [a for a in args.split("\037")[1:]],
                "chain": [c for c in chain.split("\036")[1:] if c],
                "debug": debug,
            })
    return calls


class Files:
    """The tracked files, found in a command line under the root or as a copy elsewhere."""

    def __init__(self, root, tracked):
        self.root = root.rstrip("/") + "/"
        self.tracked = set(tracked)
        self.by_name = {}
        for p in tracked:
            self.by_name.setdefault(os.path.basename(p), []).append(p)

    def _copy_of(self, token):
        best, most = None, 1
        parts = token.split("/")
        for p in self.by_name.get(parts[-1], []):
            same = 0
            for a, b in zip(reversed(parts), reversed(p.split("/"))):
                if a != b:
                    break
                same += 1
            if same > most:
                best, most = p, same
        return best

    def first_in(self, command):
        """The first tracked file a command line names, or None."""
        words = command.split(" ")
        for i, w in enumerate(words):
            w = w.strip("'\"")
            if "/" not in w:
                continue
            if w.startswith(self.root):
                # A path under the root may hold spaces: grow it word by word until it is a file.
                rel = w[len(self.root):]
                for j in range(i + 1, min(i + 8, len(words)) + 1):
                    if rel in self.tracked:
                        return rel
                    if j < len(words):
                        rel = rel + " " + words[j].strip("'\"")
                continue
            found = self._copy_of(w)
            if found:
                return found
        return None


def word_of(args):
    first = args[0] if args else ""
    return first if re.fullmatch(r"[a-z][\w-]*", first) else "*"


def check(root, record_paths):
    calls = read_records(record_paths)
    if not calls:
        print("gh-call-check: no gh call was recorded, so nothing was checked.")
        return 0, ""
    files = Files(root, scan.tracked(root))
    callers = scan.callers(root)
    listed = 0
    misses, tests = {}, {}
    for c in calls:
        starter = next((f for f in (files.first_in(cmd) for cmd in c["chain"]) if f), None)
        word = word_of(c["args"])
        if starter and scan.is_test(starter):
            tests[starter] = tests.get(starter, 0) + 1
            continue
        seen = callers.get(starter, set()) if starter else set()
        if word in seen or "*" in seen:
            listed += 1
            continue
        key = (starter or "", word, c["chain"][0] if c["chain"] and not starter else "")
        misses[key] = misses.get(key, 0) + 1
    n_miss = sum(misses.values())
    print("gh-call-check: %d gh calls recorded: %d listed by the scan, %d misses, %d made by test code."
          % (len(calls), listed, n_miss, sum(tests.values())))
    for (starter, word, parent), n in sorted(misses.items()):
        if starter:
            print("MISS: %s ran gh %s (%d call%s), and gh-bulk-scan.py --callers does not list it running gh %s."
                  % (starter, word, n, "" if n == 1 else "s", word))
        else:
            print("MISS: no tracked file started gh %s (%d call%s); its parent was: %s"
                  % (word, n, "" if n == 1 else "s", parent[:300]))
    for t, n in sorted(tests.items()):
        print("test code: %s ran gh %d time%s, in its own shell or a library it sourced." % (t, n, "" if n == 1 else "s"))
    return (1 if misses else 0), ""


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print("usage: gh-call-check.py <repository root> <record file>...", file=sys.stderr)
        return 2
    rc, _ = check(argv[1], argv[2:])
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv))
