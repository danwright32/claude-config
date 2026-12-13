#!/usr/bin/env bash
#
# scan-lib.sh: what disk-clean's scan and every category module share (claude-config#1806).
#
# Sourced by scan.sh and by each categories/<name>.sh, never run. It holds the readings more than
# one category takes, so each is taken one way: the size of a list of paths (du, judged by its exit
# code and stderr), the identity of a file, the open file listing (lsof), the live session map, the
# one pruned walk of the home folder, and the flags a reviewer must see (credentials, iCloud).
#
# A MODULE answers two calls, and both use the same rules (the plan's design principle, #1804):
#   <module> scan           prints one line per finding, fields separated by \037:
#                             item \037 target \037 method \037 KiB \037 size \037 state \037 flags
#                                  \037 detail \037 identity \037 end
#                             status \037 unmeasured: <why the whole category could not be measured>
#                             note \037 <a sentence about the category as a whole>
#                           scan.sh assigns ids and the category, and drops a line not ending in
#                           "end", which a kill partway through a write leaves.
#   <module> judge <target> prints exactly one line: offerable, "not offerable: <reason>" or
#                           "unmeasured: <reason>". disk-remove.sh runs it again just before removing.
# A kind counted in Claude's share of the disk (its header carries the line "# claude-share: counted")
# answers a third call, for everything it covers, offered or not (#3235):
#   <module> size           prints exactly one line, from dcs_size:
#                             size \037 <KiB> \037 measured|partial: <why> \037 <what it covers>
#                             status \037 unmeasured: <why no figure could be read>
#                           The Claude kinds cover parts of the disk that do not overlap, so their
#                           figures add up. scan.sh --sizes runs it for each of them.
#
# TEST MODE is the harness's (hooks/lib/disk-clean-harness.sh): DISK_CLEAN_TEST_ROOT set and HOME
# physically inside it, judged by hooks/lib/disk-clean-predicates.sh, the predicate disk-remove.sh
# uses. Only then are the seams honoured: DISK_CLEAN_DERIVED_DATA_SWEEP (a command),
# DISK_CLEAN_DATALESS (a file of paths that stand in for entries iCloud keeps only in the cloud,
# since chflags cannot set that flag) and the Claude Code temp folder moving under TMPDIR. Outside
# test mode a seam being set refuses everything.
#
# Commands: awk cat date dirname du find grep id ls lsof mkdir mktemp ps sed sort stat touch tr wc xargs,
# and the builtins. bash 3.2 safe. Sourcing defines constants and functions and runs dcs_init.

DCS_LIB="${BASH_SOURCE[0]%/*}"; [ "$DCS_LIB" != "${BASH_SOURCE[0]}" ] || DCS_LIB=.
DCS_LIB="$(CDPATH= cd -P "$DCS_LIB" 2>/dev/null && pwd -P)" || { echo "disk-clean: cannot find its own folder"; exit 2; }
DCS_HOOKS="$DCS_LIB/../../hooks"
. "$DCS_HOOKS/lib/disk-clean-predicates.sh" || { echo "disk-clean: hooks/lib/disk-clean-predicates.sh is missing"; exit 2; }
. "$DCS_HOOKS/lib/disk-clean-record.sh" || { echo "disk-clean: hooks/lib/disk-clean-record.sh is missing"; exit 2; }
. "$DCS_HOOKS/lib/disk-clean-units.sh" || { echo "disk-clean: hooks/lib/disk-clean-units.sh is missing"; exit 2; }

S=$'\037'
TAB=$'\t'

# The thresholds the plan settled, one place each.
DCS_LARGE_MB=500        # a personal file, and a runaway log, is "large" over this
DCS_BUILD_DAYS=30       # a project untouched this long keeps no build folder
DCS_TOOL_DAYS=180       # a tool folder untouched this long, and mentioned nowhere, is forgotten
DCS_TRANSCRIPT_DAYS=90  # Claude Code keeps 30 days itself, so anything past 90 means that stopped
DCS_UNUSED_DAYS=30      # nothing offered, the Trash apart, was changed or opened this recently (#2134)

# The folder to command TABLE for forgotten tools (the plan: a table, never name matching). One line
# each: the folder relative to HOME | the command it belongs to | the files a project using it holds.
# A command shorter than four letters (go, pod, sdk) is never searched for as a word in shell files,
# where it matches ordinary words; its folder's path still is.
DCS_TOOLS='.gradle|gradle|build.gradle build.gradle.kts settings.gradle settings.gradle.kts gradlew
.m2|mvn|pom.xml mvnw
.android|adb|AndroidManifest.xml
Library/Android/sdk|adb|AndroidManifest.xml
.pyenv|pyenv|.python-version
.rbenv|rbenv|.ruby-version
.bun|bun|bun.lockb bun.lock bunfig.toml
.deno|deno|deno.json deno.jsonc deno.lock
go|go|go.mod
.cocoapods|pod|Podfile
.pub-cache|dart|pubspec.yaml
.expo|expo|app.json app.config.js app.config.ts eas.json
.conda|conda|environment.yml environment.yaml
miniconda3|conda|environment.yml environment.yaml
anaconda3|conda|environment.yml environment.yaml
.vagrant.d|vagrant|Vagrantfile
.minikube|minikube|
.terraform.d|terraform|.terraform.lock.hcl
.platformio|pio|platformio.ini
.sdkman|sdk|
.nuget|dotnet|*.csproj *.fsproj *.sln global.json
.dotnet|dotnet|*.csproj *.fsproj *.sln global.json
.stack|stack|stack.yaml
.ghcup|ghc|cabal.project stack.yaml *.cabal
.julia|julia|Project.toml'

