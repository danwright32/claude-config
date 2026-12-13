#!/bin/bash
# check-mod-question-layout.sh <mods dir>: no mod lays a question out in columns of spaces or draws
# a rule across it (claude-config#4501).
#
# Why: a question a guard asks Dan is read in the terminal and in the Claude phone app. The phone
# shows the same text in a proportional font about 30 letters wide, so text padded into columns
# drifts apart and a rule 76 characters wide wraps into six rows (measured on 2026-12-05 from a
# screenshot of the phone app: 31 to 32 letters and 15 box drawing characters a row). The bigger is
# better guard's table of two versions reached him that way. A question is laid out by mod-kit's
# hooks/questionlayout.ts, which places nothing by spaces and draws no rule, and this fails the next
# mod that does either one itself (L613: the shared layout, and the scan for the next hand rolled
# one).
#
# What it names, and what it cannot see, is said at the top of tools/lib/question_layout.py, which
# does the reading: a text of spaces repeated, padEnd and padStart with a fill of spaces, a text
# written out with columns typed as spaces or a rule past mod-kit's NARROW_RULE, a rule repeated
# past it, and a repeat it cannot read. What a column and a rule are is not written here or there:
# each text is handed to laidOut in the mods folder's mod-kit/hooks/shown.ts, which also judges a
# question when it is asked, so the scan and the check of a picker give one verdict on one text
# (claude-config#4512). That takes node, as the mods' own tests do. Every mod's own code is read,
# mod-kit's included, and a mod's copies of mod-kit's hooks are read once, in mod-kit. A line that
# draws no question is excused by that file's list, with its reason.
#
# Exit codes, each distinct (L11): 0 nothing named (the counts are printed, L98), 1 a line named, a
# file unreadable, mod-kit's reading not there or not runnable (no node included), or an entry of
# the list that excuses nothing, 2 the mods folder does not exist, 3 no python3 to read the source
# with.
dir="${1:-}"
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
  echo "check-mod-question-layout: '${dir:-<none given>}' is not a folder, so nothing was checked." >&2
  exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "check-mod-question-layout: python3 is not installed, so no mod's source was read." >&2
  exit 3
fi
# Run isolated (python3 -I), as every caller of tools/lib's readers does (#3082).
READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/question_layout.py"
python3 -I "$READER" "${dir%/}"
rc=$?
# Any exit but 0 and 1 is the reader itself broken, which is never a pass.
if [ "$rc" -gt 1 ]; then
  echo "check-mod-question-layout: the reader exited $rc, so no mod was checked."
  exit 1
fi
exit "$rc"
