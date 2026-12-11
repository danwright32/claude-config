#!/usr/bin/env bash
# gh-allowance.sh: the floor of GitHub allowance every bulk reader stops at, so merges and status
# checks keep room (claude-config#4841), with the retries, the wait for the reset and the checkpoint
# that let a bulk read finish in one run (claude-config#4830). Sourced by a shell reader; run as a
# command by its Python twin, gh_allowance.py, so both follow this one rule and never a copy of it
# (L370).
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
#                        and a read's answer and a listing's pages are held in memory: with no
#                        checkpoint open, a call killed part way leaves nothing of either on disk.
#                        When an answer leaves its bucket under the floor, the answer is still
#                        printed (it is good), and the RUN is stopped: every later gha_gh call in
#                        it, in a command substitution or a child process too, returns
#                        GHA_STOP_EXIT (75) without asking GitHub and says why on stderr, unless
#                        the run waits (GH_ALLOWANCE_WAIT, below).
#                        gh's words about its own settings (auth, config) ask GitHub nothing
#                        and are run whatever the run's state.
#                        `gh api --paginate` is paged here, one call a page, so a stop falls between
#                        pages and the listing ends with 75, never as a whole answer.
#   gha_stopped          0 when the run is stopped, with GHA_SAID saying why and GHA_STOP_RST the
#                        reset it holds until (0 when GitHub named none).
#   gha_stop_exit WHAT   the reader's last word: says WHAT stopped, why, and that what it printed
#                        is partial, and exits 75.
#   gha_floor LIMIT      the floor for a bucket of LIMIT.
#   gha_failed           prints, in short, why the last call of this run that gave up on server
#                        errors or a secondary rate limit failed ("HTTP 502 on each of 4 tries",
#                        "HTTP 429 on each of 4 tries"), and returns 0; returns 1
#                        when the last call did not end that way.
#   gha_tries            how many tries this run has made beyond each call's first, so a reader that
#                        counts its calls counts every one GitHub was asked.
#   gha_refused          how many calls of this run GitHub refused for the rate limit: each returned
#                        75 and was made, where a 75 from the stop holding a call was never made.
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
# A READ, for what follows, is a `gh api` GET (a call sending fields is a POST to gh unless -X GET
# says otherwise), a `gh api graphql` query that is not a mutation, gh search, or a gh noun with list,
# view, checks, diff or status. Anything else may have changed something, so it is never tried again
# and never kept.
#
# SERVER ERRORS. A read GitHub answers with a 5xx is tried again, GH_ALLOWANCE_RETRIES times (3 by
# default, so 4 tries), after waits of GH_ALLOWANCE_BACKOFF seconds (2) times 4 to the try before
# (2, 8, 32), each wait at most 300 seconds (GHA_RETRY_AFTER_MAX), however many retries are set. A
# secondary rate limit, a 429 or a 403 naming a Retry-After while allowance is left, is tried again
# the same way after the Retry-After (at most 300 seconds too). Only the last try's answer reaches
# the caller. A call that runs out of tries says so on the notice stream, naming the status and the
# tries, and calling it a server error or a secondary rate limit by its status, and gha_failed reads
# it back. Neither is waited on as if the allowance would reset, since neither is cured by the hourly
# reset (#4830).
#
# REFUSED FOR THE RATE LIMIT. A 403 or 429 whose X-Ratelimit-Remaining is 0 stops the run as an answer
# under the floor does, and the call returns 75, never gh's own exit, so a reader tells it apart from
# a server error or a secondary rate limit. A read's refusal body is not printed; a write's output reaches the caller as gh
# writes it, before the refusal is known, and a refused write is never made again, the wait or not.
#
# THE WAIT. With GH_ALLOWANCE_WAIT=1 (exported, so a child and the Python twin wait too) a stopped
# run waits in place of refusing: the next call sleeps until GitHub's reset and 5 seconds more,
# lifts the stop and is made, so no call is made under the floor and the run carries on. A call
# refused for the rate limit is made again after that wait, at most GH_ALLOWANCE_RETRIES times. A
# reset GitHub did not name, or one more than GH_ALLOWANCE_WAIT_MAX seconds away (3900, an hour and
# five minutes), is not waited for: the call is refused as without the wait, saying why.
#
# THE CHECKPOINT. gha_checkpoint_open NAME KEY opens a folder for this run under
# GH_ALLOWANCE_CHECKPOINT_DIR (default ~/.claude/state/gh-checkpoints, never synced), named for NAME
# and a hash of KEY, which holds what makes two runs the same run (a reader's arguments). Each good
# answer to a `gh api` read is kept there, its body and its next page link, each written whole and
# then renamed into place, so a crash mid write leaves only a temporary file that is never read as an
# answer. When a run with the same NAME and KEY opens it again within GH_ALLOWANCE_CHECKPOINT_AGE
# seconds (86400, a day) of the first run's start, it RESUMES: the answers kept so far are read back
# in place of asking GitHub, and only the rest are asked. A run never reads back answers it kept
# itself, so a fresh run asks exactly what it always did. The folder and its files are its owner's
# alone (700 and 600). The answers are GitHub's own bodies, so a reader keeps them only while a run
# could still resume: it closes the checkpoint when it ends whole, and keeps it when it was stopped,
# killed, or left something unread for a read GitHub did not answer. A folder left longer than
# GH_ALLOWANCE_CHECKPOINT_AGE, past any resume, is removed by the next open of any checkpoint,
# whatever its NAME. A folder appears whole and goes whole: it is built under a name of its own
# and renamed into place, and renamed away before it is removed, so a run killed at any step leaves
# a whole checkpoint to resume or a leftover the next sweep removes, never a folder that blocks the
# reader for good. Nothing is removed under GH_ALLOWANCE_CHECKPOINT_DIR but a checkpoint's own
# folder (named for a hash, holding its started file), its lock and the files beside it, and such
# a leftover (.new.<hash>.<pid> or .del.<hash>.<pid>) once its run has gone or it is as old as a
# checkpoint the sweep removes; anything else there stays. The lock names its run by pid and by
# when that process started, so a killed run whose pid the system has handed to another process
# never holds it.
#   gha_checkpoint_open NAME KEY    sets and exports GHA_CHECKPOINT; GHA_CKPT_RESUMED is the first
#                                   run's start (epoch seconds) when it resumed, empty when fresh, and
#                                   GHA_CKPT_KEPT how many answers it can read back. 1 when the
#                                   folder could not be made, said on stderr: the run goes on without.
#                                   2 when another run with the same NAME and KEY still has it open,
#                                   said on stderr with that run's pid (GHA_CKPT_HOLDER): the reader
#                                   stops, asking nothing, since it would ask for the same answers.
#                                   A lock whose run has gone is taken over, as is one whose pid
#                                   now names a process that started at another time.
#   gha_checkpoint_value NAME DEFAULT   prints the value the run pinned as NAME, pinning DEFAULT the
#                                   first time: a value a resumed run must share with the first one,
#                                   such as the clock its windows end at.
#   gha_checkpoint_close            removes the checkpoint and its lock.
#   gha_checkpoint_release          lets go of the lock and keeps the folder, for a run that stops
#                                   (gha_stop_exit does it), so the next run resumes it.
#   gha_replays                     how many answers this run has read back from its checkpoint, so a
#                                   reader counts as calls only what it asked.
#
# NOTICES (a wait, a retry, a call that gave up) go to the file descriptor GH_ALLOWANCE_NOTICE_FD names
# (2 when unset or not open), so a reader that throws gh's own messages away can still show them.
#
# Seams: GH_ALLOWANCE_NOW (epoch seconds, the clock), GH_ALLOWANCE_STATE_DIR, GH_ALLOWANCE_GH (the
# gh to run, gh on PATH by default), GH_ALLOWANCE_SLEEP (the command every wait and retry sleeps
# with, given the seconds; sleep by default), GH_ALLOWANCE_KILL_AT (kills the run just after its nth
# write to a checkpoint; see gha__wrote).

