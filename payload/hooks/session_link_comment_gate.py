#!/usr/bin/env python3
"""Refuse a comment, review, reply or Slack message that carries the Claude session link.

The session link belongs on commits, pull request descriptions and issue bodies, where the harness
and the issue field gate put it, so a session can tell who made what. A comment is addressed to
people, and there it is noise (Dan, 2026-10-27, after deleting it by hand from a reply to a teammate
on a Pivot issue; 32 Pivot comments carried it). Nothing appended it: the session wrote it by habit,
copying the commit and pull request rule, and the written rule alone did not stop it.

Judged here:
  gh issue comment, gh pr comment, gh pr review: --body/-b, and a --body-file/-F the gate can read
    (a file on disk, or a heredoc on standard input with -F -)
  gh issue close, gh pr close: --comment/-c
  gh api writing to a comments, replies or reviews endpoint (a review comment reply has no gh
    subcommand of its own)
  the Slack tools that write text a teammate reads (lib/slack-write-tools.txt): send, draft and
    schedule a message, create or update a canvas, add or update a list record

Commands are read by the shared gh reader (gh_issue_scan.py), the one issue_field_gate.py uses.
Override for one command: ALLOW_SESSION_LINK_IN_COMMENT=1 <the command>.
"""

import importlib.util
import json
import os
import re
import sys

# No bytecode cache beside the hooks, from the scanner or what it loads from lib/ (#2600).
sys.dont_write_bytecode = True
_HERE = os.environ.get("GATE_DIR") or os.path.dirname(os.path.abspath(__file__))
_path = os.path.join(_HERE, "gh_issue_scan.py")
_spec = importlib.util.spec_from_file_location("gh_issue_scan", _path)
if _spec is None or _spec.loader is None:
    raise ImportError("cannot load the shared scanner at %s" % _path)
scan = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(scan)

# Both spellings: the labelled line lib/claude-session-line.sh makes, and the bare link the harness
# puts at the end of a pull request description.
LINK = re.compile(r"Claude-Session:|claude\.ai/code/session_")
OVERRIDE = "ALLOW_SESSION_LINK_IN_COMMENT=1"
COMMENT_KINDS = frozenset({("issue", "comment"), ("pr", "comment"), ("pr", "review")})
# A close posts its --comment as an ordinary comment.
CLOSE_KINDS = frozenset({("issue", "close"), ("pr", "close")})
# The Slack tools that write text a teammate reads, named without their server in
# lib/slack-write-tools.txt, which the style-check mod reads too. Any server: the claude.ai connector
# names its server Slack with a capital S, and a pattern wanting a lowercase "slack" there let every
# claude.ai send through (claude-config#1905). It is read only for an MCP tool, so a Bash call never
# depends on it; a list that cannot be read raises, so the wrapper says the gate did not run rather
# than passing every Slack write unjudged.
SLACK_WRITES_FILE = os.path.join(_HERE, "lib", "slack-write-tools.txt")


def slack_write(tool):
    """What a Slack tool writes, for the refusal, or None when it is not one that writes."""
    server, _, name = tool.rpartition("__")
    if not server.startswith("mcp__") or len(server) <= len("mcp__"):
        return None
    with open(SLACK_WRITES_FILE, encoding="utf-8", errors="replace") as f:
        names = {l.strip() for l in f if l.strip() and not l.lstrip().startswith("#")}
    if name not in names:
        return None
    return "Slack canvas" if "canvas" in name else "Slack list" if "list" in name else "Slack message"
API_COMMENT_ENDPOINT = re.compile(r"(?:^|/)(?:comments|replies|reviews)(?:/|\?|$)")

REASON = (
    "This would post the Claude session link in a %s. The link goes on commits, pull request "
    "descriptions and issue bodies only, never in a comment, review, reply or message addressed to "
    "people (Dan, 2026-10-27).\n"
    "Remove the Claude-Session line (or the bare claude.ai/code/session link) from the body and re-run."
)
# A command whose text plainly posts a comment, a review or a reply, read from the text alone.
POSTS = re.compile(r"\bgh\b[^\n]*\b(?:comment|review|comments|replies)\b")
# What judge_bash answers when the command reader cannot load, so no comment's body can be judged.
READER_MISSING = "reader missing"
READER_MISSING_REASON = (
    "The session link gate cannot read this command: %s. So it cannot tell whether the comment, "
    "review or reply it posts carries the Claude session link, and refuses it.\n"
    "Put lib/shell-words.py back beside the gate (claude-sync pull restores it), then re-run."
)
BASH_OVERRIDE = ("\nIf Dan has asked for the link in this one comment, say so and re-run with "
                 + OVERRIDE + " <the same command>, good for that one command only.")


def _comment_body_has_link(args, command, place):
    if any(LINK.search(a) for a in scan.flag_values(args, "--body", "-b")):
        return True
    # Standard input, fed by a heredoc or a pipe that is part of the command itself. flag_values
    # never returns a bare "-", which it reads as the next flag, so the spellings are matched here.
    reads_stdin = any(a in ("-F", "--body-file") and nxt == "-" for a, nxt in zip(args, args[1:])) \
        or any(a in ("-F-", "--body-file=-") for a in args)
    if reads_stdin and LINK.search(command):
        return True
    for word in scan.flag_values(args, "--body-file", "-F"):
        if word == "-":
            continue
        path, why = scan.resolve_path(word, place)
        if why or not path:
            continue
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                if LINK.search(f.read()):
                    return True
        except OSError:
            continue
    return False


