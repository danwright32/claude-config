#!/usr/bin/env bash
#
# shared-turn.sh: the turn to merge that both Macs share, kept on GitHub (claude-config#5018, phase 4).
# Sourced by lib/merge-shared-turn.sh (the merge helper's part) and by claude-sync (its own pull
# request). Defines functions and their state and runs nothing. No function reads a clock: the time
# is passed in, so each caller's injected clock decides (L524).
#
# WHY. lib/merge-turn.sh orders the helpers of ONE Mac. Over the 60 pull requests merged from
# 2026-12-19 to 2026-12-22, 127 test runs were spent, 67 more than one each, and merges made on the
# other Mac alone put a pull request behind main under its test in 16 of the 67 (24%), up to 25 (37%)
# counting runs both Macs moved. The work MacBook merged 32 of the 60, 3 of them sync pull requests.
#
# WHAT IT IS. A lease: one ref on the repository, refs/merge-turn/lease, naming a commit whose
# message says who holds the turn (holder, key, host, ttl). Every change to it is a push conditioned
# on what the pusher last read (git's --force-with-lease with an explicit value, which the receiving
# side checks under its ref lock): taking a free turn creates the ref only if it does not exist,
# renewing and taking over a lapsed one replace it only if it still names the commit read, and giving
# it back deletes it only if it still names the holder's own commit. So two takers racing can never
# both hold it: the second push finds the ref moved and is refused. A push refused for any reason is
# judged by reading the ref again, never by git's words: moved away from what was expected is lost,
# still where it was is a failure to write.
#
# WHEN ITS HOLDER STOPS. A holder renews its lease by replacing the commit while it works. Whether a
# lease has lapsed is judged by each reader on its OWN clock, never by a time the holder wrote: a
# reader keeps, in its Mac's state, when it first saw the lease's commit, and a lease it has seen
# unchanged for the lease's ttl has lapsed. So a Mac that sleeps or dies holding the turn loses it
# after a bounded time, and a clock that differs between the two Macs changes nothing. A holder that
# renews for longer than the caller's hold bound (judged the same way, from when this Mac first saw
# its key) is passed over too, as lib/merge-turn.sh passes over a stuck holder.
#
# READ THROUGH GIT, NEVER THE API. ls-remote, fetch and push are git requests, so the lease spends
# none of the account's hourly REST or GraphQL allowance (lib/gh-allowance.sh) that merges share.
# Every git call is bounded (SHARED_TURN_GIT_SECONDS, 30: a setting) and never prompts, and at the
# bound its whole process group is stopped, so a transport helper it started cannot hold the
# caller's output open (L235, L321).
#
#   st_open <owner/name> <url> <state folder>   ST_ERR and 1 when the scratch repository cannot be made
#   st_close                         removes the scratch repository
#   st_read <now> [<hold bound>]     ST_SHA (empty: free), ST_HOLDER, ST_KEY, ST_HOST, ST_TTL,
#                                    ST_SEEN_AT, ST_KEY_AT, ST_LAPSE_AT, ST_EXPIRED, ST_OVER, ST_MINE;
#                                    2 with ST_ERR when it cannot be read
#   st_take <now> <holder> <ttl> [<hold bound>]   0 holding it, 1 another holds it (or won the race),
#                                    2 with ST_ERR when it could not be read or written
#   st_renew <now>                   0 renewed, 1 no longer this run's, 2 with ST_ERR not written
#   st_leave                         0 given back, 1 another's by now (left alone), 2 not written
#   st_save <file> / st_load <file>  this holder's lease kept between runs (claude-sync's ticks)
#   st_et <epoch>                    the time in US Eastern, as Dan reads times

ST_REF="refs/merge-turn/lease"
ST_TTL_DEFAULT=600; ST_TTL_MIN=60; ST_TTL_MAX=3600
case "${SHARED_TURN_GIT_SECONDS:-}" in ''|*[!0-9]*|0) ST_GIT_SECONDS=30 ;; *) ST_GIT_SECONDS="$SHARED_TURN_GIT_SECONDS" ;; esac
ST_SLUG=""; ST_URL=""; ST_DIR=""; ST_WORK=""; ST_TOKEN="${ST_TOKEN:-}"; ST_ERR=""; ST_OUT=""
ST_SHA=""; ST_HOLDER=""; ST_KEY=""; ST_HOST=""; ST_TTL=0; ST_SEEN_AT=0; ST_KEY_AT=0; ST_LAPSE_AT=0
ST_EXPIRED=""; ST_OVER=""; ST_MINE=""; ST_TIP=""
ST_MY_SHA=""; ST_MY_TRY=""; ST_MY_KEY=""; ST_MY_HOLDER=""; ST_MY_TTL=0; ST_MY_SINCE=0; ST_RENEWED=0; ST_N=0
ST__READ_SHA=""

