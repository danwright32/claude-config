#!/usr/bin/env python3
import datetime
import json
import os
import sys
import time
from zoneinfo import ZoneInfo

WINDOWS = ("five_hour", "seven_day")
FULL = 100
TAIL_BYTES = 1 << 20
IDS_KEPT = 20
UNREADABLE = "Usage credits unknown: this session's transcript could not be read"


def window_id(window, reset):
    return "%s:%s" % (window, "none" if reset is None else round(reset / 60))


def judge(state, now, account, limits, answers):
    old = state or {}
    held = dict(old.get("held") or {})
    owners = {k: v for k, v in (old.get("owners") or {}).items() if v["until"] is None or v["until"] > now}
    known_account = old.get("account") or ""
    switched = bool(account and known_account and account != known_account)
    current = account or known_account
    if switched:
        for window, h in held.items():
            if h["moved_early"]:
                held[window] = {**h, "moved_early": False}
            else:
                owners.setdefault(h["id"], {"account": known_account, "until": h["reset"]})

    def is_another_accounts(this):
        return this in owners and owners[this]["account"] != current

    full = []
    for window in WINDOWS:
        if window not in limits:
            held.pop(window, None)
            continue
        used, reset = limits[window]
        this = window_id(window, reset)
        before = held.get(window)
        if before is None or before["id"] != this:
            moved_early = (before is not None and before["reset"] is not None and now < before["reset"]
                           and not is_another_accounts(before["id"]))
            held[window] = {"id": this, "reset": reset, "moved_early": moved_early}
        if used >= FULL and (reset is None or reset > now) and not is_another_accounts(this):
            full.append(this)

    was_full = [] if switched else old.get("full") or []
    seen, first, since = [], None, None
    is_counting = any(f in was_full for f in full)
    if is_counting:
        seen, first, since = list(old["seen"]), old["first"], old["since"]
        for answer_id, at in answers:
            if answer_id in seen:
                continue
            seen.append(answer_id)
            if first is None:
                first = at
            elif since is None:
                since = first
    elif full:
        seen = [answer_id for answer_id, _ in answers]
    return {"account": current, "held": held, "owners": owners, "full": full,
            "is_counting": is_counting, "seen": seen[-IDS_KEPT:], "first": first, "since": since}


def wording(since, now):
    eastern = ZoneInfo("America/New_York")
    start = datetime.datetime.fromtimestamp(since, eastern)
    today = datetime.datetime.fromtimestamp(now, eastern).date()
    day = "" if start.date() == today else "%s %d, " % (start.strftime("%b"), start.day)
    clock = "%d:%02d %s" % (start.hour % 12 or 12, start.minute, "AM" if start.hour < 12 else "PM")
    return "Likely on usage credits since %s%s ET" % (day, clock)


def main_answer(row):
    if b'"assistant"' not in row:
        return None
    try:
        d = json.loads(row)
    except ValueError:
        return None
    if not isinstance(d, dict) or d.get("type") != "assistant":
        return None
    if d.get("isSidechain") or d.get("agentId") or d.get("isApiErrorMessage"):
        return None
    message = d.get("message")
    if not isinstance(message, dict) or message.get("model") == "<synthetic>" or not message.get("id"):
        return None
    try:
        at = datetime.datetime.fromisoformat(str(d.get("timestamp")).replace("Z", "+00:00"))
    except ValueError:
        return None
    return message["id"], at.timestamp()


def read_answers(path, offset):
    try:
        f = open(path, "rb")
    except FileNotFoundError:
        return [], 0
    with f:
        size = os.fstat(f.fileno()).st_size
        start = max(0, size - TAIL_BYTES) if offset is None else min(offset, size)
        f.seek(start)
        data = f.read(size - start)
    whole = data[:data.rfind(b"\n") + 1]
    return [a for a in map(main_answer, whole.split(b"\n")) if a], start + len(whole)


def limits_of(session):
    given = session.get("rate_limits") or {}
    out = {}
    for window in WINDOWS:
        w = given.get(window) or {}
        if isinstance(w.get("used_percentage"), (int, float)):
            reset = w.get("resets_at")
            out[window] = (w["used_percentage"], reset if isinstance(reset, (int, float)) else None)
    return out


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            kept = json.load(f)
        return kept if kept.get("v") == 1 else {}
    except (OSError, ValueError, AttributeError):
        return {}


def save(path, record):
    tmp = "%s.%d.tmp" % (path, os.getpid())
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(record, f)
        os.replace(tmp, path)
    except OSError:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def main(record_path, account):
    session = json.load(sys.stdin)
    now = float(os.environ.get("STATUSLINE_NOW") or time.time())
    limits = limits_of(session)
    kept = load(record_path)
    state, offset = kept.get("state"), kept.get("offset")
    transcript = session.get("transcript_path") or ""
    if state and state["since"] is None and kept["transcript"] != transcript:
        state = {**state, "full": []}

    after = judge(state, now, account, limits, [])
    if after["full"] and after["since"] is None:
        if not transcript:
            return UNREADABLE
        try:
            answers, offset = read_answers(transcript, offset if after["is_counting"] else None)
        except OSError:
            return UNREADABLE
        after = judge(state, now, account, limits, answers)

    record = {"v": 1, "transcript": transcript, "offset": offset, "state": after}
    if record != kept:
        save(record_path, record)
    return "" if after["since"] is None else wording(after["since"], now)


if __name__ == "__main__":
    print(main(sys.argv[1], sys.argv[2]))
