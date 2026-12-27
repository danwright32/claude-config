#!/bin/bash
if [ -z "${HOOK_TIME_OFF-}${_SC_SUPERVISED-}${PS_READING-}" ] && [ "${HOOK_TESTS_RUNNING-}:${HOOK_TIME_TESTED-}" != "1:" ] && [ -f "${BASH_SOURCE[0]%/hooks/lib/*}/settings.json" ]; then
  ( /usr/bin/perl "${BASH_SOURCE[0]%/*}/hook-time.pl" record "${0##*/}" "${BASH_SOURCE[0]%/hooks/lib/*}" "$$" < /dev/null > /dev/null 2>&1 & )
fi
