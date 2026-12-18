#!/usr/bin/env bash
# The shared command reader (lib/shell-words.py) reads one long word in time linear in its length,
# and reads every text exactly as shlex does (claude-config#5301).
#
# shlex adds each character of a word to a string it holds, which copies the whole word each time,
# so reading one word took time growing with the square of its length: a command holding one word
# of 70,000 characters kept the payload write gate past its time limit. A text longer than
# LONG_TEXT is read by _LongWordLexer, shlex's own reading on a token that grows by pieces.
#
# THE PROPERTY: _LongWordLexer gives the tokens, the error, the position read to, the characters
# held back and the line count shlex gives, at every token of every text compared; the readers
# built on it (shell_tokens, first_word, shlex_split) answer for a long text what they answer with
# shlex reading it; and reading a word four times as long takes about four times as long.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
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

T="$(mktemp -d "${TMPDIR:-/tmp}/shell-words-long-word.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

echo "the command reader: one long word is read in linear time, and every text as shlex reads it (claude-config#5301)"

# One line for each check: "ok<TAB>description" or "FAIL<TAB>description<TAB>why".
python3 -B - "$SW" > "$T/rows.tsv" 2> "$T/err.txt" <<'PY'
import sys
sys.dont_write_bytecode = True
import importlib.util
import random
import shlex
import time

spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)


def row(ok, what, why=""):
    print(("ok\t%s" % what) if ok else ("FAIL\t%s\t%s" % (what, why)))


def walk(lexer):
    """Every step of a lexer: each token, its type, where the lexer has read to, what it holds
    back and its line count, then the error it raised or the end."""
    out = []
    while True:
        try:
            tok = lexer.get_token()
        except ValueError as e:
            out.append(("error", str(e), lexer.instream.tell(), lexer.lineno))
            return out
        out.append((tok, type(tok).__name__, lexer.instream.tell(),
                    "".join(getattr(lexer, "_pushback_chars", None) or ""), lexer.lineno))
        if tok is None:
            return out


def made(cls, text, punct, split_ws, commenters):
    lexer = cls(text, posix=True, punctuation_chars=punct)
    lexer.whitespace_split = split_ws
    lexer.commenters = commenters
    return lexer


def least_pair(short_of, long_of, n=3):
    # Short and long readings taken in turn, so a change in the Mac's load between them falls on
    # both sides alike rather than on the long side alone.
    shorts, longs = [], []
    for _ in range(n):
        shorts.append(short_of())
        longs.append(long_of())
    return min(shorts), min(longs)


def lex_time(text):
    def once():
        t0 = time.perf_counter()
        sw.shell_tokens(text)
        sw.first_word(text)
        return time.perf_counter() - t0
    return once


