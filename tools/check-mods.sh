#!/bin/bash
# check-mods.sh <mods dir | one mod's dir>: hold every mod in a folder to what Claude Code itself accepts
# (claude-config#606). A mod is a folder holding .claude-plugin/plugin.json. Each one is run through
# `claude plugin validate`, and through `claude plugin test` when it carries any *.test.ts or
# *.test.tsx of its own. Both commands' exit codes were measured on 2.1.288 before this relied on
# them (2026-10-03): validate exits 1 on a bad event name and on a missing module, test exits 1 on
# a failing test.
#
# Exit codes, each distinct so a caller can never read one as another (L11, L53):
#   0  every mod passed (the count is printed)
#   1  at least one mod failed, each named with the engine's reason
#   2  the mods folder does not exist, or what was asked cannot be run as given: a name after it that
#      is not a mod there or is named twice, names after one mod's own folder, or a round
#      (CHECK_MODS_ROUND) with no names or a name that could leave its folder (#3622). Nothing checked.
#   3  UNMEASURED: mods are present but there is no claude command to ask (L411, L490)
#   4  UNMEASURED: claude answered that hooks modules are switched off in this process (its cached
#      rollout switch, cachedGrowthBookFeatures.tengu_plugin_hooks_modules in the user's
#      .claude.json, or a setting such as disableAllHooks), which no test can set; the engine's
#      words are printed (#740). A definite failure of another mod outranks it, as it outranks 3.
#   5  no mods: the folder holds none, so nothing was checked, which is never a pass (#3105, L98).
#      Handed one mod's own folder, it checks that mod alone, its dependencies read beside it.
#   6  CHECK_MODS_REQUIRE_CLAUDE=1 promised a working claude and the mods could not be checked with
#      one: 3 or 4 above, where the caller installed Claude Code for exactly this (#3297).
#
# A whole folder passing on a claude records that build as the one the mods last passed on, in this
# Mac's ~/.claude/state (CHECK_MODS_LAST_PASSED moves it, set empty turns it off), and a whole folder
# run on another build says so in its first line (#3297, LAST_PASSED below).
#
# check-mods.sh <mods dir> <mod> [<mod> ...] checks only the named mods of the folder, each exactly as
# above (#3622): the real tree's parts. Such a run records nothing by itself; given CHECK_MODS_ROUND,
# it joins its round, and the part completing a whole pass of the folder records it
# (round_pass_write below).
#
# CLAUDE_BIN names the claude command; left unset it is found on PATH, then at ~/.local/bin/claude.
# TSC_BIN names a TypeScript compiler for the strict type check; left unset it is the compiler pinned
# in tools/typescript (#803), which a checkout without it gets automatically from the clone's shared
# install (tools/lib/pinned-compiler.sh, #1496), else tsc on PATH.
# CHECK_MODS_FAILURE_OUTPUT moves where each refused or failed mod's whole output is kept, or set
# empty turns that off (#1788, below).
# CHECK_MODS_TS_DIR moves where the pin, the pinned Claude Code types (claude-code-types/) and the
# record of known type errors are read from, for tests. Nothing is read from an installed copy of a
# mod (#953), so the same tree gives the same verdict on any machine and in CI.
# A refusal from the engine carries how busy the machine was (claude-config#1083, L356). On a loaded
# Mac, mods were reported as "the file did not load" and passed alone minutes later, and nothing on
# the line said so. Read through the one shared reader (LOAD_AVERAGE_CMD and LOAD_AVERAGE_CORES set
# it for tests). Missing, every failure says the figure is missing rather than leaving it out.
_cm_load_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/load-average.sh"
if [ -f "$_cm_load_lib" ]; then
  . "$_cm_load_lib"
else
  load_average_note(){ printf 'load average could not be read: %s is missing' "$_cm_load_lib"; }
fi
# A refused or failed mod's WHOLE engine output is kept, and its line names the file (#1788, L297):
# the line carries three verdict lines at most, and a failure seen once (the ones behind #1778) left
# nothing else to diagnose from. CHECK_MODS_FAILURE_OUTPUT moves the folder, or set EMPTY turns the
# record off (`-`, not `:-`). The default sits beside the runner's suite timings, outside the config
# directory, which mirrors itself to the other Mac.
KEPT_DIR="${CHECK_MODS_FAILURE_OUTPUT-${XDG_CACHE_HOME:-$HOME/.cache}/claude-config/mod-test-failures}"
# Kept by age per mod (and per check, validate or test), never the newest 20 overall (#2959, as
# #2895 did for the runner's flaky suites, L202): one noisy mod's failures evicted every other mod's
# only saved one. A copy stays for 30 days, or while it is among the newest 3 of its own mod and check
# however old, and 20 MB bounds the folder whatever the ages, oldest first. The same three numbers
# as run-all-tests.sh, read by hooks/lib/kept-output.sh.
KEPT_OUTPUT_MAX_DAYS=30
KEPT_OUTPUT_PER_LABEL=3
KEPT_OUTPUT_MAX_KB=20480
_cm_kept_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/kept-output.sh"
if [ -f "$_cm_kept_lib" ]; then
  . "$_cm_kept_lib"
else
  kept_output_save(){ cat > /dev/null; KEPT_OUTPUT_PATH=""; KEPT_OUTPUT_WHY="$_cm_kept_lib is missing"; return 1; }
fi
# kept_note <mod> <what refused it> <output>: where its whole output was kept, or why it was not.
kept_note(){
  if [ -z "$KEPT_DIR" ]; then
    printf 'whole output not kept: CHECK_MODS_FAILURE_OUTPUT is empty'
  elif kept_output_save "$KEPT_DIR" "$1-$2" <<< "$3"; then
    printf 'whole output kept in %s' "$KEPT_OUTPUT_PATH"
  else
    printf 'whole output could not be kept: %s' "$KEPT_OUTPUT_WHY"
  fi
}

dir="${1:-}"
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
  echo "check-mods: '${dir:-<none given>}' is not a folder, so nothing was checked." >&2
  exit 2
fi
dir="${dir%/}"
# Names after the folder check those mods of it and no other (#3622): the real tree's parts each hand
# over the mods dealt to them, since one run over every mod read 490 and 667 s on a runner on
# 2026-11-25. Each named
# mod is checked exactly as in a whole folder's run. A name that is not a mod there, or one named
# twice, is refused before anything is checked, never skipped (L100).
shift
named=("$@")
round="${CHECK_MODS_ROUND:-}"
if [ "${#named[@]}" -gt 0 ]; then
  for m in "${named[@]}"; do
    if [ -z "$m" ] || [ "${m#*/}" != "$m" ] || [ "${m#.}" != "$m" ] || [ ! -f "$dir/$m/.claude-plugin/plugin.json" ]; then
      echo "check-mods: '$m' is not a mod in $dir (a folder directly inside it holding .claude-plugin/plugin.json), so nothing was checked." >&2
      exit 2
    fi
  done
  dup="$(printf '%s\n' "${named[@]}" | LC_ALL=C sort | uniq -d | paste -sd' ' -)"
  if [ -n "$dup" ]; then
    echo "check-mods: $dup named more than once, so nothing was checked." >&2
    exit 2
  fi
fi
# CHECK_MODS_ROUND names the run the parts belong to, so their passes can be put together into the
# record of the build every mod last passed on (LAST_PASSED below). Only parts have a round: a whole
# folder records by itself.
if [ -n "$round" ]; then
  if [ "${#named[@]}" -eq 0 ]; then
    echo "check-mods: CHECK_MODS_ROUND is for a run of named mods, a part of a round, and this run names none; a whole folder records its own pass. Nothing was checked." >&2
    exit 2
  fi
  case "$round" in
    *[!A-Za-z0-9._-]*|.*) echo "check-mods: CHECK_MODS_ROUND '$round' may hold only letters, digits, dots, dashes and underscores, and not start with a dot, since it names a folder. Nothing was checked." >&2; exit 2 ;;
  esac
fi

mods=()
# One mod's own folder is checked as that one mod (#3105), its dependencies read from the folder
# holding it, as they are for every mod in a mods folder. The path is made absolute first, so a mod
# handed as "." still has a name, and logically, so a link to a mod (a folder of links, #2417) reads
# its dependencies beside the link rather than beside the mod it points at.
scope=""
if [ -f "$dir/.claude-plugin/plugin.json" ] && [ "${#named[@]}" -gt 0 ]; then
  echo "check-mods: $dir is one mod's own folder, so it has no mods to name. Hand the folder holding it, then the names. Nothing was checked." >&2
  exit 2
elif [ -f "$dir/.claude-plugin/plugin.json" ]; then
  one="$(cd "$dir" && pwd)"
  dir="$(dirname "$one")"
  mods=("$one")
  scope="1 mod checked: $(basename "$one"), its dependencies read from $dir"
  whole_folder=0
else
  # Every mod of the folder is listed, named or not: a round's record needs all of them (#3622).
  folder_mods=()
  for d in "$dir"/*/; do
    [ -f "$d.claude-plugin/plugin.json" ] || continue
    folder_mods+=("$(basename "$d")")
    if [ "${#named[@]}" -eq 0 ] || printf '%s\n' "${named[@]}" | grep -qxF "$(basename "$d")"; then mods+=("${d%/}"); fi
  done
  whole_folder=1
  if [ "${#named[@]}" -gt 0 ]; then
    whole_folder=0
    scope="${#mods[@]} of ${#folder_mods[@]} mods checked in $dir: $(printf '%s\n' "${mods[@]}" | sed 's#.*/##' | paste -sd, - | sed 's/,/, /g')"
  fi
