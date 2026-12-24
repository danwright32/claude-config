#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
_suite_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_suite_root/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$_suite_root/tests/claude-sync-suite-alone.sh" || {
  echo "FAIL: $(basename "$0"): tests/claude-sync-suite-alone.sh is missing, so this suite cannot run its checks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SCRIPT="$_suite_root/claude-sync"
export SCRIPT

section "== the lessons index is one file per section, and with no core list every one of them loads (claude-config#473) =="
# LESSONS-INDEX.md reached 100,899 characters over 702 lessons and grew about 1,130 a day, so it
# was about a month from the 140,000 byte budget in hooks/test-rule-file-budget.sh and not long
# after that from the platform's own 150,000 character banner. Both limits are PER FILE, so the
# index is rendered as one file per section of LESSONS.md, each imported by CLAUDE.md, and every
# lesson still loads into every session. Nothing here saves tokens; it removes the deadline
# without any rule stopping arriving.
SPH="$WORK/splitindex-home"; SPR="$WORK/splitindex-repo"
mkdir -p "$SPH" "$SPR/payload"
echo '{"hooks":{}}' > "$SPH/settings.json"
printf '# rules\n@LESSONS-INDEX.md\n' > "$SPH/CLAUDE.md"
cat > "$SPH/LESSONS.md" <<'SPLESSONS'
# Build-time lessons

## Proof over green

- **L1. A guard is only real once it has been seen to fail.** Mocked guards sit green.
  (someproject#11)

## Data safety

- **L2. Never destroy good state before its replacement exists.** Write to temp and rename.
  (someproject#12)

## Cross-system reliability

- **L3. One timezone, one date helper.** Two of either is a bug nobody can see.
  (someproject#13)
SPLESSONS
out_sp="$(CLAUDE_HOME="$SPH" SYNC_REPO="$SPR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1)"
dbg "#473 the first push said: $out_sp"

# ONE FILE PER SECTION, in the place a session loads it and in the payload that travels.
check "#473 a section becomes a file where the session loads it" \
  "[ -f '$SPH/LESSONS-INDEX-proof-over-green.md' ] && [ -f '$SPH/LESSONS-INDEX-data-safety.md' ] && [ -f '$SPH/LESSONS-INDEX-cross-system-reliability.md' ]"
check "#473 and every one of them travels to the other Mac" \
  "[ -f '$SPR/payload/LESSONS-INDEX-proof-over-green.md' ] && [ -f '$SPR/payload/LESSONS-INDEX-data-safety.md' ] && [ -f '$SPR/payload/LESSONS-INDEX-cross-system-reliability.md' ]"
# The one file that used to hold everything is gone, on both sides: kept, it would be a second
# copy of every rule that nothing imports, so nothing keeps it current on the other Mac.
check "#473 the single index file is not left behind" \
  "[ ! -f '$SPH/LESSONS-INDEX.md' ] && [ ! -f '$SPR/payload/LESSONS-INDEX.md' ]"

# The imports are DERIVED from the sections rather than maintained by hand beside them (L41), and
# the retired import goes with the retired file or every session dies on a dangling reference.
# Which files are imported is no longer "every one of them, always": since Dan reversed that on
# 2026-09-24 (#565), a session loads the lessons core when a list is set. What survives the reversal
# is the FAIL SAFE: with no list, as in this fixture, the whole library is imported, every section of
# it, and that is what this check holds now (the core side is the #564 section below).
check "#473 with no core list CLAUDE.md imports every library file, the fail safe" \
  "grep -q '^@LESSONS-INDEX-proof-over-green\.md\$' '$SPH/CLAUDE.md' && grep -q '^@LESSONS-INDEX-data-safety\.md\$' '$SPH/CLAUDE.md' && grep -q '^@LESSONS-INDEX-cross-system-reliability\.md\$' '$SPH/CLAUDE.md'"
check "#473 and no longer imports the file that was retired" \
  "! grep -q '^@LESSONS-INDEX\.md\$' '$SPH/CLAUDE.md'"
check "#473 the imports reached the payload too" \
  "grep -q '^@LESSONS-INDEX-data-safety\.md\$' '$SPR/payload/CLAUDE.md'"

# THE UNION IS THE INDEX. Every lesson number in LESSONS.md appears exactly once across the
# generated files: none lost between sections, none rendered into two of them.
sp_union(){ cat "$1"/LESSONS-INDEX-*.md 2>/dev/null | grep -oE '^- L[0-9]+\.' | grep -oE '[0-9]+' | sort -n; }
check "#473 the union holds every lesson in the file" \
  "[ \"\$(sp_union '$SPH' | tr '\n' ' ')\" = '1 2 3 ' ]"
check "#473 and holds each of them exactly once" \
  "[ -z \"\$(sp_union '$SPH' | uniq -d)\" ]"
check "#473 each file carries only its own section" \
  "grep -q '^- L2\.' '$SPH/LESSONS-INDEX-data-safety.md' && ! grep -q '^- L1\.' '$SPH/LESSONS-INDEX-data-safety.md'"
check "#473 and names the section it renders" \
  "grep -q 'Data safety' '$SPH/LESSONS-INDEX-data-safety.md'"
check "#473 the bodies and the provenance are still left out" \
  "! grep -q 'Write to temp and rename' '$SPH/LESSONS-INDEX-data-safety.md' && ! grep -q 'someproject#12' '$SPH/LESSONS-INDEX-data-safety.md'"
# Derived means derived, per file: a hand edit is overwritten rather than trusted.
printf 'this line was typed into a section file by hand\n' >> "$SPH/LESSONS-INDEX-data-safety.md"
CLAUDE_HOME="$SPH" SYNC_REPO="$SPR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push >/dev/null 2>&1
check "#473 a hand edit to a section file is overwritten" \
  "! grep -q 'typed into a section file by hand' '$SPH/LESSONS-INDEX-data-safety.md'"

# A SECTION RENAMED LEAVES NOTHING BEHIND. A stale file still imported is a second, frozen copy of
# rules that have moved; a stale file no longer imported is dead weight in the payload for ever.
python3 - "$SPH/LESSONS.md" <<'SP_RENAME'
import sys
p = sys.argv[1]
t = open(p).read()
assert "## Data safety" in t
open(p, "w").write(t.replace("## Data safety", "## Data care"))
SP_RENAME
out_sp2="$(CLAUDE_HOME="$SPH" SYNC_REPO="$SPR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1)"
dbg "#473 the push after the rename said: $out_sp2"
check "#473 the renamed section gets its own file" \
  "[ -f '$SPH/LESSONS-INDEX-data-care.md' ] && grep -q '^- L2\.' '$SPH/LESSONS-INDEX-data-care.md'"
check "#473 and the file the old name produced is gone here" \
  "[ ! -f '$SPH/LESSONS-INDEX-data-safety.md' ]"
check "#473 the deletion travels rather than sitting in the payload for ever" \
  "[ ! -f '$SPR/payload/LESSONS-INDEX-data-safety.md' ] && [ -f '$SPR/payload/LESSONS-INDEX-data-care.md' ]"
check "#473 and CLAUDE.md stops importing what no section produces" \
  "! grep -q 'LESSONS-INDEX-data-safety' '$SPH/CLAUDE.md' && ! grep -q 'LESSONS-INDEX-data-safety' '$SPR/payload/CLAUDE.md'"
check "#473 the union is still every lesson exactly once after the rename" \
  "[ \"\$(sp_union '$SPH' | tr '\n' ' ')\" = '1 2 3 ' ] && [ -z \"\$(sp_union '$SPH' | uniq -d)\" ]"

# TWO SECTIONS WHOSE NAMES REDUCE TO ONE FILE NAME. Truncating on the second would silently drop
# the first section's lessons out of every session, and the file would still look correct.
printf '\n## data CARE\n\n- **L4. A second spelling of one section name is still lessons.** body\n' >> "$SPH/LESSONS.md"
CLAUDE_HOME="$SPH" SYNC_REPO="$SPR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push >/dev/null 2>&1
check "#473 two spellings of one section name keep both sets of lessons" \
  "grep -q '^- L2\.' '$SPH/LESSONS-INDEX-data-care.md' && grep -q '^- L4\.' '$SPH/LESSONS-INDEX-data-care.md'"
check "#473 and the union still holds each lesson exactly once" \
  "[ \"\$(sp_union '$SPH' | tr '\n' ' ')\" = '1 2 3 4 ' ] && [ -z \"\$(sp_union '$SPH' | uniq -d)\" ]"

section "== the lessons core is rendered from a list, and the whole library loads when the list is missing or wrong (claude-config#564) =="
# The core is a subset of the index lines, chosen by LESSONS-CORE.txt, which CLAUDE.md imports in
# place of the whole library once the list is there. SHIPPED INERT: with no list nothing changes at
# all, which is what lets the generator reach both Macs before any lesson leaves a session. Every
# way the list can be wrong (empty, unreadable, naming a lesson that does not exist, or shrunk
# sharply against the last one applied, which is what a truncated merge looks like) loads the WHOLE
# library, records why, and says so (L211, L214). Each of those outcomes has a case below that
# produces it (L151).
LCH="$WORK/lcore-home"; LCR="$WORK/lcore-repo"; mkdir -p "$LCH" "$LCR"
echo '{"hooks":{}}' > "$LCH/settings.json"
printf '# rules\n' > "$LCH/CLAUDE.md"
cat > "$LCH/LESSONS.md" <<'LCEOF'
# Lessons

## Proof over green

- **L1. First proof lesson.** body
- **L2. Second proof lesson.** body
- **L3. Third proof lesson.** body

## Data safety

- **L4. First data lesson.** body
- **L5. Second data lesson.** body
LCEOF
lc_push(){ CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1; }
lc_imports(){ grep '^@LESSONS-' "$LCH/CLAUDE.md" 2>/dev/null | tr '\n' ' '; }
lc_state(){ cat "$LCH/.lessons-core-state" 2>/dev/null; }
lc_core_files(){ ls "$LCH"/LESSONS-CORE-*.md 2>/dev/null | wc -l | tr -d ' '; }

# 1. INERT: no list, exactly today's behaviour.
lc_push >/dev/null
check "#564 with no list no core file is written" "[ \"\$(lc_core_files)\" = 0 ]"
check "#564 and CLAUDE.md imports the whole library as before" \
  "case \"\$(lc_imports)\" in *'@LESSONS-INDEX-proof-over-green.md'*'@LESSONS-INDEX-data-safety.md'*) true ;; *) false ;; esac"
check "#564 and nothing core is imported" "case \"\$(lc_imports)\" in *LESSONS-CORE*) false ;; *) true ;; esac"
check "#564 and the state says the core is not in use" "[ \"\$(lc_state)\" = inactive ]"

# 2. ACTIVE: the list is set through the one editing path, which records the baseline.
printf 'L1\nL2\nL4\nL5\n' > "$WORK/lcore-want.txt"
out_lcset="$(CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-want.txt" 2>&1)"; rc_lcset=$?
dbg "#564 core-set said: $out_lcset"
check "#564 core-set writes the list" "[ \$rc_lcset -eq 0 ] && grep -qx L4 '$LCH/LESSONS-CORE.txt'"
check "#564 and says the size the core will load" "case \"\$out_lcset\" in *chars*) true ;; *) false ;; esac"
out_lc2="$(lc_push)"
dbg "#564 the push with a list said: $out_lc2"
check "#564 a list renders one core file per section it touches" \
  "[ -f '$LCH/LESSONS-CORE-proof-over-green.md' ] && [ -f '$LCH/LESSONS-CORE-data-safety.md' ]"
