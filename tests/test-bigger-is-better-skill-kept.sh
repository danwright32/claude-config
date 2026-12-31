#!/usr/bin/env bash
# Dan's own bigger-is-better skill keeps every instruction it had before its shared parts were
# marked for the team's copy (claude-config#4692, R5).
#
# tests/fixtures/bigger-is-better-skill-before-4692.md is that skill as it stood, proved here to be
# the very file by its git blob id. It is cut into units (a heading, a paragraph, a list item, a
# code block), and every unit must still stand in payload/skills/bigger-is-better, SKILL.md with each
# part moved beside it put back at its pointer (claude-config#6130), word for word, or be listed in tests/fixtures/bigger-is-better-skill-reworded.txt with the text that now
# carries it, each piece of which must stand in the skill. A rewording is therefore a line in a diff
# a reviewer reads, never a silent loss. An entry whose old unit is gone from the frozen file, or
# that still stands word for word, is stale and refused, so the list cannot grow cover for nothing.
#
# The check is seen to fail here on every run: the same comparison against the skill with one
# sentence taken out must refuse it.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

BEFORE="$ROOT/tests/fixtures/bigger-is-better-skill-before-4692.md"
BEFORE_BLOB="c699522c42d12ccae59a5607fa0ab26d1f7c3b38"
REWORDED="$ROOT/tests/fixtures/bigger-is-better-skill-reworded.txt"
pass=0; fail=0
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); echo "ok: $name"; else fail=$((fail + 1)); echo "FAIL: $name"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-skill-kept.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SKILL="$WORK/whole.md"
python3 "$ROOT/payload/hooks/lib/skill-audit.py" whole "$ROOT/payload/skills/bigger-is-better" > "$SKILL"; rc=$?
check "the skill is put back together with the parts moved to files beside it" test "$rc" -eq 0

cat > "$WORK/kept.py" <<'PY'
import re, sys

def units(text):
    """Headings, paragraphs, list items and code blocks, each with its whitespace flattened."""
    out, cur, fence = [], [], None
    def flush():
        if cur:
            out.append(" ".join(" ".join(cur).split()))
            cur.clear()
    for line in text.splitlines():
        if fence is not None:
            fence.append(line)
            if line.startswith("```"):
                out.append("\n".join(fence))
                fence = None
            continue
        if line.startswith("```"):
            flush()
            fence = [line]
            continue
        stripped = line.strip()
        if not stripped or stripped.startswith("<!--"):
            flush()
            continue
        if re.match(r"^(#+ |\s*- |\s*\d+\. )", line) or stripped == "---":
            flush()
        cur.append(stripped)
        if line.startswith("#"):
            flush()
    flush()
    return out

def read_reworded(path):
    entries, old = [], None
    for raw in open(path, encoding="utf-8").read().splitlines():
        if raw.startswith("OLD "):
            old = [raw[4:], []]
            entries.append(old)
        elif raw.startswith("NEW ") and old is not None:
            old[1].append(raw[4:])
    return entries

before, skill, reworded = sys.argv[1], sys.argv[2], sys.argv[3]
old_text = open(before, encoding="utf-8").read()
new_text = open(skill, encoding="utf-8").read()
new_flat = " ".join(new_text.split())
new_units = set(units(new_text))
entries = read_reworded(reworded)
by_old = {o: n for o, n in entries}
old_units = units(old_text)
problems = []
for u in old_units:
    flat = " ".join(u.split())
    if u in new_units or flat in new_flat:
        continue
    if flat in by_old:
        lost = [n for n in by_old[flat] if n not in new_flat]
        if not by_old[flat]:
            problems.append("reworded with nothing in its place: " + flat[:160])
        for n in lost:
            problems.append("reworded to text the skill does not hold: " + n[:160])
        continue
    problems.append("lost: " + flat[:200])
old_flat_units = {" ".join(u.split()) for u in old_units}
for o, _ in entries:
    if o not in old_flat_units:
        problems.append("a reworded entry names no unit of the old skill: " + o[:160])
    elif o in new_flat:
        problems.append("a reworded entry for a unit that still stands word for word: " + o[:160])
for p in problems:
    print(p)
sys.exit(1 if problems else 0)
PY

check "the frozen skill is the very file as it stood before (blob $BEFORE_BLOB)" \
  test "$(git hash-object "$BEFORE" 2>/dev/null)" = "$BEFORE_BLOB"
check "the list of reworded units exists" test -f "$REWORDED"
[ -f "$REWORDED" ] || : > "$WORK/empty.txt"
LIST="$REWORDED"; [ -f "$LIST" ] || LIST="$WORK/empty.txt"

out="$(python3 "$WORK/kept.py" "$BEFORE" "$SKILL" "$LIST" 2>&1)"; rc=$?
check "R5: every instruction of the skill as it stood is still in Dan's skill, word for word or as listed" test "$rc" -eq 0
[ "$rc" -eq 0 ] || printf '%s\n' "$out" | sed -n '1,30p' | cut -c1-300 | sed 's/^/    /'

# Seen to fail: the same check on the skill with one instruction taken out refuses it.
sed 's/Never invent a$/Always invent a/' "$SKILL" > "$WORK/cut.md"
check "control: the cut copy differs from the skill" test -n "$(cmp "$SKILL" "$WORK/cut.md" 2>&1)"
out="$(python3 "$WORK/kept.py" "$BEFORE" "$WORK/cut.md" "$LIST" 2>&1)"; rc=$?
check "control: a skill with one instruction changed is refused, and the change is named" \
  test "$rc" -ne 0 -a -n "$(grep -F 'ceiling, say so and give the basis' <<< "$out")"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