# ---------------------------------------------------------------------------------------------
# Test mode and the folders everything reads
# ---------------------------------------------------------------------------------------------
dcs_init() {
  DCS_TEST_ROOT="${DISK_CLEAN_TEST_ROOT:-}"
  if [ -n "$DCS_TEST_ROOT" ]; then
    dc_home_isolated "${HOME:-}" "$DCS_TEST_ROOT" || {
      echo "disk-clean: test mode (DISK_CLEAN_TEST_ROOT is $DCS_TEST_ROOT), but HOME ('${HOME:-}') is not inside that throwaway directory, so it scanned nothing."
      exit 2
    }
  else
    [ -z "${DISK_CLEAN_DERIVED_DATA_SWEEP+x}${DISK_CLEAN_TRASH+x}${DISK_CLEAN_JUDGE+x}${DISK_CLEAN_CATEGORIES+x}${DISK_CLEAN_DATALESS+x}" ] || {
      echo "disk-clean: a test seam (DISK_CLEAN_DERIVED_DATA_SWEEP, DISK_CLEAN_TRASH, DISK_CLEAN_JUDGE, DISK_CLEAN_CATEGORIES or DISK_CLEAN_DATALESS) is set, but DISK_CLEAN_TEST_ROOT is not, and the seams are honoured only in test mode, so it scanned nothing."
      exit 2
    }
  fi
  dcs_dl_setup
  [ -n "${HOME:-}" ] || { echo "disk-clean: HOME is not set, so it scanned nothing."; exit 2; }
  DCS_HOME="$(CDPATH= cd -P "$HOME" 2>/dev/null && pwd -P)" || { echo "disk-clean: could not read the home folder $HOME, so it scanned nothing."; exit 2; }
  DCS_STATE="$HOME/.claude/state/disk-clean"
  DCS_RECORD="$DCS_STATE/last-scan.json"
  DCS_UID="$(id -u 2>/dev/null)" || DCS_UID=""
  # Claude Code keeps a temp folder per project and session under /tmp/claude-<uid>.
  if [ -n "$DCS_TEST_ROOT" ]; then DCS_CLAUDE_TMP="${TMPDIR%/}/claude-$DCS_UID"; else DCS_CLAUDE_TMP="/private/tmp/claude-$DCS_UID"; fi
  # The private working folder: scan.sh hands its own down; a judge run alone makes one. Failing to
  # make one is a failure (exit 2), never exit 0: this runs inside whatever sourced the library, so
  # an exit 0 here once ended scan.sh with success and no record (#1851). A judge's caller,
  # disk-remove.sh, reads a judge that exits non zero as unmeasured, so a judge refuses too.
  if [ -n "${DISK_CLEAN_WORK:-}" ] && [ -d "$DISK_CLEAN_WORK" ]; then
    DCS_WORK="$DISK_CLEAN_WORK"; DCS_OWN_WORK=""
  else
    DCS_WORK="$(mktemp -d "${TMPDIR:-/tmp}/disk-clean.XXXXXXXX" 2>&1)" || {
      echo "disk-clean: could not make a working folder under ${TMPDIR:-/tmp} (mktemp said: ${DCS_WORK:-nothing}), so it scanned nothing."
      exit 2
    }
    DCS_OWN_WORK=1
    trap 'dcs_cleanup' EXIT
  fi
}
dcs_cleanup() { [ -n "${DCS_OWN_WORK:-}" ] && [ -n "${DCS_WORK:-}" ] && rm -rf "$DCS_WORK"; return 0; }

# ---------------------------------------------------------------------------------------------
# Output lines
# ---------------------------------------------------------------------------------------------
# Every item carries icloud-only-part when dcs_measure sized it around a folder iCloud keeps only in
# the cloud: added here, where every module writes its items, so no module can leave it off (L621).
dcs_item() { # <target> <method> <KiB> <size> <state> <flags> <detail> <identity>
  local fl="$6"
  if [ -s "$DCS_WORK/dataless-part" ] && grep -qxF -- "$1" "$DCS_WORK/dataless-part"; then fl="$(dcs_join "$fl" icloud-only-part)"; fi
  printf 'item%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%send\n' "$S" "$1" "$S" "$2" "$S" "$3" "$S" "$4" "$S" "$5" "$S" "$fl" "$S" "$7" "$S" "$8" "$S"
}
dcs_status() { printf 'status%s%s\n' "$S" "$1"; }
dcs_note() { printf 'note%s%s\n' "$S" "$1"; }

# Prints the size and identity of every path listed in <file> (one per line) as path, KiB, size and
# identity separated by \037, to stdout. du runs over the whole list in batches, never once per path,
# and its exit code and stderr decide each figure (the plan, L460):
#   measured  du read everything and said nothing
#   partial   du gave a figure but said it could not read something beneath the path: a lower bound
#   denied    du could not read the path itself (Full Disk Access, or a root only folder): no figure
#   unread    du gave no figure for it and said nothing about it: no figure, never 0
# du does not skip a folder iCloud keeps only in the cloud, and reading one makes iCloud fetch it
# (#1860: 1,673 of them in four Slate worktree build folders). So a path with one at or beneath it
# (the walk's own test, DCS_DL) is never given to du: a find that stops at each one lists the rest
# and their blocks are summed, each file once however many links it has. That is exactly what is
# stored on this Mac, since nothing under a dataless folder is, so it is measured, never partial, and
# the path is written to dataless-part, which makes dcs_item flag it icloud-only-part. Its errors are
# read as du's are; a find or stat that failed saying nothing leaves it unread. The search costs
# about one more du over the same paths (measured 2026-10-28 on the personal MacBook at load 16, a
# 97,000 entry node_modules: 0.6 s, against 0.4 s for du warm and 1.4 s cold); it is run on every
# path rather than only on iCloud synced ones, because missing one makes iCloud fetch it.
dcs_measure() { # <file of paths>
  local list="$1" out="$DCS_WORK/du.out.$$" err="$DCS_WORK/du.err.$$" ids="$DCS_WORK/stat.out.$$" rc
  local dl="$DCS_WORK/dl.found.$$" plain="$DCS_WORK/du.list.$$" part="$DCS_WORK/dl.list.$$" p
  : > "$out"; : > "$err"; : > "$ids"; : > "$dl"; : > "$part"
  [ -s "$list" ] || return 0
  if [ -n "$DCS_DL_ANY" ]; then
    dcs_dl_beneath "$list" > "$dl"
    awk -v plain="$plain" -v part="$part" 'FILENAME == ARGV[1] { d[$0] = 1; next }
      { for (x in d) if (x == $0 || index(x, $0 "/") == 1) { print > part; next } print > plain }' "$dl" "$list"
  else
    cat "$list" > "$plain"
  fi
  rc=0
  if [ -s "$plain" ]; then tr '\n' '\000' < "$plain" | xargs -0 du -sk -- > "$out" 2> "$err"; rc=$?; fi
  while IFS= read -r p; do
    dcs_size_around "$p" >> "$out" 2>> "$err"
    printf '%s\n' "$p" >> "$DCS_WORK/dataless-part"
  done < "$part"
  if stat -c '%d:%i' / >/dev/null 2>&1; then
    tr '\n' '\000' < "$list" | xargs -0 stat -c "%d:%i$S%n" > "$ids" 2>/dev/null
  else
    tr '\n' '\000' < "$list" | xargs -0 stat -f "%d:%i$S%N" > "$ids" 2>/dev/null
  fi
  awk -v sep="$S" -v rc="$rc" '
    FILENAME == ARGV[1] { t = index($0, "\t"); if (t) kib[substr($0, t + 1)] = substr($0, 1, t - 1); next }
    FILENAME == ARGV[2] {
      # "du: <path>: <reason>" (or find: or stat:): the path is everything between the first ": "
      # and the last.
      line = $0; sub(/^(du|find|stat): /, "", line)
      n = 0; for (i = length(line) - 1; i > 0; i--) if (substr(line, i, 2) == ": ") { n = i; break }
      if (n) { p = substr(line, 1, n - 1); bad[p] = 1; nbad++ } else { loose++ }
      next
    }
    FILENAME == ARGV[3] { k = index($0, sep); if (k) ident[substr($0, k + 1)] = substr($0, 1, k - 1); next }
    {
      p = $0; k = kib[p]; size = "measured"
      if (p in bad) { size = "denied"; k = "" }
      else if (k == "") { size = "unread" }
      else {
        for (b in bad) if (index(b, p "/") == 1) { size = "partial"; break }
        if (size == "measured" && (loose || (rc != 0 && nbad == 0))) size = "partial"
      }
      print p sep k sep size sep ident[p]
    }' "$out" "$err" "$ids" "$list"
  rm -f "$out" "$err" "$ids" "$dl" "$plain" "$part"
}

