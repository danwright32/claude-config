#!/usr/bin/env bash
# Builds the account limits Mac app (apps/account-limits/), installs it in /Applications, records the
# full paths of node, gh, claude and git and the readings repository for it, quits the copy that is
# running, opens the installed copy by its path, and reads back the commit the running copy carries.
# Then it says in one line whether the app is set to start at login, from what the app recorded.
#
# The installed copy adds itself to macOS Login Items once, the first time it runs, and never again
# by its own choice. To stop it starting at login, switch it off in System Settings, General, Login
# Items; it stays off through every later launch and reinstall. A
# Debug build, or a copy run from anywhere but /Applications, never adds itself. Nothing in this
# repository removes the app, so nothing here removes its login item either.
#
#   bash tools/build-account-limits.sh            build, install, restart, read back
#   bash tools/build-account-limits.sh --dry-run  find and check everything, then say each step it
#                                                 would take, taking none of them
#
# It refuses, before building anything, when the app's or the helper's code has uncommitted changes
# (the app would carry a commit that does not describe it), when there is no team id in
# apps/account-limits/Config/Local.xcconfig, or when a tool cannot be found by a full path.
# Exit 0 installed and confirmed running at this commit; 1 refused or failed, saying why.
#
# The team id is read from Local.xcconfig and passed to nothing but xcodebuild and the signature
# check, and is never printed. Its parts are functions (al_*), which
# tests/test-build-account-limits.sh drives with ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1.
set -uo pipefail

AL_APP_NAME="AccountLimits"
AL_INSTALLED="/Applications/$AL_APP_NAME.app"
AL_EXE="$AL_INSTALLED/Contents/MacOS/$AL_APP_NAME"
AL_SCRATCH="${ACCOUNT_LIMITS_BUILD_DIR:-${TMPDIR:-/tmp}/account-limits-build}"
AL_LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

al_say(){ printf 'build-account-limits: %s\n' "$*"; }
al_refuse(){ printf 'build-account-limits: %s\n' "$*" >&2; return 1; }

