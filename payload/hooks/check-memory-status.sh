#!/usr/bin/env bash
#
# check-memory-status.sh: print the memory lines that name a pull request or issue and hold a
# status word its state on GitHub does not fit (claude-config#3552). Each printed line is a lead
# for a person to read, not a verdict: the check cannot tell whether the word is about that
# reference, so it prints only what it measured (the line names the reference and holds the word;
# GitHub reports this state), never that the line says the reference is in a state.
#
# A memory folder (`~/.claude/projects/<project>/memory/`, its index MEMORY.md and the entry files
# beside it) loads into every session in that project, and is believed without re-checking (L244).
# A line that copied a status (a pull request still open) goes on telling every session that status
# after GitHub's has changed, and nothing else compares the two. The rule is to keep a pointer
# rather than a copied status; this check finds the lines still naming one that no longer fits.
#
# PRINT ONLY. It reads the folder and asks GitHub; it writes no file and changes no memory file.
# What it sends GitHub is the owner, repository and number of each reference it finds, under the
# account gh is signed in as, and no other text of the line. A path written in the shape
# owner/repo#N is taken for a reference, so its two parts are sent as an owner and a repository.
# Its output goes to the terminal that ran it and nowhere else, because a memory folder holds
# private notes and on the work MacBook names work repositories.
#
# WHAT IT READS. Each line is first cleaned: a byte order mark at the very start of a file's first
# line, and a carriage return at either end of any line, are dropped, and a line holding a byte that
# is not valid UTF-8 is read byte by byte rather than passed over. Then every line of MEMORY.md
# and of each other *.md file directly in the folder that holds BOTH a status word from
# STATUS_WORDS (matched as a whole word, any case) AND a pull request or issue that names its
# repository: `owner/repo#N` (at the start of the line or after anything
# but a letter, digit, underscore, dot, slash or hyphen, and with its number followed by anything
# but a letter, digit, underscore or hyphen), or a github.com pull or issues link whose number is
# followed the same way, underscores that close emphasis aside. What an inline
# link or an image points at, with its title, is never a reference unless it is a github.com pull
# or issues link; the link's text is read. GitHub is asked once per distinct reference, never once
# per line.
#
# A LINE STARTING LIKE A DEFINITION IS NOT READ. A line whose first thing, after up to three spaces,
# is `[label]:` may be a reference definition, which GitHub does not show, or prose that only starts
# that way, which it shows as text; telling them apart takes Markdown's whole grammar, so whatever
# follows the colon nothing on it is sent or printed as a lead. Each such line holding a reference
# or bare number and a status word (one that would have been checked or skipped had it been read)
# is counted and listed by line number for a person to read, and counted in the closing line, zero
# included, whenever that line is printed (a run that read every file and found nothing to check
# prints only that). A footnote ([^1]:) is shown as text and is read. A label ends at the first
# bracket not escaped by a backslash.
#
# KNOWN LIMITS, measured by the suite and not built. It reads one line at a time. A line indented
# four or more spaces or by a tab, or inside a fenced code block, is code in Markdown; with no fence
# state, the indented line is read as prose and a fenced line starting like a definition is not
# read. A definition spread over two lines (a label running on, a target or a title on the next
# line) has its second line read as prose. A definition inside a list item or a block quote does not
# start its line with the label, so it is read as prose. Only a newline ends a line: a file whose
# lines end in a carriage return alone is read as one line, and a carriage return alone inside a
# line is not a space.
#
# A status word with no number, or a number with no status word, is not a pair and is passed
# over. A status about anything else (a missing file, a vendor's check) is not GitHub's to confirm, yet on a line that
# also names a reference it is held against that reference, which is one reason a printed line is
# a lead and not a verdict.
#
# A NUMBER WITH NO REPOSITORY IS NEVER GUESSED. `#N`, `PR N`, `issue N`, or `repo#N` without its
# owner, on a status line, is skipped and said to be, with the line numbers, so a stale line there
# is not mistaken for a checked one. One with a letter or digit joined to its number (`#4open`,
# `#7_x`) names no issue and is passed over. Outside a link, a path tail or heading anchor leaves a bare #N
# behind, so its line is skipped too.
#
# VOLUME. One call per distinct reference on a status line, so a folder that copies few statuses
# costs few calls. Each call is bounded by MEMORY_STATUS_CALL_SECONDS (default 15) and the run by
# MEMORY_STATUS_TOTAL_SECONDS (default 120): once the overall limit is spent nothing more is
# asked, and every reference not asked is printed as could not check, with that reason.
#
# Run:  bash ~/.claude/hooks/check-memory-status.sh <memory folder>
# It is not wired into anything yet: where it should run is open on #3552.
#
# It answers with an EXIT CODE, and a caller judges by that, never by a line of the output (L184).
# The outcomes are kept apart because a check that reports clean when it could not ask is
# indistinguishable from a memory with nothing stale in it (L98, L11):
#
#   0  every status line naming a repository was checked and agrees with GitHub (or there was no
#      such line, which it says)
#   1  at least one line holds a status word that does not fit GitHub's state for a reference it
#      names (printed as a lead, and anything below is still printed)
#   2  nothing could be read: no folder named, not a folder, no memory file in it, an argument it
#      does not know, or a time limit (Environment, below) that is not a number above zero
#   3  no disagreement found, but at least one reference or file could not be checked
#   4  everything checked agrees, but at least one status line named a number with no repository,
#      or started like a link definition and was not read
#
# Environment:
#   MEMORY_STATUS_CALL_SECONDS   the limit on each gh call (default 15)
#   MEMORY_STATUS_TOTAL_SECONDS  the limit on all of them together (default 120)
# gh itself is found on the PATH, which is how the suite puts a stand in in front of it.

