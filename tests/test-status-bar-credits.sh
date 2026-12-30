#!/bin/bash
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
python3 -I -B - "$ROOT/payload/mods/status-bar/credits.py" <<'PY'
import importlib.util
import sys

passed = failed = 0


def check(name, got, want):
    global passed, failed
    if got == want:
        passed += 1
    else:
        failed += 1
        print("FAIL: %s: got %r, wanted %r" % (name, got, want))


def finish():
    print("passed: %d, failed: %d" % (passed, failed))
    print("SUITE-RESULT passed=%d failed=%d" % (passed, failed))
    sys.exit(1 if failed or not passed else 0)


try:
    spec = importlib.util.spec_from_file_location("credits", sys.argv[1])
    credits = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(credits)
except Exception as err:
    check("credits.py loads", repr(err), "loaded")
    finish()

HOUR = 3600
T = 2_000_000_000
RESET = T + 3 * HOUR
WEEK = T + 60 * HOUR


class Session:
    def __init__(self, account="A"):
        self.state, self.account = None, account

    def see(self, at, five=None, week=None, answers=()):
        limits = {}
        if five is not None:
            limits["five_hour"] = five if isinstance(five, tuple) else (five, RESET)
        if week is not None:
            limits["seven_day"] = week if isinstance(week, tuple) else (week, WEEK)
        self.state = credits.judge(self.state, at, self.account, limits, list(answers))
        return self.state["since"]


s = Session()
check("under the limit, answers start nothing", s.see(T, 99, 50, [("a", T), ("b", T), ("c", T)]), None)
check("the reading that first shows 100 starts nothing, whatever was answered before it", s.see(T + 10, 100, 50, [("d", T + 5), ("e", T + 6)]), None)
check("an answer already seen then is not one since", s.see(T + 20, 100, 50, [("e", T + 15)]), None)
check("one answer since is not enough", s.see(T + 30, 100, 50, [("f", T + 25)]), None)
check("the same answer written in more rows is still one", s.see(T + 35, 100, 50, [("f", T + 26), ("f", T + 27)]), None)
check("the second answer since starts it, from the first", s.see(T + 40, 100, 50, [("g", T + 39)]), T + 25)
check("it holds while the figure does", s.see(T + 900, 100, 50), T + 25)
check("the figure dropping clears it", s.see(T + 1000, 40, 50), None)
check("and a figure back at 100 needs two new answers", s.see(T + 1100, 100, 50, [("h", T + 1090)]), None)

s = Session()
s.see(T, 100, 50)
check("a figure over 100 counts as full", s.see(T + 10, 107, 50, [("a", T + 1), ("b", T + 2)]), T + 1)
check("the window resetting clears it, though the figure held still says 100", s.see(RESET, 107, 50), None)

s = Session()
s.see(T, 99.6, 50)
check("99.6 is not a passed limit", s.see(T + 10, 99.6, 50, [("a", T + 1), ("b", T + 2)]), None)

s = Session()
s.see(T, 30, 100)
check("a full week alone starts it", s.see(T + 10, 30, 100, [("a", T + 1), ("b", T + 2)]), T + 1)
check("and holds past the 5 hour reset", s.see(RESET + 1, (30, RESET), 100), T + 1)
check("until the week resets", s.see(WEEK, (30, RESET), 100), None)

s = Session()
s.see(T, 100, 100)
s.see(T + 10, 100, 100, [("a", T + 1), ("b", T + 2)])
check("with both full, the 5 hour one dropping leaves the week's notice", s.see(T + 20, 10, 100), T + 1)

s = Session()
s.see(T, 100, 50)
s.see(T + 10, 100, 50, [("a", T + 1), ("b", T + 2)])
check("no figures at all clears it, never held on a figure nobody gave", s.see(T + 20), None)

s = Session()
s.see(T, 100, 50)
s.see(T + 10, 100, 50, [("a", T + 1), ("b", T + 2)])
s.account = "B"
check("a switch clears it", s.see(T + 20, 100, 50), None)
check("the old account's 100 starts nothing under the new one", s.see(T + 30, 100, 50, [("c", T + 21), ("d", T + 22), ("e", T + 23)]), None)
check("nor when its reset is read a second apart", s.see(T + 31, (100, RESET + 1), 50, [("f", T + 31), ("g", T + 31)]), None)
own = (100, RESET + 1800)
s.see(T + 40, own, 50)
check("the new account's own 100 does", s.see(T + 50, own, 50, [("h", T + 41), ("i", T + 42)]), T + 41)
s.account = "A"
check("back on the first account, the second one's 100 starts nothing", s.see(T + 60, own, 50, [("j", T + 55), ("k", T + 56)]), None)
s.see(T + 70, 100, 50)
check("and the first one's own 100 is its own again", s.see(T + 80, 100, 50, [("l", T + 71), ("m", T + 72)]), T + 71)

s = Session()
s.see(T, 99, 50)
s.account = "B"
check("a reset held under 100 before the switch is the old account's too", s.see(T + 10, 100, 50), None)
check("so it starts nothing once it reads 100", s.see(T + 20, 100, 50, [("a", T + 11), ("b", T + 12)]), None)

s = Session()
s.see(T, 30, 50)
s.see(T + 10, own, 50)
s.account = "B"
s.see(T + 20, own, 50)
check("a reset that moved before its time came with a switch not yet heard of, so it is not the old account's", s.see(T + 30, own, 50, [("a", T + 21), ("b", T + 22)]), T + 21)

s = Session("")
s.see(T, 100, 50)
s.see(T + 5, 100, 50, [("a", T + 1), ("b", T + 2)])
s.account = "B"
check("an account that could not be read before is no switch", s.see(T + 10, 100, 50), T + 1)
s.account = ""
check("nor is one that cannot be read now", s.see(T + 20, 100, 50), T + 1)
s.account = "C"
check("and the account known before it is still the one compared", s.see(T + 30, 100, 50), None)

s = Session()
s.see(T, (100, None), 50)
check("a 100 with no reset time still counts", s.see(T + 10, (100, None), 50, [("a", T + 1), ("b", T + 2)]), T + 1)

before = credits.judge(None, T, "A", {"five_hour": (100, RESET)}, [])
kept = repr(before)
credits.judge(before, T + 10, "B", {"five_hour": (100, RESET)}, [("a", T + 1)])
check("the rule changes nothing it is given", repr(before), kept)

DEC_3_104_PM_ET = 1_796_321_040
check("the wording names the start in ET", credits.wording(DEC_3_104_PM_ET, DEC_3_104_PM_ET + 1500), "Likely on usage credits since 1:04 PM ET")
check("a start on an earlier day names the day", credits.wording(DEC_3_104_PM_ET, DEC_3_104_PM_ET + 86400), "Likely on usage credits since Dec 3, 1:04 PM ET")
finish()
PY
exit $?