GHA_FLOOR_DEFAULT=500
GHA_STOP_EXIT=75
GHA_RETRIES_DEFAULT=3
GHA_BACKOFF_DEFAULT=2
GHA_WAIT_MAX_DEFAULT=3900
GHA_RETRY_AFTER_MAX=300
GHA_CKPT_AGE_DEFAULT=86400
GHA_MARK="STOPPED FOR THE GITHUB ALLOWANCE:"
# Its own folder by parameter expansion, never dirname (claude-config#1104). pid-lock.sh is the one
# reading of whether a pid still runs, for the checkpoint's lock; without it no checkpoint is opened.
_GHA_LIB="${BASH_SOURCE[0]%/*}"; [ "$_GHA_LIB" != "${BASH_SOURCE[0]}" ] || _GHA_LIB=.
# shellcheck source=pid-lock.sh
. "$_GHA_LIB/pid-lock.sh" 2>/dev/null || true
GHA_RUN="${GHA_RUN:-$$.$RANDOM$RANDOM}"; export GHA_RUN
GHA_SAID=""
GHA_STOP_RST=0

gha__num(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
# gha__num into GHA__N, with no subshell. Every call passes through the helpers below, and each
# subshell is a fork of a shell holding this whole file, which under load cost more than gh itself
# did (#4934, test-gh-allowance.sh section 14 counts them).
# These setters write names spelled out here, never a name handed in as an argument: the Slack
# drafts gate reads every script that sources this file, and past a name set through a variable it
# is sure of no variable, so it refuses any later source through one (tests/test-hang-wait-suites-gate.sh).
gha__numset(){ case "$1" in ''|*[!0-9]*) GHA__N="$2" ;; *) GHA__N="$1" ;; esac; }
gha__now(){ case "${GH_ALLOWANCE_NOW:-}" in ''|*[!0-9]*) date +%s ;; *) printf '%s' "$GH_ALLOWANCE_NOW" ;; esac; }
# The stop is the run's, whatever account each call read as: a caller reads it after the call, when
# the call's own token is gone from the environment, so a run that reads as several accounts stops
# for all of them at the first one found low.
# gha__stop_path sets GHA__STOP to it. A run id of letters, digits, _, - and . (what this file makes)
# is spelled out with no subshell; any other is put through tr as before, so both give one name.
gha__stop_path(){
  local d="${GH_ALLOWANCE_STATE_DIR:-${TMPDIR:-/tmp}}" id
  case "$GHA_RUN" in
    *[!0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.-]*)
      id="$(printf '%s' "$GHA_RUN" | tr -c 'A-Za-z0-9_-' '_')" ;;
    *) id="${GHA_RUN//./_}" ;;
  esac
  GHA__STOP="${d%/}/gh-allowance-stop.$id"
}
gha__stop_file(){ gha__stop_path; printf '%s' "$GHA__STOP"; }
gha_et(){
  # BSD date (macOS) reads seconds with -r; GNU date (CI's Linux) reads -r as a file, so -d @.
  TZ=America/New_York date -r "$1" '+%-I:%M %p ET' 2>/dev/null \
    || TZ=America/New_York date -d "@$1" '+%-I:%M %p ET' 2>/dev/null || printf 'an unknown time'
}
gha__sleep(){ "${GH_ALLOWANCE_SLEEP:-sleep}" "$1"; }
# A descriptor that is not open falls back to stderr, so a notice is never lost to a bad setting.
gha__notice(){
  local fd="${GH_ALLOWANCE_NOTICE_FD:-2}"
  case "$fd" in [0-9]|[1-9][0-9]) ;; *) fd=2 ;; esac
  { : >&"$fd"; } 2>/dev/null || fd=2
  printf '%s\n' "$1" >&"$fd"
}

gha_floor(){ gha__floorset "${1:-}"; printf '%s' "$GHA__FLOOR"; }   # $1 = the bucket's limit
gha__floorset(){   # LIMIT: gha_floor into GHA__FLOOR, with no subshell
  local _gf_f
  gha__numset "${GH_ALLOWANCE_FLOOR:-}" "$GHA_FLOOR_DEFAULT"; _gf_f="$GHA__N"
  gha__numset "${1:-}" 5000; [ "$GHA__N" -ge 1 ] || GHA__N=5000
  GHA__FLOOR=$(( _gf_f * GHA__N / 5000 ))
}

# gh's GH_DEBUG=api log on standard input: each request is a block from "* Request at" to "* Request
# took" and the blank line after it (gh 2.89, held by test-gh-allowance.sh against logs captured
# from it). Prints one line of fields for gha__set, after a \035 mark: the resource, remaining,
# limit and reset of the last answer carrying rate limit headers (empty when none did, as for an
# answer from gh's cache), and the last answer's next page (from its Link header), HTTP status and
# Retry-After. Everything outside the blocks, gh's own messages, goes to stderr once the log has
# ended, so it follows gh's output.
gha__parse(){
  awk '
    function val(s) { sub(/^[^:]*: */, "", s); sub(/ *$/, "", s); return s }
    function commit() {
      if (q_rem != "") { res = q_res; rem = q_rem; lim = q_lim; rst = q_rst }
      nxt = q_nxt; st = q_st; ra = q_ra
    }
    { sub(/\r$/, "") }
    /^\* Request at / { blk = 1; skip = 0; q_res = q_rem = q_lim = q_rst = q_nxt = q_st = q_ra = ""; next }
    blk && /^\* Request took / { blk = 0; skip = 1; commit(); next }
    blk {
      if (substr($0, 1, 2) == "< ") {
        l = tolower($0)
        if (l ~ /^< http\/[0-9.]+ [0-9][0-9][0-9]( |$)/) { split($0, w, " "); q_st = w[3] }
        else if (l ~ /^< x-ratelimit-remaining: *[0-9]+ *$/) q_rem = val($0)
        else if (l ~ /^< x-ratelimit-limit: *[0-9]+ *$/) q_lim = val($0)
        else if (l ~ /^< x-ratelimit-reset: *[0-9]+ *$/) q_rst = val($0)
        else if (l ~ /^< x-ratelimit-resource: /) q_res = val($0)
        else if (l ~ /^< retry-after: *[0-9]+ *$/) q_ra = val($0)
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
      printf "\035%s\037%s\037%s\037%s\037%s\037%s\037%s", res, rem, lim, rst, nxt, st, ra
    }'
  # Whatever awk left unread is read to its end, so a reader that failed early never closes the
  # pipe on gh while it is still answering.
  local rest
  while IFS= read -r rest || [ -n "$rest" ]; do :; done
}
# Sets GHA_R_RES, GHA_R_REM, GHA_R_LIM, GHA_R_RST, GHA_R_NEXT, GHA_R_STATUS and GHA_R_RETRY from
# gha__parse's line, read from its last \035 mark.
gha__set(){
  GHA_R_RES=""; GHA_R_REM=""; GHA_R_LIM=""; GHA_R_RST=""; GHA_R_NEXT=""; GHA_R_STATUS=""; GHA_R_RETRY=""
  case "$1" in *$'\035'*) ;; *) return 0 ;; esac
  IFS=$'\037' read -r GHA_R_RES GHA_R_REM GHA_R_LIM GHA_R_RST GHA_R_NEXT GHA_R_STATUS GHA_R_RETRY <<< "${1##*$'\035'}"
}
gha__read(){ gha__set "$(gha__parse < "$1")"; }   # $1 = a file holding gh's log
# A day in minutes: find's -mtime +1 matches only files at least two days old, on macOS as on Linux.
gha__sweep(){ find "$1" -maxdepth 1 -name 'gh-allowance-stop.*' -mmin +1440 -delete 2>/dev/null; }

