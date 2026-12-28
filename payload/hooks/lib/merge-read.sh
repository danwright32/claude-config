#!/usr/bin/env bash
#
# merge-read.sh: what GitHub says about a pull request, for the merge gates and the merge helper.
#
# Source it; it defines the functions below and the exit codes they return, and runs nothing.
# lib/merge-target.sh, which reads a command, sources it, so every caller of that file has these
# too. lib/merge-when-ready.sh sources this file alone: it reads a pull request and never a
# command, and the Slack drafts gate walks every file a script sources before the script may run,
# inside a budget, so what the helper sources is held to what it uses
# (test-slack-drafts-only-gate.sh holds the walk of the helper to a number of steps).
#
#   mt_review_allowed
#                    what the push and merge gates print when the lessons review allows
#   mt_remote_slug   owner/name from the git remote, read from the CURRENT
#                      directory, so callers cd first
#   mt_pr_view       the pull request's fields, from whichever logged-in
#                      account can actually see the repo, proved to be about
#                      the repo the remote names
#   mt_gh_transient  whether a failed gh read is worth asking again: the
#                      transport or GitHub's own server failed, rather than
#                      GitHub answering no
#   mt_gh_network_fault  whether gh's error names the network between this Mac
#                      and GitHub failing, the one list of those shapes (#1735)
#   mt_gh_read_class the one reading of a failed gh read every reader returns
#                      through: transient, GitHub refusing the sign in (a 401
#                      with no token, MT_SIGNIN_RC, #1615), the network to
#                      GitHub failing (MT_CONNECT_RC, #1675, #1735), or an answer
#                      to believe
#   mt_retry_read    asks a read again while it fails transiently, its sign in
#                      is refused, or the network to GitHub failed, through an
#                      injected sleep, and never on a refusal (#1081, #1615,
#                      #1675); mt_signin_said says a sign in that stayed refused,
#                      mt_connect_said a connection that kept failing, and
#                      mt_unanswered_said either, for a caller holding a code
#   mt_signin_record each refused sign in written to this Mac's ledger, counted
#                      across runs, and mt_signin_trend the sentence once the
#                      last day holds enough of them (#1626)
#   mt_gate_read_budget
#                    a merge gate's read budget, longer when merge-when-ready.sh
#                      asks the gate under no harness timeout (#1615)
#   mt_view_class    whether an mt_pr_view answer was found, refused, or a
#                      transient failure worth asking again
#   mt_check_verdicts
#                    one verdict per check of a pull request's rollup, from its
#                      newest run (#382), for block-red-merge.sh and the helper (#4604)
#   mt_skipped_said  the workflows every one of whose jobs was skipped on the head,
#                      which tested nothing, said with their jobs (#5018)
#   mt_unfinished_runs
#                    the workflow runs GitHub has created for a commit that have
#                      not finished, whose checks may not have registered yet (#1087)
#   mt_remote_path   whether a repository on GitHub holds a path, for a merge
#                      naming a repository that is not the checkout it runs in, as
#                      a reader mt_retry_read can ask again (#1096)
#   mt_api_read      one gh api read, as the account given, classed as every read is

# Its own folder by parameter expansion, never dirname (claude-config#1104, test-lib-self-locate.sh).
_MR_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MR_LIB" != "${BASH_SOURCE[0]}" ] || _MR_LIB=.
_MR_LIB="$(cd "${_MR_LIB:-/}" && pwd)"
# The one test of a whole number above zero (claude-config#1948). Missing, this file does not load.
# shellcheck source=whole-number.sh
{ . "$_MR_LIB/whole-number.sh" && declare -F whole_above_zero >/dev/null; } || return 1

# What the push and merge gates print when the lessons review ALLOWS (claude-config#1356, #1924). A
# PreToolUse hook's plain stdout on an allow is shown to neither the session nor Dan, so every allow
# is handed over as JSON: the session reads it as additionalContext and Dan sees it as a
# systemMessage. It decides nothing about the command (no permissionDecision), so the other hooks
# and Dan's own confirmation still apply.
#
# Every allow, not only one carrying minor findings, which until #1924 was the only one handed over
# while the rest were printed plain, to the debug log. That choice was reversed rather than kept,
# because the other allows carry words meant to be read: one says its findings each repeat an
# answered one and lists them "so an answer that no longer holds can still be acted on", one says
# the findings were already read by a key, and the clean one, "finished with 0 findings", is the only
# thing that tells a review that ran and passed from a gate that never ran (L98). They come once per
# gated push or merge, not once per prompt, so they are not the noise L36 warns of.
# The JSON is built by lib/hook-notice.sh, which needs neither jq nor python3 (#1906). It used to
# fall back to stderr with exit 1 without them, and the gates calling this carry onFailure block,
# which refuses the call on exit 1. Exits the hook, 0.
mt_review_allowed() {   # $1 = the gate's name, $2 = the review's verdict
  local text="$1: $2"
  # The object alone, with nothing on stderr: the verdict is the whole of what it says.
  if . "$_MR_LIB/hook-notice.sh" 2>/dev/null; then
    hook_notice_json "$text" PreToolUse
  else
    printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${text//[^A-Za-z0-9 .,:;()\/_=+#-]/}"
  fi
  exit 0
}

# owner/name from the git remote of the CURRENT directory.
#
# The identity comes from the remote, not from gh, because a check whose two
# sides come from one lookup can only confirm that lookup is self-consistent,
# never that it is correct (L70).
mt_remote_slug() {
  git config --get remote.origin.url 2>/dev/null \
    | sed -E 's#^git@github\.com:##; s#^https://github\.com/##; s#\.git$##'
}

# An answer is usable when it is non-empty AND names the repo the remote names.
# With no parseable remote there is nothing to compare against, so the identity
# half is skipped rather than failing every repo that has no GitHub origin.
mt_usable_answer() {  # $1 = json, $2 = remote slug
  [ -n "$1" ] || return 1
  [ -n "$2" ] || return 0
  local url; url=$(printf '%s' "$1" | jq -r '.url // ""' 2>/dev/null)
  [ -n "$url" ] || return 0
  # GitHub names are case insensitive, and a slug typed with --repo keeps whatever case it was
  # typed in while gh answers with the canonical one, so both sides are compared in lower case.
  url=$(printf '%s' "$url" | tr '[:upper:]' '[:lower:]')
  case "$url" in
    "https://github.com/$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')/pull/"*) return 0 ;;
    *) return 1 ;;
  esac
}

