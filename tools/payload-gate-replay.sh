#!/usr/bin/env bash
#
# payload-gate-replay.sh: replay recorded refusals of the payload write gate through two versions
# of it, with planted controls, and list every row whose verdict differs (claude-config#5148). Not
# installed: run it from a checkout.
#
# Each form of text the gate wrongly took for a write was found by rebuilding a replay by hand
# from session transcripts (#2722, #2789, #3152, #4119, #5081, #5149). The gate now logs each
# refusal it makes on this Mac (payload-write-gate.sh, lib/payload-write-refusal-log.py), and
# this reads that log back, or a list counted from transcripts, through any two versions.
#
#   bash tools/payload-gate-replay.sh --old origin/main --new payload/hooks --results <file>
#
# asks what a change in this checkout does to every refusal on record. --help says the rest.
set -uo pipefail
case "${BASH_SOURCE[0]}" in */*) here="${BASH_SOURCE[0]%/*}" ;; *) here=. ;; esac
command -v python3 >/dev/null 2>&1 || { echo "payload-gate-replay: nothing measured: python3 is not on PATH" >&2; exit 3; }
exec python3 -B "$(cd "$here" && pwd)/payload-gate-replay.py" "$@"