# GitHub refused the call for the rate limit: a 403 or 429 with none of the allowance left.
gha__refused(){
  case "$GHA_R_STATUS" in 403|429) [ "$GHA_R_REM" = 0 ] ;; *) return 1 ;; esac
}
# Worth another try: a server error, or a secondary rate limit (a 429, or a 403 naming a Retry-After,
# with allowance left).
gha__transient(){
  case "$GHA_R_STATUS" in
    5[0-9][0-9]) return 0 ;;
    429) ! gha__refused ;;
    403) [ -n "$GHA_R_RETRY" ] && ! gha__refused ;;
    *) return 1 ;;
  esac
}

# Judges the reading gha__read left: under the floor, or refused for the rate limit, the run is
# stopped until GitHub's reset.
gha__judge(){
  local floor said f
  [ -n "$GHA_R_REM" ] || return 0
  gha__floorset "$GHA_R_LIM"; floor="$GHA__FLOOR"
  [ "$GHA_R_REM" -lt "$floor" ] || gha__refused || return 0
  said="the ${GHA_R_RES:-unnamed} allowance has $GHA_R_REM of ${GHA_R_LIM:-5000} left this hour, under the floor of $floor that bulk reads leave for merges and status checks (GH_ALLOWANCE_FLOOR)"
  if [ -n "$GHA_R_RST" ]; then said="$said, and GitHub resets it at $(gha_et "$GHA_R_RST")"; fi
  gha__stop_path; f="$GHA__STOP"
  gha__sweep "${f%/*}"
  printf '%s\t%s\n' "${GHA_R_RST:-0}" "$said" > "$f.${GHA__SELF:-$$}" && mv "$f.${GHA__SELF:-$$}" "$f" \
    || echo "gh-allowance: the stop could not be written to $f, so later calls in this run are not held to the floor." >&2
}

gha_stopped(){
  local f line rst
  GHA_SAID=""; GHA_STOP_RST=0
  gha__stop_path; f="$GHA__STOP"
  [ -f "$f" ] || return 1
  IFS= read -r line < "$f" || [ -n "$line" ] || return 1
  gha__numset "${line%%$'\t'*}" 0; rst="$GHA__N"
  if [ "$rst" -gt 0 ] && [ "$(gha__now)" -ge "$rst" ]; then rm -f "$f"; return 1; fi
  GHA_SAID="${line#*$'\t'}"; GHA_STOP_RST="$rst"
  return 0
}

gha_stop_exit(){   # $1 = what stopped, as a person names it ("the merge gap report")
  local again="run it again after the reset"
  gha_stopped || GHA_SAID="${GHA_SAID:-its GitHub allowance fell under the floor kept for merges}"
  [ -z "${GHA_CHECKPOINT:-}" ] || again="$again, and it picks up from its checkpoint"
  # Let go now: a pid the system hands out again would otherwise hold the lock for a stranger.
  gha_checkpoint_release
  printf '%s %s stopped before reading everything, because %s. What it printed is partial, never a whole answer; %s.\n' \
    "$GHA_MARK" "$1" "$GHA_SAID" "$again" >&2
  exit "$GHA_STOP_EXIT"
}

# The gate every call passes: 0 to go on. A stopped run refuses, saying so and then $1, or, with
# GH_ALLOWANCE_WAIT=1, sleeps until the reset it names, lifts the stop and goes on.
gha__gate(){
  local now wait max
  gha_stopped || return 0
  if [ "${GH_ALLOWANCE_WAIT:-0}" = 1 ]; then
    now="$(gha__now)"; wait=$(( GHA_STOP_RST - now + 5 ))
    max="$(gha__num "${GH_ALLOWANCE_WAIT_MAX:-}" "$GHA_WAIT_MAX_DEFAULT")"
    if [ "$GHA_STOP_RST" -le 0 ]; then
      printf '%s %s. GitHub named no reset to wait for, so this run does not wait. %s\n' "$GHA_MARK" "$GHA_SAID" "$1" >&2
      return 1
    fi
    if [ "$wait" -gt "$max" ]; then
      printf '%s %s, more than %s seconds away (GH_ALLOWANCE_WAIT_MAX), so this run does not wait for it. %s\n' "$GHA_MARK" "$GHA_SAID" "$max" "$1" >&2
      return 1
    fi
    gha__notice "gh-allowance: waiting until $(gha_et "$GHA_STOP_RST") (${wait}s), because $GHA_SAID; the run carries on after GitHub's reset."
    gha__sleep "$wait" || { printf '%s %s. The wait for the reset was cut short. %s\n' "$GHA_MARK" "$GHA_SAID" "$1" >&2; return 1; }
    rm -f "$(gha__stop_file)"
    return 0
  fi
  printf '%s %s. %s\n' "$GHA_MARK" "$GHA_SAID" "$1" >&2
  return 1
}

# Whether `gh ARGS` asks GitHub anything: these words only read or write gh's own settings on this Mac.
gha__asks(){
  case "${1:-}" in ''|auth|config|alias|completion|help|version|--help|--version) return 1 ;; esac
  return 0
}

# Whether `gh ARGS` is a read (see A READ above). A query given from a file (query=@...) cannot be
# read here, so it counts as a write.
gha__is_read(){
  local a m="" fields=0 take="" mutation=0 ep=""
  case "${1:-}" in
    api) shift
      for a in "$@"; do
        case "$take" in
          method) m="$a"; take=""; continue ;;
          field) case "$a" in query=@*|query=*mutation*) mutation=1 ;; esac; take=""; continue ;;
          skip) take=""; continue ;;
        esac
        case "$a" in
          -X|--method) take=method ;;
          -X*) m="${a#-X}" ;;
          --method=*) m="${a#--method=}" ;;
          -f|-F|--field|--raw-field) fields=1; take=field ;;
          -f*|-F*|--field=*|--raw-field=*) fields=1; case "$a" in *query=@*|*query=*mutation*) mutation=1 ;; esac ;;
          --input|--input=*) fields=1; mutation=1; [ "$a" = --input ] && take=skip ;;
          -H|--header|--hostname|-p|--preview|--cache|-q|--jq|-t|--template) take=skip ;;
          -*) ;;
          *) [ -n "$ep" ] || ep="$a" ;;
        esac
      done
      if [ "$ep" = graphql ]; then [ "$mutation" = 0 ]; return; fi
      [ -n "$m" ] || { if [ "$fields" = 1 ]; then m=POST; else m=GET; fi; }
      case "$m" in GET|get) return 0 ;; *) return 1 ;; esac ;;
    search) return 0 ;;
    pr|issue|run|release|repo|workflow|cache|label|project|ruleset)
      case "${2:-}" in list|view|checks|diff|status) return 0 ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
}
# How a person names the call: `gh api <endpoint>`, or gh's first two words.
gha__what(){
  local a skip=0
  if [ "${1:-}" = api ]; then
    shift
    # The endpoint is the first word that is neither an option nor an option's value.
    for a in "$@"; do
      if [ "$skip" = 1 ]; then skip=0; continue; fi
      case "$a" in
        -X|--method|-H|--header|-f|-F|--field|--raw-field|--input|-q|--jq|-t|--template|--hostname|--cache|-p|--preview) skip=1 ;;
        -*) ;;
        *) printf 'gh api %s' "$a"; return ;;
      esac
    done
    printf 'gh api'; return
  fi
  printf 'gh %s %s' "${1:-}" "${2:-}"
}

