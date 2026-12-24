#!/usr/bin/env bash
if [ -f "$T/cost.log" ]; then
  sed 's/^/cost measured (#2918): /' "$T/cost.log"
  for lbl in $several; do
    l="$(grep "^$lbl " "$T/cost.log" | sed -n 1p)"
    n="$(printf '%s\n' "$l" | sed -n 's/.*, samples \([0-9][0-9., ]*\)[;)].*/\1/p' | tr ',' '\n' | grep -c . || true)"
    if [ "${n:-0}" -ge 3 ] 2>/dev/null; then n=ok; else n="${n:-0} reading(s): ${l:-no $lbl line in the cost log}"; fi
    check "the $lbl cost case takes at least 3 readings, whether or not the first passes (#3170)" "$n"
  done
  cost_read="$(grep -v '^suite-cold ' "$T/cost.log" | sed -E -n 's/^([a-z-]+) .*: ([0-9][0-9.]*) \((.*; seconds per reading .*)\)$/\1 \2 (\3)/p')"
  cost_want="$(grep -v -c '^suite-cold ' "$T/cost.log" || true)"
  cost_got="$(printf '%s\n' "$cost_read" | grep -c . || true)"
  notes_before="$notes_n"
  if [ -n "$cost_read" ] && [ "$cost_got" = "$cost_want" ]; then
    cost_note="$(printf 'drafts gate costs on %s, every case but suite-cold, in units of the yardstick and how each was read: %s (#3170)' \
      "$(uname -s)" "$(printf '%s\n' "$cost_read" | paste -s -d '|' - | sed 's/|/ | /g')")"
    suite_note "$cost_note"
    cost_read=ok
  else
    cost_read="${cost_got:-0} of the cost log's ${cost_want:-0} lines matched, so they were not printed: $(cat "$T/cost.log")"
  fi
  check "every cost reading is printed in one note for a passing run too (#3170)" "$cost_read"
  if [ -n "$REPO" ] && [ -f "$REPO/tools/gate-cost-rows.py" ]; then
    printf '          note: %s\n' "${cold_note_text:-}" "${cost_note:-}" > "$T/notes.txt"
    rows="$(python3 -B "$REPO/tools/gate-cost-rows.py" rows "$T/notes.txt" 2>&1)"
    rows_want="$(grep -c . "$T/cost.log" || true)"
    rows_got="$(printf '%s\n' "$rows" | awk -F'\t' 'NR > 1 && NF == 14 && $6 != "-" && $8 != "-" && $9 != "-"' | grep -c . || true)"
    [ "$rows_got" = "$rows_want" ] && rows=ok || rows="the reader found ${rows_got:-0} cases with seconds and yardstick in the notes, of the cost log's ${rows_want:-0}: $rows"
    check "tools/gate-cost-rows.py reads every case's seconds and yardstick from the notes a passing run shows (#3170)" "$rows"
    held_past="$(python3 -B "$REPO/tools/gate-cost-rows.py" shares "$T/notes.txt" 2>&1 | awk -F'\t' '$3 == "past" && $2 + 0 <= 1 { printf "%s at %s of its ceiling; ", $1, $2 } $3 == "past" { n++ } END { if (n == 0) print "no row of the notes is marked a control" }')"
    check "every row marked a control reads past its ceiling, and the notes hold at least one (#4370)" "${held_past:-ok}"
    held="$(python3 -B "$REPO/tools/gate-cost-rows.py" check "$T/cost.log" 2>&1)"
    check "every cost case is judged by its least reading, each its seconds over the yardstick sample its record names, the least or the median of those taken by then, never a figure printed beside it (#3170, #3406)" "$held"
    units_named() {  # <cost log>: ok, or each record whose unit is not the one cost_unit gives it
      local cold
      cold="$(cost_unit suite-cold)"
      python3 -B - "$1" "$cold" <<'PY' 2>&1
import re, sys
wrong, seen = [], 0
for l in open(sys.argv[1], encoding="utf-8", errors="replace"):
    case = l.split(" ", 1)[0]
    m = re.search(r"; yardstick per reading (.*?); yardstick [0-9]+ samples", l)
    if not m:
        continue
    seen += 1
    want = sys.argv[2] if case in ("suite-cold", "suite-live", "suite-slowed") else "least"
    kinds = {"median" if " median of " in " " + p else "least" for p in m.group(1).split(", ")}
    if kinds != {want}:
        wrong.append("%s is divided by the %s sample, not the %s" % (case, " and ".join(sorted(kinds)), want))
print("; ".join(wrong) if wrong else ("ok" if seen else "no record in the cost log names its yardstick"))
PY
    }
    check "each cost case's record names the yardstick sample cost_unit gives it on $(uname -s) (#3406)" "$(units_named "$T/cost.log")"
    if [[ " ${cost_doctors:-} " == *" suite-cold "* ]]; then
      if [ "$(cost_unit suite-cold)" = median ]; then
        sed '/^suite-cold /s/ median of \([0-9]\)/ from \1/g' "$T/cost.log" > "$T/cost-units-doctored.log"
      else
        sed '/^suite-cold /s/ from \([0-9]\)/ median of \1/g' "$T/cost.log" > "$T/cost-units-doctored.log"
      fi
      case "$(units_named "$T/cost-units-doctored.log")" in
        *"suite-cold is divided by the"*) units_doctored=ok ;;
        *) units_doctored="the cold record with its unit word swapped passed: $(units_named "$T/cost-units-doctored.log")" ;;
      esac
      check "a cold record naming the other yardstick sample fails that check (#3406)" "$units_doctored"
    fi
    if [[ " ${cost_doctors:-} " == *" one-lesson "* ]]; then
      python3 -B - "$T/cost.log" > "$T/cost-doctored.log" 2>&1 <<'PY'