fi
n=${#mods[@]}
# A run that checks no mod is not a pass (#3105, L98): handed one mod's subfolder, or any folder with
# no mod in it, "0 mods checked" and exit 0 read as a type check that passed.
if [ "$n" -eq 0 ]; then
  echo "check-mods: no mods in $dir, so nothing was checked. A mod is a folder holding .claude-plugin/plugin.json, and neither $dir nor any folder directly inside it holds one. To check one mod, hand it the mod's own folder (for example: bash tools/check-mods.sh payload/mods/<mod>), or a folder of links to it and to each mod its plugin.json depends on." >&2
  exit 5
fi
scope="${scope:-$n mods checked in $dir}"

# The claude command, found once, here, so the build it is can be said in the run's first line (#3297).
bin="${CLAUDE_BIN:-}"
if [ -z "$bin" ]; then
  bin="$(command -v claude 2>/dev/null || true)"
  [ -n "$bin" ] || { [ -x "$HOME/.local/bin/claude" ] && bin="$HOME/.local/bin/claude"; }
fi
cc_now=""
[ -n "$bin" ] && [ -x "$bin" ] && cc_now="$("$bin" --version 2>/dev/null | head -n 1 | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+' || true)"
LAST_PASSED="${CHECK_MODS_LAST_PASSED-$HOME/.claude/state/mods-last-passed.tsv}"
LAST_MEASURED="${LAST_PASSED:+$LAST_PASSED.measured}"
last_passed_note(){
  local was="" when="" seen="" seen_on="" seen_round=""
  [ -n "$LAST_PASSED" ] && [ -n "${1:-}" ] && [ -f "$LAST_PASSED" ] || return 0
  IFS=$'\t' read -r was when < "$LAST_PASSED" 2>/dev/null || true
  [ -n "$was" ] && [ "$was" != "$1" ] || return 0
  [ ! -f "$LAST_MEASURED" ] || IFS=$'\t' read -r seen seen_on seen_round < "$LAST_MEASURED" 2>/dev/null || true
  if [ "$seen" = "$1" ] && { [ -z "$round" ] || [ "$seen_round" != "$round" ]; }; then
    echo "check-mods: the mods were already checked on Claude Code $1${seen_on:+ on $seen_on} on this Mac, and have not all passed on it since: they last passed on $was${when:+ on $when}."
    return 0
  fi
  echo "check-mods: Claude Code changed since the mods last passed on this Mac: they passed on Claude Code $was${when:+ on $when}, and $1 is installed now. Read a failure below as that change first, before looking for a commit to blame."
}
last_passed_write(){   # $1 = build: written beside the record and moved over it, so a run killed halfway leaves the old one
  local tmp=""
  [ -n "$LAST_PASSED" ] && [ -n "${1:-}" ] || return 0
  mkdir -p "$(dirname "$LAST_PASSED")" 2>/dev/null && tmp="$(mktemp "$LAST_PASSED.XXXXXX" 2>/dev/null)" \
    && printf '%s\t%s\n' "$1" "$(date +%Y-%m-%d)" > "$tmp" && mv -f "$tmp" "$LAST_PASSED" && return 0
  [ -z "$tmp" ] || rm -f "$tmp"
  echo "check-mods: the pass above could not be recorded in $LAST_PASSED as the build the mods last passed on." >&2
  return 1
}
last_measured_write(){
  local tmp="" seen=""
  [ -n "$LAST_MEASURED" ] && [ -n "${1:-}" ] || return 0
  [ ! -f "$LAST_MEASURED" ] || IFS=$'\t' read -r seen _ < "$LAST_MEASURED" 2>/dev/null || true
  [ "$seen" != "$1" ] || return 0
  mkdir -p "$(dirname "$LAST_MEASURED")" 2>/dev/null && tmp="$(mktemp "$LAST_MEASURED.XXXXXX" 2>/dev/null)" \
    && printf '%s\t%s\t%s\n' "$1" "$(date +%Y-%m-%d)" "$round" > "$tmp" && mv -f "$tmp" "$LAST_MEASURED" && return 0
  [ -z "$tmp" ] || rm -f "$tmp"
  echo "check-mods: this run could not be recorded in $LAST_MEASURED as the build the mods were last checked on." >&2
  return 1
}
# A PART'S PASS, PUT TOGETHER WITH THE REST OF ITS ROUND (#3622). The record above still says one
# thing: every mod in the folder passed on that build on this Mac. A part checks only some, so it never
# writes the record from its own pass. It leaves the mods it passed and the build in a file of its
# round (CHECK_MODS_ROUND, the run the parts belong to), written whole and then moved into place, and
# then reads every file of the round: when they name every mod now in the folder, all on the build
# installed now, the round is one whole pass and the record is written, by last_passed_write as a
# whole run writes it. A failing or unmeasured part leaves no file, so its round never records.
# There is no lock to be left held by a part that dies (L409): each part writes its own file before it
# reads the others, so of two finishing at once the one reading last sees both, and if both do, both
# move the same line into place. A part killed before its file is moved in leaves only a file named
# .writing.*, which is never read. A round that never completed is removed after a day by the next
# part to write one.
round_pass_write(){   # $1 = build
  local rounds="$LAST_PASSED.rounds" rd tmp passed missing m
  [ -n "$LAST_PASSED" ] && [ -n "${1:-}" ] && [ -n "$round" ] || return 0
  rd="$rounds/$round"
  if ! mkdir -p "$rd" 2>/dev/null || ! tmp="$(mktemp "$rd/.writing.XXXXXX" 2>/dev/null)"; then
    echo "check-mods: the pass above could not be recorded in round $round in $rounds, so this round will not record the build the mods last passed on." >&2
    return 1
  fi
  find "$rounds" -mindepth 1 -maxdepth 1 -type d ! -name "$round" -mtime +0 -exec rm -rf {} + 2>/dev/null
  if ! { printf '%s\n' "${mods[@]}" | sed 's#.*/##' | awk -v b="$1" '{ print b "\t" $0 }' > "$tmp" && mv -f "$tmp" "$rd/part.${tmp##*.}"; }; then
    rm -f "$tmp"
    echo "check-mods: the pass above could not be recorded in round $round in $rounds, so this round will not record the build the mods last passed on." >&2
    return 1
  fi
  passed="$(find "$rd" -mindepth 1 -maxdepth 1 -type f -name 'part.*' 2>/dev/null | grep -E '/part\.[A-Za-z0-9]{6}$' \
    | while IFS= read -r f; do cat "$f" 2>/dev/null; done | awk -F'\t' -v b="$1" '$1 == b { print $2 }' | LC_ALL=C sort -u)"
  missing=0
  for m in "${folder_mods[@]}"; do
    printf '%s\n' "$passed" | grep -qxF "$m" || { missing=1; break; }
  done
  [ "$missing" -eq 0 ] || return 0
  last_passed_write "$1" || return 1
  rm -rf "$rd" 2>/dev/null
  return 0
}
# The note is said by a whole folder's run, and by a part of a round, whose round is a whole one.
{ [ "$whole_folder" -eq 1 ] || [ -n "$round" ]; } && last_passed_note "$cc_now"
# CHECK_MODS_REQUIRE_CLAUDE=1 is a caller's promise that a working claude is here, made where the pull
# request checks install one for the mods (#3297). With it, a run that could not check the mods with
# claude is a failure, exit 6, rather than UNMEASURED: on that runner it means the install broke, and
# an UNMEASURED line inside a green check is read by nobody.
require_claude="${CHECK_MODS_REQUIRE_CLAUDE:-}"

# Every mod ships its own tsconfig.json (Dan, 2026-10-04, after #638). Without one, Claude Code
# generates it in the installed copy, and the sync sends that up to main as a local edit. This needs
# only the filesystem, so it is checked before the claude lookup and holds on a machine with none.
failed=0
for d in "${mods[@]}"; do
  if [ ! -f "$d/tsconfig.json" ]; then
    echo "check-mods: $(basename "$d") has no tsconfig.json; every mod ships its own, or the copy Claude Code generates is sent up as a local edit"
    failed=1
  fi
done

# No mod hooks an event Claude Code's built-in security default sends past the user tier every mod
# loads in (#875). Seated outermost for a Team or Enterprise organization, it routes each of these
# straight to the tier beneath, so a mod's hook on one never runs, and nothing says so but a debug log
# line. Its own code in 2.1.292: e("classic.*",(n,o,t)=>t.to(o,"append")), and the same for each name
# below. Both Macs keep it out of first place with a managed settings file (#876), so these hooks run
# there, but only while that file is in place: each is listed by mod and event in BYPASS_KNOWN with
# the issue deciding it, so depending on the file is a decision, never an accident. Filesystem only, so it holds on CI's runner too; where a claude binary is found,
# the list is compared with that build's own routes below.
#
# Each line: the route, a tab, and the first build known to route it (0 for every build #875 met).
# Builds differ (#1185): 2.1.299 added prompt.attachment and session.compact, which 2.1.296 did not
# route (2.1.297 and 2.1.298 were never measured). 2.1.331 added session.info and session.redact
# (#3508), measured on 2026-11-23 against the builds then installed on the personal MacBook: 2.1.327
# to 2.1.330 do not route them (2.1.300 to 2.1.326 were never measured). 2.1.333 added
# state.get{plugin=engine} (#4012), measured on 2026-11-30 against the builds then installed on the
# personal MacBook: 2.1.331 and 2.1.332 do not route it, and 2.1.333 routes every other route listed
# here and none besides. The hook check just below
# uses EVERY route whatever build is installed, so a hook that is dead on the newest build fails on
# every Mac and on CI; only the comparison with an installed build further down holds that build to
# the routes listed for it.
#
# A route can carry a matcher, written as Claude Code writes it (session.append{door=attachment}):
# the guard's handler then hears only the calls whose fields match, and so does a mod's hook with
# one. A hook hears a route's calls unless the two name one field with different values, so a hook on
# session.append with no door is passed over on these doors and runs on the others (#3697), and a
# hook on state.get that names no plugin is passed over on the calls whose plugin is engine. Read
# from the builds installed on the personal MacBook on 2026-11-25, 2.1.330 to 2.1.332, each of which
# routes every route below that has no build of its own, and 2.1.328, read from CI's output on
# 2026-11-26 (pull request 3784), routes them too; builds before 2.1.328 were never read for the
# routes #3697 added (the session.append doors, telemetry.log and session.identity), so they are held
# from the list's earliest build, which reports more, never less. The documentation says
# telemetry.log is passed over from 2.1.328; no build before it was read.
# session.identity's handler refuses a user tier caller and routes every other, so no call of it
# reaches a user tier hook.
BYPASSED_ROUTES_SINCE="attribution.text	0
classic.*	0
prompt.attachment	2.1.299
prompt.compose	0
prompt.context	0
prompt.section	0
session.append{door=attachment}	0
session.append{door=compaction}	0
session.append{door=hook-context}	0
session.compact	2.1.299
session.identity	0
session.info	2.1.331
session.redact	2.1.331
settings.*	2.1.336
settings.read	0
skill.prompt	0
state.get{plugin=engine}	2.1.333
telemetry.log{to=collector}	0"
# The routes the security default sends past the user tier for SOME of their calls (#3697): its
# handler routes on a condition (a call from the Skill tool, a caller in the prepend or append tier,
# its own reads) and hands every other call to the tier beneath. A hook on one runs, but not for
# those calls. Read from the installed builds 2.1.330 to 2.1.332, each routing all of them, and for
# 2.1.328 from CI's output on 2026-11-26 (pull request 3784), which routes every one but fs.list, so
# fs.list is held from 2.1.330 (2.1.329 was never read). The routes in the list above were read
# from the same sources, and 2.1.328 routes every one of them its build allows. 2.1.333, read on
# the personal MacBook on 2026-11-30, routes these seven and no other for some of its calls.
BYPASSED_SOME_SINCE="env.get	0
fs.list	2.1.330
fs.stat{resolve=true}	0
session.append{door=note}	0
session.append{door=tool-message}	0
ui.log	0
wasm.compile	0"
# What the documentation names as passed over, so a route it names that the reading of a build cannot
# find is said on a line of its own (#3697): either the reading misses a shape the route is written
# in, or the build does not route it. From the table "Know which hooks of a user's mod don't run" on
# code.claude.com/docs/en/plugins/mods/admin, read on 2026-11-25, each held from the build the page
# gives or else the one the lists above hold it from, and from the guard's own readme for session.info, session.redact and session.identity. A route
# named without a matcher is found when the build routes the event with any matcher.
DOCUMENTED_ROUTES_SINCE="attribution.text	0
classic.*	0
prompt.attachment	2.1.299
prompt.compose	0
prompt.context	0
prompt.section	0
session.append{door=attachment}	0
session.append{door=compaction}	0
session.append{door=hook-context}	0
session.compact	2.1.299
session.identity	0
session.info	2.1.331
session.redact	2.1.331
settings.read	0
skill.prompt	0
telemetry.log	2.1.328"
BYPASS_KNOWN="${CHECK_MODS_BYPASS_KNOWN:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/sec-default-bypassed-hooks.tsv}"
# Whether build $1 is at least build $2, compared number by number (2.1.40 is before 2.1.299).
build_at_least(){   # $1 = build  $2 = first build
  [ "$2" = 0 ] && return 0
  awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, "."); k = (n > m ? n : m)
    for (i = 1; i <= k; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
    exit 0 }'
}
# The routes build $1 is held to: those first routed at or before it, or every one when $1 is empty.
routes_for_build(){   # $1 = build, or empty when it could not be read  $2 = a list above (default: every call)
  local r since
  while IFS=$'\t' read -r r since; do
    [ -n "$r" ] || continue
    if [ -z "$1" ] || build_at_least "$1" "$since"; then printf '%s\n' "$r"; fi
  done <<< "${2-$BYPASSED_ROUTES_SINCE}"
}
# Every hook of one mod by its key, with the routes it hears, in one pass: the two lists are read
# into a table once, however many hooks the mod has. Three rounds of the lessons review of #3697
# landed on the same shape, five small helpers that each ran their own text tools once per hook for
# every route, so the cost grew with hooks times routes and each fix moved it to the next helper.
# It reads events_of's lines and prints one line per key, in byte order: the key, the every call
# routes it hears, then the some call routes it hears, each list joined by spaces. A key that hears
# nothing is printed too, since the check for a listed hook that is gone needs every key. The three
# are parted by the unit separator (0x1f), which read does not treat as white space, so an empty
# list stays an empty field; a tab would close up around it.
# A hook's key is its event with the part of its matcher a route reads: only a field some route of
# its event matches on is kept, so the key changes only where a route reads the matcher. A hook
# hears a route when its event and the route's can name one event (classic.* is a pattern, and a dot
# in the others is a dot) and no field both match on has two different values.
#
# A hook's event can be a pattern too (#4016): Claude Code takes '*' for every event, '<namespace>.*'
# for the events under a name, and a name or such a pattern negated with a leading '!', and its
# own validator keys such a hook as it is written (session.*, !tool.*, state.get{plugin=*}; read from
# `claude plugin validate` on 2.1.335). A pattern hook hears every listed route it covers, so it is
# keyed by the pattern and reported once with those routes. Two readings come from the documentation
# (code.claude.com/docs/en/plugins/mods/events, "Filter which events a hook handles", read on
# 2026-12-03): '*' "matches most events, but not the telemetry events", so a hook on '*' is not held
# to telemetry.log; and a matcher's { plugin: '*' } is "every mod", said there of the events that
# draw and press, so a plugin written '*' hears a route whatever plugin the route names. Whether
# that holds for state.get, and whether a negation or 'telemetry.*' is handed the telemetry events,
# the documentation does not say: each is read the way that reports the hook. A star in any other
# matcher field is one value ("A string matches one value").
hooks_heard(){   # stdin = events_of's lines  $1 = the every call list  $2 = the some call list
  perl -e '
    # The event of a route or hook key, and its matcher pairs (k=v joined by commas, empty for none).
    sub parts {
      my ($k) = @_;
      my $i = index($k, "{");
      return ($k, "") if $i < 0;
      return (substr($k, 0, $i), $k =~ /\}\z/ ? substr($k, $i + 1, length($k) - $i - 2) : "");
    }
    # Whether two event names can name one event, where a star in either stands for any run of
    # characters: walked a character at a time from ($i, $j), each pair of places worked out once.
    sub meets_at {
      my ($a, $b, $i, $j, $seen) = @_;
      return $seen->{"$i,$j"} //= do {
        if ($i == @$a && $j == @$b) { 1 }
        elsif ($i < @$a && $a->[$i] eq "*") { (meets_at($a, $b, $i + 1, $j, $seen) || ($j < @$b && meets_at($a, $b, $i, $j + 1, $seen))) ? 1 : 0 }
        elsif ($j < @$b && $b->[$j] eq "*") { (meets_at($a, $b, $i, $j + 1, $seen) || ($i < @$a && meets_at($a, $b, $i + 1, $j, $seen))) ? 1 : 0 }
        elsif ($i < @$a && $j < @$b && $a->[$i] eq $b->[$j]) { meets_at($a, $b, $i + 1, $j + 1, $seen) }
        else { 0 }
      };
    }
    # Whether a hook registered on $h hears any call of the route event $r. Each is cached, since a
    # mod registers few events and the lists are short.
    my %covers;
    sub covers {
      my ($h, $r) = @_;
      return $covers{"$h\n$r"} //= do {
        if ($h =~ /\A!(.*)\z/s) {
          # A negation hears every event but the ones the rest of it names, so it misses a route
          # only when that rest takes in the whole of the route.
          my $re = join(".*", map { quotemeta } split(/\*/, $1, -1));
          $r =~ /\A$re\z/s ? 0 : 1;
        }
        # A hook on every event is not handed the telemetry events, which are hooked by name.
        elsif ($h eq "*" && $r =~ /\Atelemetry\./) { 0 }
        else { meets_at([ split //, $h ], [ split //, $r ], 0, 0, {}) }
      };
    }
    my @lists;
    for my $text (@ARGV[0, 1]) {
      my @routes;
      for my $line (split /\n/, $text) {
        my ($r) = split /\t/, $line;
        next unless defined $r && length $r;
        my ($ev, $p) = parts($r);
        push @routes, { name => $r, ev => $ev, pairs => [ grep { length } split(/,/, $p) ] };
      }
      push @lists, \@routes;
    }
    # The fields any route of an event matches on, as ",a,b,", worked out once per event.
    my %fields;
    sub fields_of {
      my ($ev) = @_;
      return $fields{$ev} //= do {
        my %f;
        for my $l (@lists) {
          for my $r (@$l) {
            next unless covers($ev, $r->{ev});
            for my $p (@{ $r->{pairs} }) { $f{$1} = 1 if $p =~ /\A([^=]*)=/; }
          }
        }
        "," . join(",", sort keys %f) . ",";
      };
    }
    # The routes of one list a hook key hears, joined by spaces, in the order of the list.
    sub heard {
      my ($key, $routes) = @_;
      my ($kev, $kp) = parts($key);
      my $hp = ",$kp,";
      my @out;
      ROUTE: for my $r (@$routes) {
        next unless covers($kev, $r->{ev});
        for my $p (@{ $r->{pairs} }) {
          my ($k) = $p =~ /\A([^=]*)/;
          # A plugin written as a star is every plugin, so it is never a different value.
          next if $k eq "plugin" && index($hp, ",plugin=*,") >= 0;
          next ROUTE if index($hp, ",$k=") >= 0 && index($hp, ",$p,") < 0;
        }
        push @out, $r->{name};
      }
      return join(" ", @out);
    }
    my %keys;
    while (my $line = <STDIN>) {
      chomp $line;
      my ($ev, $pairs) = split /\t/, $line, 2;
      next unless defined $ev && length $ev;
      my $f = fields_of($ev);
      my %kept;
      for my $p (split /,/, defined $pairs ? $pairs : "") {
        next unless length $p;
        my ($k) = $p =~ /\A([^=]*)/;
        $kept{$p} = 1 if index($f, ",$k,") >= 0;
      }
      my $kept = join(",", sort keys %kept);
      $keys{ length $kept ? $ev . "{" . $kept . "}" : $ev } = 1;
    }
    for my $key (sort keys %keys) {
      print join("\x1f", $key, heard($key, $lists[0]), heard($key, $lists[1])), "\n";
    }' "$1" "$2"
}
# Every event a mod's own hook files register, one per line: on('<event>' in command position, in
# hooks/ outside its tests, with whole comment lines taken out first so a comment naming one is not
# one. Only a line that IS a comment is taken out: a // later in a line may be inside a string (a
# URL), and cutting there would hide a hook after it (lessons review of #879). A trailing comment
# naming an event is read as a hook, which fails loudly rather than passing a dead one.
# Each line: the event, a tab, and the hook's matcher where it is an object literal written before
# the handler, as k=v pairs joined by commas (#3697). Only a field whose value is a string, true or
# false is kept: one the reading cannot see is left out, so the hook is read as hearing more calls,
# and a hook it cannot place is reported rather than passed.
events_of(){   # $1 = mod dir
  perl -MFile::Find -e '
    my @f;
    find(sub { push @f, $File::Find::name if -f $_ && /\.tsx?$/ && !/\.test\.tsx?$/ }, $ARGV[0]) if -d $ARGV[0];
    for my $f (sort @f) {
      open(my $h, "<", $f) or die "cannot read $f: $!\n";
      local $/; my $s = <$h>; close $h;
      $s =~ s{^[ \t]*//[^\n]*}{}mg;
      while ($s =~ /(?<![\w.\$])on\(\s*[\x27"](!?[A-Za-z][\w.*]*|\*)[\x27"](?:\s*,\s*\{([^{}]*)\})?/g) {
        my ($ev, $m) = ($1, $2 // "");
        my @p;
        for my $kv (split /,/, $m) {
          next unless $kv =~ /^\s*[\x27"]?(\w+)[\x27"]?\s*:\s*(?:\x27([^\x27]*)\x27|"([^"]*)"|(true|false))\s*$/;
          push @p, "$1=" . ($2 // $3 // $4);
        }
        print "$ev\t" . join(",", sort @p) . "\n";
      }
    }' "$1/hooks"
}
known_bypass=""
if [ -f "$BYPASS_KNOWN" ]; then
  # Each line: mod, event, and why it stays, which begins with the issue deciding it (L675, L129).
  bad_known="$(awk -F'\t' '!/^#/ && NF > 0 && (NF < 3 || $3 !~ /^#[0-9]+:? [A-Za-z]/) { print NR }' "$BYPASS_KNOWN" | paste -sd, -)"
  if [ -n "$bad_known" ]; then
    echo "check-mods: $BYPASS_KNOWN line(s) $bad_known need a mod, an event and a reason that begins with the issue deciding it (#123: why)"
    failed=1
  fi
  known_bypass="$(awk -F'\t' '!/^#/ && NF >= 2 { print $1 "\t" $2 }' "$BYPASS_KNOWN")"
fi
for d in "${mods[@]}"; do
  name="$(basename "$d")"
  if ! evs="$(events_of "$d")"; then
    echo "check-mods: $name: could not read its hook files to see which events they register (the reason is above), so it was stopped"
    failed=1
    continue
  fi
  # Each hook by its key (the event, with the part of its matcher a route reads) and the routes it
  # hears, worked out for the whole mod in one process (#3697).
  if ! heard_lines="$(hooks_heard "$BYPASSED_ROUTES_SINCE" "$BYPASSED_SOME_SINCE" <<< "$evs")"; then
    echo "check-mods: $name: could not work out which routes its hooks hear (the reason is above), so it was stopped"
    failed=1
    continue
  fi
  keys=""
  # Read line by line, never word split: classic.* would be expanded as a file pattern. The fields
  # are parted by the unit separator, so a hook that hears no every call route keeps that field empty.
  while IFS=$'\x1f' read -r ev every some; do
    [ -n "$ev" ] || continue
    keys="$keys$ev
"
    [ -n "$every$some" ] || continue
    if printf '%s\n' "$known_bypass" | grep -qxF "$name	$ev"; then continue; fi
    how="sends past the user tier mods load in"
    [ -n "$every" ] || how="sends past the user tier mods load in for some of its calls"
    heard="$every${every:+${some:+ }}$some"
    case "${ev%%\{*}" in
      *\**|!*)
        # A pattern hook goes on running for the other events it covers, so its line names the
        # listed calls it covers and claims the dependence on the file for those alone (#4016).
        covers="$every, which Claude Code's built-in security default sends past the user tier mods load in"
        [ -n "$every" ] || covers="$some, which Claude Code's built-in security default sends past the user tier mods load in for some of their calls"
        [ -z "$every" ] || [ -z "$some" ] || covers="$covers, and $some, which it sends past for some of their calls,"
        echo "check-mods: $name hooks the pattern $ev, which covers $covers wherever it sits first (#875), so it runs on those only while /Library/Application Support/ClaudeCode/managed-settings.json keeps it out of first place (#876). Hook the events it needs by name, each one that reaches a mod (tool.check for a PreToolUse check, turn.complete, command.run, session.end), or list it in $BYPASS_KNOWN with the issue deciding it."
        ;;
      *)
        as=""
        case "$heard" in *\{*) as=" (as it routes $heard)" ;; esac
        echo "check-mods: $name hooks $ev, which Claude Code's built-in security default $how$as wherever it sits first (#875), so it runs only while /Library/Application Support/ClaudeCode/managed-settings.json keeps it out of first place (#876). Move it to an event that reaches a mod (tool.check for a PreToolUse check, turn.complete, command.run, session.end), or list it in $BYPASS_KNOWN with the issue deciding it."
        ;;
    esac
    failed=1
  done <<< "$heard_lines"
  # A listed hook this mod no longer registers: the line comes down, or it would excuse the next one.
  while IFS= read -r ev; do
    [ -n "$ev" ] || continue
    if ! printf '%s\n' "$keys" | grep -qxF "$ev"; then
      echo "check-mods: $name no longer hooks $ev, so its line in $BYPASS_KNOWN must come down."
      failed=1
    fi
  done <<< "$(printf '%s\n' "$known_bypass" | awk -F'\t' -v m="$name" '$1 == m { print $2 }')"
done

# What an engine.create hook returns, the built $ spread with what the mod adds, is never cast
# (#833). A cast to never passes any shape, so a test's stand-in for another mod's noun that lacked a
# member, or took a parameter narrower than the real one, type checked clean: removing all 19 casts on
# 2.1.292 found eight such stand-ins in seven mods. A stand-in is typed with
# the real noun's types instead (import type from ../.claude-plugin/types/<mod>/index.d.ts), and each
# member a test never reaches refuses by name. The returned object is matched with its braces
# balanced, so a cast inside it (a state.set argument) is not one, and the line named is the return's.
# Filesystem only, so it holds on CI's runner too.
casts_of(){   # $1 = mod dir
  perl -MFile::Find -e '
    my @f;
    find({ wanted => sub { push @f, $File::Find::name if -f $_ && /\.tsx?$/ },
           preprocess => sub { grep { $_ ne "node_modules" && $_ ne ".claude-plugin" } @_ } }, $ARGV[0]);
    for my $f (sort @f) {
      open(my $h, "<", $f) or die "cannot read $f: $!\n";
      local $/; my $s = <$h>; close $h;
      while ($s =~ /\breturn\s*(\{\s*\.\.\.built\b(?:[^{}]|(\{(?:[^{}]|(?2))*\}))*\})\s*as\s+(never|unknown|any)\b/g) {
        my $line = 1 + (substr($s, 0, $-[0]) =~ tr/\n//);
        my $rel = substr($f, length($ARGV[0]) + 1);
        print "$rel:$line: as $3\n";
      }
    }' "$1"
}
for d in "${mods[@]}"; do
  name="$(basename "$d")"
  if ! cs="$(casts_of "$d")"; then
    echo "check-mods: $name: could not read its files to see whether an engine.create return is cast (the reason is above), so it was stopped"
    failed=1
    continue
  fi
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    echo "check-mods: $name/$c: an engine.create hook casts the object it returns, which passes any shape, so the strict type check cannot see a member it lacks or a parameter the real one refuses (#833). Return it uncast, typed with the real types."
    failed=1
  done <<< "$cs"
done

# A mod test that times its subject sets a time limit of its own (#1016). The test runner's default,
# 5,000 ms, is a fixed number, so a test timing its subject under it is judged by how busy the
# machine is (L224): session-registry's #911 test, which compares a list against a yardstick
# measured in the same run, failed at it three times out of three beside 96 CPU burners with
# nothing broken (measured 2026-10-09, when the runner's own error named the 5,000 ms). Timing is performance.now, process.hrtime, or Date.now arithmetic, in the test
# itself or in a helper it calls, however many helpers deep. A test's limit is the timeoutMs in its
# options, written in place or in the named object it passes; a timeoutMs elsewhere in its body
# (a command's bound) is not its limit. Since #1577 every test file takes `test` from mod-kit's
# tests/hang-ceiling.ts (tools/check-mod-shared-parts.sh holds them to it), which sets that limit on
# every test, so a file importing it has every test limited. Tests and helpers are found by indentation, as every mod
# here is formatted: one ends at the next line indented no deeper that does not close a bracket.
# Whole comment lines are taken out first, so a comment naming a clock is not timing. Prints
# "<file>:<line><TAB><test name><TAB><what times>" for each test without a limit.
# Filesystem only, so it holds on CI's runner too.
untimed_of(){   # $1 = mod dir
  perl -MFile::Find -e '
    my @f;
    find({ wanted => sub { push @f, $File::Find::name if -f $_ && /\.test\.tsx?$/ },
           preprocess => sub { grep { $_ ne "node_modules" && $_ ne ".claude-plugin" } @_ } }, $ARGV[0]);
    my $clock = qr{\bperformance\.now\s*\(|\bprocess\.hrtime\b|\bDate\.now\s*\(\s*\)\s*-|-\s*Date\.now\s*\(\s*\)};
    for my $f (sort @f) {
      open(my $h, "<", $f) or die "cannot read $f: $!\n";
      my @l = <$h>; close $h;
      chomp @l;
      s{^\s*//.*}{} for @l;
      # A file taking `test` from the tests/hang-ceiling.ts of mod-kit (#1577) gives every test in it a
      # limit only a hang reaches, without the test writing one.
      my $ceiling = join("\n", @l) =~ /\bimport\s*\{[^}]*(?<![\w\$])test(?![\w\$])[^}]*\}\s*from\s*[\x27"][^\x27"]*\/hang-ceiling\.ts[\x27"]/;
      my $indent = sub { $_[0] =~ /^(\s*)/; length $1 };
      # The text of the statement starting on line $i: to the next line indented no deeper that
      # does not close a bracket.
      my $stmt = sub {
        my $i = shift; my $k = $indent->($l[$i]); my $j = $i + 1;
        $j++ while $j < @l && ($l[$j] !~ /\S/ || $indent->($l[$j]) > $k || $l[$j] =~ /^\s*[\}\)\]]/);
        join("\n", @l[$i .. $j - 1]);
      };
      my %def;
      for my $i (0 .. $#l) {
        next unless $l[$i] =~ /^\s*(?:export\s+)?(?:(?:const|let|var)\s+([A-Za-z_\$][\w\$]*)\s*(?::[^=]*)?=(?!=)|(?:async\s+)?function\s*\*?\s*([A-Za-z_\$][\w\$]*))/;
        my $n = defined $1 ? $1 : $2;
        $def{$n} .= $stmt->($i) . "\n";
      }
      # Helpers that time, directly or through another that does, to a fixed point.
      my %times;
      $times{$_} = "the clock" for grep { $def{$_} =~ $clock } keys %def;
      for (my $grew = 1; $grew; ) {
        $grew = 0;
        for my $n (sort keys %def) {
          next if $times{$n};
          for my $m (sort keys %times) {
            if ($def{$n} =~ /(?<![\w\$.])\Q$m\E\s*\(/) { $times{$n} = $m; $grew = 1; last }
          }
        }
      }
      (my $rel = $f) =~ s{^\Q$ARGV[0]\E/}{};
      for my $i (0 .. $#l) {
        next unless $l[$i] =~ /^\s*(?:test|it)\s*\(\s*([\x27"`])/;
        my $q = $1;
        my $t = $stmt->($i);
        my $via;
        if ($t =~ $clock) { ($via) = $t =~ /(performance\.now|process\.hrtime|Date\.now)/ }
        else {
          for my $m (sort keys %times) {
            if ($t =~ /(?<![\w\$.])\Q$m\E\s*\(/) { $via = $m; last }
          }
        }
        next unless $via;
        $t =~ /^\s*(?:test|it)\s*\(\s*\Q$q\E((?:[^\\\Q$q\E]|\\.)*)\Q$q\E\s*,\s*/s or next;
        my ($name, $rest) = ($1, substr($t, $+[0]));
        my $limited = $ceiling ? 1 : 0;
        if ($limited) {}
        elsif ($rest =~ /^(\{(?:[^{}]|(?1))*\})/) { $limited = $1 =~ /\btimeoutMs\b/ }
        elsif ($rest =~ /^([A-Za-z_\$][\w\$]*)\s*,/) { $limited = ($def{$1} // "") =~ /\btimeoutMs\b/ }
        print "$rel:", $i + 1, "\t$name\t$via\n" unless $limited;
      }
    }' "$1"
}
for d in "${mods[@]}"; do
  name="$(basename "$d")"
  if ! ut="$(untimed_of "$d")"; then
    echo "check-mods: $name: could not read its tests to see whether one times its subject under the default time limit (the reason is above), so it was stopped"
    failed=1
    continue
  fi
  while IFS=$'\t' read -r where test via; do
    [ -n "$where" ] || continue
    echo "check-mods: $name/$where: test '$test' times its subject (through $via) under the test runner's fixed 5,000 ms limit, which measures how busy the machine is, not the code (#1016, L224). Let a comparison against a yardstick from the same run be the judgement, and take test from mod-kit's tests/hang-ceiling.ts (#1577), whose limit only a hang reaches."
    failed=1
  done <<< "$ut"
done

# The strict type check (#758), against types taken from this repository alone (#953). Claude Code
# lays a mod's types only in the copy it loads, and its MCP part lists whatever tools the session had
# connected when that copy last reloaded, so a check borrowing an installed copy's types gave the
# same tree a different verdict from one hour to the next, and none at all where nothing was
# installed (L461, L398). Each mod is checked instead beside the Claude Code types pinned in
# tools/typescript/claude-code-types (one build's engine API and built-in tools, and an MCP list
# declaring no tool) and its dependencies' contracts as this folder holds them. That needs no Claude
# Code, so it runs before the claude lookup and holds on CI's runner too.
#
# The TypeScript compiler (#758): TSC_BIN, else the pinned one in tools/typescript (#803), else tsc on
# PATH. None is not a failure, since nothing was measured: each mod's line says its types were not
# checked, and the type check ends with one UNMEASURED line counting them and naming the install
# command (L411).
TS_DIR="${CHECK_MODS_TS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/typescript}"
PINNED="$TS_DIR/claude-code-types"
tsc="${TSC_BIN:-}"
# A checkout without the pinned compiler, as every new worktree is, gets it here rather than by a
# manual npm ci (#1496): linked from the clone's one shared install, or installed into it from the
# lockfile, bounded in time. Where it genuinely cannot, why is carried on the UNMEASURED line below.
pinned_why=""
if [ -z "$tsc" ]; then
  # shellcheck source=lib/pinned-compiler.sh
  if . "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/pinned-compiler.sh" 2>/dev/null; then
    if pinned_compiler_ensure "$TS_DIR"; then
      [ -z "$PINNED_TS_DID" ] || echo "check-mods: the pinned TypeScript compiler was $PINNED_TS_DID." >&2
    else
      pinned_why="$PINNED_TS_WHY"
    fi
  else
    pinned_why="tools/lib/pinned-compiler.sh, which installs it, is missing"
  fi
fi
[ -n "$tsc" ] || { [ -x "$TS_DIR/node_modules/.bin/tsc" ] && tsc="$TS_DIR/node_modules/.bin/tsc"; }
[ -n "$tsc" ] || tsc="$(command -v tsc 2>/dev/null || true)"
[ -n "$tsc" ] && [ -x "$tsc" ] || tsc=""
pinned_missing=""
for f in claude-code/index.d.ts claude-code-tools/index.d.ts claude-code-mcp/index.d.ts tsconfig.json; do
  [ -f "$PINNED/$f" ] || pinned_missing="${pinned_missing:+$pinned_missing, }$f"
done
# Which build the pinned types describe, from their own first line as the engine writes it.
pinned_build="$(head -n 1 "$PINNED/claude-code/index.d.ts" 2>/dev/null | sed -nE 's#^// Written by Claude Code ([0-9]+\.[0-9]+\.[0-9]+)\.?$#\1#p')"
# Type errors already found and recorded (#803), one line per mod, file and error code: the mod, the
# file and code ("hooks/register.tsx TS2345"), how many, and the issue fixing them. Kept by where and
# what rather than one count a mod, so fixing one error does not make room for a new one (L367). An
# error beyond its line fails; a line with fewer left passes and says the record can come down. A
# mod with no lines must have no errors.
KNOWN="$TS_DIR/known-type-errors.tsv"
known_of(){ [ -f "$KNOWN" ] && awk -F'\t' -v m="$1" '$1 == m { print $2 "\t" $3 "\t" $4 }' "$KNOWN"; }
# A mod's tsconfig and its dependencies' contracts, written into its scratch copy's types folder:
# the pinned tsconfig with each dependency added to "types", and each dependency's contract, the
# file its own plugin.json names as "types", copied from this folder. A dependency naming none adds
# nothing to `$`, so it is left out. Dies with the reason when a dependency is not in this folder,
# names a file that is not there, or a manifest cannot be read. No word behind the -- is a switch.
lay_deps(){   # $1 = mod dir  $2 = the scratch copy's types folder
  perl -MJSON::PP -MFile::Copy -MFile::Path=make_path -e '
    my ($pinned, $mod, $dir, $out) = @ARGV;
    sub load { my $f = shift; open(my $h, "<", $f) or die "cannot read $f: $!\n"; local $/; my $j = eval { JSON::PP->new->decode(<$h>) }; die "$f is not JSON: $@" unless ref $j eq "HASH"; $j }
    my $deps = load("$mod/.claude-plugin/plugin.json")->{dependencies} // [];
    die "its plugin.json lists dependencies as something other than a list\n" unless ref $deps eq "ARRAY";
    my @typed;
    for my $d (sort { $a cmp $b } map { ref $_ eq "HASH" ? $_->{name} // "" : $_ } @$deps) {
      die "it depends on $d, which is not in $dir\n" unless $d ne "" && -f "$dir/$d/.claude-plugin/plugin.json";
      my $t = load("$dir/$d/.claude-plugin/plugin.json")->{types};
      next unless defined $t;
      die "its dependency $d names $t as its types, which is not there\n" unless -f "$dir/$d/$t";
      make_path("$out/$d"); copy("$dir/$d/$t", "$out/$d/index.d.ts") or die "could not copy $d types: $!\n";
      push @typed, $d;
    }
    my $cfg = load("$pinned/tsconfig.json");
    push @{ $cfg->{compilerOptions}{types} }, @typed;
    open(my $w, ">", "$out/tsconfig.json") or die "could not write its tsconfig.json: $!\n";
    print $w JSON::PP->new->pretty->canonical->encode($cfg);
    close $w or die "could not write its tsconfig.json: $!\n";
  ' -- "$PINNED" "$1" "$dir" "$2"
}
typed=0
scratch="$(mktemp -d "${TMPDIR:-/tmp}/check-mods.XXXXXX" 2>/dev/null)" || scratch=""
trap '[ -n "$scratch" ] && rm -rf "$scratch"' EXIT
# The mods whose types went unchecked, by cause, each "cause<TAB>mod" (L629: every cause named).
untyped=0; untyped_why=""
unchecked(){ untyped=$((untyped + 1)); untyped_why="${untyped_why}$1	$2
"; }
# Each mod's type result, by its place in mods: the words its ok line carries, and whether it failed,
# which its own line above already said.
types_of=(); typefail=()
for i in "${!mods[@]}"; do
  d="${mods[$i]}"; name="$(basename "$d")"
  types_of[i]=""; typefail[i]=0
  [ -f "$d/tsconfig.json" ] || continue
  # No compiler is decided first, so it is the cause named whatever else is wrong.
  if [ -z "$tsc" ]; then
    unchecked "no TypeScript compiler" "$name"
    types_of[i]="types not checked: no TypeScript compiler (looked for ${TSC_BIN:-$TS_DIR/node_modules/.bin/tsc, then tsc on PATH})${pinned_why:+; the pinned one could not be installed: $pinned_why}"
    continue
  fi
  if [ -n "$pinned_missing" ]; then
    # This repository's own files: missing, they are a fault in the checkout, never unmeasured (L42).
    echo "check-mods: $name could not be type checked: the pinned Claude Code types in $PINNED lack $pinned_missing. Restore them from git, or pin a build's with: bash tools/refresh-claude-code-types.sh"
    failed=1; typefail[i]=1
    continue
  fi
  # The mod's source in scratch, any types laid in its own folder replaced by the pinned ones, so
  # nothing is written into the folder under check or through a link Claude Code laid there. -H
  # follows the mod's own folder when it is a link (a folder of links to the mods being changed),
  # since -R alone copies the link, and the scratch copy then was the mod itself (#2417).
  checked="$scratch/$name"; copy_failed=""
  if [ -z "$scratch" ]; then
    copy_failed="no scratch folder could be made"
  elif ! { rm -rf "$checked" && cp -RH "$d" "$checked" && rm -rf "$checked/.claude-plugin/types" \
      && mkdir -p "$checked/.claude-plugin/types" \
      && cp -R "$PINNED/claude-code" "$PINNED/claude-code-tools" "$PINNED/claude-code-mcp" "$checked/.claude-plugin/types/"; } 2>/dev/null; then
    copy_failed="the copy failed"
  fi
  if [ -n "$copy_failed" ]; then
    types_of[i]="types not checked: could not copy it to scratch ($copy_failed)"
    unchecked "could not be copied to scratch" "$name"
    continue
  fi
  if ! why="$(lay_deps "$d" "$checked/.claude-plugin/types" 2>&1)"; then
    echo "check-mods: $name could not be type checked: $(printf '%s\n' "$why" | sed '/^ *$/d' | tail -n 2 | paste -sd';' -)"
    failed=1; typefail[i]=1
    continue
  fi
  # Every mod imports its own files as ./x.ts, as the engine loads them, and the tsconfig Claude
  # Code lays does not allow that, so it is allowed here for every mod rather than in each one's
  # own tsconfig.json (lessons review of #797).
  typed=$((typed + 1))
  out="$("$tsc" -p "$checked" --noEmit --allowImportingTsExtensions 2>&1)"; trc=$?
  if [ "$trc" -ne 0 ]; then
    # Each error named from the mod's own folder, never the scratch copy it was checked in.
    errs="$(printf '%s\n' "$out" | grep 'error TS' | sed "s#^[^(]*/$name/#$name/#" || true)"
    if [ -z "$errs" ]; then
      # No error TS line: the compiler itself failed (a crash, a config it could not read), so no
      # type check was measured and none is claimed (L11).
      echo "check-mods: $name could not be type checked: the compiler exited $trc without reporting a type error: $(printf '%s\n' "$out" | sed '/^ *$/d' | tail -n 3 | sed 's/^ *//' | paste -sd';' -)"
      failed=1; typefail[i]=1
      continue
    fi
    count="$(printf '%s\n' "$errs" | grep -c 'error TS' || true)"
    rec="$(known_of "$name")"
    if [ -n "$rec" ]; then
      issue="$(printf '%s\n' "$rec" | head -n 1 | cut -f3)"
      # Each error by its file and code, counted: "hooks/register.tsx TS2345<TAB>3".
      cur="$(printf '%s\n' "$errs" | sed -E "s#^($name/)?([^(]*)\(.*error (TS[0-9]+):.*#\\2 \\3#" | LC_ALL=C sort | uniq -c \
        | awk '{ c = $1; $1 = ""; sub(/^ /, ""); print $0 "\t" c }')"
      over="$(awk -F'\t' 'FILENAME == ARGV[1] { lim[$1] = $2; next } { r = ($1 in lim) ? lim[$1] : 0; if ($2 + 0 > r + 0) print $1 " (" $2 " found, " r " recorded)" }' \
        <(printf '%s\n' "$rec") <(printf '%s\n' "$cur") | paste -sd';' -)"
      if [ -n "$over" ]; then
        echo "check-mods: $name has type errors not in the record in $KNOWN ($issue): $over"
        failed=1; typefail[i]=1
        continue
      fi
      types_of[i]="types checked, $count known type errors ($issue)"
      under="$(awk -F'\t' 'FILENAME == ARGV[1] { now[$1] = $2; next } { if ($2 + 0 > (($1 in now) ? now[$1] : 0) + 0) n++ } END { print n + 0 }' \
        <(printf '%s\n' "$cur") <(printf '%s\n' "$rec"))"
      [ "$under" -gt 0 ] && types_of[i]="${types_of[i]}, fewer than recorded in $under place(s): lower the record"
      continue
    fi
    echo "check-mods: $name fails a strict type check ($count errors): $(printf '%s\n' "$errs" | sed -n '1,3p' | sed 's/^ *//' | paste -sd';' -)"
    failed=1; typefail[i]=1
    continue
  fi
  types_of[i]="types checked"
  [ -n "$(known_of "$name")" ] && types_of[i]="types checked, none of its recorded errors left: remove its lines from $KNOWN"
done
# Which build every mod was checked against, said only when some mod's types really were checked.
if [ "$typed" -gt 0 ]; then
  echo "check-mods: $typed of $n mods type checked against the Claude Code ${pinned_build:-(build not named on the first line of claude-code/index.d.ts)} types pinned in $PINNED, never an installed copy's."
fi
# Never a silent skip (#803): how many mods' types went unchecked, why, and the one command that
# installs the pinned compiler. Said on stderr, and not a failure, since nothing was measured.
if [ "$untyped" -gt 0 ]; then
  causes="$(printf '%s' "$untyped_why" | awk -F'\t' 'NF == 2 { if (!($1 in n)) order[++k] = $1; n[$1]++; m[$1] = m[$1] ($1 in seen ? ", " : "") $2; seen[$1] = 1 }
    END { for (i = 1; i <= k; i++) printf "%s%d %s: %s", (i > 1 ? "; " : ""), n[order[i]], order[i], m[order[i]] }')"
  fix=""
  case "$untyped_why" in *"no TypeScript compiler	"*)
    fix="${pinned_why:+ The pinned compiler could not be installed automatically: ${pinned_why%.}.} Install the pinned compiler with: npm ci --prefix tools/typescript" ;;
  esac
  echo "check-mods: UNMEASURED: $untyped of $n mods' types were not checked ($causes).$fix" >&2
fi

if [ -z "$bin" ] || [ ! -x "$bin" ]; then
  # A Mac without Claude Code is here. The type check above needs no Claude Code, so it has run (#953).
  if [ "$require_claude" = 1 ]; then
    echo "check-mods: FAILED: $n mod(s) in $dir, and no claude command to validate or test them with (looked for ${bin:-claude on PATH}), though CHECK_MODS_REQUIRE_CLAUDE=1 promised one. Find why the install did not leave it there." >&2
    # A definite failure above outranks it, as it outranks 3 and 4.
    [ "$failed" -eq 1 ] && exit 1
    exit 6
  fi
  echo "check-mods: UNMEASURED: $n mod(s) in $dir, and no claude command to validate or test them with (looked for ${bin:-claude on PATH}). That is not a pass. Their strict type check needs no Claude Code and is reported above." >&2
  # A definite failure (a missing tsconfig.json, a type error) outranks the unmeasured rest.
  [ "$failed" -eq 1 ] && exit 1
  exit 3
fi

bin_file="$(readlink -f "$bin" 2>/dev/null || printf '%s' "$bin")"
rid='[A-Za-z_$][A-Za-z0-9_$]*'
rval='("[A-Za-z0-9_.-]*"|![01])'
rhead="[A-Za-z_\$]\\(\"[A-Za-z.*]+\",(\\{[A-Za-z]+:$rval(,[A-Za-z]+:$rval)*\\},)?\\($rid,$rid,$rid\\)=>"
rto="$rid\\.to\\($rid,\"append\"\\)"
rcall="$rid\\([^();{}?:]*\\)"
rcond='[^?,;{}]*\?'
routes_read="$(LC_ALL=C grep -a -o -E "$rhead($rto\\)|$rcond$rto:$rcall\\)|$rcond$rcall:$rto\\))" "$bin_file" 2>/dev/null \
  | perl -ne '
      next unless /^.\("([^"]+)",(?:\{([^{}]*)\},)?\(([\w\$]+),([\w\$]+),([\w\$]+)\)=>(.*)\)$/;
      my ($ev, $m, $b, $c, $body) = ($1, $2 // "", $4, $5, $6);
      my @p;
      for (split /,/, $m) { push @p, "$1=" . (defined $2 ? $2 : ($3 eq "0" ? "true" : "false")) if /^(\w+):(?:"([^"]*)"|!([01]))$/ }
      my $key = $ev . (@p ? "{" . join(",", sort @p) . "}" : "");
      my $to = "$c.to($b,\"append\")";
      my $how;
      if ($body eq $to) { $how = "every" }
      elsif ($body =~ /^[^?]*\?([^:]*):(.*)$/) {
        my $other = $1 eq $to ? $2 : $1;
        my ($f, $args) = $other =~ /^([\w\$]+)\((.*)\)$/ or next;
        $how = ($f eq $c || grep { $_ eq $c } split /,/, $args) ? "some" : "every";
      } else { next }
      print "$key\t$how\n";
    ' | LC_ALL=C sort -u || true)"
GUARD_NAME='cc-plugin-sec-default@builtin'
routes_in_source(){
  perl -e '
    sub unknown { print STDERR "$_[0]\n"; exit 3 }
    open(my $h, "<", $ARGV[0]) or unknown("it could not be opened: $!");
    my $src = do { local $/; <$h> } // "";
    my ($single, $double, $template) = (qr/(?:[^\x27\\\n]|\\.)*/s, qr/(?:[^"\\\n]|\\.)*/s, qr/(?:[^\x60\\]|\\.)*/s);
    my (@tok, @open, %close, @depth, %how);
    my $prev = "";
    pos($src) = 0;
    while (pos($src) < length $src) {
      next if $src =~ m{\G(?:\s+|//[^\n]*|/\*.*?\*/)}gcs;
      if ($src =~ /\G(?:\x27($single)\x27|"($double)"|\x60($template)\x60)/gc) {
        push @tok, { kind => "text", text => $1 // $2 // $3 }; $prev = "text";
      } elsif ($prev =~ /^(?:|return|[(,=:\[!&|?{};>])$/ && $src =~ m{\G/(?:[^/\\\n\[]|\\.|\[(?:[^\]\\\n]|\\.)*\])+/[a-z]*}gc) {
        push @tok, { kind => "pattern", text => "" }; $prev = "pattern";
      } elsif ($src =~ /\G([\w\$]+)/gc) {
        push @tok, { kind => "word", text => $1 }; $prev = $1;
      } else {
        $src =~ /\G(=>|\?\?|\?\.(?!\d)|&&|\|\||.)/gcs;
        push @tok, { kind => "mark", text => $1 }; $prev = substr($1, -1);
      }
    }
    my %pair = (")" => "(", "]" => "[", "}" => "{");
    for my $i (0 .. $#tok) {
      my $t = $tok[$i];
      if ($t->{kind} eq "mark" && exists $pair{$t->{text}}) {
        my $o = pop @open;
        unknown("its brackets do not balance") unless defined $o && $tok[$o]{text} eq $pair{$t->{text}};
        $close{$o} = $i;
      }
      $depth[$i] = @open;
      push @open, $i if $t->{kind} eq "mark" && $t->{text} =~ /^[(\[{]$/;
    }
    unknown("its brackets do not balance") if @open;
    sub is { my ($i, $text) = @_; $i >= 0 && $i <= $#tok && $tok[$i]{kind} ne "text" && $tok[$i]{text} eq $text }
    sub said {
      my ($from, $to, $texts) = @_;
      my $s = "";
      for my $t (@tok[$from .. $to]) {
        my $w = $t->{kind} eq "text" ? ($texts || $t->{text} eq "append" ? "\"$t->{text}\"" : "\"\"") : $t->{kind} eq "pattern" ? "/./" : $t->{text};
        $s .= " " if $s =~ /[\w\$]$/ && $w =~ /^[\w\$]/;
        $s .= $w;
      }
      return $s;
    }
    sub hands_on { my ($s, $next) = @_; $s =~ /(?<![\w\$.])\Q$next\E(?![\w\$.])/ }
    sub halves {
      my ($s) = @_;
      my ($deep, $asked, $cut, $nested) = (0, undef, undef, 0);
      while ($s =~ /("[^"]*"|\?\?|\?\.|[(\[{}\])?:])/g) {
        my $m = $1;
        if ($m =~ /^[(\[{]$/) { $deep++ }
        elsif ($m =~ /^[)\]}]$/) { $deep-- }
        elsif ($deep == 0 && $m eq "?") { if (defined $asked) { $nested++ } else { $asked = pos $s } }
        elsif ($deep == 0 && $m eq ":" && defined $asked) { if ($nested) { $nested-- } else { $cut = pos $s; last } }
      }
      return () unless defined $cut;
      return (substr($s, $asked, $cut - 1 - $asked), substr($s, $cut));
    }
    sub how_of {
      my ($named, $from, $to) = @_;
      my ($async, $many, $names, $rest) = said($from, $to) =~ /^(async ?)?(?:function(\*)?(?:[\w\$]+)?)?[(]([\w\$,]*)[)](?:=>)?(.+)$/s
        or unknown("the handler of $named is not written out where it is registered");
      my (undef, $event, $next) = split /,/, $names;
      return "" unless defined $next;
      my $past = "$next.to($event,\"append\")";
      my $plain;
      if ($rest !~ /^\{/) { $plain = $rest }
      elsif ($rest =~ /^\{(const .+[^\w\$])?return\b ?(.+)\}$/s) {
        my ($before, $answer) = ($1 // "", $2);
        $plain = $answer unless "$before$answer" =~ /\b(?:return|if|for|while|switch|try|throw|await)\b/ || hands_on($before, $next);
      }
      if (defined $plain && !$async && !$many) {
        return "every" if $plain eq $past;
        my ($yes, $no) = halves($plain);
        if (defined $no && ($yes eq $past || $no eq $past)) {
          return hands_on($yes eq $past ? $no : $yes, $next) ? "some" : "every";
        }
      }
      return $rest =~ /(?<![\w\$.])\Q$next\E\.to\(/ && !hands_on($rest, $next) ? "every" : "";
    }
    my ($start) = grep { is($_, "function") && is($_ - 1, "export") && is($_ + 1, "register") && is($_ + 2, "(") } 0 .. $#tok;
    unknown("it exports no function named register") unless defined $start && $tok[$start + 3]{kind} eq "word";
    my $on = $tok[$start + 3]{text};
    my $body = $close{$start + 2} + 1;
    $body++ until $body > $#tok || is($body, "{");
    unknown("it exports no function named register") if $body > $#tok;
    my ($inner, $from) = ($depth[$body] + 1, $body + 1);
    for (my $i = $from; $i < $close{$body}; $i++) {
      next unless is($i, $on) && !is($i - 1, ".");
      unknown("it hands its registrar on") unless is($i + 1, "(");
      my $since = join " ", map { $tok[$_]{kind} eq "text" ? "\"\"" : $tok[$_]{text} } grep { $depth[$_] == $inner } $from .. $i - 1;
      unknown("it registers a hook under a condition or in a loop")
        if $depth[$i] != $inner || $since =~ /\b(?:if|else|for|while|do|switch)\b/ || $since =~ /(?:&&|\|\||\?\??|[:=,]|=>)$/;
      my $end = $close{$i + 1};
      my (@args, $begun);
      $begun = $i + 2;
      for my $j ($i + 2 .. $end) {
        next unless $j == $end || ($depth[$j] == $inner + 1 && is($j, ","));
        push @args, [$begun, $j - 1] if $j > $begun;
        $begun = $j + 1;
      }
      my $named = @args && $args[0][0] == $args[0][1] && $tok[$args[0][0]]{kind} eq "text" ? $tok[$args[0][0]]{text} : "";
      unknown("it registers a hook with no event written out") unless $named =~ /^!?(?:[A-Za-z][\w.-]*(?:\.\*)?|\*)$/ && (@args == 2 || @args == 3);
      my $how = how_of($named, @{ $args[-1] });
      if ($how) {
        my $key = $named;
        if (@args == 3) {
          my $value = qr/"[^",{}]*"|true|false|![01]/;
          my ($fields) = said(@{ $args[1] }, 1) =~ /^\{(\w+:$value(?:,\w+:$value)*),?\}$/
            or unknown("the matcher of $named is not written out as names and values");
          my @p;
          for (split /,/, $fields) {
            my ($k, $v) = split /:/, $_, 2;
            $v =~ s/^"(.*)"$/$1/; $v = "true" if $v eq "!0"; $v = "false" if $v eq "!1";
            push @p, "$k=$v";
          }
          $key .= "{" . join(",", sort @p) . "}";
        }
        $how{"$key\t$how"} = 1;
      }
      $i = $end; $from = $end + 1;
    }
    unknown("no hook in it sends an event past the user tier") unless %how;
    print "$_\n" for sort keys %how;
  ' "$1"
}
routes_from="$bin_file"; routes_why=""
read_published_routes(){
  local url folder status rc why
  if [ -z "$cc_now" ]; then
    routes_why="its version could not be read, so there is no tag to ask for the published source at"; return 1
  fi
  url="https://raw.githubusercontent.com/anthropics/claude-code/v$cc_now/mods/sec-default/hooks/register.ts"
  folder="$scratch/.published"
  if [ -z "$scratch" ] || ! mkdir "$folder" 2>/dev/null; then
    routes_why="no new folder could be made to download $url to"; return 1
  fi
  status="$(curl -q -sS --proto '=https' --connect-timeout 10 --max-time 30 --max-filesize 2000000 -o "$folder/register.ts" -w '%{http_code}' "$url" 2>"$folder/said")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    why="$(tr '\n' ' ' < "$folder/said" | sed 's/ *$//')"
    routes_why="of $url the download did not finish (curl exit $rc${why:+: $why})"; return 1
  fi
  case "$status" in
    200) ;;
    404) routes_why="for $url GitHub has no such file at the tag v$cc_now (HTTP 404), which a release can lack for some hours after it ships"; return 1 ;;
    *) routes_why="for $url GitHub answered HTTP ${status:-(nothing)}"; return 1 ;;
  esac
  if ! routes_read="$(routes_in_source "$folder/register.ts" 2>"$folder/said")" || [ -z "$routes_read" ]; then
    routes_read=""
    why="$(tr '\n' ' ' < "$folder/said" | sed 's/ *$//')"
    routes_why="$url was downloaded and its shape is not known: ${why:-it was read as nothing, with no reason given}"; return 1
  fi
  routes_from="$url"
}
if [ -n "$routes_read" ]; then
  :
elif ! LC_ALL=C grep -a -q -F "$GUARD_NAME" "$bin_file" 2>/dev/null; then
  routes_why="it does not name $GUARD_NAME either, so no published source was asked for"
elif [ "${CHECK_MODS_PUBLISHED:-}" = off ]; then
  routes_why="the published source was not asked for (CHECK_MODS_PUBLISHED=off)"
elif read_published_routes; then
  echo "check-mods: this Claude Code build ($cc_now) holds no security default route as text, so its routes were read from $routes_from."
fi
if [ -z "$routes_read" ] && [ "${CHECK_MODS_REQUIRE_ROUTES:-}" = 1 ]; then
  echo "check-mods: FAILED: no security default route was found in $bin_file, and $routes_why. So the list of bypassed events was not compared with this build, though CHECK_MODS_REQUIRE_ROUTES=1 asks that it is." >&2
  failed=1
elif [ -z "$routes_read" ]; then
  echo "check-mods: UNMEASURED: no security default route was found in $bin_file, and $routes_why. So the list of bypassed events was not compared with this build. The list in tools/check-mods.sh still applies." >&2
else
  if [ -z "$cc_now" ]; then
    echo "check-mods: could not read which Claude Code build $bin is (from $bin --version), so its security default routes were compared with every route listed in tools/check-mods.sh, as the newest build's are." >&2
  fi
  compare_routes(){
    local how="$1" listed="$2" list_name="$3" said_as="$4" now list added dropped
    now="$(printf '%s\n' "$routes_read" | awk -F'\t' -v h="$how" '$2 == h { print $1 }')"
    list="$(routes_for_build "$cc_now" "$listed" | LC_ALL=C sort -u)"
    if [ "$routes_from" = "$bin_file" ] && printf '%s\n' "$list" | grep -qxF 'settings.*' && ! printf '%s\n' "$now" | grep -qxF 'settings.*'; then
      list="$(printf '%s\n' "$list" | grep -vxF 'settings.*')"
      echo "check-mods: the reading of a program's own text does not know the shape of the route settings.*, so that one was not compared with this build."
    fi
    added="$(LC_ALL=C comm -13 <(printf '%s\n' "$list" | grep -v '^$') <(printf '%s\n' "$now" | grep -v '^$') | paste -sd' ' -)"
    dropped="$(LC_ALL=C comm -23 <(printf '%s\n' "$list" | grep -v '^$') <(printf '%s\n' "$now" | grep -v '^$') | paste -sd' ' -)"
    if [ -n "$added$dropped" ]; then
      echo "check-mods: this Claude Code build (${cc_now:-version unread})'s security default routes past the user tier$said_as: $(printf '%s\n' "$now" | paste -sd' ' -). The list in tools/check-mods.sh for this build differs${added:+ (not listed: $added)}${dropped:+ (listed, no longer routed: $dropped)}. Update $list_name (each route with the first build that routes it), then check every mod hook on the events that changed."
      failed=1
    fi
  }
  compare_routes every "$BYPASSED_ROUTES_SINCE" BYPASSED_ROUTES_SINCE ""
  compare_routes some "$BYPASSED_SOME_SINCE" BYPASSED_SOME_SINCE " for some of their calls"
  found="$(printf '%s\n' "$routes_read" | cut -f1)"
  while IFS= read -r doc; do
    [ -n "$doc" ] || continue
    if printf '%s\n' "$found" | grep -qxF "$doc"; then continue; fi
    case "$doc" in *\{*) ;; *) printf '%s\n' "$found" | awk -v d="$doc{" 'index($0, d) == 1 { f = 1 } END { exit !f }' && continue ;; esac
    echo "check-mods: the documentation names $doc as a route Claude Code's built-in security default sends past the user tier on this build (${cc_now:-version unread}), and the reading of $routes_from did not find it in any shape it reads. Either it is written in a shape the reading does not know, so a mod's hook on it is not checked, or this build does not route it. Find which before changing a list in tools/check-mods.sh."
    failed=1
  done <<< "$(routes_for_build "$cc_now" "$DOCUMENTED_ROUTES_SINCE")"
fi

# The engine's verdict lines: the test runner's (fail) rows and its count of failures first, else
# the lines naming a failure, a few at most. A passing row is never a verdict, since a test's name
# can hold any of those words and passing rows print before a later file's failure (#3924), and nor
# is a count of none, which would read as nothing failed. When there is no such line, the exit code
# and the last lines of output besides passing rows instead, never an empty reason (#740).
reason(){   # $1 = output  $2 = exit code
  local r n; local -x LC_ALL=C   # else the Mac's paste stops at a byte that is not UTF-8; -x for LANG
  r="$(printf '%s\n' "$1" | grep -E '^\(fail\) ' | sed -n '1,3p' | paste -sd';' -)"
  if [ -n "$r" ]; then
    n="$(printf '%s\n' "$1" | grep -cE '^\(fail\) ')"
    [ "$n" -le 3 ] || r="$r; and $((n - 3)) more failing test$([ "$n" -eq 4 ] || printf s)"
    r="$r$(printf '%s\n' "$1" | grep -E '^ *[0-9]+ fail$' | sed -n '1p' | sed 's/^ */; /')"
  fi
  [ -n "$r" ] || r="$(printf '%s\n' "$1" | grep -vE '^\((pass|skip|todo)\) |^ *0 (fail|errors?)$' | grep -E '[Ff]ail|[Ee]rror|refused|bad' | sed -n '1,3p' | sed 's/^ *//' | paste -sd';' -)"
  [ -n "$r" ] && { printf '%s' "$r"; return; }
  r="$(printf '%s\n' "$1" | grep -v '^[[:space:]]*$' | grep -vE '^\((pass|skip|todo)\) ' | tail -n 3 | sed 's/^ *//' | paste -sd';' -)"
  printf 'no verdict line; exit %s, %s' "$2" "${r:+last output: $r}"
  [ -n "$r" ] || { grep -q '[^[:space:]]' <<< "$1" && printf 'and it printed no line but passing rows' || printf 'and it printed nothing'; }
}
# What a failed `claude plugin test` printed besides its passing rows, set under the mod's failure
# line so it reaches the run's own output (#3924): each (fail) row with the message indented under
# it and the file it is in, the totals, and anything else the runner printed (a test's own console
# output, an error between tests). The kept file is on the machine that ran the check, which on
# GitHub's runner is gone with it. At most FAIL_PART_MAX lines, half what run-all-tests.sh prints of
# a failing suite (HOOK_TESTS_FAIL_DETAIL_MAX), so one failing mod leaves room for the rest of its
# part. Past it, the (fail) rows, file names and totals come first, in order, up to one line short
# of it, cutting later rows and totals. Message lines share the rest a level at a time (all first
# lines before any second) so every failure shown says why; other output and a count come last.
FAIL_PART_MAX=20
failing_part(){   # $1 = output -> the lines
  printf '%s\n' "$1" | LC_ALL=C awk -v max="$FAIL_PART_MAX" '
    function add(s, c, b) { n++; line[n] = s; cls[n] = c; blk[n] = b }
    /^\((pass|skip|todo)\) / { inblk = 0; next }
    /^\(fail\) / {
      if (file != "") { add(file, "must", 0); file = "" }
      nb++; add($0, "must", nb); inblk = 1; next
    }
    /^$/ { inblk = 0; next }
    /^[[:space:]]*$/ { next }
    inblk && /^[[:space:]]/ { add($0, "msg", nb); nmsg[nb]++; next }
    { inblk = 0 }
    /^ *[0-9]+ (pass|fail|skip|todo|errors?|snapshots?)$/ || /^Ran [0-9]+ tests? / { add($0, "must", 0); next }
    /^[^[:space:]].*\.(test|spec)\.[cm]?[jt]sx?:$/ { file = $0; next }
    { add($0, "other", 0) }
    END {
      if (n <= max) { for (i = 1; i <= n; i++) print line[i]; exit }
      budget = max - 1; must = 0
      for (i = 1; i <= n; i++) if (cls[i] == "must") must++
      left = budget - must; if (left < 0) left = 0
      most = 0; for (b = 1; b <= nb; b++) if (nmsg[b] > most) most = nmsg[b]
      share = 0
      while (share < most) {
        used = 0
        for (b = 1; b <= nb; b++) used += (nmsg[b] < share + 1) ? nmsg[b] : share + 1
        if (used > left) break
        share++
      }
      used = 0
      for (b = 1; b <= nb; b++) { keep[b] = (nmsg[b] < share) ? nmsg[b] : share; used += keep[b] }
      for (b = 1; b <= nb && used < left; b++) if (keep[b] < nmsg[b]) { keep[b]++; used++ }
      other = left - used; shown = 0; musts = 0; others = 0
      for (i = 1; i <= n; i++) {
        if (cls[i] == "must") show = (++musts <= budget)
        else if (cls[i] == "msg") show = (++seen[blk[i]] <= keep[blk[i]])
        else show = (++others <= other)
        if (show) { print line[i]; shown++ }
      }
      printf "...and %d more line(s) of its output not shown here; its line above says where the whole output is, or why it is not kept\n", n - shown
    }'
}
# Claude Code's refusal to run any plugin's code at all (2.1.289: "hooks modules are turned off in
# this process: ..." or "hooks modules are turned off here (disableAllHooks, ...)"). It says nothing
# about the mod, so the mod is unmeasured, never failed (L411).
switched_off(){ printf '%s\n' "$1" | grep -m1 'hooks modules are turned off' | sed 's/^ *//'; }
# #3285: since a Claude Code build between 2.1.310 and 2.1.323, a hook drawing a side pane is asked
# only about the panes its own mod opened, unless its matcher names the owner, and the validator
# marks such a hook "(default matcher key: plugin)". A mod hooking Pane that way while opening no
# pane itself ($.ui.open on none of its "calls:" lines) is never asked to draw anything: mod-kit's
# hook was one, and the manual steps pane drew empty (Dan, 2026-11-19). Prints that hook, else
# nothing. A hook matching a list of components is not read here.
deaf_pane(){   # $1 = validate output
  local hook
  hook="$(printf '%s\n' "$1" | grep -o 'ui\.render{component=Pane[^}]*} (default matcher key: plugin)' | head -n 1)"
  [ -n "$hook" ] || return 0
  printf '%s\n' "$1" | grep ' calls: ' | grep -qE '\$\.ui\.open([^A-Za-z]|$)' && return 0
  printf '%s' "$hook"
}
timeouts_of(){
  printf '%s\n' "$1" | LC_ALL=C awk '
    /^\(fail\) / { row = $0; next }
    row != "" && /^ +Error: timed out after [0-9]+ ms$/ {
      limit = $(NF - 1); took = limit
      if (match(row, /\[[0-9.]+ms\]$/)) { took = substr(row, RSTART + 1, RLENGTH - 4) }
      if (took + 0 >= limit + 0) {
        sub(/^\(fail\) /, "", row); sub(/ \[[0-9.]+ms\]$/, "", row)
        print row " (its limit is " limit " ms)"
      }
    }
    { row = "" }'
}
unmeasured=0; off_reason=""; timed_mods=""

for i in "${!mods[@]}"; do
  d="${mods[$i]}"; name="$(basename "$d")"
  [ -f "$d/tsconfig.json" ] || continue
  out="$("$bin" plugin validate "$d" 2>&1)"; rc=$?
  off="$(switched_off "$out")"
  if [ -n "$off" ]; then
    echo "check-mods: $name UNMEASURED: claude plugin validate answered: $off"
    unmeasured=1; off_reason="$off"
    continue
  fi
  if [ "$rc" -ne 0 ]; then
    echo "check-mods: $name refused by claude plugin validate: $(reason "$out" "$rc") ($(load_average_note)); $(kept_note "$name" plugin-validate "$out")"
    failed=1
    continue
  fi
  deaf="$(deaf_pane "$out")"
  if [ -n "$deaf" ]; then
    echo "check-mods: $name draws side panes it never opens, and Claude Code asks it about none: its hook $deaf hears only panes $name opened itself. Name the owners in the matcher, { component: 'Pane', plugin: '*' } for every mod's (#3285)"
    failed=1
    continue
  fi
  # Its own tests only: what the engine generates under .claude-plugin/types/ is not the mod's.
  # Both .test.ts and .test.tsx (UI tests that mount a component, #655).
  if [ -n "$(find "$d" \( -name '*.test.ts' -o -name '*.test.tsx' \) -not -path "$d/.claude-plugin/types/*" 2>/dev/null)" ]; then
    out="$("$bin" plugin test "$d" 2>&1)"; rc=$?
    off="$(switched_off "$out")"
    if [ -n "$off" ]; then
      echo "check-mods: $name UNMEASURED: claude plugin test answered: $off"
      unmeasured=1; off_reason="$off"
      continue
    fi
    if [ "$rc" -ne 0 ]; then
      timed="$(timeouts_of "$out")"; timed_said=""
      if [ -n "$timed" ]; then
        timed_n="$(printf '%s\n' "$timed" | grep -c .)"; fail_n="$(printf '%s\n' "$out" | grep -cE '^\(fail\) ')"
        timed="$(printf '%s\n' "$timed" | LC_ALL=C sed -n '1,5p' | LC_ALL=C paste -sd';' - | LC_ALL=C sed 's/ ms);/ ms); /g')"
        [ "$timed_n" -le 5 ] || timed="$timed; and $((timed_n - 5)) more"
        timed_said="; $timed_n of its $fail_n failing test$([ "$fail_n" -eq 1 ] || printf s) timed out: $timed"
      fi
      echo "check-mods: $name failed claude plugin test: $(reason "$out" "$rc")$timed_said ($(load_average_note)); $(kept_note "$name" plugin-test "$out")"
      failing_part "$out" | sed 's/^/check-mods:   /'
      if [ -n "$timed" ] && [ "$timed_n" -eq "$fail_n" ] && ! printf '%s\n' "$out" | grep -qE '^ *[1-9][0-9]* errors?$|^error: '; then
        timed_mods="$timed_mods${timed_mods:+; }$name: $timed"
      else
        failed=1
      fi
      continue
    fi
  fi
  # A type failure was said on its own line above, so the mod has no ok line.
  [ "${typefail[i]}" -eq 1 ] && continue
  echo "check-mods: $name ok (${types_of[i]})"
done
echo "check-mods: $scope"
# A Mac running another build than the one the pinned TYPE FILES came from is told so, and nothing
# else changes: every verdict above came from the pinned types, so it is the same on every build
# (#953). It names the type files first, because it shows on nearly every run (the pin moves only
# when somebody refreshes it) and must never be read as the note at the top, which compares with the
# build the mods last passed on (#3297).
if [ -n "$cc_now" ] && [ -n "$pinned_build" ] && [ "$cc_now" != "$pinned_build" ]; then
  echo "check-mods: the pinned type files are from Claude Code $pinned_build, not the $cc_now installed here, which changes no verdict above. To type check against $cc_now's own, run bash tools/refresh-claude-code-types.sh once a mod has loaded on it, then run tests/test-mods.sh and commit the result."
fi
if { [ "$whole_folder" -eq 1 ] || [ -n "$round" ]; } && { [ "$failed" -eq 1 ] || { [ -z "$timed_mods" ] && [ "$unmeasured" -eq 0 ]; }; }; then
  last_measured_write "$cc_now" || true
fi
if [ -n "$timed_mods" ] && [ "$failed" -eq 0 ]; then
  echo "check-mods: TIMED OUT: every failing test in this run reached its time limit, and nothing else failed, so no check here came out wrong: $timed_mods ($(load_average_note)). Look first at how busy the machine was and at what the test waits for, before the Claude Code version or a commit."
  failed=1
fi
[ "$failed" -eq 1 ] && exit 1
if [ "$unmeasured" -eq 1 ]; then
  if [ "$require_claude" = 1 ]; then
    echo "check-mods: FAILED: Claude Code has hooks modules switched off in this process, so its mods could not be checked, though CHECK_MODS_REQUIRE_CLAUDE=1 promised a claude that could. It said: $off_reason" >&2
    exit 6
  fi
  echo "check-mods: UNMEASURED: Claude Code has hooks modules switched off in this process, so its mods could not be checked. That is not a pass. It said: $off_reason" >&2
  exit 4
fi
# Every mod passed on this build. Recorded as the build the mods last passed on, for the note at the
# top of the next run (#3297), only when the whole folder was checked: one mod passing says nothing
# about the rest, unless it is a part whose round, with this pass, is a whole one (round_pass_write).
# A record that cannot be written is said, and the pass stands.
if [ "$whole_folder" -eq 1 ]; then
  last_passed_write "$cc_now" || true
elif [ -n "$round" ]; then
  round_pass_write "$cc_now" || true
fi
exit 0
