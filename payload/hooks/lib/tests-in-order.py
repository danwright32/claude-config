#!/usr/bin/env python3
import os
import re
import sys

SECTION = re.compile(rb"^(?=diff --git )", re.M)
ONE_WORD = re.compile(rb"[A-Z]?[a-z0-9]+|[A-Z0-9]+")
TEST_FILE = re.compile(rb"^\+\+\+ b/(?:.*/)?([^/\t\n]+)", re.M)
DEFINES = re.compile(
    rb"""
    ^\s*(?:(?:export|default|public|private|internal|fileprivate|static|final|override|mutating|nonisolated|async|@\w+)\s+)*
    (?:
      (?:def|func|function|fn)\b\s*\*?\s*(?P<keyword>[A-Za-z_$][\w$-]*)
      | (?P<shell>[A-Za-z_][\w-]*)\s*\(\)\s*[{(]
      | (?:const|let|var)\s+(?P<value>[A-Za-z_$][\w$]*)\s*(?::[^=]+)?=\s*
        (?:async\s*)?(?:function\b|\([^)]*\)\s*(?::[^=]+)?=>|\w+\s*=>)
    )
    """,
    re.X,
)


def defined_in(line):
    found = DEFINES.match(line)
    return found and found.group(found.lastgroup)


def changed_functions(code):
    names, inside, in_hunk = set(), None, False
    for line in code.split(b"\n"):
        if line.startswith(b"diff --git "):
            inside, in_hunk = None, False
        elif line.startswith(b"@@"):
            inside, in_hunk = defined_in(line.split(b"@@", 2)[-1]), True
        elif in_hunk:
            inside = defined_in(line[1:]) or inside
            if inside and line[:1] in (b"+", b"-"):
                names.add(inside)
    return names


def names_of(files, code):
    whole = {os.path.basename(f) for f in files}
    stems = {f.rsplit(b".", 1)[0] or f for f in whole}
    telling = {n for n in stems | changed_functions(code) if not ONE_WORD.fullmatch(n)}
    return whole | telling, stems


def subject_of(section):
    found = TEST_FILE.search(section)
    stem = found.group(1).rsplit(b".", 1)[0] if found else b""
    stem = re.sub(rb"^tests?[-_.]", b"", stem)
    return re.sub(rb"(?:[-_.](?:tests?|spec|cases)|Tests?)$", b"", stem)


def holds_word(text, word):
    def is_word(at):
        return at >= 0 and (text[at:at + 1].isalnum() or text[at:at + 1] == b"_")

    at = text.find(word)
    while at >= 0:
        if not is_word(at - 1) and not is_word(at + len(word)):
            return True
        at = text.find(word, at + 1)
    return False


def read(folder, name):
    with open(os.path.join(folder, name), "rb") as f:
        return f.read()


def main():
    folder, own_heading, earlier_heading = sys.argv[1], os.fsencode(sys.argv[2]), os.fsencode(sys.argv[3])
    names, stems = names_of(read(folder, "files").splitlines(), read(folder, "code"))
    runs = {}
    for carrier in ("own", "earlier"):
        for section in filter(None, SECTION.split(read(folder, carrier))):
            near = subject_of(section) in stems or any(holds_word(section, n) for n in names)
            runs.setdefault((not near, carrier), []).append(section if section.endswith(b"\n") else section + b"\n")
    under = "own"
    for key in sorted(runs, key=lambda k: (k[0], k[1] != "own")):
        if key[1] != under:
            under = key[1]
            sys.stdout.buffer.write((own_heading if under == "own" else earlier_heading) + b"\n")
        sys.stdout.buffer.write(b"".join(runs[key]))


if __name__ == "__main__":
    main()