gha__fail_file(){ gha__stop_path; printf '%s.failed' "$GHA__STOP"; }
# The number of dots in a file of dots, into GHA__DOTS: 0 where there is no such file.
gha__dotsin(){
  local _gd_x=""
  # read stops at the end of the file with 1 and what it read set, so its exit is not the answer.
  if [ -f "$1" ]; then IFS= read -r -d '' _gd_x < "$1" || :; fi
  GHA__DOTS="${#_gd_x}"
}
gha__dotsset(){ gha__stop_path; gha__dotsin "$GHA__STOP.$1"; }   # SUFFIX: the run's file of that suffix
gha__dots(){ gha__dotsset "$1"; printf '%s\n' "$GHA__DOTS"; }
gha_tries(){ gha__dots tries; }
gha_refused(){ gha__dots refused; }
# Sets GHA_N_TRIES and GHA_N_REFUSED to what gha_tries and gha_refused print, with no subshell, for a
# caller that reads them after every call.
gha_read_counts(){
  gha__dotsset tries; GHA_N_TRIES="$GHA__DOTS"
  gha__dotsset refused; GHA_N_REFUSED="$GHA__DOTS"
}
gha_failed(){
  local f line
  gha__stop_path; f="$GHA__STOP.failed"
  [ -f "$f" ] || return 1
  IFS= read -r line < "$f" || [ -n "$line" ] || return 1
  printf '%s\n' "$line"
}

# --- the checkpoint -------------------------------------------------------------------------------
# A test seam: GH_ALLOWANCE_KILL_AT=<n> kills the run outright just after its nth write to a
# checkpoint lands (a lock, a folder, an answer, a value, a removal), as a crash or a caller's bound
# would, so a suite can start the next run from every point a kill can leave. Unset, it does
# nothing. The count is a file beside the run's stop, since a write may be made in a command
# substitution; the kill takes the run's shell and the shell making the write.
gha__wrote(){
  local f n
  case "${GH_ALLOWANCE_KILL_AT:-}" in ''|*[!0-9]*) return 0 ;; esac
  f="$(gha__stop_file).writes"
  printf '.' >> "$f"
  n="$(wc -c < "$f" | tr -d ' ')"
  [ "$n" = "$GH_ALLOWANCE_KILL_AT" ] || return 0
  # Served, the run's shell is the request's process group, never the helper serving it.
  [ -z "${GHA__SERVED:-}" ] || kill -KILL 0
  # bash 3.2 has no BASHPID, so a child sh names this shell, subshell or not, as its parent.
  { kill -KILL "$$" 2>/dev/null; sh -c 'kill -KILL "$PPID"'; }
  return 0
}
gha__hash(){
  if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi | cut -c1-32
}
gha__key(){ printf '%s\037' "$@" | gha__hash; }
# A checkpoint is a folder named for a key's hash holding its started file; GHA_CHECKPOINT comes in
# from the environment, so nothing is written to or removed from a folder that is not one.
gha__ckpt_ok(){
  [ -n "${GHA_CHECKPOINT:-}" ] && [[ "${GHA_CHECKPOINT##*/}" =~ ^[0-9a-f]{32}$ ]] \
    && [ -f "$GHA_CHECKPOINT/started" ] && [ ! -L "$GHA_CHECKPOINT/started" ]
}

