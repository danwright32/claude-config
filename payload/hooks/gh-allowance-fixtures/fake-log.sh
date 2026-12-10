#!/usr/bin/env bash
# fake-log.sh: for a reader's suite whose stand in gh must answer as gh does under GH_DEBUG=api, the
# log lib/gh-allowance.sh reads the allowance from. Sourced by the stand in gh, never run.
#
#   gha_fake_log RESOURCE REMAINING [LIMIT] [RESET] [NEXT_URL]
#
# Writes one request's log to stderr, only when GH_DEBUG=api (as the real gh does), in the shape of
# the logs captured from gh 2.89 beside this file. With no arguments it reads them from
# GHA_FAKE_ALLOWANCE ("<resource> <remaining> [limit] [reset]"), and writes nothing when that is
# unset, so a suite sets the allowance once for the calls it wants judged.
gha_fake_log(){
  [ "${GH_DEBUG:-}" = api ] || return 0
  [ "$#" -gt 0 ] || { [ -n "${GHA_FAKE_ALLOWANCE:-}" ] || return 0; set -- $GHA_FAKE_ALLOWANCE; }
  {
    printf '* Request at 2026-12-10 16:17:37.392877 -0500 EST m=+0.045668918\n'
    printf '* Request to https://api.github.com/fake\n> GET /fake HTTP/1.1\n> Authorization: token ████████████████████\n\n'
    printf '< HTTP/2.0 200 OK\n< Content-Type: application/json; charset=utf-8\n'
    [ -z "${5:-}" ] || printf '< Link: <%s>; rel="next"\n' "$5"
    # The reset, unless given, is an hour after the helper's clock, so a stop holds whenever the
    # suite runs; a fixed time would lift it once the wall clock passed it.
    printf '< X-Ratelimit-Limit: %s\n< X-Ratelimit-Remaining: %s\n< X-Ratelimit-Reset: %s\n< X-Ratelimit-Resource: %s\n< X-Ratelimit-Used: 1\n' \
      "${3:-5000}" "$2" "${4:-$(( ${GH_ALLOWANCE_NOW:-$(date +%s)} + 3600 ))}" "$1"
    printf '\n{}\n\n* Request took 247.705583ms\n\n'
  } >&2
}
