"""Finds keys written in memory notes that gitleaks passes, because no word it looks for sits
beside them ("Hardcoded: `...`", "Shared token generated this session: `...`").

A value is a candidate when it is a run of letters, digits, hyphens and underscores that looks
random: 32 or more lowercase hex characters, or 24 or more holding an uppercase letter, a lowercase
letter and a digit. A value that splits at its underscores into four or more parts of at most 12
characters, two or more of them plain words of 3 or more letters, is a variable's name and is not
a candidate. A candidate is a key when the label nearest before it, in its own sentence, is a
secret word (token, key, password, hardcoded, ...). It passes when that label names an identifier,
a hash or a version, when its sentence calls it public or publishable, and when nothing labels it.
Notes quote many account, zone, folder and run ids with no label at all, and none of those measured
on 2026-12-08 was a key, so an unlabeled value passing is the choice that keeps ids from being held.

A value the note names as a secret is a key too, at any length from 6 characters: a link part
(?key=, &token=), a NAME=value line, a field with a quoted value, a YAML line that is only
name: value, or an Authorization header. It passes when it is a placeholder, a dotted reference or
a link, text with spaces, plain words or a camelCase name, or under a name that calls it public. A
bare name: value line ending in a comma is code, not YAML, and is not read.

Every other place a held value of 6 or more characters is written, in any note of the tree, bare or
inside a longer run of characters, is a key too, labeled a copy of the original. A value of digits
alone is a copy only as a whole number.

    memory_secrets.py scan <tree>          paths (inside tree) of the notes holding a key; exit 1
    memory_secrets.py report <tree>        path:line: label for each key found; exit 1
    memory_secrets.py strip <tree> <date>  replace each key with <secret removed date>, in place

With --projects, tree is the Claude projects folder and only <tree>/<key>/memory is read. With
--gitleaks, the findings of a gitleaks scan of a copy of the same notes are added to this module's
own, so a sweep takes out what the backup's pass holds back for either.

With --removed <file>, strip adds a salted SHA-256 digest of each value it removes to that file,
one per line, and every mode holds a run of characters in a note whose digest is in it, labeled a
copy of a removed key. The salt is 16 random bytes in <file>.salt, made by the first strip that
has a value to remember. Neither file ever holds a value. A note is cut at white space, quotes,
brackets, commas, semicolons and equals signs, and each piece of 6 or more characters is checked
as it stands and without the punctuation at its ends, so a removed value written inside a longer
piece, or one that holds a character the note is cut at, is not seen. A removed value is
remembered without the punctuation at its own ends only when what is left would itself be held
as a value, so a plain word left that way stays free to use. No fingerprint file means
nothing is remembered.

Exit 0 means every note was read and none holds a key; 2 means a note, the tree or the fingerprint
file could not be read, so nothing is known. No mode prints a value.
"""
import hashlib
import json
import os
import re
import sys
import tempfile

# A value running on into a path, a file name or a longer encoded string is part of something else;
# a full stop that ends a sentence does not continue it.
RUN = re.compile(r"(?<![A-Za-z0-9_\-./+])([A-Za-z0-9_\-]{24,})(?![A-Za-z0-9_\-/+]|\.[A-Za-z0-9])")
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
    # A variable's name splits into several short parts at its underscores, two or more of them
    # plain words. A key with a prefix (sk_live_...) keeps one long random part, and a key cut
    # into short parts mixes digits into most of them.
    parts = value.split("_")
    words = sum(1 for p in parts if len(p) >= 3 and p.isalpha())
    if len(parts) >= 4 and max(len(p) for p in parts) <= 12 and words >= 2:
        return False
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