# The size call's one line for every path listed in <file>, sized by dcs_measure and added up. A path
# du could not read in full makes the figure a lower bound (partial), and so does <why short> when
# the list itself could not be made whole; when no path could be sized at all there is no figure,
# never 0 (L90). An empty list is a real 0: there is nothing there.
dcs_size() { # <file of paths> <what the kind covers> [<why the list is short>]
  local sized="$DCS_WORK/size.sized.$$" total=0 got=0 short=0 n=0 p kib size ident why="${3:-}"
  if [ -s "$1" ]; then dcs_measure "$1" > "$sized"; else : > "$sized"; fi
  while IFS="$S" read -r p kib size ident; do
    n=$((n + 1))
    case "$kib" in ''|*[!0-9]*) short=$((short + 1)); continue ;; esac
    total=$((total + kib)); got=$((got + 1))
    [ "$size" = measured ] || short=$((short + 1))
  done < "$sized"
  rm -f "$sized"
  if [ "$n" -gt 0 ] && [ "$got" -eq 0 ]; then
    dcs_status "unmeasured: du could not size any of the $n path(s) it covers"
    return 0
  fi
  [ "$short" -eq 0 ] || why="${why:+$why; }$short of $n path(s) could not be read in full"
  if [ -n "$why" ]; then printf 'size%s%s%spartial: %s%s%s\n' "$S" "$total" "$S" "$why" "$S" "$2"
  else printf 'size%s%s%smeasured%s%s\n' "$S" "$total" "$S" "$S" "$2"; fi
}

# dcs_size for a list taken from the walk (dcs_walk_ready has run): a walk that could not be taken
# leaves no figure, and a partial one a lower bound. A path under ~/.claude or Claude Code's temp
# folder is left out, since those kinds size their whole folder and it would be counted twice.
dcs_size_walked() { # <file of paths> <what the kind covers>
  local p why=""
  case "$DCS_WALK_STATE" in
    unmeasured:*) dcs_status "unmeasured: the walk of the home folder could not be taken (${DCS_WALK_STATE#unmeasured: })"; return 0 ;;
    partial:*) why="the walk of the home folder was partial (${DCS_WALK_STATE#partial: })" ;;
  esac
  : > "$1.own"
  while IFS= read -r p; do
    case "$p" in "$HOME/.claude/"*|"$DCS_HOME/.claude/"*|"$DCS_CLAUDE_TMP/"*) continue ;; esac
    printf '%s\n' "$p"
  done < "$1" >> "$1.own"
  dcs_size "$1.own" "$2" "$why"
}

# What a Claude Code transcript is, relative to ~/.claude/projects (#1851): a session's
# <project>/<session id>.jsonl, or a subagent's <project>/<session id>/subagents/[...]/agent-<id>.jsonl.
# A workflow's journal, tool output and a plugin's own .jsonl are not. The one predicate the
# transcripts kind's scan, judge and size and the tool output kind's size use.
DCS_TR_ID='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
DCS_TR_SESSION="^[^/]+/${DCS_TR_ID}\\.jsonl\$"
DCS_TR_SUBAGENT="^[^/]+/${DCS_TR_ID}/subagents/([^/]+/)*agent-[0-9A-Za-z_-]+\\.jsonl\$"
dcs_is_transcript() { # <path relative to ~/.claude/projects>
  [[ "$1" =~ $DCS_TR_SESSION ]] || [[ "$1" =~ $DCS_TR_SUBAGENT ]]
}

# Every file under ~/.claude/projects, split: transcripts into <transcripts>, everything else into
# <others>, so the two kinds sharing the folder each size their own part and none twice. Sets
# DCS_WHY when find could not read all of it, which makes both figures lower bounds.
dcs_projects_split() { # <transcripts out> <others out>
  local P="$HOME/.claude/projects" f rc
  : > "$1"; : > "$2"; DCS_WHY=""
  [ -d "$P" ] || return 0
  find "$P" -type f -print > "$DCS_WORK/ps.found" 2> "$DCS_WORK/ps.err"; rc=$?
  if [ -s "$DCS_WORK/ps.err" ]; then DCS_WHY="part of ~/.claude/projects could not be read ($(awk 'NR == 1' "$DCS_WORK/ps.err"))"
  elif [ "$rc" -ne 0 ]; then DCS_WHY="find exited $rc reading ~/.claude/projects"; fi
  # Each list opened once for the whole loop, never once per file: the folder holds tens of thousands.
  while IFS= read -r f; do
    case "$f" in
      *.jsonl) if dcs_is_transcript "${f#"$P/"}"; then printf '%s\n' "$f" >&3; else printf '%s\n' "$f" >&4; fi ;;
      *) printf '%s\n' "$f" >&4 ;;
    esac
  done < "$DCS_WORK/ps.found" 3>> "$1" 4>> "$2"
  rm -f "$DCS_WORK/ps.found" "$DCS_WORK/ps.err"
}
# Prints every folder at or beneath the paths listed in <file> that the walk's test (DCS_DL) says
# iCloud keeps only in the cloud, never going into one. One find per 200 paths, never one per path.
dcs_dl_beneath() { # <file of paths>
  local p batch=()
  while IFS= read -r p; do
    batch=( "${batch[@]+"${batch[@]}"}" "$p" )
    if [ "${#batch[@]}" -ge 200 ]; then
      find "${batch[@]}" -type d \( "${DCS_DL[@]}" \) -print -prune 2>/dev/null; batch=()
    fi
  done < "$1"
  [ "${#batch[@]}" -eq 0 ] || find "${batch[@]}" -type d \( "${DCS_DL[@]}" \) -print -prune 2>/dev/null
  return 0
}
# Prints "KiB<TAB><path>" for what is stored on this Mac at or beneath <path>, never going into a
# folder iCloud keeps only in the cloud. find's and stat's own complaints go to stderr, where
# dcs_measure reads them as it reads du's; when either failed saying nothing, there is no figure.
dcs_size_around() { # <path>
  local p="$1" files="$DCS_WORK/dl.files.$$" sizes="$DCS_WORK/dl.sizes.$$" e="$DCS_WORK/dl.err.$$" frc src=0
  : > "$sizes"; : > "$e"
  find "$p" -type d \( "${DCS_DL[@]}" \) -prune -o -print0 > "$files" 2>> "$e"; frc=$?
  if [ -s "$files" ]; then
    if stat -c '%d:%i' / >/dev/null 2>&1; then xargs -0 stat -c '%d:%i %b' < "$files" > "$sizes" 2>> "$e"; src=$?
    else xargs -0 stat -f '%d:%i %b' < "$files" > "$sizes" 2>> "$e"; src=$?; fi
  fi
  if { [ "$frc" -eq 0 ] && [ "$src" -eq 0 ]; } || [ -s "$e" ]; then
    awk -v p="$p" '!seen[$1]++ { b += $2 } END { printf "%d\t%s\n", int((b + 1) / 2), p }' "$sizes"
  fi
  cat "$e" >&2
  rm -f "$files" "$sizes" "$e"
}

