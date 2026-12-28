#!/usr/bin/env python3
"""The readings of the kernel's connection log, and what they let that log stand in for
(claude-config#5274).

The egress monitor (egress.py) lets the kernel's own connection log stand in for sandbox reports a
Mac never wrote. That rests on the log losing no line without saying so, which no run can show of
itself: the monitor's test connections come one a second, and a stream that lost lines only when
many came at once would still show every one of them. So it is measured by hand, with
kernel_log_measure.py, which fires bursts under load and counts what reached the stream, and each
result is a record in kernel-log-readings.json beside the skill. This file is the one home of
that format: the command writes a record through it and the monitor asks it what the records say.

A reading is matched by macOS version alone, so one reading covers every Mac on that macOS version,
whichever Mac took it, and a new macOS version needs a fresh reading before the log stands in there.

What callers can rely on:
  kernel_reading(path, macos)  never raises. Its `gap` is why the log stands in for nothing on that
                               macOS version, or None. None needs a record of that exact version
                               whose drop is "none" and no record of it that found a drop or a
                               stream that lost messages: no file, no record, a record that
                               measured nothing and a file in any other shape are all a gap.
  record_gap(record)           a record that says "none" is believed only when its own counts say
                               so too: the whole plan of bursts fired and logged, none missing,
                               late or skipped, no loss said by the stream, and at least the load
                               the command asks for on that Mac's cores (load_asked) running
                               before and after. Any other is no record at all.
  write_reading(path, record)  refuses a record the reader would not accept, and never writes over
                               a file it could not read.

A record names the Mac by a label somebody chose, never by its host name, and holds no address.
"""

import json
import os
import platform
import re

READINGS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "kernel-log-readings.json")
MEASURE = ("python3 ~/.claude/skills/verification-guides/scripts/kernel_log_measure.py --label <a name for this Mac>"
           " --record <the folder of a checkout of the repository this skill is kept in>, then put the reading"
           " in a pull request: from the checkout it names, or, where the sync's change watcher could write over"
           " that checkout, by running the push command it prints for the fresh clone it committed the reading in")
# The plan of one reading: a "none" from any other plan is not one.
BURSTS = 10
PER_BURST = 25
# What a reading found of lines fired in bursts under load.
DROP_NONE = "none"  # every one was in the log, in time, with nothing skipped and nothing lost by the stream
DROP_COUNTED = "counted"  # some were not, and the kernel's own count of skipped lines covers them
DROP_SILENT = "silent"  # some were not, and the kernel's count does not cover them
DROP_STREAM_LOSS = "stream-loss"  # every one was, while the log stream said it lost messages
DROP_PARTIAL = "partial"  # every one fired was, and fewer were fired than planned
DROP_SKIPPED = "skipped"  # every one was, while the kernel counted lines it skipped
DROP_LATE = "late"  # every one was, and some came later than the monitor waits at the end of a run
UNMEASURED = "unmeasured"
DROPS = (DROP_NONE, DROP_COUNTED, DROP_SILENT, DROP_STREAM_LOSS, DROP_PARTIAL, DROP_SKIPPED, DROP_LATE, UNMEASURED)
# The verdicts that show the log cannot be relied on. One of them outweighs any number of "none".
DROP_FOUND = (DROP_SILENT, DROP_COUNTED, DROP_STREAM_LOSS)
# What a reading found of a request made through NSURLSession.
NS_LINE = "line"
NS_NO_LINE = "no-line"
NS_VERDICTS = (NS_LINE, NS_NO_LINE, UNMEASURED)
LABEL = re.compile(r"^[a-z0-9][a-z0-9-]{1,30}\Z")
WHAT = ("Readings of what the kernel's connection log can be relied on for, written by"
        " scripts/kernel_log_measure.py --record and never by hand (claude-config#5274). A reading is matched by its"
        " macOS version alone: it covers every Mac on that macOS version, whichever Mac took it, and a new macOS"
        " version needs a fresh reading. The egress monitor lets that log stand in for lost sandbox reports only on a"
        " macOS version with a reading here whose drop is \"none\" and none that found a drop or a stream that lost"
        " messages.")


class Unreadable(Exception):
    """The readings file, or one record of it, is not what kernel_log_measure.py writes."""


def macos_version():
    """This Mac's macOS version, as the readings name it. Empty on any other machine."""
    return platform.mac_ver()[0]


def label_gap(label):
    """Why `label` cannot name a Mac in a reading, or None."""
    if not isinstance(label, str) or not LABEL.match(label):
        return ("a label is 2 to 31 lower case letters, digits and hyphens, a name somebody chose for the Mac and"
                " never its host name: %r is not" % (label,))
    return None


def _whole(n):
    return isinstance(n, int) and not isinstance(n, bool) and n >= 0