set -uo pipefail

# The status words of #3552, in ONE list. Longer phrases first, so "still open" is named as such
# rather than as "open" too.
STATUS_WORDS=("still open" "not merged" "open" "pending" "awaiting")

# What each status word claims about the state GitHub reports (OPEN, CLOSED or MERGED).
word_agrees() { # <status word> <state>  -> 0 when the word is true of that state
  case "$1" in
    "not merged") [ "$2" != MERGED ] ;;
    *) [ "$2" = OPEN ] ;;
  esac
}

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"

say() { printf 'check-memory-status: %s\n' "$*"; }
refuse() { say "$*"; exit 2; }

FOLDER=""
for arg in "$@"; do
  case "$arg" in
    -*) refuse "it does not know the argument '$arg' (it takes only a memory folder), so nothing was read." ;;
    *)
      [ -z "$FOLDER" ] || refuse "it takes one memory folder and was given more than one, so nothing was read."
      FOLDER="$arg" ;;
  esac
done
[ -n "$FOLDER" ] || refuse "name the memory folder to read, for example: bash ~/.claude/hooks/check-memory-status.sh ~/.claude/projects/<project>/memory"
[ -d "$FOLDER" ] || refuse "$FOLDER is not a folder, so nothing was read."

# The one bound every caller here shares, which kills the whole process group (lib/bounded-run.sh).
. "$DIR/lib/bounded-run.sh" 2>/dev/null || refuse "$DIR/lib/bounded-run.sh is missing, so gh could not be called with a time limit. Refusing rather than calling it unbounded."

# Read through lib/whole-number.sh (sourced by bounded-run.sh), which refuses anything but a number
# above zero and cuts leading zeros, so 08 is 8 rather than an octal error in the arithmetic below
# (L50).
raw="${MEMORY_STATUS_CALL_SECONDS:-15}"
CALL_SECONDS="$(whole_above_zero "$raw")" || refuse "MEMORY_STATUS_CALL_SECONDS is '$raw', which is not a number above zero."
raw="${MEMORY_STATUS_TOTAL_SECONDS:-120}"
TOTAL_SECONDS="$(whole_above_zero "$raw")" || refuse "MEMORY_STATUS_TOTAL_SECONDS is '$raw', which is not a number above zero."