st_et(){ TZ=America/New_York date -r "$1" '+%-I:%M %p ET' 2>/dev/null || TZ=America/New_York date -d "@$1" '+%-I:%M %p ET' 2>/dev/null || printf 'epoch second %s' "$1"; }
st__num(){ case "$1" in ''|*[!0-9]*) return 1 ;; esac; }

# git, bounded and never prompting, in the scratch repository, as ST_TOKEN's account when one is set
# (gh's credential helper reads GH_TOKEN). 124 when the bound stopped it.
st__git(){
  local env_args=(GIT_TERMINAL_PROMPT=0)
  [ -z "$ST_TOKEN" ] || env_args+=("GH_TOKEN=$ST_TOKEN")
  env "${env_args[@]}" perl -e '
    my $t = shift @ARGV; my $pid = fork(); exit 127 unless defined $pid;
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV or exit 127; }
    my $timed = 0;
    $SIG{ALRM} = sub { $timed = 1; kill "TERM", -$pid; select(undef, undef, undef, 0.5); kill "KILL", -$pid; };
    alarm $t; waitpid($pid, 0); my $st = $?; alarm 0;
    exit 124 if $timed;
    exit($st & 127 ? 128 + ($st & 127) : $st >> 8);' "$ST_GIT_SECONDS" git -C "$ST_WORK" "$@"
}
st__said(){   # $1 = what was asked, $2 = git's exit, $3 = git's output
  if [ "$2" -eq 124 ]; then ST_ERR="git did not answer within ${ST_GIT_SECONDS}s (SHARED_TURN_GIT_SECONDS) when asked $1"
  else ST_ERR="git exited $2 when asked $1: $(printf '%s' "$3" | tr '\n' ' ' | cut -c1-300)"; fi
}

st_open(){
  ST_SLUG="$1"; ST_URL="$2"; ST_DIR="$3"; ST_ERR=""
  mkdir -p "$ST_DIR" 2>/dev/null || { ST_ERR="its record folder $ST_DIR could not be made"; return 1; }
  [ -n "$ST_WORK" ] && [ -d "$ST_WORK" ] && return 0
  ST_WORK="$(mktemp -d "${TMPDIR:-/tmp}/shared-turn.XXXXXX" 2>/dev/null)" || { ST_ERR="no scratch folder could be made"; ST_WORK=""; return 1; }
  git init -q --bare "$ST_WORK" >/dev/null 2>&1 || { ST_ERR="git could not make a scratch repository in $ST_WORK"; return 1; }
}
st_close(){ [ -z "$ST_WORK" ] || rm -rf "$ST_WORK"; ST_WORK=""; }

# The ref's commit as the remote has it now, in ST_TIP (empty when there is none). 2 when unread.
st__tip(){
  local out rc=0 s l
  out="$(st__git ls-remote "$ST_URL" "$ST_REF" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then st__said "where $ST_REF stands in $ST_SLUG" "$rc" "$out"; return 2; fi
  ST_TIP=""
  while IFS=$'\t' read -r s l; do [ "$l" = "$ST_REF" ] && ST_TIP="$s"; done <<< "$out"
  return 0
}

# This Mac's record of when it first saw a lease's commit and its key, shared by every reader on the
# Mac (one helper run's look, the next run's, the sync's tick), so a reader that starts late still
# knows how long the lease has stood still. Written whole through a rename.
st__observe(){   # $1 = now
  local a b c s_sha="" s_t="" k_key="" k_t="" f="$ST_DIR/seen"
  while read -r a b c; do
    case "$a" in sha) s_sha="$b"; s_t="$c" ;; key) k_key="$b"; k_t="$c" ;; esac
  done 2>/dev/null < "$f"
  if [ "$s_sha" = "$ST_SHA" ] && st__num "$s_t" && [ "$s_t" -le "$1" ]; then ST_SEEN_AT="$s_t"; else ST_SEEN_AT="$1"; fi
  if [ -n "$ST_KEY" ] && [ "$k_key" = "$ST_KEY" ] && st__num "$k_t" && [ "$k_t" -le "$1" ]; then ST_KEY_AT="$k_t"; else ST_KEY_AT="$1"; fi
  [ "$s_sha" = "$ST_SHA" ] && [ "$s_t" = "$ST_SEEN_AT" ] && [ "$k_key" = "${ST_KEY:--}" ] && [ "$k_t" = "$ST_KEY_AT" ] && return 0
  printf 'sha %s %s\nkey %s %s\n' "$ST_SHA" "$ST_SEEN_AT" "${ST_KEY:--}" "$ST_KEY_AT" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" 2>/dev/null
  return 0
}

