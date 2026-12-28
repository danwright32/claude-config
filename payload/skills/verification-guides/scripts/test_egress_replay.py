"""Recorded runs of the egress monitor, replayed: no run may read cleaner than it was recorded.

egress_replay_runs.json holds runs as the monitor and its reader of the kernel's connection log
met them: the lines of the stream, the process table at each look, the kernel's settings, the IPv6
routing table, the ledger's lines and the addresses the connections were named by, each with the
verdict the run read when it was recorded. Every run was recorded from a fixture of
test_egress.py, which the run names. The guard replays each one through the real Monitor and
Kernel and fails when it reads cleaner than its record: a run recorded unmeasured or not-clean
never reads clean, and a run recorded not-clean never reads unmeasured.

    python3 test_egress_replay.py --record                  record every run in the file again
    python3 test_egress_replay.py --record Class.test ...   and add the runs of these fixtures

Recording keeps the less clean of a run's old verdict and its new one, and keeps a run whose
fixture is gone or can no longer be recorded, so a change to the monitor is never made to pass by
recording again. A verdict moves toward clean only by an edit of the file, which a reviewer reads
as one. The file is one run to a line, and a long string that more than one run holds is written
once, in `same`, and named where it stood by its place there.
"""
import collections
import copy
import functools
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import test_egress as te  # noqa: E402

RUNS = os.path.join(HERE, "egress_replay_runs.json")
SCHEMA = "egress-replay-runs/1"
RANK = {"clean": 0, "unmeasured": 1, "not-clean": 2}
# What a fixture sets on the monitor, and on its reader, between two calls.
MONITOR_SET = ("allow", "allowed_ips", "beats", "beat_failure", "reader_error", "started_at")
KERNEL_SET = ("attached", "failure")
RAISED = {"Unavailable": egress.Unavailable, "OSError": OSError, "ValueError": ValueError}
SAME_FROM = 100  # a string this long that two places hold is written once


def cleaner(now, recorded):
    """Whether a run that reads `now` reads cleaner than the `recorded` verdict. A verdict no run
    can read raises KeyError, so it is never taken for one of the three."""
    return RANK[now] < RANK[recorded]


def kept(old, new):
    """The verdict a run is recorded with when it had one already: the less clean of the two."""
    return old if old is not None and RANK[old] > RANK[new] else new


class Replay:
    """One recorded run, handed again to a new Monitor and Kernel in a folder of its own."""

    def __init__(self, folder):
        self.folder, self.ledger = folder, os.path.join(folder, "ledger")
        self.table = te.FakeTable({}, free=())
        self.state = {"now": 0.0, "settings": {}, "routes6": "", "names": {}, "exact": {}}
        self.m = self.k = self.out = None

    def run(self, ops):
        with mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=self.ledger):
            for op in ops:
                self.set(op.get("set", {}))
                getattr(self, "op_" + op["op"])(op)
        return self.out

    def set(self, changed):
        for key, value in changed.items():
            if key == "procs":
                self.table.procs = {int(pid): tuple(rec) for pid, rec in value.items()}
            elif key == "free":
                self.table.free = set(value)
            elif key == "ledger":
                os.makedirs(self.ledger, mode=0o700, exist_ok=True)
                for name, text in value.items():
                    with open(os.path.join(self.ledger, os.path.basename(name)), "a", errors="replace") as f:
                        f.write(text)
            elif key in MONITOR_SET:
                setattr(self.m, key, copy.deepcopy(value))
            elif key in KERNEL_SET:
                setattr(self.m.kernel, key, value)
            else:
                self.state[key] = value

    def routes(self):
        table = self.state["routes6"]
        if isinstance(table, dict):
            raise RAISED[table["raised"]](table["said"])
        return table

    def op_monitor(self, op):
        self.m = egress.Monitor(self.folder, op["receipt"], list(op["allow"]), op["egress_s"])

    def op_kernel(self, op):
        if op["seams"]:
            self.k = egress.Kernel(self.m, table=self.table, settings=lambda: dict(self.state["settings"]),
                                   routes6=self.routes, clock=lambda: self.state["now"], me=op["me"],
                                   reading=lambda: dict(op["reading"]))
        else:
            self.k = egress.Kernel(self.m)
        self.m.kernel = self.k

    def op_begin(self, op):
        try:
            self.k.begin()
        except egress.Unavailable:
            if not op.get("raised"):
                raise

    def op_poll(self, op):
        self.k.procs.poll()

    def op_beats_by(self, op):
        self.k.beats_by(op["pid"])

    def op_serve_started(self, op):
        self.m.serve_started(op["pid"])

    def op_read(self, op):
        names, exact = self.state["names"], self.state["exact"]

        def name(pid, port):
            return names.get("%d,%d" % (pid, port), []), None, []

        def name_exact(pid, local, port):
            return exact.get("%d,%d" % (pid, local), names.get("%d,%d" % (pid, port), [])), None, []
        self.m.proc = te.FakeStream([line.encode() for line in op["lines"]])
        with mock.patch.object(self.m, "_name", side_effect=name), \
                mock.patch.object(self.m, "_name_exact", side_effect=name_exact):
            self.m._read()

    def op_round(self, op):
        self.k.round()

    def op_close(self, op):
        self.k.close()

    def op_judge(self, op):
        resolved = (dict(op["resolved"][0]), list(op["resolved"][1]))
        with mock.patch.object(egress, "resolve", return_value=resolved):
            self.out = self.m.judge()