check "#564 carrying exactly the listed lessons" \
  "grep -q '^- L1\.' '$LCH/LESSONS-CORE-proof-over-green.md' && ! grep -q '^- L3\.' '$LCH/LESSONS-CORE-proof-over-green.md'"
check "#564 each core line byte identical to the library's" \
  "[ -z \"\$(comm -23 <(grep -h '^- L' '$LCH'/LESSONS-CORE-*.md | sort) <(grep -h '^- L' '$LCH'/LESSONS-INDEX-*.md | sort))\" ]"
check "#564 CLAUDE.md imports the core instead of the library" \
  "case \"\$(lc_imports)\" in *LESSONS-INDEX*) false ;; *'@LESSONS-CORE-proof-over-green.md'*) true ;; *) false ;; esac"
check "#564 the library files are still written, and current, beside it" \
  "grep -q '^- L3\.' '$LCH/LESSONS-INDEX-proof-over-green.md'"
check "#564 and the library and the list both still travel" \
  "[ -f '$LCR/payload/LESSONS-INDEX-proof-over-green.md' ] && [ -f '$LCR/payload/LESSONS-CORE.txt' ]"
check "#564 the state records the core in use and its size" "case \"\$(lc_state)\" in 'active 4'*) true ;; *) false ;; esac"
# THE LIBRARY STAYS COMPLETE while the core is in use (#565). Once a session no longer loads the
# library, the only readers left are `claude-sync lesson`, the PR lessons review and the re-rank, so
# a lesson lost from it is lost everywhere at once and nothing in a session would notice.
lc_union(){ cat "$1"/LESSONS-INDEX-*.md 2>/dev/null | grep -oE '^- L[0-9]+\.' | grep -oE '[0-9]+' | sort -n | tr '\n' ' '; }
check "#565 with the core in use the library still holds every lesson exactly once" \
  "[ \"\$(lc_union '$LCH')\" = '1 2 3 4 5 ' ]"
check "#565 and so does the library that travels" \
  "[ \"\$(lc_union '$LCR/payload')\" = '1 2 3 4 5 ' ]"
# A lesson recorded while the core is in use goes to the library, never the core: new lessons earn
# their way in by citations at the re-rank (Dan, 2026-09-24, #563).
printf '\n- **L6. A data lesson recorded while the core is in use.** body\n' >> "$LCH/LESSONS.md"
lc_push >/dev/null
check "#565 a lesson recorded while the core is in use reaches the library" \
  "grep -q '^- L6\.' '$LCH/LESSONS-INDEX-data-safety.md' && [ \"\$(lc_union '$LCH')\" = '1 2 3 4 5 6 ' ]"
check "#565 and does not join the core on its own" \
  "! grep -q '^- L6\.' '$LCH/LESSONS-CORE-data-safety.md'"
check "#565 and the core stays in use" "case \"\$(lc_state)\" in 'active 4'*) true ;; *) false ;; esac"

# THE LIBRARY'S TABLE OF CONTENTS, loaded beside the core (#566, the text Dan approved on #563). A
# session with the core in use no longer has the library in front of it, so it is told what the
# library holds and where, section by section, with counts DERIVED at render time rather than kept
# by hand (L41). A section none of whose lessons is in the core is listed too: that is exactly the
# one a session would otherwise not know it is missing.
printf '\n## Test speed\n\n- **L7. A test speed lesson that is not in the core.** body\n' >> "$LCH/LESSONS.md"
lc_push >/dev/null
LCTOC="$LCH/LESSONS-CORE-_TOC.md"
check "#566 with the core in use the library's table of contents is written" "[ -f '$LCTOC' ]"
check "#566 and imported last, after every core file" \
  "[ \"\$(grep '^@LESSONS-' '$LCH/CLAUDE.md' | tail -1)\" = '@LESSONS-CORE-_TOC.md' ]"
check "#566 it counts each section's lessons and how many are in the core" \
  "grep -qF 'Proof over green (proof-over-green): 3 lessons, 2 in the core' '$LCTOC' && grep -qF 'Data safety (data-safety): 3 lessons, 2 in the core' '$LCTOC'"
check "#566 a section with none in the core is listed too, in the singular where it is one" \
  "grep -qF 'Test speed (test-speed): 1 lesson, 0 in the core' '$LCTOC'"
check "#566 it says where the whole library and any one lesson can be read" \
  "grep -qF '~/.claude/LESSONS-INDEX-<section>.md' '$LCTOC' && grep -qF 'claude-sync lesson' '$LCTOC'"
check "#566 it carries no lesson line, so nothing counting core lessons counts it" \
  "! grep -q '^- L[0-9]' '$LCTOC'"
check "#566 and it travels with the core" "[ -f '$LCR/payload/LESSONS-CORE-_TOC.md' ]"
# NO SECTION CAN RENDER OVER IT, on a case insensitive filesystem too, which is macOS's default: a
# section titled "TOC" has the slug toc, and its core file must stay a separate file from the table
# of contents, each holding its own content.
printf '\n## TOC\n\n- **L8. A lesson in a section whose name could collide.** body\n' >> "$LCH/LESSONS.md"
printf 'L1\nL2\nL4\nL5\nL8\n' > "$WORK/lcore-toc.txt"
CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-toc.txt" >/dev/null 2>&1
lc_push >/dev/null
check "#566 a section named TOC keeps its own core file holding its lesson" \
  "grep -q '^- L8\.' '$LCH/LESSONS-CORE-toc.md'"
check "#566 and the table of contents survives beside it, listing that section" \
  "grep -qF 'TOC (toc): 1 lesson, 1 in the core' '$LCTOC' && grep -qF 'Proof over green (proof-over-green)' '$LCTOC'"
# Back to the four lesson list the cases below are written against.
CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-want.txt" >/dev/null 2>&1
lc_push >/dev/null

# 3 to 6. EVERY WAY THE LIST CAN BE WRONG loads the whole library, records why, and says so.
lc_fallback(){ # lc_fallback <description> <state words>
  local out; out="$(lc_push)"
  dbg "#564 $1: $out"
  check "#564 $1: no core file is left" "[ \"\$(lc_core_files)\" = 0 ]"
  check "#564 $1: the whole library is imported" "case \"\$(lc_imports)\" in *LESSONS-CORE*) false ;; *'@LESSONS-INDEX-data-safety.md'*) true ;; *) false ;; esac"
  check "#564 $1: the state says why" "case \"\$(lc_state)\" in *'$2'*) true ;; *) false ;; esac"
  check "#564 $1: and the push says it" "case \"\$out\" in *'whole library'*) true ;; *) false ;; esac"
}
printf '# nothing chosen yet\n' > "$LCH/LESSONS-CORE.txt"
lc_fallback "an empty list" "fallback empty"
printf 'L1\nL99\n' > "$LCH/LESSONS-CORE.txt"
lc_fallback "a list naming a lesson that does not exist" "fallback unknown L99"
printf 'L1\n' > "$LCH/LESSONS-CORE.txt"
lc_fallback "a list shrunk sharply by hand" "fallback shrunk 1 of 4"
if [ "$(id -u)" != 0 ]; then
  printf 'L1\nL2\nL4\nL5\n' > "$LCH/LESSONS-CORE.txt"; chmod 000 "$LCH/LESSONS-CORE.txt"
  lc_fallback "an unreadable list" "fallback unreadable"
  chmod 644 "$LCH/LESSONS-CORE.txt"