# The pull request's fields, as JSON, or empty.
#
# The account gh has ACTIVE cannot necessarily see this repo. Dan runs concurrent
# sessions under different GitHub accounts, and a repo owned by one 404s under
# the other: gh then returns nothing, which is indistinguishable from a pull
# request that does not exist. Measured 2026-08-30 on nursedexapp/nursedex, where
# it blocked every merge.
#
# So: try the active account, then each other logged-in account, scoping the
# token PER CALL. Never `gh auth switch`, which changes the shared keyring's
# active account and would break whatever other session is using it.
#
# Answers with an ENVELOPE rather than the bare view, and with a global:
#
#   {"found":true,"view":{...}}
#   {"found":false,"wrongRepo":"https://github.com/someone/else/pull/7"}
#
# because callers read this through a command substitution, which runs it in a
# subshell, so anything it assigns to a variable is discarded on the way out. The
# first version set a global here and the caller always saw it empty: an answer
# about the WRONG repo was reported as gh having said nothing at all, which is a
# different fault with a different remedy (L11). Its own test caught that.
#
# wrongRepo lets a caller tell "gh said nothing" from "gh answered about
# something else" and refuse each in its own words.
#
# And "gh said nothing" is itself two causes (claude-config#463). notFound is true
# when every attempt was answered with gh's own not found (no such pull request,
# no such repository, a 404): the pull request is not there to judge. An answer that
# proves the account could see the repository ends the walk there (#1173). Anything
# else, a network or auth failure, leaves notFound false and puts gh's first
# line in `error`, because that is "could not confirm", a different fault with a
# different remedy (L11). A found answer carries `account`, empty for the active
# one, so a caller that must ask GitHub more about the same repository asks as
# the account that could see it.
#
# $4 is the repository the merge names with --repo, passed to gh the same way,
# so the question is about the repository the merge is about.
mt_pr_view() {  # $1 = pr number or empty, $2 = --json field list, $3 = remote slug, $4 = --repo value or empty
  local pr="$1" fields="$2" slug="$3" repo="${4:-}" answer account token wrong="" errf err
  local notfound=0 other="" other_account=""
  local -a args=(pr view)
  [ -n "$pr" ] && args+=("$pr")
  [ -n "$repo" ] && args+=(--repo "$repo")
  args+=(--json "$fields")
  errf=$(mktemp "${TMPDIR:-/tmp}/mt-pr-view.XXXXXX" 2>/dev/null) || errf=""

  # The empty first entry is the ACTIVE account, asked with no token of our own. The other
  # accounts are listed only once it has failed (claude-config#1014): `gh auth status` checks every
  # logged in account's token with a request of its own, and merge-when-ready.sh reads the pull
  # request every minute, so listing them up front spent those requests on every look for nothing.
  # The second entry stands for that list, read when the loop reaches it, which only a failed
  # answer from the active account lets it do (a usable one returns from inside the loop).
  # Walked by index and only ever appended to, never sliced, so no expansion of an empty array is
  # reached under set -u on macOS bash 3.2 (L486).
  local -a queue=("" "@others")
  local qi=0
  while [ "$qi" -lt "${#queue[@]}" ]; do
    account="${queue[$qi]}"; qi=$((qi + 1))
    if [ "$account" = "@others" ]; then
      # shellcheck disable=SC2207
      queue+=($(gh auth status 2>/dev/null | grep -oE 'account [A-Za-z0-9_.-]+' | awk '{print $2}' | sort -u))
      continue
    fi
    if [ -z "$account" ]; then
      answer=$(gh "${args[@]}" 2>"${errf:-/dev/null}")
    else
      token=$(gh auth token -u "$account" 2>/dev/null) || continue
      [ -n "$token" ] || continue
      answer=$(GH_TOKEN="$token" gh "${args[@]}" 2>"${errf:-/dev/null}")
    fi
    if mt_usable_answer "$answer" "$slug"; then
      [ -n "$errf" ] && rm -f "$errf"
      printf '%s' "$answer" | jq -c --arg account "$account" '{found: true, view: ., account: $account}'
      return 0
    fi
    if [ -n "$answer" ]; then
      [ -z "$wrong" ] && wrong=$(printf '%s' "$answer" | jq -r '.url // ""' 2>/dev/null)
      continue
    fi
    err=""
    [ -n "$errf" ] && err=$(awk 'NF { print; exit }' "$errf")
    # Not found comes in two kinds (claude-config#1173). "no pull requests found" and "Could not
    # resolve to a PullRequest" are answers GitHub gives only about a repository this account CAN
    # see, and every account that can see a repository sees the same pull requests, so they are
    # final: asking the others cost a token check per account and about 2 s per read (8 samples,
    # 2026-10-13), on every lessons review started before its branch has a pull request. "Could not
    # resolve to a Repository" and a 404 are what a repository only another account can see looks
    # like, which is the case the walk exists for, so those go on to the next account.
    case "$err" in
      *"Could not resolve to a PullRequest"*|*"no pull requests found"*)
        notfound=1; break ;;
      *"Could not resolve to a Repository"*|*"HTTP 404"*)
        notfound=1 ;;
      *) [ -z "$other" ] && { other="${err:-gh printed nothing}"; other_account="$account"; } ;;
    esac
  done
  [ -n "$errf" ] && rm -f "$errf"

  # errorAccount is the account `error` came from, empty for the active one, so a reader told the sign
  # in was refused can read that account's token again (claude-config#1615).
  local nf=false
  [ "$notfound" = 1 ] && [ -z "$other" ] && [ -z "$wrong" ] && nf=true
  jq -nc --arg wrong "$wrong" --argjson nf "$nf" --arg error "$other" --arg ea "$other_account" \
    '{found: false, wrongRepo: $wrong, notFound: $nf, error: $error, errorAccount: $ea}'
  return 1
}

# Is this failed gh read worth asking again? Returns 0 when its error text names a
# network fault (mt_gh_network_fault: a dial, a lookup, a handshake, a reset or a
# connection cut short), a request GitHub took and did not answer in time, or
# GitHub's own server failing (HTTP 5xx, GraphQL's "Something went wrong"), and 1
# for everything else (claude-config#1061).
#
# It reads gh's error text because that is all gh gives: `gh api` and `gh pr view`
# exit 1 for a 404 and for a dropped connection alike, and a transport fault has
# no HTTP status at all. So this is the ONE place that reading happens (L35), and
# it is an allow list: an answer GitHub actually gave (a 404, a 401, a pull
# request that is not mergeable) and any error it does not recognise, an empty one
# included, are believed the first time. Asking again cannot turn a refusal into a
# yes, and retrying the unknown would hide a new fault behind a minute of waiting.
# A rate limit answer is not transient here (asking again in seconds is what it forbids): it is read
# by lib/gh-poll.sh's ghp_rate_limited, and a loop that follows that policy pauses for it instead
# (claude-config#1482).
mt_gh_transient() {  # $1 = the error text gh printed
  local t
  mt_gh_network_fault "${1:-}" && return 0
  mt_gh_went_wrong "${1:-}" && return 0
  t=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
  [ -n "$t" ] || return 1
  case "$t" in
    *"timed out"*|*"timeout awaiting"*|*"context deadline exceeded"*) return 0 ;;
  esac
  [[ "$t" =~ http\ 5[0-9][0-9] ]] && return 0
  return 1
}

# GitHub's own "Something went wrong while executing your query": its GraphQL server failed to run the
# request. A read with it is asked again (mt_gh_transient), and merge-when-ready.sh tries a merge that
# met it again after reading it back (claude-config#2289), so both recognise it here, in one place (L370).
mt_gh_went_wrong() {  # $1 = the error text gh printed
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    *"something went wrong while executing your query"*) return 0 ;;
  esac
  return 1
}

# A SIGN IN GITHUB REFUSED IS ITS OWN OUTCOME (claude-config#1615). On 2026-10-23, at load averages up
# to 342, merge-when-ready.sh 1606 stopped three times on "HTTP 401: Requires authentication
# (https://api.github.com/graphql)" while waiting its turn, and the same read a few seconds later
# answered, with GH_TOKEN unset and gh auth status healthy. "Requires authentication" is what GitHub
# answers a request that carried NO token (one it will not take is "Bad credentials", measured the
# same day). gh reads its token from the macOS keyring on every run, through /usr/bin/security,
# giving up after three seconds ("timeout while trying to get secret from keyring" is in gh 2.89's
# own text) and then sending the request with no token, which was the first suspect. It is NOT
# reproduced: 300 parallel token reads at a load average of 84, and 30 more at an ambient 325 the
# same evening, all came back with a token inside half a second, so load alone does not cause it.
# Still open: the keyring failing for another reason, or GitHub briefly answering 401 to good
# requests. The token read made after each refusal (mt_signin_token_state) is what will tell the
# two apart the next time it happens (L177).
#
# So that 401 is neither believed the first time, as mt_gh_transient's allow list believes every answer
# GitHub gave, nor counted as a transport fault: it is asked again by mt_retry_read as MT_SIGNIN_RC,
# each try a new gh run with a fresh keyring read, and a refusal that outlasts the tries is said as
# GitHub refusing the sign in N times (mt_signin_said), distinctly from a pull request GitHub could not
# show (L11). 6, because every code below it already means something to a reader or a caller:
# 3 (merge-when-ready's compare: 404), 4 and 5 (pr-review.sh: a library or a tool missing), 5
# (merge-when-ready: a rate limit).
#
# Only the no token answer counts. "Bad credentials" is a token GitHub looked at and refused, which
# asking again in seconds does not change, and pr-review.sh's pull request read has believed it the
# first time since claude-config#1161 (its test "a refusal is read once"), so it stays believed (L542).
MT_SIGNIN_RC=6
mt_gh_signin_refused() {  # $1 = the error text gh printed
  local t
  t=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
  case "$t" in
    *"bad credentials"*) return 1 ;;
    *"requires authentication"*) return 0 ;;
  esac
  return 1
}