# The first executable called <name> in a PATH list, by its full path. Relative entries are never
# used, and nor is any folder under a .claude folder: those hold a session's own wrappers, which an
# app started at login never sees.
al_find_tool(){
  local name="$1" list="$2" dir
  local IFS=:
  for dir in $list; do
    case "$dir" in /*) ;; *) continue ;; esac
    case "$dir" in */.claude/*) continue ;; esac
    if [ -f "$dir/$name" ] && [ -x "$dir/$name" ]; then
      printf '%s\n' "$dir/$name"
      return 0
    fi
  done
  al_refuse "$name was not found by a full path on PATH (folders under .claude are skipped); install it or put its folder on PATH"
}

# HEAD of the checkout, refused while the app or the helper has uncommitted changes.
al_commit(){
  local root="$1" dirty
  dirty="$(git -C "$root" status --porcelain -- apps/account-limits payload/mods/account-room 2>&1)" \
    || { al_refuse "git could not read $root: $dirty"; return 1; }
  if [ -n "$dirty" ]; then
    al_refuse "the app or the helper has uncommitted changes, so the app would carry a commit that does not describe it; commit them first:
$dirty"
    return 1
  fi
  git -C "$root" rev-parse HEAD
}

# The team id from the untracked Local.xcconfig, its only home.
al_team(){
  local file="$1/apps/account-limits/Config/Local.xcconfig" team
  [ -f "$file" ] || { al_refuse "there is no apps/account-limits/Config/Local.xcconfig; copy Local.xcconfig.example beside it and set DEVELOPMENT_TEAM to the team id Xcode shows under Settings, Accounts"; return 1; }
  team="$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*"\{0,1\}\([A-Z0-9]*\)"\{0,1\}[[:space:]]*$/\1/p' "$file" | tail -1)"
  [ -n "$team" ] || { al_refuse "DEVELOPMENT_TEAM is empty in apps/account-limits/Config/Local.xcconfig; set it to the team id Xcode shows under Settings, Accounts"; return 1; }
  printf '%s\n' "$team"
}

# The readings repository: ACCOUNT_LIMITS_READINGS_REPO when given, else the account room mod's own
# default from its manifest.
al_readings_repo(){
  if [ -n "${ACCOUNT_LIMITS_READINGS_REPO:-}" ]; then printf '%s\n' "$ACCOUNT_LIMITS_READINGS_REPO"; return 0; fi
  local manifest="$1/payload/mods/account-room/.claude-plugin/plugin.json" repo
  repo="$(tr -d '\n' < "$manifest" 2>/dev/null | sed -n 's/.*"readingsRepo"[^}]*"default"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  [ -n "$repo" ] || { al_refuse "no readingsRepo default in $manifest; give one as ACCOUNT_LIMITS_READINGS_REPO=owner/name"; return 1; }
  printf '%s\n' "$repo"
}

al_json_str(){
  case "$1" in *[[:cntrl:]]*) al_refuse "a control character in \"$1\" cannot go in the install record"; return 1 ;; esac
  local s="${1//\\/\\\\}"
  printf '"%s"' "${s//\"/\\\"}"
}

# The install record the app reads (InstallRecord in AccountLimitsCore), as one line of JSON.
al_install_record(){
  local out='{"v":1' key value i=0
  for key in node gh claude git helper checkout repo; do
    i=$((i + 1))
    value="$(al_json_str "${!i}")" || return 1
    out="$out,\"$key\":$value"
  done
  printf '%s}\n' "$out"
}

# The pids running exactly the executable at $1, read from `ps` (or AL_PS_OUTPUT in a test), never
# from a match on command text, which also finds an editor with the path in its arguments.
al_pids_at(){
  local exe="$1"
  { if [ -n "${AL_PS_OUTPUT:-}" ]; then cat "$AL_PS_OUTPUT"; else ps -axww -o pid=,comm=; fi; } \
    | awk -v exe="$exe" '{ pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == exe) print pid }'
}

# Confirms running.json was written by the process with pid $2 and carries commit $3.
al_read_back(){
  local file="$1" pid="$2" commit="$3" text got_pid got_commit
  text="$(cat "$file" 2>/dev/null)" || { al_refuse "the running app wrote no $file"; return 1; }
  got_pid="$(printf '%s' "$text" | sed -n 's/.*"pid":\([0-9]*\).*/\1/p')"
  got_commit="$(printf '%s' "$text" | sed -n 's/.*"commit":"\([^"]*\)".*/\1/p')"
  [ "$got_pid" = "$pid" ] || { al_refuse "$file was written by pid ${got_pid:-none}, not by the running copy, pid $pid"; return 1; }
  [ "$got_commit" = "$commit" ] || { al_refuse "the running copy carries commit ${got_commit:-none}, not $commit, which was built"; return 1; }
  al_say "running: pid $pid, commit $got_commit"
}

# Says whether the app is set to start at login, from the line the running copy (pid $2) wrote in
# login-item.log ($1) at launch, and why when it is not. Never fails: a login item Dan switched off is
# his choice, not a failed install. Lines are matched on `"pid":<pid>,`, so pid 101 never reads 1011's.
al_login_item(){
  local file="$1" pid="$2" line says
  line="$(grep -F "\"pid\":$pid," "$file" 2>/dev/null | tail -1)"
  says="$(printf '%s' "$line" | sed -n 's/.*"says":"\([^"]*\)".*/\1/p')"
  if [ -n "$says" ]; then
    al_say "starts at login: $says"
  else
    al_say "starts at login: not known, the running copy wrote no line about it in $file"
  fi
  return 0
}

# The new copy is made whole at <installed>.new before the installed one is touched (ditto on macOS,
# which keeps everything a bundle holds; cp elsewhere, for the tests).
al_stage(){
  local built="$1" installed="$2" staged="$2.new"
  rm -rf "$staged"
  if command -v ditto >/dev/null 2>&1; then ditto "$built" "$staged"; else cp -R "$built" "$staged"; fi \
    || { rm -rf "$staged"; al_refuse "could not copy the built app to $staged; the installed copy is untouched"; return 1; }
}

# Puts <installed>.new in place of <installed>. Nothing is touched unless the new copy is there. The
# old copy is moved aside first and deleted only once the new one is in place; when that fails the
# old one is put back, and the message says what was actually left where. A copy an earlier failed
# swap left aside is deleted only when an installed copy takes its place, since without one it is
# the only earlier copy there is.
al_swap(){
  local installed="$1" staged="$1.new" previous="$1.previous"
  [ -e "$staged" ] || { al_refuse "there is no new copy at $staged, so nothing was changed"; return 1; }
  if [ -e "$installed" ]; then
    rm -rf "$previous"
    mv "$installed" "$previous" || { al_refuse "could not move the installed copy aside; it is untouched, and the new one is at $staged"; return 1; }
  fi
  if ! mv "$staged" "$installed"; then
    if [ ! -e "$previous" ]; then
      al_refuse "could not put the new copy in place, and there was no earlier copy; the new one is at $staged"
    elif mv "$previous" "$installed"; then
      al_refuse "could not put the new copy in place; the previous one is back at $installed"
    else
      al_refuse "could not put the new copy in place, nor the previous one back; it is at $previous and the new one at $staged"
    fi
    return 1
  fi
  rm -rf "$previous"
}

al_quit_running(){
  local pid waited
  for pid in $(al_pids_at "$AL_EXE"); do
    kill "$pid" 2>/dev/null || true
    waited=0
    while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 20 ]; do sleep 0.5; waited=$((waited + 1)); done
    if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null || true; fi
    al_say "quit the running copy, pid $pid"
  done
}

al_main(){
  local dry=0
  case "${1:-}" in
    --dry-run) dry=1 ;;
    "") ;;
    *) al_refuse "usage: build-account-limits.sh [--dry-run]"; return 1 ;;
  esac
  local root="${ACCOUNT_LIMITS_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  local commit team node gh claude git repo helper record
  commit="$(al_commit "$root")" || return 1
  team="$(al_team "$root")" || return 1
  node="$(al_find_tool node "$PATH")" || return 1
  gh="$(al_find_tool gh "$PATH")" || return 1
  claude="$(al_find_tool claude "$PATH")" || return 1
  git="$(al_find_tool git "$PATH")" || return 1
  repo="$(al_readings_repo "$root")" || return 1
  helper="$HOME/.claude/mods/account-room/bin/board.ts"
  [ -f "$helper" ] || { al_refuse "the board helper is not installed at $helper; run claude-sync pull first"; return 1; }
  record="$(al_install_record "$node" "$gh" "$claude" "$git" "$helper" "$root" "$repo")" || return 1

  al_say "commit $commit"
  al_say "install record: $record"
  if [ "$dry" -eq 1 ]; then
    al_say "would build the Release app at this commit, signed with the team in Local.xcconfig, in $AL_SCRATCH"
    al_say "would check the signature's team and the built app's commit"
    al_say "would write the install record to ~/Library/Application Support/<the built app's bundle id>/install.json"
    al_say "would quit the running copy of $AL_EXE, by its pid"
    al_say "would replace $AL_INSTALLED with the built app"
    al_say "would open $AL_INSTALLED by its path"
    al_say "would read back the running copy's commit from its running.json"
    al_say "would say whether the app starts at login, from the line the running copy wrote in its login-item.log"
    return 0
  fi

  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
  mkdir -p "$AL_SCRATCH" || { al_refuse "could not make $AL_SCRATCH"; return 1; }
  local log="$AL_SCRATCH/build.log" built info bundle folder signed pid waited
  al_say "building (log: $log)"
  if ! xcodebuild -project "$root/apps/account-limits/AccountLimits.xcodeproj" -scheme AccountLimits \
      -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$AL_SCRATCH/dd" \
      -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" ACCOUNT_LIMITS_COMMIT="$commit" build > "$log" 2>&1; then
    grep -E 'error:' "$log" | sed "s/$team/<team>/g" | sort -u | sed -n 1,20p >&2
    al_refuse "xcodebuild failed; the whole log is $log"
    return 1
  fi
  built="$AL_SCRATCH/dd/Build/Products/Release/$AL_APP_NAME.app"
  signed="$(codesign -dv "$built" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
  [ "$signed" = "$team" ] || { al_refuse "the built app is not signed with the team in Local.xcconfig (an ad hoc signature builds green too)"; return 1; }
  codesign --verify --deep --strict "$built" || { al_refuse "the built app's signature does not verify"; return 1; }
  info="$built/Contents/Info.plist"
  [ "$(plutil -extract AccountLimitsCommit raw "$info" 2>/dev/null)" = "$commit" ] \
    || { al_refuse "the built app does not carry commit $commit"; return 1; }
  bundle="$(plutil -extract CFBundleIdentifier raw "$info" 2>/dev/null)"
  [ -n "$bundle" ] || { al_refuse "the built app has no bundle id"; return 1; }

  folder="$HOME/Library/Application Support/$bundle"
  mkdir -p "$folder" && printf '%s\n' "$record" > "$folder/install.json.tmp" && mv -f "$folder/install.json.tmp" "$folder/install.json" \
    || { al_refuse "could not write $folder/install.json"; return 1; }
  al_say "wrote $folder/install.json"

  al_stage "$built" "$AL_INSTALLED" || return 1
  al_quit_running
  rm -f "$folder/running.json"
  al_swap "$AL_INSTALLED" || return 1
  # The build registered its own copy with Launch Services; only the installed one may stay.
  "$AL_LSREGISTER" -u "$built" >/dev/null 2>&1 || true
  rm -rf "$AL_SCRATCH/dd/Build/Products"
  "$AL_LSREGISTER" -f "$AL_INSTALLED" >/dev/null 2>&1 || true

  open "$AL_INSTALLED" || { al_refuse "open $AL_INSTALLED failed"; return 1; }
  waited=0; pid=""
  while [ -z "$pid" ] && [ "$waited" -lt 40 ]; do pid="$(al_pids_at "$AL_EXE" | sed -n 1p)"; [ -n "$pid" ] || { sleep 0.5; waited=$((waited + 1)); }; done
  [ -n "$pid" ] || { al_refuse "$AL_INSTALLED did not start within 20 seconds"; return 1; }
  waited=0
  while [ ! -s "$folder/running.json" ] && [ "$waited" -lt 40 ]; do sleep 0.5; waited=$((waited + 1)); done
  al_read_back "$folder/running.json" "$pid" "$commit" || return 1
  al_login_item "$folder/login-item.log" "$pid"
}

if [ "${ACCOUNT_LIMITS_BUILD_SOURCE_ONLY:-}" = 1 ]; then
  return 0 2>/dev/null || exit 0
fi
al_main "$@"
