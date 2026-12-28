#!/usr/bin/env python3
import argparse
import fcntl
import json
import os
import subprocess
import sys


def last_start(path):
    try:
        with open(path, encoding="utf-8") as kept:
            return int(kept.read())
    except (FileNotFoundError, ValueError):
        return None


def record_start(path, now):
    part = f"{path}.{os.getpid()}.part"
    with open(part, "w", encoding="utf-8") as fresh:
        fresh.write(str(now))
    os.replace(part, path)


def read_once(base, now, every, command):
    folder = os.path.dirname(base)
    os.makedirs(folder, exist_ok=True)
    with open(f"{base}.lock", "a", encoding="utf-8") as claim:
        try:
            fcntl.flock(claim, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return {"outcome": "held"}
        last = last_start(f"{base}.started")
        if last is not None and abs(now - last) < every:
            return {"outcome": "not-due", "last": last}
        record_start(f"{base}.started", now)
        run = subprocess.run(
            command, cwd=folder, stdin=subprocess.DEVNULL, capture_output=True, text=True, encoding="utf-8", errors="replace", check=False
        )
        return {"outcome": "ran", "code": run.returncode, "stdout": run.stdout, "stderr": run.stderr}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--now", type=int, required=True)
    parser.add_argument("--every", type=int, required=True)
    parser.add_argument("command", nargs="+")
    asked = parser.parse_args()
    print(json.dumps(read_once(asked.base, asked.now, asked.every, asked.command)))


if __name__ == "__main__":
    sys.exit(main())
