#!/usr/bin/env bash
# claim-issue.sh: claim a GitHub issue on the issue itself before a builder starts on it
# (claude-config#3317).
#
#   claim-issue.sh claim   <owner/repo> <issue> <branch> [<ref>]
#   claim-issue.sh check   <owner/repo> <issue> <branch>
#   claim-issue.sh release <owner/repo> <issue> <branch> <reason>
#   claim-issue.sh takeover <owner/repo> <issue> <branch> <reason>
#   claim-issue.sh lapsed  <owner/repo>
#
# Why it exists. On 2026-11-19 two sessions, one on each Mac, built the same fix for #3285. A branch
# that exists only in a local worktree is invisible to the other Mac, and nothing on the issue said
# the work was taken, so only a note on the issue can carry the claim. The orchestrate skill's rule
# is to run `claim` before dispatching a builder for an issue and to dispatch only on exit 0.
#
# claim does three reads, and refuses when any of them shows another session holds the issue:
#   1. the claims on the issue: a live claim posted by this script by any other session, on this
#      Mac or the other;
#   2. open pull requests built for it: a branch or a title that names it, or a body that names it
#      straight after a closing keyword, "Part of" or "Refs". A pull request that only mentions the
#      number is printed as a note and holds nothing (claude-config#3788);
#   3. remote branches that name it.
# A pull request or a remote branch under the very name being claimed holds as well, unless this
# session's own claim accounts for it (see "Whose a branch is" below). What is up under another
# branch this session has claimed for the issue is its own and holds nothing (see "More than one
# branch in a claim" below).
# Which issues a branch names is read by hooks/lib/branch-issues.mjs, the one shared reader.
# When none does, it posts a claim naming the Mac (as Dan names them), the time in ET and the
# branch, then reads the issue back. Two sessions that both found the issue free both post; the
# claim GitHub shows first wins, and the later one posts its own release and exits 1.
#
# check does the same reads and posts nothing. release posts that this session's claim on that
# branch has ended, with the reason, so the claim does not block the next session; it posts nothing
# when there is no live claim of this session's to release, and never ends another session's or one
# that records no session. takeover ends a claim from this Mac on that branch that records no
# session, and the other Mac's claim that records none never; this session's own claim on that
# branch, if it has one, ends with it, because the comment names this session (see "Which session a
# claim belongs to" below). It also ends another session's claim on that branch once it has lapsed,
# on Dan's decision, and never while it counts (see "Taking over another session's lapsed claim").
# lapsed lists the open issues held only by a lapsed claim, for the morning report (see "The issues
# held only by a lapsed claim").
#
# A claim is held by a hidden marker line, never by the prose around it:
#   <!-- orchestrate-claim branch=<branch> host=<host>,session=<session> -->
#   <!-- orchestrate-release branch=<branch> host=<host>,session=<session> -->
# A claim with no release goes stale after CLAIM_STALE_HOURS (default 24) and stops blocking; it is
# still printed. The open pull request and remote branch reads block whatever a claim's age, and
# each one held names how long ago its branch's last own commit was, and beside it any update of
# the branch by GitHub that was passed over to reach that commit (see "A branch's last own work"
# below), so an abandoned hold can be told from a live one by whoever reads it. Nothing here takes
# a claim, a pull request or a branch over by itself: one that looks abandoned may be waiting on
# Dan's sign off, so only takeover, run on his decision, does.
#
# Telling a live claim from one left behind (claude-config#4040):
#   - Renewal. claim run again by the session holding a live claim on that branch edits that claim's
#     comment to add a line, and posts nothing new:
#       <!-- orchestrate-renewed branch=<branch> host=<host>,session=<session> at=<epoch> -->
#     The claim's age then counts from at= (this Mac's clock, as the age itself is), else from the
#     comment's time. Every earlier version of this script reads a marker only when it is six words
#     with the time, so it passes over this seven word line and keeps counting from the comment.
#   - A claim from this Mac whose session the session registry (hooks/lib/session_registry.py, the
#     one reading of its rule) says is gone is printed stale with the reason and does not block. The
#     registry is this Mac's own and never synced, so a claim from the other Mac, or one recording no
#     session, is judged by its age alone, and a registry that cannot vouch for itself turns nothing
#     stale: the claim holds as before and the answer says the registry could not be read.
#
# Which session a claim belongs to (claude-config#3804). Until 2026-11-27 a claim was told from
# another session's by the Mac and the branch name alone. Branch names are written from the issue's
# title, so two sessions on one Mac reach the same name, and on 2026-11-26 `claim` answered ALREADY
# CLAIMED, exit 0, for #3674 under a claim that was another session's, with that session's pull
# request open on the branch. So a claim names the session that made it:
#   - The session is the one Claude Code names in CLAUDE_CODE_SESSION_ID, which it gives every
#     command and hook a session runs, the commands of the agents it dispatches included (so a
#     session and its builders are one claimant). It is the id the session's transcript and its
#     notes folder are named by. Measured on the personal MacBook on 2026-11-27, Claude Code
#     2.1.332: a transcript holding two compactions carried that one id on every line that names
#     a session (9,491 of them, before, between and after), and the variable in a command run
#     after both compactions was that same id; one transcript written by two versions of Claude
#     Code (2.1.327, then 2.1.332), which only a restart of the process can produce, carried one
#     id on all 121,546 such lines. So a session is the same session after a compaction, and its
#     transcript goes on under one id after a restart (claude --resume or --continue of that
#     session). The variable itself was not read in a restarted session, so that this script sees
#     the same session after a restart is taken from the transcript and not measured. If a
#     restarted session were given a new id, its earlier claims would read HELD to it, as they do
#     after a /clear: wrong for that session, and nobody else is let in by it. Not the same
#     session: a /clear, which starts a new conversation under a new id (measured on 2.1.292, see
#     mods/session-registry/hooks/register.ts, claude-config#751), and a fork of a session.
#   - What is posted is a short name made from the id, the first 12 hex digits of its SHA-256, never
#     the id itself: the issue is public, and the id is the name of the session's transcript file.
#     The short name says nothing about the person, the Mac's folders or where the session can be
#     read, and the id cannot be worked back from it.
#   - It rides inside the host word, and the marker stays the six words it always was, because every
#     earlier version of this script reads a marker only when it has exactly those six. A Mac still
#     on an earlier version therefore reads the claim as another Mac's and holds; a seventh word
#     would have hidden the claim from it altogether.
#   - A claim whose host word names no session was posted before this change. Nothing says whose it
#     is, so it is never taken for the caller's: it holds, like any other session's, and a release
#     never ends it. The session that knows such a claim is its own takes it over on purpose with
#     takeover, then a claim: the take over ends it in the words it was posted in and names the
#     session that did so. It is a word of its own because the skill's Finish step runs release
#     for every claim a session believes it posted: while release did this too (the first two
#     commits of #3804), a session that had wrongly been told ALREADY CLAIMED under another
#     session's claim would have ended that live claim with its routine release.
#   - A session id that cannot be read (the variable missing or not an id, or the short name not
#     made) stops the script with exit 2 before it reads or posts anything.
#
# How a peer reaches the session holding a claim (claude-config#4515). The short name matches
# nothing ListAgents prints, and ListAgents names each session by a title and a short ref, as in
# "This session is <title> [aad18f]". Neither is on disk where a script can find it from the
# session's id: Claude Code's own record of the session holds the title but not the ref, and the
# ref is not a hash of the id. So claim takes the ref as an optional last argument, which the
# orchestrate skill reads from its own ListAgents line. A claim made with one says in its comment
# which ListAgents row to message and carries the ref in a line of its own:
#   <!-- orchestrate-reach branch=<branch> host=<host>,session=<session> ref=<ref> -->
# A claim made without one says its session cannot be messaged, so a peer comments on the issue.
# HELD names the ref of each claim that holds, or says to comment on the issue. Only hex digits are
# taken, because the issue is public and a title is written from Dan's words. The line is seven
# words with the time, and every earlier version reads a seven word line only as a renewal or a
# take over, so it passes over this one.
#
# Whose a branch is. The builder pushes the claimed branch and opens its pull request, so a session
# resuming its own claim finds both on GitHub, and must not be held by them. Nothing GitHub records
# says which session pushed a branch (every session pushes as the same GitHub user), so the claims
# on the issue are the only evidence there is. A pull request or a remote branch under the name
# being claimed is this session's when the last claim on that name that held the issue (one posted
# while no other session's live claim stood on it, so never one that lost a race) is this session's
# own, live, stale or released; a claim this session took over counts as its own, whether it
# recorded no session or was another session's lapsed claim. Anything else under that name, such as a branch another session pushed and left with
# no claim (#3546, 2026-11-26, answered CLAIMED), is not this session's, or cannot be told to be,
# and holds.
#
# More than one branch in a claim (claude-config#4754). A session can build one issue on several
# branches. Were it held by its own claim, pull requests and branches under another name, the check
# before a dispatch could never pass for the second branch, and a check that cannot pass gets
# skipped. So a session's claim covers every branch it has claimed for the issue:
#   - A branch joins by a claim call of its own, and no other way: never by its name, by a push, or
#     by what a pull request says. claim for another branch, by the session whose claim stands on
#     the issue, posts that branch's own comment and marker, and the comment lists every branch the
#     claim then covers; a renewal's line lists them too. The marker is the one every version of
#     this script reads, so every other session, on any version, is held by each branch's claim.
#   - A pull request or a remote branch under another branch of the claim is this session's own
#     when the session has a claim on that branch no release has ended, counting or stale, and the
#     branch name is its own by the rule in "Whose a branch is". A stale claim is enough, as it is
#     for the branch being claimed: with two branches lapsed, each one's pull request would
#     otherwise hold the other's claim until both were merged or closed. A released branch has left
#     the claim, and what is still up under it holds.
#   - The session's live claim on another branch does not stop a claim it posts from holding the
#     issue, so the name of an added branch is its own. Two claims that record no session are never
#     taken for one session's.
#   - On the read back, a branch being added wins only when no other session's claim that counts
#     was posted before it. The session's older claim on another branch is passed over there, so a
#     session that claimed in between is never told CLAIMED beside this one; the added branch is
#     released and the claim is run again.
#   - release and takeover name one branch and end that branch's claim alone.
#
# Taking over another session's lapsed claim (claude-config#4598). A claim that has lapsed no longer
# counts, but its pull request and branch hold every other session for as long as they are up, and
# only the session that made the claim can release it. So takeover, run on Dan's decision with that
# as its reason, also ends a claim on the branch that names another session, from either Mac, once
# it has lapsed:
#   - Lapsed is older than CLAIM_STALE_HOURS, counted from its renewal or else its post: the age
#     claim and check judge it by. While any such claim on the branch counts the answer is TAKE OVER
#     REFUSED, exit 1, and a session the registry says has closed does not change that.
#   - Nor while the branch had work of its own inside the same window: a session can work on under
#     a claim it never renewed. Its own work is its newest commit and its latest push, by GitHub's
#     record of the branch's pushes (repos/<repo>/activity, which records a branch's creation as one
#     too, measured on sleep/4036), leaving out GitHub's own merge of the default branch into it
#     (see "A branch's last own work" below), and the later of the two is judged. Any read failing
#     takes nothing over, exit 2. A branch that is gone has neither.
#   - Its comment ends that claim with the release line that claim's own session would post, which
#     every version of this script reads, and adds a line naming this session and whose claim it took:
#       <!-- orchestrate-takeover branch=<branch> host=<host>,session=<session> from=<host>,session=<session> -->
#     That line passes the branch name, when it was that claim's, to this session, so the pull
#     request and the remote branch are its own on its next claim, which answers CLAIMED. It is seven
#     words with the time, which an earlier version passes over, so a Mac on one goes on being held by
#     the pull request: the safe side.
#   - Each open pull request on the branch gets a note saying which issue's claim was taken over and
#     why. A note that fails leaves the take over done, and the answer says so.
# A claim with no session recorded is taken over as before, with neither the push check nor the note.
#
# The issues held only by a lapsed claim (claude-config#4598). lapsed <owner/repo> prints, for the
# nightly job that keeps the morning report's list (claude-sync lapsed-claims), every open issue no
# live claim holds where a lapsed claim's branch has an open pull request or is up on GitHub, so one
# left stuck is seen. Only a claim that names its session and lapsed within LAPSED_DAYS (7) is
# listed, so old claims that record no session, which no session can be asked about, do not bury
# the ones a session can still act on.
#   LAPSED <TAB> <issue> <TAB> <branch> <TAB> <lapsed at> <TAB> <sentence>
#                                           one for each listed claim with its branch up; lapsed at
#                                           is its post or renewal plus the stale window, in epoch seconds
#   PARTIAL <TAB> <why>                     the search returned as many issues as it asks for
# It reads every open issue carrying a claim, with its comments, in one search by the sentence every
# claim has carried since the first version, and the open pull requests and remote branches once:
# three reads for the whole repository, whatever the number of claimed issues. The claims are read by
# live_claims, the one reader of them. gh's list is taken to carry an issue's first 100 comments
# only (not measured: no open claimed issue had that many), so an issue it carried 100 of is read
# whole by itself. It needs no session, judging every claim by its age alone.
#
# A branch's last own work (claude-config#5110). The merge helper brings a pull request up to date
# by having GitHub merge its base in, and a session settling an old pull request does that before
# anything else. Read as work on the branch, that merge shuts the same session out of the take over
# for the whole window. So own_work, the one reader behind the take over and behind the age on
# every hold line, passes over such a merge and reads on down the first parents to the newest
# commit that is not one:
#   - Only a merge GitHub itself committed is passed over (Dan, 2026-12-13, "Only GitHub's
#     merges"): its committer is GitHub <noreply@github.com> and GitHub says its signature is
#     valid, and no commit made on a Mac carries both. GitHub refuses to update a branch that
#     conflicts, so such a merge holds no resolution anybody wrote. A merge made on a Mac is the
#     branch's work, clean or not, as every commit was before.
#   - It must also have two parents, the second already in the default branch
#     (compare/HEAD...<second> is ahead by none). So these stay the branch's work: a pull request
#     GitHub merged into the branch, an update of a stacked branch from its own base, and the
#     merge after OWN_MERGES passed over.
#   - Two limits. A merge whose conflicts were resolved in GitHub's web editor is expected to be
#     committed by GitHub too, and would then be passed over; that was not measured. And a branch
#     with no commit of its own, in a repository whose default branch takes merge commits, has
#     those merges passed over on its hold line. The take over is not loosened by the second: the
#     push that created the branch counts.
#   - A push is left out when it is a plain push and every commit it added is a merge passed over:
#     its head is one, and what it stood on is the own commit or a passed over merge under that
#     head. A forced push, the push that created the branch, and a push that carried an own commit
#     under the merge all count.
#   - A branch whose newest commit is not GitHub's merge costs one read. Each merge passed over
#     costs two more. A branch is read once in a run, however many hold lines name it.
#   - A read that fails gives no answer: the take over takes nothing over, exit 2, and a hold line
#     says the time could not be read.
#
# Exit codes: 0 claimed by us (or free, for check, or released, or taken over, or nothing of this
# session's to release, or read, for lapsed); 1 held by someone else or closed, do not start it, and
# for release and takeover, nothing was ended: the claim there records no session (release), or
# there is no claim from this Mac that records no session and no other session's that has lapsed,
# or the claim there still counts, or its branch had work of its own inside the window (takeover); 2 could
# not check, or bad arguments: do not start it. After exit 2 nothing was
# claimed unless the message says a claim may have been posted (the post errored, or the claim could
# not be read back); then it names the release command to run. 75 is a read stopped at the GitHub
# allowance floor kept for merges (hooks/lib/gh-allowance.sh): like 2, do not start it.
# A failed read is never taken as "nobody holds it", whether gh failed or a tool that reads what gh
# returned did (claude-config#3788).
#
# Test seams: CLAIM_NOW (epoch seconds) and CLAIM_HOST stand in for the clock and the hostname, and
# CLAIM_READBACK_WAIT (seconds, default 2) and CLAIM_READBACK_TRIES (default 3) for the read back.
# The session is read from CLAUDE_CODE_SESSION_ID itself, which a test sets.
set -uo pipefail