# THE NETWORK TO GITHUB FAILING IS ITS OWN OUTCOME (claude-config#1675, #1735). On 2026-10-24
# merge-when-ready.sh stopped #1640 at 41m 36s with "could not read pull request #1640 ... (error
# connecting to api.github.com). Nothing was merged." and no retry line, and another builder's run
# stopped the same way. "error connecting to <host>" is what gh prints, with no HTTP status, when it
# could not reach the host at all (gh 2.89 carries the text, followed by "check your internet
# connection or https://githubstatus.com"; in gh's source it answers a failed name lookup), and it
# names none of mt_gh_transient's transport words, so it was believed the first time, as if GitHub
# had answered. GitHub never saw the request, so asking again is safe: mt_retry_read asks it again as
# MT_CONNECT_RC, through the same injected sleep, counting each in MT_CONNECT_FAILS, and one that
# outlasts the tries is said as this Mac not connecting to GitHub (mt_connect_said), never as a pull
# request GitHub could not show or a sign in it refused (L11). 7, because 2 to 6 already mean
# something to a reader or a caller (see MT_SIGNIN_RC). Kept apart from mt_gh_transient, whose 2 its
# callers say as GitHub not answering in time: there the request went out, here it never left.
#
# EVERY NETWORK FAILURE, NOT ONE WORDING (claude-config#1735). On 2026-10-25, with #1675 installed, the
# helper stopped #1732 at once on "Post \"https://api.github.com/graphql\": dial tcp 140.82.113.6:443:
# connect: can't assign requested address", and the same shape had stopped three earlier reads: this Mac had
# no local port left to connect from, so the request never left, but only "error connecting to" was
# known here, and none of the transport words matched, so it was believed. So every network failure gh
# passes through from Go's network library is read HERE, in one list (L35), and split by what it
# measured (L11), in MT_CONNECT_PHASE:
#   unreached  no request reached GitHub: "error connecting to", any "dial tcp" failure (a refused,
#              unreachable or timed out connect, a name lookup, no local port to connect from), a
#              name lookup or route that failed, a TLS handshake that did not finish, or a request
#              cancelled while still waiting for its connection;
#   dropped    a connection was made and failed before GitHub's answer arrived: a reset, a read or
#              write on it that timed out or broke, or an answer cut off (EOF).
# Measured shapes, every network failure in the helper output this Mac still kept on 2026-10-25 (task
# outputs and session transcripts): the dial failure above (four stops: #958 twice, #1003, #1732),
# "error connecting to api.github.com" (three stops: #888, #1640, #1643), "net/http: TLS handshake
# timeout" (one stop, #1043) and "read tcp ...: read: connection reset by peer" (one stop, #1047, and
# one retry), the last two retried as transient until now. The
# transport words mt_gh_transient carried since #1061 all moved here, so a failure it retried before is
# still retried, now said as what it is. A request GitHub took and did not answer in time (headers it
# never sent, "context deadline exceeded") and GitHub's own 5xx stay transient, said as GitHub not
# answering: there the request reached it.
MT_CONNECT_RC=7
mt_gh_network_fault() {  # $1 = the error text gh printed; sets MT_CONNECT_PHASE
  local t
  t=$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')
  [ -n "$t" ] || return 1
  case $'\n'"$t" in
    *$'\n'"error connecting to "*|*"dial tcp"*|*"dial udp"*|*"no such host"*|*"temporary failure in name resolution"*|\
    *"network is unreachable"*|*"no route to host"*|*"can't assign requested address"*|*"connection refused"*|\
    *"tls handshake"*|*"while waiting for connection"*)
      MT_CONNECT_PHASE=unreached; return 0 ;;
    *"read tcp"*|*"write tcp"*|*"connection reset"*|*"broken pipe"*|*"i/o timeout"*|*'": eof'*|*"unexpected eof"*)
      MT_CONNECT_PHASE=dropped; return 0 ;;
  esac
  return 1
}

# How a failed gh read is asked again, the one reading every merge time reader returns through (L35):
# MT_CONNECT_RC when the network to GitHub failed (mt_gh_network_fault, #1675, #1735), with
# MT_CONNECT_PHASE saying how; 2 transient (mt_gh_transient: GitHub took the request and failed to
# answer it); MT_SIGNIN_RC when GitHub refused the sign in; 1 for everything else, which is believed.
# $2 is the account that was asked (empty for the active one), kept in MT_SIGNIN_ACCOUNT for the
# token read mt_retry_read makes after a refused sign in. The network is read first since #1735, so a
# transport fault the transient list used to answer for is now said as the connection it was.
mt_gh_read_class() {  # $1 = the error text gh printed, $2 = account or empty
  if mt_gh_network_fault "$1"; then
    MT_CONNECT_ERR=$(printf '%s\n' "$1" | awk 'NF && !got { print; got = 1 }' | cut -c1-300)
    return "$MT_CONNECT_RC"
  fi
  mt_gh_transient "$1" && return 2
  if mt_gh_signin_refused "$1"; then
    MT_SIGNIN_ACCOUNT="${2:-}"; MT_SIGNIN_KIND=refused
    MT_SIGNIN_ERR=$(printf '%s\n' "$1" | awk 'NF && !got { print; got = 1 }' | cut -c1-300)
    return "$MT_SIGNIN_RC"
  fi
  return 1
}

# Whether gh reads a token for the account $1 (empty for the active one) right now, as present or
# empty in MT_SIGNIN_TOKEN. The token itself is never printed or kept (L691): only whether it was there.
mt_signin_token_state() {  # $1 = account or empty
  local tok
  if [ -n "${1:-}" ]; then tok=$(gh auth token -u "$1" 2>/dev/null); else tok=$(gh auth token 2>/dev/null); fi
  if [ -n "$tok" ]; then MT_SIGNIN_TOKEN=present; else MT_SIGNIN_TOKEN=empty; fi
  tok=""
}

# The sentence for a read whose sign in was refused on every try, from what mt_retry_read counted. $1,
# when given, is what was being read; $2 the last error, else MT_SIGNIN_ERR, the one the reader saw.
# A refusal GitHub gave (MT_SIGNIN_REFUSALS) and a token gh could not read, so GitHub was never asked
# (MT_SIGNIN_NOTOKENS), are counted and said apart (L11).
mt_signin_said() {  # $1 = what was being read or empty, $2 = the last error or empty
  local n="${MT_SIGNIN_REFUSALS:-0}" m="${MT_SIGNIN_NOTOKENS:-0}" what="${1:-}" err="${2:-${MT_SIGNIN_ERR:-}}" lead=""
  mt__times() { if [ "$1" = 1 ]; then printf '1 time'; else printf '%s times' "$1"; fi; }
  [ "$n" -gt 0 ] && lead="GitHub refused the sign in $(mt__times "$n")"
  [ "$m" -gt 0 ] && lead="${lead:+$lead, and }gh read no token to sign in with $(mt__times "$m")"
  [ -n "$lead" ] || lead="GitHub refused the sign in"
  printf '%s%s%s; a token read straight after each came back %s. That is gh sending no token, or one GitHub would not take, not GitHub being unable to show it: check gh auth status, then run the same command again' \
    "$lead" "${what:+ reading $what}" "${err:+ ($err)}" "${MT_SIGNIN_SEEN:-unread}"
  # What this Mac has recorded across runs (claude-config#1626), unless the run already said it.
  [ -n "${MT_SIGNIN_TREND:-}" ] && [ -z "${MT_SIGNIN_TREND_SAID:-}" ] && printf '. %s' "$MT_SIGNIN_TREND"
  [ -n "${MT_SIGNIN_RECORD_NOTE:-}" ] && [ -z "${MT_SIGNIN_RECORD_NOTE_SAID:-}" ] && printf '. %s' "$MT_SIGNIN_RECORD_NOTE"
  return 0
}

