"""The `gh issue create` completeness gate: one rule table, one process.

Every issue Dan tracks carries four things, so the backlog can be read three ways and
/sleep can ask what only Dan can decide: a milestone (which feature it ships with), a
priority (how urgent), at least one category label (what it is about), and an Open
questions section in its body (claude-config#1279), each question in it naming the answers
Dan can pick and the one recommended (claude-config#4757). The full model is in
~/.claude/skills/milestone/NAMING.md, which is the source of truth; this file enforces
that the four are present, and that each open question carries its choices, a recommended
answer and the reason for it.

This replaced three near-identical hooks (require-milestone-on-issue.sh,
require-priority-on-issue.sh, require-category-on-issue.sh). They shared the hard part
already, the shell command parsing in gh_issue_scan.py, so what differed was only the
rule, the message and the override name. Three copies of the wrapper meant three
places to fix any bug in the wrapper, and three Python processes spawned on EVERY Bash
command Claude ran, not only the ones filing issues. Now a new rule is one entry in
RULES below.

Two properties kept deliberately from the old design:

1. Each rule has its OWN override, so waiving one never waives another. They answer
   different questions about the issue. The two rules about the Open questions section share
   one, since one create cannot fail both: a body with no section has no question to judge. Two
   creates in one command can fail one each, and there the one override waives both.
2. A COMMAND it cannot read is refused only when its text names a command the gate judges
   (claude-config#1485), saying which quote never closes and where, and passes untouched
   otherwise. It used to pass every one whole, so an incomplete create beside a lone apostrophe
   the reader could not close was never judged. The reader now reads a body in "$(...)", which
   was 19 of the 23 such past commands naming gh on this Mac (of about 103,000 measured
   2026-10-22); the refusal fired on 1, which bash could not have run as written either. Passing
   one takes the override of every rule it could not judge, so waiving one still waives no other.
   A --body-file it cannot read is refused too (claude-config#1416): the command parsed, and it
   points gh at a description that is not there, so that is refused, naming the path and why.

What changed for the better: a create missing two things now says so once, instead of
whichever of three gates happened to be reported first.

The body file rule alone also judges the other gh commands that post a body from a file (gh issue
edit and comment, gh pr create, edit and comment, claude-config#1435), whose refusal speaks only of
the body file, since the issue rules are about filing an issue.
"""

import glob
import importlib.util
import json
import os
import re
import subprocess
import io
import sys

# The scanner is a sibling file, loaded by its explicit path rather than by name.
# `python3` puts the script's own directory on the import path, but running via `-c` or
# from another directory would not, and a gh_issue_scan.py sitting in whatever project
# the command runs from must never be able to shadow the real one. No bytecode cache is left
# beside the hooks by it or by what it loads from lib/ (#2600).
sys.dont_write_bytecode = True
_HERE = os.environ.get("GATE_DIR") or os.path.dirname(os.path.abspath(__file__))
_path = os.path.join(_HERE, "gh_issue_scan.py")
_spec = importlib.util.spec_from_file_location("gh_issue_scan", _path)
if _spec is None or _spec.loader is None:
    raise ImportError("cannot load the shared scanner at %s" % _path)
scan = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(scan)


# Anchored: `priority-p10` is not level 1, `priority` alone is not a level, and
# `priority-review` is an ordinary label.
LEVEL = re.compile(r"^priority-p[0-4]$", re.IGNORECASE)


def _labels(args):
    """Every label named on this create, comma lists split out.

    gh accepts both `--label "bug,priority-p2"` and repeated `--label` flags; its own
    documented example is `--label "bug,help wanted"`, so a label may contain spaces
    but never a comma.
    """
    out = []
    for value in scan.flag_values(args, "--label", "-l"):
        for name in value.split(","):
            name = name.strip()
            if name:
                out.append(name)
    return out


def has_milestone(args):
    return any(v.strip() for v in scan.flag_values(args, "--milestone", "-m"))


def has_priority(args):
    return any(LEVEL.match(n) for n in _labels(args))


def has_category(args):
    """Any label that is not a priority level counts.

    Presence, not membership: Dan restricted the levels deliberately and left the
    categories open, so a label invented for this one issue is a valid category and a
    closed vocabulary would go stale and start forcing bad fits.
    """
    return any(not LEVEL.match(n) for n in _labels(args))


SESSION_MARK = "Claude-Session:"


def session_line():
    """The line naming this session, from the one shared maker, or None outside a session."""
    try:
        r = subprocess.run(["bash", os.path.join(_HERE, "lib", "claude-session-line.sh")],
                           capture_output=True, text=True, timeout=5, errors="replace")
    except (OSError, subprocess.SubprocessError):
        return None
    line = r.stdout.strip()
    return line if r.returncode == 0 and line.startswith(SESSION_MARK) else None


def _same_path(a, b):
    return os.path.normpath(os.path.expanduser(a)) == os.path.normpath(os.path.expanduser(b))


def has_session_line(args, command, place=None):
    """The body names the session that filed it (claude-config#536). See body_carries."""
    return body_carries(args, command, lambda text: SESSION_MARK in text, place=place)


