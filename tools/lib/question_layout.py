#!/usr/bin/env python3
"""Where a mod lays text out by counting spaces or draws a rule, read from its source
(claude-config#4501). A question a guard asks Dan is read in the terminal and in the phone app,
which shows it in a proportional font about 30 letters wide: text padded into columns drifts
apart there, and a rule drawn across the terminal wraps into several rows. So a question is laid
out by mod-kit's hooks/questionlayout.ts, which does neither, and this names every place a mod's
own code does either one itself.

What a column and a rule are is read in one place, laidOut in mod-kit's hooks/shown.ts, which also
judges a question when it is asked (claude-config#4512): this hands it each text a mod's code
writes out or repeats, through tools/lib/question-text.mjs, and words what it answers. So a text
this names is one mod-kit redraws or refuses when it is asked, and the two cannot come to disagree.

What is named, by what the code does and not one spelling of it:
  - text padded with spaces: a text of spaces repeated (' '.repeat(n), or a const of the same file
    holding only spaces), and padEnd or padStart with no fill or a fill that holds no letter or
    digit;
  - a text written out that mod-kit reads as laid out: a line with a run of two or more spaces
    between two characters that are not spaces, or one character that is no letter, digit or
    space more times running than the narrow limit;
  - a rule drawn by repeating: a text written in the same file repeated into one mod-kit reads as
    a rule, the number of times written there or, where it is not, one more than the limit;
  - a repeat of anything that is not a text written in the same file, a number of times that is
    not a small number written there, since what it draws cannot be read.

Not every such line draws a question: a reader blanks code out with spaces, and the band is drawn
in the terminal alone. Each of those is listed in NOT_QUESTION_TEXT with its reason, and a line the
list does not name is taken for a question's, never passed over. An entry that excuses no line of
a mod Claude Code would load (one with hooks/hooks.json) fails, its file gone or its line gone, so
the list can only shrink.

What this cannot see, said here so the tool's name is not read as wider than it is: a run of
spaces that stands between two values a template inserts, or between a value and the text beside
it; padding built by a function this does not know (a join over an array of spaces, a library);
and a rule built from two different characters in turn. Text that reaches a question from outside
the mod is not in its source at all: mod-kit judges that when the question is asked.

As a command:
  question_layout.py <mods dir>
      Prints one line for each place named, as `<mod>'s <file>:<line> <what>`, each faulty entry of
      the list, and a last line giving how many mods and files were read and how many lines the
      list excused. Exit 0 when nothing is named, 1 when something is or a mod's file cannot be
      read. Where mod-kit's reading cannot be run (its hooks/shown.ts is missing or exports no
      laidOut or no NARROW_RULE that is a whole number, or there is no node to run it with)
      nothing is checked: it prints why, with no line of counts, and exits 1. Handed anything but
      one argument, it prints its usage and exits 2.
"""
import json
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ts_source as ts  # noqa: E402

# (mod, file under the mod, text the line holds, why the line draws no question)
NOT_QUESTION_TEXT = [
    ("ask-before-saving", "hooks/rules.ts", "' '.repeat(m.length)", "blanks a quoted path out of a command before it is read, keeping each character's place"),
    ("manual-steps", "hooks/card.ts", "padStart(width)", "numbers the clicks of a step on the steps card, which is drawn in a pane and never asked as a question"),
    ("mod-kit", "hooks/code.ts", "' '.repeat(1 + nl.length)", "blanks a line continuation out of code before it is read, keeping each character's place"),
    ("mod-kit", "hooks/code.ts", "' '.repeat(joined)", "blanks joined awk text out of code before it is read, keeping each character's place"),
    ("mod-kit", "hooks/code.ts", "' '.repeat(j - i - 1)", "blanks a quoted text out of code before it is read, keeping each character's place"),
    ("mod-kit", "hooks/commands.ts", "' '.repeat(s.len)", "blanks a span out of a command before it is read, keeping each character's place"),
    ("mod-kit", "hooks/register.tsx", ".repeat(Math.max(1, columns - inset))", "the rule over the band above the prompt, drawn in the terminal at the terminal's own width"),
    ("scope-modes", "hooks/sql.ts", "' '.repeat(Math.max(0, to - from))", "blanks a quoted text out of SQL before it is read, keeping each character's place"),
    ("scope-modes", "hooks/sql.ts", "' '.repeat(i - start + 1)", "blanks a comment out of SQL before it is read, keeping each character's place"),
]