st__free(){ ST_SHA=""; ST_HOLDER=""; ST_KEY=""; ST_HOST=""; ST_TTL=0; ST__READ_SHA=""; }
st_read(){   # $1 = now, $2 = hold bound (0 or none: no bound)
  local now="$1" bound="${2:-0}" out rc=0 got l
  ST_ERR=""; ST_EXPIRED=""; ST_OVER=""; ST_MINE=""
  st__tip || return 2
  ST_SHA="$ST_TIP"
  [ -n "$ST_SHA" ] || { st__free; return 0; }
  if [ "$ST_SHA" != "$ST__READ_SHA" ]; then
    out="$(st__git fetch -q --no-tags --no-write-fetch-head "$ST_URL" "+$ST_REF:refs/seen/lease" 2>&1)" || rc=$?
    if [ "$rc" -ne 0 ]; then
      st__tip || return 2
      [ -n "$ST_TIP" ] || { st__free; return 0; }
      st__said "for the lease $ST_SHA in $ST_SLUG" "$rc" "$out"; return 2
    fi
    got="$(git -C "$ST_WORK" rev-parse -q --verify refs/seen/lease 2>/dev/null)"
    [ -n "$got" ] || { ST_ERR="git fetched the lease in $ST_SLUG but left no commit to read"; return 2; }
    ST_SHA="$got"; ST_HOLDER=""; ST_KEY=""; ST_HOST=""; ST_TTL=""
    while IFS= read -r l; do
      case "$l" in
        "holder "*) ST_HOLDER="${l#holder }" ;; "key "*) ST_KEY="${l#key }" ;;
        "host "*) ST_HOST="${l#host }" ;; "ttl "*) ST_TTL="${l#ttl }" ;;
      esac
    done < <(git -C "$ST_WORK" cat-file commit "$ST_SHA" 2>/dev/null)
    st__num "$ST_TTL" || ST_TTL="$ST_TTL_DEFAULT"
    [ "$ST_TTL" -ge "$ST_TTL_MIN" ] || ST_TTL="$ST_TTL_MIN"
    [ "$ST_TTL" -le "$ST_TTL_MAX" ] || ST_TTL="$ST_TTL_MAX"
    ST__READ_SHA="$ST_SHA"
  fi
  [ "$ST_SHA" != "$ST_MY_SHA" ] || ST_MINE=1
  if [ -z "$ST_MINE" ] && [ -n "$ST_MY_TRY" ] && [ "$ST_SHA" = "$ST_MY_TRY" ]; then ST_MY_SHA="$ST_MY_TRY"; ST_MINE=1; fi
  ST_MY_TRY=""
  st__observe "$now"
  ST_LAPSE_AT=$(( ST_SEEN_AT + ST_TTL ))
  [ "$now" -lt "$ST_LAPSE_AT" ] || ST_EXPIRED=1
  if st__num "$bound" && [ "$bound" -gt 0 ] && [ $(( now - ST_KEY_AT )) -ge "$bound" ]; then ST_OVER=1; fi
  return 0
}

# A lease commit for this holder at <now>: an empty tree, no parent, its fields in the message, and
# a count so two renewals in one second still differ. Run in a command substitution, so the count
# is moved by its callers (st__next), where it survives; moved in here it never would.
st__next(){ ST_N=$(( ST_N + 1 )); }
st__commit(){   # $1 = now; prints the commit
  local tree host="${SHARED_TURN_HOST:-$(hostname -s 2>/dev/null)}"
  tree="$(git -C "$ST_WORK" hash-object -t tree -w --stdin < /dev/null 2>/dev/null)" || return 1
  GIT_AUTHOR_NAME="merge turn" GIT_AUTHOR_EMAIL="merge-turn@${host:-mac}.invalid" GIT_AUTHOR_DATE="@$1 +0000" \
  GIT_COMMITTER_NAME="merge turn" GIT_COMMITTER_EMAIL="merge-turn@${host:-mac}.invalid" GIT_COMMITTER_DATE="@$1 +0000" \
    git -C "$ST_WORK" -c commit.gpgsign=false commit-tree "$tree" \
      -m "merge turn of $ST_SLUG" \
      -m "$(printf 'holder %s\nkey %s\nhost %s\nttl %s\nsince %s\nrenewed %s\nnonce %s' \
        "$ST_MY_HOLDER" "$ST_MY_KEY" "${host:-unknown}" "$ST_MY_TTL" "$ST_MY_SINCE" "$1" "$ST_N")" 2>/dev/null
}
# Moves the ref from <expected> (empty: it must not exist) to <new> (empty: delete it), conditioned on
# <expected>. 0 done, 1 the ref is no longer <expected>, 2 with ST_ERR when it could not be written.
st__move(){
  local exp="$1" new="$2" spec rc=0
  if [ -n "$new" ]; then spec="$new:$ST_REF"; else spec=":$ST_REF"; fi
  ST_OUT="$(st__git push -q "--force-with-lease=$ST_REF:$exp" "$ST_URL" "$spec" 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  st__tip || { ST_ERR="the push was refused ($(printf '%s' "$ST_OUT" | tr '\n' ' ' | cut -c1-200)), and then $ST_ERR"; return 2; }
  [ "$ST_TIP" = "$new" ] && return 0
  [ "$ST_TIP" != "$exp" ] && return 1
  st__said "to move $ST_REF in $ST_SLUG" "$rc" "$ST_OUT"
  return 2
}

