#!/usr/bin/env bash
# gh-allowance.sh: the floor of GitHub allowance every bulk reader stops at, so merges and status
# checks keep room (claude-config#4841). Sourced by a shell reader; run as a command by its Python
# twin, gh_allowance.py, so both follow this one rule and never a copy of it (L370).
#
# WHY. The account's hourly allowance (5,000 REST calls, 5,000 GraphQL points) is shared by every
# session on both Macs. On 2026-12-09 two bulk counts spent it between 9:02 and 9:10 PM ET, and 8
# calls in other sessions were refused, one merge twice. gh-poll.sh pauses only once GitHub refuses;
# this keeps a reserve before that.
#
# WHAT A BULK READER DOES. Any script that reads GitHub page after page, or once per item in a loop,
# calls GitHub through gha_gh in place of gh (gh_allowance.run in Python), and the scan
# test-gh-allowance-scan.sh fails on one that does not.
#
#   gha_gh ARGS...       runs `gh ARGS...` and reads the allowance left from that answer's own
#                        X-Ratelimit headers, out of gh's GH_DEBUG=api log, so the reading costs no
#                        call and is always of the bucket the call was charged to: graphql for gh pr
#                        list, gh issue list and gh api graphql, core for REST. REST's rate_limit
#                        endpoint is never read for it: on 2026-10-09 its graphql entry said 4,876
#                        left while GraphQL's own rateLimit said 502 (L82). gh's log never reaches
#                        the caller; gh's own messages, its output and its exit do. The log holds
#                        the answers' bodies, so it is read down a pipe and never put in a file,
#                        and a listing's pages are held in memory: a call killed part way leaves
#                        nothing of either on disk.
#                        When an answer leaves its bucket under the floor, the answer is still
#                        printed (it is good), and the RUN is stopped: every later gha_gh call in
#                        it, in a command substitution or a child process too, returns
#                        GHA_STOP_EXIT (75) without asking GitHub and says why on stderr.
#                        gh's words about its own settings (auth, config) ask GitHub nothing
#                        and are run whatever the run's state.
#                        `gh api --paginate` is paged here, one call a page, so a stop falls between
#                        pages and the listing ends with 75, never as a whole answer.
#   gha_stopped          0 when the run is stopped, with GHA_SAID saying why.
#   gha_stop_exit WHAT   the reader's last word: says WHAT stopped, why, and that what it printed
#                        is partial, and exits 75.
#   gha_floor LIMIT      the floor for a bucket of LIMIT.
#
# THE FLOOR is one setting, GH_ALLOWANCE_FLOOR, in calls of a 5,000 bucket: 500 by default, a tenth
# of the bucket, left for the merges and status checks that share it. A bucket of another size keeps
# the same share (search, 30 a minute, keeps 3). It is a reserve, not a guarantee: other sessions spend from
# the same allowance, and GitHub's own figure is approximate (pr-review-report.sh, #1014).
#
# THE RUN is GHA_RUN, the id of the first shell to source this (exported, so a child process and the
# Python twin share it): its process id and a random part, since the system hands a process id out
# again and a later process must not take up an older one's stop. Its stop is a file in
# GH_ALLOWANCE_STATE_DIR (default TMPDIR) holding the reset time and the sentence; it holds until
# GitHub's reset time, then lifts.
#
# Phase 2 of #4841 adds the wait for the reset: it belongs in gha_gh's check of gha_stopped, the one
# place a stopped call is refused, and takes its sleep through GH_ALLOWANCE_SLEEP.
#
# Seams: GH_ALLOWANCE_NOW (epoch seconds, the clock), GH_ALLOWANCE_STATE_DIR, GH_ALLOWANCE_GH (the
# gh to run, gh on PATH by default).

GHA_FLOOR_DEFAULT=500
GHA_STOP_EXIT=75
GHA_MARK="STOPPED FOR THE GITHUB ALLOWANCE:"
GHA_RUN="${GHA_RUN:-$$.$RANDOM$RANDOM}"; export GHA_RUN
GHA_SAID=""