STALE_HOURS="${CLAIM_STALE_HOURS:-24}"
# A claim posted again this many seconds or less after its own unreleased post keeps that post's
# place among the claims (see live_claims). Ten minutes, chosen and not measured, and not a setting,
# since two sessions that read the same comments must agree who was first. It has to be longer than
# the gap between two runs of one session that did not see each other's post: one run's reads and
# its post, where the script itself allows a post READBACK_TRIES waits of READBACK_WAIT seconds to
# be seen. And it has to be much shorter than the stale window less any error in the Mac's clock,
# because a claim the Mac judged stale and posted again must never keep its old place: at ten
# minutes that takes a clock more than the window less ten minutes ahead of GitHub's, which a wrong
# time zone (hours) does not reach under the default window.
AGAIN_SECONDS=600
READBACK_WAIT="${CLAIM_READBACK_WAIT:-2}"
READBACK_TRIES="${CLAIM_READBACK_TRIES:-3}"
# A call made through gha_gh keeps the GitHub allowance floor kept for merges
# (hooks/lib/gh-allowance.sh, #4841); one made with plain gh does not.
# shellcheck source=../../hooks/lib/gh-allowance.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/gh-allowance.sh" || {
  echo "COULD NOT CHECK: hooks/lib/gh-allowance.sh could not be loaded, so the allowance floor could not be kept. Nothing was read or claimed."
  exit 2
}
BRANCH_READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/branch-issues.mjs"
REGISTRY_READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/session_registry.py"

usage() {
  echo "usage: claim-issue.sh claim <owner/repo> <issue> <branch> [<this session's ListAgents ref>]" >&2
  echo "       claim-issue.sh check <owner/repo> <issue> <branch>" >&2
  echo "       claim-issue.sh release|takeover <owner/repo> <issue> <branch> <reason>" >&2
  echo "       claim-issue.sh lapsed <owner/repo>" >&2
  exit 2
}

mode="${1:-}"
repo="${2:-}"
issue="${3:-}"
branch="${4:-}"
reason="${5:-}"
case "$mode" in claim|check|release|takeover|lapsed) ;; *) usage ;; esac
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "COULD NOT CHECK: '$repo' is not owner/repo." >&2; usage; }
if [ "$mode" != lapsed ]; then
  [[ "$issue" =~ ^[0-9]+$ ]] || { echo "COULD NOT CHECK: '$issue' is not an issue number." >&2; usage; }
  [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "COULD NOT CHECK: '$branch' is not a branch name this script can record." >&2; usage; }
fi
ref=""
if [ "$mode" = claim ] && [ -n "$reason" ]; then
  ref="$reason"
  [[ "$ref" =~ ^[0-9a-f]{4,16}$ ]] || {
    echo "COULD NOT CHECK: '$ref' is not a ListAgents ref, the hex digits in brackets after this session's name on the first line ListAgents prints, given without the brackets. Nothing was read or claimed." >&2
    usage
  }
fi
if [ "$mode" = release ] && [ -z "$reason" ]; then
  echo "COULD NOT CHECK: a release needs a reason, such as 'handed back unfinished'." >&2
  usage
fi
if [ "$mode" = takeover ] && [ -z "$reason" ]; then
  echo "COULD NOT CHECK: a take over needs a reason, such as 'this session posted it before claims named their session'." >&2
  usage
fi

now="${CLAIM_NOW:-$(date +%s)}"
host="${CLAIM_HOST:-$(scutil --get LocalHostName 2>/dev/null || hostname -s)}"