# The body's Open questions section (claude-config#1279, Dan 2026-10-17): a heading, at any level,
# at a line's start or right after the quote that opens the body. The words in a sentence ("no open
# questions") are not a section.
# The whole heading, at a line's start, a quote's or an escaped newline's in a $'...' body, and
# ending there too, so "## Open questions about the API" is another section (lessons review). The
# quote and written newline are a command's spelling, so this reads only the command text and its
# arguments (holds_open_questions with spelled=True); a markdown body, a --body-file or the plan body
# create-milestone.sh asks about through --holds-open-questions, is read by HEADING_LINE below, as
# mods/mod-kit/hooks/openquestions.ts reads one (claude-config#1320).
OPEN_QUESTIONS = re.compile(r"(?im)(?:^|[\"']|\\n)[ \t]*#{1,6}[ \t]*Open questions[ \t]*(?=\r?$|[\"']|\\[nr])")
# The same heading in a body that is markdown (a --body-file, a plan body): a whole line, after any
# indentation, as mod-kit's reader takes it; a quote before or after it is the command's spelling,
# so in markdown it makes the line a sentence (claude-config#1320, lessons review).
HEADING_LINE = re.compile(r"(?im)^[ \t]*#{1,6}[ \t]*Open questions[ \t]*\r?$")


# A fenced code block (claude-config#1320), by the rule mod-kit's reader follows
# (mods/mod-kit/hooks/openquestions.ts), both held to one set of cases
# (mods/mod-kit/tests/openquestions-fixtures.ts): a line of three or more backticks or tildes, after
# any indentation, opens one, unless a backtick line has another backtick after its fence (inline
# code); a line of the same character, at least as long, with nothing but spaces after it, closes
# it; one never closed runs to the end. A line inside, the fences included, is code, so a fenced
# example of the heading is not the section.
FENCE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")
# A body in the command text, or in an argument parsed from it, is read as the command spells it: a
# line may end in a written \n (an ANSI quoted $'...' body, as OPEN_QUESTIONS reads one), and a
# backtick may be written \` (a double quoted body, where a bare one would run a command). A body
# that is markdown (a --body-file, or create-milestone.sh's plan body) is read as markdown, where
# those are text, exactly as mod-kit reads one (lessons review).
LINE_BREAK = re.compile(r"\r?\n")
SPELLED_LINE_BREAK = re.compile(r"\r?\n|\\r\\n|\\n")


def fenced_lines(lines, spelled=False):
    """For each line, whether it sits in a fenced code block, its fences included.

    `spelled`: the lines are a shell command's spelling of a body, where \\` is a backtick.
    """
    out = []
    fence_open = None
    for line in lines:
        m = FENCE.match(line.replace("\\`", "`") if spelled else line)
        fence, rest = (m.group(1), m.group(2)) if m else ("", "")
        if fence_open is None:
            opens = m is not None and not (fence[0] == "`" and "`" in rest)
            if opens:
                fence_open = fence
            out.append(opens)
            continue
        out.append(True)
        if m and fence[0] == fence_open[0] and len(fence) >= len(fence_open) and not rest.strip():
            fence_open = None
    return out


def holds_open_questions(text, spelled=False):
    """Whether a text holds the section's heading outside every fenced code block.

    `spelled`: the text is a shell command, or an argument parsed from one, read as it spells a body.
    """
    lines = (SPELLED_LINE_BREAK if spelled else LINE_BREAK).split(text)
    code = fenced_lines(lines, spelled)
    return (OPEN_QUESTIONS if spelled else HEADING_LINE).search("\n".join("" if c else l for l, c in zip(lines, code))) is not None


def has_open_questions(args, command, place=None):
    """The body holds an Open questions section, listing what only Dan can decide, or None."""
    return body_carries(args, command, holds_open_questions, lambda text: holds_open_questions(text, spelled=True),
                        place=place)


# What each open question of the section carries (claude-config#4757). /sleep asks the open items
# in a dialog before the night, so a new issue's item that asks a question names the answers Dan can
# pick, the one recommended and one line of why:
#   - [ ] Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since <why>.
# The items are read by the rule mod-kit's reader follows (mods/mod-kit/hooks/openquestions.ts,
# openQuestionsIn and itemChoices), both held to one set of cases
# (mods/mod-kit/tests/openquestions-item-fixtures.ts), and a question is judged by the check
# sleep_note's writer holds a noted one to (bedtime_question_faults in lib/sleep-report.py), so the
# two sources of a bedtime question are held to one rule.
#
# An open item is a question (claude-config#5177). /sleep never asks one that states something or
# records a decision already made, so a new issue's item that is either is refused, saying what to
# write instead. What an item is comes from the rule /sleep reads it by (open_line_kind in
# lib/sleep-report.py, held with the mod's lineKind to one set of cases).
WHOLE_HEADING = re.compile(r"(?i)^[ \t]*#{1,6}[ \t]*Open questions[ \t]*\r?$")
ANY_HEADING = re.compile(r"^#{1,6}[ \t]")
# An item's line: a bullet or a number of up to three digits, then an optional box.
ITEM = re.compile(r"^[ \t]*(?:[-*]|\d{1,3}[.)])[ \t]+(?:\[([ xX])\][ \t]+)?(.*)$")
CHOICES = re.compile(r"(?i)\s*\(choices:\s*(.*)\)\s*$")
RECOMMENDED_AT = re.compile(r"[?.!)]\s+Recommended:\s*")
SINCE = ", since "
NONE_LINE = re.compile(r"(?i)^none\.?$")
# The section's heading as a command spells a body: on a line that ends with it, at the line's start
# or right after the quote that opens the body there.
SPELLED_HEADING = re.compile(r"(?i)(?:^|[\"'])[ \t]*#{1,6}[ \t]*Open questions[ \t]*$")


