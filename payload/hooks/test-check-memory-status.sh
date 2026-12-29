#!/usr/bin/env bash
# Tests for check-memory-status.sh, which reads a memory folder for lines pairing a pull request or
# issue with a status word, asks GitHub for the real state, and prints the lines that disagree
# (claude-config#3552). A memory line is believed by every session that loads it, so a copied
# status that GitHub no longer reports is told to each of them until something compares the two.
#
# The point of the check is that its outcomes never read alike (L11, L98): a line that AGREES
# prints nothing; one that DISAGREES is printed (exit 1); one that COULD NOT BE CHECKED (gh missing,
# not signed in, no network, a repository this account cannot see, a rate limit, a timeout) is
# printed as exactly that and never counted as agreeing (exit 3); one naming a number with NO
# REPOSITORY is skipped and said to be, never guessed; and one STARTING LIKE A LINK DEFINITION is
# not read and said to be. Those last two share exit 4, and each has its own notice and count.
#
# gh is never the real one here: a stand in sits first on this suite's PATH, answers from a table
# the test writes, and logs every call, so the suite needs no network and can count calls (one per
# distinct reference, never one per line). Every repository name below is invented.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$DIR/check-memory-status.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}
has() { # has <text> <needle>  -> ok, or what was missing
  case "$1" in *"$2"*) echo ok ;; *) echo "missing '$2' in: $1" ;; esac
}
lacks() { # lacks <text> <needle>
  case "$1" in *"$2"*) echo "unexpected '$2' in: $1" ;; *) echo ok ;; esac
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.memstatus.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-check-memory-status: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# ---------------------------------------------------------------------------
# The stand in for gh. It answers `gh api repos/<owner>/<repo>/issues/<n> --jq ...` from a table of
# "<api path>|<exit code>|<what it prints>" lines, logs the api path of every call, and can be made
# to hang so the time limits are exercised. A path missing from the table answers as GitHub does for
# a repository this account cannot see.
# ---------------------------------------------------------------------------
mkdir -p "$TMPROOT/bin"
cat > "$TMPROOT/bin/gh" <<'STUB'
#!/usr/bin/env bash
path="${2:-}"
printf '%s\n' "$path" >> "$GH_FAKE_LOG"
if [ -n "${GH_FAKE_SLEEP:-}" ]; then sleep "$GH_FAKE_SLEEP"; fi
while IFS='|' read -r p rc out; do
  if [ "$p" = "$path" ]; then
    printf '%s\n' "$out"
    exit "$rc"
  fi
done < "$GH_FAKE_TABLE"
echo "gh: Not Found (HTTP 404)" >&2
exit 1
STUB
chmod +x "$TMPROOT/bin/gh"

n=0
run() { # run <folder> <table body> [VAR=value ...]  -> sets OUT, RC, CALLS (the logged api paths)
  local folder="$1" table="$2"; shift 2
  n=$((n + 1))
  printf '%s\n' "$table" > "$TMPROOT/table.$n"
  : > "$TMPROOT/log.$n"
  OUT="$(env PATH="$TMPROOT/bin:$PATH" GH_FAKE_TABLE="$TMPROOT/table.$n" GH_FAKE_LOG="$TMPROOT/log.$n" "$@" bash "$CHECK" "$folder" 2>&1)"
  RC=$?
  CALLS="$(cat "$TMPROOT/log.$n")"
}
mem() { # mem <folder name> <MEMORY.md body> [<entry file name> <body>]...  -> prints the folder
  local d="$TMPROOT/$1"; shift
  mkdir -p "$d"
  printf '%s\n' "$1" > "$d/MEMORY.md"; shift
  while [ "$#" -ge 2 ]; do printf '%s\n' "$2" > "$d/$1"; shift 2; done
  printf '%s' "$d"
}
calls_to() { # calls_to <api path>  -> how many times the last run asked for it
  local c=0 l
  while IFS= read -r l; do [ "$l" = "$1" ] && c=$((c + 1)); done <<EOF
$CALLS
EOF
  echo "$c"
}

OPEN_PR='pull-request open none'
MERGED_PR='pull-request closed 2026-09-07T12:00:00Z'
CLOSED_PR='pull-request closed none'
OPEN_ISSUE='issue open none'
CLOSED_ISSUE='issue closed none'

# ---------------------------------------------------------------------------
# AGREES: a line whose status matches GitHub prints nothing for that line, and the run is clean.
# ---------------------------------------------------------------------------
d="$(mem agrees "# Memory
- [Thing](thing.md): fixture-org/alpha#10 is still open, see it")"
run "$d" "repos/fixture-org/alpha/issues/10|0|$OPEN_PR"
check "a line that agrees with GitHub exits 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "and prints nothing for that line" "$(lacks "$OUT" "line 2")"
check "and the summary counts it as agreeing" "$(has "$OUT" "1 agree")"
check "and GitHub was asked once" "$([ "$(calls_to repos/fixture-org/alpha/issues/10)" -eq 1 ] && echo ok || echo "calls: $CALLS")"

# ---------------------------------------------------------------------------
# DISAGREES: a merged pull request written as open, the fault this check exists for. The output
# names the file, the line number and GitHub's state.
# ---------------------------------------------------------------------------
d="$(mem disagrees "# Memory
- intro line
- [Work PR](work-pr.md): fixture-org/beta#11 open, awaiting review")"
run "$d" "repos/fixture-org/beta/issues/11|0|$MERGED_PR"
check "a line GitHub contradicts exits 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
check "and names the memory file" "$(has "$OUT" "MEMORY.md")"
check "and the line number" "$(has "$OUT" "line 3")"
check "and the reference" "$(has "$OUT" "fixture-org/beta#11")"
check "and the state GitHub reports" "$(has "$OUT" "merged")"
check "and never the line's own text, since memory is private and only the number is needed" "$(lacks "$OUT" "Work PR")"

# ---------------------------------------------------------------------------
# A LEAD, NOT A VERDICT: the check cannot tell which reference a status word is about, or whether
# the line denies it, quotes it, or uses it of something else. So it prints only what it measured,
# that the line names the reference and holds the word, and GitHub's state, never that the line
# "says" the reference is in that state. Each line below fits none of its words and is still printed,
# in exactly these words.
# ---------------------------------------------------------------------------
lead_case() { # lead_case <what> <MEMORY.md line> <table line> <the exact line the check must print>
  d="$(mem "lead$n" "$2")"
  run "$d" "$3"
  check "$1: printed as a lead in exactly these words" "$(has "$OUT" "check-memory-status: $4")"
  check "$1: never says the line states the reference's status" "$(lacks "$OUT" " says ")"
  check "$1: still exits 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
  check "$1: and says a printed line is a lead to read" "$(has "$OUT" "a lead for a person to read")"
}
lead_case "two references on one line in different states" \
  "- fixture-org/lead#1 merged, fixture-org/other#2 still open" \
  "repos/fixture-org/lead/issues/1|0|$MERGED_PR
repos/fixture-org/other/issues/2|0|$OPEN_PR" \
  'MEMORY.md line 1 names 2 references and holds "still open"; GitHub reports fixture-org/lead#1 merged.'
lead_case "a word the line denies" \
  "- fixture-org/lead#3 is no longer open, it was closed" \
  "repos/fixture-org/lead/issues/3|0|$CLOSED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#3 and holds "open"; GitHub reports it closed.'
lead_case "a word in the past tense" \
  "- fixture-org/lead#4 was open for a week, merged in September" \
  "repos/fixture-org/lead/issues/4|0|$MERGED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#4 and holds "open"; GitHub reports it merged.'
lead_case "open used as a verb" \
  "- fixture-org/lead#5 merged; open a new ticket for the docs" \
  "repos/fixture-org/lead/issues/5|0|$MERGED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#5 and holds "open"; GitHub reports it merged.'