fi
# And a shrink made through the editing path is a decision, not damage.
printf 'L1\n' > "$WORK/lcore-small.txt"
CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-small.txt" >/dev/null 2>&1
lc_push >/dev/null
# One section file, plus the library's table of contents that loads beside any core (#566).
check "#564 a shrink made through core-set renders the smaller core" \
  "[ \"\$(lc_core_files)\" = 2 ] && [ -f '$LCH/LESSONS-CORE-_TOC.md' ] && case \"\$(lc_state)\" in 'active 1'*) true ;; *) false ;; esac"

# 7. THE CAP IS ENFORCED WHERE THE LIST IS EDITED, never at the send (a send that refused would stop
#    every other file travelling with it, L371).
out_lccap="$(CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_CORE_CAP=10 bash "$SCRIPT" core-set "$WORK/lcore-want.txt" 2>&1)"; rc_lccap=$?
check "#564 core-set refuses a list over the cap" "[ \$rc_lccap -ne 0 ] && case \"\$out_lccap\" in *cap*) true ;; *) false ;; esac"
check "#564 and leaves the list it had" "[ \"\$(grep -c '^L' '$LCH/LESSONS-CORE.txt')\" = 1 ]"
printf 'L1\nL77\n' > "$WORK/lcore-bad.txt"
out_lcbad="$(CLAUDE_HOME="$LCH" SYNC_REPO="$LCR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-bad.txt" 2>&1)"; rc_lcbad=$?
check "#564 core-set refuses a lesson that does not exist, naming it" "[ \$rc_lcbad -ne 0 ] && case \"\$out_lcbad\" in *L77*) true ;; *) false ;; esac"

# AN EMPTY LIBRARY KNOWS NO LESSON (claude-config#1028). core-set checked that each listed number
# is a real lesson by reading the rendered library as the FIRST of two files and telling the files
# apart with NR == FNR, which stays true through the second file when the first is empty. So a
# library that rendered nothing read every listed number as the library itself, found none of them
# unknown, measured 0 chars, and wrote the list. A lessons file holding no entry is how a render
# comes back empty. (The send's own check of the list never sees an empty render: the index is
# refused before it is asked, so its copy of the same test was not reachable that way.)
LCE="$WORK/lcore-empty"; mkdir -p "$LCE" "$WORK/lcore-empty-repo"
echo '{"hooks":{}}' > "$LCE/settings.json"; printf '# rules\n' > "$LCE/CLAUDE.md"
printf '# Lessons\n\n## Proof over green\n\n' > "$LCE/LESSONS.md"
printf 'L1\nL2\n' > "$WORK/lcore-empty-want.txt"
out_lce="$(CLAUDE_HOME="$LCE" SYNC_REPO="$WORK/lcore-empty-repo" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-empty-want.txt" 2>&1)"; rc_lce=$?
dbg "#1028 core-set against an empty library said ($rc_lce): $out_lce"
check "#1028 core-set against a library with no lessons refuses every number, naming them" \
  "[ \$rc_lce -ne 0 ] && case \"\$out_lce\" in *'not lessons'*'L1 L2'*) true ;; *) false ;; esac && [ ! -f '$LCE/LESSONS-CORE.txt' ]"

# 8. TWO MACS. The list travels, a removal travels, and a Mac that never had a list does not delete
#    the other Mac's (L625, L381).
LCB="$WORK/lcore-bare.git"; git init -q --bare -b main "$LCB"
LCA="$WORK/lcore-A"; git clone -q "$LCB" "$LCA" 2>/dev/null
LCHA="$WORK/lcore-homeA"; mkdir -p "$LCHA"
echo '{"hooks":{}}' > "$LCHA/settings.json"; printf '# rules\n' > "$LCHA/CLAUDE.md"
cp "$LCH/LESSONS.md" "$LCHA/LESSONS.md"
CLAUDE_HOME="$LCHA" SYNC_REPO="$LCA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
LCBB="$WORK/lcore-B"; git clone -q "$LCB" "$LCBB" 2>/dev/null
LCHB="$WORK/lcore-homeB"; mkdir -p "$LCHB"; echo '{"hooks":{}}' > "$LCHB/settings.json"
CLAUDE_HOME="$LCHB" SYNC_REPO="$LCBB" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#564 a Mac with no list receives the library and no core" \
  "[ -f '$LCHB/LESSONS-INDEX-proof-over-green.md' ] && [ ! -f '$LCHB/LESSONS-CORE.txt' ]"
CLAUDE_HOME="$LCHA" SYNC_REPO="$LCA" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-want.txt" >/dev/null 2>&1
CLAUDE_HOME="$LCHA" SYNC_REPO="$LCA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
CLAUDE_HOME="$LCHB" SYNC_REPO="$LCBB" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#564 the list travels to the other Mac" "[ \"\$(grep -c '^L' '$LCHB/LESSONS-CORE.txt' 2>/dev/null)\" = 4 ]"
check "#564 and the other Mac renders the core from it" \
  "[ -f '$LCHB/LESSONS-CORE-data-safety.md' ] && grep -q '@LESSONS-CORE-data-safety.md' '$LCHB/CLAUDE.md'"
printf 'L1\nL2\nL4\n' > "$WORK/lcore-three.txt"
CLAUDE_HOME="$LCHA" SYNC_REPO="$LCA" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" core-set "$WORK/lcore-three.txt" >/dev/null 2>&1
CLAUDE_HOME="$LCHA" SYNC_REPO="$LCA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
CLAUDE_HOME="$LCHB" SYNC_REPO="$LCBB" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#564 a removal from the list travels too" \
  "! grep -qx L5 '$LCHB/LESSONS-CORE.txt' && grep -qx L4 '$LCHB/LESSONS-CORE.txt'"
check "#564 and the receiving Mac treats a reviewed shrink as a decision, not damage" \
  "case \"\$(cat '$LCHB/.lessons-core-state' 2>/dev/null)\" in 'active 3'*) true ;; *) false ;; esac"

section "== each Mac's lesson citation counts are committed, so the monthly re-rank can read both Macs (claude-config#566) =="
# The re-rank of the lessons core adds both Macs' prose citation counts together, and ~/.claude/state
# does not travel. So each Mac's counts are a file of their own under lesson-counts/ in the repo,
# beside lesson-bands/: one file per writer, so two Macs recording can never conflict, committed here
# so the next sync carries it. Recorded only through this command, which holds the sync lock, so it
# can never land in the middle of a send's own commit or rebase. What it refuses, it refuses whole:
# counts naming another Mac, counts with no time stamp (the re-rank judges staleness by it), a
# truncated file, and anything carrying the counter's --sample sentences, which are conversation
# text and the repository is public.
LKR="$WORK/lcounts-repo"; git init -q -b main "$LKR" 2>/dev/null || { mkdir -p "$LKR"; git -C "$LKR" init -q; }
mkdir -p "$LKR/payload"; printf 'seed\n' > "$LKR/payload/seed.txt"
git -C "$LKR" add -A && git -C "$LKR" -c user.name=t -c user.email=t@e commit -q -m seed
LKH="$WORK/lcounts-home"; mkdir -p "$LKH"
lk_counts(){ # lk_counts <file> <host> <extra header words>: a counts file in lesson-citations.py's format
  printf 'HOST %s DAYS 60 READ 12 UNREAD 0 EXCLUDED subagent=0 claude-config=0 recording=0 LEDGER read DISMISSED 0%s\nL1\t3\t4\t0\nL7\t1\t1\t2\nEND 2 lessons\n' "$2" "$3" > "$1"
}
lk_record(){ SYNC_HOSTNAME=MacCount SYNC_NO_NOTIFY=1 CLAUDE_HOME="$LKH" SYNC_REPO="$LKR" bash "$SCRIPT" record-lesson-counts "$1" 2>&1; }
lk_counts "$WORK/lk-good.txt" MacCount " AT 2026-10-09T15:00:00Z"
out_lk="$(lk_record "$WORK/lk-good.txt")"; rc_lk=$?
dbg "#566 record-lesson-counts said: $out_lk"
check "#566 a Mac's counts land under lesson-counts, named for that Mac" \
  "[ \$rc_lk -eq 0 ] && cmp -s '$WORK/lk-good.txt' '$LKR/lesson-counts/MacCount.tsv'"
check "#566 and are committed, so the next sync carries them" \
  "grep -q . <<< \"\$(git -C '$LKR' log --oneline -- lesson-counts)\""
