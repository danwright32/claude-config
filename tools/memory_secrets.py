"""Finds keys written in memory notes that gitleaks passes, because no word it looks for sits
beside them ("Hardcoded: `...`", "Shared token generated this session: `...`").

A value is a candidate when it is a run of letters, digits, hyphens and underscores that looks
random: 32 or more lowercase hex characters, or 24 or more holding an uppercase letter, a lowercase
letter and a digit. A candidate is a key when the label nearest before it, in its own sentence, is a
secret word (token, key, password, hardcoded, ...). It passes when that label names an identifier,
a hash or a version, when its sentence calls it public or publishable, and when nothing labels it.
Notes quote many account, zone, folder and run ids with no label at all, and none of those measured
on 2026-12-08 was a key, so an unlabeled value passing is the choice that keeps ids from being held.

    memory_secrets.py scan <tree>          paths (inside tree) of the notes holding a key; exit 1
    memory_secrets.py report <tree>        path:line: label for each key found; exit 1
    memory_secrets.py strip <tree> <date>  replace each key with <secret removed date>, in place

With --projects, tree is the Claude projects folder and only <tree>/<key>/memory is read. With
--gitleaks, the findings of a gitleaks scan of a copy of the same notes are added to this module's
own, so a sweep takes out what the backup's pass holds back for either.

Exit 0 means every note was read and none holds a key; 2 means a note or the tree could not be
read, so nothing is known. No mode prints a value.
"""
import json
import os
import re
import sys
import tempfile

RUN = re.compile(r"(?<![A-Za-z0-9_\-./+])([A-Za-z0-9_\-]{24,})(?![A-Za-z0-9_\-./+])")
HEX = re.compile(r"[0-9a-f]{32,}")
WINDOW = 60

SECRET = re.compile(
    r"x-api-key|api[-_ ]?key|apikey|token|secret|passw(?:or)?d|\bpwd\b|bearer|credential"
    r"|hardcoded|\bkeys?\b|\bpass\b|(?<![\w-])auth(?![\w-])",
    re.I,
)
IDENT = re.compile(
    r"\bids?\b|[_-]id\b|account|\bacct\b|zone|folder|spreadsheet|\bsheet\b|\bdrive\b|trace"
    r"|\brun\b|\bmd5\b|\bsha\d*\b|\bsid\b|namespace|hyperdrive|\btag\b|profile|project"
    r"|workspace|version|commit|\bhash\b|uuid",
    re.I,
)
PUBLIC = re.compile(r"publishable|\banon\b|\bpublic\b", re.I)
SENTENCE_END = re.compile(r"[.!?;][)*`\"']*\s")


class Unreadable(Exception):
    pass


def looks_random(value):
    if HEX.fullmatch(value):
        return True
    return (
        len(value) >= 24
        and re.search(r"[A-Z]", value) is not None
        and re.search(r"[a-z]", value) is not None
        and re.search(r"[0-9]", value) is not None
    )


def nearest_label(before):
    """The secret word or identifier word that ends last in the text before a value, as
    ("secret" | "ident", the word), or None when neither appears."""
    best = None
    for kind, pattern in (("secret", SECRET), ("ident", IDENT)):
        for m in pattern.finditer(before):
            if best is None or m.end() > best[2]:
                best = (kind, m.group(0).lower(), m.end())
    return None if best is None else best[:2]


def clause_before(line, start):
    """The text before a value back to the end of the sentence before it, at most WINDOW
    characters: a label in an earlier sentence describes something else."""
    before = line[max(0, start - WINDOW):start]
    return SENTENCE_END.split(before)[-1]


def keys_in_line(line):
    """Each key in one line, as (start, end, label)."""
    found = []
    for m in RUN.finditer(line):
        value = m.group(1)
        if not looks_random(value):
            continue
        clause = clause_before(line, m.start(1))
        if PUBLIC.search(clause):
            continue
        label = nearest_label(clause)
        if label is not None and label[0] == "secret":
            found.append((m.start(1), m.end(1), label[1]))
    return found


def unreadable_folder(error):
    raise Unreadable(f"could not read the folder {error.filename}: {error.strerror}")


def folders(tree, projects):
    """The folders to read: the tree itself, or with projects only each <tree>/<key>/memory, so
    the session transcripts beside the memory folders are never opened."""
    if not os.path.isdir(tree):
        raise Unreadable(f"{tree} is not a folder that can be read")
    if not projects:
        return [tree]
    try:
        keys = sorted(os.listdir(tree))
    except OSError as e:
        raise Unreadable(f"could not read the folder {tree}: {e.strerror}")
    found = []
    for key in keys:
        memory = os.path.join(tree, key, "memory")
        if os.path.isdir(memory) and not os.path.islink(memory):
            found.append(memory)
    return found


def notes(tree, projects=False):
    for top in folders(tree, projects):
        for root, dirs, files in os.walk(top, onerror=unreadable_folder):
            dirs.sort()
            for name in sorted(files):
                path = os.path.join(root, name)
                if os.path.islink(path) or name == ".DS_Store":
                    continue
                yield path


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8", "surrogateescape")
    except OSError as e:
        raise Unreadable(f"could not read {path}: {e.strerror}")


