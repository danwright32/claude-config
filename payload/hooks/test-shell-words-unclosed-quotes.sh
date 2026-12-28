#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SW="$DIR/lib/shell-words.py"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/unclosed-quotes.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

echo "the quoting pass reads many quotes that never close in linear time, and every text as before (claude-config#5395)"
printf 'load averages: %s\n' "$(sysctl -n vm.loadavg 2>/dev/null || uptime)"

python3 -B - "$SW" "$DIR/lib" > "$T/rows.tsv" 2> "$T/err.txt" <<'PY'
import importlib.util
import random
import subprocess
import sys
import time

sw_path = sys.argv[1]
sys.path.insert(0, sys.argv[2])
import wall_yardstick as wy
spec = importlib.util.spec_from_file_location("shell_words", sw_path)
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)

OLD_WALK = r'''
def _old_listed(s, gaps, listed):
    for gap in reversed(gaps):
        for a, b in reversed(_old_stretch_gaps(s, gap[0], gap[1]) if len(gap) == 3 else (gap,)):
            last = None
            for last in _QUOTING_LIST.finditer(s, a, b):
                pass
            if last is not None:
                return last.end() - last.start() > 1
    return listed


def _old_stretch_gaps(s, start, end):
    gaps, i, at, n = ([], start, start, len(s))
    while True:
        m = _QUOTING_NEXT.search(s, at, end)
        if m is None:
            break
        p = m.start()
        if s[p] == '#':
            if p and (not s[p - 1].isspace()) and (s[p - 1] not in _QUOTING_COMMENT_AFTER):
                at = p + 1
                continue
            j = s.find('\n', p)
            gaps.append((i, p))
            i = at = n if j < 0 else j
            continue
        w = p
        while w > i and (not s[w - 1].isspace()) and (s[w - 1] not in _QUOTING_ENDS):
            w -= 1
        gaps.append((i, w))
        i = at = _old_word_end(s, w, n, None)
    gaps.append((i, end))
    return gaps


_OLD_PAST_FLAT = re.compile('(?:[^\'"`$(){}\\\\]|\\$(?![\'{])|\\\\[\\s\\S])+')
_OLD_PAST_RUNS = {'"': re.compile('(?:[^"`$\\\\]|\\$(?![({])|\\\\[\\s\\S])+'), "$'": re.compile("(?:[^'\\\\]|\\\\[\\s\\S])+"),
                  '`': _OLD_PAST_FLAT, '(': _OLD_PAST_FLAT, '{': _OLD_PAST_FLAT}


def _old_past(s, i):
    n, stack = (len(s), [])
    while i < n:
        top = stack[-1] if stack else ''
        if top and top != "'":
            run = _OLD_PAST_RUNS[top].match(s, i)
            if run is not None:
                i = run.end()
                if i >= n:
                    break
        c = s[i]
        if top == "'":
            j = s.find("'", i)
            if j < 0:
                return n
            stack.pop()
            i = j + 1
        elif top == "$'":
            if c == '\\':
                i += 2
                continue
            if c == "'":
                stack.pop()
            i += 1
        elif c == '\\':
            i += 2
            continue
        elif top == '"':
            if c == '"':
                stack.pop()
            elif c == '`':
                stack.append('`')
            elif c == '$' and s[i + 1:i + 2] in ('(', '{'):
                stack.append(s[i + 1])
                i += 1
            i += 1
        else:
            if c == "'":
                stack.append("'")
            elif c == '"':
                stack.append('"')
            elif c == '`':
                if top == '`':
                    stack.pop()
                else:
                    stack.append('`')
            elif c == '$' and s[i + 1:i + 2] == "'":
                stack.append("$'")
                i += 1
            elif c == '$' and s[i + 1:i + 2] == '{':
                stack.append('{')
                i += 1
            elif c == '(':
                stack.append('(')
            elif c == ')' and top == '(':
                stack.pop()
            elif c == '}' and top == '{':
                stack.pop()
            i += 1
        if not stack:
            return i
    return n


def _old_word_end(s, j, n, probe):
    skip_one = _quoting_patterns()[0].match
    while j < n and (not s[j].isspace()) and (s[j] not in _QUOTING_ENDS):
        skip = skip_one(s, j)
        if skip is not None:
            j = skip.end()
            continue
        ch = s[j]
        if ch == '\\':
            j += 2
        elif ch in '\'"`' or (ch == '$' and s[j + 1:j + 2] in ("'", '{')):
            if probe is None:
                probe = s + '\n'
            k = _old_past(probe, j)
            j = k if j < k <= n else j + 1
        else:
            j += 1
    return min(j, n)


def _old_off_all(s):
    out, i, n, probe = ([], 0, len(s), s + '\n')
    gaps, listed = ([], False)
    stretch = _quoting_patterns()[1].match
    kept = 0
    at = 0
    while i < n:
        if at == i:
            passed = stretch(s, i).end()
            if passed > i:
                gaps.append((i, passed, None))
                i = at = passed
                if i >= n:
                    break
        m = _QUOTING_NEXT.search(s, at)
        if m is None:
            break
        p = m.start()
        if s[p] == '#':
            if p and (not s[p - 1].isspace()) and (s[p - 1] not in _QUOTING_COMMENT_AFTER):
                at = p + 1
                continue
            j = s.find('\n', p)
            j = n if j < 0 else j
            gaps.append((i, p))
            i = at = j
            continue
        w = p
        while w > i and (not s[w - 1].isspace()) and (s[w - 1] not in _QUOTING_ENDS):
            w -= 1
        gaps.append((i, w))
        made, run = (None, _QUOTING_PIECES.match(s, w))
        if run is not None and (run.end() == n or s[run.end()].isspace() or s[run.end()] in _QUOTING_ENDS):
            made = _quoting_plain(s, w, n)
        if made is not None:
            b = w
            while b > 0 and s[b - 1] in ' \t':
                b -= 1
            if s[max(0, b - 2):b] == '<<' or s[max(0, b - 3):b] == '<<-':
                made = None
        if made is not None:
            listed = _old_listed(s, gaps, listed)
            del gaps[:]
            if listed:
                made = None
        if made is not None:
            out.append(s[kept:w])
            out.append(made[0])
            kept = i = at = made[1]
            continue
        i = at = _old_word_end(s, w, n, probe)
    out.append(s[kept:])
    return ''.join(out)
'''
exec(compile(OLD_WALK, "old walk", "exec"), vars(sw))
old = sw._old_off_all