import re, sys
line = next(l for l in open(sys.argv[1], encoding="utf-8", errors="replace") if l.startswith("one-lesson "))
greatest = re.search(r"greatest ([0-9.]+)[;)]", line).group(1)
per = re.search(r"yardstick per reading (.*?); yardstick [0-9]+ samples", line).group(1).split(", ")
if per[-1].split(" ")[0] == greatest:
    sys.exit("every yardstick sample was the same, so the greatest cannot stand in for the least")
per[-1] = re.sub(r"^[0-9.]+", greatest, per[-1])
print(re.sub(r"yardstick per reading .*?; yardstick ([0-9]+) samples", lambda m: "yardstick per reading %s; yardstick %s samples" % (", ".join(per), m.group(1)), line).rstrip("\n"))
PY
      doctored="$(python3 -B "$REPO/tools/gate-cost-rows.py" check "$T/cost-doctored.log" 2>&1)"
      if ! grep -q '^one-lesson ' "$T/cost-doctored.log"; then
        echo "SUITE-PART-UNMEASURED #3170: the one lesson record could not be doctored ($(head -c 200 "$T/cost-doctored.log")), so the check of printed only figures was not seen to fail"
      else
        case "$doctored" in
          *"was divided by"*"but the least of the first"*) doctored=ok ;;
          *) doctored="a reading divided by the greatest yardstick sample passed: $doctored" ;;
        esac
        check "a reading divided by a printed only figure, the greatest yardstick sample, fails that check (#3170)" "$doctored"
      fi
    fi
  else
    echo "SUITE-PART-UNMEASURED #3170: no tools/gate-cost-rows.py in a checkout beside this suite, so the printed only cost figures were not checked against the verdicts"
  fi
  note_max="$(sed -n 's/^SUITE_NOTE_MAX="\${SUITE_NOTE_MAX:-\([0-9][0-9]*\)}"$/\1/p' "$DIR/run-all-tests.sh" 2>/dev/null | sed -n 1p)"
  if [ -z "$note_max" ]; then
    notes_before="run-all-tests.sh beside this suite has no line SUITE_NOTE_MAX=\"\${SUITE_NOTE_MAX:-<n>}\" to read the cap from, so whether the readings are shown is unknown"
  elif [ "$notes_before" -lt "$note_max" ]; then
    notes_before=ok
  else
    notes_before="$notes_before note(s) came before it and run-all-tests shows $note_max, so a passing run's log drops the readings"
  fi
  check "the note with every cost reading is among the notes a passing run shows (#3170)" "$notes_before"
fi
if [ -n "$phase_notes" ]; then
  suite_note "$(printf '%s\n%s\n' "$phase_notes" "$live_phase_notes" | awk 'NF { printf "%s%s", (n++ ? " | " : ""), $0 }')"
fi
if [ -n "$phase_notes" ] && [ -n "${note_max:-}" ]; then
  if [ "$notes_n" -gt "$note_max" ]; then
    phase_shown="the phases end at note $notes_n and run-all-tests shows $note_max, so a passing run's log drops some"
  elif [ -n "$ref_tree" ] && [[ "$phase_notes$live_phase_notes" != *"as this tree has it"* ]]; then
    phase_shown="no phases of this tree's copy were printed: $phase_notes"
  else
    phase_shown=ok
  fi
  check "where both cold judgements of bash tests/test-claude-sync.sh spent their time is among the notes a passing run shows (#3170, #4870)" "$phase_shown"
fi
unset SLACK_GATE_COST_LOG