mac_name() { # the Mac as Dan names it (global CLAUDE.md, Projects)
  case "$1" in
    Dans-MacBook-Pro) echo "the work MacBook" ;;
    Daniels-MacBook-Pro-2) echo "the personal MacBook" ;;
    *) echo "the Mac named $1" ;;
  esac
}
et_time() { # epoch seconds to "11:25 AM ET on 2026-11-19", on macOS date or GNU date
  TZ=America/New_York date -r "$1" '+%-I:%M %p ET on %Y-%m-%d' 2>/dev/null ||
    TZ=America/New_York date -d "@$1" '+%-I:%M %p ET on %Y-%m-%d'
}
ago() { # ago <seconds>
  local s="$1" n unit
  if [ "$s" -lt 60 ]; then echo "less than a minute ago"; return; fi
  if [ "$s" -lt 5400 ]; then n=$((s / 60)); unit=minute
  elif [ "$s" -lt 172800 ]; then n=$((s / 3600)); unit=hour
  else n=$((s / 86400)); unit=day
  fi
  [ "$n" -eq 1 ] && echo "1 $unit ago" || echo "$n ${unit}s ago"
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# ---- which session is calling ----
# The short name this session's claims carry (see "Which session a claim belongs to" above). Read
# before anything is read from GitHub or posted there: with no session the script can neither claim
# as anybody nor tell a claim of its own from another session's, so it stops.
no_session() { # no_session <why>
  if [ "$mode" = release ]; then
    echo "COULD NOT RELEASE: this session's id could not be read ($1), so which claim on $repo#$issue is its own is unknown. Nothing was posted, and any claim of this session's still stands."
  elif [ "$mode" = takeover ]; then
    echo "COULD NOT TAKE OVER: this session's id could not be read ($1), so the take over on $repo#$issue could not name the session doing it. Nothing was posted, and every claim there still stands."
  else
    echo "COULD NOT CHECK: this session's id could not be read ($1), so a claim of its own on $repo#$issue could not be told from another session's. Do not start it, and nothing was claimed."
  fi
  [ -s "$tmp/session.err" ] && sed 's/^/  /' "$tmp/session.err"
  exit 2
}
session_id=""
session=""
# lapsed judges every claim by its age alone, whoever asks, so it reads no session (the morning
# report runs it outside any session).
if [ "$mode" != lapsed ]; then
  session_id="${CLAUDE_CODE_SESSION_ID:-}"
  [ -n "$session_id" ] || no_session "CLAUDE_CODE_SESSION_ID is not set, which Claude Code sets for every command a session runs"
  [[ "$session_id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{7,}$ ]] || no_session "CLAUDE_CODE_SESSION_ID does not hold a session id"
  # One tool is chosen and its exit status read. Falling through from a tool that failed to another
  # would hash the empty input the first one left, and that is one name for every session.
  if command -v shasum >/dev/null 2>&1; then
    session="$(printf '%s' "$session_id" | shasum -a 256 2>"$tmp/session.err")" || no_session "shasum could not make its short name"
  elif command -v sha256sum >/dev/null 2>&1; then
    session="$(printf '%s' "$session_id" | sha256sum 2>"$tmp/session.err")" || no_session "sha256sum could not make its short name"
  else
    no_session "neither shasum nor sha256sum is here to make its short name"
  fi
  session="${session:0:12}"
  [[ "$session" =~ ^[0-9a-f]{12}$ ]] || no_session "its short name came out as something other than 12 hex digits"
fi

# ---- the reads ----
# The issue's state, then every marker line in its comments, each prefixed with its comment's time.
# The marker lines of an issue's comments, each prefixed with its comment's time, shared by the read
# of one issue and the lapsed search so the two hand live_claims the same lines.
markers_jq='(.comments[] | (.createdAt | fromdateiso8601 | tostring) as $t | .body | gsub("\r"; "") | split("\n")[] | select(startswith("<!-- orchestrate-")) | $t + " " + .)'
issue_jq='"STATE " + .state, '"$markers_jq"
read_issue() { # [own-claim] fills $tmp/issue; returns non zero, with the reason in $tmp/issue.err, when it cannot
  # The read back of a claim this run has just posted is not a bulk read, so it is plain gh: held
  # at the allowance floor, a claim that landed could never be seen by the run that posted it.
  local view=gha_gh
  [ "${1:-}" != own-claim ] || view=gh
  if ! "$view" issue view "$issue" --repo "$repo" --json state,comments --jq "$issue_jq" >"$tmp/issue" 2>"$tmp/issue.err"; then
    return 1
  fi
  # No STATE line means gh printed nothing it was asked for, which is not an empty issue.
  if ! grep -q '^STATE ' "$tmp/issue"; then
    echo "gh returned no state for the issue" >"$tmp/issue.err"
    return 1
  fi
}

# The claims on the issue, read out of its marker lines in the order GitHub shows them. Three kinds
# of line come out:
#   LIVE <epoch> <branch> <host> <session> <renewed>
#                                            a claim no release has ended, stale or not, in the
#                                            order of each claim's latest post, or of the post
#                                            before it when the two are AGAIN_SECONDS or less apart;
#                                            <renewed> is its latest renewal's epoch, or "-"
#   NAME <branch> <host> <session>           whose that branch name is (see "Whose a branch is")
#   REACH <branch> <host> <session> <ref>    the ListAgents ref a live claim was posted with
# A renewal line renews the live claim with the same branch, host and session, wherever it falls,
# and a claim counts from the later of its post and its renewal, here and when judging whether a
# later claim held the issue.
# <session> is "-" for a claim posted before claims named their session. A claim is one branch, host
# and session; a release ends the claim with the same three. A host word that is not a Mac's name
# alone, or a Mac's name and ",session=" and 12 hex digits, is read whole as a Mac nobody here is.
# A branch name passes to the session whose claim on it held the issue: one posted while no other
# session's claim stood live on it (within the stale window of its own time); the same session's
# live claim on another branch does not count against it. And it passes from a claim the
# session took over: one with no session recorded, by a release that ended it followed in the same
# comment by the release naming the session, or another session's lapsed claim, by the
# orchestrate-takeover line.
# awk, not a bash associative array, which the bash 3.2 macOS ships does not have.
live_claims() {
  awk -v window="$((STALE_HOURS * 3600))" -v again="$AGAIN_SECONDS" '
    function since(k) { return ((k in renewed) && renewed[k] > when[k]) ? renewed[k] : when[k] }
    # The host and session of a claim key, which is "<branch> <host> <session>".
    function claimant(k) { return substr(k, index(k, " ") + 1) }
    # A take over of another session claim (see the header paragraph that begins "Taking over" in the
    # header): the branch name passes from that claim to the session taking it over, when it was
    # that claim name. The release line beside it is what ends the claim.
    NF == 7 && $2 == "<!--" && $3 == "orchestrate-takeover" && $7 == "-->" &&
      $1 ~ /^[0-9]+$/ &&
      $4 ~ /^branch=/ &&
      $5 ~ /^host=[^,]+,session=[0-9a-f]+$/ && $6 ~ /^from=[^,]+,session=[0-9a-f]+$/ {
      b = substr($4, 8); h = substr($5, 6); f = substr($6, 6)
      if (length(h) - index(h, ",session=") - 8 != 12 || length(f) - index(f, ",session=") - 8 != 12) next
      s = substr(h, index(h, ",session=") + 9); h = substr(h, 1, index(h, ",session=") - 1)
      fs = substr(f, index(f, ",session=") + 9); f = substr(f, 1, index(f, ",session=") - 1)
      if ((b in name) && name[b] == f " " fs) name[b] = h " " s
      next
    }
    NF == 7 && $2 == "<!--" && $3 == "orchestrate-renewed" && $7 == "-->" &&
      $1 ~ /^[0-9]+$/ && $6 ~ /^at=[0-9]+$/ &&
      $4 ~ /^branch=/ && $5 ~ /^host=[^,]+,session=[0-9a-f]+$/ {
      b = substr($4, 8); h = substr($5, 6)
      if (length(h) - index(h, ",session=") - 8 != 12) next
      s = substr(h, index(h, ",session=") + 9); h = substr(h, 1, index(h, ",session=") - 1)
      key = b " " h " " s; at = substr($6, 4) + 0
      if ((key in when) && (!(key in renewed) || at > renewed[key])) renewed[key] = at
      next
    }
    # The ListAgents ref a claim was posted with, on the line after its marker in the same comment.
    NF == 7 && $2 == "<!--" && $3 == "orchestrate-reach" && $7 == "-->" &&
      $1 ~ /^[0-9]+$/ && $6 ~ /^ref=[0-9a-f]+$/ &&
      $4 ~ /^branch=/ && $5 ~ /^host=[^,]+,session=[0-9a-f]+$/ {
      b = substr($4, 8); h = substr($5, 6)
      if (length(h) - index(h, ",session=") - 8 != 12) next
      s = substr(h, index(h, ",session=") + 9); h = substr(h, 1, index(h, ",session=") - 1)
      key = b " " h " " s
      if (key in when) reach[key] = substr($6, 5)
      next
    }
    NF == 6 && $2 == "<!--" && $6 == "-->" &&
      $1 ~ /^[0-9]+$/ &&
      $4 ~ /^branch=/ && $5 ~ /^host=/ {
      b = substr($4, 8); h = substr($5, 6); s = "-"
      if (h ~ /^[^,]+,session=[0-9a-f]+$/ && length(h) - index(h, ",session=") - 8 == 12) {
        s = substr(h, index(h, ",session=") + 9); h = substr(h, 1, index(h, ",session=") - 1)
      }
      key = b " " h " " s
      if ($3 == "orchestrate-claim") {
        # A live claim by the same session on another branch does not stop this one holding the
        # issue: the session is adding a branch to its own claim. Two claims that record no
        # session are never known to be one session, so each stops the other.
        held = 1
        for (k in when) if (k != key && (s == "-" || claimant(k) != h " " s) && $1 - since(k) <= window) held = 0
        if (held) { if (!(b in name)) { m++; names[m] = b }; name[b] = h " " s }
        # A claim posted again over one its session judged over takes the place of this, its
        # latest post, never the place of the earlier one: another session that judged the same
        # may have claimed in between, and keeping the earlier place let the claim posted again
        # read as first, so both sessions were told CLAIMED. A session judges a claim of its own
        # over only when it is past the stale window on the clock of its Mac. With the clock at
        # GitHub behind that one, such a claim is posted again inside the window by the times
        # GitHub stamps, so the window is not the test (section 12 of the suite, 12a to 12c).
        # A claim is also posted again when the earlier post was never judged at all: a second
        # run of the same session read the issue before the first post could be seen. The first
        # run may already have been told CLAIMED, so that post keeps its place, or a session that
        # claimed between the two is told CLAIMED as well (12e to 12h). The two are told apart by
        # the gap between the posts, both times stamped by GitHub: AGAIN_SECONDS or less is a
        # post that was not seen. No apostrophe in this program: it sits in single quotes.
        if (!(key in when) || $1 - when[key] > again) { n++; order[n] = key; pos[key] = n }
        when[key] = $1
        # A claim posted again carries the ref of its own comment or none.
        delete reach[key]
        ended = ""
      } else if ($3 == "orchestrate-release") {
        if (s == "-") {
          ended = (key in when) ? b " " h " " $1 : ""
        } else {
          # (b in name) first: reading name[b] alone would create it empty, and a name that
          # exists is never listed again, so a later claim that holds the issue would not get it.
          if (ended == b " " h " " $1 && (b in name) && name[b] == h " -") name[b] = h " " s
          ended = ""
        }
        delete when[key]; delete renewed[key]; delete reach[key]
      }
    }
    END {
      for (i = 1; i <= n; i++) { k = order[i]; if ((k in when) && pos[k] == i) print "LIVE", when[k], k, ((k in renewed) ? renewed[k] : "-") }
      for (k in reach) if (k in when) print "REACH", k, reach[k]
      for (i = 1; i <= m; i++) print "NAME", names[i], name[names[i]]
    }
  ' "$tmp/issue"
}

# Prints nothing. Fills these globals from the claims: blocking (one line per claim that holds the
# issue against this call), stale (one line per claim that does not block: past the stale window
# counted from its renewal or else its post, or from this Mac with its session gone by the session
# registry), first_holder ("ours" or "other" for whoever holds the first live claim GitHub lists, ""
# for none), takeover (the branch of each unreleased claim from this Mac with no session recorded,
# which this session can take over if it is its own), name_is_ours (yes when the branch name being
# claimed is this session's, so a pull request or a remote branch under it is its own) and own_since
# (when this session's live claim on the branch counts from, its renewal or else its post).
# first_holder passes over this session's claims on other branches, so a branch being added is
# judged against other sessions' claims alone (see "More than one branch in a claim" in the header).
# And four about the branches of this session's claim: covered (the branch of each claim of this
# session's that counts, in the order claimed), also (covered less the branch being claimed),
# own_unreleased (the branch of each claim of this session's on another branch that no release has
# ended, counting or stale) and own_names (every branch name that is this session's).
blocking=()
stale=()
takeover=()
first_holder=""
name_is_ours=no
own_since=""
covered=()
also=()
own_unreleased=()
own_names=()
# Whether the session behind each other session's claim from this Mac is still open, read from the
# session registry into $tmp/registry as "<short name> TAB open|gone|unknown TAB why". A reader that
# fails leaves every one unknown, with its error as the why, so nothing turns stale on a failed read.
read_registry() {
  : >"$tmp/registry"
  awk -v host="$host" -v me="$session" '$1 == "LIVE" && $4 == host && $5 != "-" && $5 != me { print $5 }' \
    "$tmp/live" 2>/dev/null | sort -u >"$tmp/shorts"
  [ -s "$tmp/shorts" ] || return 0
  if ! python3 "$REGISTRY_READER" claims "$((now * 1000))" "$session_id" <"$tmp/shorts" >"$tmp/registry" 2>"$tmp/registry.err"; then
    local why s
    why="the session registry reader failed: $(tr '\n' ' ' <"$tmp/registry.err")"
    : >"$tmp/registry"
    while read -r s; do printf '%s\tunknown\t%s\n' "$s" "$why" >>"$tmp/registry"; done <"$tmp/shorts"
  fi
}
# reach_words <branch> <host> <session>: how a peer reaches the session behind a claim that holds,
# from the REACH lines in $tmp/live. A session on the other Mac is in ListAgents only while it is on
# Remote Control, which nothing here can read, so the words say so rather than promise the row.
reach_words() {
  local r
  r="$(awk -v k="$1 $2 $3" '$1 == "REACH" && $2 " " $3 " " $4 == k { print $5; exit }' "$tmp/live")"
  if [ -z "$r" ]; then
    echo "it carries no ListAgents ref, so its session cannot be messaged: comment on the issue to reach it"
  elif [ "$2" = "$host" ]; then
    echo "to reach its session, message the session ListAgents shows with the ref [$r]; where no row carries it, comment on the issue"
  else
    echo "to reach its session, message the session ListAgents shows with the ref [$r], listed on this Mac only while it is on Remote Control; where no row carries it, comment on the issue"
  fi
}
# Returns non zero, with the reason in $tmp/live.err, when the claims could not be read out of the
# issue: no claim seen is then not the same as no claim there (claude-config#3788).
judge_claims() {
  local kind t b h s r who since state why junk answer
  blocking=(); stale=(); takeover=(); first_holder=""; name_is_ours=no; own_since=""
  covered=(); also=(); own_unreleased=(); own_names=()
  live_claims >"$tmp/live" 2>"$tmp/live.err" || return 1
  read_registry
  while read -r kind t b h s r; do
    if [ "$kind" = NAME ]; then # NAME <branch> <host> <session>, read here as t, b and h
      if [ "$b" = "$host" ] && [ "$h" = "$session" ]; then
        own_names+=("$t")
        [ "$t" = "$branch" ] && name_is_ours=yes
      fi
      continue
    fi
    [ "$kind" = LIVE ] || continue
    [ "$h" = "$host" ] && [ "$s" = "$session" ] && [ "$b" != "$branch" ] && own_unreleased+=("$b")
    since="$t"
    who="$(mac_name "$h") claimed it at $(et_time "$t"), branch $b"
    if [[ "$r" =~ ^[0-9]+$ ]] && [ "$r" -gt "$t" ]; then
      since="$r"
      who="$who, renewed at $(et_time "$r")"
    fi
    state=""
    if [ "$h" = "$host" ] && [ "$s" = - ]; then
      who="$who, with no session recorded"
      takeover+=("$b")
    elif [ "$h" = "$host" ] && [ "$s" != "$session" ]; then
      who="another session on $who"
      answer="$(grep "^$s"$'\t' "$tmp/registry" 2>/dev/null)"
      IFS=$'\t' read -r junk state why <<<"$answer"
      case "$state" in open|gone|unknown) ;; *) state=unknown; why="the session registry reader gave no answer for it" ;; esac
    fi
    if [ $((now - since)) -gt $((STALE_HOURS * 3600)) ]; then
      stale+=("stale claim, older than $STALE_HOURS hours with no release or renewal, so not counted: $who")
      continue
    fi
    if [ "$state" = gone ]; then
      stale+=("stale claim, its session has closed on this Mac ($why), so not counted: $who")
      continue
    fi
    if [ "$state" = unknown ]; then
      who="$who; whether its session is still open could not be read ($why), so it counts"
    fi
    if [ "$b" = "$branch" ] && [ "$h" = "$host" ] && [ "$s" = "$session" ]; then
      [ -n "$first_holder" ] || first_holder=ours
      own_since="$since"
      covered+=("$b")
    elif [ "$h" = "$host" ] && [ "$s" = "$session" ]; then
      # This session's claim on another branch: part of its own claim on the issue, so it neither
      # holds the issue against this call nor counts as the first holder.
      covered+=("$b")
      also+=("$b")
    else
      [ -n "$first_holder" ] || first_holder=other
      [ "$s" = - ] && [ "$h" = "$host" ] && who="$who, so it is not taken for this session's own"
      blocking+=("claim: $who; $(reach_words "$b" "$h" "$s")")
    fi
  done <"$tmp/live"
  return 0
}
# Is a branch other than the one being claimed in this session's claim on the issue? Only when the
# session has a claim on it that no release has ended and the branch name is its own, which is the
# evidence asked of the branch being claimed ("Whose a branch is" in the header). A stale claim
# counts here as it does there: with two branches lapsed, each one's pull request would otherwise
# hold the other's claim until both were merged or closed.
in_own_claim() { # in_own_claim <branch>
  local x claimed=no
  for x in "${own_unreleased[@]+"${own_unreleased[@]}"}"; do [ "$x" = "$1" ] && claimed=yes; done
  [ "$claimed" = yes ] || return 1
  for x in "${own_names[@]+"${own_names[@]}"}"; do [ "$x" = "$1" ] && return 0; done
  return 1
}
# The branches of this session's claim that count, as "a and b" or "a, b and c", with the branch
# being claimed last when it has no claim that counts yet. For a comment on the issue each name is
# set in backticks.
claim_branches() { # claim_branches [comment]
  local q="" x out="" seen=no i n
  local -a all=()
  [ "${1:-}" != comment ] || q='`'
  for x in "${covered[@]+"${covered[@]}"}"; do
    all+=("$x")
    [ "$x" = "$branch" ] && seen=yes
  done
  [ "$seen" = yes ] || all+=("$branch")
  n="${#all[@]}"
  for ((i = 0; i < n; i++)); do
    if [ "$i" -eq 0 ]; then out="$q${all[$i]}$q"
    elif [ "$i" -eq $((n - 1)) ]; then out="$out and $q${all[$i]}$q"
    else out="$out, $q${all[$i]}$q"
    fi
  done
  echo "$out"
}

fail_read() { # fail_read <what> <error file>
  if [ "$mode" = release ]; then
    echo "COULD NOT RELEASE: could not read $1 for $repo#$issue, so nothing was posted and any claim of this session's still stands. Run the release again."
  elif [ "$mode" = takeover ]; then
    echo "COULD NOT TAKE OVER: could not read $1 for $repo#$issue, so nothing was posted and every claim there still stands. Run the take over again."
  elif [ "$mode" = lapsed ]; then
    echo "COULD NOT CHECK: could not read $1 for $repo, so which open issues are held only by a lapsed claim is unknown."
  else
    echo "COULD NOT CHECK: could not read $1 for $repo#$issue, so whether another session holds it is unknown. Do not start it, and nothing was claimed."
  fi
  sed 's/^/  /' "$2"
  # A read refused at the allowance floor (gh-allowance.sh) has its own exit, which like 2 means do
  # not start it.
  grep -q -F "$GHA_MARK" "$2" 2>/dev/null && exit "$GHA_STOP_EXIT"
  exit 2
}

post() { # post <body file>
  gh issue comment "$issue" --repo "$repo" --body-file "$1" >/dev/null 2>"$tmp/post.err"
}

claim_marker="<!-- orchestrate-claim branch=$branch host=$host,session=$session -->"
release_marker="<!-- orchestrate-release branch=$branch host=$host,session=$session -->"
release_body() { # release_body <reason> <file>
  {
    echo "Released by the session on $(mac_name "$host") at $(et_time "$now"): work on branch \`$branch\` stopped ($1). Another session may take this issue."
    echo ""
    echo "$release_marker"
  } >"$2"
}
# takeover_body <reason> <file>: ends a claim from this Mac that names no session, in the words
# that claim was posted in. That line comes first and the line naming this session straight after
# it, which is how a later read knows who took it over.
takeover_body() {
  {
    echo "Taken over by a session on $(mac_name "$host") at $(et_time "$now"): the claim on branch \`$branch\` that recorded no session is ended by the session that says it is its own ($1). That session claims again, in its own name, if it carries on."
    echo ""
    echo "<!-- orchestrate-release branch=$branch host=$host -->"
    echo "$release_marker"
  } >"$2"
}

# The open pull requests, one per line as "<number> TAB <branch> TAB <title> TAB <body>", and the
# remote branches, one name per line.
pr_jq='.[] | [(.number | tostring), .headRefName, .title, ((.body // "") | gsub("\\s+"; " "))] | @tsv'
read_prs() {
  gha_gh pr list --repo "$repo" --state open --limit 1000 --json number,headRefName,title,body --jq "$pr_jq" \
    >"$tmp/prs" 2>"$tmp/prs.err" </dev/null || fail_read "the open pull requests" "$tmp/prs.err"
}
read_branches() {
  gha_gh api --paginate "repos/$repo/branches?per_page=100" --jq '.[].name' \
    >"$tmp/branches" 2>"$tmp/branches.err" </dev/null || fail_read "the remote branches" "$tmp/branches.err"
}
# The open pull requests on a branch, as their numbers, one per line, into <file>. The file is named
# here rather than redirected by the caller, so a failed read's reason reaches the terminal.
prs_on() { # prs_on <branch> <file>
  awk -F '\t' -v b="$1" '$2 == b && $1 ~ /^[0-9]+$/ { print $1 }' "$tmp/prs" >"$2" 2>"$tmp/prs_on.err" ||
    fail_read "the open pull requests on branch $1" "$tmp/prs_on.err"
}
pr_words() { # pr_words <numbers...>: "pull request #1" or "pull requests #1 and #2"
  local n out=""
  for n in "$@"; do out="${out:+$out and }#$n"; done
  [ "$#" -eq 1 ] && echo "pull request $out" || echo "pull requests $out"
}

# ---- a branch's last own work ----
# See "A branch's last own work" in the header.
OWN_MERGES=10
# One commit as "<sha> <epoch> <github, or other> <parents>". github is a commit GitHub itself
# made: its committer and a signature GitHub calls valid, since the committer alone is a name
# anybody can write.
commit_jq='"\(.sha) \(.committer.date | fromdateiso8601) \(if .committer.name == "GitHub" and .committer.email == "noreply@github.com" and .verification.verified == true then "github" else "other" end) \([.parents[].sha] | join(" "))"'
# A branch's newest commit holds the same facts one level down.
tip_jq=".commit | {sha, parents, committer: .commit.committer, verification: .commit.verification} | $commit_jq"
# own_work <branch>: prints a "SKIP <sha> <epoch>" line for each merge passed over, newest first,
# then "OWN <sha> <epoch>" for the newest commit that is not one. Returns 3 when the branch is not
# there and 1 when a read failed, with the reason in $tmp/commit.err both times. It runs inside a
# command substitution, so it returns where another read would call fail_read, and what it found
# is kept in a file, where the next call for the same branch finds it.
own_work() {
  local line sha at made p1 p2 more ahead passed=0 out=""
  if out="$(awk -F '\t' -v b="$1" '$1 == b { print $2; f = 1 } END { exit !f }' "$tmp/own.found" 2>/dev/null)"; then
    printf '%s\n' "$out"
    return 0
  fi
  out=""
  if ! line="$(gha_gh api "repos/$repo/branches/$1" --jq "$tip_jq" 2>"$tmp/commit.err" </dev/null)"; then
    grep -q 'HTTP 404' "$tmp/commit.err" && return 3
    return 1
  fi
  while :; do
    read -r sha at made p1 p2 more <<<"$line"
    if ! [[ "$sha" =~ ^[0-9a-f]+$ && "$at" =~ ^[0-9]+$ && "$made" =~ ^(github|other)$ && "$p1$p2" =~ ^[0-9a-f]*$ ]]; then
      echo "gh answered with '$line', which is not a commit, its time, who made it and its parents" >"$tmp/commit.err"
      return 1
    fi
    if [ "$made" != github ] || [ -z "$p2" ] || [ -n "$more" ] || [ "$passed" -ge "$OWN_MERGES" ]; then break; fi
    ahead="$(gha_gh api "repos/$repo/compare/HEAD...$p2" --jq '.ahead_by' 2>"$tmp/commit.err" </dev/null)" || return 1
    if ! [[ "$ahead" =~ ^[0-9]+$ ]]; then
      echo "gh answered with '$ahead', which is not a count of commits" >"$tmp/commit.err"
      return 1
    fi
    [ "$ahead" -eq 0 ] || break
    out="${out}SKIP $sha $at"$'\n'
    passed=$((passed + 1))
    line="$(gha_gh api "repos/$repo/git/commits/$p1" --jq "$commit_jq" 2>"$tmp/commit.err" </dev/null)" || return 1
  done
  out="${out}OWN $sha $at"
  while IFS= read -r line; do printf '%s\t%s\n' "$1" "$line"; done <<<"$out" >>"$tmp/own.found"
  printf '%s\n' "$out"
}
how_long_ago() { # how_long_ago <epoch>
  if [ "$now" -ge "$1" ]; then ago $((now - $1)); else echo "just now"; fi
}

# ---- lapsed ----
# See "The issues held only by a lapsed claim" in the header.
SEARCH_LIMIT=300
CLAIM_SENTENCE="Claimed for building by an orchestrating session"
LAPSED_DAYS=7
lapsed_rows() { # lapsed_rows <issue>: from $tmp/live, a LAPSED line for each listed lapsed claim whose branch is up
  local kind t b h s r since lapse rec name what up line
  local -a recs=() prs=()
  while read -r kind t b h s r; do
    [ "$kind" = LIVE ] || continue
    since="$t"
    [[ "$r" =~ ^[0-9]+$ ]] && [ "$r" -gt "$t" ] && since="$r"
    # A claim that still counts holds the issue, so it is not held only by a lapsed one.
    lapse=$((since + STALE_HOURS * 3600))
    [ "$now" -gt "$lapse" ] || return 0
    # Listed only for a claim that names its session and lapsed within LAPSED_DAYS (Dan, 2026-12-07,
    # "Narrow, then wire it"): the older ones, and those that record no session, are left out.
    [ "$s" != - ] || continue
    [ $((now - lapse)) -le $((LAPSED_DAYS * 86400)) ] || continue
    recs+=("$t $b $h $s $r $lapse")
  done <"$tmp/live"
  for rec in "${recs[@]+"${recs[@]}"}"; do
    read -r t b h s r lapse <<<"$rec"
    prs=()
    prs_on "$b" "$tmp/on"
    while read -r line; do prs+=("$line"); done <"$tmp/on"
    up=no
    grep -q -x -F -- "$b" "$tmp/branches" 2>/dev/null && up=yes
    if [ "${#prs[@]}" -gt 0 ]; then
      what="$(pr_words "${prs[@]}") $([ "${#prs[@]}" -eq 1 ] && echo is || echo are) open"
      [ "$up" = yes ] && what="$what and the branch is up"
    elif [ "$up" = yes ]; then
      what="the branch is up"
    else
      continue
    fi
    line="a session on $(mac_name "$h") (session $s) claimed it at $(et_time "$t") on branch $b"
    [[ "$r" =~ ^[0-9]+$ ]] && [ "$r" -gt "$t" ] && line="$line and renewed it at $(et_time "$r")"
    line="$line. It has had no release or renewal for more than $STALE_HOURS hours, and $what."
    name="$(awk -v b="$b" '$1 == "NAME" && $2 == b { print $3 " " $4 }' "$tmp/live")"
    if [ "$name" = "$h $s" ]; then
      line="$line If Dan decides to take it over: claim-issue.sh takeover $repo $1 $b \"<reason>\", then claim again."
    else
      line="$line The branch name is not that claim's, so taking the claim over would not free what is up under it."
    fi
    printf 'LAPSED\t%s\t%s\t%s\t%s\n' "$1" "$b" "$lapse" "$line"
  done
}
if [ "$mode" = lapsed ]; then
  gha_gh issue list --repo "$repo" --state open --search "\"$CLAIM_SENTENCE\" in:comments" --limit "$SEARCH_LIMIT" \
    --json number,comments --jq '.[] | "ISSUE \(.number) \(.comments | length)", '"$markers_jq" \
    >"$tmp/claimed" 2>"$tmp/claimed.err" </dev/null || fail_read "the open issues carrying a claim" "$tmp/claimed.err"
  read_prs
  read_branches
  # "<issue> <comment count>" for each issue found. A line the filter never prints is a read that
  # went wrong, never one to pass over.
  awk '
    /^ISSUE [0-9]+ [0-9]+$/ { n = $2; print n, $3; next }
    n != "" && /^[0-9]+ <!-- orchestrate-/ { next }
    { print "line " NR " is not what the search filter prints: " substr($0, 1, 120) > "/dev/stderr"; exit 1 }
  ' "$tmp/claimed" >"$tmp/found" 2>"$tmp/found.err" || fail_read "the open issues carrying a claim" "$tmp/found.err"
  found="$(wc -l <"$tmp/found" | tr -d ' ')"
  [ "$found" -ge "$SEARCH_LIMIT" ] &&
    printf 'PARTIAL\tthe search for open issues carrying a claim returned %s, the most it asks for, so some may be missing\n' "$found"
  while read -r n count <&3; do
    if [ "$count" -ge 100 ]; then
      issue="$n"
      read_issue || fail_read "issue #$n's comments, more than the search carried" "$tmp/issue.err"
      grep -q '^STATE OPEN$' "$tmp/issue" || continue
    else
      awk -v n="$n" '/^ISSUE / { cur = $2; next } cur == n' "$tmp/claimed" >"$tmp/issue" 2>"$tmp/issue.err" ||
        fail_read "issue #$n's claims out of the search" "$tmp/issue.err"
    fi
    live_claims >"$tmp/live" 2>"$tmp/live.err" || fail_read "the claims on issue #$n" "$tmp/live.err"
    lapsed_rows "$n"
  done 3<"$tmp/found"
  exit 0
fi

read_issue || fail_read "the issue's comments" "$tmp/issue.err"

# take_over_lapsed: ends every claim in named_others, the claims on the branch that name another
# session, once each has lapsed and the branch has had no work of its own inside the window, and
# exits (see "Taking over another session's lapsed claim" in the header).
take_over_lapsed() {
  local rec t h s r since window=$((STALE_HOURS * 3600)) live=no who described="" sessions="" n
  local push_at commit_at recent="" own own_rc chain="" push_read left_at but=""
  local -a prs=()
  for rec in "${named_others[@]}"; do
    read -r t h s r <<<"$rec"
    since="$t"
    who="session $s on $(mac_name "$h"), posted at $(et_time "$t")"
    if [[ "$r" =~ ^[0-9]+$ ]] && [ "$r" -gt "$t" ]; then
      since="$r"
      who="$who and renewed at $(et_time "$r")"
    fi
    # Never "NOT TAKEN OVER", which holds the words a reader looks for to know it was.
    if [ $((now - since)) -le "$window" ]; then
      [ "$live" = yes ] || echo "TAKE OVER REFUSED: $repo#$issue, branch $branch. A claim there by another session still counts, so nothing was posted."
      live=yes
      echo "  the claim by $who, stops counting at $(et_time $((since + window))) unless it is renewed or released, and until then only that session can release it"
    fi
    described="${described:+$described, and by }$who"
    sessions="${sessions:+$sessions and }$s"
  done
  if [ "$live" = yes ]; then
    [ "$others" = yes ] && echo "$others_line"
    exit 1
  fi

  # Whether the branch's work may still be under way: its last own commit and its latest push that
  # added more than a merge passed over (see "A branch's last own work" in the header). A branch
  # that is gone has neither; a read that fails is no answer.
  read_prs
  prs_on "$branch" "$tmp/on"
  while read -r n; do prs+=("$n"); done <"$tmp/on"
  own="$(own_work "$branch")"
  own_rc=$?
  commit_at=""
  left_at=""
  if [ "$own_rc" -eq 0 ]; then
    commit_at="$(awk '$1 == "OWN" { print $3 }' <<<"$own" 2>"$tmp/commit.err")"
    [[ "$commit_at" =~ ^[0-9]+$ ]] ||
      { echo "the branch's last own commit came back as '$own', which holds no time" >>"$tmp/commit.err"; fail_read "the last commit on branch $branch" "$tmp/commit.err"; }
    # The merges passed over, newest first, then the own commit under them.
    chain="$(awk '{ printf "%s ", $2 }' <<<"$own")"
    left_at="$(awk '$1 == "SKIP" { print $3; exit }' <<<"$own")"
  elif [ "$own_rc" -ne 3 ]; then
    fail_read "the last commit on branch $branch" "$tmp/commit.err"
  fi
  gha_gh api "repos/$repo/activity?ref=refs/heads/$branch&per_page=100" \
    --jq '.[] | select(.activity_type == "push" or .activity_type == "force_push" or .activity_type == "branch_creation") | "\(.timestamp | fromdateiso8601) \(.activity_type) \(.before) \(.after)"' \
    >"$tmp/pushes" 2>"$tmp/push.err" </dev/null || fail_read "the pushes to branch $branch" "$tmp/push.err"
  # "<newest push that counts, or -> <newest push left out, or ->". A push is left out when its head
  # is a merge passed over and what it stood on is further down the chain.
  push_read="$(awk -v chain="$chain" '
    BEGIN { own = split(chain, c, " "); for (i = 1; i <= own; i++) pos[c[i]] = i }
    NF != 4 || $1 !~ /^[0-9]+$/ { bad = 1; exit }
    $2 == "push" && ($4 in pos) && pos[$4] < own && ($3 in pos) && pos[$3] > pos[$4] { if (!l || $1 > lm) { lm = $1; l = 1 }; next }
    !f || $1 > m { m = $1; f = 1 }
    END { if (bad) exit 1; print (f ? m : "-"), (l ? lm : "-") }' "$tmp/pushes" 2>"$tmp/push.err")" ||
    { echo "gh answered with a push that is not a time, a kind and two commits: $(head -c 200 "$tmp/pushes" | tr '\n' ' ')" >>"$tmp/push.err"; fail_read "the pushes to branch $branch" "$tmp/push.err"; }
  push_at="${push_read%% *}"
  [ "$push_at" = "-" ] && push_at=""
  [[ "${push_read##* }" =~ ^[0-9]+$ ]] && { [ -z "$left_at" ] || [ "${push_read##* }" -gt "$left_at" ]; } && left_at="${push_read##* }"
  [ -z "$push_at" ] || [[ "$push_at" =~ ^[0-9]+$ ]] ||
    { echo "the pushes came back as '$push_read', which holds no time" >"$tmp/push.err"; fail_read "the pushes to branch $branch" "$tmp/push.err"; }
  if [ -n "$push_at" ] && [ $((now - push_at)) -le "$window" ]; then
    recent="its last push $(ago $((now > push_at ? now - push_at : 0)))"
  fi
  if [ -n "$commit_at" ] && [ $((now - commit_at)) -le "$window" ]; then
    recent="${recent:+$recent and }its last commit $(ago $((now > commit_at ? now - commit_at : 0)))"
  fi
  if [ -n "$recent" ]; then
    echo "TAKE OVER REFUSED: $repo#$issue, branch $branch. The claim there lapsed, but the branch had $recent, inside the last $STALE_HOURS hours, so its work may still be under way. Nothing posted."
    exit 1
  fi
  # What was left out is said wherever "no push in that time" is, or the sentence is untrue.
  if [ -n "$left_at" ] && [ $((now - left_at)) -le "$window" ]; then
    but=", other than GitHub's update of the branch from the default branch"
  fi

  {
    echo "Released by a session on $(mac_name "$host") at $(et_time "$now"), taking over from another session ($reason). The claim on branch \`$branch\` by $described, had no release or renewal for more than $STALE_HOURS hours, and the branch had no push in that time$but. It is ended by session $session, which takes over the work on the branch$([ "${#prs[@]}" -gt 0 ] && echo " and its $(pr_words "${prs[@]}")") and claims this issue in its own name before it carries on."
    echo ""
    for rec in "${named_others[@]}"; do
      read -r t h s r <<<"$rec"
      echo "<!-- orchestrate-release branch=$branch host=$h,session=$s -->"
      echo "<!-- orchestrate-takeover branch=$branch host=$host,session=$session from=$h,session=$s -->"
    done
  } >"$tmp/release"
  if ! post "$tmp/release"; then
    echo "COULD NOT TAKE OVER: the take over was not posted on $repo#$issue, so the claim still stands and no pull request was told."
    sed 's/^/  /' "$tmp/post.err"
    exit 2
  fi
  echo "TAKEN OVER: $repo#$issue, branch $branch. The claim by $described, had no release or renewal for more than $STALE_HOURS hours and the branch no push or commit in that time$but. It is ended, and the comment names this session as the one that took it over."
  if [ "$name_holder" = "$host $session" ]; then
    echo "  The branch name was this session's already, by a claim of its own, and still is."
  elif printf '%s\n' "${named_others[@]}" | awk -v w="$name_holder" '$2 " " $3 == w { f = 1 } END { exit !f }'; then
    echo "  The branch name was that claim's, so a claim this session posts on that branch next counts the branch and its pull request as its own. Claim again."
  else
    echo "  The branch name was not that claim's to pass on (it was posted under another live claim, or a later claim took the name), so a pull request or a branch already up under that name still holds."
  fi
  {
    echo "Taken over for #$issue ($reason). The claim on this branch by session $sessions had no release or renewal for more than $STALE_HOURS hours, and the branch had no push in that time$but. Session $session on $(mac_name "$host") took the claim over at $(et_time "$now") and carries on the work here."
  } >"$tmp/note"
  for n in "${prs[@]+"${prs[@]}"}"; do
    if gh pr comment "$n" --repo "$repo" --body-file "$tmp/note" >/dev/null 2>"$tmp/note.err" </dev/null; then
      echo "  a note saying so was posted on pull request #$n"
    else
      echo "  the note on pull request #$n could not be posted, so it does not say the claim was taken over:"
      sed 's/^/    /' "$tmp/note.err"
    fi
  done
  exit 0
}

# ---- release and takeover ----
# release ends this session's claim on the branch and no other: never another session's, which
# only that session can release, and never one from this Mac that names no session, which nothing
# says is this session's. takeover ends a claim from this Mac on the branch that names no session,
# and posts nothing unless there is one. Its comment names this session, so a claim of this
# session's own on that branch ends with it, which the answer says (see "Which session a claim
# belongs to" in the header). With no such claim there, it ends another session's claim on the
# branch only once it has lapsed, in take_over_lapsed.
if [ "$mode" = release ] || [ "$mode" = takeover ]; then
  ours=no
  unnamed=no
  others=no
  name_held_by="" # whose the branch name is: "unnamed" (a claim from this Mac with no session), "ours", or neither
  name_holder=""  # "<host> <session>" of whoever the branch name is, from either Mac
  named_others=() # "<posted> <host> <session> <renewed>" of each claim on the branch naming another session, from either Mac
  live_claims >"$tmp/live" 2>"$tmp/live.err" || fail_read "the claims on the issue" "$tmp/live.err"
  while read -r kind t b h s renewal; do
    if [ "$kind" = NAME ]; then # NAME <branch> <host> <session>, read here as t, b and h
      [ "$t" = "$branch" ] && name_holder="$b $h"
      if [ "$t" = "$branch" ] && [ "$b" = "$host" ]; then
        [ "$h" = - ] && name_held_by=unnamed
        [ "$h" = "$session" ] && name_held_by=ours
      fi
      continue
    fi
    [ "$kind" = LIVE ] && [ "$b" = "$branch" ] || continue
    if [ "$h" != "$host" ]; then
      [ "$s" = - ] || named_others+=("$t $h $s $renewal")
      continue
    fi
    case "$s" in
      "$session") ours=yes ;;
      -) unnamed=yes ;;
      *) others=yes; named_others+=("$t $h $s $renewal") ;;
    esac
  done <"$tmp/live"
  others_line="  another session on $(mac_name "$host") holds a claim on that branch, and only that session can release it"
  takeover_cmd="claim-issue.sh takeover $repo $issue $branch \"<reason>\""

  if [ "$mode" = takeover ]; then
    # Another session's claim, and none from this Mac that records no session, which is taken over
    # as it always was.
    [ "$unnamed" = no ] && [ "${#named_others[@]}" -gt 0 ] && take_over_lapsed
    if [ "$unnamed" = no ]; then
      echo "NOTHING TO TAKE OVER: $repo#$issue has no live claim from $(mac_name "$host") on branch $branch that records no session. Nothing posted."
      [ "$others" = yes ] && echo "$others_line"
      [ "$ours" = yes ] && echo "  this session's own claim on that branch names it and still stands: release ends it"
      exit 1
    fi
    takeover_body "$reason" "$tmp/release"
    if ! post "$tmp/release"; then
      echo "COULD NOT TAKE OVER: the take over was not posted on $repo#$issue, so the claim still stands."
      sed 's/^/  /' "$tmp/post.err"
      exit 2
    fi
    echo "TAKEN OVER: $repo#$issue, branch $branch. The claim had no session recorded; it is ended, and the comment names this session as the one that took it over."
    case "$name_held_by" in
      unnamed) echo "  The branch name was that claim's, so a claim this session posts on that branch next counts the branch and its pull request as its own. Claim again." ;;
      ours) echo "  The branch name was this session's already, by a claim of its own, and still is." ;;
      *) echo "  The branch name was not that claim's to pass on (it was posted under another live claim, or a later claim took the name), so a pull request or a branch already up under that name still holds." ;;
    esac
    [ "$ours" = yes ] && echo "  this session's own claim on that branch ended with it: the comment that names this session ends both"
    exit 0
  fi

  if [ "$ours" = no ] && [ "$unnamed" = yes ]; then
    echo "NOT RELEASED: the claim on $repo#$issue from $(mac_name "$host") on branch $branch records no session, so nothing says it is this session's own. Nothing posted, and that claim still stands."
    echo "  only if that claim is this session's own, posted before claims named their session, run: $takeover_cmd"
    [ "$others" = yes ] && echo "$others_line"
    exit 1
  fi
  if [ "$ours" = no ]; then
    echo "NOTHING TO RELEASE: $repo#$issue has no live claim of this session's from $(mac_name "$host") on branch $branch. Nothing posted."
    [ "$others" = yes ] && echo "$others_line"
    exit 0
  fi
  release_body "$reason" "$tmp/release"
  if ! post "$tmp/release"; then
    echo "COULD NOT RELEASE: the release was not posted on $repo#$issue, so the claim still stands."
    sed 's/^/  /' "$tmp/post.err"
    exit 2
  fi
  echo "RELEASED: $repo#$issue, branch $branch."
  [ "$unnamed" = yes ] && echo "  a claim on that branch that records no session still stands, and this release did not end it; only if it is this session's own, run: $takeover_cmd"
  exit 0
