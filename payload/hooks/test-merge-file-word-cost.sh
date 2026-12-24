#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$HOOK_DIR/lib/merge-file-word-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-file-word-harness.sh is missing, so there is no world of scripts and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh"
mfw_world

echo "merge-file-word: reading the other ways costs a bounded amount of reading, however the line nests (#5403)"

cat > "$WORK/read-again-cost.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
READINGS_MORE_AT_MOST, READ_AGAIN_AT_MOST, RECORDS_TIMES_AT_MOST = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
FIVE = "${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)}"
LINE_JOINED = "${y:-=\\\n(echo ok)}"


class TooMuch(BaseException):
    pass


def quoted(text):
    return "'" + text.replace("'", "'\\''") + "'"


def nested(depth):
    text = ": " + FIVE
    for _ in range(depth - 1):
        text = ": " + FIVE + "; eval " + quoted(text)
    return text


def places(depth, innermost="a", opens="${a%d:-=(: ", closes=")}"):
    return ": " + "".join(opens % nth for nth in range(depth)) + innermost + closes * depth


def eval_strings(count):
    return "; ".join("eval " + quoted(": ${a%d:-=(a)}" % nth) for nth in range(count))


def escaped_a_level(commands):
    text = ": ${a:-=(a)}; " + "echo aaaa; " * commands + "echo ok"
    for level in range(5):
        text = ": \\${b%d:-=(b)}; eval %s" % (level, quoted(text))
    return text


CASES = [
    ("five places", ": " + FIVE + "; echo ok"),
    ("six places", ": " + FIVE + " ${f:-=(f)}; echo ok"),
    ("five places and 270 commands", ": " + FIVE + "; " + "echo aaaa; " * 270 + "echo ok"),
    ("five places, a shell fed by a pipe and 270 commands", ": " + FIVE + "; echo true | bash; " + "echo {a,b}; " * 270 + "echo ok"),
    ("five places and 2,000 commands", ": " + FIVE + "; " + "echo aaaa; " * 2000 + "echo ok"),
    ("five places and 20,000 commands", ": " + FIVE + "; " + "echo aaaa; " * 20000 + "echo ok"),
    ("five places and a 500 KB word", ": " + FIVE + "; echo " + "a" * 500000),
    ("five places, then 20 eval strings of five", ": " + FIVE + "; " + "; ".join("eval " + quoted(": " + FIVE) for _ in range(20))),
    ("five places, then 200 eval strings of five", ": " + FIVE + "; " + "; ".join("eval " + quoted(": " + FIVE) for _ in range(200))),
    ("five places, then 20 heredocs of five fed to zsh", ": " + FIVE + "\n" + "\n".join("zsh <<'EOF'\n: " + FIVE + "\nEOF" for _ in range(20))),
    ("five places with five escaped ones in an eval string", ": " + FIVE + '; eval ": ' + FIVE.replace("$", "\\$") + '"'),
    ("five places and one split by a line join", ": " + FIVE + "; : ${z:-=\\\n(z)}"),
    ("eval 3 deep, five places a level", nested(3)),
    ("eval 4 deep, five places a level", nested(4)),
    ("eval 5 deep, five places a level", nested(5)),
    ("eval 6 deep, five places a level", nested(6)),
    ("eval 3 deep, then 2,000 commands", nested(3) + "; " + "echo aaaa; " * 2000 + "echo ok"),
    ("one place in each of 200 eval strings", "; ".join("eval " + quoted(": ${a:-=(a)} %d" % nth) for nth in range(200))),
    ("600 places nested one inside the next", places(600)),
    ("2,000 places nested one inside the next", places(2000)),
    ("600 places nested, a shell handed each", places(600, opens="bash ${a%d:-=(: ")),
    ("600 assigned places nested", places(600, opens="x%d==(: ", closes=")")),
    ("600 places nested with a merge innermost", places(600, "a; gh pr merge 7 --squash")),
    ("100 eval strings of one place, then a place split by a line join", eval_strings(100) + "; cat " + LINE_JOINED, 222),
    ("a place, an escaped place, one split by a line join and 2,400 commands",
     ": ${a:-=(a)} \\${b:-=(b)} " + LINE_JOINED + "; " + "echo aaaa; " * 2400 + "echo ok", 26),
    ("eval 5 deep, an escaped place a level, 2,000 commands inside", escaped_a_level(2000)),
]
read, stop_at = [0], [None]