gha__num(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
gha__now(){ case "${GH_ALLOWANCE_NOW:-}" in ''|*[!0-9]*) date +%s ;; *) printf '%s' "$GH_ALLOWANCE_NOW" ;; esac; }
# The stop is the run's, whatever account each call read as: a caller reads it after the call, when
# the call's own token is gone from the environment, so a run that reads as several accounts stops
# for all of them at the first one found low.
gha__stop_file(){
  local d="${GH_ALLOWANCE_STATE_DIR:-${TMPDIR:-/tmp}}"
  printf '%s/gh-allowance-stop.%s' "${d%/}" "$(printf '%s' "$GHA_RUN" | tr -c 'A-Za-z0-9_-' '_')"
}
gha_et(){
  # BSD date (macOS) reads seconds with -r; GNU date (CI's Linux) reads -r as a file, so -d @.
  TZ=America/New_York date -r "$1" '+%-I:%M %p ET' 2>/dev/null \
    || TZ=America/New_York date -d "@$1" '+%-I:%M %p ET' 2>/dev/null || printf 'an unknown time'
}

gha_floor(){   # $1 = the bucket's limit
  local f lim
  f="$(gha__num "${GH_ALLOWANCE_FLOOR:-}" "$GHA_FLOOR_DEFAULT")"
  lim="$(gha__num "${1:-}" 5000)"; [ "$lim" -ge 1 ] || lim=5000
  printf '%s' $(( f * lim / 5000 ))
}

# gh's GH_DEBUG=api log on standard input: each request is a block from "* Request at" to "* Request
# took" and the blank line after it (gh 2.89, held by test-gh-allowance.sh against logs captured
# from it). Prints one line of fields for gha__set: the resource, remaining, limit and reset of the
# last answer carrying rate limit headers (empty when none did, as for an answer from gh's cache)
# and the last answer's next page, from its Link header. Everything outside the blocks, gh's own
# messages, goes to stderr once the log has ended, so it follows gh's output.
gha__parse(){
  awk '
    function val(s) { sub(/^[^:]*: */, "", s); sub(/ *$/, "", s); return s }
    function commit() {
      if (q_rem != "") { res = q_res; rem = q_rem; lim = q_lim; rst = q_rst }
      nxt = q_nxt
    }
    { sub(/\r$/, "") }
    /^\* Request at / { blk = 1; skip = 0; q_res = q_rem = q_lim = q_rst = q_nxt = ""; next }
    blk && /^\* Request took / { blk = 0; skip = 1; commit(); next }
    blk {
      if (substr($0, 1, 2) == "< ") {
        l = tolower($0)
        if (l ~ /^< x-ratelimit-remaining: *[0-9]+ *$/) q_rem = val($0)
        else if (l ~ /^< x-ratelimit-limit: *[0-9]+ *$/) q_lim = val($0)
        else if (l ~ /^< x-ratelimit-reset: *[0-9]+ *$/) q_rst = val($0)
        else if (l ~ /^< x-ratelimit-resource: /) q_res = val($0)
        else if (l ~ /^< link: /) {
          n = split(val($0), parts, ",")
          for (i = 1; i <= n; i++) if (parts[i] ~ /rel="next"/ && match(parts[i], /<[^>]*>/))
            q_nxt = substr(parts[i], RSTART + 1, RLENGTH - 2)
        }
      }
      next
    }
    skip && /^$/ { skip = 0; next }
    { skip = 0; said = said $0 "\n" }
    END {
      if (blk) commit()
      printf "%s", said > "/dev/stderr"
      printf "%s\037%s\037%s\037%s\037%s", res, rem, lim, rst, nxt
    }'
  # Whatever awk left unread is read to its end, so a reader that failed early never closes the
  # pipe on gh while it is still answering.
  local rest
  while IFS= read -r rest || [ -n "$rest" ]; do :; done
}
# Sets GHA_R_RES, GHA_R_REM, GHA_R_LIM, GHA_R_RST and GHA_R_NEXT from gha__parse's line.
gha__set(){
  GHA_R_RES=""; GHA_R_REM=""; GHA_R_LIM=""; GHA_R_RST=""; GHA_R_NEXT=""
  IFS=$'\037' read -r GHA_R_RES GHA_R_REM GHA_R_LIM GHA_R_RST GHA_R_NEXT <<< "$1"
}
gha__read(){ gha__set "$(gha__parse < "$1")"; }   # $1 = a file holding gh's log
gha__sweep(){ find "$1" -maxdepth 1 -name 'gh-allowance-stop.*' -mtime +1 -delete 2>/dev/null; }

