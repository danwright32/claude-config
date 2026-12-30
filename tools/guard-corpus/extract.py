#!/usr/bin/env python3
"""Dump every Bash command a guard refused or held in the last 30 days, raw, to raw.jsonl in the
private work folder (GUARD_CORPUS_WORK). The scan is refusals.py's, plus the folder each call ran in."""
import json, os, sys
from multiprocessing import Pool
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import names
import refusals as c

def scan(path):
    """refusals.scan's calls with the folder each ran in, or None when either read of the
    transcript fails: a call with no folder would be replayed as if it ran in home."""
    hits = c.scan(path)
    if not hits:
        return hits
    ids = {h["id"] for h in hits}
    want = [i.encode() for i in ids if i]
    cwd = {}
    try:
        with open(path, "rb") as f:
            for line in f:
                if b"tool_use" not in line or not any(i in line for i in want):
                    continue
                try:
                    rec = json.loads(line)
                except Exception:
                    continue
                if not c.is_conversation_record(rec) or rec.get("type") != "assistant":
                    continue
                for b in (rec.get("message") or {}).get("content") or []:
                    if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("id") in ids:
                        cwd[b["id"]] = rec.get("cwd")
    except OSError:
        return None
    for h in hits:
        h["cwd"] = cwd.get(h["id"])
        h["path"] = path
    return hits

if __name__ == "__main__":
    paths, unlisted = c.files()
    seen, unread = {}, 0
    with Pool(8) as pool:
        for found in pool.imap_unordered(scan, paths, chunksize=64):
            if found is None:
                unread += 1
                continue
            for h in found:
                seen.setdefault(h["id"], h)
    out = os.path.join(names.work(), "raw.jsonl")
    n = 0
    with open(out, "w") as f:
        for h in sorted(seen.values(), key=lambda h: h["ts"]):
            if h.get("tool") == "Bash" and h.get("command"):
                f.write(json.dumps(h) + "\n"); n += 1
    by = {}
    for h in seen.values():
        if h.get("tool") == "Bash" and h.get("command"):
            by[h["guard"]] = by.get(h["guard"], 0) + 1
    print(f"transcripts read {len(paths) - unread}; could not be read, so left out of every count here {unread}; folders of records that could not be listed, so left out too {unlisted}; refused or held calls {len(seen)}; Bash commands written {n}; by guard {by}; cutoff {c.CUTOFF}Z")
