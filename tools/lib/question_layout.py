#!/usr/bin/env python3
"""Where a mod lays text out by counting spaces or draws a rule, read from its source
(claude-config#4501). A question a guard asks Dan is read in the terminal and in the phone app,
which shows it in a proportional font about 30 letters wide: text padded into columns drifts
apart there, and a rule drawn across the terminal wraps into several rows. So a question is laid
out by mod-kit's hooks/questionlayout.ts, which does neither, and this names every place a mod's
own code does either one itself.

What is named, by what the code does and not one spelling of it:
  - text padded with spaces: a text of spaces repeated (' '.repeat(n), or a const of the same file
    holding only spaces), and padEnd or padStart with no fill or a fill that holds no letter or
    digit;
  - a rule: a text holding no letter, digit or space repeated past the narrow limit, or a number of
    times that is not a number written in the same file; and a text written out that holds one
    such character more times running than the limit;
  - a repeat of anything that is not a text written in the same file, a number of times that is
    not a small number written there, since what it draws cannot be read.

Not every such line draws a question: a reader blanks code out with spaces, and the band is drawn
in the terminal alone. Each of those is listed in NOT_QUESTION_TEXT with its reason, and a line the
list does not name is taken for a question's, never passed over. An entry that excuses no line of
a mod Claude Code would load (one with hooks/hooks.json) fails, its file gone or its line gone, so
the list can only shrink.

What this cannot see, said here so the tool's name is not read as wider than it is: columns typed
out as spaces inside a text; padding built by a function this does not know (a join over an array
of spaces, a library); text that reaches a question from outside the mod; and a rule built from two
different characters in turn.

As a command:
  question_layout.py <mods dir>
      Prints one line for each place named, as `<mod>'s <file>:<line> <what>`, each faulty entry of
      the list, and a last line giving how many mods and files were read and how many lines the
      list excused. Exit 0 when nothing is named, 1 when something is or a mod's file cannot be
      read. Where the narrow limit cannot be read (mod-kit's layout file is missing, or exports no
      NARROW_RULE written as a number) nothing is checked: it prints why, with no line of counts,
      and exits 1. Handed anything but one argument, it prints its usage and exits 2.
"""
import itertools
import os
import re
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

LIMIT_FILE = os.path.join("mod-kit", "hooks", "questionlayout.ts")
LIMIT = re.compile(r"^export const NARROW_RULE = (\d+)\s*$", re.M)
CONST_TEXT = re.compile(r"\bconst\s+([A-Za-z_$][\w$]*)\s*(?::\s*string\s*)?=\s*('(?:[^'\\\n]|\\.)*'|\"(?:[^\"\\\n]|\\.)*\"|`(?:[^`\\$\n]|\\.)*`)\s*(?:;|$)", re.M)
CONST_NUMBER = re.compile(r"\bconst\s+([A-Za-z_$][\w$]*)\s*(?::\s*number\s*)?=\s*(\d+)\s*(?:;|$)", re.M)
CALL = re.compile(r"\.(repeat|padEnd|padStart)\s*\(")
NAME_BEFORE = re.compile(r"([A-Za-z_$][\w$]*)\s*$")
TEXT_BEFORE = re.compile(r"('(?:[^'\\\n]|\\.)*'|\"(?:[^\"\\\n]|\\.)*\"|`(?:[^`\\$\n]|\\.)*`)$")
ESCAPE = re.compile(r"\\u\{([0-9a-fA-F]+)\}|\\u([0-9a-fA-F]{4})|\\x([0-9a-fA-F]{2})")


def _unescaped(body):
    return ESCAPE.sub(lambda m: chr(int(m.group(1) or m.group(2) or m.group(3), 16)), body)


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


def _is_rule(text):
    return text != "" and not any(c.isalnum() for c in text) and not text.isspace()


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


def sites(text, jsx, limit):
    """Each place text lays out by spaces or draws a rule, as (line, what)."""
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
            found.append((line_of(m.start()), f"calls {m.group(1)} in a way that cannot be read to its end"))
            continue
        arguments = _split_arguments(code[open_at + 1 : close - 1], plain[open_at + 1 : close - 1])
        if m.group(1) != "repeat":
            fill = _text_of(arguments[1], texts) if len(arguments) > 1 and arguments[1] else None
            if len(arguments) > 1 and arguments[1] and fill is None:
                found.append((line_of(m.start()), f"pads text to a width with {m.group(1)} and a fill that is not a text written in this file"))
            elif fill is None or not any(c.isalnum() for c in fill):
                found.append((line_of(m.start()), f"pads text to a width with {m.group(1)}, which lines up only in a fixed width font"))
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
            if count is None or count > limit:
                found.append((line_of(m.start()), "repeats something that is not a text written in this file, a number of times that is not a small number written here, so what it draws cannot be read"))
        elif receiver != "" and receiver.isspace():
            found.append((line_of(m.start()), "pads text with spaces, which lines up only in a fixed width font"))
        elif _is_rule(receiver):
            if count is None:
                found.append((line_of(m.start()), f"draws a rule whose length is not a number written in this file, and a rule is at most {limit} characters"))
            elif count * len(receiver) > limit:
                found.append((line_of(m.start()), f"draws a rule of {count * len(receiver)} characters, and a rule is at most {limit}"))

    # A rule written out in full, in any text of the file.
    i = 0
    while i < len(text):
        if kind[i] != ts.STRING:
            i += 1
            continue
        j = i
        while j < len(text) and kind[j] == ts.STRING:
            j += 1
        longest = max((len(list(run)) for c, run in itertools.groupby(_body(text[i:j])) if _is_rule(c)), default=0)
        if longest > limit:
            found.append((line_of(i), f"holds a rule of {longest} characters written out, and a rule is at most {limit}"))
        i = j
    return sorted(set(found))


def main(mods):
    try:
        with open(os.path.join(mods, LIMIT_FILE)) as f:
            limit_text = f.read()
    except (OSError, UnicodeDecodeError) as e:
        print(f"check-mod-question-layout: {LIMIT_FILE} cannot be read ({e}), so the widest rule a question may hold is not known and nothing was checked.")
        return 1
    limit = LIMIT.search(limit_text)
    if not limit:
        print(f"check-mod-question-layout: {LIMIT_FILE} exports no NARROW_RULE written as a number, so the widest rule a question may hold is not known and nothing was checked.")
        return 1
    limit = int(limit.group(1))

    failed = 0
    used = set()
    n_mods = n_files = excused = 0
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
                print(f"check-mod-question-layout: {entry}'s {rel} cannot be read ({e}), so whether it lays a question out in columns was not checked.")
                failed = 1
                continue
            n_files += 1
            lines = text.split("\n")
            for line, what in sites(text, ts.is_jsx(path), limit):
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
        for e in unlisted:
            print(f"check-mod-question-layout: {entry}'s folder {getattr(e, 'filename', '?')} cannot be listed ({e}), so its files were not checked.")
            failed = 1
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