def _one_line(text):
    return " ".join(text.split())


def _ends_with_choices(text):
    """Whether a text ends with a choices list whose parentheses pair up, so the parenthesis that
    ends the text is the list's own and not one inside a choice."""
    m = CHOICES.search(text)
    if not m:
        return False
    listed = text[m.start():].strip()
    depth = 0
    for i, ch in enumerate(listed):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return i == len(listed) - 1
    return False


def _recommended_tail(item):
    """An item split at its "Recommended:": what stands before it and what it says, or None when
    it names none. An item ending in a closing parenthesis may end with its choices or with a reason
    such as "since it fits (see #5)", so there the split is the first one that leaves a whole
    choices list before it, and with none the item ends with its choices."""
    closed = CHOICES.search(item) is not None
    for m in RECOMMENDED_AT.finditer(item):
        rest = item[:m.start() + 1]
        if not closed or _ends_with_choices(rest):
            return rest, item[m.end():]
    return None


def item_choices(item):
    """An item's question, the answers it names, and the one it recommends with its reason where it
    names one, as mod-kit's itemChoices reads them."""
    tail = _recommended_tail(item)
    rest = tail[0] if tail else item
    m = CHOICES.search(rest)
    choices = []
    for c in (m.group(1).split(" / ") if m else []):
        c = _one_line(c)
        if c and c not in choices:
            choices.append(c)
    out = {"words": _one_line(rest[:m.start()] if m else rest), "choices": choices}
    said = _one_line(tail[1]) if tail else ""
    if not said:
        return out
    own = next((c for c in sorted(choices, key=len, reverse=True) if said == c or said.startswith(c + SINCE)), None)
    if own is not None:
        recommended, reason = own, said[len(own) + len(SINCE):].strip()
    elif SINCE in said:
        recommended, reason = (part.strip() for part in said.split(SINCE, 1))
    else:
        recommended, reason = re.sub(r"[.!]+$", "", said).strip(), ""
    if recommended:
        out.update(recommended=recommended, reason=reason)
    return out


def _indent(line):
    spread = line.expandtabs(4)
    return len(spread) - len(spread.lstrip(" "))


def section_entries(text, spelled=False, every=False, layout=False):
    """What the Open questions section of a text holds, in order: ("item", <item_choices>) for each
    open item, and ("paragraph", <line>) for each other line that is not None, blank, code or the
    continuation of an item. The first section, as mod-kit reads a body; `every`: each section the
    text holds, for a command's text, which may spell more than one body.

    A section is entered at a heading that ends its line: the whole line in a body, and in a spelled
    one also right after the quote that opens the body. Where the section rule's finder sees the
    heading (holds_open_questions) and no section could be entered, the one entry is ("unread", None):
    the lines under the heading cannot be told from the rest of the command, and a caller must say
    so rather than take the section for one that holds no question.

    `layout`: each item also says how it is laid out, for a refusal to say why /sleep reads it as
    it does: "line", the item whole; "under", when it is indented deeper than the section's first
    item; "more", when an indented line that is no item continues it.
    """
    lines = (SPELLED_LINE_BREAK if spelled else LINE_BREAK).split(text)
    code = fenced_lines(lines, spelled)
    out = []
    inside = in_item = seen = False
    first_indent = continued = None
    for line, is_code in zip(lines, code):
        if is_code:
            continue
        if (SPELLED_HEADING.search(line) if spelled else WHOLE_HEADING.match(line)) and (every or not seen):
            inside, seen, in_item = True, True, False
            first_indent = continued = None
            continue
        # Any heading at a line's start, or the session line, ends the section, as in mod-kit.
        if inside and (ANY_HEADING.match(line) or line.startswith(SESSION_MARK)):
            inside = False
        if not inside:
            continue
        m = ITEM.match(line)
        if m:
            in_item, continued = True, None
            if first_indent is None:
                first_indent = _indent(line)
            if m.group(1) not in ("x", "X") and m.group(2).strip():
                entry = item_choices(m.group(2).strip())
                if layout:
                    entry["line"] = _one_line(m.group(2))
                    if _indent(line) > first_indent:
                        entry["under"] = True
                    continued = entry
                out.append(("item", entry))
        elif not line.strip():
            in_item, continued = False, None
        elif in_item:
            # What follows a body in a command's text is the rest of the command, at the line's
            # start, so only an indented line is taken as the item going on.
            if continued is not None and line[:1] in (" ", "\t"):
                continued["more"] = True
        elif not NONE_LINE.match(line.strip()):
            out.append(("paragraph", line.strip()))
    if not seen and holds_open_questions(text, spelled):
        return [("unread", None)]
    return out


def open_items(text):
    """The open items of a body's Open questions section, as mod-kit reads them."""
    return [entry for kind, entry in section_entries(text) if kind == "item"]


_SLEEP_REPORT = None


