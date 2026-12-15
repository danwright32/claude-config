# count-starts.sh: read through BASH_ENV by a helper run the harness counts (mwr_starts in
# lib/merge-when-ready-harness.sh, claude-config#4519). Never run on its own.
#
# It counts the shells the helper forks: before every simple command, in every subshell and command
# substitution (set -T carries the trap into them), a shell whose subshell level differs from the
# level it last saw is one entered for the first time, and it writes one S line. The programs the
# helper starts are counted by the shims mwr_starts puts first on the PATH, one P line each. What
# this cannot see is written down rather than guessed: bash 3.2 gives a pipeline's elements and a
# background job no subshell level of their own, and a $(<file) runs no command, so the forks of
# those are not counted (a program a pipeline element runs still is, as a P line). Later bashes are
# read to give a pipeline's elements a level, which would count them, so a count is only comparable
# with one taken on the same major version of bash.
#
# With MWR_STARTS_PROFILE set it also writes a C line for every simple command, with its file and
# line, so each S and P line can be laid against the line of the helper that caused it.
[ -n "${MWR_STARTS_LOG:-}" ] || return 0
# The helper's own children are programs, counted by the shims; their shells are not the helper's.
unset BASH_ENV
set -T
_mwr_sl=$BASH_SUBSHELL
if [ -n "${MWR_STARTS_PROFILE:-}" ]; then
  trap '[ "$_mwr_sl" = "$BASH_SUBSHELL" ] || { _mwr_sl=$BASH_SUBSHELL; printf "S %s %s\n" "${BASH_SOURCE[0]##*/}" "$LINENO" >> "$MWR_STARTS_LOG"; }; printf "C %s %s %s\n" "${BASH_SOURCE[0]##*/}" "$LINENO" "${BASH_COMMAND%% *}" >> "$MWR_STARTS_LOG"' DEBUG
else
  trap '[ "$_mwr_sl" = "$BASH_SUBSHELL" ] || { _mwr_sl=$BASH_SUBSHELL; printf "S\n" >> "$MWR_STARTS_LOG"; }' DEBUG
fi