fi

# ---- claim and check: the other two reads ----
read_prs
read_branches

# gh answering is half of a read. Each tool that then reads what gh returned (sed, awk, cut, cat,
# grep below) has its own exit status checked, because a tool that fails leaves its answer empty and
# an empty answer reads as nobody holding the issue (claude-config#3788).
state="$(sed -n 's/^STATE //p' "$tmp/issue" 2>"$tmp/state.err")" || fail_read "the issue's state" "$tmp/state.err"
if [ "$state" != OPEN ]; then
  echo "CLOSED: $repo#$issue is $state. Do not start it."
  exit 1
fi

judge_claims || fail_read "the claims on the issue" "$tmp/live.err"

# Which issues a branch's name names is read by the one shared reader, mod-kit's issuesOfBranch
# through hooks/lib/branch-issues.mjs, never a pattern kept here (claude-config#1475): an agent
# worktree's random id and a branch on two issues are where hand written readings drifted.
{ cut -f 2 "$tmp/prs" && cat "$tmp/branches"; } >"$tmp/names" 2>"$tmp/names.err" ||
  fail_read "the branch names of the pull requests and the remote" "$tmp/names.err"
if ! node --experimental-strip-types --no-warnings "$BRANCH_READER" <"$tmp/names" >"$tmp/named.json" 2>"$tmp/named.err" ||
  ! jq -r --argjson n "$issue" 'to_entries[] | select(any(.value[]; . == $n)) | .key' \
    "$tmp/named.json" >"$tmp/naming" 2>>"$tmp/named.err"; then
  fail_read "which issues the remote branches name" "$tmp/named.err"