st_take(){   # $1 = now, $2 = holder, $3 = ttl, $4 = hold bound
  local exp new
  st_read "$1" "${4:-0}" || return 2
  [ -z "$ST_MINE" ] || return 0
  [ -z "$ST_SHA" ] || [ -n "$ST_EXPIRED" ] || [ -n "$ST_OVER" ] || return 1
  exp="$ST_SHA"
  ST_MY_HOLDER="$2"; ST_MY_TTL="$3"; ST_MY_SINCE="$1"; ST_MY_KEY="$$.$RANDOM$RANDOM.$1"
  st__next; new="$(st__commit "$1")" || { ST_ERR="git could not make a lease commit"; ST_MY_KEY=""; return 2; }
  st__move "$exp" "$new"
  case $? in
    0) ST_MY_SHA="$new"; ST_RENEWED="$1"; return 0 ;;
    1) ST_MY_KEY=""; return 1 ;;
    # Not known to have landed, so not held: kept as a try, which the next read that finds it takes
    # as this holder's own rather than waiting a lease time on it (st_read).
    *) ST_MY_TRY="$new"; return 2 ;;
  esac
}
# A try (a take or renewal not known to have landed) settled against the ref: the holder's own
# lease if it landed, dropped if not. 2 with ST_ERR when the ref cannot be read.
st__settle(){
  [ -n "$ST_MY_TRY" ] || return 0
  st__tip || return 2
  [ "$ST_TIP" != "$ST_MY_TRY" ] || ST_MY_SHA="$ST_MY_TRY"
  ST_MY_TRY=""
}
st_renew(){   # $1 = now
  local new
  st__settle || return 2
  [ -n "$ST_MY_SHA" ] || return 1
  st__next; new="$(st__commit "$1")" || { ST_ERR="git could not make a lease commit"; return 2; }
  st__move "$ST_MY_SHA" "$new"
  case $? in
    0) ST_MY_SHA="$new"; ST_RENEWED="$1"; return 0 ;;
    1) ST_MY_SHA=""; ST_MY_KEY=""; return 1 ;;
    *) ST_MY_TRY="$new"; return 2 ;;
  esac
}
st_leave(){
  local rc
  st__settle || return 2
  [ -n "$ST_MY_SHA" ] || return 0
  st__move "$ST_MY_SHA" ""; rc=$?
  ST_MY_SHA=""; ST_MY_KEY=""
  return "$rc"
}
# The lease and any try are both kept, so the next run settles the try before it renews (st__settle).
st_save(){ printf '%s %s %s %s %s %s\n%s\n' "${ST_MY_SHA:--}" "${ST_MY_KEY:--}" "$ST_MY_TTL" "$ST_MY_SINCE" "$ST_RENEWED" "${ST_MY_TRY:--}" "$ST_MY_HOLDER" > "$1.$$" 2>/dev/null && mv -f "$1.$$" "$1"; }
st_load(){
  local s k t si r tr h
  { read -r s k t si r tr; IFS= read -r h; } 2>/dev/null < "$1" || return 1
  [ "$s" != - ] || s=""; [ "${tr:--}" != - ] || tr=""
  { [ "${#s}" -ge 40 ] || [ "${#tr}" -ge 40 ]; } && st__num "$t" && st__num "$si" && st__num "$r" || return 1
  ST_MY_SHA="$s"; ST_MY_TRY="$tr"; ST_MY_KEY="$k"; ST_MY_TTL="$t"; ST_MY_SINCE="$si"; ST_RENEWED="$r"; ST_MY_HOLDER="$h"
}