def load_gitleaks(report, root):
    """gitleaks' own findings from a JSON report of a scan of root, a copy of the same notes, as
    {relative path: [(line number, value, label)]}."""
    if report is None:
        return {}
    try:
        with open(report) as f:
            items = json.load(f) or []
    except (OSError, ValueError) as e:
        raise Unreadable(f"could not read the gitleaks report {report}: {e}")
    base = os.path.realpath(root) + os.sep
    found = {}
    for item in items:
        path = os.path.realpath(item.get("File", ""))
        if not path.startswith(base) or not isinstance(item.get("StartLine"), int) or not item.get("Secret"):
            raise Unreadable(f"the gitleaks report names a finding it does not place: {item.get('File', '?')}")
        found.setdefault(path[len(base):], []).append(
            (item["StartLine"], item["Secret"], f"gitleaks {item.get('RuleID', '?')}")
        )
    return found


def keys_in_note(text, rel, flagged):
    """Each key in one note, as (line number, label, start, end): this module's own, then each
    value gitleaks flagged on that line, wherever it is not already inside one of ours."""
    keys = []
    lines = text.split("\n")
    for number, line in enumerate(lines, 1):
        spans = [[start, end, label] for start, end, label in keys_in_line(line)]
        for at, value, label in flagged.get(rel, []):
            if at != number:
                continue
            start = line.find(value)
            if start < 0:
                raise Unreadable(f"gitleaks flagged line {number} of {rel}, but its value is not on that line")
            end = start + len(value)
            # Two findings over one stretch become one, or replacing one would leave part of the other.
            overlap = [s for s in spans if s[0] < end and start < s[1]]
            for s in overlap:
                start, end = min(start, s[0]), max(end, s[1])
                spans.remove(s)
            spans.append([start, end, overlap[0][2] if overlap else label])
        keys.extend((number, label, start, end) for start, end, label in spans)
    for at, _, _ in flagged.get(rel, []):
        if at > len(lines):
            raise Unreadable(f"gitleaks flagged line {at} of {rel}, which has {len(lines)} lines")
    return lines, keys


def findings(tree, projects=False, flagged=None):
    """Each key in the tree, as (relative path, line number, label, start, end)."""
    flagged = flagged or {}
    seen = set()
    for path in notes(tree, projects):
        rel = os.path.relpath(path, tree)
        seen.add(rel)
        _, keys = keys_in_note(read(path), rel, flagged)
        for number, label, start, end in keys:
            yield rel, number, label, start, end
    missing = sorted(set(flagged) - seen)
    if missing:
        raise Unreadable(f"gitleaks flagged a note this scan did not read: {missing[0]}")


def strip(tree, date, projects=False, flagged=None):
    """Replaces every key with a dated placeholder. Every note is read and every edit worked out
    before any note is written, so a note that cannot be read leaves all of them as they were."""
    flagged = flagged or {}
    edits = []
    removed = []
    seen = set()
    for path in notes(tree, projects):
        rel = os.path.relpath(path, tree)
        seen.add(rel)
        lines, keys = keys_in_note(read(path), rel, flagged)
        if not keys:
            continue
        for number, label, start, end in sorted(keys, key=lambda k: (k[0], -k[2])):
            line = lines[number - 1]
            lines[number - 1] = line[:start] + f"<secret removed {date}>" + line[end:]
            removed.append((rel, number, label))
        edits.append((path, "\n".join(lines)))
    missing = sorted(set(flagged) - seen)
    if missing:
        raise Unreadable(f"gitleaks flagged a note this strip did not read: {missing[0]}")
    for path, text in edits:
        mode = os.stat(path).st_mode & 0o7777
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".strip-")
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(text.encode("utf-8", "surrogateescape"))
            os.chmod(tmp, mode)
            os.replace(tmp, path)
        except BaseException:
            if os.path.exists(tmp):
                os.unlink(tmp)
            raise
    return sorted(removed)


def main(argv):
    args, projects, report, root = [], False, None, None
    rest = argv[1:]
    while rest:
        a = rest.pop(0)
        if a == "--projects":
            projects = True
        elif a in ("--gitleaks", "--gitleaks-root") and rest:
            if a == "--gitleaks":
                report = rest.pop(0)
            else:
                root = rest.pop(0)
        else:
            args.append(a)
    if (len(args) < 2 or args[0] not in ("scan", "report", "strip") or (args[0] == "strip") != (len(args) == 3)
            or (report is None) != (root is None)):
        print("usage: memory_secrets.py scan|report <tree>, or strip <tree> <date>; --projects reads only"
              " <tree>/*/memory; --gitleaks <report.json> --gitleaks-root <the copy it scanned> adds its findings",
              file=sys.stderr)
        return 2
    mode, tree = args[0], args[1]
    try:
        flagged = load_gitleaks(report, root)
        if mode == "strip":
            if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", args[2]):
                print("strip: the date must be YYYY-MM-DD", file=sys.stderr)
                return 2
            for rel, number, label in strip(tree, args[2], projects, flagged):
                print(f"{rel}:{number}: {label}")
            return 0
        found = list(findings(tree, projects, flagged))
    except Unreadable as e:
        print(str(e), file=sys.stderr)
        return 2
    if mode == "scan":
        for rel in sorted({f[0] for f in found}):
            print(rel)
    else:
        for rel, number, label, _, _ in found:
            print(f"{rel}:{number}: {label}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
