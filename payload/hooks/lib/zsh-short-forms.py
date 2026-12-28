#!/usr/bin/env python3
"""The command zsh runs behind one of its short forms, judged as a command by the Slack drafts
gate (claude-config#4663).

zsh starts a command in the middle of what the shared reader, asked as this gate asks it, hands
over as one command's text, so the command's name is taken to be the form's first word and the
command behind it is judged by nothing:

  * behind the head of a short loop: `for x (1) CMD`, `for ((;;)) CMD`, `foreach x (1) CMD`,
    `select x (1) CMD`;
  * behind a test that stands in front of the command it guards: `if [[ -n x ]] CMD`,
    `if (( 1 )) CMD`, the same behind while, until and elif, and behind a `]]` whose `[[` the
    reader cut off at an operator inside it;
  * behind the `}` of a group and the word that carries the list on: `{ A } always { CMD }`,
    `if [[ -n x ]] { A } else { CMD }`, `... } elif [[ -n y ]] CMD`;
  * behind the `}` of a group that is itself the test: `if { A } CMD`, and the same behind
    while, until and elif. Any word behind a `}` that stands alone is read as starting a command,
    so the words handed to a function with no name (`() { A } WORD`) are read as one too;
  * behind a pattern of the case zsh writes with braces, `case x { x) CMD ;; }`, the first on the
    line and each one after it, and behind any other `)` with no `(` before it in the text, which
    is where a head that started on an earlier line ends.

A form behind `repeat N`, `coproc` or a function with no name is found the same way. So is the
body of a function with several names, `function A B { CMD }` and `A B () CMD`: the reader
passes over a header of one name, so of these it passes over `function A` or nothing. A brace
glued to the command, which zsh reads as the brace of a group (`for x (1) {CMD}`), is read apart
from it.

THE RULE (judge_behind_form). Each command found is judged as the command it is, by the Judge's
own judge(), in the place it is written: what feeds the text feeds it, and a string a shell in it
is handed is read as a command line. A group in parentheses behind a form is read as a command
line of its own, and is refused as unread where a pipe feeds it, since the line read alone has
lost what the pipe carries. A group in braces whose last command ends at the `}` with no `;` is
read the same way: zsh ends that command at the `}`, which the reader, read as it stands, takes
for a word handed to it (`cat post.sh | for x (1) { bash }`). This is one more reading of a
command after the ones there were, so it can refuse a command those let through and never the
reverse.

Callers can rely on: None for a text that holds none of these forms, the reason a command behind
one posts, or the reason one could not be read. Nothing in a text is run.
"""
import re

# How many commands behind forms are read in one command's text.
MAX_BODIES = 8
# How much of the text in front of a command a refusal quotes.
HEAD_SHOWN = 60

LOOPS = frozenset(("for", "foreach", "select"))
CARRIES_ON = frozenset(("else", "elif"))
# Words that open a command of their own, so that none of them is a function's name in a header.
OPENS_A_COMMAND = LOOPS | frozenset(("case", "repeat", "function", "coproc", "[[", "always", "end"))
BRACE_FOLLOWED = re.compile(r"\}\s*(?:always|else|elif)\b|\}\s+\S")
# The } of each group a command stands in, behind that command, as form_bodies writes them.
GROUP_CLOSED = re.compile(r"(?:\s*;\s*\})+\s*$")
# A text that opens on words and then a group, and the header of one name the reader passes over
# in front of such a text: together, a function with several names.
WORDS_THEN_GROUP = re.compile(r"\s*(?:[^\s(){};|&<>]+\s+)+\{(?:\s|$)")
HEADER_BEFORE = re.compile(r"\bfunction\s+[^\s(){}]+\s+$")
SEVERAL_NAMES = re.compile(r"\bfunction\s+[^\s(){}]+\s+[^\s(){}]")
OPEN = ("op", "(")
CLOSE = ("op", ")")


def close_of(toks, k):
    """The index just past the ) that closes the ( at toks[k], or None where it never closes."""
    depth = 0
    for j in range(k, len(toks)):
        if toks[j] == OPEN:
            depth += 1
        elif toks[j] == CLOSE:
            depth -= 1
            if not depth:
                return j + 1
    return None


def head_end(toks, k):
    """The index just past a form's head that opens at toks[k], which stands where zsh starts a
    command, or None where no head opens there: a short loop's names and list, an arithmetic
    test, or `case WORD {` with its first pattern."""
    kind, raw = toks[k]
    n = len(toks)
    if toks[k] == OPEN:
        return close_of(toks, k) if toks[k + 1:k + 2] == [OPEN] else None
    if kind != "word":
        return None
    if raw in LOOPS:
        j = k + 1
        while j < n and toks[j][0] == "word":
            if toks[j][1] == "in":
                return None  # the loop every shell shares, which ends at a ; or a line break
            j += 1
        return close_of(toks, j) if toks[j:j + 1] == [OPEN] else None
    if raw == "case" and k + 2 < n and toks[k + 1][0] == "word" and toks[k + 2][0] == "word" \
            and toks[k + 2][1].startswith("{"):
        depth = 0
        for j in range(k + 3, n):
            if toks[j] == OPEN:
                depth += 1
            elif toks[j] == CLOSE:
                if depth <= 1:
                    return j + 1
                depth -= 1
    return None


