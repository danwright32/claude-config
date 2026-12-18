#!/usr/bin/env bash
# The reader's pass that writes a word cut by quoting plain (lib/shell-words.py quoting_off,
# claude-config#5179) reads a long script without asking about each quoted word in Python
# (claude-config#5379).
#
# That pass runs over every text the reader cuts into commands, so every gate that reads a command
# pays for it, and the drafts gate pays for it on the whole of each script a command runs: about a
# twentieth of judging bash tests/test-claude-sync.sh when it first landed. Its walk now passes, in
# one regex match, the text up to the next word it must ask about: words with no quote, comments,
# and words it would leave as typed, quoted strings and substitutions one level deep included. It
# asks _quoting_plain only of a word whose pieces run to its end, and copies the text out only
# where it rewrites a word.
#
# What this suite holds (the pull request's "Must always be true"):
#   R1  the pass gives the same text as the walk it replaced, kept below as REFERENCE, on each
#       shell script under payload/hooks, tools/*.sh, tests/*.sh and claude-sync, and on random
#       texts made of the characters it reads, and the search for heredoc bodies finds what it
#       found before in each of those scripts, and _quoting_past ends where _past ends at every
#       place of random texts;
#   R2  a word ends at each character str.isspace() takes for a blank, a non-breaking space
#       among them, and at no other, as the walk ended it, both where the pass reads a blank in
#       its one match and where it reads one a character at a time;
#   R3  the pass asks _quoting_past (a quoted string read as _past reads it) and _quoting_plain at
#       most once for every 20 quotes and backslashes of claude-sync and every 100 of
#       tests/test-claude-sync.sh, where the walk it replaced asked each once in three or four.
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
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
# The comparison reads the repository's own scripts, so with no checkout there is nothing to compare
# against, said in the one shape the runner reads as NOT RUN.
if [ -z "$REPO" ] || [ ! -d "$REPO" ]; then
  printf 'SUITE-NOT-RUN %s\n' "needs the repository's scripts to compare against, and $DIR/.. is not the payload of a claude-config checkout"
  exit 2
fi

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/quoting-scan.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

echo "the quoting pass reads a long script in few steps (claude-config#5379)"

# One line for each check: "ok<TAB>description" or "FAIL<TAB>description<TAB>why".
python3 -B - "$SW" "$REPO" > "$T/rows.tsv" <<'PY'
import glob
import importlib.util
import os
import random
import re
import sys

sw_path, repo = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("shell_words", sw_path)
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)

# The walk as #5179 wrote it, a character at a time, run in the reader's own namespace: the answer
# the faster pass is held to.
REFERENCE = '''
_REFERENCE_NEXT = re.compile(r"['\\"\\\\]|(?:^|(?<=[\\s;|&()]))#")


def _reference_off_all(s):
    out, i, n, probe = [], 0, len(s), s + "\\n"
    gaps, listed = [], False
    while i < n:
        m = _REFERENCE_NEXT.search(s, i)
        if m is None:
            break
        p = m.start()
        if s[p] == "#":
            j = s.find("\\n", p)
            j = n if j < 0 else j
            out.append(s[i:j])
            gaps.append((i, p))
            i = j
            continue
        w = p
        while w > i and not s[w - 1].isspace() and s[w - 1] not in _QUOTING_ENDS:
            w -= 1
        out.append(s[i:w])
        b = w
        while b > 0 and s[b - 1] in " \\t":
            b -= 1
        heredoc = s[max(0, b - 2):b] == "<<" or s[max(0, b - 3):b] == "<<-"
        gaps.append((i, w))
        made = None if heredoc else _quoting_plain(s, w, n)
        if made is not None:
            listed = _quoting_listed(s, gaps, listed)
            del gaps[:]
            if listed:
                made = None
        if made is not None:
            out.append(made[0])
            i = made[1]
            continue
        j = w
        while j < n and not s[j].isspace() and s[j] not in _QUOTING_ENDS:
            ch = s[j]
            if ch == "\\\\":
                j += 2
            elif ch in "'\\"`" or (ch == "$" and s[j + 1:j + 2] in ("'", "{")):
                k = _past(probe, j)
                j = k if j < k <= n else j + 1
            else:
                j += 1
        j = min(j, n)
        out.append(s[w:j])
        i = j
    out.append(s[i:])
    return "".join(out)


def _reference_bodies(s, parts):
    n, own, opens, spans = len(s), [], [], []
    for p in parts:
        at, end = p["start"], p["end"]
        if not 0 <= at <= end <= n:
            return None
        spans.append((at, end))
        for inner in sorted(p["inner"]):
            if not at <= inner[0] <= inner[1] <= end:
                return None
            if inner[0] > at:
                own.append((at, inner[0]))
            at = inner[1]
        if end > at:
            own.append((at, end))
        opens.extend(o[0] for o in p["openers"])
    own.sort()
    opens.sort()
    spans.sort()
    bodies, at, k, waiting = [], 0, 0, []
    for start, end in own + [(n, n)]:
        if start < at:
            if end > at:
                return None
            continue
        line_break = s.find("\\n", at, start) if waiting else -1
        if line_break >= 0:
            j = line_break
            for opened in waiting:
                opener = heredoc_opener(s, opened)
                if not opener:
                    return None
                closing = heredoc_close(s, j, opener[0], opener[1], opener[2])[0]
                if not closing:
                    j = None
                    break
                j = closing.end()
            waiting = []
            if j is not None:
                runs, covered = [], line_break
                for a, b in spans:
                    if a >= j:
                        break
                    if a < covered:
                        continue
                    if b > j:
                        return None
                    runs.append((a, b))
                    covered = b
                bodies.append((line_break, j, runs))
                while k < len(opens) and opens[k] < j:
                    k += 1
                at = j
                if start < at:
                    if end > at:
                        return None
                    continue
        while k < len(opens) and opens[k] < end:
            waiting.append(opens[k])
            k += 1
        at = end
    return bodies
'''
exec(compile(REFERENCE, "reference", "exec"), vars(sw))
reference = sw._reference_off_all


