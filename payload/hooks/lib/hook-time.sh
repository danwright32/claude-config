#!/bin/bash
if [ -z "${HOOK_TIME_OFF-}" ] && [ -f "${BASH_SOURCE[0]%/hooks/lib/*}/settings.json" ]; then
  exec 19> >(exec /usr/bin/perl "${BASH_SOURCE[0]%/*}/hook-time.pl" record "${0##*/}" "${BASH_SOURCE[0]%/hooks/lib/*}" "$$" > /dev/null 2>&1)
fi
