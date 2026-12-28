#!/usr/bin/env python3
"""Scan files about to be committed for the names names.py reads from this Mac, for a piece of a
repository's name, for a repository that is no stand in, and for value shaped text:
scan.py [--names-only] <file>... It prints where a name stands, so its output stays on this Mac.
Exit 1 on a name."""
import os, re, sys
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import names
WORK = names.work()
_, _, private, slugs, learned = names.read()
# A repository's name whole, and for a listed one each two words of it that stand together: a name
# made of ordinary words is found by no single word of it.
found_by = [(re.compile(r"(?i)(?<![A-Za-z0-9])" + p + r"(?![A-Za-z0-9])"), slug) for p, slug in names.found_by(slugs, learned).items()]
bad = 0
# A script may spell a shape the sets must not hold (a folder pattern, a long word), so for a script only the names are looked for.
names_only = "--names-only" in sys.argv[1:]
for path in [a for a in sys.argv[1:] if a != "--names-only"]:
    text = open(path, encoding="utf-8").read()
    low = text.lower()
    atoms = set(re.findall(r"[a-z0-9]+", low))
    for n in private:
        hit = n in atoms or (len(n) >= 5 and n in low)
        if hit:
            bad += 1
            i = low.find(n)
            print(f"{path}: private name {n!r}: ...{text[max(0, i - 40):i + 40]!r}")
    for pattern, slug in found_by:
        m = pattern.search(text)
        if m:
            bad += 1
            print(f"{path}: a piece of the repository name {slug!r}: ...{text[max(0, m.start() - 40):m.end() + 40]!r}")
    if names_only:
        continue
    # Where a command names a repository, only a stand in or the public repository may stand.
    plain = []
    for m, owner, name in names.spots(text):
        if not re.fullmatch(r"org\d+", owner) or (name and not re.fullmatch(r"repo\d+", names.core(name)[0]) and names.core(name)[0].lower() not in names.PUBLIC):
            plain.append(m.group(0))
    for m in names.AFTER_OWNER.finditer(text):
        if not re.fullmatch(r"repo\d+", names.core(m.group(2))[0]) and names.core(m.group(2))[0].lower() not in names.PUBLIC:
            plain.append(m.group(0))
    if plain:
        bad += 1
        print(f"{path}: repository that is no stand in: {len(set(plain))} distinct, such as {sorted(set(plain))[:6]}")
    for what, pat in (("secret shaped", r"(?i)(?:secret|token|api[_-]?key|password|private[_-]?key|passwd)[A-Za-z0-9_-]*[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9_+/-]{24,}"), ("email", r"[\w.+-]+@(?!example\.com)[\w-]+\.[\w.-]+"), ("long value", r"[A-Za-z0-9_\-]{28,}"), ("long number", r"(?<![\w.])\d{7,}(?![\w])"), ("Apps path", r"/Apps/"), ("non ascii", r"[^\x00-\x7f]"), ("host", r"https?://[^\s\"'\\]+")):
        found = sorted(set(re.findall(pat, text)))
        if found:
            print(f"{path}: {what}: {len(found)} distinct, such as {found[:6]}")
            if what in ("secret shaped", "email", "Apps path", "non ascii"):
                bad += 1
print("private names found" if bad else "no private name found", bad)
sys.exit(1 if bad else 0)