KIT_FILE = os.path.join("mod-kit", "hooks", "shown.ts")
KIT_ENTRY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "question-text.mjs")
# The longest text a repeat is written out to before mod-kit reads it: far past any limit a rule
# could be held to, and short enough that a repeat of a million costs nothing.
MOST_REPEATED = 2000
CONST_TEXT = re.compile(r"\bconst\s+([A-Za-z_$][\w$]*)\s*(?::\s*string\s*)?=\s*('(?:[^'\\\n]|\\.)*'|\"(?:[^\"\\\n]|\\.)*\"|`(?:[^`\\$\n]|\\.)*`)\s*(?:;|$)", re.M)
CONST_NUMBER = re.compile(r"\bconst\s+([A-Za-z_$][\w$]*)\s*(?::\s*number\s*)?=\s*(\d+)\s*(?:;|$)", re.M)
CALL = re.compile(r"\.(repeat|padEnd|padStart)\s*\(")
NAME_BEFORE = re.compile(r"([A-Za-z_$][\w$]*)\s*$")
TEXT_BEFORE = re.compile(r"('(?:[^'\\\n]|\\.)*'|\"(?:[^\"\\\n]|\\.)*\"|`(?:[^`\\$\n]|\\.)*`)$")


def _unescaped(body):
    """A text's inside with its escapes undone, a line break written as an escape included, so its
    lines are the lines it is drawn in."""

    def undo(m):
        code = m.group(1) or m.group(2) or m.group(3)
        if code:
            return chr(int(code, 16))
        if m.group(4):
            return ""
        return ts.JS_ESCAPED.get(m.group(5), m.group(5))

    return ts.JS_ESCAPE.sub(undo, body)


def _body(literal):
    """What a text written in source holds: a quoted string's inside, or a piece of a template."""
    if len(literal) >= 2 and literal[0] in "'\"" and literal[-1] == literal[0]:
        return _unescaped(literal[1:-1])
    body = literal[1:] if literal[:1] in "`}" else literal
    if body.endswith("${"):
        body = body[:-2]
    elif body.endswith("`"):
        body = body[:-1]
    return _unescaped(body)


def read_by_kit(mods, texts, units):
    """What mod-kit's laidOut answers for each text, and for each unit repeated past the limit,
    with the limit itself: (limit, {text: answer}, {unit: answer}), an answer being None where
    nothing is laid out. Raises RuntimeError, with why, where mod-kit's reading cannot be run."""
    kit = os.path.join(mods, KIT_FILE)
    if not os.path.isfile(kit):
        raise RuntimeError(f"{KIT_FILE} is not there to read a text with")
    try:
        ran = subprocess.run(
            ["node", "--experimental-strip-types", "--no-warnings", KIT_ENTRY, kit],
            input=json.dumps({"texts": texts, "units": units}),
            capture_output=True,
            text=True,
            timeout=120,
        )
    except FileNotFoundError:
        raise RuntimeError(f"node is not installed, so {KIT_FILE} could not be run to read a text with")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise RuntimeError(f"{KIT_FILE} could not be run to read a text with ({e})")
    if ran.returncode != 0:
        said = ran.stderr.strip().splitlines()
        raise RuntimeError(f"{KIT_FILE} could not be run to read a text with ({said[-1] if said else f'node exited {ran.returncode}'})")
    try:
        out = json.loads(ran.stdout)
        limit, on_texts, on_units = out["limit"], out["texts"], out["units"]
    except (ValueError, KeyError, TypeError) as e:
        raise RuntimeError(f"what {KIT_FILE} answered could not be read ({e})")
    if not isinstance(limit, int) or len(on_texts) != len(texts) or len(on_units) != len(units):
        raise RuntimeError(f"{KIT_FILE} did not answer for every text it was handed")
    return limit, dict(zip(texts, on_texts)), dict(zip(units, on_units))


def _split_arguments(code, inside):
    """The arguments of a call, cut at the commas that are not inside a bracket of their own."""
    out, depth, start = [], 0, 0
    for i, c in enumerate(code):
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            out.append(inside[start:i])
            start = i + 1
    out.append(inside[start:])
    return [a.strip() for a in out]


def _text_of(expression, texts):
    """The text an expression is, where it is a text written here or a const of this file holding one."""
    if len(expression) >= 2 and expression[0] in "'\"`" and expression[-1] == expression[0] and "${" not in expression:
        return _body(expression)
    return texts.get(expression)