check "#566 leaving the working tree clean" "[ -z \"\$(git -C '$LKR' status --porcelain lesson-counts 2>/dev/null)\" ]"
check "#566 and it says what it recorded" "case \"\$out_lk\" in *lesson-counts/MacCount.tsv*) true ;; *) false ;; esac"
lk_commits(){ git -C "$LKR" log --oneline -- lesson-counts | grep -c .; }
lk_before="$(lk_commits)"
lk_record "$WORK/lk-good.txt" >/dev/null
check "#566 recording the same counts again makes no second commit" "[ \"\$(lk_commits)\" = '$lk_before' ]"
lk_refused(){ # lk_refused <description> <file> <word the refusal must name>
  out_lkr="$(lk_record "$2")"; rc_lkr=$?
  dbg "#566 $1: $out_lkr"
  check "#566 $1 is refused" "[ \$rc_lkr -ne 0 ]"
  check "#566 $1: the refusal names $3" "case \"\$out_lkr\" in *'$3'*) true ;; *) false ;; esac"
  check "#566 $1 leaves the recorded counts as they were" "cmp -s '$WORK/lk-good.txt' '$LKR/lesson-counts/MacCount.tsv'"
}
lk_counts "$WORK/lk-other.txt" MacElse " AT 2026-10-09T15:00:00Z"
lk_refused "counts taken on another Mac" "$WORK/lk-other.txt" "MacElse"
lk_counts "$WORK/lk-nostamp.txt" MacCount ""
lk_refused "counts with no time stamp" "$WORK/lk-nostamp.txt" "time stamp"
lk_counts "$WORK/lk-short.txt" MacCount " AT 2026-10-09T15:00:00Z"; sed -i.bak '/^END/d' "$WORK/lk-short.txt"; rm -f "$WORK/lk-short.txt.bak"
lk_refused "a truncated counts file" "$WORK/lk-short.txt" "END"
lk_counts "$WORK/lk-sample.txt" MacCount " AT 2026-10-09T15:00:00Z"; printf 'SAMPLE L1\tsomething Claude said\n' >> "$WORK/lk-sample.txt"
lk_refused "counts carrying sampled sentences" "$WORK/lk-sample.txt" "SAMPLE"
out_lkno="$(lk_record "$WORK/lk-absent.txt")"; rc_lkno=$?
check "#566 a counts file that is not there is refused" "[ \$rc_lkno -ne 0 ]"

section "== a send scans the records the sync commits outside the payload before they leave this Mac (claude-config#1133) =="
# record-lesson-counts commits lesson-counts/<host>.tsv, and the next send pushes it with the
# payload, so a credential in it would reach the shared repo with only the payload scanned. Its own
# refusals cover the format, never what a row holds. The planted value is made here from a hash.
SOB="$WORK/scanout-bare.git"; git init -q --bare -b main "$SOB"
SOR="$WORK/scanout-repo"; git clone -q "$SOB" "$SOR" 2>/dev/null
mkdir -p "$SOR/payload"; echo '{"hooks":{}}' > "$SOR/payload/settings.hooks.json"; echo '# rules' > "$SOR/payload/CLAUDE.md"
git -C "$SOR" checkout -q -b main 2>/dev/null || true
git -C "$SOR" add -A && git -C "$SOR" -c user.name=t -c user.email=t@e commit -q -m seed && git -C "$SOR" push -q -u origin main
SOH="$WORK/scanout-home"; mkdir -p "$SOH"; echo '{"hooks":{}}' > "$SOH/settings.json"; echo '# rules' > "$SOH/CLAUDE.md"
CLAUDE_HOME="$SOH" SYNC_REPO="$SOR" SYNC_NO_NOTIFY=1 bash "$SCRIPT" push >/dev/null 2>&1
so_tip="$(git -C "$SOB" rev-parse main 2>/dev/null)"
printf 'HOST MacScan DAYS 60 READ 1 UNREAD 0 AT 2026-10-13T12:00:00Z\nL1\t3\t4\t0 api_key=%s\nEND 1 lessons\n' \
  "$(printf 'a send scans its records' | shasum -a 256 | cut -c1-40)" > "$WORK/scanout-counts.txt"
out_so_rec="$(SYNC_HOSTNAME=MacScan SYNC_NO_NOTIFY=1 CLAUDE_HOME="$SOH" SYNC_REPO="$SOR" bash "$SCRIPT" record-lesson-counts "$WORK/scanout-counts.txt" 2>&1)"; rc_so_rec=$?
dbg "#1133 record-lesson-counts said: $out_so_rec"
check "#1133 precondition: the counts are recorded and committed, unpushed" \
  "[ \$rc_so_rec -eq 0 ] && [ \"\$(git -C '$SOR' rev-list --count origin/main..HEAD)\" = 1 ]"
out_so="$(SYNC_HOSTNAME=MacScan CLAUDE_HOME="$SOH" SYNC_REPO="$SOR" SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1)"; rc_so=$?
dbg "#1133 the send said: $out_so"
check "#1133 the send refuses a credential in the counts it committed" "[ \$rc_so -ne 0 ]"
check "#1133 and names the counts file" "grep -q 'possible secret found in: lesson-counts/MacScan\.tsv' <<< \"\$out_so\""
check "#1133 and the shared repo never receives it" "[ \"\$(git -C '$SOB' rev-parse main 2>/dev/null)\" = '$so_tip' ]"
# The files outside the payload are the ones git lists, and without -z git prints a name holding a
# double quote, a backslash, a line break or a tab inside quotes with escapes. Read by lines, that
# spelling named no file, so the file was left out of the scan and pushed (claude-config#3499). Its
# own clone, each name in a commit of its own, after a control with a plain name; every planted value
# is made here from a hash.
SQB="$WORK/scanquote-bare.git"; git init -q --bare -b main "$SQB"
SQR="$WORK/scanquote-repo"; git clone -q "$SQB" "$SQR" 2>/dev/null
mkdir -p "$SQR/payload" "$SQR/notes"; echo '{"hooks":{}}' > "$SQR/payload/settings.hooks.json"; echo '# rules' > "$SQR/payload/CLAUDE.md"
git -C "$SQR" checkout -q -b main 2>/dev/null || true
git -C "$SQR" add -A && git -C "$SQR" -c user.name=t -c user.email=t@e commit -q -m seed && git -C "$SQR" push -q -u origin main
SQH="$WORK/scanquote-home"; mkdir -p "$SQH"; echo '{"hooks":{}}' > "$SQH/settings.json"; echo '# rules' > "$SQH/CLAUDE.md"
_sq(){ CLAUDE_HOME="$SQH" SYNC_REPO="$SQR" SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1; }
_sq_commit(){   # $1 = a path under notes/, written with a planted value and committed, unpushed
  printf 'api_key=%s\n' "$(printf 'a name git quotes %s' "$1" | shasum -a 256 | cut -c1-40)" > "$SQR/notes/$1"
  git -C "$SQR" add notes && git -C "$SQR" -c user.name=t -c user.email=t@e commit -q -m 'a record outside the payload'
}
_sq_drop(){   # the commit just made is undone by another, so the next name is judged alone
  git -C "$SQR" rm -q -r --cached notes >/dev/null 2>&1; rm -rf "$SQR/notes"; mkdir -p "$SQR/notes"
  git -C "$SQR" -c user.name=t -c user.email=t@e commit -q -m 'the record is removed' 2>/dev/null || true
}
_sq >/dev/null 2>&1
sq_tip="$(git -C "$SQB" rev-parse main 2>/dev/null)"
_sq_commit plain.txt
out_sq1="$(_sq)"; rc_sq1=$?
check "#3499 control: a plain name outside the payload carrying a credential is refused by name" \
  "[ \$rc_sq1 -ne 0 ] && grep -q 'possible secret found in: notes/plain\.txt' <<< \"\$out_sq1\""
_sq_drop
_sq_commit 'quo"ted.txt'
out_sq2="$(_sq)"; rc_sq2=$?
dbg "#3499 push over a committed record whose name holds a double quote: rc=$rc_sq2 $out_sq2"
check "#3499 a file outside the payload whose name holds a double quote is scanned, and the send refused" \
  "[ \$rc_sq2 -ne 0 ] && grep -q 'possible secret found in: notes/quo\"ted\.txt' <<< \"\$out_sq2\""
_sq_drop
_sq_commit 'two
lines.txt'
out_sq3="$(_sq)"; rc_sq3=$?
dbg "#3499 push over a committed record whose name holds a line break: rc=$rc_sq3 $out_sq3"
check "#3499 a file outside the payload whose name holds a line break is scanned, and the send refused" \
  "[ \$rc_sq3 -ne 0 ] && line_has \"\$out_sq3\" 'possible secret found in' 'lines\.txt'"
check "#3499 and none of the three reached the shared repo" "[ \"\$(git -C '$SQB' rev-parse main 2>/dev/null)\" = '$sq_tip' ]"