# The checkpoint's lock: a hidden file beside its folder holding one line naming the run that has it
# open, made by hard linking a file that already holds the line, so it never exists empty
# (pid-lock.sh). The line is the run's pid and the time that process started, as ps gives it, so a
# pid the system has handed to another process since is told from the run that wrote it; it is the
# pid alone where ps could not say. The run is the shell's own pid, or GHA_CKPT_OWNER, the pid of
# the Python process that runs this as a command.
gha__ckpt_lockfile(){ printf '%s/.%s.lock' "${1%/*}" "${1##*/}"; }
gha__ckpt_owner(){ gha__num "${GHA_CKPT_OWNER:-}" "$$"; }
gha__ckpt_ident(){   # PID
  local s
  s="$(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' \t' '  ')"
  s="${s# }"; s="${s% }"
  printf '%s%s' "$1" "${s:+ $s}"
}
gha__ckpt_me(){ gha__ckpt_ident "$(gha__ckpt_owner)"; }
# 0 when the pid is gone; 1 while it runs, or when the shell could not tell, which keeps the lock.
gha__pid_gone(){
  local alive=0
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  pid_running "$1" || alive=$?
  [ "$alive" = 1 ]
}
# 0 when the run a lock's line names has gone: no process has its pid, or the one that has it now
# started at another time than the line records. 1 while it may still run, which keeps the lock: a
# line recording no start, or a start ps cannot read now, leaves the pid to decide alone.
gha__holder_gone(){   # a lock's line
  local pid="${1%% *}" now
  gha__pid_gone "$pid" && return 0
  [ "$pid" != "$1" ] || return 1
  now="$(gha__ckpt_ident "$pid")"
  [ "$now" != "$pid" ] && [ "$now" != "$1" ]
}
# Takes LOCK for the run IDENT names: 0 taken (or already its), 2 held by a run still going, its pid
# in GHA_CKPT_HOLDER, 1 when it could not be written.
gha__ckpt_take(){   # LOCK IDENT
  local lock="$1" me="$2" mine="$1.${2%% *}" t holder=""
  GHA_CKPT_HOLDER=""
  ( umask 077 && printf '%s\n' "$me" > "$mine" ) 2>/dev/null || { rm -f "$mine" 2>/dev/null; return 1; }
  gha__wrote
  for t in 1 2; do
    if ln "$mine" "$lock" 2>/dev/null; then gha__wrote; rm -f "$mine"; gha__wrote; return 0; fi
    holder="$(cat "$lock" 2>/dev/null)"
    if [ "$holder" = "$me" ]; then rm -f "$mine"; gha__wrote; return 0; fi
    gha__holder_gone "$holder" || break
    gha__ckpt_break "$lock" "$holder" "$mine"
  done
  rm -f "$mine"; gha__wrote
  holder="${holder%% *}"
  GHA_CKPT_HOLDER="${holder:-unknown}"
  return 2
}
# Takes over LOCK from HOLDER, a run that has gone. LOCK.break, linked from MINE as the lock is, lets
# one run at a time re-read the lock and remove it, so a lock another run took meanwhile is never
# removed. A break left by a run killed while it held one is removed once that run has gone too, so
# a kill there never keeps every later run out. Two runs finding the same left break at once could
# both go on, which needs a second kill inside a takeover of the same lock.
gha__ckpt_break(){   # LOCK HOLDER MINE
  local brk="$1.break" b
  if ! ln "$3" "$brk" 2>/dev/null; then
    b="$(cat "$brk" 2>/dev/null)"
    [ -n "$b" ] && gha__holder_gone "$b" || return 0
    [ "$(cat "$brk" 2>/dev/null)" != "$b" ] || { rm -f "$brk"; gha__wrote; }
    ln "$3" "$brk" 2>/dev/null || return 0
  fi
  gha__wrote
  if [ "$(cat "$1" 2>/dev/null)" = "$2" ] && gha__holder_gone "$2"; then rm -f "$1"; gha__wrote; fi
  rm -f "$brk"; gha__wrote
}
# A checkpoint's folder appears and goes away whole, so a run killed at any step leaves either a
# whole checkpoint or a leftover the sweep can name: it is built as .new.<hash>.<pid> beside where
# it goes and renamed into place, and it is removed by renaming it to .del.<hash>.<pid> first.
gha__ckpt_is_hash(){ [[ "$1" =~ ^[0-9a-f]{32}$ ]]; }
gha__ckpt_temp(){ printf '%s/.%s.%s.%s' "${1%/*}" "$2" "${1##*/}" "$$"; }   # DIR new|del
# Removes the checkpoint folder DIR: 0 once it is gone from its name, 1 when it could not be moved.
gha__ckpt_drop(){   # DIR
  local del
  del="$(gha__ckpt_temp "$1" del)"
  rm -rf "$del"; gha__wrote
  mv "$1" "$del" 2>/dev/null || return 1
  gha__wrote
  rm -rf "$del" || return 1
  gha__wrote
}
# Removes every reader's checkpoint left longer than a run could resume it
# (GH_ALLOWANCE_CHECKPOINT_AGE, a day by default), since each holds GitHub's own answers and a
# reader that never runs again would leave it for good, unless its run still lives. The base is a
# caller's setting, so only what gha_checkpoint_open writes is removed: a folder named for a key's
# hash that holds its started file, a lock named for such a folder or the files beside one, and the
# leftover of a run killed while it built or removed one, once that run has gone or the leftover is
# as old as a checkpoint the sweep removes, since its pid may since have been handed to another
# process. Anything else stays.
gha__ckpt_sweep(){   # BASE
  local d f n found mins me
  mins=$(( ( $(gha__num "${GH_ALLOWANCE_CHECKPOINT_AGE:-}" "$GHA_CKPT_AGE_DEFAULT") + 59 ) / 60 ))
  me="$(gha__ckpt_ident "$$")"
  # Each list is read whole into a variable first, which waits for find, and fed from a here
  # document, whose one line when the list is empty is skipped.
  found="$(find "$1" -mindepth 2 -maxdepth 2 -type d -mmin +"$mins" 2>/dev/null)"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    gha__ckpt_is_hash "${d##*/}" && [ -f "$d/started" ] && [ ! -L "$d/started" ] || continue
    # The sweep takes the folder's lock as a run would, so a run opening it meanwhile is never
    # removed from under, then looks at its age again, since that run may have used it since.
    f="$(gha__ckpt_lockfile "$d")"
    [ "$(cat "$f" 2>/dev/null)" != "$me" ] || continue
    gha__ckpt_take "$f" "$me" || continue
    [ -z "$(find "$d" -maxdepth 0 -mmin +"$mins" 2>/dev/null)" ] || gha__ckpt_drop "$d"
    rm -f "$f"; gha__wrote
  done <<FOUND
$found
FOUND
  found="$(find "$1" -mindepth 2 -maxdepth 2 -type d -name '.*' 2>/dev/null)"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [[ "${d##*/}" =~ ^\.(new|del)\.([0-9a-f]{32})\.([0-9]+)$ ]] || continue
    gha__pid_gone "${BASH_REMATCH[3]}" || [ -n "$(find "$d" -maxdepth 0 -mmin +"$mins" 2>/dev/null)" ] || continue
    rm -rf "$d"; gha__wrote
  done <<FOUND
$found
FOUND
  found="$(find "$1" -mindepth 2 -maxdepth 2 -type f -name '.*.lock*' -mmin +"$mins" 2>/dev/null)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    # .<hash>.lock, the lock; .<hash>.lock.<pid>, the file it is linked from; .<hash>.lock.break, a
    # takeover's, which lasts a moment unless its run was killed.
    n="${f##*/}"; n="${n#.}"
    case "$n" in
      *.lock) gha__ckpt_is_hash "${n%.lock}" || continue
              [ ! -d "${f%/*}/${n%.lock}" ] || continue
              [ "$(cat "$f" 2>/dev/null)" != "$me" ] || continue
              gha__ckpt_take "$f" "$me" || continue ;;
      *.lock.break) gha__ckpt_is_hash "${n%.lock.break}" || continue ;;
      *.lock.*) gha__ckpt_is_hash "${n%.lock.*}" && [[ "${n##*.lock.}" =~ ^[0-9]+$ ]] || continue ;;
      *) continue ;;
    esac
    rm -f "$f"; gha__wrote
  done <<FOUND
$found
FOUND
}

# Lets go of the lock, keeping the folder, so a later run resumes it: for a run that stops.
gha_checkpoint_release(){
  local f
  [ -n "${GHA_CHECKPOINT:-}" ] || return 0
  f="$(gha__ckpt_lockfile "$GHA_CHECKPOINT")"
  [ "$(cat "$f" 2>/dev/null)" != "$(gha__ckpt_me)" ] || { rm -f "$f"; gha__wrote; }
  return 0
}

