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
import time

SWITCH = ".claude/drafts-until-turn.json"
READ_SECONDS = 60
REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
ACCOUNT = re.compile(r"account ([A-Za-z0-9_.-]+)(?:[^\n]*\n[^\n]*Active account: (true|false))?")
ACCOUNT_REFUSALS = ("(HTTP 401)", "(HTTP 403)", "(HTTP 404)")


class TimeGiven:
    def __init__(self, seconds):
        self.seconds = seconds
        self.ends = time.monotonic() + seconds

    def left(self):
        return self.ends - time.monotonic()

    def said(self):
        return f"{self.seconds} second{'' if self.seconds == 1 else 's'} it was given"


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
        return "unread", failed(rc, text)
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


def failed(rc, text):
    lines = [ln.strip() for ln in (text or "").splitlines() if ln.strip()]
    return f"gh exited {rc}: {lines[-1] if lines else 'it printed nothing'}"


def gh_program(program=None):
    return program or os.environ.get("DRAFTS_UNTIL_TURN_GH") or "gh"


def ask(exe, args, env=None, given=None):
    seconds = READ_SECONDS if given is None else min(READ_SECONDS, given.left())
    if seconds <= 0:
        return None, f"no time was left of the {given.said()} to ask gh", ""
    try:
        proc = subprocess.run([exe] + args, stdin=subprocess.DEVNULL, capture_output=True,
                              text=True, encoding="utf-8", errors="replace", timeout=seconds, env=env)
    except OSError as e:
        return None, f"could not run gh ({e})", ""
    except subprocess.TimeoutExpired:
        if given is None or seconds == READ_SECONDS:
            return None, f"gh did not answer within {READ_SECONDS} seconds", ""
        return None, f"gh did not answer in the {given.said()}", ""
    return proc.returncode, proc.stdout, proc.stderr


def read(repo, program=None, env=None, given=None):
    """Asks GitHub; the same (verdict, why) as judge."""
    rc, out, err = ask(gh_program(program), api_args(repo), env, given)
    if rc is None:
        return "unread", out
    if rc == 0:
        return judge(0, out)
    return judge(rc, out + ("\n" if out else "") + err)


def repository_unseen(repo, exe, env, given):
    rc, out, err = ask(exe, ["api", f"repos/{repo}", "--silent"], env, given)
    if rc is None:
        return out
    return "" if rc == 0 else failed(rc, out + ("\n" if out else "") + err)


def other_accounts(exe, given):
    rc, out, err = ask(exe, ["auth", "status"], None, given)
    if rc is None:
        return []
    listed = ACCOUNT.findall(out + "\n" + err)
    return list(dict.fromkeys(name for name, active in listed if active != "true"))


def account_env(exe, account, given):
    rc, out, _ = ask(exe, ["auth", "token", "-u", account], None, given)
    token = (out or "").strip() if rc == 0 else ""
    return dict(os.environ, GH_TOKEN=token) if token else None


def read_any_account(repo, program=None, given=None):
    exe = gh_program(program)
    waiting, listed, first = [None], False, ""
    while waiting:
        env = waiting.pop(0)
        verdict, why = read(repo, exe, env, given)
        if (verdict, why) == ("off", "no-switch"):
            unseen = repository_unseen(repo, exe, env, given)
            if not unseen:
                return verdict, why
            verdict, why = "unread", unseen
        if verdict != "unread" or not any(mark in why for mark in ACCOUNT_REFUSALS):
            return verdict, why
        first = first or why
        if not listed:
            listed = True
            envs = (account_env(exe, name, given) for name in other_accounts(exe, given))
            waiting = [e for e in envs if e]
    return "unread", f"no account gh is logged in as here could read {repo} ({first})"


def read_options(words):
    any_account, given = False, None
    while words:
        if words[0] == "--any-account":
            any_account, words = True, words[1:]
        elif words[0] == "--within" and len(words) > 1 and words[1].isdigit():
            given, words = TimeGiven(int(words[1])), words[2:]
        else:
            return None
    return any_account, given


def line(verdict, why):
    return verdict if not why else f"{verdict} {why}"


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    def usage(msg):
        print(f"drafts_until_turn.py: {msg}", file=sys.stderr)
        return 64

    options = read_options(argv[3:]) if argv[:2] == ["read", "--repo"] and len(argv) >= 3 else None
    if options:
        any_account, given = options
        if not REPO.fullmatch(argv[2]):
            return usage(f"not a repository as owner/name: {argv[2]!r}")
        verdict, why = read_any_account(argv[2], None, given) if any_account else read(argv[2], None, None, given)
    elif len(argv) == 3 and argv[0] == "judge" and argv[1] == "--rc":
        try:
            rc = int(argv[2])
        except ValueError:
            return usage(f"not an exit code: {argv[2]!r}")
        verdict, why = judge(rc, sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    else:
        return usage("usage: read --repo <owner/name> [--any-account] [--within <seconds>] | judge --rc <gh's exit>")
    print(line(verdict, why))
    return 2 if verdict in ("unread", "broken") else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