lead_case "a hyphenated word holding open" \
  "- fixture-org/lead#6 merged the open-source license change" \
  "repos/fixture-org/lead/issues/6|0|$MERGED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#6 and holds "open"; GitHub reports it merged.'
lead_case "a quoted status word" \
  "- fixture-org/lead#7 merged; the old note said \"pending\"" \
  "repos/fixture-org/lead/issues/7|0|$MERGED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#7 and holds "pending"; GitHub reports it merged.'
lead_case "a status word about something else on the line" \
  "- fixture-org/lead#13 merged; the vendor check is still pending" \
  "repos/fixture-org/lead/issues/13|0|$MERGED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#13 and holds "pending"; GitHub reports it merged.'
lead_case "a status word in a link's text" \
  "- [Open questions on fixture-org/lead#8](open-questions.md): merged in September" \
  "repos/fixture-org/lead/issues/8|0|$MERGED_PR" \
  'MEMORY.md line 1 names fixture-org/lead#8 and holds "open"; GitHub reports it merged.'

# A link whose text is the same reference it points at names ONE reference, so its line is printed
# once and counted once.
d="$(mem linktwice "- [fixture-org/lead#10](https://github.com/fixture-org/lead/pull/10) still open")"
run "$d" "repos/fixture-org/lead/issues/10|0|$MERGED_PR"
check "a link naming its own reference as its text is printed once" "$([ "$(printf '%s\n' "$OUT" | grep -c 'line 1 names')" -eq 1 ] && echo ok || echo "$OUT")"
check "and as one reference, not two" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/lead#10 and holds "still open"; GitHub reports it merged.')"
check "and counted once" "$(has "$OUT" "1 do not fit")"

# "not merged" agrees with an open or closed pull request and disagrees with a merged one. Case is
# ignored: "NOT merged" is the same words as "not merged".
d="$(mem notmerged "- fixture-org/beta#12 open against main, NOT merged
- fixture-org/beta#13 NOT merged")"
run "$d" "repos/fixture-org/beta/issues/12|0|$OPEN_PR
repos/fixture-org/beta/issues/13|0|$MERGED_PR"
check "'not merged' on a merged pull request is reported, whatever its case" "$(has "$OUT" "line 2")"
check "and 'open, not merged' on an open one is not" "$(lacks "$OUT" "line 1 ")"
check "and the run exits 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"

# An issue: "pending" on a closed issue disagrees, and says closed rather than merged.
d="$(mem issue "- fixture-org/gamma#7 pending")"
run "$d" "repos/fixture-org/gamma/issues/7|0|$CLOSED_ISSUE"
check "a status word on a closed issue is reported as closed" "$(has "$OUT" "closed")"
check "and an issue is never called merged" "$(lacks "$OUT" "merged")"
check "and exits 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"

# A closed, unmerged pull request said to be awaiting something is stale too.
d="$(mem closedpr "- fixture-org/gamma#8 awaiting a reviewer")"
run "$d" "repos/fixture-org/gamma/issues/8|0|$CLOSED_PR"
check "'awaiting' on a pull request closed without merging is reported" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"

# A full GitHub link names its repository as well as owner/repo#N does.
d="$(mem url "- see https://github.com/fixture-org/delta/pull/21 still open")"
run "$d" "repos/fixture-org/delta/issues/21|0|$MERGED_PR"
check "a pull request link is read as its repository and number" "$(has "$OUT" "fixture-org/delta#21")"
check "and a stale one is reported" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
d="$(mem urlwww "- see https://www.github.com/fixture-org/delta/pull/23 still open")"
run "$d" "repos/fixture-org/delta/issues/23|0|$MERGED_PR"
check "a www.github.com link is read as its repository and number" "$(has "$OUT" "fixture-org/delta#23")"
check "and a stale one is printed" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
d="$(mem urlissue "- https://github.com/fixture-org/delta/issues/22 pending")"
run "$d" "repos/fixture-org/delta/issues/22|0|$OPEN_ISSUE"
check "an issue link that agrees is clean" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"

# ---------------------------------------------------------------------------
# NOT A PAIR: a number with no status word, a status word with no number, and a word that only
# CONTAINS a status word. None is reported, and none costs a call.
# ---------------------------------------------------------------------------
d="$(mem notpairs "- fixture-org/eps#30 merged last week, see it
- the vendor check is still pending
- awaiting nothing in particular
- fixture-org/eps#31 was opened and then reopened")"
run "$d" "repos/fixture-org/eps/issues/30|0|$OPEN_PR
repos/fixture-org/eps/issues/31|0|$MERGED_PR"
check "a number with no status word, or a status word with no number, is not reported" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "and GitHub is never asked about a number with no status word" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and 'opened' or 'reopened' is not the word 'open'" "$(lacks "$OUT" "line 4")"
check "and the run says it found no pair rather than passing silently" "$(has "$OUT" "no line")"

# A status word inside a reference's own name is not a status: an organization or repository named
# with "open" or "pending" in it says nothing about the pull request.
d="$(mem inref "- https://github.com/open-fixture/pending-repo/pull/32 merged last week
- open-fixture/awaiting-repo#33 merged")"
run "$d" "repos/open-fixture/pending-repo/issues/32|0|$OPEN_PR
repos/open-fixture/awaiting-repo/issues/33|0|$OPEN_PR"
check "a status word inside a reference's name is not read as a status" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "and costs no call" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"

# Nor is one in a link: a link's text naming the repository it points at, a link to a repository
# rather than a pull request, or the file a link points at.
names_case() { # names_case <what> <MEMORY.md line> <table line>
  d="$(mem "names$n" "$2")"
  run "$d" "$3"
  check "$1: is not read as a status" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
  check "$1: costs no call" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
  check "$1: and the line is neither a status line nor a skipped one" "$(has "$OUT" "nothing to check")"
  check "$1: and nothing is said about definitions" "$(lacks "$OUT" "link definition")"
}
names_case "a link whose text is repo#N holding open" \
  "- [open-fixture#5](https://github.com/fixture-org/open-fixture/pull/5) merged" \
  "repos/fixture-org/open-fixture/issues/5|0|$MERGED_PR"
names_case "a link to a repository whose name holds pending" \
  "- fixture-org/ref#6 merged, see https://github.com/fixture-org/pending-tracker" \
  "repos/fixture-org/ref/issues/6|0|$MERGED_PR"
names_case "a link to an entry file whose name holds pending" \
  "- [Notes on fixture-org/ref#9](pending-notes.md) merged" \
  "repos/fixture-org/ref/issues/9|0|$MERGED_PR"

# A reference starts the line or follows any character that cannot be part of a path, that is
# anything but a letter, digit, underscore, dot, slash or hyphen. The tail of a longer path shaped
# like owner/repo#N is not one: it is never sent to GitHub and never printed.
d="$(mem edgeless "- payload/hooks/x#5 still pending")"
run "$d" "repos/hooks/x/issues/5|0|$MERGED_PR"
check "the tail of a longer path is not taken for a reference" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and is not printed" "$(lacks "$OUT" "x#5")"
d="$(mem edges "fixture-org/edge#1 open
- (fixture-org/edge#2) open
- [fixture-org/edge#3] open
- \"fixture-org/edge#4\" open
- 'fixture-org/edge#5' open
- see fixture-org/edge#6 open
- see,fixture-org/edge#7 open
- see:fixture-org/edge#8 open")"
run "$d" "repos/fixture-org/edge/issues/1|0|$OPEN_PR
repos/fixture-org/edge/issues/2|0|$OPEN_PR
repos/fixture-org/edge/issues/3|0|$OPEN_PR
repos/fixture-org/edge/issues/4|0|$OPEN_PR
repos/fixture-org/edge/issues/5|0|$OPEN_PR
repos/fixture-org/edge/issues/6|0|$OPEN_PR
repos/fixture-org/edge/issues/7|0|$OPEN_PR
repos/fixture-org/edge/issues/8|0|$OPEN_PR"
for k in 1 2 3 4 5 6 7 8; do
  check "a reference at the start of a line or after a character that cannot be part of a path is looked up ($k)" "$([ "$(calls_to "repos/fixture-org/edge/issues/$k")" -eq 1 ] && echo ok || echo "calls: $CALLS")"
done
check "and all eight agree" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
# A dot or an underscore is part of a path too, so what follows one is the tail of a longer name.
d="$(mem leftdot "- see notes.d/fixture-deal#2 still pending")"
run "$d" "repos/d/fixture-deal/issues/2|0|$MERGED_PR"
check "a path tail after a dot is not taken for a reference" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and is not printed" "$(lacks "$OUT" "fixture-deal#2")"
d="$(mem leftunderscore "- see notes_d/fixture-deal#3 still pending")"
run "$d" "repos/d/fixture-deal/issues/3|0|$MERGED_PR"
check "a path tail after an underscore is not taken for a reference" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and is not printed" "$(lacks "$OUT" "fixture-deal#3")"

# A number followed by a hyphen, a letter or an underscore is part of a longer name (a heading
# anchor such as #3-rollout), so it is neither sent nor printed.
d="$(mem rightedge "- fixture-org/anchor#3-rollout pending
- fixture-org/anchor#39abc pending
- fixture-org/anchor#7_x pending")"
run "$d" "repos/fixture-org/anchor/issues/3|0|$MERGED_PR
repos/fixture-org/anchor/issues/39|0|$MERGED_PR
repos/fixture-org/anchor/issues/7|0|$MERGED_PR"
check "a number followed by a hyphen, a letter or an underscore is not a reference" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and is not printed as one" "$(lacks "$OUT" "fixture-org/anchor#")"
d="$(mem rightok "- still open: fixture-org/edge#9.
- still open: fixture-org/edge#10")"
run "$d" "repos/fixture-org/edge/issues/9|0|$OPEN_PR
repos/fixture-org/edge/issues/10|0|$OPEN_PR"
check "a reference before a full stop is still looked up" "$([ "$(calls_to repos/fixture-org/edge/issues/9)" -eq 1 ] && echo ok || echo "calls: $CALLS")"
check "and one at the end of the line" "$([ "$(calls_to repos/fixture-org/edge/issues/10)" -eq 1 ] && echo ok || echo "calls: $CALLS")"

# A link's target is a file or a page, never a reference, unless it is a github.com pull or issues
# link: a heading anchor, or a path in the shape owner/repo#N, there is neither sent to GitHub nor
# printed.
names_case "a link to a heading anchor in an entry file" \
  "- [rollout](notes/decisions.md#3-rollout) pending" \
  "repos/notes/decisions.md/issues/3|0|$MERGED_PR"
names_case "a link to a path in the shape owner/repo#N" \
  "- [the plan](fixture-org/notes#4) still pending" \
  "repos/fixture-org/notes/issues/4|0|$MERGED_PR"
names_case "a link with a title to a path in the shape owner/repo#N" \
  "- [the plan](fixture-org/notes#4 \"draft\") still pending" \
  "repos/fixture-org/notes/issues/4|0|$MERGED_PR"
names_case "an image whose file is a path in the shape owner/repo#N" \
  "- ![diagram](fixture-org/img#5) pending" \
  "repos/fixture-org/img/issues/5|0|$MERGED_PR"
d="$(mem targetbeside "- fixture-org/anchor#64 open, see [plan](notes/plan.md#2-steps)")"
run "$d" "repos/fixture-org/anchor/issues/64|0|$OPEN_PR"
check "a link target beside a real reference costs no call of its own" "$([ "$CALLS" = "repos/fixture-org/anchor/issues/64" ] && echo ok || echo "calls: $CALLS")"
check "and the real reference agrees, exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
# The link's text is the part a person wrote as the reference, so it is still read.
d="$(mem linktextref "- [fixture-org/anchor#9](plan.md) still open")"
run "$d" "repos/fixture-org/anchor/issues/9|0|$MERGED_PR"
check "a reference written as a link's text is looked up" "$([ "$(calls_to repos/fixture-org/anchor/issues/9)" -eq 1 ] && echo ok || echo "calls: $CALLS")"
check "and printed when it does not fit" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/anchor#9 and holds "still open"; GitHub reports it merged.')"

# A line whose first thing is [label]: (after up to three spaces) is where a reference style link
# points when it is a real definition, and is shown as text when it is prose that only starts that
# way. Telling the two apart needs Markdown's whole grammar for targets and titles, so the check does
# not try: such a line is NOT READ, whatever follows the colon, and nothing on it is sent to GitHub
# or printed as a lead. It is never passed over in silence either: a line that holds a reference (or
# a bare number) and a status word, the lines that would have been checked or skipped had they been
# read, is counted and listed by number for a person to read, and the run exits 4.
def_case() { # def_case <what> <MEMORY.md body> <table line> <where, as listed>
  d="$(mem "def$n" "$2")"
  run "$d" "$3"
  check "$1: nothing is sent to GitHub" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
  check "$1: no lead is printed" "$(lacks "$OUT" "GitHub reports")"
  check "$1: the line is counted as not read" "$(has "$OUT" "did not read 1 line(s) starting like a Markdown link definition")"
  check "$1: and listed by number" "$(has "$OUT" "($4)")"
  check "$1: and the closing line counts it" "$(has "$OUT" "1 line(s) starting like a link definition were not read")"
  check "$1: exit 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
}
def_case "a status word in the label, a bare target" \
  "[pending]: fixture-org/notes#6" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a status word in the label, a bare target and no space after the colon" \
  "[pending]:fixture-org/notes#6" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a status word in the label, a target in angle brackets" \
  "[pending]: <fixture-org/notes#2>" \
  "repos/fixture-org/notes/issues/2|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a status word in a title in double quotes, on the second line" \
  "- [the plan][p] is the doc
[p]: fixture-org/notes#6 \"pending\"" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 2"
def_case "a status word in a title in single quotes" \
  "[p]: fixture-org/notes#6 'pending'" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a status word in a title in parentheses" \
  "[p]: fixture-org/notes#6 (pending)" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a status word in the title, a pull request link as the target" \
  "[pr]: https://github.com/fixture-org/defs/pull/8 \"still open\"" \
  "repos/fixture-org/defs/issues/8|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a title followed by spaces" \
  "[p]: fixture-org/notes#6 \"pending\"   " \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a bare target followed by spaces" \
  "[pending]: fixture-org/notes#6   " \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a title, a tab after the colon" \
  "[p]:"$'\t'"fixture-org/notes#1 \"pending\"" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a target in angle brackets, no space after the colon" \
  "[p]:<fixture-org/notes#2> \"pending\"" \
  "repos/fixture-org/notes/issues/2|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a title, no space after the colon" \
  "[p]:fixture-org/notes#1 \"pending\"" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a part in parentheses only, no space after the colon" \
  "[pending]:(fixture-org/notes#18)" \
  "repos/fixture-org/notes/issues/18|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a part in parentheses only, after a space" \
  "[pending]: (fixture-org/notes#18)" \
  "repos/fixture-org/notes/issues/18|0|$MERGED_PR" "MEMORY.md line 1"
# Whatever the target and title look like after the colon, the line is not read.
def_case "an angle bracket target holding a space" \
  "[p]: <fixture-org/notes#11 pending>" \
  "repos/fixture-org/notes/issues/11|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a target in parentheses followed by a title" \
  "[p]: (fixture-org/notes#12) \"pending\"" \
  "repos/fixture-org/notes/issues/12|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a title holding escaped quotes" \
  "[p]: fixture-org/notes#13 \"a \\\"pending\\\" b\"" \
  "repos/fixture-org/notes/issues/13|0|$MERGED_PR" "MEMORY.md line 1"
def_case "up to three spaces before the label" \
  "   [p]: fixture-org/notes#1 pending" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR" "MEMORY.md line 1"
# Inside a label a backslash and the character after it are part of the label, so the label ends at
# the first bracket that is not escaped, and that bracket must be followed by the colon.
def_case "a label holding an escaped closing bracket" \
  "[a\\]b]: fixture-org/notes#9 \"pending\"" \
  "repos/fixture-org/notes/issues/9|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a label holding an escaped opening bracket" \
  "[a\\[b]: fixture-org/notes#10 \"pending\"" \
  "repos/fixture-org/notes/issues/10|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a label ending in an escaped backslash, which closes at the bracket after it" \
  "[a\\\\]: fixture-org/notes#14 \"pending\"" \
  "repos/fixture-org/notes/issues/14|0|$MERGED_PR" "MEMORY.md line 1"
# A line that starts with a bracket and never closes it before a colon is prose, and is read.
d="$(mem defopen "[note: fixture-org/defs#24 still open
[a\\]: fixture-org/defs#25 still open")"
run "$d" "repos/fixture-org/defs/issues/24|0|$MERGED_PR
repos/fixture-org/defs/issues/25|0|$MERGED_PR"
check "a bracket never closed before the colon is read as prose" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/defs#24 and holds "still open"; GitHub reports it merged.')"
check "and so is a bracket whose only closing bracket is escaped" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/defs#25 and holds "still open"; GitHub reports it merged.')"
check "and neither is counted as not read" "$(lacks "$OUT" "did not read")"
# Every line is cleaned before anything reads it: a byte order mark at the very start of a file's
# first line, and a carriage return at either end of any line, are dropped. So nothing invisible
# before the label turns a line starting like a definition into prose.
BOM=$'\xef\xbb\xbf'; CR=$'\r'
def_case "a byte order mark before the label on a file's first line" \
  "${BOM}[p]: fixture-org/notes#17 \"pending\"" \
  "repos/fixture-org/notes/issues/17|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a byte order mark and three spaces before the label" \
  "${BOM}   [p]: fixture-org/notes#34 \"pending\"" \
  "repos/fixture-org/notes/issues/34|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a carriage return before the label" \
  "${CR}[p]: fixture-org/notes#19 \"pending\"" \
  "repos/fixture-org/notes/issues/19|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a carriage return at the end of the line" \
  "[p]: fixture-org/notes#20 \"pending\"${CR}" \
  "repos/fixture-org/notes/issues/20|0|$MERGED_PR" "MEMORY.md line 1"
# Prose is read the same with CRLF endings as with LF: same calls, same leads, same exit.
CRLF_TABLE="repos/fixture-org/crlf/issues/1|0|$OPEN_PR
repos/fixture-org/crlf/issues/2|0|$MERGED_PR
repos/fixture-org/crlf/issues/3|0|$CLOSED_ISSUE"
d="$(mem crlflf "# Memory
- fixture-org/crlf#1 still open
- https://github.com/fixture-org/crlf/pull/2 pending
- fixture-org/crlf#3 awaiting triage
- PR #40 open")"
run "$d" "$CRLF_TABLE"
lf_out="$OUT"; lf_rc="$RC"; lf_calls="$CALLS"
d="$(mem crlfcrlf "# Memory${CR}
- fixture-org/crlf#1 still open${CR}
- https://github.com/fixture-org/crlf/pull/2 pending${CR}
- fixture-org/crlf#3 awaiting triage${CR}
- PR #40 open${CR}")"
run "$d" "$CRLF_TABLE"
check "a CRLF file of prose status lines makes the same calls as with LF endings" "$([ "$CALLS" = "$lf_calls" ] && echo ok || echo "calls: $CALLS against $lf_calls")"
check "and prints the same output" "$([ "$OUT" = "$lf_out" ] && echo ok || echo "out: $OUT against $lf_out")"
check "and exits the same" "$([ "$RC" -eq "$lf_rc" ] && echo ok || echo "rc $RC against $lf_rc")"
check "and that output holds the lead for the merged pull request" "$(has "$OUT" 'MEMORY.md line 3 names fixture-org/crlf#2 and holds "pending"; GitHub reports it merged.')"
check "and the lead for the closed issue" "$(has "$OUT" 'MEMORY.md line 4 names fixture-org/crlf#3 and holds "awaiting"; GitHub reports it closed.')"
d="$(mem gluedplace "- pending fixture-org/glued#4open then fixture-org/glued#4")"
run "$d" "repos/fixture-org/glued/issues/4|0|$MERGED_PR"
check "#4024 a reference is taken out where it was matched, not at an earlier place its text occurs" "$(has "$OUT" 'names fixture-org/glued#4 and holds "pending"; GitHub reports it merged.')"
d="$(mem gluedurl "- https://github.com/fixture-org/glued/pull/4open")"
run "$d" "repos/fixture-org/glued/issues/4|0|$MERGED_PR"
check "#4024 a status word glued to the number of a link is no status and the link names no issue" "$([ -z "$CALLS" ] && [ "$RC" -eq 0 ] && echo ok || echo "rc $RC, calls: $CALLS")"
d="$(mem gluedfront "- openhttps://github.com/fixture-org/glued/pull/4 and openhttps://example.com/x")"
run "$d" "repos/fixture-org/glued/issues/4|0|$MERGED_PR"
check "#4024 nor is a word glued to the front of a link, once the link is taken out" "$([ -z "$CALLS" ] && [ "$RC" -eq 0 ] && echo ok || echo "rc $RC, calls: $CALLS")"
d="$(mem gluedbare "- pending: #4open")"
run "$d" ""
check "#4024 a bare number with a word glued to it names no issue, so its line is not counted as skipped" "$([ "$RC" -eq 0 ] && has "$OUT" 'nothing to check' || echo "rc $RC, out: $OUT")"
d="$(mem gluedpunct "- https://github.com/fixture-org/glued/pull/4, open; (fixture-org/glued#5)")"
run "$d" "repos/fixture-org/glued/issues/4|0|$MERGED_PR
repos/fixture-org/glued/issues/5|0|$MERGED_PR"
check "#4024 while a link and a reference that end at punctuation are both still read" "$(has "$OUT" 'names 2 references and holds "open"; GitHub reports fixture-org/glued#4 merged.
check-memory-status: MEMORY.md line 1 names 2 references and holds "open"; GitHub reports fixture-org/glued#5 merged.')"
d="$(mem gluedamp "- https://github.com/fixture-org/glued/pull/4&tab still open")"
run "$d" "repos/fixture-org/glued/issues/4|0|$MERGED_PR"
check "#4024 a link followed by an ampersand is taken out once, and its line is read" "$(has "$OUT" 'names fixture-org/glued#4 and holds "still open"')"
d="$(mem gluedem "- __https://github.com/fixture-org/glued/pull/4__ still open
- pending _https://github.com/fixture-org/glued/pull/5_")"
run "$d" "repos/fixture-org/glued/issues/4|0|$MERGED_PR
repos/fixture-org/glued/issues/5|0|$MERGED_PR"
check "#4024 a link in emphasis is read, and what follows the emphasis with it" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/glued#4 and holds "still open"; GitHub reports it merged.')"
check "#4024 and so is one whose emphasis ends the line" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/glued#5 and holds "pending"; GitHub reports it merged.')"
d="$(mem gluedbareem "- __#4__ still open
- pending: __PR #40__
- pending: #4open
- pending: #7_x")"
run "$d" ""
check "#4024 a bare number in emphasis is counted as skipped, and one with a word glued to it is not" "$(has "$OUT" '(MEMORY.md lines 1, 2)')"
d="$(mem crlfendlf "- pending fixture-org/crlf#4open then fixture-org/crlf#4")"
run "$d" "repos/fixture-org/crlf/issues/4|0|$MERGED_PR"
endlf_out="$OUT"; endlf_rc="$RC"; endlf_calls="$CALLS"
check "a reference at the end of a line is looked up with LF endings" "$([ "$CALLS" = "repos/fixture-org/crlf/issues/4" ] && [ "$RC" -eq 1 ] && echo ok || echo "rc $RC, calls: $CALLS")"
d="$(mem crlfendcrlf "- pending fixture-org/crlf#4open then fixture-org/crlf#4${CR}")"
run "$d" "repos/fixture-org/crlf/issues/4|0|$MERGED_PR"
check "and with a CRLF ending it makes the same calls" "$([ "$CALLS" = "$endlf_calls" ] && echo ok || echo "calls: $CALLS against $endlf_calls")"
check "and prints the same output" "$([ "$OUT" = "$endlf_out" ] && echo ok || echo "out: $OUT against $endlf_out")"
check "and exits the same" "$([ "$RC" -eq "$endlf_rc" ] && echo ok || echo "rc $RC against $endlf_rc")"
# A byte order mark before a first line that is prose leaves it read as before.
d="$(mem bomprose "${BOM}fixture-org/bom#1 still open")"
run "$d" "repos/fixture-org/bom/issues/1|0|$MERGED_PR"
check "a byte order mark before a prose first line: the reference is looked up" "$([ "$CALLS" = "repos/fixture-org/bom/issues/1" ] && echo ok || echo "calls: $CALLS")"
check "and the line printed" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/bom#1 and holds "still open"; GitHub reports it merged.')"
# A byte that is not valid UTF-8 must not make a line vanish: in a UTF-8 locale bash's pattern match
# fails on any text holding one, so these rows run under a UTF-8 locale this machine has, whatever
# the suite's own locale. Where bash's =~ reads such a byte without tripping, the rows pass with or
# without the fix, so they are not run and the suite says UNMEASURED (L411).
# Each line is read or counted exactly as it would be without the byte.
. "$DIR/lib/test_bad_byte_locale.sh" || { fail=$((fail + 1)); echo "FAIL: lib/test_bad_byte_locale.sh is missing, so the rows with a byte that is not UTF-8 have no locale to run under"; }
BAD_BYTE_LOCALE="$(bad_byte_locale)"
if bad_byte_measured regex "a memory line holding a byte that is not UTF-8"; then
  FF=$'\xff'; U8="LC_ALL=$BAD_BYTE_LOCALE"
  d="$(mem badlist "- fixture-org/bad#161 ${FF} still open")"
  run "$d" "repos/fixture-org/bad/issues/161|0|$MERGED_PR" "$U8"
  check "an invalid byte in a list item: the reference is still looked up" "$([ "$CALLS" = "repos/fixture-org/bad/issues/161" ] && echo ok || echo "calls: $CALLS")"
  check "and the line printed as a lead" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/bad#161 and holds "still open"; GitHub reports it merged.')"
  check "and exit 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
  d="$(mem baddef "[p]: fixture-org/bad#162 ${FF} \"pending\"")"
  run "$d" "repos/fixture-org/bad/issues/162|0|$MERGED_PR" "$U8"
  check "an invalid byte in a line starting like a definition: nothing is sent" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
  check "and the line is counted and listed as not read" "$(has "$OUT" "did not read 1 line(s) starting like a Markdown link definition, [label]:, that pair a number with a status word (MEMORY.md line 1)")"
  check "and exit 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
  d="$(mem badbare "- PR #40 ${FF} open")"
  run "$d" "" "$U8"
  check "an invalid byte in a status line with no repository: the line is still skipped and said to be" "$(has "$OUT" "skipped 1 line(s) naming a number with no repository (MEMORY.md line 1)")"
  check "and exit 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
  d="$(mem badstart "${FF}- fixture-org/bad#163 still open")"
  run "$d" "repos/fixture-org/bad/issues/163|0|$MERGED_PR" "$U8"
  check "an invalid byte at the very start of the file: the reference is still looked up" "$([ "$CALLS" = "repos/fixture-org/bad/issues/163" ] && echo ok || echo "calls: $CALLS")"
  check "and the line printed as a lead" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/bad#163 and holds "still open"; GitHub reports it merged.')"
  # The locale is put back after a line with such a byte, so a valid line after it is read as it is
  # alone: in UTF-8 an e-acute is a letter, so "<e-acute>open" holds no status word.
  EA=$'\xc3\xa9'
  d="$(mem badthenvalid "- fixture-org/bad#164 ${FF} still open
- fixture-org/bad#165 ${EA}open")"
  run "$d" "repos/fixture-org/bad/issues/164|0|$MERGED_PR
repos/fixture-org/bad/issues/165|0|$MERGED_PR" "$U8"
  check "a valid line after a line with an invalid byte is read as it is alone: only the first line's reference is looked up" "$([ "$CALLS" = "repos/fixture-org/bad/issues/164" ] && echo ok || echo "calls: $CALLS")"
  check "and only the first line is printed" "$(lacks "$OUT" "fixture-org/bad#165")"
  # A known limit: the byte ends a number as any character but a digit would, so the number before
  # it is the one sent, as under the C locale.
  d="$(mem badnumber "- fixture-org/bad#30${FF}3 still open")"
  run "$d" "repos/fixture-org/bad/issues/30|0|$MERGED_PR" "$U8"
  check "an invalid byte inside a number cuts the number there today: fixture-org/bad#30 is the one looked up" "$([ "$CALLS" = "repos/fixture-org/bad/issues/30" ] && echo ok || echo "calls: $CALLS")"
  check "and printed as a lead" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/bad#30 and holds "still open"; GitHub reports it merged.')"
fi
# Prose after the target does not make the line read: a prose line that starts like a definition
# is counted and listed like a real one, never looked up and never dropped.
def_case "prose after a bare target" \
  "[p]: fixture-org/notes#6 pending" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a bare target, the reference numbered 1" \
  "[p]: fixture-org/notes#1 pending" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a target, no space after the colon" \
  "[p]:fixture-org/notes#1 pending" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a target, a tab after the colon" \
  "[p]:"$'\t'"fixture-org/notes#1 pending" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a target in angle brackets" \
  "[p]:<fixture-org/notes#2> pending" \
  "repos/fixture-org/notes/issues/2|0|$MERGED_PR" "MEMORY.md line 1"
def_case "a sentence after a target, no space after the colon" \
  "[PR]:fixture-org/notes#11 is still open" \
  "repos/fixture-org/notes/issues/11|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a part in parentheses, no space after the colon" \
  "[p]:(fixture-org/notes#18) pending" \
  "repos/fixture-org/notes/issues/18|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a part in parentheses, after a space" \
  "[p]: (fixture-org/notes#18) pending" \
  "repos/fixture-org/notes/issues/18|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a pull request link, no space after the colon" \
  "[pr]:https://github.com/fixture-org/defs/pull/9 still open" \
  "repos/fixture-org/defs/issues/9|0|$MERGED_PR" "MEMORY.md line 1"
def_case "prose after a pull request link" \
  "[pr]: https://github.com/fixture-org/defs/pull/7 still open" \
  "repos/fixture-org/defs/issues/7|0|$MERGED_PR" "MEMORY.md line 1"
# A bare number on such a line is not read either, so the line is counted as not read rather than
# as skipped.
d="$(mem defbare "[p]: #5 pending")"
run "$d" ""
check "a line starting like a definition with a bare number is counted as not read" "$(has "$OUT" "did not read 1 line(s) starting like a Markdown link definition")"
check "and not as skipped" "$(has "$OUT" "0 line(s) were skipped")"
check "and exits 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
# Only a line holding a reference or a bare number and a status word is counted: any other line
# starting like a definition would have been passed over had it been read, so it is passed over
# here too, and a pointer kept as a definition with no status word costs nothing.
names_case "a line starting like a definition with a status word and no reference" \
  "[p]: notes/plan.md \"pending\"" \
  "repos/notes/plan.md/issues/1|0|$MERGED_PR"
names_case "a line starting like a definition with a reference and no status word" \
  "[p]: fixture-org/notes#6" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
# Every line not read is listed under its own file, beside lines that are read and looked up.
d="$(mem defmix "- fixture-org/mix#1 open
[a]: fixture-org/mix#2 pending
[b]: fixture-org/mix#3 still open" notes.md "[c]: fixture-org/mix#4 open")"
run "$d" "repos/fixture-org/mix/issues/1|0|$OPEN_PR
repos/fixture-org/mix/issues/2|0|$MERGED_PR
repos/fixture-org/mix/issues/3|0|$MERGED_PR
repos/fixture-org/mix/issues/4|0|$MERGED_PR"
check "beside lines starting like a definition, only the prose line is looked up" "$([ "$CALLS" = "repos/fixture-org/mix/issues/1" ] && echo ok || echo "calls: $CALLS")"
check "and every line not read is counted" "$(has "$OUT" "did not read 3 line(s) starting like a Markdown link definition")"
check "and listed by file and number" "$(has "$OUT" "(MEMORY.md lines 2, 3; notes.md line 1)")"
check "and the closing line counts them apart from the line read" "$(has "$OUT" "1 line(s) pair a number with a status word.")"
check "and exits 4 though the line read agrees" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
# A lead on a line read still exits 1 beside a line not read.
d="$(mem defandlead "- fixture-org/mix#5 still open
[a]: fixture-org/mix#6 pending")"
run "$d" "repos/fixture-org/mix/issues/5|0|$MERGED_PR"
check "a lead beside a line not read exits 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
check "and the line not read is still listed" "$(has "$OUT" "(MEMORY.md line 2)")"
# A known limit, measured here and not built: Markdown shows a line indented four or more spaces,
# or a line inside a fenced code block, as code. The check reads by line and keeps no fence state,
# so the indented line is read as prose and looked up, and the fenced one is counted as not read.
d="$(mem defindent "    [p]: fixture-org/notes#31 pending")"
run "$d" "repos/fixture-org/notes/issues/31|0|$MERGED_PR"
check "a line starting like a definition after four spaces is read as prose today" "$([ "$CALLS" = "repos/fixture-org/notes/issues/31" ] && echo ok || echo "calls: $CALLS")"
check "and printed as a lead" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/notes#31 and holds "pending"; GitHub reports it merged.')"
d="$(mem deffence '```
[p]: fixture-org/notes#32 pending
```')"
run "$d" "repos/fixture-org/notes/issues/32|0|$MERGED_PR"
check "a line starting like a definition inside a fence is not read today" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and is counted and listed" "$(has "$OUT" "(MEMORY.md line 2)")"
# A tab before the label is code in Markdown too, and is read as prose today.
d="$(mem deftab $'\t'"[p]: fixture-org/notes#33 pending")"
run "$d" "repos/fixture-org/notes/issues/33|0|$MERGED_PR"
check "a line starting like a definition after a tab is read as prose today" "$([ "$CALLS" = "repos/fixture-org/notes/issues/33" ] && echo ok || echo "calls: $CALLS")"
check "and printed as a lead" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/notes#33 and holds "pending"; GitHub reports it merged.')"
# Another known limit: a definition spread over two lines. Only a line that itself starts like a
# definition is left unread, so the second line of each is read as prose today, looked up and printed.
d="$(mem deflabelwrap "[p
q]: fixture-org/notes#41 \"pending\"")"
run "$d" "repos/fixture-org/notes/issues/41|0|$MERGED_PR"
check "a label running onto the next line: the second line is read today" "$([ "$CALLS" = "repos/fixture-org/notes/issues/41" ] && echo ok || echo "calls: $CALLS")"
check "and printed as a lead" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/notes#41 and holds "pending"; GitHub reports it merged.')"
d="$(mem deftargetwrap "[x]:
fixture-org/notes#42 \"pending\"")"
run "$d" "repos/fixture-org/notes/issues/42|0|$MERGED_PR"
check "a target on the line after the label: that line is read today" "$([ "$CALLS" = "repos/fixture-org/notes/issues/42" ] && echo ok || echo "calls: $CALLS")"
check "and printed as a lead" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/notes#42 and holds "pending"; GitHub reports it merged.')"
check "and the line holding only the label is not counted" "$(lacks "$OUT" "did not read")"
d="$(mem deftitlewrap "[x]: fixture-org/notes#43
\"still pending, see fixture-org/notes#44\"")"
run "$d" "repos/fixture-org/notes/issues/44|0|$MERGED_PR"
check "a title on the line after the target: that line is read today" "$([ "$CALLS" = "repos/fixture-org/notes/issues/44" ] && echo ok || echo "calls: $CALLS")"
check "and printed as a lead" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/notes#44 and holds "pending"; GitHub reports it merged.')"
# Another known limit: Markdown also takes a definition inside a list item or a block quote, but
# only a line that itself starts with the label is left unread, so these are read as prose today.
d="$(mem deflistquote "- [p]: fixture-org/lim#171 \"pending\"
> [q]: fixture-org/lim#172 \"pending\"")"
run "$d" "repos/fixture-org/lim/issues/171|0|$MERGED_PR
repos/fixture-org/lim/issues/172|0|$MERGED_PR"
check "a definition inside a list item is read as prose today" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/lim#171 and holds "pending"; GitHub reports it merged.')"
check "and so is one inside a block quote" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/lim#172 and holds "pending"; GitHub reports it merged.')"
# Another known limit: only a newline ends a line, so a file whose lines end in a carriage return
# alone is read as one line, and every reference on it is printed under line 1.
d="$(mem cronly "- fixture-org/lim#174 still open${CR}${CR}[p]: fixture-org/lim#175 \"pending\"${CR}")"
run "$d" "repos/fixture-org/lim/issues/174|0|$MERGED_PR
repos/fixture-org/lim/issues/175|0|$MERGED_PR"
check "a file with carriage return line endings is read as one line today: both references are looked up" "$([ "$(calls_to repos/fixture-org/lim/issues/174)" -eq 1 ] && [ "$(calls_to repos/fixture-org/lim/issues/175)" -eq 1 ] && echo ok || echo "calls: $CALLS")"
check "and both are printed under line 1" "$(has "$OUT" "MEMORY.md line 1 names 2 references")"
check "and nothing is counted as not read" "$(lacks "$OUT" "did not read")"
# When such a file starts like a definition, its one line starts like one too, so nothing in the file
# is read: nothing is sent, and the line is counted and listed as not read.
d="$(mem cronlydef "[p]: fixture-org/lim#177 \"pending\"${CR}${CR}- fixture-org/lim#178 still open${CR}")"
run "$d" "repos/fixture-org/lim/issues/177|0|$MERGED_PR
repos/fixture-org/lim/issues/178|0|$MERGED_PR"
check "a file with carriage return line endings that starts like a definition is not read today: nothing is sent" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
check "and its one line is counted and listed as not read" "$(has "$OUT" "did not read 1 line(s) starting like a Markdown link definition, [label]:, that pair a number with a status word (MEMORY.md line 1)")"
check "and exit 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
# Only a carriage return at an end of a line is dropped: one alone inside a line is not a space, so
# "still<CR>open" holds "open" and not "still open", a known limit.
d="$(mem loneCR "- fixture-org/lim#176 still${CR}open")"
run "$d" "repos/fixture-org/lim/issues/176|0|$MERGED_PR"
check "a carriage return alone inside a line is kept: the line holds open, not still open" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/lim#176 and holds "open"; GitHub reports it merged.')"
# A byte order mark is dropped only at the very start of a file. On a later line it is a character,
# as Markdown takes it, so a line it starts does not start like a definition and is read.
d="$(mem latebom "- intro
${BOM}[p]: fixture-org/lim#177 \"pending\"")"
run "$d" "repos/fixture-org/lim/issues/177|0|$MERGED_PR"
check "a byte order mark on a later line is kept, and the line is read as prose" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/lim#177 and holds "pending"; GitHub reports it merged.')"
# A line that starts with a bracketed word but has no colon after it is prose, and is read.
d="$(mem bracketprose "[2026-11-01] fixture-org/defs#23 still open")"
run "$d" "repos/fixture-org/defs/issues/23|0|$MERGED_PR"
check "a line starting with a bracketed word and no colon is read" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/defs#23 and holds "still open"; GitHub reports it merged.')"
# Only a line that starts with the label is taken for a definition: a list item or a footnote
# shaped like one is prose, and a reference in it is read.
d="$(mem deflike "- [the plan]: fixture-org/defs#21 still open
[^1]: fixture-org/defs#22 still open")"
run "$d" "repos/fixture-org/defs/issues/21|0|$MERGED_PR
repos/fixture-org/defs/issues/22|0|$MERGED_PR"
check "a list item shaped like a definition is read" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/defs#21 and holds "still open"; GitHub reports it merged.')"
check "and so is a footnote" "$(has "$OUT" 'MEMORY.md line 2 names fixture-org/defs#22 and holds "still open"; GitHub reports it merged.')"

# ---------------------------------------------------------------------------
# SKIPPED: a number with no repository is never guessed. Its lines are counted and named, gh is not
# asked, and the run does not exit clean.
# ---------------------------------------------------------------------------
d="$(mem bare "# Memory
- PR #40 open, awaiting review
- issue 41 still pending
- alpha#42 pending")"
run "$d" ""
check "a status line naming a bare number exits 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
check "and says how many lines were skipped" "$(has "$OUT" "3 line(s)")"
check "and names their line numbers" "$(has "$OUT" "MEMORY.md lines 2, 3, 4")"
check "and says no repository is guessed" "$(has "$OUT" "guess")"
check "and never asks GitHub" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"
# Outside a link, a heading anchor or a path tail leaves a bare #N behind, so its line is skipped
# too, and the notice says that such a line needs no change.
d="$(mem anchoronly "- see notes/decisions#3-rollout, still pending")"
run "$d" ""
check "a status line whose only number is a heading anchor is skipped, exit 4" "$([ "$RC" -eq 4 ] && echo ok || echo "rc $RC: $OUT")"
check "and the notice says a number that is not a pull request or issue needs no change" "$(has "$OUT" "part of a path or a heading anchor, nothing was sent and the line can stay")"
check "and never asks GitHub" "$([ -z "$CALLS" ] && echo ok || echo "calls: $CALLS")"

# ---------------------------------------------------------------------------
# VOLUME: one call per distinct reference, however many lines and files name it. The entry files
# beside the index are read too, and a disagreement in one is reported under its own name.
# ---------------------------------------------------------------------------
d="$(mem volume "- fixture-org/zeta#50 open
- fixture-org/zeta#50 still open
- Fixture-Org/Zeta#50 pending" entry-one.md "- fixture-org/zeta#50 awaiting merge
- fixture-org/zeta#51 open" entry-two.md "- fixture-org/zeta#50 open")"
run "$d" "repos/fixture-org/zeta/issues/50|0|$OPEN_PR
repos/fixture-org/zeta/issues/51|0|$MERGED_PR"
check "a reference named on five lines in three files is asked about once" "$([ "$(calls_to repos/fixture-org/zeta/issues/50)" -eq 1 ] && echo ok || echo "calls: $CALLS")"
check "and two distinct references cost two calls in all" "$([ "$(printf '%s\n' "$CALLS" | grep -c .)" -eq 2 ] && echo ok || echo "calls: $CALLS")"
check "an entry file's disagreement is reported under its own name" "$(has "$OUT" "entry-one.md line 2")"
check "and the index lines that agree are not" "$(lacks "$OUT" "MEMORY.md line")"
# The closing counts are per line a reference is named on, and the sentence says so: one reference
# on three lines is one call and three agreeing.
d="$(mem thrice "- fixture-org/thrice#5 open
- fixture-org/thrice#5 still open
- fixture-org/thrice#5 pending")"
run "$d" "repos/fixture-org/thrice/issues/5|0|$OPEN_PR"
check "a reference named on three lines is asked about once" "$([ "$CALLS" = "repos/fixture-org/thrice/issues/5" ] && echo ok || echo "calls: $CALLS")"
check "and the closing line counts it once for each line, saying so" "$(has "$OUT" "3 line(s) pair a number with a status word. Counting each reference once for every line it is named on, 3 agree with GitHub, 0 do not fit a status word on that line and 0 could not be checked; 0 line(s) were skipped.")"
check "and with no line starting like a definition, says zero of them in the same form" "$(has "$OUT" "0 line(s) starting like a link definition were not read and are in none of these counts.")"
check "and lists none" "$(lacks "$OUT" "did not read")"

# ---------------------------------------------------------------------------
# COULD NOT CHECK: every way gh can fail is printed as "could not check" with its own reason, never
# counted as agreeing, and exits 3.
# ---------------------------------------------------------------------------
d="$(mem cannot "- fixture-org/eta#60 still open")"
cannot_case() { # cannot_case <what> <exit code> <gh output> <reason the check must give>
  run "$d" "repos/fixture-org/eta/issues/60|$2|$3"
  check "$1: exits 3" "$([ "$RC" -eq 3 ] && echo ok || echo "rc $RC: $OUT")"
  check "$1: says it could not check" "$(has "$OUT" "could not check fixture-org/eta#60")"
  check "$1: gives the reason" "$(has "$OUT" "$4")"
  check "$1: and never counts it as agreeing" "$(has "$OUT" "0 agree")"
}
cannot_case "not signed in" 4 "To get started with GitHub CLI, please run:  gh auth login" "not signed in"
cannot_case "a token GitHub refuses" 1 "gh: Bad credentials (HTTP 401)" "not signed in"
cannot_case "no network" 1 "error connecting to api.github.com" "could not reach GitHub"
cannot_case "a repository this account cannot see" 1 "gh: Not Found (HTTP 404)" "not visible to this account"
cannot_case "a rate limit" 1 "gh: API rate limit exceeded for user ID 1. (HTTP 403)" "rate limit"
cannot_case "an answer that is not a state" 0 "something else entirely" "not a state"
cannot_case "a refused connection" 1 "Get \"https://api.github.com/\": dial tcp 127.0.0.1:9: connect: connection refused" "could not reach GitHub"
cannot_case "a proxy that will not connect" 1 "proxyconnect tcp: dial tcp 127.0.0.1:9: connect: refused" "could not reach GitHub"
cannot_case "a network timeout" 1 "read tcp 10.0.0.2:5000->140.82.112.6:443: i/o timeout" "could not reach GitHub"
cannot_case "an organization requiring single sign on" 1 "gh: Resource protected by organization SAML enforcement. You must grant your Personal Access token access to this organization. (HTTP 403)" "the organization requires single sign on authorization"
cannot_case "a failure with no message" 1 "" "gh exited 1 and printed nothing"
cannot_case "any other failure" 7 "gh: something unforeseen" "gh exited 7"
cannot_case "any other failure, named as unrecognized" 7 "gh: something unforeseen" "a message this check does not recognize"

# gh not on the PATH at all. The PATH is built from links to only the tools the check needs, so the
# real gh (in /usr/bin on a CI runner) cannot be found either.
mkdir -p "$TMPROOT/nogh"
for tool in bash env perl tr cat; do
  real="$(command -v "$tool" 2>/dev/null)" && ln -sf "$real" "$TMPROOT/nogh/$tool"
done
n=$((n + 1)); : > "$TMPROOT/log.$n"
OUT="$(env PATH="$TMPROOT/nogh" GH_FAKE_LOG="$TMPROOT/log.$n" bash "$CHECK" "$d" 2>&1)"; RC=$?
check "gh missing: exits 3" "$([ "$RC" -eq 3 ] && echo ok || echo "rc $RC: $OUT")"
check "gh missing: says it could not check, and why" "$(has "$OUT" "gh is not installed")"
check "gh missing: never counts it as agreeing" "$(has "$OUT" "0 agree")"

# A call that hangs is stopped at the per call limit, and the overall limit stops asking at all.
run "$d" "repos/fixture-org/eta/issues/60|0|$OPEN_PR" GH_FAKE_SLEEP=5 MEMORY_STATUS_CALL_SECONDS=1
check "a call past its limit exits 3" "$([ "$RC" -eq 3 ] && echo ok || echo "rc $RC: $OUT")"
check "and says gh did not answer in time" "$(has "$OUT" "did not answer within 1")"
d2="$(mem overall "- fixture-org/eta#61 open
- fixture-org/eta#62 open
- fixture-org/eta#63 open")"
run "$d2" "repos/fixture-org/eta/issues/61|0|$OPEN_PR
repos/fixture-org/eta/issues/62|0|$OPEN_PR
repos/fixture-org/eta/issues/63|0|$OPEN_PR" GH_FAKE_SLEEP=3 MEMORY_STATUS_CALL_SECONDS=10 MEMORY_STATUS_TOTAL_SECONDS=1
check "the overall limit stops further calls" "$([ "$(printf '%s\n' "$CALLS" | grep -c .)" -eq 1 ] && echo ok || echo "calls: $CALLS")"
check "and the references never asked are said to be unchecked for that reason" "$(has "$OUT" "overall limit")"
check "and the run exits 3" "$([ "$RC" -eq 3 ] && echo ok || echo "rc $RC: $OUT")"

# The limits are read as numbers above zero with leading zeros cut: 08 is eight seconds, not an
# octal error that leaves the remaining time empty, and a value that
# is not a number above zero is refused rather than run unbounded or not at all.
run "$d" "repos/fixture-org/eta/issues/60|0|$OPEN_PR" MEMORY_STATUS_TOTAL_SECONDS=08 MEMORY_STATUS_CALL_SECONDS=09
check "limits written with a leading zero are read as decimal" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "and the reference is still asked about" "$([ "$(calls_to repos/fixture-org/eta/issues/60)" -eq 1 ] && echo ok || echo "calls: $CALLS")"
for bad in 0 00 abc -5; do
  run "$d" "" MEMORY_STATUS_TOTAL_SECONDS="$bad"
  check "an overall limit of '$bad' is refused with exit 2" "$([ "$RC" -eq 2 ] && echo ok || echo "rc $RC: $OUT")"
  run "$d" "" MEMORY_STATUS_CALL_SECONDS="$bad"
  check "a per call limit of '$bad' is refused with exit 2" "$([ "$RC" -eq 2 ] && echo ok || echo "rc $RC: $OUT")"
done

# Precedence: a disagreement outranks a reference that could not be checked, which outranks a
# skipped line, and each is still printed.
d="$(mem mixed "- fixture-org/theta#70 open
- fixture-org/theta#71 open
- PR #72 open")"
run "$d" "repos/fixture-org/theta/issues/70|0|$MERGED_PR
repos/fixture-org/theta/issues/71|1|error connecting to api.github.com"
check "a disagreement beside an unchecked and a skipped line exits 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
check "and still says what could not be checked" "$(has "$OUT" "could not check fixture-org/theta#71")"
check "and what was skipped" "$(has "$OUT" "MEMORY.md line 3")"
d="$(mem mixed2 "- fixture-org/theta#71 open
- PR #72 open")"
run "$d" "repos/fixture-org/theta/issues/71|1|error connecting to api.github.com"
check "an unchecked reference beside a skipped line exits 3, not 4" "$([ "$RC" -eq 3 ] && echo ok || echo "rc $RC: $OUT")"

# ---------------------------------------------------------------------------
# NOTHING TO READ, and a wrong call, are refusals (exit 2), never a clean pass.
# ---------------------------------------------------------------------------
OUT="$(bash "$CHECK" 2>&1)"; RC=$?
check "no folder named exits 2" "$([ "$RC" -eq 2 ] && echo ok || echo "rc $RC: $OUT")"
OUT="$(bash "$CHECK" "$TMPROOT/no-such-folder" 2>&1)"; RC=$?
check "a folder that is not there exits 2" "$([ "$RC" -eq 2 ] && echo ok || echo "rc $RC: $OUT")"
mkdir -p "$TMPROOT/empty"
OUT="$(bash "$CHECK" "$TMPROOT/empty" 2>&1)"; RC=$?
check "a folder holding no memory file exits 2" "$([ "$RC" -eq 2 ] && echo ok || echo "rc $RC: $OUT")"
OUT="$(bash "$CHECK" --fix "$TMPROOT/empty" 2>&1)"; RC=$?
check "an argument it does not know exits 2, rather than running as if it were not there" "$([ "$RC" -eq 2 ] && echo ok || echo "rc $RC: $OUT")"

# A file it cannot read is not a file with nothing stale in it. Only measurable where chmod can take
# read access away, which it cannot for root, so it says UNMEASURED there (L411).
d="$(mem unreadable "- nothing here" locked.md "- fixture-org/iota#80 open")"
chmod 000 "$d/locked.md"
if [ -r "$d/locked.md" ]; then
  echo "SUITE-PART-UNMEASURED an unreadable memory file, because this user can read a file with no permissions"
else
  run "$d" ""
  check "a memory file it cannot read exits 3" "$([ "$RC" -eq 3 ] && echo ok || echo "rc $RC: $OUT")"
  check "and names it" "$(has "$OUT" "locked.md")"
fi
chmod 600 "$d/locked.md"

# ---------------------------------------------------------------------------
# PRINT ONLY: the folder is byte for byte what it was, and nothing was added to it.
# ---------------------------------------------------------------------------
d="$(mem readonly "- fixture-org/kappa#90 open" entry.md "- fixture-org/kappa#91 pending")"
before="$(cd "$d" && ls -lA && ls -ld . && cat ./*.md)"
run "$d" "repos/fixture-org/kappa/issues/90|0|$MERGED_PR
repos/fixture-org/kappa/issues/91|0|$CLOSED_ISSUE"
after="$(cd "$d" && ls -lA && ls -ld . && cat ./*.md)"
check "a run that finds stale lines changes nothing in the folder" "$([ "$before" = "$after" ] && echo ok || echo "the folder changed")"

# ---------------------------------------------------------------------------
# The status words are ONE list in the check, so a word added there is added everywhere it is read.
# ---------------------------------------------------------------------------
words_lines="$(grep -c '^STATUS_WORDS=' "$CHECK")"
check "the status words are declared once" "$([ "$words_lines" -eq 1 ] && echo ok || echo "found $words_lines declarations")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