gha_checkpoint_open(){   # NAME KEY
  local base="${GH_ALLOWANCE_CHECKPOINT_DIR:-$HOME/.claude/state/gh-checkpoints}" name dir now started age f lock new rc=0
  GHA_CKPT_RESUMED=""; GHA_CKPT_KEPT=0; GHA_CKPT_HOLDER=""; unset GHA_CHECKPOINT
  name="$(printf '%s' "${1:-reader}" | tr -c 'A-Za-z0-9_-' '_')"
  dir="${base%/}/$name/$(printf '%s' "${2:-}" | gha__hash)"
  now="$(gha__now)"; age="$(gha__num "${GH_ALLOWANCE_CHECKPOINT_AGE:-}" "$GHA_CKPT_AGE_DEFAULT")"
  if ! ( umask 077 && mkdir -p "${base%/}/$name" ); then
    echo "gh-allowance: the checkpoint folder ${base%/}/$name could not be made, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
    return 1
  fi
  gha__wrote
  if ! declare -F pid_running >/dev/null; then
    echo "gh-allowance: pid-lock.sh did not load beside gh-allowance.sh, so two runs of one checkpoint could not be kept apart, and this run keeps no checkpoint: a stopped run would start again from the beginning." >&2
    return 1
  fi
  gha__ckpt_sweep "${base%/}"
  # Two runs of one checkpoint at once would ask for and keep the same answers, and the first one's
  # close would remove the folder under the second, so a second is refused while the first lives.
  lock="$(gha__ckpt_lockfile "$dir")"
  gha__ckpt_take "$lock" "$(gha__ckpt_me)" || rc=$?
  if [ "$rc" = 2 ]; then
    echo "gh-allowance: another run (pid $GHA_CKPT_HOLDER) has the checkpoint $dir open, the same reader with the same arguments, so this run stops before asking GitHub anything: it would ask for and keep the same answers. Run it again once that run has ended; if no such run is going, remove $lock." >&2
    return 2
  fi
  if [ "$rc" != 0 ]; then
    echo "gh-allowance: the checkpoint's lock $lock could not be written, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
    return 1
  fi
  if [ -e "$dir" ] && { [ ! -d "$dir" ] || [ ! -f "$dir/started" ] || [ -L "$dir/started" ]; }; then
    echo "gh-allowance: $dir holds no checkpoint's started file, so it was not written by one and is left as it is; this run keeps no checkpoint, and a stopped run would start again from the beginning." >&2
    rm -f "$lock"; gha__wrote
    return 1
  fi
  if [ -d "$dir" ]; then
    started="$(gha__num "$(cat "$dir/started" 2>/dev/null)" 0)"
    if [ "$started" -gt 0 ] && [ $(( now - started )) -le "$age" ] && ( umask 077 && mkdir -p "$dir/kept" ); then
      gha__wrote
      # The answers of the runs before are read back from kept/. Each next page link moves before
      # its body, so a body is never found in kept/ without the link it pages on with.
      for f in "$dir"/n.*; do [ -e "$f" ] && mv -f "$f" "$dir/kept/" && gha__wrote; done
      for f in "$dir"/a.*; do [ -e "$f" ] && mv -f "$f" "$dir/kept/" && gha__wrote; done
      # The read backs counted are this run's own, so a reader's count of calls stays right.
      rm -f "$dir/replays"; gha__wrote
      GHA_CKPT_RESUMED="$started"
      for f in "$dir"/kept/a.*; do [ -e "$f" ] && [ -e "$dir/kept/n.${f##*/a.}" ] && GHA_CKPT_KEPT=$(( GHA_CKPT_KEPT + 1 )); done
    elif ! gha__ckpt_drop "$dir"; then
      echo "gh-allowance: the checkpoint $dir is past resuming and could not be removed, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
      rm -f "$lock"; gha__wrote
      return 1
    fi
  fi
  if [ ! -e "$dir" ]; then
    # Built whole under a name of its own, then renamed into place, so under its real name a
    # folder always holds its started file. mv puts a folder INSIDE one already there, which the
    # lock leaves only something else to have made; that is undone and refused.
    new="$(gha__ckpt_temp "$dir" new)"
    rm -rf "$new"; gha__wrote
    if ! { ( umask 077 && mkdir "$new" ) 2>/dev/null && gha__wrote \
           && ( umask 077 && printf '%s\n' "$now" > "$new/started" ) 2>/dev/null && gha__wrote; } \
      || ! mv "$new" "$dir" 2>/dev/null || ! gha__wrote || [ -e "$dir/${new##*/}" ] || [ -e "$new" ]; then
      [ ! -d "$dir/${new##*/}" ] || mv "$dir/${new##*/}" "$new" 2>/dev/null
      rm -rf "$new"
      echo "gh-allowance: the checkpoint $dir could not be made, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
      rm -f "$lock"; gha__wrote
      return 1
    fi
  fi
  GHA_CHECKPOINT="$dir"; export GHA_CHECKPOINT
}

gha_checkpoint_value(){   # NAME DEFAULT
  local f
  gha__ckpt_ok || { printf '%s' "${2:-}"; return 0; }
  f="$GHA_CHECKPOINT/v.$(printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '_')"
  if [ -f "$f" ]; then cat "$f"; return 0; fi
  { ( umask 077 && printf '%s' "${2:-}" > "$f.${GHA__SELF:-$$}" ) 2>/dev/null && gha__wrote && mv "$f.${GHA__SELF:-$$}" "$f" 2>/dev/null && gha__wrote; } \
    || echo "gh-allowance: the value $1 could not be kept in the checkpoint at $GHA_CHECKPOINT, so a resumed run would not share it." >&2
  printf '%s' "${2:-}"
}

gha_checkpoint_close(){
  if gha__ckpt_ok && ! gha__ckpt_drop "$GHA_CHECKPOINT"; then
    echo "gh-allowance: the checkpoint $GHA_CHECKPOINT could not be removed; it holds GitHub's answers until the next open of any checkpoint sweeps it, once the folder has gone unchanged longer than GH_ALLOWANCE_CHECKPOINT_AGE seconds ($(gha__num "${GH_ALLOWANCE_CHECKPOINT_AGE:-}" "$GHA_CKPT_AGE_DEFAULT") now)." >&2
  fi
  gha_checkpoint_release
  unset GHA_CHECKPOINT
  return 0
}

gha_replays(){ gha_read_replays; printf '%s\n' "$GHA_N_REPLAYS"; }
# Sets GHA_N_REPLAYS to what gha_replays prints, with no subshell, for a caller that reads it after
# every call.
gha_read_replays(){
  GHA_N_REPLAYS=0
  gha__ckpt_ok || return 0
  gha__dotsin "$GHA_CHECKPOINT/replays"; GHA_N_REPLAYS="$GHA__DOTS"
}

# Reads back a kept answer for KEY: prints it, sets GHA_R_NEXT, 0. 1 when there is none whole.
gha__replay(){
  local d="$GHA_CHECKPOINT/kept" body
  [ -f "$d/a.$1" ] && [ -f "$d/n.$1" ] || return 1
  body="$(cat "$d/a.$1"; printf '\036')" || return 1
  GHA_R_RES=""; GHA_R_REM=""; GHA_R_LIM=""; GHA_R_RST=""; GHA_R_STATUS=""; GHA_R_RETRY=""
  GHA_R_NEXT="$(cat "$d/n.$1")"
  printf '.' >> "$GHA_CHECKPOINT/replays"; gha__wrote
  printf '%s' "${body%$'\036'}"
}
# Keeps BODY and the next page link for KEY: each written whole, then renamed, the link first.
gha__keep(){
  local d="$GHA_CHECKPOINT" t="$GHA_CHECKPOINT/.tmp.${GHA__SELF:-$$}.$1"
  if ( umask 077 && printf '%s' "$GHA_R_NEXT" > "$t.n" ) 2>/dev/null && gha__wrote \
    && ( umask 077 && printf '%s' "$2" > "$t.a" ) 2>/dev/null && gha__wrote \
    && mv -f "$t.n" "$d/n.$1" && gha__wrote && mv -f "$t.a" "$d/a.$1" && gha__wrote; then
    return 0
  fi
  rm -f "$t.n" "$t.a"
  gha__notice "gh-allowance: an answer could not be kept in the checkpoint at $d, so a stopped run would ask for it again."
}

