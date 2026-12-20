#!/usr/bin/env python3
"""Count what a set file still holds in words: count_kept.py <set file>...

For the commands of each file: the words of three letters or more left inside a long quoted run,
heredoc body or comment (a stand in is not a word), and the paths that hold a word the guards do
not look for. It reads the stripped files only, so its figures can be given in a pull request.
"""
import json, os, re, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sanitize as S

WORD = re.compile(r"(?<![A-Za-z0-9])[A-Za-z]{3,}(?![A-Za-z0-9])")
for path in sys.argv[1:]:
    prose = prose_all = rows_prose = 0
    paths, plain, distinct = 0, 0, set()
    rows = [json.loads(l) for l in open(path, encoding="utf-8") if l.strip()]
    for e in rows:
        text = e["command"]
        here = 0
        for a, b in S.runs(text):
            run = text[a:b]
            prose_all += len(re.findall(r"[A-Za-z0-9]*[A-Za-z][A-Za-z0-9]{2,}", run))
            # A path inside a run is counted with the paths.
            here += len(WORD.findall(S.PIECE.sub(lambda m: "" if m.group("path") or m.group("var") or m.group("kept") else m.group(0), run)))
        prose += here
        rows_prose += bool(here)
        for m in S.PIECE.finditer(text + " " + e.get("cwd", "")):
            if not m.group("path"):
                continue
            paths += 1
            left = [w for w in WORD.findall(m.group("path")) if w.lower() not in S.STRUCT and not S.STRUCT_RE.match(w)]
            if left:
                plain += 1
                distinct.add(m.group("path"))
    print(f"{os.path.basename(path)}: {len(rows)} commands")
    print(f"  words left inside long runs: {prose} of {prose_all} word places, in {rows_prose} commands")
    print(f"  paths that hold a word the guards do not look for: {plain} of {paths} ({len(distinct)} distinct)")