def replay(run):
    """What a recorded run reads now: the receipt's egress field."""
    with tempfile.TemporaryDirectory() as tmp:
        out = Replay(os.path.realpath(tmp)).run(run["ops"])
    if out is None:
        raise ValueError("the run %s holds no judgment" % run["from"])
    return out


class Recorder:
    """Runs one fixture of test_egress.py and writes down what the monitor and the reader were
    handed: each call the fixture made of them, and before it everything the fixture had set since
    the call before. What the monitor and the reader changed themselves is never written down, so a
    replay never hands their own state back to them."""

    CALLS = ((egress.Monitor, "__init__", "monitor"), (egress.Kernel, "__init__", "kernel"),
             (egress.Kernel, "begin", "begin"), (egress.Processes, "poll", "poll"),
             (egress.Kernel, "beats_by", "beats_by"), (egress.Monitor, "serve_started", "serve_started"),
             (egress.Monitor, "_read", "read"), (egress.Kernel, "round", "round"), (egress.Kernel, "close", "close"),
             (egress.Monitor, "judge", "judge"))

    def __init__(self, case):
        self.case, self.ops, self.depth, self.last = case, [], 0, {}
        self.judged = []  # (how many calls had been made, what the judgment was)
        self.odd = []  # why this fixture cannot be replayed

    def __enter__(self):
        self.real = [(owner, name, getattr(owner, name)) for owner, name, op in self.CALLS]
        for owner, name, op in self.CALLS:
            setattr(owner, name, self.wrapped(getattr(owner, name), op))
        return self

    def __exit__(self, *exc):
        for owner, name, real in self.real:
            setattr(owner, name, real)

    def wrapped(self, real, op):
        @functools.wraps(real)
        def call(obj, *args, **kwargs):
            top = self.depth == 0
            entry = self.before(op, obj, args, kwargs) if top else None
            self.depth += 1
            try:
                out = real(obj, *args, **kwargs)
            except egress.Unavailable:
                if top:
                    entry["raised"] = True
                raise
            finally:
                self.depth -= 1
                if top:
                    self.last = self.seen()
            if top and op == "judge":
                self.judged.append((len(self.ops), out))
            return out
        return call

    def seen(self):
        """What the fixture holds now that a replay is handed."""
        c, now = self.case, {}
        m = getattr(c, "m", None)
        if hasattr(c, "table"):
            now["procs"] = {str(pid): list(rec) for pid, rec in c.table.procs.items()}
            now["free"] = sorted(c.table.free)
        if hasattr(c, "now"):
            now["now"] = c.now[0]
        if hasattr(c, "settings"):
            now["settings"] = dict(c.settings)
        if hasattr(c, "routes6"):
            table = c.routes6
            now["routes6"] = ({"raised": type(table).__name__, "said": str(table)} if isinstance(table, Exception)
                              else table)
            if isinstance(table, Exception) and type(table).__name__ not in RAISED:
                self.odd.append("its routing table raises %s, which no replay raises" % type(table).__name__)
        for key in ("names", "exact"):
            if hasattr(c, key):
                now[key] = {"%d,%d" % pair: list(found) for pair, found in getattr(c, key).items()}
        if m is not None:
            for key in MONITOR_SET:
                now[key] = getattr(m, key, None)
            for key in KERNEL_SET:
                now[key] = getattr(m.kernel, key, None)
            now["ledger"] = {}
            folder = os.path.dirname(m.ledger)
            for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else ():
                if os.path.isdir(os.path.join(folder, name)):
                    continue  # a run's own folder: what the harness runs, and no line of the ledger
                with open(os.path.join(folder, name), errors="replace") as f:
                    now["ledger"][name] = f.read()
        return json.loads(json.dumps(now))

    def changed(self, now):
        out = {}
        for key, value in now.items():
            if key != "ledger":
                if key not in self.last or value != self.last[key]:
                    out[key] = value
                continue
            was, more = self.last.get("ledger", {}), {}
            for name in set(was) - set(value):
                self.odd.append("the ledger file %s was removed" % name)
            for name, text in value.items():
                if not text.startswith(was.get(name, "")):
                    self.odd.append("the ledger file %s was written over" % name)
                elif text != was.get(name, ""):
                    more[name] = text[len(was.get(name, "")):]
                    # A line on the real clock would be an old line to every later replay.
                    if any(json.loads(line)["t"] > 1e8 for line in more[name].splitlines()):
                        self.odd.append("a ledger line of %s was written on the real clock" % name)
            if more:
                out["ledger"] = more
        return out

    def before(self, op, obj, args, kwargs):
        m = getattr(self.case, "m", None)
        entry = {"op": op}
        changed = self.changed(self.seen())
        if changed:
            entry["set"] = changed
        if op == "monitor":
            entry.update(receipt=args[1], allow=list(args[2]), egress_s=args[3])
        elif m is None:
            self.odd.append("%s is called before the fixture has a monitor" % op)
        elif op == "kernel":
            seams = "table" in kwargs
            if args[1:] or (kwargs and not seams) or args[0] is not m:
                self.odd.append("a reader is made in a way no replay makes one")
            entry.update(seams=seams, me=kwargs.get("me"), reading=kwargs["reading"]() if seams else None)
        elif op in ("begin", "beats_by", "round", "close") and obj is not m.kernel:
            self.odd.append("%s is called on a reader that is not the monitor's" % op)
        elif op == "poll" and (obj is not m.kernel.procs or args or kwargs):
            self.odd.append("a process table that is not the reader's is looked at")
        elif op in ("serve_started", "read", "judge") and obj is not m:
            self.odd.append("%s is called on a second monitor" % op)
        if op in ("beats_by", "serve_started"):
            entry["pid"] = args[0]
        elif op == "read":
            entry["lines"] = obj.proc.stdout.getvalue().decode(errors="replace").splitlines(keepends=True)
        elif op == "judge":
            hosts, unresolved = egress.resolve(obj.allow)
            entry["resolved"] = [dict(hosts), list(unresolved)]
        self.ops.append(entry)
        return entry