fi
names_it() { # names_it <branch>: grep's 1 is no match, and anything above it is a read that failed
  local found=0
  grep -q -x -F -- "$1" "$tmp/naming" 2>"$tmp/naming.err" || found=$?
  [ "$found" -le 1 ] || fail_read "which branches name the issue" "$tmp/naming.err"
  return "$found"
}

# A pull request holds the issue only when it is built for it (claude-config#3788): its branch or
# its title names the issue, or its body names it straight after one of the words in built_re. Any
# other mention of the number is printed as a note and holds nothing. Until 2026-11-26 every mention
# held, and three priority p1 issues could not be started because pull requests built for other
# issues named them as related or left over work.
# The words were measured on 2026-11-26 from the repository's 68 open and 300 most recently merged
# pull requests: "Closes" (258 lines), "Part of" (132) and "Refs" (9, the word used here for a pull
# request built for an issue it will not close) were the only ones that named what a pull request
# was built for. GitHub's other closing keywords are held as well. The issue may be written #N,
# owner/repo#N or repo#N; another repository's issue of the same number is a mention.
ref_re="#${issue}([^0-9]|$)"
this_repo="${repo//./[.]}"
built_re="(^|[^a-z0-9_])(close[sd]?|fix(e[sd])?|resolve[sd]?|part of|refs):? (${this_repo}|${this_repo#*/})?#${issue}([^0-9]|$)"
built_for() { # built_for <body>: does the body say its pull request is built for the issue?
  local found=1
  shopt -s nocasematch
  [[ "$1" =~ $built_re ]] && found=0
  shopt -u nocasematch
  return "$found"
}
# How long ago a branch's last own commit was (own_work), said beside each pull request or branch
# that holds the issue, so a reader can tell a hold left behind from one in hand. A merge passed
# over on the way to it is named with its own age, so the line never reads as the branch's newest
# commit when it is not. The hold stands either way, so a read that fails says the time is unknown
# and changes nothing else. The commit's own time is read, which is when it was made: a commit
# pushed long after it was made reads older than its push.
last_commit() { # last_commit <branch>: ", last commit <age>" for appending to a hold
  local own at passed why note=""
  if own="$(own_work "$1")" && at="$(awk '$1 == "OWN" { print $3 }' <<<"$own" 2>"$tmp/commit.err")" &&
    [[ "$at" =~ ^[0-9]+$ ]]; then
    passed="$(awk '$1 == "SKIP" { print $3; exit }' <<<"$own")"
    if [[ "$passed" =~ ^[0-9]+$ ]]; then
      note=" (GitHub's update of the branch from the default branch, $(how_long_ago "$passed"), is not counted)"
    fi
    echo ", last commit $(how_long_ago "$at")$note"
  else
    why="$(head -c 200 "$tmp/commit.err" | tr '\n' ' ')"
    echo ", last commit time could not be read (${why:-gh gave no time})"
  fi
}
# A pull request or a remote branch under the very name being claimed is this session's only when
# its own claim accounts for it (name_is_ours, see "Whose a branch is" in the header). Then it is
# said as a note. Otherwise it holds, whether or not the name carries the issue's number: a name
# already on GitHub that this session did not make is no name to start a builder on
# (claude-config#3804; until then both were passed over as the caller's own, whoever made them).
own_note="this session's own, by its claim on the issue"
not_ours="the branch name being claimed, which no claim of this session's accounts for"
notes=()
while IFS=$'\t' read -r n head title body; do
  [ -n "$n" ] || continue
  if [ "$head" = "$branch" ]; then
    if [ "$name_is_ours" = yes ]; then
      notes+=("$own_note: pull request #$n ($head)")
    else
      blocking+=("pull request: #$n ($head) $title ($not_ours)$(last_commit "$head")")
    fi
    continue
  fi
  # What is up under another branch of this session's claim is its own too. A branch joins the
  # claim only by a claim call of its own, never by its name or by what its pull request says.
  if in_own_claim "$head"; then
    notes+=("$own_note: pull request #$n ($head)")
    continue
  fi
  if names_it "$head" || [[ "$title" =~ $ref_re ]] || built_for "$body"; then
    blocking+=("pull request: #$n ($head) $title$(last_commit "$head")")
  elif [[ "$body" =~ $ref_re ]]; then
    notes+=("mentioned, not held: pull request #$n ($head) names #$issue without being built for it: $title")
  fi
