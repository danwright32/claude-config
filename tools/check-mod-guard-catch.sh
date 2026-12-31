#!/bin/bash
# check-mod-guard-catch.sh <mods dir>: every hook a mod registers at tool.call or tool.check ends in
# a catch built by mod-kit's hooks/hold.ts (#3655).
#
# Why: Claude Code cuts a hook at 10 s of its own time, and skips one that throws. A tool.call or
# tool.check hook with no catch that refuses is then skipped, and the call it was judging RUNS,
# with nothing said to anyone. Measured live on 2026-11-25 (Claude Code 2.1.332, a throwaway mod in
# headless sessions, #3627): a hook with no catch cut at 10 s let the call run in 6 of 6 runs, and a
# catch that refuses held it in 9 of 9. On that day 25 of the 34 such hooks in payload/mods had no
# catch. A rule each mod must remember to follow is one a mod leaves out (L621), so the catch is
# built in one place and this tool fails any tool hook that does not end in it.
#
# What a registration must end in, as hooks/hold.ts spells it:
#   on('tool.call', ...).catch(($, e, next) => cutCall(MOD, e, next))     it can refuse or ask
#   on('tool.check', ...).catch(($, e, next) => cutCheck(MOD, next))      the same at the check
#   on('tool.call', { tool: OWN }, ...).catch(($, e, next) => cutOwn(MOD, next))   its own tool
#   on('tool.call', ...).catch(watchesOnly)                               it only watches the call
#
# A hook before a tool call, at a submitted message, a turn's end, a subagent's end, a permission
# prompt or a refused permission (classic.PreToolUse, classic.UserPromptSubmit, classic.Stop,
# classic.SubagentStop, classic.PermissionRequest, classic.PermissionDenied) can refuse too, and cut
# with no catch it is skipped: the call runs, the message goes in, the turn ends, the subagent
# stops, the prompt waits. One whose own lines can refuse (a block, a decision, a retry, as a key,
# and before a tool call a deny or an ask) ends in one of:
#   on('classic.SubagentStop', ...).catch(($, e, next) => next.called ? next(e) : neverThrows(...))
#                                          a catch of the mod's own, through hold.ts's neverThrows
#   on('classic.Stop', ...).catch(() => cutPasses('why'))   the declared pass, hooks/cutpass.ts
# and fails with no catch, any other catch, watchesOnly, a pass with no reason, or a kit name its
# file does not import from a copy that is mod-kit's. One whose own lines never refuse needs no
# catch, and passes with none; a catch it keeps all the same must still be one of those two or
# watchesOnly, and any other fails. No hook is owed such a catch: the list of them in
# tools/lib/ts_source.py (CATCH_OWED), each entry a mod, event and issue, holds none, and
# tests/test-mod-guard-catch.sh fails any entry put on it. An entry would excuse one hook, and one
# whose hook ends in a catch, or that names no hook left to excuse, fails. What this cannot see
# there, each of which reads as a hook that never refuses or as no hook at all: a hook that
# refuses through a function it calls; a refusal under a computed key ({ ['block']: ... }); one
# assigned to a property (r.block = ...; return r); a hook
# registered through `on` under another name (const hook = on); and a hook at any other classic
# event. Nor can it see whether a mod's own catch refuses or passes: a catch through neverThrows
# that answers nothing is a pass with no reason given, and that mod's tests are what pin it.
#
# What fails, each named with its mod, file and line, by the state reached and not one spelling
# (L247):
#   - a tool.call or tool.check hook with no catch at all;
#   - one with a catch of the mod's own, whatever it answers;
#   - one answering through the catch of the other event (cutCheck at tool.call);
#   - one whose catch names a kit function its file does not import, under that name, from
#     ./mod-kit/hold.ts (a function of the mod's own called cutCall, an import renamed to it, an
#     import that is commented out), or whose hooks/mod-kit/hold.ts is missing or is not mod-kit's
#     hooks/hold.ts byte for byte;
#   - one declared watchesOnly whose own lines answer a refusal (a deny, a decision) or answer the
#     call themselves (a result): such a hook is a guard or an own tool hook, and says so;
#   - a tool.run or tool.judge hook, which also decides whether a call runs and has no shared catch
#     that refuses there written for it yet. A tool.run hook passes with watchesOnly in one shape
#     alone (#6015), read on the source as it is written: its handler, written in place, answers
#     next(e) itself on its only path, with return and next(e) on one line, and before that at most
#     hands e.tool_use_id to functions called by a plain name. Any other fails, one with a comment
#     or a literal in it included;
#   - a registration whose event is not a plain string, or that cannot be read to its end: what
#     cannot be read is never passed over.
#
# What it cannot see, said here so the check's name is not read as wider than it is (L400): a
# tool.call or tool.check hook declared watchesOnly that refuses through a function it calls; a
# hook registered through something other than an `on(` call; and whether the words a mod hands a
# shared catch as its own are true. tests/test-mod-guard-catch.sh covers the second where Claude
# Code is installed, by holding this tool's count of each mod's tool hooks to the one
# `claude plugin validate` gives.
#
# The reading is tools/lib/ts_source.py's guard-catches, shared with every other scan of a mod's
# hooks, so no two of them disagree about what a hook is.
#
# Exit codes, each distinct (L11): 0 every tool hook ends in a shared catch (the counts are
# printed, L98), 1 one does not, or a mod could not be read, 2 the mods folder does not exist, 3 no
# python3 to read the source with.
dir="${1:-}"
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
  echo "check-mod-guard-catch: '${dir:-<none given>}' is not a folder, so nothing was checked." >&2
  exit 2
