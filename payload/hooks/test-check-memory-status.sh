#!/usr/bin/env bash
# Tests for check-memory-status.sh, which reads a memory folder for lines pairing a pull request or
# issue with a status word, asks GitHub for the real state, and prints the lines that disagree
# (claude-config#3552). A memory line is believed by every session that loads it, so a copied
# status that GitHub no longer reports is told to each of them until something compares the two.
#
# Four outcomes, and the point of the check is that they never read alike (L11, L98): a line that
# AGREES prints nothing; one that DISAGREES is printed; one that COULD NOT BE CHECKED (gh missing,
# not signed in, no network, a repository this account cannot see, a rate limit, a timeout) is
# printed as exactly that and never counted as agreeing; and one naming a number with NO
# REPOSITORY is skipped and said to be, never guessed. Each has its own exit code.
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

# A reference definition ([label]: target "title") is where a reference style link points, so its
# label, its target and its title are taken out like an inline link's. Markdown allows nothing after
# the target but an optional title, so a definition is the whole line: a status word in the label
# or the title is passed over, and nothing is sent to GitHub.
names_case "a status word in the label of a definition with a bare target" \
  "[pending]: fixture-org/notes#6" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
names_case "a status word in the label of a definition with a bare target and no space after its colon" \
  "[pending]:fixture-org/notes#6" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
names_case "a status word in the label of a definition whose target is in angle brackets" \
  "[pending]: <fixture-org/notes#2>" \
  "repos/fixture-org/notes/issues/2|0|$MERGED_PR"
names_case "a status word in a reference definition's title" \
  "- [the plan][p] is the doc
[p]: fixture-org/notes#6 \"pending\"" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
names_case "a status word in a definition's title in single quotes" \
  "[p]: fixture-org/notes#6 'pending'" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
names_case "a status word in a definition's title in parentheses" \
  "[p]: fixture-org/notes#6 (pending)" \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
names_case "a status word in the title of a definition pointing at a pull request" \
  "[pr]: https://github.com/fixture-org/defs/pull/8 \"still open\"" \
  "repos/fixture-org/defs/issues/8|0|$MERGED_PR"
names_case "a definition with a title followed by spaces" \
  "[p]: fixture-org/notes#6 \"pending\"   " \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
names_case "a definition with a bare target followed by spaces" \
  "[pending]: fixture-org/notes#6   " \
  "repos/fixture-org/notes/issues/6|0|$MERGED_PR"
# A definition needs no space after its colon, and any space there may be a tab.
names_case "a status word in the title of a definition with a tab after its colon" \
  "[p]:"$'\t'"fixture-org/notes#1 \"pending\"" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR"
names_case "a definition in angle brackets with no space after its colon" \
  "[p]:<fixture-org/notes#2> \"pending\"" \
  "repos/fixture-org/notes/issues/2|0|$MERGED_PR"
names_case "a status word in the title of a definition with no space after its colon" \
  "[p]:fixture-org/notes#1 \"pending\"" \
  "repos/fixture-org/notes/issues/1|0|$MERGED_PR"
# A parenthesized target with nothing after it is a definition with or without a space after the
# colon, so the two spellings are passed over alike.
names_case "a definition whose only part is in parentheses with no space after its colon" \
  "[pending]:(fixture-org/notes#18)" \
  "repos/fixture-org/notes/issues/18|0|$MERGED_PR"
names_case "a definition whose only part is in parentheses after a space" \
  "[pending]: (fixture-org/notes#18)" \
  "repos/fixture-org/notes/issues/18|0|$MERGED_PR"
# Text after a definition's target that is not a title makes the line prose, which GitHub shows as
# text, so a reference on it is looked up and the line printed where its words and GitHub disagree.
prose_case() { # prose_case <what> <MEMORY.md line> <reference> <api path> <status words as printed>
  d="$(mem "prose$n" "$2")"
  run "$d" "$4|0|$MERGED_PR"
  check "$1: the reference is looked up" "$([ "$CALLS" = "$4" ] && echo ok || echo "calls: $CALLS")"
  check "$1: the line is printed" "$(has "$OUT" "MEMORY.md line 1 names $3 and holds $5; GitHub reports it merged.")"
  check "$1: exit 1" "$([ "$RC" -eq 1 ] && echo ok || echo "rc $RC: $OUT")"
}
prose_case "prose after a definition's target" \
  "[p]: fixture-org/notes#6 pending" \
  "fixture-org/notes#6" "repos/fixture-org/notes/issues/6" '"pending"'
prose_case "prose after a target with no space after the colon" \
  "[p]:fixture-org/notes#1 pending" \
  "fixture-org/notes#1" "repos/fixture-org/notes/issues/1" '"pending"'
prose_case "prose after a target with a tab after the colon" \
  "[p]:"$'\t'"fixture-org/notes#1 pending" \
  "fixture-org/notes#1" "repos/fixture-org/notes/issues/1" '"pending"'
prose_case "prose after a target in angle brackets" \
  "[p]:<fixture-org/notes#2> pending" \
  "fixture-org/notes#2" "repos/fixture-org/notes/issues/2" '"pending"'
prose_case "a sentence after a target with no space after the colon" \
  "[PR]:fixture-org/notes#11 is still open" \
  "fixture-org/notes#11" "repos/fixture-org/notes/issues/11" '"still open"'
# A part in parentheses with prose after it is read alike with or without a space after the colon.
prose_case "prose after a part in parentheses with no space after the colon" \
  "[p]:(fixture-org/notes#18) pending" \
  "fixture-org/notes#18" "repos/fixture-org/notes/issues/18" '"pending"'
prose_case "prose after a part in parentheses after a space" \
  "[p]: (fixture-org/notes#18) pending" \
  "fixture-org/notes#18" "repos/fixture-org/notes/issues/18" '"pending"'
d="$(mem defurltight "[pr]:https://github.com/fixture-org/defs/pull/9 still open")"
run "$d" "repos/fixture-org/defs/issues/9|0|$MERGED_PR"
check "prose after a pull request link with no space after the colon: the link is looked up" "$([ "$CALLS" = "repos/fixture-org/defs/issues/9" ] && echo ok || echo "calls: $CALLS")"
check "and the status word after it is read" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/defs#9 and holds "still open"; GitHub reports it merged.')"
# A line that starts with a bracketed word but has no colon after it is prose, and is read.
d="$(mem bracketprose "[2026-11-01] fixture-org/defs#23 still open")"
run "$d" "repos/fixture-org/defs/issues/23|0|$MERGED_PR"
check "a line starting with a bracketed word and no colon is read" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/defs#23 and holds "still open"; GitHub reports it merged.')"
# A github.com pull or issues link names its repository wherever it stands, a definition's target
# included, so it is looked up as an inline link's is. Here and in the defurltight row above, the
# words after the link make the line prose rather than a definition, and the link is read from it.
d="$(mem defurl "[pr]: https://github.com/fixture-org/defs/pull/7 still open")"
run "$d" "repos/fixture-org/defs/issues/7|0|$MERGED_PR"
check "prose after a pull request link: the link is looked up" "$([ "$CALLS" = "repos/fixture-org/defs/issues/7" ] && echo ok || echo "calls: $CALLS")"
check "and every status word after it is read" "$(has "$OUT" 'MEMORY.md line 1 names fixture-org/defs#7 and holds "still open"; GitHub reports it merged.')"
# Only a line that starts with the label is a definition: a list item or a footnote shaped like one
# is prose, and a reference in it is read.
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