# Judges the reading gha__read left: under the floor, the run is stopped until GitHub's reset.
gha__judge(){
  local floor said f
  [ -n "$GHA_R_REM" ] || return 0
  floor="$(gha_floor "$GHA_R_LIM")"
  [ "$GHA_R_REM" -lt "$floor" ] || return 0
  said="the ${GHA_R_RES:-unnamed} allowance has $GHA_R_REM of ${GHA_R_LIM:-5000} left this hour, under the floor of $floor that bulk reads leave for merges and status checks (GH_ALLOWANCE_FLOOR)"
  if [ -n "$GHA_R_RST" ]; then said="$said, and GitHub resets it at $(gha_et "$GHA_R_RST")"; fi
  f="$(gha__stop_file)"
  gha__sweep "${f%/*}"
  printf '%s\t%s\n' "${GHA_R_RST:-0}" "$said" > "$f.$$" && mv "$f.$$" "$f" \
    || echo "gh-allowance: the stop could not be written to $f, so later calls in this run are not held to the floor." >&2
}

gha_stopped(){
  local f line rst
  GHA_SAID=""
  f="$(gha__stop_file)"
  [ -f "$f" ] || return 1
  IFS= read -r line < "$f" || [ -n "$line" ] || return 1
  rst="$(gha__num "${line%%$'\t'*}" 0)"
  if [ "$rst" -gt 0 ] && [ "$(gha__now)" -ge "$rst" ]; then rm -f "$f"; return 1; fi
  GHA_SAID="${line#*$'\t'}"
  return 0
}

gha_stop_exit(){   # $1 = what stopped, as a person names it ("the merge gap report")
  gha_stopped || GHA_SAID="${GHA_SAID:-its GitHub allowance fell under the floor kept for merges}"
  printf '%s %s stopped before reading everything, because %s. What it printed is partial, never a whole answer; run it again after the reset.\n' \
    "$GHA_MARK" "$1" "$GHA_SAID" >&2
  exit "$GHA_STOP_EXIT"
}

# Whether `gh ARGS` asks GitHub anything: these words only read or write gh's own settings on this Mac.
gha__asks(){
  case "${1:-}" in ''|auth|config|alias|completion|help|version|--help|--version) return 1 ;; esac
  return 0
}