def row(what, why=""):
    what = what.replace("\t", " ").replace("\n", " ")
    why = why.replace("\t", " ").replace("\n", "\\n")
    sys.stdout.write(("FAIL\t%s\t%s\n" % (what, why)) if why else ("ok\t%s\n" % what))


def read(path):
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        return f.read()


def apart_at(a, b):
    at = next(i for i, (x, y) in enumerate(zip(a + "\0", b + "\0")) if x != y)
    return at, a[at:at + 40], b[at:at + 40]


# A control first: the reference is the walk, so it rewrites what the walk rewrites.
row("R1 control: the reference writes g\\it plain and leaves 'a b' as typed",
    "" if reference("g\\it push 'a b'") == "git push 'a b'" else "it gave %r" % reference("g\\it push 'a b'"))

# R1 on the repository's own scripts: every one a gate can be asked to judge.
paths = sorted(set(glob.glob(os.path.join(repo, "payload", "hooks", "**", "*.sh"), recursive=True)
                   + glob.glob(os.path.join(repo, "tools", "*.sh")) + glob.glob(os.path.join(repo, "tests", "*.sh"))
                   + [os.path.join(repo, "claude-sync")]))
apart, rewritten = [], 0
for path in paths:
    text = read(path)
    fast, slow = sw._quoting_off_all(text), reference(text)
    rewritten += slow != text
    if fast != slow:
        apart.append("%s at %d: %r against %r" % ((os.path.relpath(path, repo),) + apart_at(fast, slow)))
row("R1 the pass gives the walk's text on each of the %d shell scripts the repository holds" % len(paths),
    "; ".join(apart[:5]) if apart else "" if len(paths) >= 300 else "only %d scripts were found under %s" % (len(paths), repo))
row("R1 control: some of those scripts hold a word the walk writes plain", "" if rewritten else "none of them changed")

# R1 for the bodies: where the heredoc bodies of each of those scripts are, from the parts the
# reading gives, is what the search for them as #5359 wrote it found.
apart, found_bodies, asked_bodies = [], 0, 0
for path in paths:
    text = read(path)
    if "<<" not in text:
        continue
    found = []
    try:
        sw.commands(text, "", parts=found)
    except sw.Unreadable:
        continue
    asked_bodies += 1
    fast, slow = sw._quoting_bodies(text, found), sw._reference_bodies(text, found)
    found_bodies += len(slow or ())
    if fast != slow:
        apart.append("%s: %d bodies against %d" % (os.path.relpath(path, repo), len(fast or ()), len(slow or ())))
row("R1 the search for heredoc bodies finds what it found before in each of the %d scripts that hold one" % asked_bodies,
    "; ".join(apart[:5]) if apart else "" if asked_bodies >= 100 and found_bodies >= 1000 else
    "only %d scripts read and %d bodies found" % (asked_bodies, found_bodies))

# R1 on random texts made of the characters the pass reads, so every shape is met at every place.
# Pieces of more than one character (a substitution's opener, a joined line, an empty string, a
# list's opener) come up often enough here to sit inside one another, and a # inside a word in front
# of a backquote is what a stretch read in one match gets wrong if it reads past where the walk does.
alphabet = ["a", "g", "=", "-", " ", "\t", "\n", "'", '"', "\\", "$", "(", ")", "{", "}", "`", ";", "|", "&", "<", ">",
            "#", "\u00a0", "\x1c", "\u2003", "x", "%", ":", "/", "$(", "${", "$'", "<<", "\\\n", "''", '""', "x=("]