# The sentence for a read the network to GitHub failed on every try (claude-config#1675, #1735), from
# what mt_retry_read counted. $1, when given, is what was being read; $2 the last error, else
# MT_CONNECT_ERR, the one the reader saw. It claims only what each error measured (L11): a try that
# never reached GitHub (MT_CONNECT_UNREACHED) is said as gh not connecting, one whose connection failed
# before the answer arrived (MT_CONNECT_DROPPED) as the connection lost, each with its own count, and
# neither as GitHub refusing the read or being unable to show it.
mt_connect_said() {  # $1 = what was being read or empty, $2 = the last error or empty
  local n="${MT_CONNECT_FAILS:-0}" u="${MT_CONNECT_UNREACHED:-}" d="${MT_CONNECT_DROPPED:-}"
  local what="${1:-}" err="${2:-${MT_CONNECT_ERR:-}}" lead="" tail
  mt__ctimes() { if [ "$1" = 1 ]; then printf '1 time'; else printf '%s times' "$1"; fi; }
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  case "$u" in ''|*[!0-9]*) u=0 ;; esac
  case "$d" in ''|*[!0-9]*) d=0 ;; esac
  # Counts that do not add up to the total were not kept by mt_retry_read for this read (a caller that
  # set only the total, or another read's left over): the total is read by the last error's phase.
  if [ $((u + d)) -ne "$n" ]; then
    if [ "${MT_CONNECT_PHASE:-unreached}" = dropped ]; then u=0; d="$n"; else u="$n"; d=0; fi
  fi
  [ "$u" -gt 0 ] && lead="could not connect to GitHub $(mt__ctimes "$u")"
  [ "$d" -gt 0 ] && lead="${lead:+$lead, and }lost the connection to GitHub $(mt__ctimes "$d")"
  [ -n "$lead" ] || lead="could not connect to GitHub $(mt__ctimes "$n")"
  if [ "$d" -gt 0 ] && [ "$u" -gt 0 ]; then
    tail="gh could not reach it from this Mac, or the connection failed before its answer arrived, so GitHub never answered. That is the network between this Mac and GitHub failing"
  elif [ "$d" -gt 0 ]; then
    tail="the connection from this Mac failed before GitHub's answer arrived, so GitHub never answered. That is the network between this Mac and GitHub failing"
  else
    tail="gh could not reach it from this Mac, so GitHub never answered. That is this Mac's connection or name lookup failing"
  fi
  printf "%s%s%s: %s, not GitHub refusing the read or being unable to show it: check the connection, then run the same command again" \
    "$lead" "${what:+ reading $what}" "${err:+ ($err)}" "$tail"
}

# The sentence for a read that ended in a refused sign in or a failed network, from the code it ended
# with ($1), what was being read ($2) and the last error ($3), for a caller that would otherwise say
# GitHub refused or could not answer (claude-config#1728, L11). Prints mt_signin_said or
# mt_connect_said and returns 0; returns 1, printing nothing, for any other code, so a caller's own
# sentence follows. One place, so no gate can say one of the two and forget the other (L621).
mt_unanswered_said() {  # $1 = the code the read ended with, $2 = what was being read, $3 = the last error
  case "${1:-}" in
    "$MT_SIGNIN_RC") mt_signin_said "${2:-}" "${3:-}" ;;
    "$MT_CONNECT_RC") mt_connect_said "${2:-}" "${3:-}" ;;
    *) return 1 ;;
  esac
}

# REFUSED SIGN INS ARE COUNTED ACROSS RUNS (claude-config#1626). mt_retry_read asks a refused sign in
# again within one run (#1615), and on its own that is an expected outcome nothing counts (L77): a Mac
# whose keyring read now fails often looks the same as one where it failed once under load, until a
# merge finally stops. So every refusal mt_retry_read sees, the one place they are all counted, is
# written down in a ledger of this Mac's, one tab separated line each: the time (epoch), the Mac, the
# session (CLAUDE_CODE_SESSION_ID kept to a file name's characters, as lib/gh-poll.sh keys it, or
# no-session), the run (MT_SIGNIN_RUN, which merge-when-ready.sh sets for itself and the gates it
# asks, else this process), what ran it (the script's file name), the outcome (refused: GitHub's 401;
# notoken: gh read no token for the account, so GitHub was never asked) and what the token read
# straight after came to (present or empty). That last column is the evidence #1615 could not
# reproduce: empty after a refusal is the keyring, present is GitHub refusing a good request.
#
# Never the account, the repository, the pull request, gh's error or the token (L222), so it names
# nothing private and lives with the other per Mac records, in
# ${MT_SIGNIN_LEDGER_DIR:-~/.claude/state/gh-signin}/refusals.tsv, which claude-sync never carries.
# Only appended, one short line per write (O_APPEND keeps a line that size whole when two runs write at
# once), under a lock each writer waits for (one that cannot take it writes unlocked and says so),
# and kept for 90 days, Dan's choice (claude-config#1670): a
# write drops the lines older than that by writing the rest to a new file and moving it over the log,
# never by editing it in place (mt__signin_trim). It grows only on a refusal, about 80 bytes each.
#
# Read back on every refusal: when the last MT_SIGNIN_WINDOW_SECONDS (86400, a day) hold
# MT_SIGNIN_ALERT_AT (5) or more, MT_SIGNIN_TREND is the sentence saying so, which mt_signin_said
# carries into every stop on a refused sign in and merge-when-ready.sh says as the retry is announced.
# 5 is a setting, not a measurement, since nothing was counted before this: between a one off under
# load (1 or 2) and 2026-10-23's evening (three runs stopping after 4 refusals each). It speaks only
# when a new refusal arrives, so it stands down by itself once they stop (L695). The clock is
# MT_SIGNIN_CLOCK, a command printing epoch seconds, a seam like the sleep (L524).
mt__signin_ledger(){ printf '%s/refusals.tsv' "${MT_SIGNIN_LEDGER_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/gh-signin}"; }
mt__signin_now(){
  local t=""
  [ -n "${MT_SIGNIN_CLOCK:-}" ] && t="$("$MT_SIGNIN_CLOCK" 2>/dev/null)"
  case "$t" in ''|*[!0-9]*) date +%s 2>/dev/null ;; *) printf '%s' "$t" ;; esac
}