gha__one(){
  local vals rc unread
  # gh's output goes straight to the caller's and its log down a pipe to the reader, so no file ever
  # holds the answers' bodies, whatever ends the call. errexit is put off inside, so a failing gh
  # still has its exit read. The exit follows the reading after a mark of its own, so a reader that
  # printed nothing (awk failing) leaves no reading, never the exit read as one.
  { vals="$(set +e; { GH_DEBUG=api "${GH_ALLOWANCE_GH:-gh}" "$@" 2>&1 >&3 3>&-; } | gha__parse 3>&-
            printf '\036%s' "${PIPESTATUS[0]}")"; } 3>&1
  gha__set "${vals%$'\036'*}"
  rc="$(gha__num "${vals##*$'\036'}" 1)"
  gha__judge
  # gh asked GitHub, it worked, and no allowance header was read, whatever its log looked like: the
  # floor is not being kept. Said once a run, so it is never silent (L551).
  if [ "$rc" -eq 0 ] && [ -z "$GHA_R_REM" ] && gha__asks "$@"; then
    unread="$(gha__stop_file).unread"
    [ -e "$unread" ] || { gha__sweep "${unread%/*}"; : > "$unread" 2>/dev/null
      echo "gh-allowance: no allowance header was read from gh's log of \`gh ${1:-} ${2:-}\` (GH_DEBUG=api), so that call was not held to the allowance floor. An answer from gh's cache carries none; otherwise gh's log has changed shape and nothing in this run is held (test-gh-allowance.sh holds the shape this reads). Said once a run." >&2; }
  fi
  return "$rc"
}

# `gh api --paginate`, one page a call: the page's own Link header names the next. Only a GET whose
# query is in the endpoint is paged; fields would be sent again on every page, so a call carrying
# them is refused (64) rather than paged wrong.
gha__paginate(){
  local args=() a ep_i=-1 slurp=0 jq=0 take=0 pages="" page last rc
  shift
  for a in "$@"; do
    if [ "$take" = 1 ]; then args+=("$a"); take=0; continue; fi
    if [ "$take" = 3 ]; then
      [ "$a" = GET ] || { echo "gh-allowance: gha_gh pages only a GET (-X $a). Nothing was asked." >&2; return 64; }
      take=0; continue
    fi
    case "$a" in
      --paginate) ;;
      --slurp) slurp=1 ;;
      -f|-F|--field|--raw-field|--input|-f*|-F*|--field=*|--raw-field=*|--input=*)
        echo "gh-allowance: gha_gh pages only a GET whose query is in the endpoint, and this one carries fields ($a). Nothing was asked." >&2; return 64 ;;
      -X|--method) take=3 ;;
      -XGET|--method=GET) ;;
      -X*|--method=*) echo "gh-allowance: gha_gh pages only a GET ($a). Nothing was asked." >&2; return 64 ;;
      -q|--jq|-t|--template) jq=1; args+=("$a"); take=1 ;;
      -H|--header|--hostname|-p|--preview|--cache) args+=("$a"); take=1 ;;
      -*) args+=("$a") ;;
      *) [ "$ep_i" -ge 0 ] || ep_i=${#args[@]}; args+=("$a") ;;
    esac
  done
  [ "$ep_i" -ge 0 ] || { echo "gh-allowance: gha_gh api --paginate was given no endpoint. Nothing was asked." >&2; return 64; }
  if [ "$slurp" = 1 ] && [ "$jq" = 1 ]; then echo "gh-allowance: --slurp does not go with --jq or --template, as in gh. Nothing was asked." >&2; return 64; fi
  while :; do
    if [ "$slurp" = 1 ]; then
      # The pages are held here, never in a file. A page is read in a command substitution, which
      # keeps nothing gha__one set, so its exit and the next page come back on a last line.
      page="$(gha__one api "${args[@]}"; printf '\n%s\t%s' "$?" "$GHA_R_NEXT")"
      last="${page##*$'\n'}"; page="${page%$'\n'*}"
      rc="$(gha__num "${last%%$'\t'*}" 1)"; GHA_R_NEXT="${last#*$'\t'}"
      pages="$pages$page"$'\n'
    else
      gha__one api "${args[@]}"; rc=$?
    fi
    [ "$rc" -eq 0 ] || return "$rc"
    [ -n "$GHA_R_NEXT" ] || break
    if gha_stopped; then
      printf '%s %s. The listing stopped before its next page, so what was printed is partial.\n' "$GHA_MARK" "$GHA_SAID" >&2
      return "$GHA_STOP_EXIT"
    fi
    args[$ep_i]="$GHA_R_NEXT"
  done
  if [ "$slurp" = 1 ]; then printf '%s' "$pages" | jq -s .; rc=$?; return "$rc"; fi
  return 0
}

gha_gh(){
  local a
  # Words that only touch gh's own settings spend none of the allowance, so no stop holds them.
  gha__asks "$@" || { "${GH_ALLOWANCE_GH:-gh}" "$@"; return; }
  if gha_stopped; then
    printf '%s %s. This call was not made.\n' "$GHA_MARK" "$GHA_SAID" >&2
    return "$GHA_STOP_EXIT"
  fi
  if [ "${1:-}" = api ]; then
    for a in "$@"; do [ "$a" != --paginate ] || { gha__paginate "$@"; return; }; done
  fi
  gha__one "$@"
}

# RUN AS A COMMAND, for the Python twin and claude-sync, which do not source this file:
#   call ARGS...    gha_gh ARGS...; exits with its exit
#   floor [LIMIT]   the floor for a bucket of LIMIT (5000)
#   stop-exit WHAT  gha_stop_exit WHAT
#   said            prints why the run is stopped and exits 0, or prints nothing and exits 1
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    call) shift; gha_gh "$@"; exit $? ;;
    floor) gha_floor "${2:-5000}"; echo; exit 0 ;;
    stop-exit) gha_stop_exit "${2:-the reader}" ;;
    said) gha_stopped || exit 1; printf '%s\n' "$GHA_SAID"; exit 0 ;;
    *) echo "usage: gh-allowance.sh call ARGS... | floor [LIMIT] | stop-exit WHAT | said" >&2; exit 64 ;;
  esac
fi