# Linear: four times the length takes about four times as long, read against the same reading of
# a quarter of the length in the same run, each the least of three. shlex's own reading of these
# took about 16 times as long, 2026-12-18 on the personal MacBook. Each is one word: a text of
# many short words was linear under shlex already.
def one_word(name, n):
    if name == "a quoted word":
        return "'" + "a" * (n - 2) + "'"
    unit = {"a plain word": "a", "a word of escaped blanks": "a\\ "}[name]
    return unit * (n // len(unit))


for name in ("a plain word", "a word of escaped blanks", "a quoted word"):
    small, big = least_pair(lex_time(one_word(name, 50000)), lex_time(one_word(name, 200000)))
    ratio = big / max(small, 1e-6)
    row(ratio < 8, "%s four times as long is read in about four times the time" % name,
        "%.0f ms for 50,000 characters and %.0f ms for 200,000, %.1f times" % (small * 1000, big * 1000, ratio))


missing = [name for name in ("_LongWordLexer", "shlex_lexer", "shlex_split", "LONG_TEXT") if not hasattr(sw, name)]
row(not missing, "the reader has a lexer for long words", "lib/shell-words.py has no " + ", ".join(missing))
if missing:
    sys.exit(0)

# Every character shlex treats apart from a word's own, in every state: quotes, the escape,
# whitespace, the punctuation characters, the comment start, a line break, and a character that
# is not ASCII.
ALPHABET = list("ab \t\n\r'\"\\#;|&()<>2$`=-/.*{}") + ["\u00e9", "\u65e5"]
rng = random.Random(5301)
texts = ["", " ", "a", "'", '"', "\\", "'a b'", '"a\\"b"', "a\\", "#c", "2>/dev/null x", "a;b&&c|d"]
texts += ["".join(rng.choice(ALPHABET) for _ in range(rng.randint(1, 40))) for _ in range(6000)]
steps, differ, first = 0, 0, None
for text in texts:
    for punct in (False, True):
        for split_ws in (False, True):
            for commenters in ("", "#"):
                want = walk(made(shlex.shlex, text, punct, split_ws, commenters))
                got = walk(made(sw._LongWordLexer, text, punct, split_ws, commenters))
                steps += len(want)
                if want != got:
                    differ += 1
                    first = first or (text, punct, split_ws, commenters, want, got)
row(differ == 0, "_LongWordLexer reads %d texts in 8 settings step for step as shlex does" % len(texts),
    "%d readings differ, the first %r" % (differ, first))
row(steps >= 150000, "and the comparison compared its steps", "only %d steps were compared" % steps)

# The readers built on the lexer, on texts long enough to be read by it, against the same readers
# with shlex reading every text.
longs = []
for n in (5000, 9000, 20000):
    for _ in range(12):
        longs.append("".join(rng.choice(ALPHABET) for _ in range(n)))
for unit in ("a", "'a b' ", '"a\\" b" ', "x=1 ", "2>/dev/null ", "a\\ "):
    longs.append((unit * (6000 // len(unit) + 1))[:6000])
longs.append("echo '" + "a" * 6000)
longs.append("a" * 6000 + " > out")


def answers(text):
    out = []
    for name, call in (("shell_tokens", lambda: sw.shell_tokens(text)),
                       ("shell_tokens #", lambda: sw.shell_tokens(text, commenters="#", partial=True)),
                       ("first_word", lambda: sw.first_word(text)),
                       ("shlex_split", lambda: sw.shlex_split(text))):
        try:
            got = call()
            out.append((name, got, [type(t).__name__ for t in got] if isinstance(got, list) else None))
        except ValueError as e:
            out.append((name, "error", str(e)))
    return out


with_long = [answers(t) for t in longs]
classes = set(type(sw.shlex_lexer(t)).__name__ for t in longs)
saved = sw.LONG_TEXT
sw.LONG_TEXT = 10 ** 9
with_shlex = [answers(t) for t in longs]
short_class = type(sw.shlex_lexer(longs[0])).__name__
sw.LONG_TEXT = saved
row(classes == {"_LongWordLexer"}, "a text longer than LONG_TEXT is read by _LongWordLexer", "read by %s" % sorted(classes))
row(short_class == "shlex", "a text no longer than LONG_TEXT is read by shlex itself", "read by %s" % short_class)
bad = [i for i, (a, b) in enumerate(zip(with_long, with_shlex)) if a != b]
row(not bad, "shell_tokens, first_word and shlex_split answer for %d long texts as they do with shlex reading them" % len(longs),
    "%d differ, the first at length %d" % (len(bad), len(longs[bad[0]]) if bad else 0))
errors = sum(1 for a in with_long for x in a if x[1] == "error")
row(errors >= 3, "and some of those texts were ones shlex refuses", "only %d refusals among them" % errors)

plain = []
for text in texts + longs:
    try:
        want = shlex.split(text, posix=True)
    except ValueError as e:
        want = ("error", str(e))
    try:
        got = sw.shlex_split(text)
    except ValueError as e:
        got = ("error", str(e))
    if want != got:
        plain.append(text)
row(not plain, "shlex_split answers as shlex.split does for %d texts" % len(texts + longs),
    "%d differ, the first %r" % (len(plain), plain[0][:60] if plain else ""))

PY
rc=$?
[ "$rc" -eq 0 ] || check "the comparison ran to its end" "python exited $rc: $(tail -3 "$T/err.txt" | tr '\n' ' ')"
rows=0
while IFS=$'\t' read -r verdict what why; do
  [ -n "$verdict" ] || continue
  rows=$((rows + 1))
  if [ "$verdict" = ok ]; then check "$what" ok; else check "$what" "$why"; fi
done < "$T/rows.tsv"
# A run that compared nothing must not read as a pass.
[ "$rows" -ge 11 ] || check "the comparison printed its rows" "only $rows rows of the 11 it makes"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