done <"$tmp/prs"
while IFS= read -r b; do
  [ -n "$b" ] || continue
  if [ "$b" = "$branch" ]; then
    if [ "$name_is_ours" = yes ]; then
      notes+=("$own_note: remote branch $b")
    else
      blocking+=("remote branch: $b ($not_ours)$(last_commit "$b")")
    fi
    continue
  fi
  if in_own_claim "$b"; then
    notes+=("$own_note: remote branch $b")
    continue
  fi
  names_it "$b" && blocking+=("remote branch: $b$(last_commit "$b")")
done <"$tmp/branches"

print_list() { local l; for l in "$@"; do echo "  $l"; done; }
# What was seen and does not hold the issue, printed under every outcome: stale claims, the pull
# requests that only mention it, what is up on GitHub under this session's own claim, and the other
# branches that claim covers.
print_unheld() {
  local b
  print_list "${stale[@]+"${stale[@]}"}"
  print_list "${notes[@]+"${notes[@]}"}"
  for b in "${also[@]+"${also[@]}"}"; do echo "  this session's own claim on the issue also covers branch $b"; done
}
# Under a held outcome: how to take over a claim from this Mac that names no session, which only
# the session that posted it before claims named their session can know to be its own.
print_takeover() {
  local b
  for b in "${takeover[@]+"${takeover[@]}"}"; do
    echo "  only if the claim on branch $b with no session recorded is this session's own, posted before claims named their session, take it over on purpose: claim-issue.sh takeover $repo $issue $b \"<reason>\", then claim again (a plain release leaves it standing)"
  done
}

