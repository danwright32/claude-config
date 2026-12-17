#!/usr/bin/env python3
"""The raw rows a set is built from, and the verdict each one's original got: read by settle.py,
build_fixture.py and compare.py, so the three judge the same rows by the same rule.

Every refused command of the secret, memory and collision guards, and a seeded sample of the area
check's holds. keep-ids.txt, where the work folder has one, lists the only rows the replay was handed.
"""
import json, os, random, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import names
import label as L

AREA_SAMPLE = 100
SEED = 5329
GUARDS = ("secret", "memory", "collision", "area")


def raw(work):
    return [json.loads(l) for l in open(os.path.join(work, "raw.jsonl"))]


def chosen(work, rows):
    """(id, row) for each row a set is built from, in the order the transcripts gave them."""
    listed = os.path.join(work, "keep-ids.txt")
    keep = {l.strip() for l in open(listed)} if os.path.isfile(listed) else {f"r{i}" for i in range(len(rows))}
    area = sorted(f"r{i}" for i, r in enumerate(rows) if r["guard"] == "area" and f"r{i}" in keep)
    sample = set(random.Random(SEED).sample(area, AREA_SAMPLE))
    return [(f"r{i}", r) for i, r in enumerate(rows) if f"r{i}" in keep and (r["guard"] != "area" or f"r{i}" in sample)]


def verdict(guard, v):
    """What one guard made of one command, from a line of the replay: that it passed, that the
    guard's code threw, or the kind of thing the guard said in refusing it."""
    if v.get("pass"):
        return "pass"
    if "threw" in v:
        return "threw"
    return L.said(guard, v.get("why", ""))


def replayed(work, *files):
    """Each line of the replay's output files, by id."""
    out = {}
    for name in files:
        for l in open(os.path.join(work, name)):
            r = json.loads(l)
            out[r["id"]] = r
    return out