# --- one call -------------------------------------------------------------------------------------
# Says GitHub refused the call for the rate limit, and counts it: a call made, though it returns 75
# as a call the stop held does.
gha__say_refused(){   # gh's arguments
  gha__stop_path; printf '.' >> "$GHA__STOP.refused" 2>/dev/null
  gha_stopped || GHA_SAID="GitHub refused the call for the rate limit"
  printf '%s %s. GitHub refused %s for the rate limit.\n' "$GHA_MARK" "$GHA_SAID" "$(gha__what "$@")" >&2
}
gha__one(){
  local vals rc unread all rest body key="" read=0 tries=0 refusals=0 max delay base waits="" said f
  # $1 = the refusal's closing words, then gh's arguments.
  local closing="$1"; shift
  # Set before the gate can refuse, so a caller under set -u reading the next page finds it empty.
  GHA_R_NEXT=""
  gha__is_read "$@" && read=1
  gha__stop_path; f="$GHA__STOP.failed"; [ ! -e "$f" ] || rm -f "$f"
  if [ "$read" = 1 ] && [ "${1:-}" = api ] && gha__ckpt_ok; then
    key="$(gha__key "$@")"
    gha__replay "$key" && return 0
  fi
  gha__numset "${GH_ALLOWANCE_RETRIES:-}" "$GHA_RETRIES_DEFAULT"; max="$GHA__N"
  gha__numset "${GH_ALLOWANCE_BACKOFF:-}" "$GHA_BACKOFF_DEFAULT"; base="$GHA__N"
  while :; do
    gha__gate "$closing" || return "$GHA_STOP_EXIT"
    if [ "$read" = 0 ]; then
      # gh's output goes straight to the caller's and its log down a pipe to the reader, so no file
      # ever holds the answers' bodies, whatever ends the call. errexit is put off inside, so a
      # failing gh still has its exit read. The exit follows the reading after a mark of its own,
      # so a reader that printed nothing (awk failing) leaves no reading, never the exit read as one.
      { vals="$(set +e; { GH_DEBUG=api "${GH_ALLOWANCE_GH:-gh}" "$@" 2>&1 >&3 3>&-; } | gha__parse 3>&-
                printf '\036%s' "${PIPESTATUS[0]}")"; } 3>&1
      gha__set "${vals%$'\036'*}"
      gha__numset "${vals##*$'\036'}" 1; rc="$GHA__N"
      gha__judge
      body=""
      if [ "$rc" -ne 0 ] && gha__refused; then gha__say_refused "$@"; return "$GHA_STOP_EXIT"; fi
    else
      # A read's answer is held in memory until it is known good, so a try that failed never
      # reaches the caller: its body, then the reading after a \035 mark, then the exit after \036.
      # gh's stdout is written before it exits, and the reading only once its log has ended, so
      # the order holds.
      all="$(set +e; { { GH_DEBUG=api "${GH_ALLOWANCE_GH:-gh}" "$@" 2>&1 >&3 3>&-; } | gha__parse 3>&-
               printf '\036%s' "${PIPESTATUS[0]}"; } 3>&1)"
      gha__numset "${all##*$'\036'}" 1; rc="$GHA__N"; rest="${all%$'\036'*}"
      case "$rest" in
        *$'\035'*) body="${rest%$'\035'*}"; gha__set "$rest" ;;
        *) body="$rest"; gha__set "" ;;
      esac
      gha__judge
      if [ "$rc" -ne 0 ] && gha__refused; then
        refusals=$(( refusals + 1 ))
        if [ "${GH_ALLOWANCE_WAIT:-0}" = 1 ] && [ "$refusals" -le "$max" ]; then
          gha__stop_path; printf '.' >> "$GHA__STOP.tries" 2>/dev/null
          continue
        fi
        gha__say_refused "$@"
        return "$GHA_STOP_EXIT"
      fi
      if [ "$rc" -ne 0 ] && gha__transient && [ "$tries" -lt "$max" ]; then
        tries=$(( tries + 1 ))
        # Every wait, backoff or Retry-After, is at most GHA_RETRY_AFTER_MAX; the shift is held short
        # of where it would overflow for a large GH_ALLOWANCE_RETRIES.
        if [ "$tries" -le 15 ]; then delay=$(( base * (1 << (2 * (tries - 1))) )); else delay="$GHA_RETRY_AFTER_MAX"; fi
        [ -z "$GHA_R_RETRY" ] || delay="$GHA_R_RETRY"
        [ "$delay" -le "$GHA_RETRY_AFTER_MAX" ] || delay="$GHA_RETRY_AFTER_MAX"
        waits="$waits${waits:+ }$delay"
        gha__stop_path; printf '.' >> "$GHA__STOP.tries" 2>/dev/null
        gha__notice "gh-allowance: GitHub answered HTTP $GHA_R_STATUS to \`$(gha__what "$@")\`; trying again in ${delay}s (try $(( tries + 1 )) of $(( max + 1 )))."
        gha__sleep "$delay"
        continue
      fi
      if [ "$rc" -ne 0 ] && gha__transient && [ "$tries" -gt 0 ]; then
        # "2, 8 and 32": every wait but the last joined by commas, the last by and.
        case "$waits" in *' '*) waits="${waits% *} and ${waits##* }"; waits="${waits// /, }"; waits="${waits//, and, / and }" ;; esac
        said="GitHub answered HTTP $GHA_R_STATUS to \`$(gha__what "$@")\` on each of $(( tries + 1 )) tries, waiting $waits seconds between them, so the call failed"
        case "$GHA_R_STATUS" in
          5*) gha__notice "gh-allowance: $said. A server error is not the allowance running out, so it was not waited on as one." ;;
          *) gha__notice "gh-allowance: $said. A secondary rate limit is not the hourly allowance running out, so it was not waited on as one." ;;
        esac
        printf 'HTTP %s on each of %s tries\n' "$GHA_R_STATUS" "$(( tries + 1 ))" > "$(gha__fail_file)" 2>/dev/null
      fi
      [ "$rc" -ne 0 ] || [ -z "$key" ] || gha__keep "$key" "$body"
      printf '%s' "$body"
    fi
    break
  done
  # gh asked GitHub, it worked, and no allowance header was read, whatever its log looked like: the
  # floor is not being kept. Said once a run, so it is never silent (L551).
  if [ "$rc" -eq 0 ] && [ -z "$GHA_R_REM" ] && gha__asks "$@"; then
    gha__stop_path; unread="$GHA__STOP.unread"
    [ -e "$unread" ] || { gha__sweep "${unread%/*}"; : > "$unread" 2>/dev/null
      echo "gh-allowance: no allowance header was read from gh's log of \`gh ${1:-} ${2:-}\` (GH_DEBUG=api), so that call was not held to the allowance floor. An answer from gh's cache carries none; otherwise gh's log has changed shape and nothing in this run is held (test-gh-allowance.sh holds the shape this reads). Said once a run." >&2; }
  fi
  return "$rc"
}

# `gh api --paginate`, one page a call: the page's own Link header names the next. Only a GET whose
# query is in the endpoint is paged; fields would be sent again on every page, so a call carrying
# them is refused (64) rather than paged wrong.
gha__paginate(){
  local args=() a ep_i=-1 slurp=0 jq=0 take=0 pages="" page last rc closing="This call was not made."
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
      page="$(gha__one "$closing" api "${args[@]}"; printf '\n%s\t%s' "$?" "$GHA_R_NEXT")"
      last="${page##*$'\n'}"; page="${page%$'\n'*}"
      rc="$(gha__num "${last%%$'\t'*}" 1)"; GHA_R_NEXT="${last#*$'\t'}"
      pages="$pages$page"$'\n'
    else
      gha__one "$closing" api "${args[@]}"; rc=$?
    fi
    [ "$rc" -eq 0 ] || return "$rc"
    [ -n "$GHA_R_NEXT" ] || break
    args[$ep_i]="$GHA_R_NEXT"
    closing="The listing stopped before its next page, so what was printed is partial."
  done
  if [ "$slurp" = 1 ]; then printf '%s' "$pages" | jq -s .; rc=$?; return "$rc"; fi
  return 0
}

gha_gh(){
  local a
  # Words that only touch gh's own settings spend none of the allowance, so no stop holds them.
  gha__asks "$@" || { "${GH_ALLOWANCE_GH:-gh}" "$@"; return; }
  if [ "${1:-}" = api ]; then
    for a in "$@"; do [ "$a" != --paginate ] || { gha__paginate "$@"; return; }; done
  fi
  gha__one "This call was not made." "$@"
}

