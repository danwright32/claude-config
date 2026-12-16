#!/usr/bin/env bash
#
# payload-gate-replay.sh: replay recorded refusals of the payload write gate through two versions
# of it, with planted controls, and list every row whose verdict differs. Not installed: run it
# from a checkout.
#
# It reads back the log of refusals the gate keeps on this Mac (payload-write-gate.sh,
# lib/payload-write-refusal-log.py), or a list counted from session transcripts, and runs each
# through any two versions of the gate.
#
#   bash tools/payload-gate-replay.sh --old origin/main --new payload/hooks --results <file>
#
# asks what a change in this checkout does to every refusal on record. --help says the rest.
set -uo pipefail
case "${BASH_SOURCE[0]}" in */*) here="${BASH_SOURCE[0]%/*}" ;; *) here=. ;; esac
command -v python3 >/dev/null 2>&1 || { echo "payload-gate-replay: nothing measured: python3 is not on PATH" >&2; exit 3; }
exec python3 -B "$(cd "$here" && pwd)/payload-gate-replay.py" "$@"
