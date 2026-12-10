#!/usr/bin/env bash
#
# rtk-excluded.sh: the one reader of rtk's own excluded command list, `[hooks] exclude_commands`, as
# `rtk config` prints it. rtk-rewrite.sh refuses a rewrite landing on a listed command
# (claude-config#3639), and test-rtk-rewrite.sh reads the shared list here when it runs installed,
# where the repository's rtk-exclude-commands.txt is not (claude-config#4827). Every pull writes that
# file into rtk's config, so this is where the list lives on a Mac.
#
# Sourced, never executed.

# rtk_excluded_commands [rtk program, default rtk]: the names, each followed by one space, in the
# order rtk prints them. Nothing when rtk prints no such list, or prints nothing. A name under any
# other table is not rtk's list.
rtk_excluded_commands() {
  "${1:-rtk}" config 2>/dev/null | awk '
  /^\[/ { hooks = ($0 == "[hooks]"); grab = 0; next }
  hooks && /^[[:space:]]*exclude_commands[[:space:]]*=/ { grab = 1 }
  grab { s = $0
         while (match(s, /"[^"]*"/)) { printf "%s ", substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH) }
         if (index(s, "]")) grab = 0 }
'
}
