#!/usr/bin/env python3
"""Whether a repository opens its pull requests as drafts that wait for their merge turn
(claude-config#5018, phase 3).

Where it is on, a session opens each pull request with --draft, its CI suites skip while it is a
draft, and the merge helper marks it ready at its turn, which starts the one run that tests it.
Everywhere else a draft keeps meaning "not ready": the helper stops on it and the old pull request
sorter asks Dan about it. The opening step, the merge helper and the sorter all ask this one
reading, so the three never disagree about what a draft means in a repository.

THE SWITCH is the file .claude/drafts-until-turn.json on the repository's default branch, read raw
through the contents API in one call that names no ref. Only a JSON object whose enabled is the
JSON true is on, and one whose enabled is the JSON false is off. A repository with no such file
(GitHub's 404) is off. A file that is there but says neither (empty, not JSON, not an object, or
with no enabled set to true or false) is broken, and a read that failed any other way is unread:
neither is off, because off reads every draft there as held, and the caller says which it was.

    drafts_until_turn.py read --repo <owner/name>   asks GitHub with gh, or the program
                                                    DRAFTS_UNTIL_TURN_GH names in its place, as
                                                    the account GH_TOKEN names or the active one
    drafts_until_turn.py judge --rc <gh's exit>     judges a read another caller made, from gh's
                                                    output and error on standard input

Prints one line: `on`, `off <no-switch|switched-off>`, `broken <why>` or `unread <why>`. Exits 0
for on and off, 2 for broken and unread, 64 for a usage error.
"""
import json
import os
import re
import subprocess
import sys

SWITCH = ".claude/drafts-until-turn.json"
READ_SECONDS = 60
REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")


def api_args(repo):
    """gh's arguments for the one read of the switch."""
    return ["api", f"repos/{repo}/contents/{SWITCH}", "-H", "Accept: application/vnd.github.raw"]


def judge(rc, text):
    """(verdict, why) from gh's exit and what it printed: ("on", ""), ("off", <reason>),
    ("broken", <what is wrong with the file>) or ("unread", <gh's last line>)."""
    text = text or ""
    if rc != 0:
        if "(HTTP 404)" in text:
            return "off", "no-switch"
        lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
        return "unread", f"gh exited {rc}: {lines[-1] if lines else 'it printed nothing'}"
    if not text.strip():
        return "broken", "the file is empty"
    try:
        data = json.loads(text)
    except ValueError:
        return "broken", "the file is not JSON"
    if not isinstance(data, dict):
        return "broken", "the file is not a JSON object"
    if data.get("enabled") is True:
        return "on", ""
    if data.get("enabled") is False:
        return "off", "switched-off"
    return "broken", "the file has no enabled set to true or false"


def read(repo, program=None, env=None):
    """Asks GitHub; the same (verdict, why) as judge."""
    exe = program or os.environ.get("DRAFTS_UNTIL_TURN_GH") or "gh"
    try:
        proc = subprocess.run([exe] + api_args(repo), stdin=subprocess.DEVNULL, capture_output=True,
                              text=True, encoding="utf-8", errors="replace", timeout=READ_SECONDS, env=env)
    except OSError as e:
        return "unread", f"could not run gh ({e})"
    except subprocess.TimeoutExpired:
        return "unread", f"gh did not answer within {READ_SECONDS} seconds"
    if proc.returncode == 0:
        # A clean read is the file on standard output; gh may still print a notice on its error.
        return judge(0, proc.stdout)
    return judge(proc.returncode, proc.stdout + ("\n" if proc.stdout else "") + proc.stderr)


def line(verdict, why):
    return verdict if not why else f"{verdict} {why}"


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    def usage(msg):
        print(f"drafts_until_turn.py: {msg}", file=sys.stderr)
        return 64

    if len(argv) == 3 and argv[0] == "read" and argv[1] == "--repo":
        if not REPO.fullmatch(argv[2]):
            return usage(f"not a repository as owner/name: {argv[2]!r}")
        verdict, why = read(argv[2])
    elif len(argv) == 3 and argv[0] == "judge" and argv[1] == "--rc":
        try:
            rc = int(argv[2])
        except ValueError:
            return usage(f"not an exit code: {argv[2]!r}")
        verdict, why = judge(rc, sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    else:
        return usage("usage: read --repo <owner/name> | judge --rc <gh's exit>")
    print(line(verdict, why))
    return 2 if verdict in ("unread", "broken") else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