# The index first, then each entry file beside it, in name order.
FILES=()
[ -f "$FOLDER/MEMORY.md" ] && FILES+=("$FOLDER/MEMORY.md")
for f in "$FOLDER"/*.md; do
  [ -f "$f" ] || continue
  [ "${f##*/}" = MEMORY.md ] && continue
  FILES+=("$f")
done
[ "${#FILES[@]}" -gt 0 ] || refuse "$FOLDER holds no MEMORY.md and no other .md file, so there was nothing to read."

URL_RE='https?://(www\.)?github\.com/([A-Za-z0-9][A-Za-z0-9-]*)/([A-Za-z0-9._-]+)/(pull|issues)/([0-9]+)(_*([^[:alnum:]_-]|$))'
# A short reference starts the line or follows a character that cannot be part of a path, so the
# tail of a longer path (payload/hooks/x#5) is never taken for owner/repo#N, printed, or sent. Its
# number ends the line or is followed by anything but a letter, digit, underscore or hyphen, so a
# heading anchor (decisions#3-rollout) is not read as number 3.
SHORT_RE='(^|[^[:alnum:]_./-])([A-Za-z0-9][A-Za-z0-9-]*)/([A-Za-z0-9._-]+)#([0-9]+)([^[:alnum:]_-]|$)'
OTHER_URL_RE='https?://[^[:space:]<>()]+'
LINK_TARGET_RE='[]][(][^)]*[)]'
# A line whose first thing, after up to three spaces, is [label]: may be a reference definition,
# which GitHub does not show, or prose that only starts that way, which it shows as text. Telling
# them apart takes Markdown's whole grammar for targets and titles, so whatever follows the colon
# such a line is not read: nothing on it is sent or printed as a lead, and the line is counted and
# listed instead. A list item shaped like one is prose, and so is a footnote ([^1]: ...). Inside the
# label a backslash and the character after it are part of the label, so the label ends at the first
# bracket that is not escaped, and that bracket must be followed by the colon.
LINK_DEF_RE='^ {0,3}[[]([^]^\\]|\\.)([^]\\]|\\.)*[]]:'
B='(^|[^[:alnum:]_])'; E='([^[:alnum:]_]|$)'
BARE_RE="(#[0-9]+|$B(pr|pull request|issue)s? +#?[0-9]+)_*$E"
BOM=$'\xef\xbb\xbf'; CR=$'\r'

PAIRS=""      # "<key>|<file name>|<line number>|<status words>|<references on the line>" per pair, in reading order
KEYS=$'\n'    # each distinct reference once, between newlines
SKIPPED=""    # "<file name> line(s) <numbers>" per file, for lines naming only a bare number
skipped_n=0
NOTREAD=""    # "<file name> line(s) <numbers>" per file, for status lines starting like a definition
notread_n=0
UNREADABLE=""
status_lines=0

# In a UTF-8 locale bash's =~ matches nothing in text holding a byte that is not valid UTF-8, so
# such a line would match no pattern and vanish uncounted. A line that ^.*$ cannot cover whole is
# read byte by byte under the C locale instead, and the locale is put back before the next line, so
# every valid line is read exactly as before. (A pattern that can match without reaching the bad
# byte, such as ^ alone, still matches, so the test must cover the whole line.)
lc_was_set="${LC_ALL+1}"; lc_orig="${LC_ALL-}"
restore_locale() { if [ -n "$lc_was_set" ]; then LC_ALL="$lc_orig"; else unset LC_ALL; fi; }

take_out() {
  if [ -n "$2" ]; then rest=${rest/"$1"/"$3"}; else rest="${rest%"$1"}$3"; fi
}