def _file_has_link(word, cwd):
    """Whether a file a gh api call reads its body from holds the link. Relative paths are read
    against the payload's directory: a cd earlier in the command is not followed here."""
    path = os.path.expanduser(word)
    if not os.path.isabs(path):
        if not cwd:
            return False
        path = os.path.join(cwd, path)
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return LINK.search(f.read()) is not None
    except OSError:
        return False


def _api_writes_with_link(command, cwd):
    """Whether a gh api call in the command writes the link to a comment endpoint, unless overridden."""
    pipelines, _bodies = scan._stages(command)
    for stages in pipelines:
        if not isinstance(stages, list):
            continue
        for words, _redirects, heredocs in stages:
            # Which gh subcommand runs is read by the shared reader, never by word position (#1188).
            found = scan.gh_command(words)
            if not found or found[0] != "api" or OVERRIDE in words:
                continue
            args = list(found[2]) + list(found[3])
            writes = scan.api_writes(args)
            if not writes or not any(API_COMMENT_ENDPOINT.search(a) for a in args if not a.startswith("-")):
                continue
            if any(LINK.search(a) for a in args):
                return True
            # A body read from a file: -F key=@path, or the whole request from --input path.
            files = [v.split("=@", 1)[1] for v in scan.flag_values(args, "--field", "-F") if "=@" in v]
            files += scan.flag_values(args, "--input")
            if any(_file_has_link(p, cwd) for p in files if p != "-"):
                return True
            # The shared reader keeps only whether each heredoc body is shown, never its text, so a
            # body fed by one is judged from the command text, as a comment's -F - is.
            if heredocs and LINK.search(command):
                return True
    return False


class Whole(str):
    """A refusal judge_bash words in full, where REASON's sentence about a post that carries the
    link would claim more than was read."""


# What is said of a command holding a line the shared reader names (claude-config#3472). The %s is
# the reader's own sentence for that line, with how to write the command so that it can be read.
UNCHECKED = (
    "The session link gate could not check this command: %s. So whether it posts the Claude session "
    "link in a comment, review or reply could not be told, and it is refused.\n"
    "Write the command as that says, then re-run."
)
# What is said when the reading the reader gives a gate that asks could not be made at all, of a
# command that plainly posts a comment, a review or a reply.
UNASKED = (
    "The session link gate cannot read this command as the shared reader gives one to a gate that asks "
    "which lines it is unsure of: %s. So it cannot tell whether the comment, review or reply it posts "
    "carries the Claude session link, and refuses it.\n"
    "Restore the hooks with claude-sync pull, then re-run."
)


def _posts_link(command, cwd):
    """judge_bash's answer by one reading of the command, whichever the reader is giving. Raises
    scan.Unreadable."""
    found = scan.scan_gh_in_context(command, cwd, dict(os.environ), COMMENT_KINDS | CLOSE_KINDS)
    for kind, args, envs, place in found:
        if OVERRIDE in envs:
            continue
        if kind in CLOSE_KINDS:
            if any(LINK.search(a) for a in scan.flag_values(args, "--comment", "-c")):
                return "closing comment"
            continue
        if _comment_body_has_link(args, command, place):
            return "review" if kind == ("pr", "review") else "comment"
    if _api_writes_with_link(command, cwd):
        return "comment or reply"
    return None


def judge_bash(command, cwd):
    """The kind of post that would carry the link ("comment", "review", "closing comment" or
    "comment or reply"), READER_MISSING, a Whole refusal, or None.

    The command is read twice (scan.asked_too, claude-config#3472): as it always was, and what
    that finds is answered as it always was, then as the reader gives it to a caller that asks
    which lines it is unsure of. A # every shell reads inside a word no longer hides a comment
    posted on the rest of its line, and a command naming gh that holds a line the reader names is
    refused as one this gate could not check, whatever stands on that line."""
    # Only a command naming gh can post; a body file may hold the link the command text does not.
    if not re.search(r"\bgh\b", command):
        return None
    try:
        return scan.asked_too(lambda: _posts_link(command, cwd))
    except scan.UnsureLine as e:
        return Whole(UNCHECKED % e)
    except scan.Unasked as e:
        # No rewriting of the command clears this, so it is answered as a missing reader is.
        if OVERRIDE not in command and POSTS.search(command):
            return Whole(UNASKED % e + BASH_OVERRIDE)
    except scan.ReaderMissing:
        # No reader, so no command can be read and a body file cannot be found (claude-config#2059):
        # refuse every gh command that plainly posts a comment, a review or a reply.
        if OVERRIDE not in command and POSTS.search(command):
            return READER_MISSING
    except scan.Unreadable:
        # A command nobody could tokenize: refuse when its text carries the link and plainly posts a
        # comment.
        if OVERRIDE not in command and LINK.search(command) and POSTS.search(command):
            return "comment"
    return None


def main():
    try:
        data = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except ValueError as e:
        # Exit non zero so the wrapper says the gate did not run, rather than passing unjudged.
        print("the hook payload is not JSON: %s" % e, file=sys.stderr)
        return 1
    tool = data.get("tool_name") or ""
    tool_input = data.get("tool_input") or {}
    if tool == "Bash":
        cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else None
        what = judge_bash(tool_input.get("command") or "", cwd)
    else:
        written = slack_write(tool)
        what = written if written and LINK.search(json.dumps(tool_input)) else None
    if what == READER_MISSING:
        json.dump(scan.deny_payload(READER_MISSING_REASON % scan.READER_ERROR + BASH_OVERRIDE), sys.stdout)
    elif isinstance(what, Whole):
        json.dump(scan.deny_payload(str(what)), sys.stdout)
    elif what:
        reason = REASON % what + (BASH_OVERRIDE if tool == "Bash" else "")
        json.dump(scan.deny_payload(reason), sys.stdout)
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main())
