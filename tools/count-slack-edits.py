#!/usr/bin/env python3
import argparse
import collections
import datetime
import json
import os
import sys

sys.dont_write_bytecode = True

LOG_NAME = "log.jsonl"
SEEN_NAME = "edits-seen"
DEFAULT = os.path.join("~", ".claude", "state", "slack-message-gate")
WAYS = ("tool", "typed", "read")
FAILURES = ("crashed", "timed-out", "no-python")
EDITS_JUDGED = ("skill-loaded", "skill-not-loaded")
COMMITS_JUDGED = ("judged", "no-message-changed", "sender-changed-no-declaration")
NOT_RUN = "checker-not-run"
NOTHING_TO_JUDGE = ("nothing-to-check", "no-listed-file-changed")
COMPARED_WITH_NOTHING = ("not-a-repository", "folder-untold", "changes-unread")
UNTOLD = "Commits recorded with no word on whether they ended a merge"
MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
DESCRIPTION = ("Counts what the Slack message guard recorded (claude-config#5091): the edits and commits it would "
               "have held, by reason, of the edits and commits it saw. It reads the log and changes nothing.")
FOLDERS = ("a folder holding the guard's log.jsonl and edits-seen, one for each Mac; with none named, this Mac's own "
           "(~/.claude/state/slack-message-gate)")


def eastern(stamp):
    try:
        at = datetime.datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    except (TypeError, ValueError):
        return None
    try:
        import zoneinfo
        there, zone = at.astimezone(zoneinfo.ZoneInfo("America/New_York")), "ET"
    except Exception:
        there, zone = at, "UTC"
    return "%d %s %d, %d:%02d %s %s" % (there.day, MONTHS[there.month - 1], there.year, there.hour % 12 or 12,
                                        there.minute, "AM" if there.hour < 12 else "PM", zone)