# RUN AS A COMMAND, for the Python twin and claude-sync, which do not source this file:
#   call ARGS...                   gha_gh ARGS...; exits with its exit
#   floor [LIMIT]                  the floor for a bucket of LIMIT (5000)
#   stop-exit WHAT                 gha_stop_exit WHAT
#   said                           prints why the run is stopped and exits 0, or prints nothing and exits 1
#   failed                         gha_failed
#   checkpoint-open NAME KEY       gha_checkpoint_open; prints GHA_CHECKPOINT, GHA_CKPT_RESUMED and
#                                  GHA_CKPT_KEPT, a tab between, for the caller to export the first;
#                                  exits 2 when another run holds it. The lock's owner is
#                                  GHA_CKPT_OWNER, the caller's pid, since this process ends at once.
#   checkpoint-value NAME DEFAULT  gha_checkpoint_value, in the checkpoint GHA_CHECKPOINT names
#   checkpoint-close               gha_checkpoint_close, of the one GHA_CHECKPOINT names
#   replays                        gha_replays
#   serve FD DIR                   answers the Python twin's requests for the life of its process,
#                                  each one as the commands above would (gha__serve, below)
# Returns where the command would exit; stop-exit's exit is kept in a subshell of its own.
gha__command(){
  case "${1:-}" in
    call) shift; gha_gh "$@" ;;
    floor) gha_floor "${2:-5000}"; echo ;;
    stop-exit) ( gha_stop_exit "${2:-the reader}" ) ;;
    said) gha_stopped || return 1; printf '%s\n' "$GHA_SAID" ;;
    failed) gha_failed ;;
    checkpoint-open) gha_checkpoint_open "${2:-}" "${3:-}" || return $?; printf '%s\t%s\t%s\n' "$GHA_CHECKPOINT" "$GHA_CKPT_RESUMED" "$GHA_CKPT_KEPT" ;;
    checkpoint-value) gha_checkpoint_value "${2:-}" "${3:-}"; echo ;;
    checkpoint-close) gha_checkpoint_close ;;
    replays) gha_replays ;;
    *) echo "usage: gh-allowance.sh call ARGS... | floor [LIMIT] | stop-exit WHAT | said | failed | checkpoint-open NAME KEY | checkpoint-value NAME DEFAULT | checkpoint-close | replays | serve FD DIR" >&2; return 64 ;;
  esac
}

# --- serving the Python twin ----------------------------------------------------------------------
# Starting bash and reading this file costs more than most of a call, so gh_allowance.py starts one
# helper per Python process and sends every call to it. The rules run here exactly as in a command:
# each request runs in a subshell of the helper, which starts from the helper's state as this file
# left it, takes the caller's environment and folder, and runs gha__command.
#
# A request comes on descriptor FD as fields each ended by a NUL:
#   call ID STDIN CWD N NAME... N NAME=VALUE... N WORD...
#     STDIN is inherit (the helper's own, which is the Python process's), null, or fifo
#     (DIR/ID.in); CWD the folder to run in. The names are unset and the pairs exported, which
#     turns the helper's environment into the caller's. Its output and errors go down the fifos
#     DIR/ID.out and DIR/ID.err, which the caller has opened, so no answer is ever put in a file;
#     what gha__command returned is written to DIR/ID.rc.
#   reap PID   waits for that call to end.
# The answers are lines on standard output: "ID pid PID" once the call is started, "ID go" once it
# has opened its pipes, "ID cwd" when it could not go into CWD, and "pPID reaped N" with wait's
# status. A call killed by a signal leaves no ID.rc, and wait's status says which signal.
#
# Job control puts each call in a process group of its own, so the twin's timeout ends gh with it,
# and a GH_ALLOWANCE_KILL_AT kill ends that call and never the helper. When the Python process ends
# its requests end, and any call still going is killed, since nobody will read its answer.
gha__serve_field(){ IFS= read -r -d '' -u 3 "$1"; }
gha__serve_list(){   # NAME: a count, then that many fields, into the array NAME
  local n i=0 v
  gha__serve_field n || return 1
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  eval "$1=()"
  while [ "$i" -lt "$n" ]; do
    gha__serve_field v || return 1
    eval "$1[$i]=\$v"
    i=$(( i + 1 ))
  done
}
gha__serve_one(){
  exec 3<&-
  case "$GHA__IN" in
    null) exec </dev/null ;;
    fifo) exec <"$GHA__DIR/$GHA__ID.in" ;;
  esac
  exec >"$GHA__DIR/$GHA__ID.out" 2>"$GHA__DIR/$GHA__ID.err"
  for GHA__V in "${GHA__UNSET[@]}"; do unset -v "$GHA__V" 2>/dev/null; done
  # IFS from the environment is never the shell's, as in a bash just started.
  for GHA__V in "${GHA__SET[@]}"; do
    case "$GHA__V" in IFS=*) ;; *) export "$GHA__V" 2>/dev/null ;; esac
  done
  if [ -n "$GHA__CWD" ] && ! cd -- "$GHA__CWD" 2>/dev/null; then
    printf '%s cwd\n' "$GHA__ID" >&4
    return 0
  fi
  # A temporary file's name carries GHA__SELF in place of $$, which every call served here shares
  # while several may run at once.
  GHA__SELF="$$.$GHA__ID"; GHA__SERVED=1
  printf '%s go\n' "$GHA__ID" >&4
  # Let go of the answers' pipe, so it ends with the helper, whatever a call still holds.
  exec 4>&-
  gha__command "${GHA__ARGS[@]}"
  printf '%s\n' "$?" > "$GHA__DIR/$GHA__ID.rc"
}
gha__serve(){   # FD DIR
  local fd="${1:-}" kind p
  case "$fd" in [0-9]|[1-9][0-9]) ;; *) echo "gh-allowance: serve takes the descriptor its requests come on, not '$fd'." >&2; return 64 ;; esac
  [ -d "${2:-}" ] || { echo "gh-allowance: serve takes the folder its calls' pipes are made in, and '${2:-}' is not one." >&2; return 64; }
  GHA__DIR="$2"
  eval "exec 9<&$fd" || return 64
  [ "$fd" = 9 ] || eval "exec $fd<&-"
  exec 3<&9 9<&- 4>&1 1>/dev/null
  set -m
  while gha__serve_field kind; do
    case "$kind" in
      call)
        gha__serve_field GHA__ID && gha__serve_field GHA__IN && gha__serve_field GHA__CWD \
          && gha__serve_list GHA__UNSET && gha__serve_list GHA__SET && gha__serve_list GHA__ARGS \
          || { echo "gh-allowance: serve was sent a call it could not read whole, so it stops." >&2; break; }
        gha__serve_one &
        printf '%s pid %s\n' "$GHA__ID" "$!" >&4 ;;
      reap)
        gha__serve_field p || break
        case "$p" in ''|*[!0-9]*) echo "gh-allowance: serve was asked to reap '$p', which is not a process id, so it stops." >&2; break ;; esac
        wait "$p"
        printf 'p%s reaped %s\n' "$p" "$?" >&4 ;;
      *) echo "gh-allowance: serve was sent '$kind', which is not a request, so it stops." >&2; break ;;
    esac
  done
  for p in $(jobs -p); do kill -KILL -- "-$p" 2>/dev/null; done
  wait
  rm -f -- "$GHA__DIR"/*.out "$GHA__DIR"/*.err "$GHA__DIR"/*.in "$GHA__DIR"/*.rc "$GHA__DIR/helper.log"
  rmdir -- "$GHA__DIR" 2>/dev/null
  return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  if [ "${1:-}" = serve ]; then gha__serve "${2:-}" "${3:-}"; exit $?; fi
  gha__command "$@"; exit $?
fi