def said(out, *folders):
    """A judgment's reason with the run's own folder left out of it."""
    why = out["why"] or ""
    for folder in folders:
        why = why.replace(os.path.realpath(folder), "<run>").replace(folder, "<run>")
    return why


def record(source):
    """Record the run the fixture `source` (Class.test) makes, up to its last judgment, and replay
    it once to check that the record reads as the fixture did. Raises ValueError when it does not."""
    cls, _, method = source.partition(".")
    try:
        case = getattr(te, cls)(method)
    except (AttributeError, ValueError):
        raise ValueError("test_egress.py has no fixture %s" % source)
    recorder, result = Recorder(case), unittest.TestResult()
    with recorder:
        case.run(result)
    problems = result.errors + result.failures + result.skipped
    if problems:
        raise ValueError("the fixture %s does not pass: %s" % (source, str(problems[0][1])[-400:]))
    if recorder.odd:
        raise ValueError("the fixture %s cannot be replayed: %s" % (source, "; ".join(sorted(set(recorder.odd)))))
    if not recorder.judged:
        raise ValueError("the fixture %s judges no run" % source)
    calls, out = recorder.judged[-1]
    run = {"from": "test_egress." + source, "recorded": out["verdict"], "why": said(out, case.tmp.name),
           "ops": recorder.ops[:calls]}
    with tempfile.TemporaryDirectory() as tmp:
        again = Replay(os.path.realpath(tmp)).run(run["ops"])
        if (again["verdict"], said(again, tmp)) != (run["recorded"], run["why"]):
            raise ValueError("the record of %s does not read as the fixture did: %s (%s), where the fixture read %s (%s)"
                             % (source, again["verdict"], said(again, tmp), run["recorded"], run["why"]))
    return run


def walked(value, each):
    """`value` with every string in it, at any depth, put through `each`."""
    if isinstance(value, str):
        return each(value)
    if isinstance(value, list):
        return [walked(item, each) for item in value]
    if isinstance(value, dict):
        return {key: walked(item, each) for key, item in value.items()}
    return value