if [ "${#blocking[@]}" -gt 0 ]; then
  echo "HELD: $repo#$issue is held by another session, so do not start it."
  print_list "${blocking[@]}"
  print_takeover
  print_unheld
  exit 1
fi

# renew: edits this session's latest claim comment on the branch to carry a renewal line stamped now
# (see "Telling a live claim from one left behind" in the header), replacing any earlier renewal, and
# posts nothing. Returns non zero, with the reason in $tmp/renew.err, when the comment was not edited.
renewed_marker="<!-- orchestrate-renewed branch=$branch host=$host,session=$session at=$now -->"
renew() {
  local id marker_json
  marker_json="$(printf '%s' "$claim_marker" | jq -R . 2>"$tmp/renew.err")" || return 1
  gha_gh api --paginate "repos/$repo/issues/$issue/comments?per_page=100" \
    --jq ".[] | select(.body | contains($marker_json)) | .id" >"$tmp/ids" 2>"$tmp/renew.err" || return 1
  id="$(tail -n 1 "$tmp/ids")"
  if ! [[ "$id" =~ ^[0-9]+$ ]]; then
    echo "no comment carrying this session's claim on branch $branch was found" >"$tmp/renew.err"
    return 1
  fi
  # A body edited on github.com comes back with CRLF line ends, which the issue read strips too.
  gha_gh api "repos/$repo/issues/comments/$id" --jq '.body | gsub("\r"; "")' >"$tmp/body" 2>"$tmp/renew.err" || return 1
  # Never edit a comment that is not this session's claim, whatever the filter matched.
  grep -q -x -F -- "$claim_marker" "$tmp/body" ||
    { echo "comment $id does not carry this session's claim marker as a line of its own" >"$tmp/renew.err"; return 1; }
  # The body less any earlier renewal and its trailing blank lines, then this renewal.
  awk '!/^Renewed by the same session / && !/^<!-- orchestrate-renewed / { lines[++n] = $0 }
    END { while (n > 0 && lines[n] == "") n--; for (i = 1; i <= n; i++) print lines[i] }' "$tmp/body" >"$tmp/renewed" 2>"$tmp/renew.err" || return 1
  {
    echo ""
    echo "Renewed by the same session on $(mac_name "$host") at $(et_time "$now"): the claim counts from then and stops counting $STALE_HOURS hours later unless renewed or released.$([ "${#also[@]}" -gt 0 ] && echo " This session's claim on this issue covers branches $(claim_branches comment).")"
    echo ""
    echo "$renewed_marker"
  } >>"$tmp/renewed"
  jq -Rs '{body: .}' "$tmp/renewed" >"$tmp/renewed.json" 2>"$tmp/renew.err" || return 1
  gh api -X PATCH "repos/$repo/issues/comments/$id" --input "$tmp/renewed.json" --jq .body >"$tmp/stored" 2>"$tmp/renew.err" || return 1
  # What GitHub answered is the comment as it now stands, so the renewal is only done if it is there.
  grep -q -x -F -- "$renewed_marker" "$tmp/stored" ||
    { echo "GitHub answered the edit with a comment that does not carry the renewal" >"$tmp/renew.err"; return 1; }
}

if [ "$first_holder" = ours ]; then
  if [ "$mode" = claim ]; then
    if renew; then
      echo "ALREADY CLAIMED: RENEWED: $repo#$issue carries this session's claim on branch $branch, which now counts from $(et_time "$now") and holds for $STALE_HOURS hours from then. The claim comment was edited; nothing new posted."
    else
      echo "ALREADY CLAIMED, NOT RENEWED: $repo#$issue carries this session's claim on branch $branch, but it could not be renewed, so it still counts from $(et_time "$own_since") and stops counting at $(et_time $((own_since + STALE_HOURS * 3600))). Nothing posted. Run claim again to renew it."
      sed 's/^/  /' "$tmp/renew.err"
    fi
  else
    echo "ALREADY CLAIMED: $repo#$issue already carries this session's claim on branch $branch. Nothing posted."
  fi
  print_unheld
  exit 0
fi

if [ "$mode" = check ]; then
  echo "FREE: nothing holds $repo#$issue. Nothing posted."
  print_unheld
  [ "${#also[@]}" -gt 0 ] && echo "  branch $branch is not in that claim until a claim call adds it"
  exit 0
fi

# ---- post the claim, then read it back ----
# A branch added to a claim this session already holds on the issue gets a comment and a marker of
# its own, which says every branch the claim then covers (see "More than one branch in a claim").
{
  echo "Claimed for building by an orchestrating session on $(mac_name "$host") at $(et_time "$now"), on branch \`$branch\`. Another session should not start on this issue while the claim stands. If the work is dropped or handed back unfinished, a release is posted here; a claim with no release stops counting after $STALE_HOURS hours."
  if [ "${#also[@]}" -gt 0 ]; then
    echo ""
    echo "This branch is added to the claim the same session already holds on this issue, which now covers branches $(claim_branches comment). Each branch is released by itself."
  fi
  echo ""
  if [ -n "$ref" ]; then
    echo "To reach the session holding this claim, message the session ListAgents shows with the ref \`[$ref]\`. Sessions on $(mac_name "$host") see it listed; elsewhere it is listed only while the session is on Remote Control. Where no row carries that ref, comment on this issue instead."
  else
    echo "This claim carries no ListAgents ref, so the session holding it cannot be found to message: to reach it, comment on this issue."
  fi
  echo ""
  echo "$claim_marker"
  [ -z "$ref" ] || echo "<!-- orchestrate-reach branch=$branch host=$host,session=$session ref=$ref -->"
} >"$tmp/claim"
# A post that errored (a timeout, a 5xx) may still have landed, and GitHub's read path can lag its
# write, so the issue is read back after a pause, up to READBACK_TRIES times, whatever the post said.
posted=yes
post "$tmp/claim" || posted=no
attempt=0
first_holder=""
while [ "$attempt" -lt "$READBACK_TRIES" ]; do
  attempt=$((attempt + 1))
  sleep "$READBACK_WAIT"
  : >"$tmp/live.err"
  if ! read_issue own-claim || ! judge_claims; then
    first_holder=""
  fi
  [ -n "$first_holder" ] && break
done
release_cmd="claim-issue.sh release $repo $issue $branch \"<reason>\""
case "$first_holder" in
  ours)
    echo "CLAIMED: $repo#$issue for branch $branch, from $(mac_name "$host") at $(et_time "$now"). Start the builder."
    if [ "${#also[@]}" -gt 0 ]; then
      echo "  added to this session's claim on the issue, which now covers branches $(claim_branches)"
      also=() # said in the line above
    fi
    print_unheld
    exit 0 ;;
  other)
    release_body "another session claimed it first" "$tmp/release"
    post "$tmp/release" || echo "  (the release of this session's claim could not be posted either; post it with the release command)"
    echo "HELD: another session claimed $repo#$issue a moment before this one, so this claim was released. Do not start it."
    print_list "${blocking[@]}"
    print_unheld
    exit 1 ;;
  *)
    if [ "$posted" = no ]; then
      echo "COULD NOT CHECK: posting the claim on $repo#$issue failed, and no claim of this session's could be read back. Do not start it. A claim may still have landed: run $release_cmd so it does not block the next session."
      sed 's/^/  /' "$tmp/post.err"
    else
      echo "COULD NOT CHECK: the claim was posted on $repo#$issue but could not be seen on reading it back $READBACK_TRIES times. Do not start it, and run $release_cmd so it does not block the next session."
      [ -s "$tmp/issue.err" ] && sed 's/^/  /' "$tmp/issue.err"
      [ -s "$tmp/live.err" ] && sed 's/^/  /' "$tmp/live.err"
    fi
    exit 2 ;;
esac