# Append one refusal ($1 refused or notoken, $2 present or empty) and set MT_SIGNIN_TREND. Sets
# MT_SIGNIN_RECORD_NOTE, the sentence saying so, when the line could not be written; never changes
# what the read returns (L95).
mt_signin_record(){  # $1 = refused|notoken, $2 = present|empty
  local ledger now host session run caller err
  ledger="$(mt__signin_ledger)"
  now="$(mt__signin_now)"
  case "$now" in
    ''|*[!0-9]*) MT_SIGNIN_RECORD_NOTE="This refusal could not be recorded in $ledger (the time could not be read), so the count of refused sign ins across runs (claude-config#1626) is missing it"; return 0 ;;
  esac
  # Which Mac, the one reading every hook makes (lib/this-mac.sh, claude-config#2561).
  declare -F this_mac_name >/dev/null || . "$_MR_LIB/this-mac.sh" 2>/dev/null
  host="$(this_mac_name 2>/dev/null)"; host="${host//[!A-Za-z0-9-]/_}"
  # The session as the polling policy keys it, one reading of it (L370).
  declare -F ghp_session_key >/dev/null || . "$_MR_LIB/gh-poll.sh" 2>/dev/null
  session="$(ghp_session_key 2>/dev/null)"; session="${session:-unknown}"
  run="${MT_SIGNIN_RUN:-$$}"; run="${run//[!A-Za-z0-9_.-]/_}"
  caller="${0##*/}"; caller="${caller//[!A-Za-z0-9_.-]/_}"
  # Every writer waits for the log's lock to append and trim (claude-config#1670), so a trim, which
  # replaces the file, never drops a line another run appends under it. A lock that cannot be taken in
  # time is written past, unlocked and untrimmed, rather than not writing the line at all, and said:
  # that one line is not safe from a trim another run makes at the same moment.
  local locked=0
  if ! err="$(mkdir -p "${ledger%/*}" 2>&1)"; then
    err="${err%%$'\n'*}"
    MT_SIGNIN_RECORD_NOTE="This refusal could not be recorded in $ledger (${err:-its folder could not be made}), so the count of refused sign ins across runs (claude-config#1626) is missing it"
    return 0
  fi
  mt__signin_lock "$ledger" && locked=1
  err="$( { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$now" "${host:-unknown}" "$session" "$run" "${caller:-unknown}" "$1" "$2" >> "$ledger"; } 2>&1 )" || {
    err="${err%%$'\n'*}"
    [ "$locked" = 1 ] && rmdir "$ledger.lock" 2>/dev/null
    MT_SIGNIN_RECORD_NOTE="This refusal could not be recorded in $ledger (${err:-the write failed}), so the count of refused sign ins across runs (claude-config#1626) is missing it"
    return 0
  }
  if [ "$locked" = 1 ]; then
    mt__signin_trim "$ledger" "$now"
    rmdir "$ledger.lock" 2>/dev/null
  else
    MT_SIGNIN_RECORD_NOTE="This refusal was written without the lock to $ledger, since the record could not take the lock ($ledger.lock) another run held, so a trim another run makes at the same moment may drop it, and lines older than 90 days were not dropped this time (claude-config#1670)"
  fi
  MT_SIGNIN_TREND="$(mt_signin_trend "$now")"
  return 0
}

# NINETY DAYS ARE KEPT (claude-config#1670). Dan, 2026-10-24, choosing how long the log is kept:
# "Keep 90 days". When the log is next written, every line whose time is older than 90 days before
# the clock (MT_SIGNIN_CLOCK) is dropped; a line whose time is not a number is kept, since nothing
# can say it is old (L50). The log is only appended, so it is never edited in place: the kept lines
# are written to a new file beside it and moved over it, and only while the writer holds the lock
# every writer takes, so no line appended meanwhile is lost with the old file. A log with nothing to
# drop is not rewritten. A trim that fails leaves the log whole and says so. MT_SIGNIN_TRIM_PAUSE
# names a command run between writing the kept lines and the move, a seam the suite uses to append
# from a second run at exactly that moment. The 24 hour count (mt_signin_trend) is unaffected.
MT_SIGNIN_KEEP_SECONDS=$((90 * 86400))
mt__signin_trim(){  # $1 = ledger  $2 = now
  local ledger="$1" cutoff=$(( $2 - MT_SIGNIN_KEEP_SECONDS )) trim=""
  awk -F'\t' -v cutoff="$cutoff" '$1 ~ /^[0-9]+$/ && $1 + 0 < cutoff { found = 1; exit } END { exit !found }' "$ledger" 2>/dev/null || return 0
  trim="$(mktemp "$ledger.trim.XXXXXX" 2>/dev/null)" \
    && awk -F'\t' -v cutoff="$cutoff" '!($1 ~ /^[0-9]+$/ && $1 + 0 < cutoff)' "$ledger" > "$trim" 2>/dev/null \
    && { [ -z "${MT_SIGNIN_TRIM_PAUSE:-}" ] || "$MT_SIGNIN_TRIM_PAUSE"; } \
    && mv -f "$trim" "$ledger" 2>/dev/null \
    || {
      [ -n "$trim" ] && rm -f "$trim" 2>/dev/null
      MT_SIGNIN_RECORD_NOTE="This refusal was recorded in $ledger, but its lines older than 90 days could not be dropped, so it is growing past what is kept (claude-config#1670)"
    }
  return 0
}

# The log's lock, a directory beside it, since mkdir makes it or fails at once and whole. Waited for
# MT_SIGNIN_LOCK_TRIES times (100), sleeping 0.05 seconds between through MT_SIGNIN_LOCK_SLEEP (a
# seam, L524), so about five seconds, where a run holds it for one append and at most one rewrite of
# a small file. A lock over a minute old was left by a run killed while holding it, and is broken
# rather than stopping every later record for good. Two runs breaking the same stale lock at once can
# let one remove the lock the other has just taken: a window of a few instructions, open only after a
# holder died, whose worst case is the race the lock exists for.
mt__signin_lock(){  # $1 = ledger
  local lock="$1.lock" k=0 tries="${MT_SIGNIN_LOCK_TRIES:-}"
  tries="$(whole_above_zero "$tries")" || tries=100
  while [ "$k" -lt "$tries" ]; do
    mkdir "$lock" 2>/dev/null && return 0
    if [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      rmdir "$lock" 2>/dev/null
    else
      "${MT_SIGNIN_LOCK_SLEEP:-sleep}" 0.05 2>/dev/null
    fi
    k=$((k + 1))
  done
  return 1
}

# The sentence for the refusals recorded in the last day, or nothing when they are under the
# threshold. $1 is now, else the clock. A line whose time is not a number is not counted (L50).
mt_signin_trend(){  # [$1 = now]
  local now="${1:-}" at="${MT_SIGNIN_ALERT_AT:-}" win="${MT_SIGNIN_WINDOW_SECONDS:-}" ledger
  case "$now" in ''|*[!0-9]*) now="$(mt__signin_now)" ;; esac
  at="$(whole_above_zero "$at")" || at=5
  win="$(whole_above_zero "$win")" || win=86400
  ledger="$(mt__signin_ledger)"
  [ -f "$ledger" ] || return 0
  awk -F'\t' -v since="$((now - win))" -v hours="$(( (win + 1799) / 3600 ))" -v at="$at" -v path="$ledger" '
    NF == 7 && $1 ~ /^[0-9]+$/ && $1 + 0 > since {
      n++; if ($6 == "notoken") t++; else r++
      if ($7 == "empty") e++; else if ($7 == "present") p++
      key = $3 SUBSEP $4; if (!(key in runs)) { runs[key] = 1; m++ }
    }
    END {
      if (n < at) exit
      printf "Across runs, this Mac has recorded %d failed GitHub sign ins in the last %d hours (%d refused by GitHub, %d with no token gh could read), in %d %s, at or past the %d that means gh'"'"'s sign in is failing often rather than once under load; the token read straight after came back empty %d %s and present %d %s. The record is %s (claude-config#1626)", \
        n, hours, r + 0, t + 0, m, (m == 1 ? "run" : "runs"), at, e + 0, (e == 1 ? "time" : "times"), p + 0, (p == 1 ? "time" : "times"), path
    }' "$ledger" 2>/dev/null
  return 0
}

# The read budget for a merge gate (claude-config#1615). A gate run by the harness is killed at its
# timeout and says nothing, which for a PreToolUse gate can read as an allow, so it keeps a budget well
# inside that timeout (#1081). merge-when-ready.sh asks the same gates itself, under no harness timeout,
# and on 2026-10-23, at a load average of 342, a 15 second budget was spent before
# require-verification-run.sh could read areas.json, twice, so it names a longer one in MT_GATE_READ_BUDGET_SECONDS. A budget only bounds
# how long a read is asked again; a read that never answers refuses either way. $1 is the gate's own
# setting (a test seam), which wins; $2 the gate's default.
mt_gate_read_budget() {  # $1 = the gate's own setting or empty, $2 = its default
  case "${1:-}" in ''|*[!0-9]*) ;; *) printf '%s' "$1"; return 0 ;; esac
  case "${MT_GATE_READ_BUDGET_SECONDS:-}" in ''|*[!0-9]*) ;; *) printf '%s' "$MT_GATE_READ_BUDGET_SECONDS"; return 0 ;; esac
  printf '%s' "$2"
}

# Run a reader, and run it again while it answers 2 (a transient failure, mt_gh_transient),
# MT_SIGNIN_RC (GitHub refused the sign in, mt_gh_read_class) or MT_CONNECT_RC (the network to GitHub
# failed, counted in MT_CONNECT_FAILS and, by MT_CONNECT_PHASE, in MT_CONNECT_UNREACHED or
# MT_CONNECT_DROPPED, claude-config#1675, #1735), up to
# $1 tries in all with $2 seconds between them (both the caller's settings, not measured), slept
# through the command $3 so a test never waits on a clock (L524). A reader returns 0 (answered), 1 (GitHub answered no, or failed in a way nobody
# recognised: believed the first time, since asking again cannot turn a refusal into a yes), 2,
# MT_SIGNIN_RC or MT_CONNECT_RC. It
# is called in this shell, never a subshell, so the globals it sets reach the caller.
#
# $4, when not empty, is a deadline in the shell's own SECONDS: a retry whose wait would end past it
# is not made, and 2 comes back as if the tries had run out. A hook the harness kills for overrunning
# its timeout says nothing at all, which for a PreToolUse gate can read as an allow, so a gate gives
# its retries a budget well inside its timeout (#1081). $5, when not empty, is a function told the
# try number and what the reader answered before each wait, for a caller that says what it is doing.
#
# A reader answering MT_SIGNIN_RC (GitHub refused the sign in, claude-config#1615) is asked again by
# the same rule, through the same injected sleep (L524), and each refusal is followed by one token read
# for the account asked (mt_signin_token_state), so what the keyring gave is recorded where the
# refusal is: MT_SIGNIN_REFUSALS counts them and MT_SIGNIN_SEEN lists what each token read came to.
# Tries spent, it returns the last outcome, so a refused sign in is never reported as an answer and
# every caller's `-eq 0 ||` refusal holds exactly as before. That outcome is also kept in MT_RETRY_RC,
# for a caller whose own code is not the read's (a probe of several paths, claude-config#1728).
#
# One implementation, shared by merge-when-ready.sh and block-red-merge.sh, which both learned it
# (claude-config#1061, #1081): two copies of a retry rule drift in exactly the part that matters, which
# errors are asked again (L370).
mt_retry_read() {  # $1 = tries, $2 = wait seconds, $3 = sleep command, $4 = deadline or empty, $5 = announcer or empty, $6 = reader
  local tries="$1" wait="$2" sleeper="$3" deadline="$4" announce="$5" reader="$6" try=1 rc
  case "$tries" in ''|*[!0-9]*) tries=1 ;; esac
  [ "$tries" -ge 1 ] || tries=1
  case "$wait" in ''|*[!0-9]*) wait=0 ;; esac
  MT_SIGNIN_REFUSALS=0; MT_SIGNIN_NOTOKENS=0; MT_SIGNIN_SEEN=""; MT_SIGNIN_TREND=""; MT_SIGNIN_RECORD_NOTE=""
  MT_CONNECT_FAILS=0; MT_CONNECT_ERR=""; MT_CONNECT_UNREACHED=0; MT_CONNECT_DROPPED=0; MT_RETRY_RC=""
  while :; do
    MT_SIGNIN_ACCOUNT=""; MT_SIGNIN_KIND=""; MT_CONNECT_PHASE=""
    "$reader"; rc=$?
    if [ "$rc" -eq "$MT_CONNECT_RC" ]; then
      # The network to GitHub failed, so GitHub never answered (claude-config#1675, #1735).
      MT_CONNECT_FAILS=$((MT_CONNECT_FAILS + 1))
      if [ "${MT_CONNECT_PHASE:-}" = dropped ]; then MT_CONNECT_DROPPED=$((MT_CONNECT_DROPPED + 1))
      else MT_CONNECT_UNREACHED=$((MT_CONNECT_UNREACHED + 1)); fi
    elif [ "$rc" -eq "$MT_SIGNIN_RC" ]; then
      if [ "$MT_SIGNIN_KIND" = notoken ]; then MT_SIGNIN_NOTOKENS=$((MT_SIGNIN_NOTOKENS + 1))
      else MT_SIGNIN_REFUSALS=$((MT_SIGNIN_REFUSALS + 1)); fi
      mt_signin_token_state "${MT_SIGNIN_ACCOUNT:-}"
      MT_SIGNIN_SEEN="${MT_SIGNIN_SEEN:+$MT_SIGNIN_SEEN, }$MT_SIGNIN_TOKEN"
      # Counted across runs too (claude-config#1626, mt_signin_record).
      if [ "$MT_SIGNIN_KIND" = notoken ]; then mt_signin_record notoken "$MT_SIGNIN_TOKEN"; else mt_signin_record refused "$MT_SIGNIN_TOKEN"; fi
    elif [ "$rc" -ne 2 ]; then
      MT_RETRY_RC="$rc"; return "$rc"
    fi
    MT_RETRY_RC="$rc"
    [ "$try" -lt "$tries" ] || return "$rc"
    if [ -n "$deadline" ] && [ $((SECONDS + wait)) -gt "$deadline" ]; then return "$rc"; fi
    [ -n "$announce" ] && "$announce" "$try" "$rc"
    "$sleeper" "$wait"
    try=$((try + 1))
  done
}

# How a reader classifies an mt_pr_view envelope ($1): 0 found, 2 a transient failure worth asking
# again (gh's error names the transport or GitHub's server, and no account answered not found or
# about another repository), MT_SIGNIN_RC when GitHub refused the sign in on the same terms
# (claude-config#1615), 1 anything else. Sets MT_VIEW_ERR to gh's error, for the sentence a caller
# stops with.
mt_view_class() {  # $1 = the envelope mt_pr_view printed
  local rc
  MT_VIEW_ERR=""
  [ "$(printf '%s' "$1" | jq -r '.found // false' 2>/dev/null)" = "true" ] && return 0
  MT_VIEW_ERR="$(printf '%s' "$1" | jq -r '.error // ""' 2>/dev/null)"
  [ "$(printf '%s' "$1" | jq -r '(.notFound // false) or ((.wrongRepo // "") != "")' 2>/dev/null)" != "true" ] || return 1
  mt_gh_read_class "$MT_VIEW_ERR" "$(printf '%s' "$1" | jq -r '.errorAccount // ""' 2>/dev/null)"; rc=$?
  return "$rc"
}

# ONE VERDICT PER CHECK, taken from its NEWEST run (#382). Reads a pull request answer holding
# statusCheckRollup on stdin and prints a JSON array of {name, result, url, workflow}: result is the
# upcased conclusion (or state, for a status context), "" while pending, url the check's details
# link, "" when it has none, and workflow the name of the Actions workflow the check is a job of,
# "" for a check that is no workflow's (another app's, a commit status). block-red-merge.sh judges
# a merge by it, and merge-when-ready.sh judges by it whether a head's run already has a failed job
# before updating it (claude-config#4604), so the two can never disagree about which run of a check
# counts. A missing rollup prints [].
#
# The rollup is about the head commit, but it lists every run of a check on that commit, a
# superseded one included: on ovation PR 312 a description check failed, the description was
# edited, the check passed on the same head, and the gate refused the merge on the old failure, so
# the only way through was pushing a commit nobody needed (L179).
#
# "Newest" is decided by startedAt, never by position in the array. The array is not in run order:
# on ovation 305, 310 and 311 (read 2026-09-17) it listed the newer run first as often as last.
# startedAt is what gh reports for both kinds of entry, and it is written as UTC seconds with a
# trailing Z, a form in which comparing the strings compares the instants. A value in any other form
# (fractional seconds would sort wrongly as text) is treated as undated rather than compared.
#
# A check is one workflow's job of one name, or one status context. Two workflows can each carry a
# job called `test`, and a pass in one must not answer for a failure in the other.
#
# Every way this ordering can be wrong fails CLOSED:
#   1. A run that has not finished makes the whole check pending, whatever its date. A queued run has
#      no start time, and gh writes that as the zero time, which would sort OLDEST and let the pass
#      before it answer for a run nobody has seen finish.
#   2. A check with more than one run where any run is undated cannot be put in order, so every run
#      counts, which is what the gate did before.
#   3. Runs tied on the newest start time all count, so a failure started in the same second as a
#      pass is not hidden by it.
#   4. A skipped run never answers for a run of the same check that ran, whichever is dated later.
#      GitHub stamps a skipped job's start when it records the skip, at or after its completion,
#      which can be after the start of a run begun later (claude-config#5018), so that date cannot
#      order the two. Where every run is dated and one ran, the skipped runs are left out and the
#      newest of the rest is taken: a pass counts as tested, and a failure is not hidden by a skip
#      beside it. The newest run of all, when it ran, is still the newest of the rest, so this
#      refuses whatever rule 3 alone would.
mt_check_verdicts() {
  jq -c '
  def dated: (. // "") as $t
    | if ($t | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
         and ($t | startswith("0001-") | not)
      then $t else null end;
  [.statusCheckRollup[]? | {
    key: [(.__typename // ""), (.workflowName // ""), (.name // .context // "check")],
    name: (.name // .context // "check"),
    result: ((.conclusion // .state // "") | ascii_upcase),
    url: (.detailsUrl // .targetUrl // ""),
    started: ((.startedAt // .createdAt) | dated)
  } | .finished = (.result | IN("", "PENDING", "EXPECTED") | not)]
  | group_by(.key)
  | map(
      if length == 1 then .
      elif any(.[]; .finished | not) then [first(.[] | select(.finished | not))]
      elif any(.[]; .started == null) then .
      else (if any(.[]; .result != "SKIPPED") then map(select(.result != "SKIPPED")) else . end)
        | (map(.started) | max) as $newest | map(select(.started == $newest))
      end)
  | flatten
  | map({name, result, url, workflow: .key[1]})'
}

# A WORKFLOW THAT SKIPPED EVERY JOB TESTED NOTHING (claude-config#5018). GitHub lists a job its own
# condition skipped as SKIPPED and counts that as passing, a required check included ("A job that is
# skipped will report its status as Success", docs.github.com, Using conditions to control job
# execution). Beside jobs of the same workflow that ran, that is right: a job that deploys only from
# main is skipped on every pull request. A workflow every one of whose jobs was skipped ran nothing
# on the head, so a tree whose suites were skipped would read as green and merge untested.
#
# Reads mt_check_verdicts' answer on stdin, so a skipped run a later run of the same check
# superseded does not count, and prints one phrase for the workflows that ran nothing, "<workflow>
# skipped every job (<its jobs>)", joined with "; ", or nothing when there are none.
# block-red-merge.sh refuses on it and merge-when-ready.sh waits on it, in these words, so the two
# cannot disagree about which workflow ran nothing.
#
# A SKIPPED CHECK IT CANNOT PLACE. The rule knows a skipped job's workflow only by the name GitHub's
# answer gives it. A skipped check with no workflow name is another app's when its details link
# leads somewhere other than an Actions run, and is left as before. With an Actions run's link, or
# no link at all, nothing says which workflow skipped it, so the rule would count it under none and
# see nothing. Then it prints the names of those checks, joined with ", ", and returns 3.
#
# Returns 0 with the phrase or nothing, 3 with the checks it could not place, and any other nonzero
# when the verdicts could not be read. A caller must take neither nonzero return for none.
#
# Judged a workflow at a time and never a check at a time: a skipped job beside jobs that ran is
# an everyday state in some repositories, and refusing each one would refuse their every merge
# (the README has the counts, under the merge helper). What it does not see: another app's skipped
# check passes as before, two workflows of one name are read as one, and a workflow that skips its
# suites and still runs one job passes, so a workflow that skips its work on a condition has to
# skip every job on it.
mt_skipped_said() {
  local out
  # Slurped, so that no input at all is an error too and never an answer of none.
  out="$(jq -rs '
    (if length != 1 or (.[0] | type) != "array" then error("not a list of verdicts") else .[0] end) as $v
    | [$v[] | select(.result == "SKIPPED" and (.workflow // "") == ""
                     and ((.url // "") | (. == "" or test("/actions/runs/[0-9]+"))))
       | .name] | unique as $unplaced
    | if ($unplaced | length) > 0 then "unplaced\t" + ($unplaced | join(", "))
      else "said\t" + ([$v[] | select((.workflow // "") != "")] | group_by(.workflow)
        | map(select(all(.[]; .result == "SKIPPED"))
              | "\(.[0].workflow) skipped every job (\(map(.name) | unique | join(", ")))")
        | join("; "))
      end')" || return 1
  case "$out" in
    $'unplaced\t'*) printf '%s\n' "${out#*$'\t'}"; return 3 ;;
    $'said\t'*) printf '%s\n' "${out#*$'\t'}"; return 0 ;;
  esac
  return 1
}

# The workflow runs GitHub has created for a commit and not yet finished (claude-config#1087).
#
# A pull request's check rollup lists the checks that have REGISTERED, and a workflow run can exist
# for minutes before any of its jobs does: Slate's CI waits on a concurrency group, so on 2026-10-12
# its run for ad9e1d83 was created at 22:24:52 and its jobs only at 22:26:05. In between, the only
# check on the head was a fast one from another workflow, already green, so "every check that has
# reported is green" read as "the head's CI is green", and Slate #3645 was merged eleven seconds
# before its CI started (L98, L179). The run itself is the record that more is coming, and it names
# no check, so nothing here knows any repository's check names.
#
# Sets MT_RUNS_PENDING to the unfinished runs' names, joined with ", " (empty when every run has
# finished, or when there are none at all, which is what a repository without Actions answers),
# MT_RUNS_FAILED to the runs that finished as a failure (see below), MT_RUNS_DONE to the names of the
# runs that finished any other way (claude-config#3254), MT_RUNS_PATHS to the workflow file of every
# run for the commit, finished or not, one per line (claude-config#4317), and MT_RUNS_ERR to what went wrong. Returns 0 when GitHub answered with a list it could read, 2 when
# the read failed transiently, MT_SIGNIN_RC when GitHub refused the sign in (mt_gh_read_class), and 1
# for anything else, including an answer that is not that list:
# not knowing whether CI is still to come is not the same as knowing it is not (L42). Asked as
# $3, the account that could see the pull request, when one is named.
mt_unfinished_runs() {  # $1 = owner/name, $2 = commit sha, $3 = account or empty
  local slug="$1" sha="$2" account="${3:-}" token="" errf out rc
  MT_RUNS_PENDING=""; MT_RUNS_FAILED=""; MT_RUNS_DONE=""; MT_RUNS_PATHS=""; MT_RUNS_ERR=""
  if [ -z "$slug" ] || [ -z "$sha" ]; then MT_RUNS_ERR="no repository or commit to ask about"; return 1; fi
  errf=$(mktemp "${TMPDIR:-/tmp}/mt-runs.XXXXXX" 2>/dev/null) || errf=/dev/null
  if [ -n "$account" ]; then
    token=$(gh auth token -u "$account" 2>/dev/null) || token=""
  fi
  if [ -n "$token" ]; then
    out=$(GH_TOKEN="$token" gh api "repos/$slug/actions/runs?head_sha=$sha&per_page=100" --paginate 2>"$errf"); rc=$?
  else
    out=$(gh api "repos/$slug/actions/runs?head_sha=$sha&per_page=100" --paginate 2>"$errf"); rc=$?
  fi
  MT_RUNS_ERR=$(awk 'NF { print; exit }' "$errf" 2>/dev/null)
  [ "$errf" != /dev/null ] && rm -f "$errf"
  if [ "$rc" -ne 0 ]; then
    MT_RUNS_ERR="${MT_RUNS_ERR:-gh exited $rc}"
    mt_gh_read_class "$MT_RUNS_ERR" "$account"; return
  fi
  # --paginate prints one object per page, so the pages are slurped and every one must carry the list.
  if [ "$(printf '%s' "$out" | jq -s 'length > 0 and all(.[]; (.workflow_runs | type) == "array")' 2>/dev/null)" != "true" ]; then
    MT_RUNS_ERR="GitHub's answer was not a list of workflow runs: ${out:0:200}"
    return 1
  fi
  MT_RUNS_PENDING=$(printf '%s' "$out" | jq -rs '[.[].workflow_runs[] | select((.status // "") != "completed") | "\(.name // "a workflow") (\(.status // "status unknown"))"] | unique | join(", ")' 2>/dev/null)
  # The runs that finished as a failure, one per line as id, attempt and name, tab separated
  # (claude-config#2537): merge-when-ready.sh reads them for a start that never began. Nothing here
  # judges them, so block-red-merge.sh, which reads only MT_RUNS_PENDING, is unchanged by it.
  MT_RUNS_FAILED=$(printf '%s' "$out" | jq -rs '.[].workflow_runs[] | select((.status // "") == "completed" and (.conclusion // "") == "failure" and (.id | type) == "number") | "\(.id)\t\(.run_attempt // 1)\t\(.name // "a workflow")"' 2>/dev/null)
  # The names of the runs that finished any other way, joined with ", " (claude-config#3254):
  # merge-when-ready.sh reads them to tell a head whose checks GitHub has not LISTED yet from one
  # with no run at all. Like MT_RUNS_FAILED it judges nothing, and block-red-merge.sh never reads it.
  MT_RUNS_DONE=$(printf '%s' "$out" | jq -rs '[.[].workflow_runs[] | select((.status // "") == "completed" and (.conclusion // "") != "failure") | (.name // "a workflow")] | unique | join(", ")' 2>/dev/null)
  # The workflow file each run came from, whatever its state (claude-config#4317): merge-when-ready.sh
  # reads them for the workflows a head should get a run of. A run's path can carry "@<ref>" after it.
  MT_RUNS_PATHS=$(printf '%s' "$out" | jq -rs '[.[].workflow_runs[] | (.path // "") | sub("@.*$"; "") | select(. != "")] | unique | .[]' 2>/dev/null)
  return 0
}

# Does a repository on GitHub hold this path? A reader in mt_retry_read's terms (claude-config#1096):
# sets MT_REMOTE_STATE to present, absent or unknown and MT_REMOTE_ERR to the first line gh printed,
# and returns 0 when GitHub answered (present or absent), 2 when the read failed transiently
# (mt_gh_transient), MT_SIGNIN_RC when the sign in was refused or gh read no token (mt_api_read,
# claude-config#1615), and 1 for any other failure. Every failure leaves MT_REMOTE_STATE unknown, which
# is what a caller judges by (mt_pinned_tool_remote, block-red-merge.sh's workflows read), so a sign in
# refused is never read as absent. Call it in this shell, never a subshell, so the
# globals reach the caller.
#
# For a merge that names, with --repo, a repository other than the checkout it
# runs in: the folder's own files say nothing about that repository, so what the
# gate would read from disk (a merge tool, a workflow) has to be read from GitHub
# instead (claude-config#463). Asked as the account that could see the pull
# request. Only gh's own 404 is absent; any other failure is unknown, and a
# caller must refuse on unknown rather than read it as absent (L42). It used to
# print only those three words, so a dropped connection was an unknown nobody
# could tell from a refusal, and the gate refused the merge on the first one
# with nothing asked again (claude-config#1096).
mt_remote_path() {  # $1 = owner/name, $2 = a repo relative path, $3 = account or empty for the active one
  local rc
  mt_api_read /dev/null "${3:-}" "repos/$1/contents/$2"; rc=$?
  MT_REMOTE_ERR="$MT_READ_ERR"
  case "$MT_READ_STATE" in
    ok) MT_REMOTE_STATE="present" ;;
    *) MT_REMOTE_STATE="$MT_READ_STATE" ;;
  esac
  return "$rc"
}

# One `gh api` read, as the account that could see the pull request, with what GitHub answered kept
# in the file $1 (claude-config#1529). A reader in mt_retry_read's terms, and the rule mt_remote_path
# has used since #1096, which now reads through it so the two cannot drift (L370): sets MT_READ_STATE
# to ok, absent (gh's own 404) or unknown, and MT_READ_ERR to the first non blank line gh printed,
# and returns 0 when GitHub answered (ok or absent), 2 when the read failed transiently
# (mt_gh_transient), MT_SIGNIN_RC when GitHub refused the sign in or gh read no token for the account
# (claude-config#1615), and 1 for any other failure, which a caller must refuse on rather than read as
# absent (L42). $3 onward are gh api's own arguments, passed as given. Call it in this shell, never a
# subshell, so the globals reach the caller.
mt_api_read() {  # $1 = file for the answer (/dev/null to keep none), $2 = account or empty for the active one, $3.. = gh api arguments
  local out="$1" account="${2:-}" token="" errf err rc
  shift 2
  MT_READ_STATE="unknown"; MT_READ_ERR=""
  errf=$(mktemp "${TMPDIR:-/tmp}/mt-api-read.XXXXXX" 2>/dev/null) \
    || { MT_READ_ERR="could not make a temporary file for gh's answer"; return 1; }
  if [ -n "$account" ]; then
    token=$(gh auth token -u "$account" 2>/dev/null) || token=""
    # The account could see the pull request moments ago, so an empty token read here is the keyring
    # read failing, asked again like a refused sign in, and said as gh having no token: GitHub was
    # never asked (L11).
    if [ -z "$token" ]; then
      rm -f "$errf"; MT_READ_ERR="gh read no token for the account $account from the keyring"
      MT_SIGNIN_ACCOUNT="$account"; MT_SIGNIN_ERR="$MT_READ_ERR"; MT_SIGNIN_KIND=notoken
      return "$MT_SIGNIN_RC"
    fi
    GH_TOKEN="$token" gh api "$@" >"$out" 2>"$errf"; rc=$?
  else
    gh api "$@" >"$out" 2>"$errf"; rc=$?
  fi
  # Judged on everything gh printed, reported by its first line.
  err=$(cat "$errf" 2>/dev/null); rm -f "$errf"
  if [ "$rc" = 0 ]; then MT_READ_STATE="ok"; return 0; fi
  MT_READ_ERR=$(printf '%s\n' "$err" | awk 'NF && !got { print; got = 1 }')
  MT_READ_ERR="${MT_READ_ERR:-gh exited $rc}"
  case "$err" in
    *"HTTP 404"*) MT_READ_STATE="absent"; return 0 ;;
  esac
  mt_gh_read_class "$err" "$account"
}