shopt -s nocasematch
for f in "${FILES[@]}"; do
  name="${f##*/}"
  if [ ! -r "$f" ]; then UNREADABLE="$UNREADABLE $name"; continue; fi
  ln=0; file_skips=""; file_notread=""
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln + 1))
    restore_locale
    [[ "$line" =~ ^.*$ ]] || LC_ALL=C
    # Cleaned before anything reads it, so nothing invisible decides how the line is read: a byte
    # order mark at the very start of the file, and a carriage return at either end of the line.
    [ "$ln" -eq 1 ] && line="${line#"$BOM"}"
    line="${line#"$CR"}"; line="${line%"$CR"}"
    is_def=0; [[ "$line" =~ $LINK_DEF_RE ]] && is_def=1
    # Names come out of the line before status words are read, so a word inside one (an
    # organization called open-something) is never read as a status: each reference, any other
    # link, what a link points at with its title, and a link's text that is the repo#N of a
    # reference on the line. What a link points at, with its title, goes before short references are read, so a path
    # or anchor there is never sent to GitHub. A word in a link's text is still read.
    rest="$line"; refs=""
    while [[ "$rest" =~ $URL_RE ]]; do
      refs="$refs ${BASH_REMATCH[2]}/${BASH_REMATCH[3]}#${BASH_REMATCH[5]}"
      take_out "${BASH_REMATCH[0]}" "${BASH_REMATCH[7]}" "_${BASH_REMATCH[6]}"
    done
    while [[ "$rest" =~ $OTHER_URL_RE ]]; do rest="${rest/"${BASH_REMATCH[0]}"/_}"; done
    while [[ "$rest" =~ $LINK_TARGET_RE ]]; do rest="${rest/"${BASH_REMATCH[0]}"/] }"; done
    while [[ "$rest" =~ $SHORT_RE ]]; do
      refs="$refs ${BASH_REMATCH[2]}/${BASH_REMATCH[3]}#${BASH_REMATCH[4]}"
      take_out "${BASH_REMATCH[0]}" "${BASH_REMATCH[5]}" " "
    done
    for r in $refs; do
      link_text="[${r#*/}]"
      rest="${rest//"$link_text"/[]}"
    done
    words=""
    for w in "${STATUS_WORDS[@]}"; do
      [ "$w" = open ] && [[ "$words" == *"still open"* ]] && continue
      [[ "$rest" =~ $B$w$E ]] && words="${words:+$words, }$w"
    done
    [ -n "$words" ] || continue
    bare=0; [[ "$rest" =~ $BARE_RE ]] && bare=1
    [ -n "$refs" ] || [ "$bare" -eq 1 ] || continue
    # A line starting like a definition was scanned only to know it would have been checked or
    # skipped had it been read; it adds no pair, so nothing on it is asked or printed as a lead.
    if [ "$is_def" -eq 1 ]; then
      notread_n=$((notread_n + 1)); file_notread="${file_notread:+$file_notread, }$ln"
      continue
    fi
    status_lines=$((status_lines + 1))
    if [ "$bare" -eq 1 ]; then
      skipped_n=$((skipped_n + 1)); file_skips="${file_skips:+$file_skips, }$ln"
    fi
    # Every status word on the line is held against every reference on it, because which reference
    # a word is about, and whether the line denies, quotes or only mentions it, cannot be read from
    # the words. Splitting the line between references would give "a#1 and b#2 are both still open"
    # no status for a#1, and a missed stale line is the fault this check exists for (L648). So the
    # output claims only what was measured, and says how many references the line names.
    # Owner and repository are case blind on GitHub, so one reference written two ways (or as a
    # link's text and its target) is one reference and one call.
    line_keys=" "
    for r in $refs; do
      key="$(printf '%s' "$r" | tr '[:upper:]' '[:lower:]')"
      [[ "$line_keys" == *" $key "* ]] || line_keys="$line_keys$key "
    done
    nrefs=0
    for key in $line_keys; do nrefs=$((nrefs + 1)); done
    for key in $line_keys; do
      PAIRS="$PAIRS$key|$name|$ln|$words|$nrefs"$'\n'
      [[ "$KEYS" == *$'\n'"$key"$'\n'* ]] || KEYS="$KEYS$key"$'\n'
    done
  done < "$f"
  restore_locale
  if [ -n "$file_skips" ]; then
    case "$file_skips" in *,*) SKIPPED="$SKIPPED; $name lines $file_skips" ;; *) SKIPPED="$SKIPPED; $name line $file_skips" ;; esac
  fi
  if [ -n "$file_notread" ]; then
    case "$file_notread" in *,*) NOTREAD="$NOTREAD; $name lines $file_notread" ;; *) NOTREAD="$NOTREAD; $name line $file_notread" ;; esac
  fi