def load(path=RUNS):
    """The recorded runs, each whole: a string written once in `same` is put back where it stood."""
    with open(path, errors="replace") as f:
        doc = json.load(f)
    if doc.get("schema") != SCHEMA:
        raise ValueError("%s is not a file of recorded runs this guard reads (schema %r)" % (path, doc.get("schema")))
    same = doc["same"]

    def whole(value):
        if isinstance(value, dict) and list(value) == ["same"]:
            return same[value["same"]]
        if isinstance(value, list):
            return [whole(item) for item in value]
        if isinstance(value, dict):
            return {key: whole(item) for key, item in value.items()}
        return value
    return [whole(run) for run in doc["runs"]]


def write(path, runs):
    """Write the runs, one to a line, and read them back to check the file holds what it was given."""
    count = collections.Counter()
    walked(runs, lambda text: count.update([text]))
    same = sorted(text for text, n in count.items() if n > 1 and len(text) >= SAME_FROM)
    place = {text: {"same": n} for n, text in enumerate(same)}
    with open(path + ".new", "w", errors="replace") as f:
        f.write('{"schema": %s,\n"same": [\n%s\n],\n"runs": [\n%s\n]}\n' % (
            json.dumps(SCHEMA), ",\n".join(json.dumps(text) for text in same),
            ",\n".join(json.dumps(walked(run, lambda text: place.get(text, text)), sort_keys=True) for run in runs)))
    try:
        back = load(path + ".new")
    except (IndexError, KeyError, TypeError):
        back = None
    if back != json.loads(json.dumps(runs)):
        os.unlink(path + ".new")
        raise ValueError("the runs written to %s did not read back as they were handed over" % path)
    os.replace(path + ".new", path)


def record_all(path=RUNS, add=()):
    """Record every run in the file again from its fixture, and the fixtures in `add` (Class.test),
    and write the file. A run already there keeps the less clean of its verdicts, with the reason
    that went with it, and a run whose fixture can no longer be recorded is kept as it was.
    Returns what to say of it."""
    old = {run["from"]: run for run in load(path)} if os.path.exists(path) else {}
    runs, notes = [], []
    for name in list(old) + [n for n in ("test_egress." + source for source in add) if n not in old]:
        try:
            run = record(name[len("test_egress."):])
        except ValueError as e:
            if name not in old:
                raise
            runs.append(old[name])
            notes.append("kept as recorded before (%s): %s" % (e, name))
            continue
        was = old.get(name)
        if was and kept(was["recorded"], run["recorded"]) != run["recorded"]:
            notes.append("recorded %s before and reads %s now, kept as %s: %s"
                         % (was["recorded"], run["recorded"], was["recorded"], name))
            run["recorded"], run["why"] = was["recorded"], was["why"]
        runs.append(run)
    write(path, runs)
    return notes + ["%d runs recorded in %s: %s" % (len(runs), path, dict(collections.Counter(
        run["recorded"] for run in runs)))]