dcs_identity() { # <path> -> device:inode
  stat -c '%d:%i' "$1" 2>/dev/null || stat -f '%d:%i' "$1" 2>/dev/null
}
dcs_mtime() { # <path> -> epoch seconds
  stat -c '%Y' "$1" 2>/dev/null || stat -f '%m' "$1" 2>/dev/null
}
dcs_bytes() { # <path> -> apparent size in bytes
  stat -c '%s' "$1" 2>/dev/null || stat -f '%z' "$1" 2>/dev/null
}
dcs_date() { # <epoch seconds> -> YYYY-MM-DD
  date -r "$1" '+%Y-%m-%d' 2>/dev/null || date -d "@$1" '+%Y-%m-%d' 2>/dev/null
}
# Succeeds when <path> is an entry macOS keeps in iCloud only (dataless): a file whose removal frees
# nothing on this Mac, or one that reading would make iCloud fetch. stat does not fetch it. Off
# macOS there is no such flag, and nothing is, apart from the test mode stand-ins.
dcs_dataless() { # <path>
  local f
  case "$DCS_DL_LIST" in *"$TAB$1$TAB"*) return 0 ;; esac
  f="$(stat -f '%Xf' "$1" 2>/dev/null)" || return 1
  case "$f" in ''|*[!0-9a-fA-F]*) return 1 ;; esac
  [ $(( 16#$f & 16#40000000 )) -ne 0 ]
}
# Whether this find knows macOS's dataless flag (GNU find does not).
DCS_FIND_DL=""
find / -maxdepth 0 -flags +dataless >/dev/null 2>&1 && DCS_FIND_DL=1
# DCS_DL: the find primaries matching an entry iCloud keeps only in the cloud, the ONE test every
# find here prunes with (the walk, dcs_recent_file, dcs_credential, dcs_measure; L370), because
# listing a dataless folder makes iCloud fetch its contents. It starts with -false, so with nothing
# to add it matches nothing. In test mode DISK_CLEAN_DATALESS names a file of paths, one per line,
# each added as an exact -path, and kept TAB delimited in DCS_DL_LIST for dcs_dataless. DCS_DL_ANY
# says whether anything can match at all, so a Mac or runner with no dataless test skips the search.
dcs_dl_setup() {
  local p q
  DCS_DL=( -false ); DCS_DL_LIST="$TAB"; DCS_DL_ANY=""
  [ -n "$DCS_FIND_DL" ] && { DCS_DL=( "${DCS_DL[@]}" -o -flags +dataless ); DCS_DL_ANY=1; }
  [ -n "$DCS_TEST_ROOT" ] && [ -n "${DISK_CLEAN_DATALESS:-}" ] || return 0
  [ -r "$DISK_CLEAN_DATALESS" ] || { echo "disk-clean: DISK_CLEAN_DATALESS ($DISK_CLEAN_DATALESS) could not be read, so it scanned nothing."; exit 2; }
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    q="$(printf '%s' "$p" | sed 's/[][*?\\]/\\&/g')"
    DCS_DL=( "${DCS_DL[@]}" -o -path "$q" ); DCS_DL_LIST="$DCS_DL_LIST$p$TAB"; DCS_DL_ANY=1
  done < "$DISK_CLEAN_DATALESS"
}

# Prints the first file under <dir> that changed within <days> days, never going into a folder named
# one of <prune names>; nothing when there is none. It never lists a dataless folder either: it
# prints that FOLDER instead and stops, so a caller seeing a folder knows part of <dir> is kept only
# in iCloud and could not be looked at, which is not the same as nothing in it being recent (L11).
# What find could not read goes to <stderr file>, so a caller can tell "nothing recent" from "could
# not look".
dcs_recent_file() { # <dir> <days> <stderr file> [<prune name>...]
  local d="$1" days="$2" err="$3" n
  shift 3
  local pr=( -name .disk-clean-prunes-nothing )
  for n in "$@"; do pr=( "${pr[@]}" -o -name "$n" ); done
  find "$d" \( "${pr[@]}" \) -prune -o -type d \( "${DCS_DL[@]}" \) -print -quit -o -type f -mtime -"$days" -print -quit 2> "$err"
}

# The 30 day floor every kind but the Trash keeps on top of its own rule (#2134). Called right after
# a kind's rules set V to offerable, it keeps V so only when nothing at or beneath <path> was changed
# (modification time) or opened (access time) in the last DCS_UNUSED_DAYS days; any other V is left
# as it is, so the floor can only ever take an item out of the offer.
#
# Opened is read from access times, because Spotlight's last used date only repeats the change date
# on this Mac (measured for #2134 and recorded in its pull request). What access time
# records: running a program moves it on every run, but a plain read of a data file moves it only
# on the first read after each change. So a data file read again and again without ever changing
# can look unopened. That is the known gap, and why the review page claims only "changed or run".
#
# Folders' access times are never read: listing a folder moves it, and the scan's own du lists every
# one. <names> are files whose access time the scan itself moves (git reads a worktree's .git file
# and .gitignore, the Xcode sweep reads info.plist), so for those only the change time counts. It
# never lists a folder iCloud keeps only in the cloud, since that makes iCloud fetch it: such a part
# makes the item unmeasured, as does anything find could not read, or find failing.
dcs_floor() { # <path> [<name whose access time the scan itself moves>...]
  dcs_idle "$DCS_UNUSED_DAYS" 0 "$@"
}
# The reading the floor is, for any number of days: keeps V at offerable only when nothing at or
# beneath <path> was changed or opened in the last <days> days, by the times and with the gaps the
# floor's own comment gives. The one reading of "changed or opened", so a rule with a window of its
# own (Dan, 2026-11-19, recorded on #3235: a task folder idle for 7 days) asks the floor's question
# rather than a second one (L261).
#
# <depth> is 0 to read <path> itself with everything beneath it, as the floor does, or 1 to leave
# out <path>'s own times and read only what it holds. A folder's own modification time moves when
# an entry directly in it is made, removed or renamed, so depth 1 is for a folder whose direct
# entries disk-clean itself removes: without it, moving one ticked item to the Trash would make
# every sibling read as changed just now. A <name> holding a slash is a path pattern, for the files
# of a whole folder the scan itself reads (a checkout's .git).
dcs_idle() { # <days> <depth: 0 or 1> <path> [<name or path pattern whose access time the scan itself moves>...]
  [ "${V:-}" = offerable ] || return 0
  local DCS_UNUSED_DAYS="$1" depth="$2" p="${3%/}" n hit rc rel why err="$DCS_WORK/floor.err.$$"
  shift 3
  local ex=( -name .disk-clean-excludes-nothing )
  for n in "$@"; do
    case "$n" in */*) ex=( "${ex[@]}" -o -path "$n" ) ;; *) ex=( "${ex[@]}" -o -name "$n" ) ;; esac
  done
  why="so whether it was changed or opened in $DCS_UNUSED_DAYS days is not known"
  dcs_floor_ref || { V="unmeasured: the reference time for the $DCS_UNUSED_DAYS day rule could not be made ($DCS_WHY), $why"; return 0; }
  hit="$(find "$p" -mindepth "$depth" -type d \( "${DCS_DL[@]}" \) -print -quit \
    -o \( -newermm "$DCS_FLOOR_REF" -o -type f ! \( "${ex[@]}" \) -neweram "$DCS_FLOOR_REF" \) -print -quit 2> "$err")"; rc=$?
  hit="${hit%%$'\n'*}"
  if [ -n "$hit" ]; then
    if [ "$hit" = "$p" ]; then rel="${p##*/}"; else rel="${hit#"$p"/}"; fi
    if [ -d "$hit" ] && dcs_dataless "$hit"; then
      V="unmeasured: part of it is kept only in iCloud ($rel), $why"
    elif [ -n "$(find "$hit" -maxdepth 0 -newermm "$DCS_FLOOR_REF" 2>/dev/null)" ]; then
      # A folder changes when a file in it is made or removed, and find meets the folder first, so
      # the file is named when one is there (the folder is not kept only in iCloud, or the branch
      # above would have taken it, so listing it fetches nothing).
      if [ -d "$hit" ]; then
        n="$(find "$hit" -mindepth 1 -maxdepth 1 ! -type d -newermm "$DCS_FLOOR_REF" -print -quit 2>/dev/null)"
        [ -z "$n" ] || rel="${n#"$p"/}"
      fi
      V="not offerable: changed within $DCS_UNUSED_DAYS days ($rel)"
    else
      V="not offerable: opened within $DCS_UNUSED_DAYS days ($rel)"
    fi
  elif [ -s "$err" ]; then
    V="unmeasured: part of it could not be read ($(awk 'NR == 1' "$err")), $why"
  elif [ "$rc" -ne 0 ]; then
    V="unmeasured: find exited $rc reading it, $why"
  fi
  rm -f "$err"
  return 0
}
# Makes, once per process and per number of days, the file whose modification time is
# DCS_UNUSED_DAYS days ago (dcs_idle's <days> while it runs), which every floor find compares
# against, and sets DCS_FLOOR_REF to it. Sets DCS_WHY and fails when it cannot.
DCS_FLOOR_REF=""
dcs_floor_ref() {
  local now then stamp f="$DCS_WORK/floor.ref.$DCS_UNUSED_DAYS.$$"
  if [ -f "$f" ]; then DCS_FLOOR_REF="$f"; return 0; fi
  now="$(date '+%s')" || { DCS_WHY="date failed"; return 1; }
  then=$(( now - DCS_UNUSED_DAYS * 86400 ))
  stamp="$(date -r "$then" '+%Y%m%d%H%M.%S' 2>/dev/null || date -d "@$then" '+%Y%m%d%H%M.%S' 2>/dev/null)"
  [ -n "$stamp" ] || { DCS_WHY="date could not write $then as a time"; return 1; }
  touch -t "$stamp" "$f" 2>/dev/null || { DCS_WHY="touch could not write $f"; return 1; }
  DCS_FLOOR_REF="$f"
}

# Sets DCS_UT to the user temp folder's physical path, or DCS_UT_WHY to why it is not known. Outside
# test mode the folder is TMPDIR only when it is under /private/var/folders; otherwise which folder is
# the user's is not known. The one reading of it, for every kind that reads that folder (#3235).
dcs_user_temp() {
  DCS_UT=""; DCS_UT_WHY=""
  [ -n "${TMPDIR:-}" ] || { DCS_UT_WHY="TMPDIR is not set, so the user temp folder is not known"; return; }
  DCS_UT="$(CDPATH= cd -P "$TMPDIR" 2>/dev/null && pwd -P)" || DCS_UT=""
  [ -n "$DCS_UT" ] || { DCS_UT_WHY="the user temp folder $TMPDIR could not be read"; return; }
  if [ -z "$DCS_TEST_ROOT" ]; then
    case "$DCS_UT" in /private/var/folders/?*) ;; *) DCS_UT_WHY="TMPDIR is $TMPDIR, not a folder under /var/folders, so the user temp folder is not known"; DCS_UT=""; return ;; esac
  fi
}