def load_asked(cores):
    """The load a reading is taken under on a Mac of `cores` cores, as (busy loops, process launching
    loops): what the measuring command asks its load window for, and the least a reading that
    found no drop is believed under."""
    return cores, max(1, cores // 2)


def load_gap(workers, spawners, running, cores):
    """Why the bursts were not fired under load, or None. Load is at least what load_asked gives for
    the `cores` of the Mac, all of it running: `running` is the busy loops and the process
    launching loops of the load window counted before the bursts and after them,
    {"workers": [before, after], "spawners": [before, after]}. The window's helpers are never in
    those counts, so loops that died cannot pass as load."""
    if not _whole(workers) or not _whole(spawners) or workers < 1:
        return "the load asked for was %r busy loops and %r launching loops, which is no load" % (workers, spawners)
    if not _whole(cores) or cores < 1:
        return ("the cores of the Mac are not known (%r), so the load a reading is held to on it is not known either"
                % (cores,))
    least = load_asked(cores)
    if workers < least[0] or spawners < least[1]:
        return ("the bursts were not fired under load: the %d busy loops and %d launching loops asked for are lighter"
                " than the %d busy loops and %d launching loops a reading is taken under on %d cores"
                % (workers, spawners, least[0], least[1], cores))
    counts = {}
    for kind in ("workers", "spawners"):
        got = running.get(kind) if isinstance(running, dict) else None
        if not isinstance(got, list) or len(got) != 2 or not all(_whole(n) for n in got):
            return "the load running before the bursts and after them was not counted"
        counts[kind] = got
    if not any(counts["workers"] + counts["spawners"]):
        return ("the bursts were not fired under load: no loop of a load window was running. The command takes the"
                " Mac's one load window itself when it is run outside one")
    if not counts["workers"][1] and not counts["spawners"][1]:
        return ("the load ended before the bursts did: %d busy loops were running before them and none after"
                % counts["workers"][0])
    for kind, asked, name in (("workers", workers, "busy"), ("spawners", spawners, "launching")):
        low = min(counts[kind])
        if low < asked:
            return ("the bursts were not fired under the load asked for: only %d of the %d %s loops were running %s"
                    % (low, asked, name, "before the bursts" if counts[kind][0] == low else "after them"))
    return None


def none_gap(r):
    """Why the counts of record `r` do not bear out a drop of "none", or None."""
    bursts, skipped = r["bursts"], r.get("skipped")
    planned = BURSTS * PER_BURST
    if not _whole(bursts.get("bursts")) or not _whole(bursts.get("per_burst")) \
            or (bursts["bursts"], bursts["per_burst"]) != (BURSTS, PER_BURST):
        return "its bursts were not the %d of %d a reading fires" % (BURSTS, PER_BURST)
    if bursts["fired"] != planned:
        return "it fired %d of the %d connections a reading fires" % (bursts["fired"], planned)
    if bursts["logged"] != bursts["fired"] or bursts["missing"] != 0:
        return "it counts %d logged of %d fired and %d missing" % (bursts["logged"], bursts["fired"], bursts["missing"])
    if not _whole(bursts.get("late")) or bursts["late"] != 0:
        return "it counts %r lines that came late" % (bursts.get("late"),)
    if not isinstance(skipped, dict) or not all(_whole(skipped.get(p)) and skipped[p] == 0 for p in ("udp", "tcp")):
        return "it does not show the kernel skipped no line (%r)" % (skipped,)
    if not _whole(r.get("stream_losses")) or r["stream_losses"] != 0:
        return "it does not show the log stream lost no message (%r)" % (r.get("stream_losses"),)
    load = r.get("load")
    if not isinstance(load, dict):
        return "it does not say what load the bursts were fired under"
    return load_gap(load.get("workers"), load.get("spawners"), load.get("running"), r.get("cores"))


def record_gap(r):
    """Why `r` is not one record as the measuring command writes it, or None. A record that says no
    line was dropped is one only when its own counts say so too."""
    if not isinstance(r, dict):
        return "a reading is not a record"
    if label_gap(r.get("label")):
        return label_gap(r.get("label"))
    for key in ("macos", "date"):
        if not isinstance(r.get(key), str) or not r[key]:
            return "the reading of %s does not say its %s" % (r["label"], key)
    if r.get("drop") not in DROPS:
        return "the reading of %s says %r of dropped lines, which is none of %s" % (r["label"], r.get("drop"),
                                                                                  ", ".join(DROPS))
    bursts = r.get("bursts")
    if not isinstance(bursts, dict) or not all(_whole(bursts.get(k)) for k in ("fired", "logged", "missing")):
        return "the reading of %s does not count what it fired, what was logged and what was missing" % r["label"]
    request = r.get("nsurlsession")
    if not isinstance(request, dict) or request.get("off_machine") not in NS_VERDICTS:
        return "the reading of %s does not say what a request through NSURLSession left in the log" % r["label"]
    if r["drop"] == DROP_STREAM_LOSS and not _whole(r.get("stream_losses")):
        return "the reading of %s does not count the times the log stream lost messages" % r["label"]
    if r["drop"] == DROP_NONE and none_gap(r):
        return ("the reading of %s says no line was dropped while its own counts do not: %s"
                % (r["label"], none_gap(r)))
    return None


def read_readings(path=READINGS):
    """Every record of the readings file, in its order. Raises Unreadable."""
    try:
        with open(path, "rb") as f:
            doc = json.loads(f.read().decode("utf-8", errors="replace"))
    except (OSError, ValueError) as e:
        raise Unreadable("%s: %s" % (path, e))
    records = doc.get("readings") if isinstance(doc, dict) else None
    if not isinstance(records, list):
        raise Unreadable("%s holds no list of readings" % path)
    for r in records:
        why = record_gap(r)
        if why:
            raise Unreadable("%s: %s" % (path, why))
    return records


def write_reading(path, record):
    """Put `record` in the readings file, in place of the one of the same Mac and macOS version when
    there is one. Raises Unreadable, and then nothing was written."""
    why = record_gap(record)
    if why:
        raise Unreadable(why)
    records = read_readings(path) if os.path.exists(path) else []
    same = [r for r in records if (r["label"], r["macos"]) == (record["label"], record["macos"])]
    found = [r for r in same if r["drop"] in DROP_FOUND]
    if found and record["drop"] not in DROP_FOUND:
        # One reading that lost lines is a log that can lose them: a later one that lost none does
        # not show otherwise, and written over it would let the log stand in again.
        raise Unreadable("the reading of %s on macOS %s taken on %s found lines or messages lost, and a later reading"
                         " that found none does not take its place. Whoever decides that reading no longer holds"
                         " removes it from %s by hand" % (record["label"], record["macos"], found[0]["date"], path))
    kept = [r for r in records if r not in same]
    text = json.dumps({"what": WHAT, "readings": kept + [record]}, indent=2, sort_keys=True) + "\n"
    part = "%s.%d.part" % (path, os.getpid())
    try:
        with open(part, "w", encoding="utf-8", errors="replace") as f:
            f.write(text)
        os.replace(part, path)
    except OSError as e:
        try:
            os.unlink(part)
        except OSError:
            pass
        raise Unreadable("%s could not be written: %s" % (path, e))


def kernel_reading(path=None, macos=None):
    """What the readings say of one macOS version (this Mac's unless given), for the egress monitor:
    `gap` (why the kernel's connection log stands in for nothing there, or None), `nsurlsession`
    (whether a request through NSURLSession leaves a line: one reading that found none decides),
    and the `readings` of that version it rests on. Never raises."""
    out = {"macos": macos, "gap": None, "nsurlsession": UNMEASURED, "readings": []}
    try:
        if macos is None:
            out["macos"] = macos = macos_version()
        if not macos:
            out["gap"] = ("this machine's macOS version could not be read, so no reading of the kernel's connection"
                          " log can be matched to it")
            return out
        try:
            records = read_readings(READINGS if path is None else path)
        except Unreadable as e:
            out["gap"] = ("the readings of the kernel's connection log could not be read (%s), so nothing shows that"
                          " log loses no line on this macOS version. Take one with: %s" % (e, MEASURE))
            return out
        mine = [r for r in records if r["macos"] == macos]
        out["readings"] = ["%s %s" % (r["label"], r["date"]) for r in mine]
        requests = {r["nsurlsession"]["off_machine"] for r in mine}
        out["nsurlsession"] = NS_NO_LINE if NS_NO_LINE in requests else NS_LINE if NS_LINE in requests else UNMEASURED
        dropped = [r for r in mine if r["drop"] in DROP_FOUND]
        if dropped:
            out["gap"] = "; and ".join(
                ("the reading of macOS %s by %s on %s had the log stream say it lost messages %d times while the"
                 " bursts were fired, so a log that looks whole on this macOS version may not be"
                 % (macos, r["label"], r["date"], r["stream_losses"])) if r["drop"] == DROP_STREAM_LOSS else
                ("the reading of macOS %s by %s on %s found %d of the %d connections it fired in bursts missing from"
                 " the kernel's connection log (%s), so a log that looks whole on this macOS version may not be"
                 % (macos, r["label"], r["date"], r["bursts"]["missing"], r["bursts"]["fired"],
                    "and the kernel's count of skipped lines did not cover them" if r["drop"] == DROP_SILENT
                    else "while the kernel counted lines it skipped")) for r in dropped)
        elif not mine:
            others = sorted({r["macos"] for r in records})
            out["gap"] = ("the kernel's connection log was never measured in bursts under load on macOS %s (%s), so"
                          " nothing shows it loses no line there. Take a reading with: %s"
                          % (macos, "the readings are of " + ", ".join(others) if others else "there are no readings",
                             MEASURE))
        elif not any(r["drop"] == DROP_NONE for r in mine):
            out["gap"] = ("no reading of macOS %s measured whether the kernel's connection log loses lines (%s). Take"
                          " one with: %s" % (macos, "; ".join("%s on %s: %s" % (r["label"], r["date"],
                                                                                r.get("drop_why") or "it does not say why")
                                                              for r in mine), MEASURE))
        return out
    except Exception as e:
        out["gap"] = ("the readings of the kernel's connection log could not be read (%s: %s), so nothing shows that"
                      " log loses no line on this macOS version" % (type(e).__name__, e))
        out["nsurlsession"], out["readings"] = UNMEASURED, []
        return out