section "== the daily re-rank job commits the tags of this Mac's new lessons (claude-config#566) =="
# The monthly re-rank refuses while any lesson is untagged, and lessons arrive weekly, so the daily
# job tags this Mac's new ones itself (tools/tag-lessons.py) and records each pass through this
# command, which holds the sync lock and commits, exactly as the counts travel. A tag decides whether
# a lesson can ever leave the core, so what this cannot vouch for it refuses whole: a tag outside
# diff, design and operate, a tagger output cut short (no END), one holding no tag, and above all a
# DIFFERENT tag for a lesson already tagged, which is never overwritten (L113). The rows are kept in
# lesson number order, so each Mac's additions land beside its own band and two Macs recording the
# same day touch different lines.
LTR="$WORK/ltags-repo"; git init -q -b main "$LTR" 2>/dev/null || { mkdir -p "$LTR"; git -C "$LTR" init -q; }
mkdir -p "$LTR/payload"; printf 'seed\n' > "$LTR/payload/seed.txt"
printf 'L1\tdiff\nL2\tdesign\nL12\toperate\nEND 3 lessons tagged\n' > "$LTR/lesson-tags.tsv"
printf 'L1\tdiff\nL2\tdesign\nL12\toperate\n' > "$LTR/lesson-tags-second.tsv"
git -C "$LTR" add -A && git -C "$LTR" -c user.name=t -c user.email=t@e commit -q -m seed
LTH="$WORK/ltags-home"; mkdir -p "$LTH"
lt_record(){ SYNC_HOSTNAME=MacTag SYNC_NO_NOTIFY=1 CLAUDE_HOME="$LTH" SYNC_REPO="$LTR" bash "$SCRIPT" record-lesson-tags "$@" 2>&1; }
printf 'L5\tdiff\nL3\tdesign\nEND 2 lessons tagged\n' > "$WORK/lt-good.txt"
out_lt="$(lt_record first "$WORK/lt-good.txt")"; rc_lt=$?
dbg "#566 record-lesson-tags said: $out_lt"
check "#566 the first pass's new tags are added to lesson-tags.tsv" \
  "[ \$rc_lt -eq 0 ] && grep -qx \"\$(printf 'L5\tdiff')\" '$LTR/lesson-tags.tsv' && grep -qx \"\$(printf 'L3\tdesign')\" '$LTR/lesson-tags.tsv'"
check "#566 in lesson number order, not text order" \
  "[ \"\$(cut -f1 '$LTR/lesson-tags.tsv' | tr '\n' ' ')\" = 'L1 L2 L3 L5 L12 ' ]"
check "#566 the rows already there are kept as they were, and the stale END count is not carried" \
  "grep -qx \"\$(printf 'L12\toperate')\" '$LTR/lesson-tags.tsv' && ! grep -q '^END' '$LTR/lesson-tags.tsv'"
check "#566 the second pass's file is not touched by the first" \
  "[ \"\$(grep -c . '$LTR/lesson-tags-second.tsv')\" = 3 ]"
check "#566 and the tags are committed, so the next sync carries them" \
  "case \"\$(git -C '$LTR' log -1 --format=%s -- lesson-tags.tsv)\" in *'L3 L5'*) true ;; *) false ;; esac"
check "#566 recording tags leaves the working tree clean" "[ -z \"\$(git -C '$LTR' status --porcelain 2>/dev/null)\" ]"
check "#566 and it says which tags file it recorded into" "case \"\$out_lt\" in *lesson-tags.tsv*) true ;; *) false ;; esac"
lt_commits(){ git -C "$LTR" log --oneline | grep -c .; }
lt_before="$(lt_commits)"
out_lt2="$(lt_record first "$WORK/lt-good.txt")"; rc_lt2=$?
check "#566 recording the same tags again is a success that makes no second commit" "[ \$rc_lt2 -eq 0 ] && [ \"\$(lt_commits)\" = '$lt_before' ]"
out_lts="$(lt_record second "$WORK/lt-good.txt")"; rc_lts=$?
check "#566 the second pass goes to lesson-tags-second.tsv" \
  "[ \$rc_lts -eq 0 ] && [ \"\$(cut -f1 '$LTR/lesson-tags-second.tsv' | tr '\n' ' ')\" = 'L1 L2 L3 L5 L12 ' ]"
cp "$LTR/lesson-tags.tsv" "$WORK/lt-before.tsv"
lt_refused(){ # lt_refused <description> <pass> <file> <word the refusal must name>
  out_ltr="$(lt_record "$2" "$3")"; rc_ltr=$?
  dbg "#566 $1: $out_ltr"
  check "#566 $1 is refused" "[ \$rc_ltr -ne 0 ]"
  check "#566 $1: the refusal names $4" "case \"\$out_ltr\" in *'$4'*) true ;; *) false ;; esac"
  check "#566 $1 leaves the tags as they were" "cmp -s '$WORK/lt-before.tsv' '$LTR/lesson-tags.tsv'"
}
printf 'L2\tdiff\nL7\tdiff\nEND 2 lessons tagged\n' > "$WORK/lt-clash.txt"
lt_refused "a different tag for a lesson already tagged" first "$WORK/lt-clash.txt" "L2"
printf 'L7\tmaybe\nEND 1 lessons tagged\n' > "$WORK/lt-bad.txt"
lt_refused "a tag outside the three" first "$WORK/lt-bad.txt" "maybe"
printf 'L7\tdiff\nUNTAGGED L8\n' > "$WORK/lt-short.txt"
lt_refused "a tagger output with no END line" first "$WORK/lt-short.txt" "END"
printf 'NOTE the reader timed out after 600s on a batch of 2 lessons\nEND 0 lessons tagged\n' > "$WORK/lt-none.txt"
lt_refused "an output holding no tag" first "$WORK/lt-none.txt" "no tag"
lt_refused "a pass that is neither first nor second" third "$WORK/lt-good.txt" "third"
lt_refused "a tags file that is not there" first "$WORK/lt-absent.txt" "lt-absent"
# An EMPTY settled file is still the settled side: the new tags are added to it, never mistaken for
# tags already there (found by the PR lessons review of this change: awk's FNR == NR stays true past
# an empty first file, so the tagger's rows were read as settled and nothing was recorded).
: > "$LTR/lesson-tags-second.tsv"
out_lte="$(lt_record second "$WORK/lt-good.txt")"; rc_lte=$?
dbg "#566 an empty second pass file: $out_lte"
check "#566 tags recorded into an empty tags file land there" \
  "[ \$rc_lte -eq 0 ] && [ \"\$(cut -f1 '$LTR/lesson-tags-second.tsv' | tr '\n' ' ')\" = 'L3 L5 ' ]"

section "== mods travel to the other Mac and are wired into settings.json (#606) =="
# A mod is a Claude Code plugin folder (.claude-plugin/plugin.json plus a hooks module). Claude Code
# loads one from a folder named in CLAUDE_CODE_PLUGIN_DIRS, read from the env block of
# ~/.claude/settings.json, and that block is NOT carried by the sync (only the hooks block is), so
# each Mac has to have the list written for it, derived from the mods that actually arrived (L41).
# Measured 2026-10-03 on 2.1.288 before building: a probe mod named that way ran its session.start
# hook in a real session with no prompt, and the engine wrote .claude-plugin/types/ into the folder
# on every load, which is per Mac output and must never travel.
MDB="$WORK/mods-bare.git"; git init -q --bare -b main "$MDB"
MDA="$WORK/mods-A"; git clone -q "$MDB" "$MDA" 2>/dev/null
MDHA="$WORK/mods-homeA"
mkmod(){   # $1 = a mods directory  $2 = the mod's folder and name
  mkdir -p "$1/$2/.claude-plugin" "$1/$2/hooks"
  printf '{ "name": "%s", "version": "0.1.0", "description": "a test mod" }\n' "$2" > "$1/$2/.claude-plugin/plugin.json"
  printf '{ "modules": ["./register.ts"] }\n' > "$1/$2/hooks/hooks.json"
  printf 'export const register = () => {}\n' > "$1/$2/hooks/register.ts"
  printf '{ "extends": "./.claude-plugin/types/tsconfig.json" }\n' > "$1/$2/tsconfig.json"
}
mkdir -p "$MDHA/mods"; echo '{"hooks":{}}' > "$MDHA/settings.json"; printf '# rules\n' > "$MDHA/CLAUDE.md"
mkmod "$MDHA/mods" alpha-mod
# What the engine writes into the folder on THIS Mac when it loads the mod.
mkdir -p "$MDHA/mods/alpha-mod/.claude-plugin/types/claude-code"
printf 'declare module "claude-code" {}\n' > "$MDHA/mods/alpha-mod/.claude-plugin/types/claude-code/index.d.ts"
CLAUDE_HOME="$MDHA" SYNC_REPO="$MDA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#606 a mod is published into the payload" "[ -f '$MDA/payload/mods/alpha-mod/.claude-plugin/plugin.json' ]"
check "#606 with its own tsconfig, which is source and travels" "[ -f '$MDA/payload/mods/alpha-mod/tsconfig.json' ]"
check "#606 but the engine's generated types do not" "[ ! -e '$MDA/payload/mods/alpha-mod/.claude-plugin/types' ]"

# The Mac that SENT a mod names it in its own settings.json at once, without waiting for its next
# pull (claude-config#628). Every mod is built and tried on the Mac it is written on first, and
# before this it loaded there only after that Mac's next apply.
check "#628 the sending Mac's own settings name the mod it just sent" \
  "jq -e --arg p '$MDHA/mods/alpha-mod' '.env.CLAUDE_CODE_PLUGIN_DIRS | split(\":\") | index(\$p) != null' '$MDHA/settings.json' >/dev/null"