def _number_of(expression, numbers):
    if re.fullmatch(r"\d+", expression):
        return int(expression)
    return numbers.get(expression)


def claims(text, jsx):
    """Each place code may lay text out by spaces or draw a rule, as (line, kind, what): "said" with
    the words for a line named by what its code does, "unread" with the number of times something
    unreadable is repeated (None where that is not a number written here), "repeat" with a text
    and the number of times it is repeated (None likewise), and "written" with a text written out.
    The last three are settled by named(), once mod-kit has read the texts."""
    kind = ts.kinds(text, jsx)
    code = ts.code_only(text, jsx)
    plain = ts.strip_comments(text, jsx)
    texts = {m.group(1): _body(m.group(2)) for m in CONST_TEXT.finditer(plain)}
    numbers = {m.group(1): int(m.group(2)) for m in CONST_NUMBER.finditer(plain)}
    found = []
    line_of = lambda at: text.count("\n", 0, at) + 1  # noqa: E731

    for m in CALL.finditer(code):
        open_at = m.end() - 1
        close = ts.closing(code, open_at)
        if close is None:
            found.append((line_of(m.start()), "said", f"calls {m.group(1)} in a way that cannot be read to its end"))
            continue
        arguments = _split_arguments(code[open_at + 1 : close - 1], plain[open_at + 1 : close - 1])
        if m.group(1) != "repeat":
            fill = _text_of(arguments[1], texts) if len(arguments) > 1 and arguments[1] else None
            if len(arguments) > 1 and arguments[1] and fill is None:
                found.append((line_of(m.start()), "said", f"pads text to a width with {m.group(1)} and a fill that is not a text written in this file"))
            elif fill is None or not any(c.isalnum() for c in fill):
                found.append((line_of(m.start()), "said", f"pads text to a width with {m.group(1)}, which lines up only in a fixed width font"))
            continue
        # The receiver: a text written right before the dot, or a name.
        before = m.start()
        receiver = None
        if before > 0 and kind[before - 1] == ts.STRING:
            # Inside a template a quoted text touches the template's own text, so it is found by
            # its quotes, never by where the run of text starts.
            literal = TEXT_BEFORE.search(text[:before])
            receiver = _body(literal.group(1)) if literal else None
        else:
            name = NAME_BEFORE.search(code[:before])
            receiver = texts.get(name.group(1)) if name else None
        count = _number_of(arguments[0], numbers) if arguments and arguments[0] else None
        if receiver is None:
            found.append((line_of(m.start()), "unread", count))
        elif receiver != "" and receiver.isspace():
            found.append((line_of(m.start()), "said", "pads text with spaces, which lines up only in a fixed width font"))
        elif receiver != "":
            found.append((line_of(m.start()), "repeat", (receiver, count)))

    # Each text written out in the file, a piece of a template included.
    i = 0
    while i < len(text):
        if kind[i] != ts.STRING:
            i += 1
            continue
        j = i
        while j < len(text) and kind[j] == ts.STRING:
            j += 1
        found.append((line_of(i), "written", _body(text[i:j])))
        i = j
    return found


