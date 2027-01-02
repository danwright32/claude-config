#!/usr/bin/env bash
# Tests for check-doc-issue-refs.sh and its scanner lib/doc-issue-refs.py (claude-config#431).
#
# Two layers, each driving the REAL code and never a re-implementation of the rule:
#   1. the scanner on text alone: which sentences are pending claims and which are citations;
#   2. the hook end to end, against fixture repos with a fake `gh` first on PATH that answers a
#      fixed state per issue number and records every call, so dedupe and the cap are measured
#      rather than assumed.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-doc-issue-refs.sh"
SCANNER="$DIR/lib/doc-issue-refs.py"

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.docrefs.XXXXXXXX")" || WORKDIR=""
case "${WORKDIR%/}" in
  ''|/|"${HOME%/}") echo "$(basename "${BASH_SOURCE[0]}"): refusing to run: throwaway directory came back as '$WORKDIR'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORKDIR"' EXIT

pass=0
fail=0
ok()   { pass=$((pass + 1)); }
bad()  { fail=$((fail + 1)); echo "FAIL: $1"; }

# ---------------------------------------------------------------------------------------
# 1. The scanner, on text.
# ---------------------------------------------------------------------------------------
scan() { printf '%s\n' "$1" | python3 "$SCANNER" --stdin doc.md; }

want_row() {   # $1 desc, $2 text, $3 expected "<line>:<issue>" fragment
  local out; out="$(scan "$2")"
  case "$out" in *"doc.md:$3:"*) ok ;; *) bad "$1: expected a row at doc.md:$3, got: [${out:-nothing}]" ;; esac
}
want_none() {  # $1 desc, $2 text
  local out; out="$(scan "$2")"
  if [ -z "$out" ]; then ok; else bad "$1: expected no row, got: [$out]"; fi
}

# The real finding, verbatim from Slate's docs/pii.md line 101 to 103, wrapped as it is there.
want_row "the review's real case: '#1041 is the issue for' across a wrapped line" \
"being called\", Slate cannot; the answer has to come from the landing page's own
records. **#1041** is the issue for putting a privacy link and consent copy on the
booker itself." "2:1041"

want_none "the brief's false positive: a past claim about the same issue" \
"#1041 added the links to the booker."

# --- a DATED RECORD opts out, because an old entry is not a live claim ------------------
#
# The whole file is read on purpose: a claim goes stale by the world moving, not by
# anybody editing it. That is right for a doc describing the CURRENT state and wrong for
# an append only diary, where the entry IS the record of what was true that day and the
# remedy the gate prints, rewrite it, means editing history.
#
# Measured 2026-09-21 in danwright32/downbeat: six pushes in one session, every one
# refused, every time on the same six paragraphs of docs/PROJECT-LOG.md that the push had
# not touched, written weeks earlier by other commits. The override was used six times,
# which is how a gate stops being read (L36).
#
# So a file DECLARES itself, rather than the scanner guessing from prose: an opt out
# somebody has to write is a decision, and one inferred from a sentence would silently
# exempt any doc that happened to word itself that way.
want_none "a file marked as a dated record is not scanned at all" \
"<!-- doc-issue-refs: dated-record -->
#1041 is the issue for putting a privacy link on the booker."

# The marker has to be near the TOP, or a diary that grows for years ends up declaring
# itself in the middle and every reader above that line is misled about what was checked.
want_row "the marker buried far down the file does not exempt it" \
"$(printf 'filler\n%.0s' $(seq 1 30))<!-- doc-issue-refs: dated-record -->
#1041 is the issue for putting a privacy link on the booker." "31:1041"

# And the marker is exact: a near miss must not silently switch the check off.
want_row "a misspelled marker exempts nothing" \
"<!-- doc-issue-refs: dated record -->
#1041 is the issue for putting a privacy link on the booker." "2:1041"

want_none "a past tense verb after the reference, with a future word later in the sentence" \
"#730 added a guard that will fail the build on the next hand rolled copy."

want_none "a parenthetical citation beside a future tense verb" \
"The capped read guard (#730) will refuse a new capped read."

want_row "a pending phrase inside the parentheses is still a claim" \
"The rest is out of scope (tracked in #392)." "1:392"

want_row "the reference the phrase is about, not its neighbours" \
"Issue #246 tracks committing a repeatable benchmark (noted in #246 and #240)." "1:246"
out="$(scan "Issue #246 tracks committing a repeatable benchmark (noted in #246 and #240).")"
case "$out" in *":240:"*) bad "the cited #240 in the parentheses was reported as a claim" ;; *) ok ;; esac
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = "1" ] && ok || bad "one claim about #246 must produce exactly one row, got: [$out]"

want_row "once #N merges" "Rebase onto main once #256 merges." "1:256"
want_row "when #N lands" "This section is rewritten when #2031 lands." "1:2031"
want_row "#N will" "#239 will eventually automate the teardown." "1:239"
want_row "will ... in #N" "The schedule will be added in #2031." "1:2031"
want_row "tracked in issue #N" "- Implementation tracked in issue #305." "1:305"
want_row "#N covers" "It is a hand-run command, and #2031 covers putting it on a schedule." "1:2031"
want_row "#N is open" "#1367 is still open." "1:1367"
want_row "planned in #N" "The stamp is planned in #1753." "1:1753"
want_row "not yet ... (#N)" "The picker is not yet keyboard operable (#1299)." "1:1299"
want_row "see #N beside a future word" "See #2031, which will put it on a schedule." "1:2031"
want_none "see #N on its own is a pointer, not a claim" "See #2031 for the measurements."
want_none "until #N is how these docs cite finished work" "Until #1629 it saw only one shape."
want_none "a bare citation" "The guard was added in #730 and widened in #822."
want_none "a hex colour in inline code" "Close button colour: \`#666\` to graphite."
want_none "a closing keyword inside fenced code" "Commit as:

\`\`\`
fix: tidy the picker

Closes #12, which will land later.
\`\`\`"
want_none "a six digit hex colour is not an issue" "Graphite is #343434 and will stay so."

want_row "a full issue URL carries its own repository" \
"https://github.com/Acme-Corp/storefront/issues/1041 is the issue for the booker side." "1:Acme-Corp/storefront#1041"

want_row "a table cell is its own sentence" \
"| GET /x | Drains jobs (#973). | #55 tracks the rest. |" "1:55"
out="$(scan "| GET /x | Drains jobs (#973). | #55 tracks the rest. |")"
case "$out" in *":973:"*) bad "the cited #973 in the neighbouring cell was reported" ;; *) ok ;; esac

want_none "list items are separate sentences: a pending word in the next item does not reach back" \
"- **#277** an availability read returned empty.
- the header's pending-approvals badge vanished."

out="$(printf '%s\n' "**#1041** is the issue for the booker." | python3 "$SCANNER" --explain --stdin d.md)"
case "$out" in *$'\t['*']') ok ;; *) bad "--explain appends the reason: got [$out]" ;; esac

# --- a QUOTED, DATED decision is a citation, not a live claim (claude-config#2185) ---------
#
# The same shape as the dated record above, one level down: a decision somebody made, quoted word
# for word with the date it was made, is the record of what was said that day. Rewording it to
# satisfy the gate would falsify the record. The quote has to carry its own date (or an issue
# comment as its source) right beside it, so a bare quotation is still a claim.
want_none "a quote whose date comes just before it is a dated record" \
"Exception X2, decision D4, 2026-10-30: \"#41 closes with it, as nobody needs it now\" (review thread)"
want_none "the same record as a settled design renders it in HTML" \
"<li><strong>X2</strong>, decision D4, 2026-10-30: \"#41 closes with it, as nobody needs it now\" (review thread)</li>"
want_none "a quote whose date follows it in parentheses" \
"The owner put it this way: \"#41 closes with it, as nobody needs it now\" (owner, 2026-10-30)."
want_none "a quote whose source is a named issue comment" \
"\"#41 closes with it, as nobody needs it now\" (https://github.com/acme/widgets/issues/40#issuecomment-123456)"
want_none "curly quotes count the same as straight ones" \
"$(printf '2026-10-30: \342\200\234#41 closes with it, as nobody needs it now\342\200\235')"
want_none "the words field of a dated exception in a settled design's JSON" \
'{"exceptions": [
 {
  "id": "X2",
  "decision": "D4",
  "words": "#41 closes with it, as nobody needs it now",
  "date": "2026-10-30",
  "source": "review thread"
 }
]}'
# The controls: each takes away one part of the record, and the claim is judged again (L1).
want_row "the same sentence unquoted is a live claim" \
"#41 closes with it, as nobody needs it now." "1:41"
want_row "a quote with no date beside it is still a claim" \
"The owner said \"#41 closes with it, as nobody needs it now\" and moved on." "1:41"
want_row "a dated quote does not cover a claim outside its quote marks" \
"On 2026-10-30 the owner said \"keep the export\". Then #41 closes with it." "1:41"
want_row "a date far from the quote does not make it a record" \
"2026-10-30 was a long day and after the review the owner said \"#41 closes with it\" to the room." "1:41"
want_row "a words field whose exception carries no date is still judged" \
'{"exceptions": [
 {
  "id": "X2",
  "words": "#41 closes with it, as nobody needs it now",
  "source": "review thread"
 }
]}' "4:41"
want_row "another field of a dated exception is not a verbatim quote" \
'{"exceptions": [
 {
  "id": "X2",
  "decision": "#41 closes with it, as nobody needs it now",
  "date": "2026-10-30"
 }
]}' "4:41"

# --- one very long line is scanned in linear time (claude-config#2220) ---------------------
#
# A settled design page carries its frames as JSON on ONE line, and a script's template literal
# there is, to this scanner, a single inline code span, blanked to that many spaces. The table
# cell half of SENTENCE_END, `\s*\|\s*`, then started at every position of the run and read to its
# end from each, which is quadratic in the run's length: measured 2026-11-04, a 2.35 MB line was
# still scanning after 180 s, and the gate's 60 s limit refused the push. The span page is timed
# against a YARDSTICK,
# the same scanner on a line of the same length with no span, which was linear before the fix and
# after it, so the budget moves with the machine's load instead of asserting about it (L290), and
# a machine too starved to scan even the yardstick says UNMEASURED rather than failing (L411).
# Both pages end in a pending claim, so a scanner that sped up by reading less is caught too.
cat > "$WORKDIR/long-line.py" <<'PY'
import os, subprocess, sys, time
scanner = os.environ["SCANNER"]
size = 2_400_000
chunk = "<div class=card>x</div>"
body = (chunk * (size // len(chunk) + 1))[:size]
claim = " #41 closes with it."
plain = "<!doctype html>\n<script>const t = '" + body + "';</script>" + claim + "\n"
span = "<!doctype html>\n<script>const t = `" + body + "`;</script>" + claim + "\n"

def run(text, limit):
    t0 = time.monotonic()
    p = subprocess.run([sys.executable, scanner, "--stdin", "page.html"], input=text.encode(),
                       capture_output=True, timeout=limit)
    return time.monotonic() - t0, p.stdout.decode(errors="replace")

STARVED = 60
try:
    yard, out = run(plain, STARVED)
except subprocess.TimeoutExpired:
    print("STARVED the yardstick, a %d character line with no span, took over %d s, so this machine is too loaded to time the span page" % (len(plain), STARVED))
    sys.exit(0)
if "page.html:2:41:" not in out:
    print("FAIL the yardstick page lost its pending claim, so the scanner did not read the line to its end")
    sys.exit(0)
budget = max(10.0, 10 * yard)
try:
    took, out = run(span, budget)
except subprocess.TimeoutExpired:
    print("FAIL a %d character line holding a %d character inline code span took over %.1f s (ten times the %.2f s yardstick on the same length without the span): something in the scanner is super linear in a long line" % (len(span), size, budget, yard))
    sys.exit(0)
if "page.html:2:41:" not in out:
    print("FAIL the span page lost its pending claim after the span, so the scanner did not read the line to its end")
    sys.exit(0)
print("OK span %.2f s against a %.2f s yardstick" % (took, yard))
PY
long_line="$(SCANNER="$SCANNER" python3 "$WORKDIR/long-line.py")"
case "$long_line" in
  OK*) ok ;;
  STARVED*) echo "SUITE-PART-UNMEASURED ${long_line#STARVED }" ;;
  '') bad "the long line timing printed no verdict at all, so it never ran to an answer" ;;
  *) bad "${long_line#FAIL }" ;;
esac

# --- many pending claims in one paragraph are reported in linear time (claude-config#2233) -----
#
# Each row the scanner reports says which reference of the paragraph it is about. That index was
# counted afresh for every row over the whole paragraph up to the reference, so a paragraph holding
# n claims cost n times its own length: measured 2026-11-05, 80,000 claims in one 2 MB paragraph
# took 33 s against 1.4 s for the same paragraph with one claim. The claims page is timed against a
# YARDSTICK of the same length and the same references, every sentence but the last a citation, so
# the two differ only in how many rows they report. The yardstick is the MEDIAN of three runs, so
# one stalled run cannot set the standard (L656), and a machine too starved to scan it says
# UNMEASURED rather than failing (L411). Both pages are counted row by row, so a scanner that sped
# up by reporting fewer claims is caught too.
cat > "$WORKDIR/many-claims.py" <<'PY'
import os, statistics, subprocess, sys, time
scanner = os.environ["SCANNER"]
n = 80_000
claims = "Part #41 closes with it.\n" * n
plain = "Part #41 closed with it.\n" * (n - 1) + "Part #41 closes with it.\n"

def run(text, limit):
    t0 = time.monotonic()
    p = subprocess.run([sys.executable, scanner, "--stdin", "page.md"], input=text.encode(),
                       capture_output=True, timeout=limit)
    return time.monotonic() - t0, p.stdout.decode(errors="replace").splitlines()

STARVED = 60
yards = []
for _ in range(3):
    try:
        took, rows = run(plain, STARVED)
    except subprocess.TimeoutExpired:
        print("STARVED the yardstick, a %d character paragraph holding one claim, took over %d s, so this machine is too loaded to time the claims page" % (len(plain), STARVED))
        sys.exit(0)
    if rows != ["page.md:%d:41:Part #41 closes with it." % n]:
        print("FAIL the yardstick page should report its one claim, on line %d, and reported %d rows" % (n, len(rows)))
        sys.exit(0)
    yards.append(took)
yard = statistics.median(yards)
budget = max(10.0, 10 * yard)
try:
    took, rows = run(claims, budget)
except subprocess.TimeoutExpired:
    print("FAIL a paragraph of %d pending claims took over %.1f s (ten times the %.2f s median yardstick on the same paragraph with one claim): something in the scanner costs rows times paragraph length" % (n, budget, yard))
    sys.exit(0)
if len(rows) != n or rows[0] != "page.md:1:41:Part #41 closes with it." or rows[-1] != "page.md:%d:41:Part #41 closes with it." % n:
    print("FAIL the claims page should report all %d claims, one per line, and reported %d rows" % (n, len(rows)))
    sys.exit(0)
print("OK claims %.2f s against a %.2f s median yardstick" % (took, yard))
PY
many_claims="$(SCANNER="$SCANNER" python3 "$WORKDIR/many-claims.py")"
case "$many_claims" in
  OK*) ok ;;
  STARVED*) echo "SUITE-PART-UNMEASURED ${many_claims#STARVED }" ;;
  '') bad "the many claims timing printed no verdict at all, so it never ran to an answer" ;;
  *) bad "${many_claims#FAIL }" ;;
esac

# The scanner must never be the one asking GitHub (the hook owns the lookups): no process
# spawning and no network module anywhere in it. Its docstring may SAY "gh"; its code may not
# reach one.
if grep -Eq 'subprocess|urllib|socket|os\.system|os\.popen|http\.client' "$SCANNER"; then
  bad "the scanner must stay pure: it imports or calls something that could spawn gh or reach the network"
else ok; fi

# ---------------------------------------------------------------------------------------
# 2. The hook, end to end.
# ---------------------------------------------------------------------------------------

# A fake gh that answers a fixed state per issue number, records every call, and can be put
# into a failure mode. It lives with its own state files so each case gets a fresh one.
mk_bin() {  # prints the bin dir
  local bin; bin="$(mktemp -d "$WORKDIR/bin.XXXXXX")"
  : > "$bin/calls"; : > "$bin/states"; : > "$bin/mode"
  cat > "$bin/gh" <<'EOF'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")" && pwd)"
echo "$*" >> "$d/calls"
mode="$(cat "$d/mode" 2>/dev/null)"
case "$mode" in
  auth)    echo "HTTP 401: Bad credentials (https://api.github.com/graphql)" >&2; exit 1 ;;
  network) echo "error connecting to api.github.com" >&2; exit 1 ;;
esac
num=""; repo=""
args=("$@")
i=0
while [ $i -lt ${#args[@]} ]; do
  case "${args[$i]}" in
    --repo) i=$((i+1)); repo="${args[$i]}" ;;
    --json) i=$((i+1)) ;;
    issue|view) ;;
    *) [ -z "$num" ] && num="${args[$i]}" ;;
  esac
  i=$((i+1))
done
line="$(awk -v n="$num" '$1 == n { print; exit }' "$d/states")"
if [ -z "$line" ]; then
  echo "GraphQL: Could not resolve to an issue or pull request with the number of $num. (repository.issue)" >&2
  exit 1
fi
state="$(printf '%s' "$line" | awk '{print $2}')"
title="$(printf '%s' "$line" | cut -d' ' -f3-)"
printf '{"state":"%s","title":"%s"}\n' "$state" "$title"
EOF
  chmod +x "$bin/gh"
  printf '%s' "$bin"
}
set_state() { printf '%s %s %s\n' "$2" "$3" "$4" >> "$1/states"; }   # bin, number, STATE, title

# A fixture repo with a pushed baseline and an origin URL of the caller's choosing.
mk_repo() {  # $1 = origin url to record ; prints the work dir
  local root; root="$(mktemp -d "$WORKDIR/repo.XXXXXX")"
  (
    git init -q --bare "$root/origin.git"
    git init -q -b main "$root/work"
    cd "$root/work" || exit 1
    git config user.email t@t.t; git config user.name t
    mkdir -p docs src
    echo "# Widgets" > README.md
    echo "Baseline doc." > docs/notes.md
    echo "export const a = 1;" > src/a.ts
    git add -A; git commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin main
    git remote set-url origin "$1"
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
GH_URL="https://github.com/acme/widgets.git"

commit_file() {  # $1 repo, $2 path, $3 content
  ( cd "$1" && mkdir -p "$(dirname "$2")" && printf '%s\n' "$3" > "$2" && git add "$2" && git -c user.name=t -c user.email=t@t commit -qm "edit $2" ) >/dev/null 2>&1
}

CODE=0; MSG=""
run_hook() {  # $1 bin dir (or "" for PATH untouched), $2 cwd, $3 command, [$4 = PATH to use verbatim]
  local p path
  p="$(HK_CMD="$3" HK_CWD="$2" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  if [ -n "${4:-}" ]; then path="$4"; elif [ -n "$1" ]; then path="$1:$PATH"; else path="$PATH"; fi
  MSG="$(printf '%s' "$p" | PATH="$path" bash "$HOOK" 2>&1 >"$WORKDIR/hook-stdout")"; CODE=$?
  OUT="$(cat "$WORKDIR/hook-stdout")"
}
# want_notice <ERE> <desc>: a push let through says so in the systemMessage on stdout, the one place
# Claude Code shows a PreToolUse hook that exits 0; its stderr is discarded (claude-config#1906).
. "$DIR/lib/hook-notice.sh"
want_notice() { local why; why="$(hook_notice_verdict "$OUT" "$1")"; if [ -z "$why" ]; then ok; else bad "#1906 $2: $why"; fi; }
want_code() { if [ "$CODE" = "$1" ]; then ok; else bad "$2: expected exit $1, got $CODE; said: $MSG"; fi; }
want_says() { case "$MSG" in *"$1"*) ok ;; *) bad "$2: message did not say [$1], said: [$MSG]" ;; esac; }
want_quiet() { if [ -z "$MSG" ]; then ok; else bad "$1: expected no output, said: [$MSG]"; fi; }
calls() { sed '/^$/d' "$1/calls" | wc -l | tr -d ' '; }

PENDING_DOC='Slate cannot prove consent; the answer has to come from the landing page.
**#1041** is the issue for putting a privacy link and consent copy on the
booker itself.'
PAST_DOC='#1041 added the privacy link and consent copy to the booker.'

# --- the positive control: a closed issue named as pending is refused (L1) -------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "Add privacy policy links to the booker"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 2 "a closed issue in a pending sentence blocks the push"
want_says "PUSH BLOCKED" "the refusal is a refusal"
want_says "docs/pii.md:2" "the refusal names the file and line"
want_says "#1041 is closed" "the refusal names the issue and its state"
want_says "Add privacy policy links to the booker" "the refusal carries the issue title"
want_says "SKIP_DOC_REFS_CHECK=1" "the refusal names the override"
want_says "explain to the user" "the refusal says to explain before overriding"
[ "$(calls "$BIN")" = "1" ] && ok || bad "one candidate means one gh call, got $(calls "$BIN")"
case "$(cat "$BIN/calls")" in *"--repo acme/widgets"*) ok ;; *) bad "the repo must come from the origin URL, called: $(cat "$BIN/calls")" ;; esac

# --- the same sentence about an OPEN issue passes (both directions, L1) ----------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 OPEN "Add privacy policy links to the booker"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 0 "an open issue in a pending sentence passes"
want_quiet "an open issue passes quietly"
[ "$(calls "$BIN")" = "1" ] && ok || bad "the open case still asked gh once, got $(calls "$BIN")"

# --- a merged pull request is stale in the same way -------------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 256 MERGED "Precompute availability"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/plan.md "Rebase onto main once #256 merges."
run_hook "$BIN" "$R" "git push"
want_code 2 "a merged pull named as pending blocks the push"
want_says "#256 is merged" "the refusal says merged, not closed"

# --- a past claim is not a candidate, so gh is never asked --------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "Add privacy policy links to the booker"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PAST_DOC"
run_hook "$BIN" "$R" "git push"
want_code 0 "a past tense sentence about a closed issue passes"
want_quiet "a past tense sentence passes quietly"
[ "$(calls "$BIN")" = "0" ] && ok || bad "a past claim must not cost a lookup, got $(calls "$BIN") call(s)"

# --- a push touching no doc prints nothing and asks nothing -------------------------------
BIN="$(mk_bin)"
R="$(mk_repo "$GH_URL")"; commit_file "$R" src/b.ts "// #1041 is the issue for this"
run_hook "$BIN" "$R" "git push"
want_code 0 "a push with no doc file passes"
want_quiet "a push with no doc file is silent"
[ "$(calls "$BIN")" = "0" ] && ok || bad "no doc means no lookup, got $(calls "$BIN")"

# --- a doc with no pending claim is read and passes quietly -------------------------------
BIN="$(mk_bin)"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/notes.md "The guard was added in #730 and widened in #822."
run_hook "$BIN" "$R" "git push"
want_code 0 "a doc with citations only passes"
want_quiet "a doc with citations only is silent"

# --- gh missing: FAIL OPEN, out loud ------------------------------------------------------
# A PATH holding every tool the hook needs and no gh, so `command -v gh` really fails.
NOGH="$WORKDIR/nogh"; mkdir -p "$NOGH"
for t in bash sh git python3 sed awk grep sort uniq head tail cat mktemp xargs wc tr cut dirname basename env rm mkdir ls jq; do
  src="$(command -v "$t" 2>/dev/null)" && [ -n "$src" ] && ln -sf "$src" "$NOGH/$t"
done
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "" "$R" "git push" "$NOGH"
want_code 0 "gh missing fails open"
want_says "gh not found" "gh missing says why"
want_says "not checked" "gh missing says nothing was checked, so it cannot read as a pass"
want_says "1 pending claim" "gh missing says how many claims went unchecked"
want_notice "gh not found.*not checked" "gh missing is said where the person sees it"

# --- an origin that is not GitHub: nothing to ask, said out loud -------------------------
R="$(mk_repo "https://gitlab.example.com/acme/widgets.git")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$(mk_bin)" "$R" "git push"
want_code 0 "an origin that is not GitHub fails open"
want_notice "not a GitHub remote.*not checked" "and says the claims were not checked, where the person sees it"

# --- gh present but unauthenticated: the same fail open, its own words -------------------
BIN="$(mk_bin)"; echo auth > "$BIN/mode"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 0 "an unauthenticated gh fails open"
want_says "could not answer" "an unauthenticated gh says it could not answer"
want_says "401" "the fail open line carries gh's own reason"
want_says "nothing verified" "the fail open line says nothing was verified"
want_notice "could not answer.*401.*nothing verified" "the unauthenticated fail open is said where the person sees it"

# --- gh cannot reach GitHub: fail open too ------------------------------------------------
BIN="$(mk_bin)"; echo network > "$BIN/mode"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 0 "a network failure fails open"
want_says "error connecting" "the network failure is quoted"
want_notice "error connecting" "the network failure is said where the person sees it"

# --- an unreachable answer beside a real closed finding: still refused ------------------
# The fake cannot fail per issue, so this uses a missing issue as the second answer: the
# refusal must stand on the measured closed one and note the other rather than go quiet.
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "Add privacy policy links to the booker"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC
Retention is tracked in #99999."
run_hook "$BIN" "$R" "git push"
want_code 2 "a closed finding is refused even when another id could not be resolved"
want_says "#99999 does not exist" "a dangling reference is noted by number"

# --- the escape hatch, one command only -----------------------------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "Add privacy policy links to the booker"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "SKIP_DOC_REFS_CHECK=1 git push"
want_code 0 "SKIP_DOC_REFS_CHECK=1 lets the push through"
want_says "not checked" "the skip says out loud that nothing was checked"
want_notice "SKIP_DOC_REFS_CHECK=1 is set.*not checked" "the skip is said where the person sees it"
[ "$(calls "$BIN")" = "0" ] && ok || bad "the skip must not cost a lookup"
# The override is read by the shared helper the other push gates use (an inline VAR=1 anywhere
# in the one Bash command), and this suite does not re-decide its reach. What it does assert is
# that a look-alike is not the override.
run_hook "$BIN" "$R" "SKIP_DOC_REFS_CHECK=0 git push"
want_code 2 "SKIP_DOC_REFS_CHECK=0 is not the override"
run_hook "$BIN" "$R" "SKIP_DOC_REFS_CHECKS=1 git push"
want_code 2 "a misspelt override variable is not the override"

# --- a repo whose origin is not on GitHub: one skip line -----------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "git@gitlab.com:acme/widgets.git")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 0 "a non-GitHub origin passes"
want_says "not a GitHub remote" "a non-GitHub origin says why it skipped"
[ "$(calls "$BIN")" = "0" ] && ok || bad "a non-GitHub origin must not ask gh"

# --- the origin URL in each shape GitHub hands out ------------------------------------------
for url in "git@github.com:acme/widgets.git" "ssh://git@github.com/acme/widgets.git" "https://github.com/acme/widgets"; do
  BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
  R="$(mk_repo "$url")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
  run_hook "$BIN" "$R" "git push"
  want_code 2 "origin $url resolves to acme/widgets and blocks"
  case "$(cat "$BIN/calls")" in *"--repo acme/widgets"*) ok ;; *) bad "origin $url: wrong repo passed: $(cat "$BIN/calls")" ;; esac
done

# --- a full URL in the doc asks THAT repository ---------------------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 77 CLOSED "Elsewhere"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/x.md "https://github.com/other/place/issues/77 is the issue for the upstream half."
run_hook "$BIN" "$R" "git push"
want_code 2 "a full URL to a closed issue blocks"
case "$(cat "$BIN/calls")" in *"--repo other/place"*) ok ;; *) bad "a URL reference must ask its own repo: $(cat "$BIN/calls")" ;; esac
want_says "other/place#77 is closed" "the refusal names the foreign issue in full"

# --- dedupe and the cap ------------------------------------------------------------------------
BIN="$(mk_bin)"
body=""
for n in $(seq 100 144); do set_state "$BIN" "$n" OPEN "Issue $n"; body="$body
Part $n is tracked in #$n. Again, #$n is the issue for part $n."; done
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/big.md "$body"
run_hook "$BIN" "$R" "git push"
want_code 0 "45 open issues pass"
[ "$(calls "$BIN")" = "40" ] && ok || bad "45 ids named twice each must cost exactly 40 lookups (dedupe, then cap), got $(calls "$BIN")"
want_says "only the first 40" "the cap is said when it bites"
want_says "5 of them were NOT checked" "the cap says how many went unchecked"

BIN="$(mk_bin)"; set_state "$BIN" 5 OPEN "a"; set_state "$BIN" 6 OPEN "b"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/two.md "#5 tracks x. #6 tracks y. #5 is the issue for z."
run_hook "$BIN" "$R" "git push"
[ "$(calls "$BIN")" = "2" ] && ok || bad "two distinct ids named three times cost two lookups, got $(calls "$BIN")"
want_quiet "under the cap nothing is said"

# --- the push judged is the pushed RANGE, not the whole tree ----------------------------------
# The stale claim sits in a doc already on the base; this push touches a different file.
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"
# The origin URL is the fake GitHub one, so the push to the base goes through the bare repo's
# real path and the tracking ref is put back afterwards.
( cd "$R" && printf '%s\n' "$PENDING_DOC" > docs/pii.md && git add docs/pii.md \
  && git -c user.name=t -c user.email=t@t commit -qm stale \
  && git remote set-url origin "$(dirname "$R")/origin.git" && git push -q origin main \
  && git remote set-url origin "$GH_URL" ) >/dev/null 2>&1
commit_file "$R" docs/other.md "Nothing to see."
run_hook "$BIN" "$R" "git push"
want_code 0 "a stale claim in a doc this push does not touch is left alone"
[ "$(calls "$BIN")" = "0" ] && ok || bad "an untouched doc must not be read"
# ... and touching it is what brings it under judgement.
commit_file "$R" docs/pii.md "$PENDING_DOC
An unrelated edit."
run_hook "$BIN" "$R" "git push"
want_code 2 "touching the doc re-verifies the whole file, including the old claim"

# --- the whole file is read, not only the added lines ---------------------------------------
# (asserted above: the claim was on an untouched line of a touched file and still blocked)

# --- a commit chained before the push: the working tree is what the commit takes -----------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"
( cd "$R" && printf '%s\n' "$PENDING_DOC" > docs/pii.md ) >/dev/null 2>&1
run_hook "$BIN" "$R" "git add docs/pii.md && git commit -qm pii && git push"
want_code 2 "a pending doc that this command is about to commit is judged"
run_hook "$BIN" "$R" "git push"
want_code 0 "a push on its own judges the commits only, never the working tree"
# Only what the commit will carry (claude-config#457). Any add made this hook read EVERY untracked
# file, so another session's untracked doc was judged as this commit's.
( cd "$R" && printf '%s\n' "Unrelated." > docs/mine.md ) >/dev/null 2>&1
run_hook "$BIN" "$R" "git add docs/mine.md && git commit -qm mine && git push"
want_code 0 "an untracked doc the add does not name is not judged"
# The same commit and push typed from a subfolder (claude-config#4050). The paths the commit takes
# are written from the top of the repository, so the pending doc is opened from there: looked for
# under the folder the command runs in it was never found, and its claims went unread.
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"
( cd "$R" && printf '%s\n' "$PENDING_DOC" > docs/pii.md ) >/dev/null 2>&1
run_hook "$BIN" "$R/docs" "git add pii.md && git commit -qm pii && git push"
want_code 2 "#4050 a pending doc committed and pushed from a subfolder is judged"
want_says "docs/pii.md:2" "#4050 and the refusal names it from the top of the repository"
( cd "$R" && printf '%s\n' "Unrelated." > docs/mine.md ) >/dev/null 2>&1
run_hook "$BIN" "$R/docs" "git add mine.md && git commit -qm mine && git push"
want_code 0 "#4050 an untracked doc the add from a subfolder does not name is not judged"
# The folder the command was typed in cannot be entered when the add's paths are read there, so the
# docs the commit takes were never listed. That is refused: read as a commit taking nothing beyond
# the index, the pending doc went unread with nothing said. The stand in for git takes the folder
# away once the hook has asked for the top.
. "$DIR/lib/test_push_hook_git.sh" || bad "#4050 lib/test_push_hook_git.sh is missing"
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"
( cd "$R" && printf '%s\n' "$PENDING_DOC" > docs/pii.md ) >/dev/null 2>&1
vanishing_folder_git "$WORKDIR/vanish-git" "$R/docs" || bad "#4050 the stand in for git could not be written"
run_hook "$BIN" "$R/docs" "git add pii.md && git commit -qm pii && git push" "$WORKDIR/vanish-git:$BIN:$PATH"
want_code 2 "#4050 a typed folder that cannot be entered when the add is read refuses the push"
want_says "/docs, the folder this command was typed in" "#4050 and the refusal names the folder"
[ -d "$R/docs.gone" ] && ok || bad "#4050 the stand in never took the folder away, so the row above measured nothing"
# Git cannot name the top of the work tree the push is in, so no doc can be read from it. The push
# is allowed, as it is when the scanner or gh is missing, and the notice says nothing was checked:
# it went through in silence. The fixture's committed doc is refused when git can name the top.
topless_git "$WORKDIR/topless-git" || bad "#4050 the stand in for git could not be written"
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"
commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 2 "#4050 control: the fixture's doc is refused when git can name the top"
run_hook "$BIN" "$R" "git push" "$WORKDIR/topless-git:$BIN:$PATH"
want_code 0 "#4050 a work tree whose top git cannot name lets the push through"
want_notice 'git could not name the top of the repository' "#4050 and says nothing was checked, and why"
mkdir -p "$WORKDIR/no-work-folder" "$WORKDIR/empty-work-folder"
printf '%s\n' '#!/bin/sh' 'for word in "$@"; do case "$word" in *claude-doc-refs*) exit 1 ;; esac; done' \
  "exec \"$(command -v mktemp)\" \"\$@\"" > "$WORKDIR/no-work-folder/mktemp"
printf '%s\n' '#!/bin/sh' 'for word in "$@"; do case "$word" in *claude-doc-refs*) exit 0 ;; esac; done' \
  "exec \"$(command -v mktemp)\" \"\$@\"" > "$WORKDIR/empty-work-folder/mktemp"
chmod +x "$WORKDIR/no-work-folder/mktemp" "$WORKDIR/empty-work-folder/mktemp"
for made in no-work-folder empty-work-folder; do
  run_hook "$BIN" "$R" "git push" "$WORKDIR/$made:$BIN:$PATH"
  want_code 2 "#3925 a push whose docs could not be read, because no folder could be made to read them in ($made), is refused"
  want_says "could not read the docs the commits change, because no folder could be made to read them in" "#3925 and the refusal says why ($made)"
  want_says "OVERRIDE, this one push: SKIP_DOC_REFS_CHECK=1" "#3925 and names the way past it ($made)"
  run_hook "$BIN" "$R" "SKIP_DOC_REFS_CHECK=1 git push" "$WORKDIR/$made:$BIN:$PATH"
  want_code 0 "#3925 and that way past it still lets the push through ($made)"
done
# And a commit then push on a branch level with its upstream answers for its own commit, not for
# the last one already on the remote (the plain push range re-read it).
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
( cd "$R" && git remote set-url origin "$(dirname "$R")/origin.git" && git push -q origin main \
    && git remote set-url origin "$GH_URL" && printf '%s\n' "Unrelated." > docs/mine.md ) >/dev/null 2>&1
run_hook "$BIN" "$R" "git add docs/mine.md && git commit -qm mine && git push"
want_code 0 "a commit then push does not answer for a doc already on the remote"

# --- the session's cwd is not the repo -------------------------------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$WORKDIR" "cd $R && git push"
want_code 2 "cd-then-push from a non-repo cwd is still checked"
run_hook "$BIN" "$WORKDIR" "git -C $R push"
want_code 2 "git -C push from a non-repo cwd is still checked"

# --- not a push at all -------------------------------------------------------------------------
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "$BIN" "$R" "git status"
want_code 0 "a non-push command is not judged"
want_quiet "a non-push command is silent"
run_hook "$BIN" "$R" "echo 'git push'"
want_code 0 "a command that merely mentions a push is not judged"

# --- README, CLAUDE.md and AGENTS.md count as docs; build output does not -----------------------
for f in README.md CLAUDE.md AGENTS.md notes.mdx; do
  BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
  R="$(mk_repo "$GH_URL")"; commit_file "$R" "$f" "$PENDING_DOC"
  run_hook "$BIN" "$R" "git push"
  want_code 2 "$f is a doc file"
done
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"; commit_file "$R" node_modules/pkg/README.md "$PENDING_DOC"
( cd "$R" && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m noop ) >/dev/null 2>&1
run_hook "$BIN" "$R" "git push"
want_code 0 "a README under node_modules is not a doc of this repo"

# --- the detector's own reader (claude-config#486) -----------------------------
#
# lib/doc-issue-refs.py, which finds the candidate sentences, runs under python3, and nothing
# asked whether python3 was installed. Without it the candidate file came back empty, the
# emptiness test exited 0, and no issue reference in any doc was ever checked against GitHub: a
# machine with no python3 passed every push, with nothing said (L490, L42, L98).
. "$DIR/lib/no-python-path.sh"
NOPY_ROOT="$WORKDIR/nopy"
NOPY="$NOPY_ROOT/bin"
# jq linked in: the payload stays legible, so the only thing missing is the detector's interpreter.
npp_build_bin "$NOPY" jq
if npp_reaches_python3 "$NOPY"; then
  bad "the bare directory really reaches no python3: it found one, so nothing below measures its absence"
else ok; fi

# A doc naming an OPEN issue, on purpose: with no detector nothing can tell a stale claim from a
# live one, so the refusal comes from the absence rather than from a finding (L11).
BIN="$(mk_bin)"; set_state "$BIN" 1041 OPEN "Add privacy policy links to the booker"
R="$(mk_repo "$GH_URL")"; commit_file "$R" docs/pii.md "$PENDING_DOC"
run_hook "" "$R" "git push" "$BIN:$NOPY"
want_code 2 "with no python3 the push is refused rather than passed with no doc read at all"
want_says "python3" "and the refusal names the reader that is missing"
[ "$(calls "$BIN")" = "0" ] && ok || bad "the refusal asked gh nothing, since nothing was found to ask about, got $(calls "$BIN") call(s)"

# A command the missing detector takes nothing from is not refused (L54, L324).
run_hook "" "$R" "git status" "$BIN:$NOPY"
want_code 0 "a command that is not a push is not refused over a detector it never needed"

# The documented override still clears it (L109).
run_hook "" "$R" "SKIP_DOC_REFS_CHECK=1 git push" "$BIN:$NOPY"
want_code 0 "the visible override still clears the missing detector refusal"

# The control, the same push with python3 present: allowed, because the issue really is open. So
# the refusal above is the detector's absence and not a fixture that refuses everything (L159).
run_hook "$BIN" "$R" "git push"
want_code 0 "the control still allows the same push with python3 present"

# --- a merge from main does not bring main's docs under judgement again (claude-config#2185) ---
#
# A branch already pushed once merges main and pushes again. From its upstream, the range holds
# every doc main gained since, and a stale claim in one of them refused every branch in the repo
# that brought main in, until each took a one time skip. Those lines are main's: they are set
# apart the way lib/push-changes.sh sets them apart for the test and simplify gates (#2028).
# The branch is pushed once, then writes $1 in a commit of its own that is not pushed yet, then
# merges main, so its own line sits BEFORE the merge, where only the set apart can find it.
mk_merged() {  # $1 = what the branch writes to docs/feat.md ; prints the work dir
  local R; R="$(mk_repo "$GH_URL")"
  ( cd "$R" && git remote set-url origin "$(dirname "$R")/origin.git" \
    && git checkout -qb feat && printf '%s\n' "Feature notes." > docs/feat.md && git add docs/feat.md \
    && git -c user.name=t -c user.email=t@t commit -qm feat && git push -qu origin feat \
    && printf '%s\n' "$1" > docs/feat.md && git add docs/feat.md \
    && git -c user.name=t -c user.email=t@t commit -qm "feat edits its notes" \
    && git checkout -q main && printf '%s\n' "$PENDING_DOC" > docs/pii.md && git add docs/pii.md \
    && git -c user.name=t -c user.email=t@t commit -qm "main gains a doc" && git push -q origin main \
    && git checkout -q feat && git -c user.name=t -c user.email=t@t merge -q --no-edit origin/main \
    && git remote set-url origin "$GH_URL" ) >/dev/null 2>&1
  printf '%s' "$R"
}
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"; set_state "$BIN" 77 CLOSED "Export the report"
R="$(mk_merged "Nothing to see.")"
if [ -f "$R/docs/pii.md" ] && [ "$(git -C "$R" rev-parse --abbrev-ref '@{u}' 2>/dev/null)" = origin/feat ]; then ok
else bad "the fixture did not build: the branch must track origin/feat and hold main's doc after the merge"; fi
run_hook "$BIN" "$R" "git push"
want_code 0 "a stale claim already on main, arriving only through a merge from main, is not judged again"
[ "$(calls "$BIN")" = "0" ] && ok || bad "a doc only main changed must not be read, got $(calls "$BIN") call(s)"
run_hook "$BIN" "$R" "git commit -q --allow-empty -m more && git push"
want_code 0 "the same holds when the command commits before it pushes"

# ... while a claim the branch writes itself is still judged, merge or no merge.
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"; set_state "$BIN" 77 CLOSED "Export the report"
R="$(mk_merged "#77 is the issue for exporting the report.")"
run_hook "$BIN" "$R" "git push"
want_code 2 "a stale claim the branch adds is refused even though the branch also merged main"
want_says "docs/feat.md:1" "the refusal names the branch's own line"
case "$MSG" in *docs/pii.md*) bad "main's doc was judged beside the branch's: [$MSG]" ;; *) ok ;; esac

# ... and when the merge cannot be set apart, the whole range is judged as before, and says so.
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"; set_state "$BIN" 77 CLOSED "Export the report"
R="$(mk_merged "Nothing to see.")"
git -C "$R" update-ref -d refs/remotes/origin/main >/dev/null 2>&1
run_hook "$BIN" "$R" "git push"
want_code 2 "with no default branch known the merge is not set apart, so main's doc is judged as before"
want_says "docs/pii.md:2" "the whole range was read"
want_says "could not be told from the branch's" "the refusal says part of what it judged came in through the merge"

# ... and the same when the helper that sets the merge apart is missing beside the hook.
NOPC="$WORKDIR/nopc"; mkdir -p "$NOPC"
cp "$HOOK" "$NOPC/" && cp -RL "$DIR/lib" "$NOPC/lib" && rm -f "$NOPC/lib/push-changes.sh"
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_merged "Nothing to see.")"
SAVED_HOOK="$HOOK"; HOOK="$NOPC/check-doc-issue-refs.sh"
run_hook "$BIN" "$R" "git push"
HOOK="$SAVED_HOOK"
want_code 2 "with lib/push-changes.sh missing the whole range is judged, never skipped"
want_says "push-changes.sh, which sets apart what a merge of main brought in, is missing" "and the refusal names the missing helper"

# --- a quoted dated decision passes end to end, and an unquoted one beside it does not ---------
BIN="$(mk_bin)"; set_state "$BIN" 41 CLOSED "Export the report"
R="$(mk_repo "$GH_URL")"
commit_file "$R" docs/design.md 'Exception X2, decision D4, 2026-10-30: "#41 closes with it, as nobody needs it now" (review thread)'
run_hook "$BIN" "$R" "git push"
want_code 0 "a decision quoted with its date is a record, not a claim to rewrite"
commit_file "$R" docs/design.md 'Exception X2, decision D4, 2026-10-30: "#41 closes with it, as nobody needs it now" (review thread)

#41 closes with it.'
run_hook "$BIN" "$R" "git push"
want_code 2 "the same claim made outside the quote, in the same file, is still refused"
want_says "docs/design.md:3" "and the refusal names the live claim's line"

. "$DIR/lib/bent-git-fixture.sh"
BENT_BIN="$(mk_bin)"; set_state "$BENT_BIN" 1041 CLOSED "Add privacy policy links to the booker"
bent_tally() { if [ "$2" = ok ]; then ok; else bad "$1 ($2)"; fi; }
bent_run() {
  git -C "$1" remote set-url origin "$GH_URL" >/dev/null 2>&1
  run_hook "$BENT_BIN" "$1" "git push"
  BGF_RC="$CODE"; BGF_SAID="$MSG"
}
bent_caught() {
  bent_run "$1"
  case "$BGF_RC" in
    0) return 1 ;;
    2) case "$BGF_SAID" in *"docs/pii.md:2"*) return 0 ;; esac ;;
  esac
  return 3
}
BENT_PUSHED='Baseline doc.
'
bgf_rows "$WORKDIR/bent" docs/pii.md "$BENT_PUSHED" "$PAST_DOC
" "$PENDING_DOC
" "privacy link" bent_caught bent_tally
bgf_reading_rows "$WORKDIR/bent-names" docs/pii.md "$BENT_PUSHED" "$PAST_DOC
" "$PENDING_DOC
" bent_run bent_tally 2 diff "PUSH BLOCKED" "could not read" "SKIP_DOC_REFS_CHECK=1"
bgf_reading_rows "$WORKDIR/bent-contents" docs/pii.md "$BENT_PUSHED" "$PAST_DOC
" "$PENDING_DOC
" bent_run bent_tally 2 cat-file "PUSH BLOCKED" "could not read" "SKIP_DOC_REFS_CHECK=1"
bgf_unopened_rows "$WORKDIR/bent-unopened" check-doc-issue-refs.sh docs/pii.md "$BENT_PUSHED" "$PENDING_DOC
" bent_run bent_tally 2 "PUSH BLOCKED" "SKIP_DOC_REFS_CHECK=1"

ACCENTED="$(printf 'docs/caf\303\251.md')"
BIN="$(mk_bin)"; set_state "$BIN" 1041 CLOSED "x"
R="$(mk_repo "$GH_URL")"
( cd "$R" && printf '%s\n' "$PENDING_DOC" > "$ACCENTED" && git add "$ACCENTED" ) >/dev/null 2>&1
run_hook "$BIN" "$R" "git commit -qm staged && git push"
want_code 2 "a staged doc whose name holds a letter outside ASCII is judged when the command commits it"
want_says "#1041" "and its claim about the closed issue is the finding"
R="$(mk_repo "$GH_URL")"
( cd "$R" && printf '%s\n' "$PENDING_DOC" > "$ACCENTED" ) >/dev/null 2>&1
run_hook "$BIN" "$R" "git add docs && git commit -qm added && git push"
want_code 2 "an untracked doc whose name holds a letter outside ASCII is judged when the command's git add takes its folder"
R="$(mk_repo "$GH_URL")"
commit_file "$R" "$ACCENTED" "$PENDING_DOC"
run_hook "$BIN" "$R" "git push"
want_code 2 "a committed doc whose name holds a letter outside ASCII is judged"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