SECRET_NAME = r"(?:api[_-]?key|apikey|access[_-]?token|auth[_-]?token|client[_-]?secret|secret|token|password|passwd|pwd|pass|key|auth|sig|signature|credential)"
# Each pattern takes a whole name, anchored at its start, and the name is checked for a secret word
# afterwards: a name pattern holding the word between two runs backtracks over every split of a
# long run full of those words. A quoted value (JSON) is read anywhere; a bare one only as a whole
# YAML line, since a bare value inside a line is code or prose (hasSecret: !!x, **KEY:** the
# reason), and a line ending in a comma is a member of an object in code.
SETTING_NAME = re.compile(r"KEY|TOKEN|SECRET|PASSWORD|PASSWD|PWD|PASS|CREDENTIAL")
# PASS is read only as a word of its own (db_pass, dbPass), since bypass and passage hold it.
FIELD_NAME = re.compile(
    r"(?i:key|token|secret|passw(?:or)?d|pwd|credential)"
    r"|(?:^|_)(?i:pass)(?=$|_|[A-Z])|(?<=[a-z])Pass(?![a-z])"
)
NAMED = (
    ("link", re.compile(r"[?&](" + SECRET_NAME + r")=([^&\s`'\")\]>#]+)", re.I), None),
    ("setting", re.compile(r"(?<![A-Za-z0-9_])([A-Z0-9_]+)\s*=\s*['\"]?([^\s'\"`,;]+)"), SETTING_NAME),
    ("field", re.compile(r"(?<![A-Za-z0-9_])[\"']?([A-Za-z0-9_]+)[\"']?\s*:\s*[\"']([^\"'\n]+)[\"']"), FIELD_NAME),
    ("yaml", re.compile(r"^\s*(?:-\s+)?([A-Za-z0-9_]+)\s*:\s*([^\s\"'`#,]+)\s*$"), FIELD_NAME),
    ("header", re.compile(r"(Authorization)\s*:\s*(?:Bearer|Basic|Token)\s+([^\s`'\"]+)", re.I), None),
)
NAMED_MIN = 6
# What a note names as a secret but is not a value: a placeholder, a reference to where the value
# lives, prose, or plain words such as a made up local test value.
# A placeholder: a shell or template reference ($VAR, ${...}, $(...), {{...}}, %VAR%), text cut off
# at either end (sk_live_...), a pattern ending in .* or :*, only stars, or x's. A value that only
# starts with $ or holds a * or ... among other characters ($ecret1, Ab3*x, Ab3...x) is a password.
PLACEHOLDER = re.compile(
    r"^\$\{|^\$\(|^\$[A-Za-z_][A-Za-z_.]*$|^\{\{|^%[A-Za-z_]+%?$|^(?:\.\.\.|\u2026)|(?:\.\.\.|\u2026)$"
    r"|^\**$|[.:]\*$|^x+$",
    re.I,
)
# A name in brackets (<your-key>, [token], <secret removed ...>), cut off at the end or not: its
# text is plain words or has spaces. <Ab3xQ9 is a password.
BRACKETED = re.compile(r"<([^<>]*)>?|\[([^\[\]]*)\]?")
# A reference to where a value lives: a link, or dotted names that are each plain words
# (process.env.TOKEN). A JWT is dotted too, but its parts are random.
REFERENCE = re.compile(r"://")
# Words joined by hyphens or underscores, a camelCase name, or an all capitals name. Each part
# after the first opens with a separator or a capital, so a run splits only one way.
WORDS = re.compile(r"[A-Za-z][a-z]*(?:[-_][A-Za-z][a-z]*|[A-Z][a-z]+)*|[A-Z]+(?:_[A-Z]+)*")
# An all capitals placeholder (KEY-IN-1PASSWORD): two or more parts of letters, each with at most
# one digit before them, so a part of digits or with a digit inside it is not a word.
CAPS_WORDS = re.compile(r"[0-9]?[A-Z]{2,}(?:[-_][0-9]?[A-Z]{2,})+")
LICENSE_PART = 4
# PUBLIC, PUBLISHABLE or ANON as a word of the name (NEXT_PUBLIC_, anon_key, supabaseAnonKey), never
# inside another word (CANONICAL, REPUBLIC, PUBLICATION).
PUBLIC_NAME = re.compile(
    r"(?:^|[_-])(?i:publishable|public|anon)(?=$|[_-]|(?<=[a-z])[A-Z])"
    r"|(?<=[a-z])(?:Publishable|Public|Anon)(?=$|[_-]|[A-Z])"
)