def header_end(toks, k, reserved):
    """The index just past the header of a function with a name that opens at toks[k], which
    stands where zsh starts a command, or None where none opens there: `function A B`,
    `function A B ()` and `A B ()`. zsh takes every word in front of the `()` or the body for a
    name."""
    n = len(toks)
    keyword = toks[k] == ("word", "function")
    j = first = k + 1 if keyword else k
    while j < n and toks[j][0] == "word" and not toks[j][1].startswith("{") \
            and toks[j][1] not in reserved and toks[j][1] not in OPENS_A_COMMAND:
        j += 1
    if j == first:
        return None
    if toks[j:j + 2] == [OPEN, CLOSE]:
        return j + 2
    return j if keyword else None


def bodies_in(toks, reserved):
    """The index of each token of toks, one command's words and operators, at which zsh starts a
    command of its own behind a form (the module's text lists them). reserved holds the words the
    reader passes over where a command starts."""
    out, n, k = [], len(toks), 0
    starts, depth = True, 0
    while k < n:
        kind, raw = toks[k]
        if starts:
            if kind == "word" and (raw in reserved or raw == "coproc"):
                k += 1
                continue
            if kind == "word" and raw == "repeat" and toks[k + 1:k + 2] and toks[k + 1][0] == "word":
                k += 2
                continue
            if kind == "word" and raw == "function" and toks[k + 1:k + 2] in ([("word", "{")], [OPEN]):
                k += 3 if toks[k + 1] == OPEN and toks[k + 2:k + 3] == [CLOSE] else 1
                continue
            j = header_end(toks, k, reserved)
            if j is not None:
                if j < n:
                    out.append(j)
                k = j
                continue
            starts = False
            j = head_end(toks, k)
            if j is not None:
                if j < n:
                    out.append(j)
                k, starts = j, True
                continue
        at = None
        if toks[k] == OPEN:
            depth += 1
        elif toks[k] == CLOSE:
            if depth:
                depth -= 1
            else:
                at = k + 1
        elif kind == "word" and raw == "]]":
            if toks[k + 1:k + 2] != [CLOSE]:
                at = k + 1
        elif kind == "word" and raw.endswith("}") and toks[k + 1:k + 2] and toks[k + 1][0] == "word":
            after = toks[k + 1][1]
            if after == "always" and toks[k + 2:k + 3] and toks[k + 2][1].startswith("{"):
                at = k + 2
            elif after in CARRIES_ON or raw == "}":
                at = k + 1
        if at is not None and at < n:
            out.append(at)
            k, starts = at, True
            continue
        k += 1
    return out


def unglued(raw):
    """One word with a brace zsh reads as a group's own set apart from it: the { a word opens on
    (`{cmd`) and the } one ends on (`arg}`). A word that closes the brace it opens is a brace
    expansion, a parameter or a pattern, and is left as written."""
    if len(raw) < 2 or raw[0] in "$'\"\\":
        return raw
    if raw[0] == "{" and "}" not in raw and "," not in raw and ".." not in raw:
        return "{ " + raw[1:]
    if raw[-1] == "}" and raw[-2] != "\\" and raw.count("{") < raw.count("}"):
        return raw[:-1] + " }"
    return raw