def _repeated(receiver, count):
    """A text repeated a number of times, written out no further than MOST_REPEATED characters."""
    return (receiver * min(count, MOST_REPEATED // len(receiver) + 1))[:MOST_REPEATED]


def named(found, limit, on_texts, on_units):
    """The claims that hold, as (line, what), by what mod-kit answered for each text."""
    out = []
    for line, kind, what in found:
        if kind == "said":
            out.append((line, what))
        elif kind == "unread":
            if what is None or what > limit:
                out.append((line, "repeats something that is not a text written in this file, a number of times that is not a small number written here, so what it draws cannot be read"))
        elif kind == "repeat":
            receiver, count = what
            if count is None:
                if (on_units.get(receiver) or {}).get("what") == "rule":
                    out.append((line, f"draws a rule whose length is not a number written in this file, and a rule is at most {limit} characters"))
                continue
            drawn = _repeated(receiver, count)
            answer = on_texts.get(drawn) or {}
            if answer.get("what") == "rule":
                # A rule that fills the whole of what was written out is as long as the repeat makes it.
                length = count * len(receiver) if answer["length"] == len(drawn) else answer["length"]
                out.append((line, f"draws a rule of {length} characters, and a rule is at most {limit}"))
        else:
            answer = on_texts.get(what) or {}
            if answer.get("what") == "rule":
                out.append((line, f"holds a rule of {answer['length']} characters written out, and a rule is at most {limit}"))
            elif answer.get("what") == "columns":
                out.append((line, "holds text set apart by a run of spaces written out, which lines up only in a fixed width font"))
    return sorted(set(out))


def asked_of_kit(found):
    """The texts and the units mod-kit must read to settle these claims."""
    texts, units = set(), set()
    for _, kind, what in found:
        if kind == "written":
            texts.add(what)
        elif kind == "repeat":
            receiver, count = what
            if count is None:
                units.add(receiver)
            elif count > 0:
                texts.add(_repeated(receiver, count))
    return texts, units


def main(mods):
    # Every file is read first, so mod-kit is asked once about all their texts together.
    unread = []
    files = []
    n_mods = 0
    for entry in sorted(os.listdir(mods)):
        folder = os.path.join(mods, entry)
        if not os.path.isfile(os.path.join(folder, ".claude-plugin", "plugin.json")):
            continue
        n_mods += 1
        unlisted = []
        for path in ts.mod_code(folder, onerror=unlisted.append):
            rel = os.path.relpath(path, folder)
            # A mod's copies of mod-kit's hooks are mod-kit's files, read once, in mod-kit.
            if entry != "mod-kit" and rel.split(os.sep)[:2] == ["hooks", "mod-kit"]:
                continue
            try:
                with open(path) as f:
                    text = f.read()
            except (OSError, UnicodeDecodeError) as e:
                unread.append(f"check-mod-question-layout: {entry}'s {rel} cannot be read ({e}), so whether it lays a question out in columns was not checked.")
                continue
            files.append((entry, rel, text.split("\n"), claims(text, ts.is_jsx(path))))
        for e in unlisted:
            unread.append(f"check-mod-question-layout: {entry}'s folder {getattr(e, 'filename', '?')} cannot be listed ({e}), so its files were not checked.")
    texts, units = set(), set()
    for _, _, _, found in files:
        more_texts, more_units = asked_of_kit(found)
        texts |= more_texts
        units |= more_units
    try:
        limit, on_texts, on_units = read_by_kit(mods, sorted(texts), sorted(units))
    except RuntimeError as e:
        print(f"check-mod-question-layout: {e}, so the widest rule a question may hold is not known and nothing was checked.")
        return 1

    failed = 1 if unread else 0
    for line in unread:
        print(line)
    used = set()
    n_files = len(files)
    excused = 0
    for entry, rel, lines, found in files:
        for line, what in named(found, limit, on_texts, on_units):
            source = lines[line - 1] if line - 1 < len(lines) else ""
            excuse = next((k for k, (mod, file, needle, _) in enumerate(NOT_QUESTION_TEXT) if mod == entry and file == rel and needle in source), None)
            if excuse is not None:
                used.add(excuse)
                excused += 1
                continue
            failed = 1
            print(
                f"check-mod-question-layout: {entry}'s {rel}:{line} {what}. The phone app shows a question in a proportional font about 30 letters wide, "
                f"so lay a question out with questionText, labeledFact and comparedFact from a copy of mod-kit's hooks/questionlayout.ts kept at hooks/mod-kit/questionlayout.ts. "
                f"Where the line draws no question, list it in tools/lib/question_layout.py (NOT_QUESTION_TEXT) with why."
            )
    for k, (mod, file, needle, _) in enumerate(NOT_QUESTION_TEXT):
        # Owed a line wherever its mod is one Claude Code would load: a stand-in mod without a hooks
        # module, as a test builds one, owes the list nothing.
        if k not in used and os.path.isfile(os.path.join(mods, mod, "hooks", "hooks.json")):
            print(f"check-mod-question-layout: the list excuses {mod}'s {file} for a line holding {needle!r}, and no line this scan names there holds it: delete the entry from NOT_QUESTION_TEXT in tools/lib/question_layout.py.")
            failed = 1
    if n_files == 0:
        print(f"check-mod-question-layout: no mod's source was found under {mods}, so nothing was checked.")
        failed = 1
    state = "one or more lay text out in columns or draw a rule, named above" if failed else "none lays text out in columns or draws a rule wider than the limit"
    print(f"check-mod-question-layout: {n_mods} mods and {n_files} files read, a rule held to {limit} characters, {excused} lines excused by the list: {state}.")
    return failed


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: question_layout.py <mods dir>", file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