class Counts:
    def __init__(self):
        self.logs = 0
        self.uncounted = 0
        self.seen = 0
        self.macs = set()
        self.stamps = []
        self.why = collections.Counter()
        self.held = {"edit": collections.Counter(), "commit": collections.Counter()}
        self.held_calls = collections.Counter()
        self.passed = {"edit": collections.Counter(), "commit": collections.Counter()}
        self.ways = collections.Counter()
        self.messages = collections.Counter()
        self.rules = collections.Counter()
        self.repos = collections.Counter()
        self.repo_holds = collections.Counter()
        self.failures = collections.Counter()
        self.unread = 0
        self.refusing = 0
        self.refused = 0
        self.unjudged = {"edit": collections.Counter(), "commit": collections.Counter()}
        self.nothing = collections.Counter()
        self.torn = 0
        self.short = 0
        self.marks = 0
        self.stale = 0
        self.stale_held = 0
        self.merges = 0
        self.merges_held = 0
        self.during = collections.Counter()
        self.during_held = 0
        self.untold = 0
        self.untold_held = 0

    def read(self, folder):
        self.logs += 1
        try:
            self.seen += os.path.getsize(os.path.join(folder, SEEN_NAME))
        except OSError:
            self.uncounted += 1
        began, ended = set(), set()
        with open(os.path.join(folder, LOG_NAME), encoding="utf-8", errors="replace") as log:
            for line in log:
                try:
                    row = json.loads(line)
                except ValueError:
                    row = None
                if not isinstance(row, dict) or not isinstance(row.get("event"), str):
                    self.unread += 1
                    continue
                self.take(row, began, ended)
        self.failures["did not finish"] += len(began - ended)

    def take(self, row, began, ended):
        event, outcome = row["event"], str(row.get("outcome"))
        if isinstance(row.get("mac"), str) and row["mac"]:
            self.macs.add(row["mac"])
        if isinstance(row.get("at"), str):
            self.stamps.append(row["at"])
        if event == "began":
            began.add(row.get("id"))
            return
        ended.add(row.get("id"))
        if event == "guard":
            self.failures[outcome] += 1
            return
        if event not in self.held:
            self.unread += 1
            return
        reasons = [one for one in row.get("reasons") or [] if isinstance(one, str)]
        held = bool(row.get("hold"))
        self.refusing += 1 if row.get("refuses") else 0
        self.refused += 1 if row.get("refuses") and held else 0
        self.short += 1 if event == "commit" and row.get("unread") else 0
        if event == "commit":
            self.told_apart(row, outcome, held)
        if event == "edit":
            judged = outcome in EDITS_JUDGED and row.get("why") in ("listed", "sender")
        else:
            judged = held or outcome in COMMITS_JUDGED
        changed = []
        for message in row.get("messages") or []:
            if isinstance(message, dict):
                if message.get("changed") is False:
                    self.marks += 1
                    continue
                changed.append(str(message.get("outcome")))
                self.rules.update(rule for rule in message.get("rules") or [] if isinstance(rule, str))
        self.messages.update(changed)
        if NOT_RUN in changed and not held:
            judged, outcome = False, NOT_RUN if set(changed) == {NOT_RUN} else NOT_RUN + "-for-some"
        if not judged:
            if event == "commit" and outcome in NOTHING_TO_JUDGE:
                self.nothing[outcome] += 1
            else:
                self.unjudged[event][outcome] += 1
            return
        if event == "commit" and row.get("stale") is True:
            self.stale += 1
            self.stale_held += 1 if held else 0
        if isinstance(row.get("repo"), str):
            self.repos[row["repo"]] += 1
            self.repo_holds[row["repo"]] += 1 if held else 0
        if event == "edit":
            self.why[row["why"]] += 1
            self.torn += 1 if row.get("declaration") == "unreadable" else 0
        if held:
            self.held_calls[event] += 1
            self.held[event].update(reasons)
        else:
            self.passed[event][outcome] += 1
            if event == "edit" and outcome == "skill-loaded":
                self.ways[str(row.get("skill"))] += 1

    def told_apart(self, row, outcome, held):
        parents, during = row.get("parents"), row.get("during")
        if "parents" not in row:
            if outcome not in COMPARED_WITH_NOTHING:
                self.untold += 1
                self.untold_held += 1 if held else 0
            return
        if isinstance(parents, int) and not isinstance(parents, bool) and parents > 1:
            self.merges += 1
            self.merges_held += 1 if held else 0
        if isinstance(during, str) and during:
            self.during[during] += 1
            self.during_held += 1 if held else 0

    def add(self, other):
        self.logs += other.logs
        self.uncounted += other.uncounted
        self.seen += other.seen
        for name in ("unread", "refusing", "refused", "torn", "short", "marks", "stale", "stale_held", "merges", "merges_held",
                     "during_held", "untold", "untold_held"):
            setattr(self, name, getattr(self, name) + getattr(other, name))
        self.macs |= other.macs
        self.stamps += other.stamps
        for name in ("why", "held_calls", "ways", "messages", "rules", "repos", "repo_holds", "failures", "nothing", "during"):
            getattr(self, name).update(getattr(other, name))
        for event in self.held:
            self.held[event].update(other.held[event])
            self.passed[event].update(other.passed[event])
            self.unjudged[event].update(other.unjudged[event])

    def lines(self):
        def ranked(counter):
            return sorted(counter.items(), key=lambda pair: (-pair[1], pair[0]))

        def listed(counter, indent="    "):
            return ["%s%s: %d" % (indent, name, count) for name, count in ranked(counter)]

        stamps = sorted(filter(None, (eastern(stamp) and stamp for stamp in self.stamps)))
        out = ["  Macs: %s" % (", ".join(sorted(self.macs)) or "none named")]
        if stamps:
            out.append("  Period: %s to %s" % (eastern(stamps[0]), eastern(stamps[-1])))
        if self.uncounted == self.logs:
            out.append("  Edits seen: not counted (no edits-seen file beside the log)")
        elif self.uncounted:
            out.append("  Edits seen: %d (not counted for %d of the logs)" % (self.seen, self.uncounted))
        else:
            out.append("  Edits seen: %d" % self.seen)
        judged = sum(self.why.values())
        out.append("  Edits judged: %d (listed %d, sender %d)" % (judged, self.why["listed"], self.why["sender"]))
        out.append("  Edits that would have been held: %d" % self.held_calls["edit"])
        out += listed(self.held["edit"])
        out.append("  Edits judged and not held: %d" % sum(self.passed["edit"].values()))
        for name, count in ranked(self.passed["edit"]):
            ways = ", ".join("%s %d" % (way, self.ways[way]) for way in WAYS if self.ways[way])
            out.append("    %s: %d%s" % (name, count, " (%s)" % ways if name == "skill-loaded" and ways else ""))
        out.append("  Edits not judged: %d" % sum(self.unjudged["edit"].values()))
        out += listed(self.unjudged["edit"])
        out.append("  Edits judged where the declaration could not be read: %d" % self.torn)
        commits = (self.held_calls["commit"] + sum(self.passed["commit"].values()) + sum(self.nothing.values())
                   + sum(self.unjudged["commit"].values()))
        out.append("  Commits seen: %d" % commits)
        out.append("  Commits that would have been held: %d" % self.held_calls["commit"])
        out += listed(self.held["commit"])
        out.append("  Commits judged and not held: %d" % sum(self.passed["commit"].values()))
        out += listed(self.passed["commit"])
        out.append("  Commits with nothing to judge: %d" % sum(self.nothing.values()))
        out += listed(self.nothing)
        out.append("  Commits not judged: %d" % sum(self.unjudged["commit"].values()))
        out += listed(self.unjudged["commit"])
        out.append("  Commits with changed files left unread: %d" % self.short)
        out.append("  Commits judged with the printed file out of date: %d (%d would have been held)"
                   % (self.stale, self.stale_held))
        out.append("  Commits that ended a merge: %d (%d would have been held)" % (self.merges, self.merges_held))
        out.append("  Commits made during a rebase, cherry pick, revert, patch or squash: %d (%d would have been held)"
                   % (sum(self.during.values()), self.during_held))
        out += listed(self.during)
        out.append("  %s: %d (%d would have been held)" % (UNTOLD, self.untold, self.untold_held))
        out.append("  Messages whose words changed: %d" % sum(self.messages.values()))
        out += listed(self.messages)
        out.append("  Waiting marks added with the words unchanged: %d" % self.marks)
        if self.rules:
            out.append("  Rules failed: %s" % ", ".join("%s %d" % pair for pair in ranked(self.rules)))
        if self.repos:
            out.append("  Repositories (would have been held of judged): %s" % ", ".join(
                "%s %d of %d" % (name, self.repo_holds[name], count)
                for name, count in sorted(self.repos.items(), key=lambda pair: (-self.repo_holds[pair[0]], pair[0]))))
        out.append("  Guard failures: %s, did not finish %d" % (
            ", ".join("%s %d" % (name, self.failures[name]) for name in FAILURES), self.failures["did not finish"]))
        other = sorted(name for name in self.failures if name not in FAILURES and name != "did not finish")
        if other:
            out.append("  Guard failures of another kind: %s" % ", ".join("%s %d" % (name, self.failures[name]) for name in other))
        out.append("  Lines not read: %d" % self.unread)
        return out