fi
dir="${dir%/}"
if ! command -v python3 >/dev/null 2>&1; then
  echo "check-mod-guard-catch: python3 is not installed, so no mod's source was read." >&2
  exit 3
fi
# Run isolated (python3 -I), as every caller of ts_source.py does (#3082).
TS_SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/ts_source.py"
KIT="$dir/mod-kit/hooks/hold.ts"

n=0
failed=0
hooks=0
bare=0
tally=""
# The hooks on the other events that can refuse, by what each ends in, and those the owed list excused.
o_own=0; o_pass=0; o_owed=0; o_none=0
owed_names=""; owed_issues=""
for d in "$dir"/*/; do
  [ -f "$d.claude-plugin/plugin.json" ] || continue
  n=$((n + 1))
  name="$(basename "$d")"
  if [ -f "$KIT" ]; then
    out="$(python3 -I "$TS_SOURCE" guard-catches "${d%/}" "$KIT" 2>&1)"
  else
    out="$(python3 -I "$TS_SOURCE" guard-catches "${d%/}" 2>&1)"
  fi
  # The reader's last line is always its count. Without one it did not finish, whatever it exited
  # with, so the mod was not read, and that is a failure rather than nothing found.
  last="$(printf '%s\n' "$out" | tail -n 1)"
  case "$last" in
    read$'\t'*) ;;
    *)
      failed=1
      echo "check-mod-guard-catch: $name's hooks could not be read, so whether each tool hook ends in a shared catch is not known: $(printf '%s' "$out" | tail -n 1)"
      continue
      ;;
  esac
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      read$'\t'*) continue ;;
      other$'\t'*)
        for pair in ${line#other$'\t'}; do
          v="${pair#*=}"
          case "$pair" in
            own=*) o_own=$((o_own + v)) ;;
            pass=*) o_pass=$((o_pass + v)) ;;
            owed=*) o_owed=$((o_owed + v)) ;;
            none=*) o_none=$((o_none + v)) ;;
          esac
        done
        continue
        ;;
      owed$'\t'*)
        rest="${line#owed$'\t'}"
        owed_names="$owed_names$name ${rest%%$'\t'*}"$'\n'
        case " $owed_issues " in *" ${rest#*$'\t'} "*) ;; *) owed_issues="${owed_issues:+$owed_issues }${rest#*$'\t'}" ;; esac
        continue
        ;;
      list$'\t'*)
        failed=1
        echo "check-mod-guard-catch: $name: ${line#list$'\t'}."
        continue
        ;;
    esac
    failed=1
    case "$line" in
      *$'\t'"the classic."*)
        echo "check-mod-guard-catch: $name's hook at /${line%%$'\t'*}: ${line#*$'\t'}. The catches for a hook before a tool call, at a submitted message, a turn's end, a subagent's end, a permission prompt or a refused permission are in the header of mod-kit's hooks/cutpass.ts." ;;
      *)
        echo "check-mod-guard-catch: $name's hook at /${line%%$'\t'*}: ${line#*$'\t'}. The four catches are in the header of mod-kit's hooks/hold.ts, kept in each mod at hooks/mod-kit/hold.ts." ;;
    esac
  done <<< "$out"
  counts="${last#read$'\t'}"
  mine=0
  for pair in $counts; do
    v="${pair#*=}"
    mine=$((mine + v))
    case "$pair" in none-of-them=*) bare=$((bare + v)) ;; esac
  done
  hooks=$((hooks + mine))
  [ "$mine" -eq 0 ] || tally="$tally $name=$mine"
done
if [ "$n" -eq 0 ]; then
  echo "check-mod-guard-catch: no mod (a folder with .claude-plugin/plugin.json) in $dir, so nothing was checked." >&2
  exit 2
fi
[ -f "$KIT" ] || echo "check-mod-guard-catch: no mod-kit in $dir, so each mod's copy of hold.ts was only seen to exist, not held to mod-kit's."
owed_said="$o_owed owed a catch"
if [ "$o_owed" -gt 0 ]; then
  owed_said="$owed_said ($(printf '%s' "$owed_issues" | sed 's/ /, /g'): $(printf '%s' "$owed_names" | sort | paste -sd, - | sed 's/,/, /g'))"
fi
echo "check-mod-guard-catch: $((o_own + o_pass + o_owed + o_none)) hooks that can refuse before a tool call, at a submitted message, a turn's end, a subagent's end, a permission prompt or a refused permission read: $o_own ending in a catch of the mod's own, $o_pass declared to pass when cut, $owed_said, $o_none with none of those."
echo "check-mod-guard-catch: $n mods checked in $dir, $hooks tool.call, tool.check and tool.run hooks read, $bare not ending in a shared catch. Hooks per mod:${tally:- none}"
exit "$failed"