def counting(reader):
    def reads(s, *asked, **given):
        read[0] += len(s)
        if stop_at[0] is not None and read[0] > stop_at[0]:
            raise TooMuch()
        return reader(s, *asked, **given)
    return reads


sw.commands = sw._commands_read = counting(sw._commands_read)
sw.crude_commands = counting(sw.crude_commands)
other_ways = getattr(sw, "_read_the_other_ways", None)
over, worst, crude, heavy, heaviest = [], (0, ""), 0, [], (0, "")


def letters(records):
    return sum(len(record[1]) for record in records)


for name, text, *more_records_at_most in CASES:
    read_too_much = len(over)
    for asks in (sw.read, sw.every_command, sw.read_crudely):
        sw._read_the_other_ways = lambda *asked, **given: []
        read[0], stop_at[0] = 0, None
        asks(text)
        one_way = read[0]
        if other_ways is not None:
            sw._read_the_other_ways = other_ways
        else:
            del sw._read_the_other_ways
        allowed = one_way + len(text) + READINGS_MORE_AT_MOST * one_way + READ_AGAIN_AT_MOST
        read[0], stop_at[0] = 0, allowed
        try:
            answer = asks(text)
        except TooMuch:
            over.append("%s by %s" % (name, asks.__name__))
            continue
        crude += asks is sw.read_crudely and bool(answer)
        worst = max(worst, (round(100 * read[0] / allowed), name))
    if len(over) > read_too_much:
        continue
    stop_at[0] = None
    sw._read_the_other_ways = lambda *asked, **given: []
    one_way = sw.every_command(text)
    if other_ways is not None:
        sw._read_the_other_ways = other_ways
    else:
        del sw._read_the_other_ways
    every = sw.every_command(text)
    allowed = RECORDS_TIMES_AT_MOST * (letters(one_way) + len(text))
    if letters(every) > allowed:
        heavy.append("%s holds %d characters in its records, over %d" % (name, letters(every), allowed))
    elif more_records_at_most and len(every) - len(one_way) > more_records_at_most[0]:
        heavy.append("%s gives %d records more than its one reading, over %d" % (name, len(every) - len(one_way), more_records_at_most[0]))
    heaviest = max(heaviest, (round(100 * letters(every) / allowed), name))
held = not over and not heavy and crude >= 10 and not sw.read_crudely(CASES[0][1])
print("%s: %d lines built to be read many ways, each asked 3 ways and read with at most %d times its one reading (the two readings a shell may make, four readings of a text each, and the first once more) and %d characters (the other ways) more than its one reading and one crude cut take; %d read more (%s); the most was %d%% of what is allowed (%s); %d of the lines are said to be read crudely; the records of each hold at most %d times the characters of its one reading's records and the line, and a line that says how many records its other readings may add adds no more; %d hold more (%s); the most was %d%% of what is allowed (%s)"
      % ("the cost is bounded" if held else "NOT HELD", len(CASES), READINGS_MORE_AT_MOST, READ_AGAIN_AT_MOST, len(over), ", ".join(over) or "none", worst[0], worst[1], crude,
         RECORDS_TIMES_AT_MOST, len(heavy), "; ".join(heavy) or "none", heaviest[0], heaviest[1]))
PY
out="$(python3 -B "$WORK/read-again-cost.py" "$HOOK_DIR/lib/shell-words.py" 9 400000 6 2>&1)"
if holds "$out" "the cost is bounded"; then pass; else fail "a line can be built that a gate reads many times over: $out"; fi
echo "  $out"


mpr_harness_result