def untold_note(count, held):
    if count == 1:
        return ("The 1 commit recorded with no word on whether it ended a merge was compared with its first parent only "
                "(claude-config#6079). %s" % ("It would have been held, and may be held only for what another branch brought in."
                                             if held else "It would not have been held."))
    which = "Any of the %d" % held if held > 1 else "The 1"
    return ("The %d %s were compared with their first parent only (claude-config#6079). %s"
            % (count, UNTOLD[0].lower() + UNTOLD[1:],
               "%s that would have been held may be held only for what another branch brought in." % which
               if held else "None of them would have been held."))


def main(argv):
    parser = argparse.ArgumentParser(description=DESCRIPTION)
    parser.add_argument("folder", nargs="*", help=FOLDERS)
    folders = parser.parse_args(argv).folder or [os.path.expanduser(DEFAULT)]
    total, missing = Counts(), 0
    for folder in folders:
        if not os.path.isfile(os.path.join(folder, LOG_NAME)):
            missing += 1
            print("No log: %s holds no %s, so nothing was counted there. That is not a count of zero." % (folder, LOG_NAME))
            continue
        one = Counts()
        one.read(folder)
        total.add(one)
        print("Log: %s" % folder)
        print("\n".join(one.lines()))
    if total.logs > 1:
        print("All %d logs together" % total.logs)
        print("\n".join(total.lines()))
    if total.logs:
        print("A call that would have been held for two reasons is counted under each.")
        if total.untold:
            print(untold_note(total.untold, total.untold_held))
        print("Refusing was on for %d of these records, and the guard held %d of those calls." % (total.refusing, total.refused)
              if total.refusing
              else "Refusing was off for every one of these records, so the guard held none of these calls (claude-config#5091).")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