# A send stopped by a gate (here the watcher hold) still names it: naming is a purely local
# derivation of this Mac's own mods folder, like the lessons index, and whether a send is allowed to
# PUBLISH says nothing about whether this Mac should load what it holds (claude-config#320).
MD628H="$WORK/mods628-home"; mkdir -p "$MD628H"; echo '{"hooks":{}}' > "$MD628H/settings.json"; printf '# rules\n' > "$MD628H/CLAUDE.md"
mkmod "$MD628H/mods" held-mod
MD628B="$WORK/mods628-bare.git"; git init -q --bare -b main "$MD628B"
# Its own shared repo: a send from here mirrors this home up, which would remove the #606 mods below.
MD628R="$WORK/mods628-repo"; git clone -q "$MD628B" "$MD628R" 2>/dev/null
printf '%s %s\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$WORK/mods628-hold"
SYNC_IN_WATCH=1 SYNC_HOLD_FILE="$WORK/mods628-hold" CLAUDE_HOME="$MD628H" SYNC_REPO="$MD628R" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#628 a send held back by a gate still names the mod on its own Mac" \
  "jq -e --arg p '$MD628H/mods/held-mod' '.env.CLAUDE_CODE_PLUGIN_DIRS | split(\":\") | index(\$p) != null' '$MD628H/settings.json' >/dev/null"
check "#628 while the hold still keeps it out of the shared repo" "[ ! -e '$MD628R/payload/mods/held-mod' ]"
rm -f "$WORK/mods628-hold"
# A folder somebody is in the middle of creating, with nothing in it yet, is NOT swept by a send.
# The sweep exists for what a removal on the other Mac leaves behind, which only an apply can
# produce; the send fires on every edit, so sweeping there would race a mod being written (L5).
mkdir -p "$MD628H/mods/just-made/.claude-plugin"
CLAUDE_HOME="$MD628H" SYNC_REPO="$MD628R" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#628 a send leaves a mod folder that is still being created" "[ -d '$MD628H/mods/just-made/.claude-plugin' ]"
rm -rf "$MD628H/mods/just-made"
# The load check asks claude, bounded by SYNC_CLAUDE_CHECK_TIMEOUT, and the watcher sends on every edit, so a send asks
# only when the names it wrote CHANGED: a new or removed mod. A stub counts the questions (L466).
MD628C="$WORK/mods628-counting-claude"; MD628N="$WORK/mods628-asked"; : > "$MD628N"
printf '#!/bin/bash\necho asked >> "%s"\ncase "$1 $2" in "plugin list") echo "[]" ;; *) echo ok ;; esac\n' "$MD628N" > "$MD628C"; chmod +x "$MD628C"
mkmod "$MD628H/mods" second-mod
out_628a="$(CLAUDE_HOME="$MD628H" SYNC_REPO="$MD628R" SYNC_CLAUDE_BIN="$MD628C" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send 2>&1 || true)"
_628a="$(wc -l < "$MD628N" | tr -d ' ')"
check "#628 a send that names a new mod asks claude whether it loads" "[ '$_628a' -gt 0 ]"
check "#628 and reports what it heard" "line_has \"\$out_628a\" 'second-mod' 'not loading'"
printf 'edit\n' >> "$MD628H/CLAUDE.md"
CLAUDE_HOME="$MD628H" SYNC_REPO="$MD628R" SYNC_CLAUDE_BIN="$MD628C" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#628 a send with no change to the mods does not ask again" "[ \"\$(wc -l < '$MD628N' | tr -d ' ')\" = '$_628a' ]"
# An unreadable settings.json on a SEND says so on stderr and posts no desktop notification: the
# watcher sends on every edit, so a notification there fires on every save (L36). Its advice is a
# fix and a send, never a pull. The apply keeps its notification and its pull advice.
MD628NL="$WORK/mods628-notified"; : > "$MD628NL"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$MD628NL" > "$WORK/mods628-notifier"; chmod +x "$WORK/mods628-notifier"
cp "$MD628H/settings.json" "$WORK/mods628-settings.good"; printf '{ not json\n' > "$MD628H/settings.json"
out_628u="$(CLAUDE_HOME="$MD628H" SYNC_REPO="$MD628R" SYNC_NO_NOTIFY=0 SYNC_NOTIFIER="$WORK/mods628-notifier" SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send 2>&1 < /dev/null || true)"
check "#628 a send with unreadable settings says it could not name the mods" "line_has \"\$out_628u\" 'could not read settings.json' 'mods'"
check "#628 and tells you to send, not to pull" "! line_has \"\$out_628u\" 'could not read settings.json' 'pull again'"
check "#628 and posts no desktop notification about it" "! grep -q 'mods could not' '$MD628NL'"
cp "$WORK/mods628-settings.good" "$MD628H/settings.json"

# The receiving Mac. Its settings.json already holds an env entry of its own and a plugin folder
# somebody named by hand: the sync owns only the entries under its mods folder (L509, L692).
# A Mac with NO mods and no plugin dirs entry must not have settings.json rewritten at all. jq
# reformats on every pass, so writing the file whenever the BYTES differ rewrote every Mac's
# settings.json once for formatting alone and reported it as mods named.
MDNB="$WORK/mods-none-repo"; git init -q "$MDNB"; mkdir -p "$MDNB/payload"
MDNH="$WORK/mods-none-home"; mkdir -p "$MDNH"
printf '{"hooks":   {},\n  "model":"opus"}\n' > "$MDNH/settings.json"; _mdn0="$(cksum < "$MDNH/settings.json")"
out_606none="$(CLAUDE_HOME="$MDNH" SYNC_REPO="$MDNB" SYNC_NO_GIT=1 SYNC_CLAUDE_BIN="$WORK/no-such-claude-here" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#606 a Mac with no mods keeps its settings.json byte for byte" "[ \"\$(cksum < '$MDNH/settings.json')\" = \"\$_mdn0\" ]"
check "#606 and the pull does not claim it named any mods" "! line_has \"\$out_606none\" 'mods named' 'settings.json'"
MDBB="$WORK/mods-B"; git clone -q "$MDB" "$MDBB" 2>/dev/null
MDHB="$WORK/mods-homeB"; mkdir -p "$MDHB"
printf '{"hooks":{},"env":{"KEEP_ME":"1","CLAUDE_CODE_PLUGIN_DIRS":"/somewhere/else/hand-mod"}}\n' > "$MDHB/settings.json"
# A stub claude that lists whatever names MDB_LISTED holds as loaded inline plugins, and validates
# everything. The real binary is never run by this suite (L2): the prelude points the seam at nothing.
MDFAKE="$WORK/mods-fake-claude"
cat > "$MDFAKE" <<'FAKE'
#!/bin/bash
case "$1 $2" in
  "plugin list") printf '['; sep=''; for n in ${MDB_LISTED:-}; do printf '%s{"id":"%s@inline","enabled":true}' "$sep" "$n"; sep=','; done; printf ']\n' ;;
  "plugin validate") [ -n "${MDB_INVALID:-}" ] && case "$3" in *"$MDB_INVALID"*) echo "hooks: refused"; exit 1 ;; esac; echo ok ;;
  *) exit 2 ;;
esac
FAKE
chmod +x "$MDFAKE"
out_606="$(MDB_LISTED=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#606 first pull: $out_606"
check "#606 the mod reaches the other Mac" "[ -f '$MDHB/mods/alpha-mod/hooks/register.ts' ]"
check "#606 the receiving Mac's settings name it in CLAUDE_CODE_PLUGIN_DIRS" \
  "jq -e --arg p '$MDHB/mods/alpha-mod' '.env.CLAUDE_CODE_PLUGIN_DIRS | split(\":\") | index(\$p) != null' '$MDHB/settings.json' >/dev/null"
check "#606 a plugin folder named by hand is kept" \
  "jq -e '.env.CLAUDE_CODE_PLUGIN_DIRS | split(\":\") | index(\"/somewhere/else/hand-mod\") != null' '$MDHB/settings.json' >/dev/null"
check "#606 another env entry is untouched" "[ \"\$(jq -r '.env.KEEP_ME' '$MDHB/settings.json')\" = 1 ]"
check "#606 the hooks block is still there" "jq -e '.hooks' '$MDHB/settings.json' >/dev/null"
check "#606 the pull says the mod is configured, and only for new sessions" \
  "line_has \"\$out_606\" 'alpha-mod' 'new session'"

# The receiving Mac's OWN generated types survive a pull: the exclusion has to hold on the receiving
# side, or --delete removes them on every sync and the engine rewrites them on every load.
mkdir -p "$MDHB/mods/alpha-mod/.claude-plugin/types"; printf 'x\n' > "$MDHB/mods/alpha-mod/.claude-plugin/types/kept.d.ts"
MDB_LISTED=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 this Mac's generated types survive a pull" "[ -f '$MDHB/mods/alpha-mod/.claude-plugin/types/kept.d.ts' ]"
# That alone is answered by the sync's protection for unsent local work as much as by the exclusion
# (seen 2026-10-03: it stayed green with the exclusion removed), so the exclusion is measured where
# only it can answer: this Mac's generated types must not be SENT either (L63).
CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#606 and are never sent from the receiving Mac" "[ ! -e '$MDBB/payload/mods/alpha-mod/.claude-plugin/types' ]"
check "#606 while the mod itself is still in that payload" "[ -f '$MDBB/payload/mods/alpha-mod/.claude-plugin/plugin.json' ]"