rng = random.Random(5379)
apart, rewritten = [], 0
for _ in range(100000):
    text = "".join(rng.choice(alphabet) for _ in range(rng.randint(1, 40)))
    fast, slow = sw._quoting_off_all(text), reference(text)
    rewritten += slow != text
    if fast != slow:
        apart.append("%r gives %r against %r" % (text, fast, slow))
row("R1 the pass gives the walk's text on 100,000 random texts", "; ".join(apart[:5]))
row("R1 control: some random texts hold a word the walk writes plain", "" if rewritten > 100 else "only %d changed" % rewritten)

# R1 for the quoted strings the pass reads: _quoting_past, which passes a run of characters that opens
# and closes nothing in one match (#5387), ends where _past ends at every place of random texts made
# of the characters either reads, not only at the places the pass asks it about.
pieces = ["'", '"', "`", "$", "(", ")", "{", "}", "\\", " ", "a", "\n", ";", "x", "$(", "${", "$'", "\\'", '\\"']
rng = random.Random(5387)
apart, asked = [], 0
for _ in range(6000):
    text = "".join(rng.choice(pieces) for _ in range(rng.randint(0, 30)))
    for i in range(len(text) + 1):
        asked += 1
        if sw._quoting_past(text, i) != sw._past(text, i):
            apart.append("%r at %d: %d against %d" % (text, i, sw._quoting_past(text, i), sw._past(text, i)))
row("R1 _quoting_past ends where _past ends at each of %d places in random texts" % asked,
    "; ".join(apart[:5]) if apart else "" if asked >= 50000 else "only %d places were asked" % asked)

# R2: the walk ends a word at a character str.isspace() takes for a blank, and at no other: a
# non-breaking space ends one. Each character up to U+30FF, every blank among them, stands
# between two words in places the pass reads in its one match and in places it asks about,
# and the pass must give the walk's text for each.
# An assignment the walk asks about and leaves as typed is passed a piece at a time after it, so
# the last form reads the blank there, where the others read it in the one match.
templates = ["g\\it%sx", "x%s'a'b", "\"a b\"%s'a'b", "y=1%s\\gx", "`#a`%s'a'b", "a=\"b\"%s'a'b"]
apart, ended = [], 0
for c in map(chr, range(0x3100)):
    for form in templates:
        text = form % c
        fast, slow = sw._quoting_off_all(text), reference(text)
        ended += c.isspace() and slow != text
        if fast != slow:
            apart.append("%r gives %r against %r" % (text, fast, slow))
blanks = [c for c in map(chr, range(0x110000)) if c.isspace() != bool(re.match(r"\s", c))]
row("R2 a word ends at each character str.isspace() takes for a blank and at no other, as the walk ended it",
    "; ".join(apart[:5]) if apart else "\\s and str.isspace() part on %r" % blanks[:5] if blanks else
    "" if ended >= len(templates) * sum(1 for c in map(chr, range(0x3100)) if c.isspace()) - 5 else
    "the walk wrote only %d of those texts plain, so the blanks were not what ended their words" % ended)

# R3: the cost, in the two things the walk did for each quoted word in Python. Over the 92,998
# quotes and backslashes of tests/test-claude-sync.sh the walk this replaced asked _past 23,840 times
# and _quoting_plain 26,049, and this pass 165 and 258; over claude-sync's 33,901 this pass asks 363
# and 559. Each text's bound sits a few times over what the pass asks, so a change that loses most
# of it fails, and a script that grows has room.
# The pass reads a quoted string with _quoting_past, which gives what _past gives (R1 above), so that
# is the one counted.
real = {name: getattr(sw, name) for name in ("_quoting_past", "_quoting_plain")}
for label, path, per in (("claude-sync", "claude-sync", 20),
                         ("tests/test-claude-sync.sh", "tests/test-claude-sync.sh", 100)):
    text = read(os.path.join(repo, path))
    asked = {name: 0 for name in real}

    def counting(name):
        def call(*args):
            asked[name] += 1
            return real[name](*args)
        return call

    for name in real:
        setattr(sw, name, counting(name))
    try:
        sw._quoting_off_all(text)
    finally:
        for name in real:
            setattr(sw, name, real[name])
    words = len(re.findall(r"['\"\\]", text))
    for name in real:
        row("R3 over %s the pass asks %s at most once for every %d of the %d quotes and backslashes it holds" % (label, name, per, words),
            "" if words >= 10000 and asked[name] * per <= words else "it asked %d times" % asked[name])
PY
py_rc=$?
[ "$py_rc" -eq 0 ] || check "the comparison ran" "python3 exited $py_rc"

while IFS=$'\t' read -r verdict what why; do
  if [ "$verdict" = ok ]; then check "$what" ok; else check "$what" "$why"; fi
done < "$T/rows.tsv"

# A run that compared nothing must not read as a pass.
[ "$pass" -ge 12 ] || check "the comparison checked its rows" "only $pass checks passed, of the 12 the suite makes"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