def row(ok, what, why=""):
    what = what.replace("\t", " ").replace("\n", " ")
    why = why.replace("\t", " ").replace("\n", "\\n")
    sys.stdout.write(("ok\t%s\n" % what) if ok else ("FAIL\t%s\t%s\n" % (what, why)))
    sys.stdout.flush()


SHAPES = ['"$( ', '"${', '"`', '`"', "$'${", '"}${(', '$( `""', "'x=('\"\"${", "${\\'`", '"$(\\ ']


def repeated(unit, n):
    return (unit * (n // len(unit) + 1))[:n]


got = old("g\\it push 'a b'")
row(got == "git push 'a b'", "R2 control: the old walk writes g\\it plain and leaves 'a b' as typed", "it gave %r" % got)

has_settled = hasattr(sw, "_QuotingEnds") and hasattr(sw._QuotingEnds, "settled") and hasattr(sw, "_QUOTING_BLOCK")
block = getattr(sw, "_QUOTING_BLOCK", None)
row(has_settled, "R1 the walk keeps where each string ends once one has run to the end (_QuotingEnds.settled)",
    "lib/shell-words.py has no _QuotingEnds.settled")

pieces = ["'", '"', "`", "$", "(", ")", "{", "}", "\\", " ", "a", "\n", "$(", "${", "$'", "\\'", '\\"', "'", '"', "`"]
rng = random.Random(5395)
apart, asked, never = [], 0, 0
if has_settled:
    for _ in range(6000):
        text = "".join(rng.choice(pieces) for _ in range(rng.randint(1, 50)))
        probe = text + "\n"
        places = [j for j in range(len(text)) if text[j] in "'\"`" or (text[j] == "$" and text[j + 1:j + 2] in ("'", "{"))]
        rng.shuffle(places)
        sw._QUOTING_BLOCK = rng.choice((1, 2, 3, 7, block))
        ends = sw._QuotingEnds(text)
        for j in places:
            asked += 1
            want = sw._past(probe, j)
            never += want == len(probe)
            got = ends.settled(j)
            if got != want:
                apart.append("%r at %d in blocks of %d: %d against %d" % (text, j, sw._QUOTING_BLOCK, got, want))
    sw._QUOTING_BLOCK = block
row(has_settled and not apart and asked >= 50000,
    "R2 _QuotingEnds.settled ends where _past ends at each of %d places of random texts, asked in a shuffled order, its stops kept in blocks of 1 to %s characters" % (asked, block),
    "; ".join(apart[:5]) if apart else "only %d places were asked" % asked)
row(has_settled and never * 5 >= asked and never * 5 <= asked * 4,
    "R2 control: among those places, strings that never close and strings that do both come up often",
    "%d of %d never close" % (never, asked))


def compare(texts, label):
    apart, changed = [], 0
    for text in texts:
        fast, slow = sw._quoting_off_all(text), old(text)
        changed += slow != text
        if fast != slow:
            apart.append("%r gives %r against %r" % (text[:80], fast[:80], slow[:80]))
    return apart, changed


settled_texts = [0]
if has_settled:
    real_settled = sw._QuotingEnds.settled

    def counting(self, j):
        if not getattr(self, "_counted", False):
            self._counted = True
            settled_texts[0] += 1
        return real_settled(self, j)

    sw._QuotingEnds.settled = counting

alphabet = ["a", "g", "=", "-", " ", "\t", "\n", "'", '"', "\\", "$", "(", ")", "{", "}", "`", ";", "|", "&", "<", ">",
            "#", "\u00a0", "x", "$(", "${", "$'", "<<", "\\\n", "''", '""', "x=(", "\\'", '\\"', "g\\it", "'a'b"]
for seed in (1, 2, 3, 4):
    rng = random.Random(5395 * 10 + seed)
    texts = ["".join(rng.choice(alphabet) for _ in range(rng.randint(1, 60))) for _ in range(25000)]
    before = settled_texts[0]
    if has_settled:
        sw._QUOTING_BLOCK = block if seed <= 2 else 5
    apart, changed = compare(texts, "random")
    if has_settled:
        sw._QUOTING_BLOCK = block
    row(not apart, "R2 the walk gives the old walk's text on 25,000 random texts of seed %d, its stops kept in blocks of %s characters" % (seed, block if seed <= 2 else 5),
        "; ".join(apart[:3]))
    row(changed > 100 and settled_texts[0] - before > 1000,
        "R2 control: of those, some hold a word written plain and some a string that never closes",
        "%d changed, %d read a string to the end" % (changed, settled_texts[0] - before))

rng = random.Random(53950)
texts = []
for _ in range(4000):
    unit = "".join(rng.choice(alphabet) for _ in range(rng.randint(1, 5)))
    body = repeated(unit, rng.randint(20, 400))
    texts.append(rng.choice(["", "g\\it ", "x=( ", "a'b' "]) + body + rng.choice(["", " g\\it", " a'b'", "'"]))
before = settled_texts[0]
apart, changed = compare(texts, "repeated")
row(not apart, "R2 the walk gives the old walk's text on 4,000 texts of one random piece repeated", "; ".join(apart[:3]))
row(changed > 100 and settled_texts[0] - before > 300,
    "R2 control: of those, some hold a word written plain and some a string that never closes",
    "%d changed, %d read a string to the end" % (changed, settled_texts[0] - before))

texts = [pre + repeated(unit, 1500) + post for unit in SHAPES for pre in ("", "g\\it ") for post in ("", " a'b'")]
if has_settled:
    sw._QUOTING_BLOCK = 64
apart, _ = compare(texts, "shapes")
if has_settled:
    sw._QUOTING_BLOCK = block
row(not apart, "R2 the walk gives the old walk's text on the %d shapes R1 times, 1,500 characters each, its stops kept in blocks of 64" % len(SHAPES),
    "; ".join(apart[:3]))

if has_settled:
    sw._QuotingEnds.settled = real_settled


def reading(text, name):
    t0 = time.perf_counter()
    wy.plant(name)
    sw._quoting_off_all(text)
    return time.perf_counter() - t0


for unit in SHAPES:
    small_text, big_text = repeated(unit, 4000), repeated(unit, 16000)
    shorts, longs = [], []
    started = wy.begin()
    stop_at = 2 * wy.factor(started[1])
    for taken in range(1, 21):
        shorts.append(reading(small_text, "quoting-4000"))
        longs.append(reading(big_text, "quoting-16000"))
        if longs[-1] > stop_at or (taken >= 5 and min(longs) < 8 * min(shorts)):
            break
    small, big = min(shorts), min(longs)
    ratio = big / max(small, 1e-6)
    quick, quick_said = wy.within(started, 2, what="R1 16,000 characters of %r" % unit, took=big)
    row(ratio < 8 and quick, "R1 %r repeated to 16,000 characters takes about four times what 4,000 take" % unit,
        "%.1f ms for 4,000 characters and %.1f ms for 16,000, %.1f times; the 16,000 %s" % (
            small * 1000, big * 1000, ratio, quick_said))

for unit, count in (('"$( ', 20000), ('"${', 30000)):
    code = ("import importlib.util,sys,time\n"
            "spec=importlib.util.spec_from_file_location('sw',sys.argv[1]);sw=importlib.util.module_from_spec(spec);spec.loader.exec_module(sw)\n"
            "t=time.perf_counter();sw._quoting_off_all(%r*%d);print('%%.3f'%%(time.perf_counter()-t))\n" % (unit, count))
    started = wy.begin("quoting-%d" % count)
    kill = wy.scaled(started, 20)
    try:
        done = subprocess.run([sys.executable, "-B", "-c", code, sw_path], capture_output=True, text=True, timeout=kill)
        quick, quick_said = wy.within(started, 10, kill, what="R1 %d repeats of %r" % (count, unit))
        ok = quick and bool(done.stdout.strip())
        why = "the reading took %s s; the whole run %s" % (done.stdout.strip(), quick_said) if done.stdout.strip() else "it gave no time: %s" % done.stderr[-300:]
    except subprocess.TimeoutExpired:
        ok, why = False, "still reading after %d s, 20 s of a quiet Mac's work scaled by this run's yardstick" % kill
    row(ok, "R1 %d repeats of %r (%d characters, the issue's measured text) are read, the whole run within 10 s of a quiet Mac's work" % (count, unit, count * len(unit)), why)
PY
rc=$?
grep '^SUITE-PART-UNMEASURED' "$T/err.txt" >&2
[ "$rc" -eq 0 ] || check "the comparison ran to its end" "python exited $rc: $(tail -3 "$T/err.txt" | tr '\n' ' ')"
rows=0
while IFS=$'\t' read -r verdict what why; do
  [ -n "$verdict" ] || continue
  rows=$((rows + 1))
  if [ "$verdict" = ok ]; then check "$what" ok; else check "$what" "$why"; fi
done < "$T/rows.tsv"
[ "$rows" -ge 27 ] || check "the comparison printed its rows" "only $rows rows of the 27 it makes"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