# Idempotent: a pull with nothing new must not rewrite settings.json, which is a WatchPath (#2855's rule).
_m0="$(cksum < "$MDHB/settings.json")"; touch -t 202001010000 "$MDHB/settings.json"
MDB_LISTED=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 a pull with nothing new leaves settings.json untouched" \
  "[ \"\$(cksum < '$MDHB/settings.json')\" = \"\$_m0\" ] && [ -z \"\$(find '$MDHB/settings.json' -newer '$MDHB/CLAUDE.md' 2>/dev/null)\" ]"

# A mod somebody is partway through writing here (a module, no manifest yet) is not a removed mod's
# leftover: only a folder holding Claude Code's generated types and nothing else is. (An EMPTY new
# folder is removed by the mirror itself, as in every synced tree; it holds no work.)
mkdir -p "$MDHB/mods/being-written/hooks" "$MDHB/mods/being-written/.claude-plugin/types"
printf 'export const register = () => {}\n' > "$MDHB/mods/being-written/hooks/register.ts"
printf 'x\n' > "$MDHB/mods/being-written/.claude-plugin/types/x.d.ts"
MDB_LISTED=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 a mod being written here, with no manifest yet, is left alone" "[ -f '$MDHB/mods/being-written/hooks/register.ts' ]"
# A mod folder made here a moment ago and still EMPTY looks exactly like the leftover a removal on
# the other Mac leaves, so the sweep must take only folders this Mac last held as mods (its
# .mods-seen), never one it has not had yet (claude-config#629).
mkdir -p "$MDHB/mods/just-started/.claude-plugin"
MDB_LISTED=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#629 a pull leaves an empty mod folder this Mac has never held as a mod" "[ -d '$MDHB/mods/just-started/.claude-plugin' ]"
rm -rf "$MDHB/mods/just-started"
rm -rf "$MDHB/mods/being-written"
# A folder in mods that is not a plugin (no manifest) is not named: the engine would refuse it on
# every session start.
mkdir -p "$MDHB/mods/not-a-mod"; printf 'notes\n' > "$MDHB/mods/not-a-mod/readme.txt"
MDB_LISTED=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 a folder with no plugin manifest is not named" \
  "! grep -q not-a-mod <<< \"\$(jq -r '.env.CLAUDE_CODE_PLUGIN_DIRS' '$MDHB/settings.json')\""
rm -rf "$MDHB/mods/not-a-mod"

# The load check speaks for a mod Claude Code does NOT list, by name (L11, L98) ...
out_606n="$(MDB_LISTED=other-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#606 a mod Claude Code does not list is named" "line_has \"\$out_606n\" 'alpha-mod' 'does not list'"
# ... and for one that fails validation ...
out_606v="$(MDB_LISTED=alpha-mod MDB_INVALID=alpha-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#606 a mod that fails validation is named with the reason" "line_has \"\$out_606v\" 'alpha-mod' 'refused'"
# ... and when `claude plugin list` itself fails and prints nothing, that is a check that could not
# run, not a list in which no mod appears: reading its silence as an empty list accuses every mod.
MDFAIL="$WORK/mods-failing-claude"
printf '#!/bin/bash\ncase "$1 $2" in "plugin list") exit 1 ;; *) echo ok ;; esac\n' > "$MDFAIL"; chmod +x "$MDFAIL"
out_606f="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAIL" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#606 a failing plugin list is reported as could not check" "line_has \"\$out_606f\" 'could not check' 'mods'"
check "#606 and no mod is accused of being unlisted" "! line_has \"\$out_606f\" 'alpha-mod' 'does not list'"
# ... and a claude that HANGS (a login prompt, a self update) must not hold the sync with it: the
# check runs under the sync lock on the watcher's and the timer's path. Bounded, it ends on time and
# says it could not check. The stub execs a long sleep so the bound is what ends it, and the run is
# timed against that sleep rather than a fixed number (L224).
MDHANG="$WORK/mods-hanging-claude"
_mhang=60
printf '#!/bin/bash\ncase "$1 $2" in "plugin list") exec sleep %s ;; *) echo ok ;; esac\n' "$_mhang" > "$MDHANG"; chmod +x "$MDHANG"
_mh0=$SECONDS
out_606h="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDHANG" SYNC_CLAUDE_CHECK_TIMEOUT=1 SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
_mh=$(( SECONDS - _mh0 ))
check "#606 a hanging claude does not hold the pull for its whole hang" "[ '$_mh' -lt \$(( _mhang / 2 )) ]"
check "#606 and the pull says the check did not answer in time" "line_has \"\$out_606h\" 'could not check' 'within'"
# The same bound holds the per mod validation, which is the other question asked. One bound covers
# both calls, so with a 1s bound the LIST had to answer inside 1s before the validation was reached:
# at load 9.79 on 2026-11-06 it did not, the pull said the list timed out, and no mod was named (#2091, reproduced
# by slowing the list past the bound). So the clock is SET rather than waited out (L290): the bound
# is far longer than the list can take, and the validation stub reads the alarm it inherited across
# exec (proving SYNC_CLAUDE_CHECK_TIMEOUT reached it, not no bound and not the 30s default) and then
# fires it at once, which is what the bound does to a validation that hangs.
MDHANGV="$WORK/mods-hanging-validate"
cat > "$MDHANGV" <<'HANGV'
#!/bin/bash
case "$1 $2" in
  "plugin list") echo '[{"id":"alpha-mod@inline","enabled":true}]' ;;
  "plugin validate") exec perl -e 'my $left = alarm 0; if ($left <= 60) { print "error: bound left ${left}s\n"; exit 3 } kill "ALRM", $$; sleep 60' ;;
esac
HANGV
chmod +x "$MDHANGV"
out_606hv="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDHANGV" SYNC_CLAUDE_CHECK_TIMEOUT=120 SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#606 hanging validation pull: $out_606hv"
check "#606 a hanging validation is stopped and named for its mod" "line_has \"\$out_606hv\" 'alpha-mod' 'within'"
# The match is on the `<name>@inline` id measured on 2.1.288. A list with no inline plugin at all is
# either every mod failing to load or a renamed format, and nothing here can tell which: one line
# naming the mods and both causes, never one accusation per mod (L36).
MDSUFFIX="$WORK/mods-other-suffix-claude"
printf '#!/bin/bash\ncase "$1 $2" in "plugin list") echo "[{\\"id\\":\\"alpha-mod@local\\",\\"enabled\\":true}]" ;; *) echo ok ;; esac\n' > "$MDSUFFIX"; chmod +x "$MDSUFFIX"
out_606sx="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDSUFFIX" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#606 a list naming no inline plugin names every mod and both explanations" "line_has \"\$out_606sx\" 'alpha-mod' 'not loading' 'differently'"
check "#606 and no mod is accused" "! line_has \"\$out_606sx\" 'alpha-mod' 'does not list'"
# A bound nobody can read is refused, not run as no bound at all (L50).
out_606tb="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_CHECK_TIMEOUT=soon SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"; _606tb_rc=$?
out_606sd="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_SCRATCH_DU_TIMEOUT=soon SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"; _606sd_rc=$?
check "#606 the older scratch timeout refusal now exits with its own status too" "[ '$_606sd_rc' -eq 2 ] && ! line_has \"\$out_606sd\" 'command not found' 'cleanup'"
check "#606 an unreadable check timeout is refused" "[ '$_606tb_rc' -eq 2 ] && line_has \"\$out_606tb\" 'SYNC_CLAUDE_CHECK_TIMEOUT' 'Refusing'"
# ... and when the check cannot run at all, it says so rather than reporting a pass (L490, L215).
out_606x="$(CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$WORK/no-such-claude-here" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#606 with no claude to ask, the pull says the mods could not be checked" \
  "line_has \"\$out_606x\" 'could not' 'mods'"
check "#606 and does not claim they are configured" "! line_has \"\$out_606x\" 'alpha-mod' 'configured'"
# Control in the same fixture: the healthy run does not print the failure wording (L159).
check "#606 a healthy pull names no mod as missing or refused" \
  "! line_has \"\$out_606\" 'alpha-mod' 'does not list' && ! line_has \"\$out_606\" 'could not check' 'mods'"

# Removing the mod on the first Mac removes it here, folder and settings entry, and leaves the
# hand-named folder; with none left of ours, the hand one is all that remains.
rm -rf "$MDHA/mods/alpha-mod"
CLAUDE_HOME="$MDHA" SYNC_REPO="$MDA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MDB_LISTED= CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 a mod removed on one Mac leaves the other" "[ ! -e '$MDHB/mods/alpha-mod/hooks' ]"
check "#606 including the folder its generated types were holding open" "[ ! -e '$MDHB/mods/alpha-mod' ]"
check "#606 and its settings entry goes with it, the hand one kept" \
  "[ \"\$(jq -r '.env.CLAUDE_CODE_PLUGIN_DIRS' '$MDHB/settings.json')\" = /somewhere/else/hand-mod ]"
# And with no hand entry either, the key is removed rather than left as an empty string.
printf '{"hooks":{},"env":{"CLAUDE_CODE_PLUGIN_DIRS":"%s"}}\n' "$MDHB/mods/alpha-mod" > "$MDHB/settings.json"
MDB_LISTED= CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 with nothing left to name, the key is removed" "! jq -e '.env.CLAUDE_CODE_PLUGIN_DIRS' '$MDHB/settings.json' >/dev/null"