def make():
    """The Judge's base for the rule."""

    class ZshShortForms:
        form_body = None  # the command behind a form that judge() is being asked about

        def form_tokens(self, s):
            """(s's words and operators, where each stands in s), read past each line break
            outside quotes: the reader hands over a list that spans lines (a short loop's, an
            array's) as one command's text, and sh_tokens stops at the first such break."""
            toks, places, base = [], [], 0
            while True:
                at = base
                for kind, raw in self.sh_tokens(s[base:] if base else s):
                    at = s.find(raw, at)
                    toks.append((kind, raw))
                    places.append(at)
                    at += len(raw)
                base = s.find("\n", at) + 1
                if not base:
                    return toks, places

        def form_bodies(self, text):
            """(the text with its glued braces set apart and each group's last command ended,
            where each command behind a form starts in it), or None where text holds none. Asked
            of every command, so a text holding none of the marks a form is written with is
            answered before it is read."""
            if ")" not in text and "]]" not in text and not BRACE_FOLLOWED.search(text) \
                    and ("function" not in text or not SEVERAL_NAMES.search(text)):
                return None
            # A text judged again (a function at each call, a script wherever it is sourced) is read
            # once (claude-config#5387): what this gives depends on the text alone.
            memo = self.__dict__.setdefault("forms_memo", {})  # {a command's text: form_bodies of it}
            if text not in memo:
                memo[text] = self.form_bodies_read(text)
            got = memo[text]
            return None if got is None else (got[0], list(got[1]))

        def form_bodies_read(self, text):
            """form_bodies of a text that may hold a form, read afresh."""
            spaced = self.sw.join_continuations(text)
            toks, places = self.form_tokens(spaced)
            if any(kind == "word" and unglued(raw) != raw for kind, raw in toks):
                # Read with the braces set apart, so that a brace glued to a form's own words
                # (`{for x (1) cmd}`) leaves the form where a command starts.
                parts, at = [], 0
                for (kind, raw), found in zip(toks, places):
                    parts.append(spaced[at:found])
                    parts.append(unglued(raw) if kind == "word" else raw)
                    at = found + len(raw)
                spaced = "".join(parts) + spaced[at:]
                toks, places = self.form_tokens(spaced)
            found = bodies_in(toks, self.sw.RESERVED)
            if not found:
                return None
            closes = {k for k in range(1, len(toks)) if toks[k] == ("word", "}")
                      and (toks[k - 1][0] == "word" or toks[k - 1] == CLOSE)
                      and "\n" not in spaced[places[k - 1]:places[k]]}
            if closes:
                # zsh ends a group's last command at the } itself. Written with the ; every shell
                # asks for, the } is no longer read as a word handed to that command.
                parts, at = [], 0
                for k, place in enumerate(places):
                    parts.append(spaced[at:place])
                    if k in closes:
                        parts.append("; ")
                    at = place
                spaced = "".join(parts) + spaced[at:]
                toks, places = self.form_tokens(spaced)
                found = bodies_in(toks, self.sw.RESERVED)
            return spaced, [places[k] for k in found]

        def header_before(self, text, whole):
            """`function NAME ` where text stands right behind it in whole and opens on more
            words and a group, else "". The reader passes that header over as the header of one
            name, and zsh takes every word up to the group for a name."""
            if "{" not in text or not WORDS_THEN_GROUP.match(text):
                return ""
            at = whole.find(text)
            while at >= 0:
                header = HEADER_BEFORE.search(whole[max(0, at - 200):at])
                if header:
                    return header.group(0)
                at = whole.find(text, at + 1)
            return ""

        def judge_behind_form(self, d, text, depth, whole, fed_by):
            """The reason a command posts through a command zsh runs behind a short form in
            it, or None (THE RULE above). fed_by is the command as the text being read wrote
            it, which is what feeds a command behind its form."""
            if text is self.form_body:
                return None  # found by the reading that is judging it
            found = self.form_bodies(self.header_before(text, whole) + text)
            if not found:
                return None
            spaced, starts = found
            if len(starts) > MAX_BODIES:
                return self.unread_typed(
                    f"{len(starts)} commands stand behind zsh's short forms in one command's text, more than "
                    f"the {MAX_BODIES} the gate reads, so whether the command posts cannot be checked")
            for at in starts:
                inner = self.judge_form_body(d, spaced[at:], depth, whole, fed_by)
                if inner:
                    head = " ".join(spaced[:at].split())
                    if len(head) > HEAD_SHOWN:
                        head = "..." + head[-HEAD_SHOWN:]
                    return f'zsh runs the words behind "{head}" as a command, so they are read as one: {inner}'
            return None

        def judge_form_body(self, d, body, depth, whole, fed_by):
            """The reason the command body posts, or None. Where the reader reads body as one
            command it is judged as any command is, fed what feeds fed_by, without the } of the
            groups it stands in. Anything else is a group, which is read as a command line of
            its own."""
            closed = GROUP_CLOSED.search(body)
            if closed and not body.lstrip().startswith("{"):
                body = body[:closed.start()]
            try:
                whole_command = any(cut.strip() == body.strip() for _, cut in self.parsed(body, d)[0])
            except self.sw.Unreadable:
                return self.unread_typed(f"the command {body[:80]}, which zsh runs behind a short form, cannot be "
                                         "read as commands, so whether it posts cannot be checked")
            if not whole_command:
                if self.shell.get("after_pipe"):
                    return self.unread_typed(
                        f"a pipe feeds the group {body[:80]}, which zsh runs behind a short form, and what "
                        "the pipe carries is not followed into it, so whether it posts cannot be checked")
                return self.inner_line(body, d, depth)
            wrapper, string, why = self.sw.wrapped(self.rest_of(body)[0]) or ("", None, "")
            if string is not None and not why:
                inner = self.inner_line(string, d, depth)
                if inner:
                    return f"{wrapper} runs a string, one of whose commands posts: {inner}"
            was, self.form_body = self.form_body, body
            try:
                return self.judge(d, body, wrapper, why, depth, whole, fed_by)
            finally:
                self.form_body = was

    return ZshShortForms