# Physical path of a folder, or of a file's folder plus its name.
dcs_phys() { dc_resolve "$1"; }
# Succeeds when <path> is an entry directly inside the folder whose physical path is <folder>. The
# last folder resolved is remembered, so a scan of thousands of entries of one folder resolves it
# once rather than forking for every entry.
dcs_parent_is() { # <path> <physical folder>
  local dir="${1%/*}"
  case "${1##*/}" in ''|.|..) return 1 ;; esac
  if [ "$dir" != "${_DCS_PDIR:-}" ]; then
    _DCS_PDIR="$dir"
    _DCS_PPHYS="$(CDPATH= cd -P "$dir" 2>/dev/null && pwd -P)" || _DCS_PPHYS=""
  fi
  [ -n "$_DCS_PPHYS" ] && [ "$_DCS_PPHYS" = "$2" ]
}

# ---------------------------------------------------------------------------------------------
# Open files: one lsof listing of every open file, then a prefix match per folder
# ---------------------------------------------------------------------------------------------
# Writes command<TAB>path lines for every open file to <out>. Fails, setting DCS_WHY, when lsof said
# anything on stderr or exited with anything but 0 or 1: lsof exits 1 for nothing found, missing and
# permission denied alike (measured 2026-10-27), so stderr is what tells them apart (L42).
dcs_open_files() { # <out>
  local raw="$DCS_WORK/lsof.raw.$$" err="$DCS_WORK/lsof.err.$$" rc
  lsof -n -P -F cn > "$raw" 2> "$err" </dev/null; rc=$?
  if [ -s "$err" ] || { [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; }; then
    DCS_WHY="lsof exited $rc$([ -s "$err" ] && printf ', and said: %s' "$(awk 'NR == 1' "$err")")"
    rm -f "$raw" "$err"
    return 1
  fi
  awk '/^c/ { c = substr($0, 2); next } /^n/ { print c "\t" substr($0, 2) }' "$raw" > "$1"
  rm -f "$raw" "$err"
}
# The commands holding open any file at or beneath <folder>, comma separated; empty when none.
dcs_holders() { # <folder> <listing>
  awk -F '\t' -v d="$1" '($2 == d || index($2, d "/") == 1) && !seen[$1]++ { printf "%s%s", sep, $1; sep = ", " }' "$2"
}
# For one file: sets DCS_OPEN to the commands holding it (empty when none), or fails setting DCS_WHY.
dcs_file_open() { # <file>
  local out err="$DCS_WORK/lsof1.err.$$" rc
  out="$(lsof -F c -- "$1" </dev/null 2> "$err")"; rc=$?
  if [ -s "$err" ] || { [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; }; then
    DCS_WHY="lsof exited $rc$([ -s "$err" ] && printf ', and said: %s' "$(awk 'NR == 1' "$err")")"
    rm -f "$err"; return 1
  fi
  rm -f "$err"
  DCS_OPEN=""
  [ "$rc" -eq 0 ] && DCS_OPEN="$(printf '%s\n' "$out" | awk '/^c/ && !seen[$0]++ { printf "%s%s", sep, substr($0, 2); sep = ", " }')"
  [ "$rc" -eq 0 ] && [ -z "$DCS_OPEN" ] && DCS_OPEN="a running process"
  return 0
}

# ---------------------------------------------------------------------------------------------
# Claude Code sessions
# ---------------------------------------------------------------------------------------------
# Writes the live session ids to <ids> and their working folders to <cwds>, read from
# ~/.claude/sessions/*.json. Fails, setting DCS_WHY, when any of those files cannot be read, because
# a session missing from the map would read as abandoned (the plan's rule for Claude Code temp).
dcs_sessions() { # <ids> <cwds>
  local f d="$HOME/.claude/sessions"
  : > "$1"; : > "$2"
  [ -d "$d" ] || return 0
  [ -r "$d" ] && [ -x "$d" ] || { DCS_WHY="the session map folder $d could not be read"; return 1; }
  for f in "$d"/*.json; do
    [ -e "$f" ] || continue
    [ -r "$f" ] || { DCS_WHY="the session map file $f could not be read"; return 1; }
    sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p' "$f" >> "$1" || { DCS_WHY="the session map file $f could not be read"; return 1; }
    sed -n 's/.*"cwd":"\([^"]*\)".*/\1/p' "$f" >> "$2" || { DCS_WHY="the session map file $f could not be read"; return 1; }
  done
  return 0
}
# 0 when a Claude Code process is running, 1 when none is, 2 when the process list could not be read.
# By the name it was started as, as ps reports it: the binary itself is named after its version.
dcs_claude_running() {
  local out
  out="$(ps -axo comm= </dev/null 2>/dev/null)" || return 2
  printf '%s\n' "$out" | awk '{ n = $0; sub(/.*\//, "", n); if (n == "claude") f = 1 } END { exit !f }' && return 0
  return 1
}

# ---------------------------------------------------------------------------------------------
# The one pruned walk of the home folder (the plan: never find over all of home)
# ---------------------------------------------------------------------------------------------
# Never descends into ~/Library (Caches, Mail, iCloud Drive and the cloud folders are under it, and
# each category that wants part of it reads that part directly), the Trash, the key folders, a sync
# client's folder, an app or photo library package, Claude Code's transcripts (their own category),
# or a folder iCloud keeps only in the cloud: on 2026-10-27 the same walk without that last prune ran
# past ten minutes inside the iCloud synced Documents of this Mac, and with it took 34 seconds. It
# prints, one per line:
#   every node_modules, .next and .build folder (Swift), and every .wrangler/tmp, without going inside them
#   every .git (a folder is a repository, a file is a worktree or a submodule)
#   every *.log over the large size, anywhere it goes, dotfolders included
#   every file a project for a forgotten tool would hold, .nvmrc, .python-version and pyvenv.cfg
#   every file over the large size in Downloads, Desktop, Documents and Movies
# Its stderr is where it could not read a folder; the caller decides what a partial walk means.
dcs_walk() {
  local H="$HOME" markers="" m line
  # No globbing from here on: the markers hold patterns (*.csproj) find must receive as written.
  set -f
  while IFS= read -r line; do
    for m in ${line##*|}; do markers="$markers -o -name $m"; done
  done <<EOF
$DCS_TOOLS
EOF
  # A .git is printed before the dataless prune and never entered, so a worktree whose own .git
  # file iCloud keeps only in the cloud is still found, and worktrees.sh says so (#1860).
  find "$H" \( -path "$H/Library" -o -path "$H/.Trash" -o -path "$H/.ssh" -o -path "$H/.gnupg" -o -path "$H/.claude/projects" \
      -o -path "$H/Dropbox" -o -path "$H/Dropbox (*" -o -path "$H/.dropbox" -o -path "$H/Google Drive" -o -path "$H/OneDrive" -o -path "$H/OneDrive - *" \
      -o -path "$H/Box" -o -path "$H/Box Sync" -o -path "$H/pCloud Drive" -o -path "$H/.pcloud" -o -path "$H/SynologyDrive" \
      -o -name '*.app' -o -name '*.photoslibrary' -o -name '*.musiclibrary' -o -name '*.tvlibrary' -o -name '*.imovielibrary' \
      -o -name '*.aplibrary' -o -name '*.fcpbundle' -o -name '*.lrdata' -o -name '*.lrlibrary' -o -name '*.lrcat-data' \
      -o -name '*.cocatalog' -o -name '*.cosessiondb' \) -prune \
    -o -name .git -print -prune \
    -o \( "${DCS_DL[@]}" \) -prune \
    -o -type d \( -name node_modules -o -name .next -o -name .build \) -print -prune \
    -o -type d -path '*/.wrangler/tmp' -print -prune \
    -o -type f \( -name '*.log' -size +"$DCS_LARGE_MB"M -o -name .nvmrc -o -name .python-version -o -name pyvenv.cfg $markers \
      -o \( \( -path "$H/Downloads/*" -o -path "$H/Desktop/*" -o -path "$H/Documents/*" -o -path "$H/Movies/*" \) -size +"$DCS_LARGE_MB"M \) \) -print
  local rc=$?
  set +f
  return "$rc"
}
# The walk scan.sh took, or a fresh one for a judge run on its own. Sets DCS_WALK (the file) and
# DCS_WALK_STATE: complete, "partial: N folder(s) could not be read" or "unmeasured: <why>".
dcs_walk_ready() {
  if [ -n "${DISK_CLEAN_WALK:-}" ]; then
    DCS_WALK="$DISK_CLEAN_WALK"; DCS_WALK_STATE="${DISK_CLEAN_WALK_STATE:-unmeasured: the scan did not say how its walk went}"
    [ -r "$DCS_WALK" ] || DCS_WALK_STATE="unmeasured: the walk's output could not be read"
    return 0
  fi
  DCS_WALK="$DCS_WORK/walk.own"
  dcs_walk > "$DCS_WALK" 2> "$DCS_WORK/walk.own.err"
  DCS_WALK_STATE="$(dcs_walk_state $? "$DCS_WORK/walk.own.err")"
}
dcs_walk_state() { # <find exit code> <stderr file>
  local n
  n="$(awk 'END { print NR }' "$2" 2>/dev/null)"; n="${n:-0}"
  if [ "$n" -gt 0 ]; then printf 'partial: %s folder(s) could not be read\n' "$n"
  elif [ "$1" -ne 0 ]; then printf 'partial: find exited %s\n' "$1"
  else printf 'complete\n'; fi
}
# The folders the walk could not read, from find's stderr, sorted, one per line as "<folder> (<find's
# reason>)" with the home folder written ~ (#1903). The count alone could not say whether a folder
# might hold a project, nor whether it was macOS protecting it (Operation not permitted) or its own
# permissions (Permission denied). BSD find writes "find: <folder>: <reason>"; GNU find (CI's Linux
# runner) names itself by its path ("/usr/bin/find: ") and quotes the folder, in curly quotes under a
# UTF-8 locale and straight ones under C, so both prefixes are read and either pair of quotes is taken
# off. A folder's name may hold ": " itself, so only the last one is find's; a line in any other shape
# is kept as written. Bytes, not characters (LC_ALL=C), so the curly quotes are three bytes each.
dcs_walk_unreadable() { # <stderr file>
  LC_ALL=C awk -v h="$HOME" -v ph="${DCS_HOME:-$HOME}" '
    NF == 0 { next }
    {
      if (index($0, "find: ") == 1) s = substr($0, 7)
      else if (match($0, /^[^ :]*\/find: /)) s = substr($0, RLENGTH + 1)
      else { print; next }
      cut = 0
      for (i = length(s) - 1; i > 0; i--) if (substr(s, i, 2) == ": ") { cut = i; break }
      if (cut) { p = substr(s, 1, cut - 1); r = substr(s, cut + 2) } else { p = s; r = "" }
      lq = "\342\200\230"; rq = "\342\200\231"; n = length(p)
      if (n >= 6 && substr(p, 1, 3) == lq && substr(p, n - 2) == rq) p = substr(p, 4, n - 6)
      else if (n >= 2 && substr(p, 1, 1) == "\047" && substr(p, n) == "\047") p = substr(p, 2, n - 2)
      if (p == h || p == ph) p = "~"
      else if (index(p, h "/") == 1) p = "~" substr(p, length(h) + 1)
      else if (index(p, ph "/") == 1) p = "~" substr(p, length(ph) + 1)
      print (r == "" ? p : p " (" r ")")
    }' "$1" 2>/dev/null | LC_ALL=C sort
}

# ---------------------------------------------------------------------------------------------
# Flags a reviewer must see
# ---------------------------------------------------------------------------------------------
# File names that say a file holds keys or secrets. adbkey and the code signing settings were found
# in the personal MacBook's ~/.android and ~/.expo by the first real run of the forgotten tools
# predicate (2026-10-27), which the list then lacked.
DCS_CRED_NAMES='.env .env.* *.pem *.key *.p8 *.p12 *.keystore *.jks *.mobileprovision credentials credentials.json .npmrc .netrc gradle.properties settings-security.xml id_rsa id_ed25519 id_ecdsa adbkey *code-signing*'
# Prints the first file at or beneath <path> whose name says it holds keys or secrets; nothing when
# there is none.
dcs_credential() { # <path>
  local expr="" n
  set -f
  if [ -d "$1" ]; then
    for n in $DCS_CRED_NAMES; do expr="$expr${expr:+ -o} -name $n"; done
    # shellcheck disable=SC2086
    find "$1" \( -name node_modules -o -name .git -o -type d \( "${DCS_DL[@]}" \) \) -prune -o -type f \( $expr \) -print -quit 2>/dev/null
  else
    for n in $DCS_CRED_NAMES; do
      case "${1##*/}" in $n) printf '%s\n' "$1"; break ;; esac
    done
  fi
  set +f
}
# Succeeds when <path> lies in a Desktop or Documents folder iCloud syncs, where removing it removes
# it from iCloud on every device.
dcs_icloud() { # <path>
  local cd="$DCS_HOME/Library/Mobile Documents/com~apple~CloudDocs" p="$1"
  case "$p" in
    "$DCS_HOME/Desktop/"*|"$HOME/Desktop/"*) [ -d "$cd/Desktop" ] ;;
    "$DCS_HOME/Documents/"*|"$HOME/Documents/"*) [ -d "$cd/Documents" ] ;;
    *) return 1 ;;
  esac
}
# Succeeds, setting DCS_WHY to where, when <path> lies in a folder a sync client keeps: iCloud
# Drive, Desktop or Documents when iCloud syncs them, any ~/Library/CloudStorage mount (Google Drive,
# OneDrive, Dropbox and Box through macOS's file provider), or a sync client's own folder in home.
# Moving anything there to the Trash removes it on every device that syncs it, and a folder that
# looks missing there may only not have arrived yet (#2346). Dropbox names its folder for the account
# when a personal and a team account are linked, ~/Dropbox (Personal) and ~/Dropbox (<team>), and Box
# Sync, Box's older client, keeps ~/Box Sync (#3233, from Dropbox's and Box's help pages).
# build-folders.sh and forgotten-worktrees.sh both leave out what this matches, and dcs_walk's prune
# list names the same home folders, so a folder added here goes there too.
dcs_synced() { # <path>
  local p="${1%/}" h
  for h in "$HOME" "$DCS_HOME"; do
    case "$p/" in
      "$h/Library/Mobile Documents/"*) DCS_WHY="iCloud Drive"; return 0 ;;
      "$h/Library/CloudStorage/"*) DCS_WHY="a cloud storage folder"; return 0 ;;
      "$h/Google Drive/"*) DCS_WHY="Google Drive"; return 0 ;;
      "$h/Dropbox/"*|"$h/Dropbox ("*|"$h/.dropbox/"*) DCS_WHY="Dropbox"; return 0 ;;
      "$h/OneDrive/"*|"$h/OneDrive - "*) DCS_WHY="OneDrive"; return 0 ;;
      "$h/Box/"*|"$h/Box Sync/"*) DCS_WHY="Box"; return 0 ;;
      "$h/pCloud Drive/"*|"$h/.pcloud/"*) DCS_WHY="pCloud"; return 0 ;;
      "$h/SynologyDrive/"*) DCS_WHY="Synology Drive"; return 0 ;;
      "$h/Desktop/"?*) dcs_icloud "$p" && { DCS_WHY="Desktop, which iCloud syncs"; return 0; } ;;
      "$h/Documents/"?*) dcs_icloud "$p" && { DCS_WHY="Documents, which iCloud syncs"; return 0; } ;;
    esac
  done
  return 1
}
# Prints the gitdir a worktree's .git FILE in <dir> names, as an absolute path with . and .. worked
# out by name (git writes a relative one when worktree.useRelativePaths is set). Fails when there is
# no readable .git file, or its first line names no folder inside a "worktrees" folder (a submodule's
# names .git/modules). Never call it on a .git file iCloud keeps only in the cloud: reading it makes
# iCloud fetch it.
dcs_gitdir() { # <dir>
  local d="${1%/}" line g
  [ -f "$d/.git" ] && [ -r "$d/.git" ] || return 1
  line="$(awk 'NR == 1 { sub(/\r$/, ""); print }' "$d/.git")"
  case "$line" in "gitdir: "?*) g="${line#gitdir: }" ;; *) return 1 ;; esac
  case "$g" in /*) ;; *) g="$d/$g" ;; esac
  g="$(printf '%s\n' "$g" | awk -F / '{
    n = 0
    for (i = 2; i <= NF; i++) { if ($i == "" || $i == ".") continue; if ($i == "..") { if (n) n--; continue } p[++n] = $i }
    s = ""; for (i = 1; i <= n; i++) s = s "/" p[i]; print (s == "" ? "/" : s) }')"
  case "${g%/*}" in */worktrees) printf '%s\n' "$g" ;; *) return 1 ;; esac
}
# owner/name of a GitHub remote URL; fails for anything else.
dcs_github_repo() { # <url>
  local u="$1"
  case "$u" in
    https://github.com/*) u="${u#https://github.com/}" ;;
    git@github.com:*) u="${u#git@github.com:}" ;;
    ssh://git@github.com/*) u="${u#ssh://git@github.com/}" ;;
    *) return 1 ;;
  esac
  u="${u%.git}"; u="${u%/}"
  case "$u" in */*/*|/*|*/|'') return 1 ;; */*) printf '%s\n' "$u" ;; *) return 1 ;; esac
}
# The one test of whether everything in a git checkout is somewhere else too, so removing the
# folder loses no work (the worktrees kind's, #1806, moved here when a second kind needed it,
# #3235; L261). Sets V to offerable, and D to what it found, only when ALL of these hold, in order:
#   `git --no-optional-locks status --porcelain --untracked-files=all` is empty, untracked files
#   included (optional locks off: a plain git status refreshes the index file it reads, which is a
#   write, and the scan writes nothing in the folders it judges, #3216)
#   it is on a branch, and gh finds a MERGED pull request for that branch whose head is exactly the
#   checkout's HEAD, so nothing in it is unpushed or unmerged. Asked of gh because squash merges
#   leave no merged branch git could see locally (L642)
# Any git or gh failure is unmeasured, never merged. A caller keeps its 30 day floor BEFORE this,
# since git status reads files and so moves their access times.
dcs_git_merged() { # <checkout>
  local t="${1%/}" st br head url repo out err="$DCS_WORK/git.err.$$" n oid
  D=""
  st="$(dc_git "$t" --no-optional-locks status --porcelain --untracked-files=all 2> "$err" </dev/null)" || { V="unmeasured: git status failed ($(awk 'NR == 1' "$err"))"; rm -f "$err"; return; }
  [ -z "$st" ] || { V="not offerable: it has uncommitted or untracked files"; rm -f "$err"; return; }
  br="$(dc_git "$t" symbolic-ref --short -q HEAD 2>/dev/null </dev/null)"
  [ -n "$br" ] || { V="not offerable: it is on no branch, so no pull request can be matched to it"; rm -f "$err"; return; }
  head="$(dc_git "$t" rev-parse HEAD 2> "$err" </dev/null)" || { V="unmeasured: git rev-parse failed ($(awk 'NR == 1' "$err"))"; rm -f "$err"; return; }
  url="$(dc_git "$t" remote get-url origin 2>/dev/null </dev/null)" || { V="not offerable: it has no origin remote, so no pull request can say it merged"; rm -f "$err"; return; }
  repo="$(dcs_github_repo "$url")" || { V="not offerable: its repository is not on GitHub ($url), so no pull request can say it merged"; rm -f "$err"; return; }
  out="$(gh pr list --repo "$repo" --head "$br" --state merged --json number,headRefOid --jq '.[] | "\(.number) \(.headRefOid)"' 2> "$err" </dev/null)" || {
    V="unmeasured: gh could not say whether its pull request merged ($(awk 'NR == 1' "$err"))"; rm -f "$err"; return; }
  rm -f "$err"
  [ -n "$out" ] || { V="not offerable: no merged pull request for its branch $br"; return; }
  while read -r n oid; do
    [ "$oid" = "$head" ] && { V=offerable; D="branch $br, merged in pull request #$n at its HEAD"; return; }
  done <<< "$out"
  V="not offerable: it has commits its merged pull request #$(printf '%s\n' "$out" | awk 'NR == 1 { print $1 }') does not"
}
# Joins flags and details: <flags var value> <new flag>
dcs_join() { if [ -n "$1" ]; then printf '%s,%s' "$1" "$2"; else printf '%s' "$2"; fi; }

dcs_init