def plain_words(text):
    """Whether text is plain words or a name rather than a value. An all capitals run whose parts
    all have one length of LICENSE_PART or more (XXXXX-XXXXX-XXXXX) has a license key's shape,
    which words joined into a placeholder do not, so it is a value."""
    if WORDS.fullmatch(text):
        return True
    if not CAPS_WORDS.fullmatch(text):
        return False
    lengths = {len(part) for part in re.split(r"[-_]", text)}
    return len(lengths) > 1 or min(lengths) < LICENSE_PART


def bracketed(value):
    """Whether a value is a name in brackets rather than a password that starts with one."""
    m = BRACKETED.fullmatch(value)
    if m is None:
        return False
    inner = m.group(1) if m.group(1) is not None else m.group(2)
    # A word may end in digits (<base64>, <token2>); digits inside a word (<Ab3xQ9) are not a name.
    return bool(re.search(r"\s", inner) or plain_words(re.sub(r"(?<=[A-Za-z])\d+(?=$|[-_])", "", inner)))


def named_value(name, value, raw=None):
    """Whether a value a note names as a secret is one: long enough, and not a placeholder, a
    reference, prose, plain words, or under a name that calls it public. raw is the value before
    trailing punctuation was taken off, which still shows text cut off with ..."""
    return not (
        len(value) < NAMED_MIN
        or PLACEHOLDER.search(value)
        or PLACEHOLDER.search(raw or value)
        or bracketed(value)
        or REFERENCE.search(value)
        or ("." in value and all(plain_words(p) for p in value.split(".")))
        or re.search(r"\s", value)
        or plain_words(value)
        or PUBLIC_NAME.search(name)
    )


def named_in_line(line):
    """Each value the line names as a secret, as (start, end, label), at any length from NAMED_MIN."""
    found = []
    for kind, pattern, secret_name in NAMED:
        for m in pattern.finditer(line):
            name = m.group(1)
            if secret_name is not None and not secret_name.search(name):
                continue
            value = m.group(2).rstrip(".,;:)")
            if named_value(name, value, m.group(2)):
                found.append((m.start(2), m.start(2) + len(value), f"{kind} {name}"))
    return found


def keys_in_line(line):
    """Each key in one line, as (start, end, label), no two overlapping."""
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
    for start, end, label in named_in_line(line):
        if not any(s < end and start < e for s, e, _ in found):
            found.append((start, end, label))
    return sorted(found)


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
    if not isinstance(items, list) or not all(isinstance(item, dict) for item in items):
        raise Unreadable(f"the gitleaks report {report} is not a list of findings")
    base = os.path.realpath(root) + os.sep
    found = {}
    for item in items:
        path = os.path.realpath(str(item.get("File", "")))
        if not path.startswith(base) or not isinstance(item.get("StartLine"), int) or not item.get("Secret"):
            raise Unreadable(f"the gitleaks report names a finding it does not place: {item.get('File', '?')}")
        found.setdefault(path[len(base):], []).append(
            (item["StartLine"], item["Secret"], f"gitleaks {item.get('RuleID', '?')}")
        )
    return found


