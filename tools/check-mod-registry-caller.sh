#!/bin/bash
# check-mod-registry-caller.sh <mods dir>: no mod can read a list from the session registry that
# names no session as the caller's (#4476).
#
# Why: a mod leaves itself out of the registry's list by `selfId`, or looks itself up by it. The
# registry once answered `selfId: null` from a module that held no record (freshly loaded, its start
# not finished or failed). Every record's id differs from null, so a reader then took this session's
# own record for another session's: the collision guard refused a builder's edit as colliding with
# its own parent session (#4383), and every other mod that reads `selfId` makes the same comparison.
# The registry names the caller in every list or refuses the list, and this tool fails what would
# undo that.
#
# What fails, each named with its file and line:
#   - the registry's contract (session-registry/types/index.d.ts) declaring `selfId` as anything but
#     `string`, exactly once. Then every reader can be handed no id, so each is named too;
#   - a line of the registry's own code that gives `selfId` together with something that can be
#     absent or forced: null, undefined, `?.`, `??`, `||`, a cast (`as`), a non null `!`;
#   - a mod declaring `selfId` in a type of its own as optional or as null, undefined, unknown or
#     any, in its code or its own contract: a private type can say what the registry's cannot;
#   - a mod's file that reads `selfId` and reaches `sessions` through a cast (`as unknown as
#     { sessions ...`, `as any`), so the registry's type does not hold what it reads.
#
# What it cannot see, said here so its name is not read as wider than it is: whether the registry
# answers as its contract says while running (its own tests hold that); a registry loaded from
# before #4476, which a session that reloads each mod alone can still be running; a list handed on
# through a function to code that types it afresh; and a test's stand in for the registry, which
# may answer what the real one never does.
#
# Exit codes: 0 every reader is named and none can read an absent id (the count is printed);
# 1 at least one finding; 2 the folder, the registry or its contract is missing, or no mod reads
# `selfId` at all, so nothing was checked, which is never a pass; 3 python3 is not installed.
dir="${1:-}"
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
  echo "check-mod-registry-caller: '${dir:-<none given>}' is not a folder, so nothing was checked." >&2
  exit 2
fi
dir="${dir%/}"
if ! command -v python3 >/dev/null 2>&1; then
  echo "check-mod-registry-caller: python3 is not installed, so no mod's source was read." >&2
  exit 3
fi
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"
exec python3 -I "$LIB/registry_caller.py" "$dir"
