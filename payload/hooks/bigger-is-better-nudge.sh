#!/usr/bin/env bash
#
# bigger-is-better-nudge.sh
# Claude Code SessionStart hook (every source: startup, resume, /clear, compaction).
#
# Puts one standing instruction into the session: before a job that changes files, find the
# ceiling and offer the version asked for beside a bigger one, with the offer tool. The line is
# CONDITIONAL and names the exempt kinds, so it changes nothing on a lookup, an answer, a draft
# message or a small mechanical edit. It reads nothing and detects nothing; the model filters on
# the conditional, as with feature-discovery-nudge.sh. The method lives in the `bigger-is-better`
# skill.
#
# A detached headless run (CLAUDE_DETACHED_RUN) has nobody to pick between two versions.
#
# stdout on exit 0 is added to the session's context.

[ -n "${CLAUDE_DETACHED_RUN:-}" ] && exit 0

cat <<'EOF'
[Bigger is better policy] Before a job that changes files (a number goal, a new feature or screen, a bug fix, a visual design, upkeep): follow the `bigger-is-better` skill, find the ceiling, and offer two versions, the one asked for and a bigger one, with the offer tool before the first change or the plan. It takes your recommendation under Dan's standing answer where that can be undone, and hands you his picker where it cannot. Exempt: a lookup, an answer, a draft message, a small mechanical edit.
EOF