# A Mac whose folders merely EXIST EMPTY (a fresh Mac, or a folder Claude Code made) has deleted
# nothing, so its send must not publish an empty tree for the other Mac to mirror down to. Only a
# Mac that last APPLIED mods and now has none deleted them. Found by review on 2026-10-03: the
# placeholder written for every empty tree would have wiped the other Mac's hooks (L5, L625).
mkmod "$MDHA/mods" beta-mod
CLAUDE_HOME="$MDHA" SYNC_REPO="$MDA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MDB_LISTED=beta-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
mkdir -p "$MDHB/hooks"; printf 'echo kept\n' > "$MDHB/hooks/b-only.sh"
MDCC="$WORK/mods-C"; git clone -q "$MDB" "$MDCC" 2>/dev/null
MDHC="$WORK/mods-homeC"; mkdir -p "$MDHC/mods" "$MDHC/hooks"; echo '{"hooks":{}}' > "$MDHC/settings.json"; printf '# rules\n' > "$MDHC/CLAUDE.md"
# The shared mods tree before this send. A placeholder an earlier emptying committed can already be
# in it, beside beta-mod, so what is asked is that THIS send changed nothing there (#627: an empty
# folder that never held mods leaves the shared tree exactly as it was).
_mdc_mods0="$(git -C "$MDCC" rev-parse HEAD:payload/mods 2>/dev/null || true)"
CLAUDE_HOME="$MDHC" SYNC_REPO="$MDCC" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#606 a fresh Mac's empty hooks folder publishes no placeholder" "[ ! -e '$MDCC/payload/hooks/.gitkeep' ]"
check "#606 nor does its empty mods folder change the shared mods" \
  "[ -n '$_mdc_mods0' ] && [ \"\$(git -C '$MDCC' rev-parse HEAD:payload/mods 2>/dev/null)\" = '$_mdc_mods0' ]"
MDB_LISTED=beta-mod CLAUDE_HOME="$MDHB" SYNC_REPO="$MDBB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 and the other Mac keeps its mod after that send" "[ -f '$MDHB/mods/beta-mod/.claude-plugin/plugin.json' ]"
check "#606 and keeps its own hooks" "[ -f '$MDHB/hooks/b-only.sh' ]"

# The same question in a history where no placeholder was ever written, so nothing but the "last
# had mods" record can stop a fresh Mac publishing one. Above, the sync's guard against a
# deleted file reappearing removed it anyway and hid whether the condition worked (seen 2026-10-03).
MD2B="$WORK/mods2-bare.git"; git init -q --bare -b main "$MD2B"
MD2A="$WORK/mods2-A"; git clone -q "$MD2B" "$MD2A" 2>/dev/null
MD2HA="$WORK/mods2-homeA"; mkdir -p "$MD2HA/mods"; echo '{"hooks":{}}' > "$MD2HA/settings.json"; printf '# rules\n' > "$MD2HA/CLAUDE.md"
mkmod "$MD2HA/mods" gamma-mod
CLAUDE_HOME="$MD2HA" SYNC_REPO="$MD2A" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MD2BB="$WORK/mods2-B"; git clone -q "$MD2B" "$MD2BB" 2>/dev/null
MD2HB="$WORK/mods2-homeB"; mkdir -p "$MD2HB"; echo '{"hooks":{}}' > "$MD2HB/settings.json"
MDB_LISTED=gamma-mod CLAUDE_HOME="$MD2HB" SYNC_REPO="$MD2BB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1

# And a deletion arrives EVERY time, not only the first. Deleting every mod, adding one, then
# deleting every mod again republished a placeholder byte for byte identical to one the history had
# deleted, and the guard against a deleted file reappearing removed it: the second deletion never
# arrived. Fixed by the emptying Mac keeping the placeholder in its own mods folder too.
rm -rf "$MD2HA/mods/gamma-mod"
CLAUDE_HOME="$MD2HA" SYNC_REPO="$MD2A" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MDB_LISTED= CLAUDE_HOME="$MD2HB" SYNC_REPO="$MD2BB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 the first emptying reaches the other Mac" "[ ! -e '$MD2HB/mods/gamma-mod' ]"
mkmod "$MD2HA/mods" delta-mod
CLAUDE_HOME="$MD2HA" SYNC_REPO="$MD2A" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MDB_LISTED=delta-mod CLAUDE_HOME="$MD2HB" SYNC_REPO="$MD2BB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 a mod added after an emptying reaches the other Mac" "[ -f '$MD2HB/mods/delta-mod/.claude-plugin/plugin.json' ]"
rm -rf "$MD2HA/mods/delta-mod"
CLAUDE_HOME="$MD2HA" SYNC_REPO="$MD2A" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MDB_LISTED= CLAUDE_HOME="$MD2HB" SYNC_REPO="$MD2BB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 and emptying the mods a second time reaches it too" "[ ! -e '$MD2HB/mods/delta-mod' ]"

# LAST, and with a mod of its own: a fresh Mac's send empties the shared copy of any tree its own
# folder holds empty (the sync's existing behaviour, for every tree), after which the other Mac's
# copies read as unsent local work. Run earlier, that would have answered the checks above.
mkmod "$MD2HA/mods" eps-mod
CLAUDE_HOME="$MD2HA" SYNC_REPO="$MD2A" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MDB_LISTED=eps-mod CLAUDE_HOME="$MD2HB" SYNC_REPO="$MD2BB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
MD2CC="$WORK/mods2-C"; git clone -q "$MD2B" "$MD2CC" 2>/dev/null
MD2HC="$WORK/mods2-homeC"; mkdir -p "$MD2HC/mods"; echo '{"hooks":{}}' > "$MD2HC/settings.json"; printf '# rules\n' > "$MD2HC/CLAUDE.md"
_md2c_mods0="$(git -C "$MD2CC" rev-parse HEAD:payload/mods 2>/dev/null || true)"
CLAUDE_HOME="$MD2HC" SYNC_REPO="$MD2CC" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
check "#606 a Mac that never had mods publishes no mods placeholder, and changes nothing in the shared mods" \
  "[ -n '$_md2c_mods0' ] && [ \"\$(git -C '$MD2CC' rev-parse HEAD:payload/mods 2>/dev/null)\" = '$_md2c_mods0' ]"
MDB_LISTED=eps-mod CLAUDE_HOME="$MD2HB" SYNC_REPO="$MD2BB" SYNC_CLAUDE_BIN="$MDFAKE" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#606 so the other Mac keeps its mod" "[ -f '$MD2HB/mods/eps-mod/.claude-plugin/plugin.json' ]"

section "== a mod check that timed out notifies only on the fifth sync in a row for that mod (#3759) =="
# The row for SYNC_MOD_CHECK_TIMEOUTS_TO_NOTIFY in DESIGN.md is proved here, at the shipped default:
# four time outs in a row notify nobody, the fifth does, and in words that never say not loading.
# Everything else about the record (status, an unreadable record, the outcomes that still notify at
# once) is tests/test-sync-mod-check-timeouts.sh, kept out of this file for its length (#2463).
# The stand in answers late the way the bound ends a validation: it raises the alarm it inherited.
M59R="$WORK/mods3759-repo"; M59H="$WORK/mods3759-home"
mkdir -p "$M59R/payload/mods/late-mod/.claude-plugin" "$M59H/mods/late-mod/.claude-plugin"
printf '{ "name": "late-mod" }\n' > "$M59R/payload/mods/late-mod/.claude-plugin/plugin.json"
cp "$M59R/payload/mods/late-mod/.claude-plugin/plugin.json" "$M59H/mods/late-mod/.claude-plugin/plugin.json"
echo '{"hooks":{}}' > "$M59H/settings.json"
M59C="$WORK/mods3759-claude"
cat > "$M59C" <<'M59FAKE'
#!/bin/bash
case "$1 $2" in
  "plugin list") echo '[{"id":"late-mod@inline","enabled":true}]' ;;
  "plugin validate") exec perl -e 'alarm 0 or exit 3; kill "ALRM", $$; sleep 60' ;;
  *) exit 2 ;;
esac
M59FAKE
chmod +x "$M59C"
M59N="$WORK/mods3759-notified"; : > "$M59N"
printf '#!/bin/bash\nwhile [ $# -gt 0 ]; do [ "$1" = -message ] && { printf "%%s\\n" "$2" >> "%s"; shift; }; shift; done\n' "$M59N" > "$WORK/mods3759-notifier"
chmod +x "$WORK/mods3759-notifier"
_m59pull(){ env -u SYNC_MOD_CHECK_TIMEOUTS_TO_NOTIFY SYNC_NO_GIT=1 SYNC_NO_NOTIFY=0 SYNC_NOTIFIER="$WORK/mods3759-notifier" SYNC_CLAUDE_BIN="$M59C" \
  CLAUDE_HOME="$M59H" SYNC_REPO="$M59R" bash "$SCRIPT" pull > "$WORK/mods3759-out" 2>&1 < /dev/null; }
for _m59 in 1 2 3 4; do _m59pull; done
check "#3759 the bound stopped the stand in's validation, so the check ran" "grep -q 'could not check mod late-mod' '$WORK/mods3759-out'"
check "#3759 four time outs in a row for one mod notify nobody" "[ ! -s '$M59N' ]"
_m59pull
check "#3759 the fifth in a row notifies, naming the mod" "grep -q 'could not check mod late-mod' '$M59N'"
check "#3759 and never says a mod is not loading" "! grep -q -i 'not loading' '$M59N'"

suite_alone_result