HAND = " (edit by hand)"
COPY = "copy of "
REMOVED = COPY + "a removed key"
# What a note is cut into before each piece is checked against the removed values.
PIECE = re.compile(r"[^\s`'\"<>()\[\]{},;=]{" + str(NAMED_MIN) + r",}")
ALNUM = frozenset("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
SALT_BYTES = 16


def core(text):
    """Where text starts and ends once the characters at its ends that are not letters or digits
    are left off. Counted by hand, since a pattern anchored at the end rereads a long run from
    every character of it."""
    start, end = 0, len(text)
    while start < end and text[start] not in ALNUM:
        start += 1
    while end > start and text[end - 1] not in ALNUM:
        end -= 1
    return start, end


class Remembered:
    """The values strips have removed, kept as salted SHA-256 digests in a fingerprint file, one
    per line, with the salt in a file beside it. Neither file holds a value. A fingerprint file
    that is not there remembers nothing; one that cannot be read, holds a line that is not a
    digest, or has digests and no salt, raises Unreadable, since reading it as empty would pass
    every value it was written to hold."""

    def __init__(self, path):
        self.path = path
        self.salt_path = path + ".salt"
        self.digests = set()
        self.base = None
        self.passed = set()
        self.clear = (f"to forget every removed key and start again, delete {self.path} and"
                      f" {self.salt_path}")
        try:
            with open(path, "rb") as f:
                data = f.read()
        except FileNotFoundError:
            data = b""
        except OSError as e:
            raise Unreadable(f"could not read the removed keys in {path}, so no note was checked against them:"
                             f" {e.strerror}")
        self.ends_whole = data == b"" or data.endswith(b"\n")
        for number, line in enumerate(data.split(b"\n"), 1):
            if not line:
                continue
            if not re.fullmatch(rb"[0-9a-f]{64}", line):
                raise Unreadable(f"line {number} of the removed keys in {path} is not a SHA-256 digest, so no"
                                 f" note was checked against them; {self.clear}")
            self.digests.add(bytes.fromhex(line.decode("ascii")))
        if self.digests:
            salt = self.read_salt()
            if salt is None:
                raise Unreadable(f"{path} holds removed keys but its salt {self.salt_path} is missing, so"
                                 f" no note can be checked against them; {self.clear}")
            self.base = hashlib.sha256(salt)

    def read_salt(self):
        try:
            with open(self.salt_path, "rb") as f:
                salt = f.read()
        except FileNotFoundError:
            return None
        except OSError as e:
            raise Unreadable(f"could not read the salt {self.salt_path}: {e.strerror}")
        if len(salt) != SALT_BYTES:
            raise Unreadable(f"the salt {self.salt_path} is not {SALT_BYTES} bytes, so the removed keys cannot"
                             f" be checked; {self.clear}")
        return salt

    def make_salt(self):
        """A new salt, written whole before it takes its name, and never over one already there."""
        salt = os.urandom(SALT_BYTES)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(self.salt_path) or ".", prefix=".salt-")
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(salt)
                f.flush()
                os.fsync(f.fileno())
            os.chmod(tmp, 0o600)
            try:
                os.link(tmp, self.salt_path)
            except FileExistsError:
                salt = self.read_salt()
        finally:
            os.unlink(tmp)
        return salt

    def digest(self, text):
        h = self.base.copy()
        h.update(text.encode("utf-8", "surrogateescape"))
        return h.digest()

    def spans(self, line):
        """Each stretch of a line that is a removed value, as (start, end): a piece of the line as
        it stands, or without the punctuation at its ends."""
        found = []
        if not self.digests:
            return found
        for m in PIECE.finditer(line):
            piece = m.group(0)
            if piece in self.passed:
                continue
            if self.digest(piece) in self.digests:
                found.append((m.start(), m.end()))
                continue
            start, end = core(piece)
            if (end - start < len(piece) and end - start >= NAMED_MIN
                    and self.digest(piece[start:end]) in self.digests):
                found.append((m.start() + start, m.start() + end))
                continue
            # Notes repeat their words, and a word that passed once passes again.
            if len(piece) <= 64:
                if len(self.passed) >= 200000:
                    self.passed.clear()
                self.passed.add(piece)
        return found

    def add(self, values):
        """Remembers each value of NAMED_MIN or more characters as it stands, and without the
        punctuation at its ends too, so a full stop after it in a later note does not hide it.
        That shorter form is remembered only when it would itself be held as a value: what is
        left of password! is a word every later note may use."""
        forms = set()
        for value in values:
            if len(value) < NAMED_MIN:
                continue
            forms.add(value)
            start, end = core(value)
            if named_value("", value[start:end]):
                forms.add(value[start:end])
        if not forms:
            return
        try:
            if self.base is None:
                self.base = hashlib.sha256(self.read_salt() or self.make_salt())
            new = sorted({self.digest(f) for f in forms} - self.digests)
            if not new:
                return
            fd = os.open(self.path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
            with os.fdopen(fd, "wb") as f:
                os.fchmod(f.fileno(), 0o600)
                f.write((b"" if self.ends_whole else b"\n") + b"".join(d.hex().encode("ascii") + b"\n" for d in new))
                f.flush()
                os.fsync(f.fileno())
        except OSError as e:
            raise Unreadable(f"could not remember the removed keys in {self.path}, so no note was changed:"
                             f" {e.strerror}")
        self.ends_whole = True
        self.digests.update(new)


def merged(spans):
    """One line's findings, given as [start, end, label] in the order they were found, with the
    stretches lying across each other made one under the label found first, or replacing one
    would leave part of the other. Sorted once, so a line of many findings is read in one pass."""
    out = []
    for start, end, order in sorted((s[0], s[1], i) for i, s in enumerate(spans)):
        if out and start < out[-1][1]:
            last = out[-1]
            last[1] = max(last[1], end)
            last[2] = min(last[2], order)
        else:
            out.append([start, end, order])
    return [[start, end, spans[order][2]] for start, end, order in out]


def copies_in_line(line, value):
    """Where a held value stands in a line, as (start, end), each place it starts counted. A value
    of digits alone is a copy only as a whole number: inside a longer one it is part of a date
    or a count."""
    digits = value.isascii() and value.isdigit()
    at = line.find(value)
    while at != -1:
        end = at + len(value)
        if not (digits and (line[at - 1:at].isdigit() or line[end:end + 1].isdigit())):
            yield at, end
        at = line.find(value, at + 1)


def keys_in_note(text, rel, flagged, remembered=None):
    """Each key in the note as {line number: [[start, end, label]]}, in the order found and not
    yet merged, each gitleaks finding that cannot be placed on its line as (line number, label),
    and each value held as (value, label). A key spread over several lines or a value gitleaks
    decoded is not on the line it names, so it is left for a hand edit."""
    keys = {}
    unplaced = []
    held = []
    lines = text.split("\n")
    for number, line in enumerate(lines, 1):
        spans = [[start, end, label] for start, end, label in keys_in_line(line)]
        held.extend((line[start:end], label) for start, end, label in spans)
        for at, value, label in flagged.get(rel, []):
            if at != number:
                continue
            starts = [m.start() for m in re.finditer(re.escape(value), line)]
            if not starts:
                unplaced.append((number, label + HAND))
                continue
            held.append((value, label))
            spans.extend([start, start + len(value), label] for start in starts)
        if remembered is not None:
            for start, end in remembered.spans(line):
                held.append((line[start:end], REMOVED))
                spans.append([start, end, REMOVED])
        if spans:
            keys[number] = spans
    for at, _, label in flagged.get(rel, []):
        if not 1 <= at <= len(lines):
            unplaced.append((at, label + HAND))
    return keys, unplaced, held


def keys_in_tree(tree, projects=False, flagged=None, remembered=None):
    """Each note of the tree holding a key or a gitleaks finding left for a hand edit, as
    [path, relative path, text, {line number: [[start, end, label]]}, unplaced], and the values
    held, as {value: the label it was first held under}. Every note is read before any copy is
    looked for, since a value one note names can stand bare in a note read before it."""
    flagged = flagged or {}
    read_notes = []
    values = {}
    for path in notes(tree, projects):
        rel = os.path.relpath(path, tree)
        text = read(path)
        keys, unplaced, held = keys_in_note(text, rel, flagged, remembered)
        for value, label in held:
            values.setdefault(value, label)
        read_notes.append([path, rel, text, keys, unplaced])
    missing = sorted(set(flagged) - {note[1] for note in read_notes})
    if missing:
        raise Unreadable(f"gitleaks flagged a note the key check did not read: {missing[0]}")
    # A value under NAMED_MIN characters stands inside ordinary words, and the length also keeps
    # an empty value, which every position of every line would match, from being searched for.
    values = {value: label for value, label in values.items() if len(value) >= NAMED_MIN}
    for note in read_notes:
        text, keys = note[2], note[3]
        present = [value for value in values if value in text]
        for number, line in enumerate(text.split("\n") if present else [], 1):
            for value in present:
                label = values[value] if values[value].startswith(COPY) else COPY + values[value]
                copies = [[start, end, label] for start, end in copies_in_line(line, value)]
                if copies:
                    keys.setdefault(number, []).extend(copies)
        note[3] = {number: merged(spans) for number, spans in keys.items()}
    return [note for note in read_notes if note[3] or note[4]], values


def findings(tree, projects=False, flagged=None, remembered=None):
    """Each key in the tree, as (relative path, line number, label). A gitleaks finding that cannot
    be placed is one too, its label saying it is left for a hand edit."""
    found = []
    for _, rel, _, keys, unplaced in keys_in_tree(tree, projects, flagged, remembered)[0]:
        for number in sorted(keys):
            found.extend((rel, number, label) for _, _, label in sorted(keys[number]))
        found.extend((rel, number, label) for number, label in unplaced)
    return found


def strip(tree, date, projects=False, flagged=None, rotate=None, remembered=None):
    """Replaces every key it can place with a dated placeholder, and returns (removed, left), each a
    list of (relative path, line number, label). Every note is read and every edit worked out before
    any note is written, so a note that cannot be read leaves all of them as they were; the removed
    values are remembered and the rotate record gets every removal before the first note is written,
    so a strip that stops partway still lists and still holds each key it took out."""
    edits = []
    removed = []
    left = []
    held_notes, values = keys_in_tree(tree, projects, flagged, remembered)
    for path, rel, text, keys, unplaced in held_notes:
        left.extend((rel, number, label) for number, label in unplaced)
        if not keys:
            continue
        lines = text.split("\n")
        for number in sorted(keys):
            line = lines[number - 1]
            kept, at = [], 0
            for start, end, label in sorted(keys[number]):
                kept += [line[at:start], f"<secret removed {date}>"]
                at = end
                removed.append((rel, number, label))
            lines[number - 1] = "".join(kept) + line[at:]
        edits.append((path, "\n".join(lines)))
    if remembered is not None and removed:
        remembered.add(values)
    if rotate is not None and removed:
        try:
            with open(rotate, "a") as f:
                f.writelines(f"{rel}:{number}: {label}\n" for rel, number, label in sorted(set(removed)))
                f.flush()
                os.fsync(f.fileno())
        except OSError as e:
            raise Unreadable(f"could not write the rotate record {rotate}, so no note was changed: {e.strerror}")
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
    return sorted(removed), sorted(left)


def main(argv):
    args, projects, report, root, rotate, fingerprints = [], False, None, None, None, None
    rest = argv[1:]
    while rest:
        a = rest.pop(0)
        if a == "--projects":
            projects = True
        elif a in ("--gitleaks", "--gitleaks-root", "--rotate", "--removed") and rest:
            value = rest.pop(0)
            if a == "--gitleaks":
                report = value
            elif a == "--gitleaks-root":
                root = value
            elif a == "--rotate":
                rotate = value
            else:
                fingerprints = value
        else:
            args.append(a)
    if (len(args) < 2 or args[0] not in ("scan", "report", "strip") or (args[0] == "strip") != (len(args) == 3)
            or (report is None) != (root is None) or fingerprints == ""):
        print("usage: memory_secrets.py scan|report <tree>, or strip <tree> <date> [--rotate <record>];"
              " --projects reads only <tree>/*/memory; --gitleaks <report.json> --gitleaks-root <the copy it"
              " scanned> adds its findings; --removed <file> holds what a strip given it removed",
              file=sys.stderr)
        return 2
    mode, tree = args[0], args[1]
    try:
        flagged = load_gitleaks(report, root)
        remembered = None if fingerprints is None else Remembered(fingerprints)
        if mode == "strip":
            if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", args[2]):
                print("strip: the date must be YYYY-MM-DD", file=sys.stderr)
                return 2
            removed, left = strip(tree, args[2], projects, flagged, rotate, remembered)
            for rel, number, label in removed + left:
                print(f"{rel}:{number}: {label}")
            return 1 if left else 0
        found = findings(tree, projects, flagged, remembered)
    except Unreadable as e:
        print(str(e), file=sys.stderr)
        return 2
    except Exception as e:
        # Exit 1 means a key was found, which an uncaught error would otherwise also exit with.
        print(f"the {mode} stopped on an error, so the result is not known (a strip may have changed some"
              f" notes; the rotate record lists every key it meant to take out): {type(e).__name__}: {e}",
              file=sys.stderr)
        return 2
    if mode == "scan":
        for rel in sorted({f[0] for f in found}):
            print(rel)
    else:
        for rel, number, label in found:
            print(f"{rel}:{number}: {label}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