def _sleep_report():
    """sleep_note's writer, whose check of a bedtime question this gate applies, loaded on first use."""
    global _SLEEP_REPORT
    if _SLEEP_REPORT is None:
        path = os.path.join(_HERE, "lib", "sleep-report.py")
        spec = importlib.util.spec_from_file_location("sleep_report", path)
        if spec is None or spec.loader is None:
            raise ImportError("cannot load %s" % path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _SLEEP_REPORT = module
    return _SLEEP_REPORT


# What a line needs, for each fault the writer's check names, in the words of an item's line. A
# fault with no entry here is said in the writer's own words.
QUESTION_NEEDS = {
    "too-few-answers": "it needs the answers Dan can pick after the question, as (choices: <an answer> / <another answer>)",
    "no-recommendation": "it needs the answer you recommend after its choices, as Recommended: <one of the choices>, since <why>",
    "recommended-not-an-answer": "Recommended: must name one of its choices word for word",
    "no-reason": "it needs the reason after the recommended answer, as , since <one line of why>",
}
NOT_A_QUESTION = "not-a-question"
# What an open item that is no question needs, by what it is (claude-config#5177).
ITEM_NEEDS = {
    "statement": ("it states something and asks nothing, so /sleep has nothing to ask Dan and the line would "
                  "sit open. Write it as the question Dan must answer, ending in a question mark, with its "
                  "choices and the recommended one, or move it into the issue's own text above the section"),
    "decision": ("it records a decision already made, which is no open question, and asking it again "
                 "invites a second answer. Write the decision in the issue's own text above the section, "
                 "and keep the section for what Dan has still to decide"),
}
# What a refused item is told of its layout: /sleep reads every bullet as an item, and only the
# bullet's own line, so a refusal that comes of either says so.
UNDER_ANOTHER = ("it is indented under another item, and /sleep reads every bullet as an item of its own, "
                 "whatever its indent: put its words on the line of the item above it, or in the issue's own "
                 "text above the section")
GOES_ON = ("/sleep reads only an item's own line, and this one goes on under it: a question written on a "
           "line under the item is never asked, so put it on the item's own line")
UNREAD_SECTION = ("the Open questions heading: the gate found it in this command but could not read the lines "
                  "under it as the command spells the body, so it cannot tell whether a question there names "
                  "its choices. Write the body as a heredoc or in a file passed with --body-file, the heading "
                  "and each item on a line of its own")


def _quoted(line):
    return '"%s"' % (line if len(line) <= 120 else line[:117] + "...")


def question_line_faults(args, command, place=None):
    """Each line of this create's Open questions that asks a question /sleep could not put to Dan
    with answers to pick, as a line quoting it and saying what it needs.

    Read from the create's own --body and any --body-file the gate can read, where a question
    written as a paragraph is named too, since /sleep reads only items. A body neither shows (a
    variable, a file this command writes) is read from the command's text, items only, since what
    follows a body there is the rest of the command. An open item that asks nothing is named too
    (claude-config#5177), as a statement or as a decision already made, unless it says there are no
    open questions; a paragraph that asks nothing is the section's prose, and is never judged. A
    refused item indented under another, and a statement that goes on under its own line, are told
    how /sleep reads them.

    A section whose heading is found and whose lines cannot be read is said (UNREAD_SECTION), never
    passed as holding no question. Two bodies are left to the rules that own them: a body file the
    gate cannot read, which the body file rule refuses by its path, and one this command writes from
    something it does not show, which no rule of the gate holds against a create (body_carries).
    """
    sources = []
    for body in scan.flag_values(args, "--body", "-b"):
        if holds_open_questions(body, spelled=True):
            sources.append(section_entries(body, spelled=True, layout=True))
    files = body_files(args, command, place)
    for _, state, detail in files:
        if state == "text" and holds_open_questions(detail):
            sources.append(section_entries(detail, layout=True))
    if not sources and not any(state in ("hidden", "unreadable", "missing") for _, state, _ in files):
        sources.append([e for e in section_entries(command, spelled=True, every=True, layout=True) if e[0] != "paragraph"])
    out = [UNREAD_SECTION] if any(kind == "unread" for entries in sources for kind, _ in entries) else []
    sources = [[e for e in entries if e[0] != "unread"] for entries in sources]
    if not any(sources):
        return out
    try:
        rules = _sleep_report()
    except Exception as e:  # the library is missing or broken: said, never passed over or crashed on
        return out + ["the gate could not load lib/sleep-report.py, which holds what a bedtime question "
                      "needs (claude-sync pull restores it): %s" % e]
    for entries in sources:
        for kind, entry in entries:
            if kind == "paragraph":
                faults = rules.bedtime_question_faults({"text": entry})
                needs = [] if NOT_A_QUESTION in faults else ["it asks a question but is not an item, so /sleep would never ask it"]
                words = entry
            else:
                words = entry["words"]
                kind = rules.open_line_kind(words, entry.get("line"))
                if kind == "none":
                    continue
                if kind in ITEM_NEEDS:
                    needs = [ITEM_NEEDS[kind]]
                else:
                    note = {"text": words, "options": entry["choices"],
                            "recommended": entry.get("recommended"), "reason": entry.get("reason")}
                    faults = rules.bedtime_question_faults(note)
                    needs = [QUESTION_NEEDS.get(f) or rules.fault_said(f, note) for f in faults]
                if needs and entry.get("under"):
                    needs.append(UNDER_ANOTHER)
                if kind == "statement" and entry.get("more"):
                    needs.append(GOES_ON)
            line = "%s: %s" % (_quoted(words), "; ".join(needs))
            if needs and line not in out:
                out.append(line)
    return out


def _here():
    """Where a create runs when nothing more is known: this process's directory and environment."""
    return scan.Place(os.getcwd(), dict(os.environ))


def body_files(args, command, place=None, flags=("--body-file", "-F"), clustered=False):
    """What the gate can tell about each --body-file one create names, as (word, state, detail).
    flags: the flag naming the file, long then short; the work names gate reads gh release's
    --notes-file (-F) and a gist's files by the same rule (claude-config#2398). clustered: also the
    short flag after other one letter flags (`-dF body.md`, scan.flag_values), asked for only by the
    work names gate, for which another file can only refuse more (claude-config#2412).

    word is the path as the command spells it, after the shell's quoting. state is one of:
      "stdin"       `-F -`, `-F-`, `--body-file=-`: standard input, judged from the command text
      "hidden"      written by this command from something it does not show (a script, an expansion),
                    or named through a variable only running the command fills in (a loop's, a
                    function's $1) where some non-empty file matches: either way, not judged here
      "shown"       written by this command from text it shows, so judged from the command (#1246)
      "text"        read from disk; detail is the text
      "missing"     none of those, and no file is there (or no file at all matches a pattern the
                    command fills in as it runs); detail says where it looked (#1416)
      "unreadable"  none of those, and not a file the gate can read for another reason (an empty
                    file, a variable never set, a path it cannot work out); detail says why (#1416)

    A path is read the way the shell will read it where the create runs (scan.resolve_path): a
    variable the command does not set and its environment does not hold is empty there, and a
    relative path is read against the command's directory and any cd before the create. A file the
    command itself writes is matched by its spelling or by where it resolves to, and is never
    unreadable, since the command makes it. A file present but empty, or only blank lines, files a
    blank description, so it counts as unreadable too.
    """
    place = place or _here()
    words = scan.flag_values(args, *flags, clustered=clustered)
    if not words:
        return []
    try:
        writes = scan.file_writes_in_context(command, place.start, place.environ)
        writes_known = True
    except scan.Unreadable:
        writes, writes_known = [], False
    out = []
    for word in words:
        if word == "-":
            out.append((word, "stdin", None))
            continue
        path, why = scan.resolve_path(word, place)
        # A write is this file when both land in one place, read where each happens, so a file written
        # before a later cd is found where it was written (claude-config#1436). Only where either
        # cannot be placed (a substitution, a cd the gate cannot follow) is the spelling matched.
        written = [w for w in writes
                   if (w[3] == path if w[3] and path else _same_path(w[0], word))]
        if any(not shown for _, _, shown, _ in written):
            out.append((word, "hidden", None))
            continue
        if any(not appends for _, appends, _, _ in written):
            out.append((word, "shown", None))
            continue
        if why:
            # Appended to here, from shown text, at a place the gate cannot find: judged from the text.
            out.append((word, "shown", None) if written else (word, "unreadable", why))
            continue
        if scan.RUNTIME in path:
            # Part of the path is filled in only as the command runs (a loop's variable, a function's
            # $1), so which file is unknown: some non-empty file must be one it could name.
            # The value may hold a / (a loop over a/x b/y), so a match a few directories down counts too
            # (claude-config#1436). Shallowest first, lazily, so the first good file ends the search.
            matched = good = False
            for pattern in ([] if written else scan.runtime_patterns(path)):
                for m in glob.iglob(pattern):
                    if os.path.isfile(m):
                        matched = True
                        good = os.path.getsize(m) > 0
                        if good:
                            break
                if good:
                    break
            if written or good:
                out.append((word, "hidden", None))
            else:
                out.append((word, "unreadable" if matched else "missing",
                            "no file matches %s that is not empty, nor any up to %d directories further down "
                            "(each * is filled in only as the command runs)"
                            % (scan.runtime_pattern(path), scan.RUNTIME_DEPTH)))
            continue
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError as e:
            if written:
                out.append((word, "shown", None))
            elif isinstance(e, FileNotFoundError):
                out.append((word, "missing", "%s does not exist" % path))
            elif isinstance(e, IsADirectoryError):
                out.append((word, "unreadable", "%s is a directory" % path))
            else:
                out.append((word, "unreadable", "%s cannot be read (%s)" % (path, e.strerror or e)))
            continue
        if not written and not text.strip():
            out.append((word, "unreadable", "%s is empty" % path))
            continue
        out.append((word, "text", text))
    if not writes_known:
        # Which files the command writes could not be read, so a file on disk may be one it is about
        # to replace (judged as before #1416: not at all), and a file not there yet one it makes.
        out = [(w, "hidden", None) if s == "text" else
               (w, s, d + "; the gate also could not read which files this command writes"
                if s in ("unreadable", "missing") else d)
               for w, s, d in out]
    return out


def unreadable_body_files(args, command, place=None, missing=True):
    """Each --body-file of one command the gate cannot read, as a line naming it and saying why.

    missing: whether a file that is not there counts. It does for gh issue create (#1416). The other
    commands leave it to gh, which stops on a missing body file before any request (claude-config#1435).
    """
    return ["--body-file %s: %s" % (word, why) for word, state, why in body_files(args, command, place)
            if state == "unreadable" or (missing and state == "missing")]


def body_carries(args, command, found, found_in_command=None, place=None):
    """Whether the body of a create holds what `found` looks for in a text.

    Looked for in the whole command text as well as the parsed arguments, because a body written
    as a heredoc inside a command substitution is only ever present as text, and in a --body-file
    when one is named. A body on standard input (`-F -`, `-F-`, `--body-file=-`) is judged by the
    command text alone, since what feeds it is part of the command.

    A body file the same command writes is judged from the command, not the disk (claude-config#1246):
    this gate runs before the command, so the file is missing or holds an older body. When what is
    written is text the command shows, and the line is nowhere in the command, the line is not in
    the file either. Written by anything else (a script, an expansion), it is not held against the
    create. A body file the gate cannot read is not judged here either: the body file rule refuses
    it, naming the path and why (claude-config#1416), so this rule does not also claim a section or
    line is missing from a file nobody could look in.

    `found_in_command`, when given, reads the command text and its arguments, as the command spells
    a body; `found` alone reads a body file, which is the body itself.
    """
    spelled = found_in_command or found
    if spelled(command) or any(spelled(a) for a in args):
        return True
    for _, state, detail in body_files(args, command, place):
        if state in ("hidden", "unreadable", "missing"):
            return True
        if state == "text" and found(detail):
            return True
    return False


MILESTONE_FIX = (
    "MILESTONE. Every issue belongs to one, so the backlog stays grouped by the work it serves.\n"
    "   Read the repo's open milestones: gh api \"repos/<owner>/<name>/milestones?state=open&per_page=100\" "
    "--jq '.[] | \"#\\(.number) \\(.title)\"'\n"
    "   If one fits, add --milestone \"<its exact title>\" and re-run. gh matches by name, so a case variant "
    "is not found.\n"
    "   If none fits, do NOT invent one for a single issue. A milestone is the overarching FEATURE, and its issues are what has "
    "to ship for that feature to be done, so opening one for a single issue never makes sense. A new one "
    "is for a feature planned through /plan-council, /plan-lite or /milestone, or for two or more issues going "
    "into it at once, as ~/.claude/skills/milestone/NAMING.md says. For anything else, put it in "
    "the repo's catch-all, which needs no approval and is a REAL milestone holding the standalone issues:\n"
    "   bash ~/.claude/skills/milestone/ensure-milestone.sh \"<owner>/<name>\" \"Ungrouped\"\n"
    "   A category like accessibility or tech debt is a LABEL, never a milestone, because an issue is "
    "routinely two categories at once and can hold only one milestone."
)

def priority_scale():
    path = os.path.join(_HERE, "..", "skills", "milestone", "priority-levels.tsv")
    try:
        with open(path, encoding="utf-8", errors="strict") as f:
            rows = [line.rstrip("\n").split("\t") for line in f if line.strip()]
        if [row[0] for row in rows] != ["priority-p%d" % n for n in range(5)] or not all(
                len(row) == 5 and all(row) for row in rows):
            raise ValueError("not the five levels")
        return "".join("     %s   %s\n" % (row[0], row[2]) for row in rows)
    except (OSError, ValueError) as e:
        return ("     priority-p0 to priority-p4 (priority-levels.tsv could not be read: %s. "
                "NAMING.md has the meanings)\n" % type(e).__name__)


PRIORITY_FIX = (
    "PRIORITY. Exactly one level, the only urgency scale:\n"
    + priority_scale() +
    "   YOU PICK IT, whoever noticed, and say the issue and its level in one line under \"Decided for "
    "you\" (claude-config#5715).\n"
    "   If the five labels do not exist in the repo yet: bash ~/.claude/skills/milestone/ensure-priority-labels.sh "
    "\"<owner>/<name>\"\n"
    "   Never apply a sev-* or severity:* label: they are retired."
)

CATEGORY_FIX = (
    "CATEGORY. At least one label saying what the issue is ABOUT, and as many as genuinely apply: an "
    "accessibility fix that is also tech debt gets both.\n"
    "   A starting point, one for the kind of work: bug, enhancement, tech-debt, documentation.\n"
    "   And any that fit for what it touches: accessibility, ui-ux, performance, security, data-integrity, "
    "error-handling, monitoring, analytics, ci-hygiene, test-coverage, onboarding, deployment.\n"
    "   Those are a starting point and not a fixed list, and this gate never checks WHICH label you used, "
    "only that a category is there. Read the repo's own labels first and prefer one that already exists over "
    "a near synonym (if the repo says `ux`, use `ux`, not `ui-ux`):\n"
    "   gh label list --limit 100\n"
    "   If nothing covers it, create a label rather than forcing a bad fit or leaving the issue bare. Keep it "
    "short, kebab-case and reusable:\n"
    "   gh label create <name> --color <hex> --description \"<what it means>\"\n"
    "   Never apply claude-suggested or any label attributing the issue to Claude or AI."
)

# Judged on the body, so it reads the command as the session line does (claude-config#1279).
OPEN_QUESTIONS_RULE = {
    "name": "an Open questions section",
    "check": lambda args, command, place: has_open_questions(args, command, place),
    "fix": ("OPEN QUESTIONS. The body ends its prose with a section listing what only Dan can decide about "
            "this issue, so /sleep asks each before the night begins instead of a worker finding it "
            "overnight. One unchecked item a question, on one line, ending with the answers he can pick, "
            "each saying what picking it does, then the one you recommend and one line of why "
            "(claude-config#1771, #4757); if there are none, write None under it:\n"
            "   ## Open questions\n"
            "   - [ ] <a decision only Dan can make>? (choices: <an answer> / <another answer>) "
            "Recommended: <one of the choices>, since <why>.\n"
            "   (or: None)\n"
            "   It goes in --body or the --body-file, before the session line."),
    "override": "SKIP_OPEN_QUESTIONS_CHECK=1",
}

# What each question in that section carries (claude-config#4757), judged by question_line_faults.
# It shares the section rule's override. One create never fails both, since a body with no section
# has no line to judge, so for one create the override still waives one failing rule. A command
# holding two creates can fail one rule with each, and the one override then waives both.
QUESTION_CHOICES_RULE = {
    "name": "choices and a recommended answer on each open question",
    "check": lambda args, command, place: not question_line_faults(args, command, place),
    "details": lambda args, command, place: question_line_faults(args, command, place),
    "fix": ("QUESTION CHOICES. /sleep asks each open question of the section in a dialog before the night "
            "begins, so each one names the answers Dan can pick, at least two, each saying what picking "
            "it does, then the one you recommend and one line of why (claude-config#4757). Each line "
            "below, and what it needs:\n"
            "{details}\n"
            "   Write each question as one unchecked item on one line, the recommended answer word for "
            "word one of its choices:\n"
            "   - [ ] Keep the old export flag? (choices: Keep it for old reports / Drop it and convert "
            "them) Recommended: Keep it for old reports, since nothing reads the new format yet.\n"
            "   A question already settled, or one that is not Dan's to decide, is no open question: "
            "leave it out, and write None under the heading when none is left. An open item that states "
            "something or records a decision already made is refused for the same reason "
            "(claude-config#5177): /sleep asks only questions, so it would sit in the section unasked."),
    "override": "SKIP_OPEN_QUESTIONS_CHECK=1",
}

# A --body-file the gate cannot read (claude-config#1416). Before it, the gate passed one, so
# slate#3924 and #3925 were filed with a body holding only the session line from a path
# through a variable an earlier Bash call had set. `details` names each path and why, and evaluate
# fills them into {details}.
BODY_FILE_RULE = {
    "name": "a body file it can read",
    "check": lambda args, command, place: not unreadable_body_files(args, command, place),
    "details": lambda args, command, place: unreadable_body_files(args, command, place),
    "fix": ("BODY FILE. The command points gh at a description the gate cannot find. Each --body-file "
            "below, read as the shell will read it when the command runs:\n"
            "{details}\n"
            "   Write the path out in full, or set any variable it uses in this same command, make sure "
            "the file holds the description, then re-run."),
    "override": "SKIP_BODY_FILE_CHECK=1",
}

# The same rule for the other gh commands that post a body from a file (scan.BODY_FILE_COMMANDS,
# claude-config#1435), the only rule they get. A missing file is left to gh, which stops on one before
# any request (each of the six measured 2026-10-20, gh 2.89.0); refusing it here as well refused only
# commands that write the file through a script the gate cannot read, 10 of about 1550 past ones. What
# gh lets through is what it refuses: an empty file, a variable never set, a path it cannot work out.
OTHER_BODY_FILE_RULE = dict(
    BODY_FILE_RULE,
    check=lambda args, command, place: not unreadable_body_files(args, command, place, missing=False),
    details=lambda args, command, place: unreadable_body_files(args, command, place, missing=False),
)


# The table. A new rule is one entry: what it is called, how to detect it from the create's
# arguments, the whole command and the place it runs (scan.Place), what to say, and its own
# override. Order is the order the fixes are listed in.
RULES = [
    {"name": "a milestone", "check": lambda args, command, place: has_milestone(args), "fix": MILESTONE_FIX, "override": "SKIP_MILESTONE_CHECK=1"},
    {"name": "a priority label", "check": lambda args, command, place: has_priority(args), "fix": PRIORITY_FIX, "override": "SKIP_PRIORITY_CHECK=1"},
    {"name": "a category label", "check": lambda args, command, place: has_category(args), "fix": CATEGORY_FIX, "override": "SKIP_CATEGORY_CHECK=1"},
    OPEN_QUESTIONS_RULE,
    QUESTION_CHOICES_RULE,
    BODY_FILE_RULE,
]


def session_rule(line):
    """The session line rule, which exists only inside a session: its fix names the exact line."""
    return {
        "name": "the session that filed it",
        "check": lambda args, command, place: has_session_line(args, command, place),
        "fix": ("SESSION. End the body with the line naming this session, the same line commits and pull "
                "requests carry, so a session reading the issue list can tell which session filed what:\n"
                "   " + line + "\n"
                "   Put it on its own line, after a blank line, at the end of --body or the --body-file."),
        "override": "SKIP_SESSION_LINE_CHECK=1",
    }


def evaluate(command, cwd=None):
    """Which rules fail, across every create in the command, and every other gh command that posts a
    body from a file (scan.BODY_FILE_COMMANDS, claude-config#1435), which only the body file rule judges.

    cwd is the directory the command starts in (the payload's), this process's when not given.
    Returns (issue_count, [failing rule dicts], [other commands refused]). The count is of offending
    creates, so the message can say "1 issue" or "3 issues" correctly; the other commands are named
    once each, as `gh pr create`. A rule with `details` comes back with its fix filled in from every
    command's details, each named once.
    """
    found = scan.scan_gh_in_context(command, cwd or os.getcwd(), dict(os.environ), scan.BODY_FILE_COMMANDS)
    rules = list(RULES)
    line = session_line() if any(kind == scan.CREATE for kind, _, _, _ in found) else None
    if line:
        rules.append(session_rule(line))
    offenders = 0
    others = []
    by_creates = set()
    failing = []
    details = {}
    for kind, args, envs, place in found:
        judged = rules if kind == scan.CREATE else [OTHER_BODY_FILE_RULE]
        missing = [r for r in judged if r["override"] not in envs and not r["check"](args, command, place)]
        if not missing:
            continue
        if kind == scan.CREATE:
            offenders += 1
        elif "gh %s %s" % kind not in others:
            others.append("gh %s %s" % kind)
        for r in missing:
            if r["name"] not in [f["name"] for f in failing]:
                failing.append(r)
            if kind == scan.CREATE:
                by_creates.add(r["name"])
            if "details" in r:
                seen = details.setdefault(r["name"], [])
                seen += [d for d in r["details"](args, command, place) if d not in seen]
    # Which rules a create failed, so the header names only what an issue misses, never a rule only
    # another command failed.
    failing = [dict(r, fix=r["fix"].format(details="\n".join("     " + d for d in details[r["name"]])))
               if "details" in r else dict(r) for r in failing]
    for r in failing:
        r["by_create"] = r["name"] in by_creates
    return offenders, failing, others


def build_reason(offenders, failing, others=()):
    """The refusal: the issue rules' framing when a create fails, the body file's alone otherwise."""
    handed = ("%s a --body-file the gate cannot read, which would post a blank or wrong body%s"
              % (" and ".join(others),
                 ", and an edit would blank the description already there" if any(o.endswith(" edit") for o in others) else ""))
    if not offenders:
        lines = ["This command would hand %s.\n" % handed, "Fix it, then re-run the command:\n"]
    else:
        names = ", ".join(r["name"] for r in failing if r.get("by_create", True))
        lines = [
            "This command would file %s missing %s. Every issue carries a milestone, a priority, at least one "
            "category and an Open questions section, so the backlog can be read by feature, by urgency and by "
            "area, and /sleep can ask what only Dan can decide; one filed from a Claude session names that session.\n"
            % (scan.plural_issues(offenders), names),
            "Fix each one, then re-run the command:\n",
        ]
        if others:
            lines.insert(1, "It would also hand %s.\n" % handed)
    for n, rule in enumerate(failing, 1):
        lines.append("%d. %s\n" % (n, rule["fix"]))
    if offenders:
        lines.append("The full rule for all of this is in ~/.claude/skills/milestone/NAMING.md.\n")
    lines.append(
        "If one of these genuinely does not apply (a repo you do not own, a throwaway repo, a path the gate "
        "cannot see is there), say so and re-run with the visible override for JUST that one, so waiving it "
        "cannot waive the others: %s <the same command>. An override is good for the one command it "
        "prefixes, never standing permission."
        # Each once, in the order met: two failing rules can share one.
        % " / ".join(dict.fromkeys(r["override"] for r in failing))
    )
    return "\n".join(lines)


def _has_override(command, override):
    """Whether the text of a command it could not read sets an override anywhere as a word of its own."""
    return re.search(r"(?:^|[\s;&|(])%s(?=\s)" % re.escape(override), command) is not None


def unreadable_reason(command, error):
    """The refusal for a command the gate could not read (claude-config#1485), or None to pass it.

    Refused when its text names a command the gate judges: a gh issue create that files an issue, or a
    body file command (scan.BODY_FILE_COMMANDS) naming a --body-file, the only thing it judges there.
    Which command an override prefixes cannot be read either, so one anywhere counts, and passing the
    command takes the override of every rule the gate could not judge.
    """
    named, overrides = [], []
    for kind, args in scan.gated_in_text(command):
        if kind == scan.CREATE:
            if any(a in scan.NON_FILING_FLAGS for a in args):
                continue
            judged = list(RULES)
            line = session_line()
            if line:
                judged.append(session_rule(line))
        elif scan.flag_values(args, "--body-file", "-F"):
            judged = [OTHER_BODY_FILE_RULE]
        else:
            continue
        if "gh %s %s" % kind not in named:
            named.append("gh %s %s" % kind)
        # Each once: the two Open questions rules share one override.
        for r in judged:
            if r["override"] not in overrides:
                overrides.append(r["override"])
    if not named or all(_has_override(command, o) for o in overrides):
        return None
    if isinstance(error, scan.ReaderMissing):
        # Nothing in the command is wrong, so the remedy is the reader, not a quote (claude-config#2059).
        remedy = ("Put lib/shell-words.py back beside the gate (claude-sync pull restores it), then re-run")
    else:
        remedy = "Close that quote, or reword so the line holds no lone quote, then re-run"
    return ("The issue field gate could not read this command, so it cannot judge the %s in it: %s. %s; if the "
            "command is right as written, say so and put %s in front of it, which waives every rule the gate "
            "could not judge, for that one command only."
            % (" or the ".join(named), error, remedy, " ".join(overrides)))


def main():
    # Asked by create-milestone.sh, whose creates this gate never sees, whether a body already has
    # the section, so the two read it by one rule (claude-config#1320). The answer is printed, yes
    # or no, never an exit code, since a crash exits 1 too and would read as no (lessons review).
    if sys.argv[1:] == ["--holds-open-questions"]:
        print("yes" if holds_open_questions(io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()) else "no")
        return 0
    try:
        data = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
        command = (data.get("tool_input") or {}).get("command") or ""
        cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else None
    except Exception:
        return 0

    try:
        offenders, failing, others = evaluate(command, cwd)
    except scan.Unreadable as e:
        reason = unreadable_reason(command, e)
        if reason:
            json.dump(scan.deny_payload(reason), sys.stdout)
        return 0

    if not offenders and not others:
        return 0

    json.dump(scan.deny_payload(build_reason(offenders, failing, others)), sys.stdout)
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main())