done
shopt -u nocasematch

# ---------- asking GitHub, once per reference ----------
# The issues endpoint answers for a pull request too, carrying its merge time, so one call settles
# either. Every failure is put in words here, once (L35), and none of them reads as agreeing.
JQ='(if .pull_request then "pull-request" else "issue" end) + " " + .state + " " + (.pull_request.merged_at // "none")'
ask_github() { # <owner/repo> <number> <seconds>  -> BOUNDED_OUT, BOUNDED_RC
  local slug="$1"
  bounded_run "$3" gh api "repos/$slug/issues/$2" --jq "$JQ"
}
why_not() { # <exit code> <what gh printed> <seconds>  -> the reason, in words
  local rc="$1" out="$2"
  if [ "$rc" -eq 124 ]; then printf 'gh did not answer within %s second(s)' "$3"
  elif [ "$rc" -eq 4 ] || [[ "$out" == *"gh auth login"* ]] || [[ "$out" == *"HTTP 401"* ]]; then printf 'gh is not signed in, or GitHub refused its token'
  elif [[ "$out" == *"rate limit"* ]] || [[ "$out" == *"HTTP 429"* ]]; then printf 'GitHub refused it with a rate limit'
  elif [[ "$out" == *"HTTP 404"* ]]; then printf 'GitHub answered not found: the repository is not visible to this account, or it has no such number'
  elif [[ "$out" == *"SAML"* ]]; then printf 'GitHub refused it: the organization requires single sign on authorization for this token'
  elif [[ "$out" == *"error connecting"* ]] || [[ "$out" == *"no such host"* ]] || [[ "$out" == *"could not resolve"* ]] || [[ "$out" == *"network is unreachable"* ]] \
    || [[ "$out" == *"connection refused"* ]] || [[ "$out" == *"dial tcp"* ]] || [[ "$out" == *"proxyconnect"* ]] || [[ "$out" == *"i/o timeout"* ]]; then printf 'could not reach GitHub'
  elif [ -z "$out" ]; then printf 'gh exited %s and printed nothing' "$rc"
  else printf 'gh exited %s with a message this check does not recognize' "$rc"
  fi
}

RESULTS=$'\n'   # "<key> <STATE>" or "<key> ? <reason>" per reference
have_gh=1; command -v gh >/dev/null 2>&1 || have_gh=0
start=$SECONDS
while IFS= read -r key; do
  [ -n "$key" ] || continue
  repo="${key%#*}"; num="${key##*#}"
  if [ "$have_gh" -eq 0 ]; then
    RESULTS="$RESULTS$key ? gh is not installed on this PATH"$'\n'; continue
  fi
  left=$((TOTAL_SECONDS - (SECONDS - start)))
  if [ "$left" -le 0 ]; then
    RESULTS="$RESULTS$key ? the overall limit of $TOTAL_SECONDS second(s) ran out before it was asked"$'\n'; continue
  fi
  secs="$CALL_SECONDS"; [ "$left" -lt "$secs" ] && secs="$left"
  ask_github "$repo" "$num" "$secs"
  kind=""; state=""; merged=""
  read -r kind state merged _x <<< "$BOUNDED_OUT"
  if [ "$BOUNDED_RC" -ne 0 ]; then
    RESULTS="$RESULTS$key ? $(why_not "$BOUNDED_RC" "$BOUNDED_OUT" "$secs")"$'\n'
  elif [ "$kind" = pull-request ] && [ "$state" = closed ] && [ -n "$merged" ] && [ "$merged" != none ]; then
    RESULTS="$RESULTS$key MERGED"$'\n'
  elif { [ "$kind" = pull-request ] || [ "$kind" = issue ]; } && { [ "$state" = open ] || [ "$state" = closed ]; } && [ -n "$merged" ]; then
    state_up="$(printf '%s' "$state" | tr '[:lower:]' '[:upper:]')"
    RESULTS="$RESULTS$key $state_up"$'\n'
  else
    RESULTS="$RESULTS$key ? gh answered something that is not a state"$'\n'
  fi