class RecordedRuns(unittest.TestCase):
    def test_no_recorded_run_reads_cleaner_than_it_was_recorded(self):
        runs, replayed = load(), 0
        for run in runs:
            with self.subTest(run=run["from"]):
                now = replay(run)
                replayed += 1
                self.assertFalse(cleaner(now["verdict"], run["recorded"]),
                                 "this run was recorded %s (%s) and now reads %s (%s)"
                                 % (run["recorded"], run["why"], now["verdict"], now["why"]))
        self.assertEqual(replayed, len(runs), "every recorded run is replayed, none passed over")

    def test_the_file_holds_each_run_once_and_many_of_every_verdict(self):
        runs = load()
        names = [run["from"] for run in runs]
        self.assertEqual(len(names), len(set(names)), "each run once")
        counts = collections.Counter(run["recorded"] for run in runs)
        self.assertEqual(sorted(counts), sorted(RANK))
        self.assertGreaterEqual(counts["unmeasured"], 20, counts)
        self.assertGreaterEqual(counts["not-clean"], 15, counts)
        self.assertGreaterEqual(counts["clean"], 8, counts)
        for run in runs:
            self.assertEqual(run["ops"][-1]["op"], "judge", run["from"])

    def test_most_runs_recorded_clean_still_read_clean_so_a_replay_that_reads_nothing_clean_is_seen(self):
        # A replay that had stopped handing the monitor what a run needs would read every run
        # unmeasured, and no run would ever be seen to read cleaner than its record.
        clean = [run for run in load() if run["recorded"] == "clean"]
        still = [run["from"] for run in clean if replay(run)["verdict"] == "clean"]
        self.assertGreater(len(still), len(clean) / 2,
                           "the runs recorded clean no longer read clean: record them again, or mend the replay")

    def test_the_file_reads_back_as_it_was_written_with_each_long_string_written_once(self):
        long = "a line of the stream, long enough to be written once: " + "x" * SAME_FROM
        runs = [{"from": "a", "recorded": "clean", "why": long, "ops": [{"op": "read", "lines": [long, "short", long]}]},
                {"from": "b", "recorded": "unmeasured", "why": "short", "ops": [{"op": "read", "lines": [long + "!"]},
                                                                                {"op": "judge", "set": {"now": 1}}]}]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "runs.json")
            write(path, runs)
            self.assertEqual(load(path), runs)
            with open(path) as f:
                text = f.read()
            self.assertEqual((text.count(long + '"'), text.count("\n")), (1, len(runs) + 1 + 5))
            for place in (0, 7):  # a value a run holds that reads as a place in `same`, there or not
                runs[1]["ops"][1]["set"] = {"same": place}
                with self.assertRaisesRegex(ValueError, "did not read back"):
                    write(path, runs)
            self.assertEqual(load(path)[1]["ops"][1]["set"], {"now": 1}, "the file is left as it was")

    def test_cleaner_is_toward_clean_and_nothing_else(self):
        order = ("clean", "unmeasured", "not-clean")
        for i, now in enumerate(order):
            for j, recorded in enumerate(order):
                self.assertEqual(cleaner(now, recorded), i < j, (now, recorded))

    def test_a_verdict_no_run_can_read_is_never_taken_for_one_that_passes(self):
        for now in ("", None, "Clean", "measured"):
            with self.assertRaises(KeyError):
                cleaner(now, "clean")

    def test_recording_again_keeps_the_less_clean_verdict(self):
        self.assertEqual([kept("unmeasured", "clean"), kept("not-clean", "unmeasured"), kept("clean", "unmeasured"),
                          kept(None, "clean"), kept("unmeasured", "unmeasured")],
                         ["unmeasured", "not-clean", "unmeasured", "clean", "unmeasured"])

    def test_recording_a_file_again_never_moves_a_run_toward_clean_and_never_drops_one(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "runs.json")
            source = "KernelRule.test_lost_sandbox_reports_read_clean_when_the_kernel_log_was_whole_and_shows_nothing_unreported"
            gone = {"from": "test_egress.KernelRule.test_a_fixture_that_is_gone", "recorded": "not-clean",
                    "why": "as recorded", "ops": [{"op": "judge", "resolved": [{}, []]}]}
            write(path, [{"from": "test_egress." + source, "recorded": "unmeasured", "why": "as recorded", "ops": []}, gone])
            added = "KernelRule.test_a_connection_only_the_kernel_logged_to_an_outside_host_is_not_clean"
            notes = record_all(path, (added, source))
            runs = {run["from"]: run for run in load(path)}
            self.assertEqual(list(runs), ["test_egress." + source, gone["from"], "test_egress." + added])
            self.assertEqual((runs["test_egress." + source]["recorded"], runs["test_egress." + source]["why"]),
                             ("unmeasured", "as recorded"))
            self.assertTrue(runs["test_egress." + source]["ops"], "what the run was handed is recorded anew")
            self.assertEqual(runs[gone["from"]], gone)
            self.assertEqual(runs["test_egress." + added]["recorded"], "not-clean")
            self.assertEqual(len([n for n in notes if "kept as" in n]), 2, notes)

    def test_a_fixture_that_cannot_be_replayed_is_refused_and_never_recorded_wrong(self):
        for source in ("KernelRule.test_no_such_fixture", "NoSuchClass.test_x"):
            with self.assertRaisesRegex(ValueError, "no fixture"):
                record(source)
        with self.assertRaisesRegex(ValueError, "judges no run"):
            record("KernelTies.test_what_a_program_under_no_sandbox_started_is_not_the_runs")
        # A fixture that hands the monitor something no replay hands it: a ledger line timed by the
        # real clock, which every later replay would read as an old one.
        with self.assertRaisesRegex(ValueError, "cannot be replayed: a ledger line of .* was written on the real clock"):
            record("KernelTies.test_a_canary_gone_before_it_was_seen_is_known_by_the_pid_it_said")
        # And one that sets what the recorder does not write down: its record reads another verdict.
        with self.assertRaisesRegex(ValueError, "does not read as the fixture did: clean .* where the fixture read unmeasured"):
            record("KernelRule.test_a_process_table_that_stopped_being_read_is_unmeasured")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--record"]:
        for note in record_all(add=sys.argv[2:]):
            print(note)
    else:
        unittest.main()
