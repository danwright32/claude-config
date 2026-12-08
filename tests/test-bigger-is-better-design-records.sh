#!/bin/bash
# In the bigger is better guard's section of docs/mods-design.md, a sentence that cites a run or
# a measurement points at a record a reader can find (claude-config#4247). A record is a
# subsection of that section whose first paragraph starts "Measured on Claude Code" and a version.
# This suite fails when:
#   - a list item or paragraph outside a record uses one of the CITES wordings and holds no link
#     to a record's heading;
#   - a link to a heading, anywhere in the section, names a heading the file does not have.
# What it cannot see: a sentence that cites a run in words CITES does not hold. A sentence that
# states its own figures and the Claude Code they were read on, citing nothing else, is not asked
# for a link, and neither is a decision stated with its date.
# Both rules are run against planted copies of the file as well, so each is seen to fail here.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

DESIGN="$ROOT/docs/mods-design.md"
SECTION='## Bigger is better guard'
CITES='live run|live session|(runs?|records?|measurements?) (below|above)|[Mm]easured (in|on|with) '

# judge <file>: one pass over the file. Prints "STAT blocks=<n> records=<n> citing=<n> links=<n>"
# for the section, then one "FAULT <line>: <why>: <the block's start>" a fault. Returns 2, having
# printed why, when the file cannot be read or holds no such section, so a section that was never
# read is not a clean one.
judge(){
  [ -r "$1" ] || { printf 'CANNOT: %s cannot be read\n' "$1"; return 2; }
  awk -v section="$SECTION" -v cites="$CITES" '
    function slug(h) { h = tolower(h); gsub(/[^a-z0-9 _-]/, "", h); gsub(/ /, "-", h); return h }
    function flush() {
      if (text != "") { nb++; btext[nb] = text; bline[nb] = start; brec[nb] = inrec }
      text = ""
    }
    /^[ \t]*```/ { if (insec) flush(); fence = !fence; next }
    fence { next }
    /^#+ / { h = $0; sub(/^#+ /, "", h); heading[slug(h)] = 1 }
    /^## / {
      if (insec) { flush(); insec = 0 }
      if (index($0, section) == 1) { insec = 1; found = 1 }
      next
    }
    !insec { next }
    /^### / { flush(); head = $0; sub(/^### /, "", head); inrec = 0; pending = 1; next }
    /^[ \t]*$/ { flush(); next }
    {
      if (pending) {
        if ($0 ~ /^Measured on Claude Code [0-9]/) { inrec = 1; record[slug(head)] = 1; nrec++ }
        pending = 0
      }
      if ($0 ~ /^[ \t]*(- |[0-9]+\. )/) flush()
      if (text == "") start = NR
      line = $0; sub(/^[ \t]+/, "", line)
      text = (text == "" ? line : text " " line)
    }
    END {
      if (insec) flush()
      if (!found) { printf "CANNOT: no section headed \"%s\"\n", section; exit 2 }
      for (i = 1; i <= nb; i++) {
        rest = btext[i]; torecord = 0
        while (match(rest, /\]\(#[^)]*\)/)) {
          to = substr(rest, RSTART + 3, RLENGTH - 4); nlinks++
          if (!(to in heading)) faults[++nf] = sprintf("FAULT %d: a link names a heading the file does not have (#%s): %s", bline[i], to, substr(btext[i], 1, 70))
          if (to in record) torecord = 1
          rest = substr(rest, RSTART + RLENGTH)
        }
        if (!brec[i] && btext[i] ~ cites) {
          ncite++
          if (!torecord) faults[++nf] = sprintf("FAULT %d: cites a run or a measurement and links to no record: %s", bline[i], substr(btext[i], 1, 70))
        }
      }
      printf "STAT blocks=%d records=%d citing=%d links=%d\n", nb, nrec, ncite, nlinks
      for (i = 1; i <= nf; i++) print faults[i]
    }
  ' "$1"
}

stat_of(){ printf '%s\n' "$1" | sed -n 's/^STAT .*'"$2"'=\([0-9][0-9]*\).*/\1/p' | head -n 1; }
faults_of(){ printf '%s\n' "$1" | grep -c '^FAULT ' || true; }

# The real file.
out="$(judge "$DESIGN")"; rc=$?
check "the guard's section of the design file is read" "$([ "$rc" -eq 0 ] && echo ok || echo "judge ended $rc: $out")"
if [ "$rc" -eq 0 ]; then
  check "the section holds list items and paragraphs to judge" "$([ "$(stat_of "$out" blocks)" -gt 20 ] && echo ok || echo "only $(stat_of "$out" blocks) were read")"
  check "the section holds a record" "$([ "$(stat_of "$out" records)" -ge 1 ] && echo ok || echo "no subsection starts with what it was measured on")"
  check "the section links to a heading somewhere, so the link rule has something to read" "$([ "$(stat_of "$out" links)" -ge 1 ] && echo ok || echo "no link to a heading was found")"
  check "every sentence citing a run or a measurement links to a record, and every link finds its heading" "$([ "$(faults_of "$out")" -eq 0 ] && echo ok || printf '%s' "$(printf '%s\n' "$out" | grep '^FAULT ')")"
fi

# Planted copies: each rule is seen to fail, and a sentence the rules allow is seen to pass.
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-design-records.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
plant(){   # $1 = name of the copy; stdin = the file
  cat > "$TMP/$1.md"
}
expect_faults(){   # $1 = name  $2 = copy  $3 = how many faults  $4 = a part one fault must hold, or ""
  local o r n
  o="$(judge "$TMP/$2.md")"; r=$?
  n="$(faults_of "$o")"
  if [ "$r" -ne 0 ]; then check "$1" "judge ended $r: $o"; return; fi
  if [ "$n" -ne "$3" ]; then check "$1" "expected $3 faults and read $n: $(printf '%s' "$o" | tr '\n' '|')"; return; fi
  if [ -n "$4" ] && ! printf '%s\n' "$o" | grep -q -F -- "$4"; then check "$1" "no fault holds \"$4\": $(printf '%s' "$o" | tr '\n' '|')"; return; fi
  check "$1" ok
}

base(){
  cat <<'EOF'
# Design

## Another mod

The live run below shows nothing of this mod, and no link is asked of another section.

## Bigger is better guard, a planted copy

- **A line the mod draws.** Each line as a session drew it is under
  [what was measured](#what-a-planted-run-shows).
- A decision stated with its date and no figure: asked by picker on 2026-12-02, he chose the first.
- Seen on Claude Code 2.1.335: the offer reached the hook.

### What a planted run shows

Measured on Claude Code 2.1.335, in a session made for this copy.

- The live run wrote one line, measured in the same session.

## Not design decisions

Measured in a place this suite does not read.
EOF
}

# with_line <a line>: the base with that line added as a list item of the guard's section.
with_line(){ base | awk -v add="$1" '/^- A decision stated/ { print add } { print }'; }

base | plant clean
expect_faults "a planted section whose citing sentence links to its record is clean" clean 0 ""

with_line '- The live run found the line drawn.' | plant cites
expect_faults "a sentence citing a live run with no link to a record is a fault" cites 1 "cites a run or a measurement and links to no record: - The live run found"

with_line '- The call waits on nothing, measured in the run above.' | plant measured
expect_faults "a sentence citing what was measured in a run with no link is a fault" measured 1 "links to no record"

with_line '- The live run shows it, under [another part](#another-mod).' | plant elsewhere
expect_faults "a citing sentence whose link names a heading that is no record is a fault" elsewhere 1 "links to no record"

base | sed 's|^### What a planted run shows|### What a planted run showed|' | plant renamed
expect_faults "a link whose record was renamed is a fault" renamed 1 "a link names a heading the file does not have (#what-a-planted-run-shows)"

base | sed 's|^Measured on Claude Code 2.1.335, in a session|Read in a session|' | plant norecord
expect_faults "a subsection that does not say what it was measured on is no record, so a citing line under it is a fault" norecord 1 "cites a run or a measurement and links to no record: - The live run wrote"

base | sed 's|^## Bigger is better guard, a planted copy|## Some other guard|' | plant nosection
o="$(judge "$TMP/nosection.md")"; r=$?
check "a file with no section for the guard is not read as clean" "$([ "$r" -eq 2 ] && printf '%s' "$o" | grep -q '^CANNOT: no section' && echo ok || echo "judge ended $r: $o")"
o="$(judge "$TMP/absent.md")"; r=$?
check "a file that cannot be read is not read as clean" "$([ "$r" -eq 2 ] && echo ok || echo "judge ended $r: $o")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