done <<EOF
$KEYS
EOF

result_of() { # <key>  -> the line after the key: a STATE, or "? <reason>"
  local l
  while IFS= read -r l; do
    [ "${l%% *}" = "$1" ] && { printf '%s' "${l#* }"; return 0; }
  done <<EOF
$RESULTS
EOF
}

# ---------- the verdict ----------
agree=0; disagree=0; unchecked=0
STALE=""; CANNOT=""
while IFS='|' read -r key name ln words nrefs; do
  [ -n "$key" ] || continue
  res="$(result_of "$key")"
  case "$res" in
    '?'*) unchecked=$((unchecked + 1))
          CANNOT="${CANNOT}could not check $key ($name line $ln): ${res#\? }."$'\n'
          continue ;;
  esac
  bad=""
  IFS=',' read -r -a wl <<< "$words"
  for w in "${wl[@]}"; do
    w="${w# }"
    word_agrees "$w" "$res" || bad="${bad:+$bad, }\"$w\""
  done
  if [ -z "$bad" ]; then
    agree=$((agree + 1))
  else
    disagree=$((disagree + 1))
    case "$res" in
      MERGED) said="merged" ;; CLOSED) said="closed" ;; *) said="open" ;;
    esac
    if [ "$nrefs" -gt 1 ]; then
      STALE="${STALE}$name line $ln names $nrefs references and holds $bad; GitHub reports $key $said."$'\n'
    else
      STALE="${STALE}$name line $ln names $key and holds $bad; GitHub reports it $said."$'\n'
    fi
  fi
done <<EOF
$PAIRS
EOF

if [ -n "$STALE" ]; then
  printf '%s' "$STALE" | while IFS= read -r l; do say "$l"; done
  say "each line above names a reference and holds a status word that does not fit GitHub's state. It is a lead for a person to read, not a verdict: the word may be denied, quoted, in the past, or about something else on the line."
fi
[ -n "$CANNOT" ] && printf '%s' "$CANNOT" | while IFS= read -r l; do say "$l"; done
for u in $UNREADABLE; do say "could not read $u, so any status in it was not checked."; done
if [ "$skipped_n" -gt 0 ]; then
  say "skipped $skipped_n line(s) naming a number with no repository (${SKIPPED#; }). A repository is never guessed. Where the number is a pull request or issue, write it as owner/repo#N, or keep a pointer with no status word; where it is part of a path or a heading anchor, nothing was sent and the line can stay."
fi
if [ "$notread_n" -gt 0 ]; then
  say "did not read $notread_n line(s) starting like a Markdown link definition, [label]:, that pair a number with a status word (${NOTREAD#; }). Nothing on them was sent to GitHub. A real definition is not shown as text, but prose that starts this way is, so read these lines by hand."
fi

if [ "$status_lines" -eq 0 ] && [ "$notread_n" -eq 0 ] && [ -z "$UNREADABLE" ]; then
  say "no line in the ${#FILES[@]} file(s) read pairs a pull request or issue number with a status word, so there was nothing to check."
  exit 0
fi
# The three counts are per reference and line, so one reference on several lines is counted on each.
say "$status_lines line(s) pair a number with a status word. Counting each reference once for every line it is named on, $agree agree with GitHub, $disagree do not fit a status word on that line and $unchecked could not be checked; $skipped_n line(s) were skipped. $notread_n line(s) starting like a link definition were not read and are in none of these counts."

[ "$disagree" -gt 0 ] && exit 1
{ [ "$unchecked" -gt 0 ] || [ -n "$UNREADABLE" ]; } && exit 3
{ [ "$skipped_n" -gt 0 ] || [ "$notread_n" -gt 0 ]; } && exit 4
exit 0
