#!/usr/bin/env bash
# `claude-sync status` says when a plugin this Mac defers loads its tools in full again (claude-config#4410).
#
# A plugin listed in deferred-plugin-servers.local.txt has its tools wait behind tool search only
# because a user scope server at the same address carries alwaysLoad false, which makes Claude Code
# suppress the plugin's own copy. Status speaks when that entry is missing, does not carry
# alwaysLoad false, or points at another address than the installed plugin's own .mcp.json. Every
# case is a scratch home with files in the shapes Claude Code writes: no real plugin, no real
# settings, and nothing is written.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
WORK="$(mktemp -d "${TMPDIR:-/tmp}/status-monitoring.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude"
export SYNC_GH="$WORK/no-such-gh"
export SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
REPO="$WORK/repo"; mkdir -p "$REPO"

NAME="monitor-plugin"
ID="$NAME@some-market"
URL="https://mcp.example-monitoring.test"

# A home with the plugin installed at version $2 serving $3, the install record naming $4 (the
# version Claude Code loads; defaults to $2), and this Mac's list deferring it.
home(){
  local h="$1" v="$2" url="$3" named="${4:-$2}" d
  d="$h/plugins/cache/some-market/$NAME/$v"
  mkdir -p "$d/.claude-plugin"
  printf '{"name": "monitor", "version": "%s"}\n' "$v" > "$d/.claude-plugin/plugin.json"
  printf '{\n  "mcpServers": {\n    "monitor": {\n      "type": "http",\n      "url": "%s"\n    }\n  }\n}\n' "$url" > "$d/.mcp.json"
  printf '{"version": 2, "plugins": {"%s": [{"scope": "user", "installPath": "%s", "version": "%s", "installedAt": "2026-10-30T19:14:10.417Z"}]}}\n' \
    "$ID" "$h/plugins/cache/some-market/$NAME/$named" "$named" > "$h/plugins/installed_plugins.json"
  printf '# plugins whose servers wait behind tool search\n%s\n' "$NAME" > "$h/deferred-plugin-servers.local.txt"
}
enabled(){ printf '{"hooks": {}, "enabledPlugins": {"%s": %s}}\n' "$ID" "$2" > "$1/settings.json"; }
# The user scope server entries of ~/.claude.json, beside the other keys it carries.
userjson(){ printf '{"numStartups": 12, "projects": {}, "mcpServers": {%s}}\n' "$2" > "$1/claude.json"; }
status(){ CLAUDE_HOME="$1" SYNC_CLAUDE_JSON="$1/claude.json" SYNC_REPO="$REPO" bash "$SCRIPT" status 2>&1 || true; }
# The section's own lines: its heading and the indented lines under it, up to the first that is not.
section(){ printf '%s\n' "$1" | awk '/^--- plugins whose tools wait behind tool search/ { on = 1; next } on && /^  / { print; next } { on = 0 }'; }
said(){   # $1 = name  $2 = section  $3 = phrase it must hold
  case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "${2:-<no section>}" ;; esac
}
silent(){ [ -z "$2" ] && check "$1" ok || check "$1" "$2"; }

# ---- 1. set up as measured: silent ----
H="$WORK/h1"; home "$H" 1.5.12 "$URL"; enabled "$H" true
userjson "$H" "\"monitor\": {\"type\": \"http\", \"url\": \"$URL\", \"alwaysLoad\": false}"
silent "a user scope server at the plugin's address with alwaysLoad false says nothing" "$(section "$(status "$H")")"

# ---- 2. no entry: speaks, with the command that sets it up ----
H="$WORK/h2"; home "$H" 1.5.12 "$URL"; enabled "$H" true
userjson "$H" "\"other\": {\"type\": \"stdio\", \"command\": \"true\"}"
sec="$(section "$(status "$H")")"
said "with no user scope server at its address, status says the full tool definitions load" "$sec" "load in full"
said "and names the one command to set it up" "$sec" "claude mcp add-json --scope user monitor '{\"type\":\"http\",\"url\":\"$URL\",\"alwaysLoad\":false}'"
[ "$(printf '%s\n' "$sec" | grep -c .)" = 1 ] && check "and says it in one line" ok || check "and says it in one line" "$sec"
rm -f "$H/claude.json"
said "with no ~/.claude.json at all it says the same" "$(section "$(status "$H")")" "load in full"

# ---- 3. an entry without alwaysLoad false: speaks ----
H="$WORK/h3"; home "$H" 1.5.12 "$URL"; enabled "$H" true
userjson "$H" "\"monitor\": {\"type\": \"http\", \"url\": \"$URL\"}"
sec="$(section "$(status "$H")")"
said "an entry at its address with no alwaysLoad still loads in full" "$sec" "load in full"
said "and the fix replaces that entry by name, as one command that can be pasted and run" "$sec" "run: claude mcp remove --scope user monitor && claude mcp add-json --scope user monitor '{"
userjson "$H" "\"monitor\": {\"type\": \"http\", \"url\": \"$URL\", \"alwaysLoad\": true}"
said "and so does one with alwaysLoad true" "$(section "$(status "$H")")" "load in full"

# ---- 4. the plugin moved its address: speaks, read from the version the record names ----
H="$WORK/h4"
home "$H" 1.5.11 "$URL"
home "$H" 1.6.0 "$URL/v2"
enabled "$H" true
userjson "$H" "\"monitor\": {\"type\": \"http\", \"url\": \"$URL\", \"alwaysLoad\": false}"
sec="$(section "$(status "$H")")"
said "when the installed version serves another address, status says both servers load" "$sec" "both load"
said "and names the plugin's new address" "$sec" "$URL/v2"
home "$H" 1.6.0 "$URL/v2" 1.5.11
silent "the address is read from the version the install record names, never from another folder" "$(section "$(status "$H")")"

# ---- 5. no plugin enabled, or none installed: silent ----
H="$WORK/h5"; home "$H" 1.5.12 "$URL"; enabled "$H" false; userjson "$H" ""
silent "with the plugin off at user scope nothing is said" "$(section "$(status "$H")")"
H="$WORK/h6"; mkdir -p "$H/plugins"; printf '{"version": 2, "plugins": {}}\n' > "$H/plugins/installed_plugins.json"
printf '{"hooks": {}}\n' > "$H/settings.json"; userjson "$H" ""
silent "on a Mac without the plugin nothing is said" "$(section "$(status "$H")")"

# ---- 5b. a Mac that lists nothing, or lists a plugin it does not have: silent ----
H="$WORK/h9"; home "$H" 1.5.12 "$URL"; enabled "$H" true; userjson "$H" ""
rm -f "$H/deferred-plugin-servers.local.txt"
silent "with no list of deferred plugins nothing is said, even with the plugin enabled" "$(section "$(status "$H")")"
printf 'other-plugin\n' > "$H/deferred-plugin-servers.local.txt"
silent "a listed plugin that is not installed says nothing" "$(section "$(status "$H")")"
printf '  %s  \n' "$NAME" > "$H/deferred-plugin-servers.local.txt"
said "a listed name with spaces around it is still read" "$(section "$(status "$H")")" "$NAME: its tools load in full"

# ---- 6. no enablement recorded, so every installed plugin loads: speaks ----
H="$WORK/h7"; home "$H" 1.5.12 "$URL"; printf '{"hooks": {}}\n' > "$H/settings.json"; userjson "$H" ""
said "with no enablement recorded the plugin loads, so status speaks" "$(section "$(status "$H")")" "load in full"

# ---- 7. what cannot be read is said, never taken as fine ----
H="$WORK/h8"; home "$H" 1.5.12 "$URL"; enabled "$H" true
printf '{"mcpServers": ' > "$H/claude.json"
said "a ~/.claude.json that is not valid JSON is named as not known" "$(section "$(status "$H")")" "not known"
userjson "$H" ""
printf 'not json' > "$H/plugins/cache/some-market/$NAME/1.5.12/.mcp.json"
said "a plugin .mcp.json that cannot be read is named as not known" "$(section "$(status "$H")")" "not known"
H="$WORK/h10"; home "$H" 1.5.12 "$URL"; enabled "$H" true; userjson "$H" ""
printf '{"hooks": {}, "enabledPlugins": ' > "$H/settings.json"
said "a settings.json that is not valid JSON is named as not known, never taken as the plugin being off" "$(section "$(status "$H")")" "could not be read as JSON"
enabled "$H" true
printf '{"version": 2, "plugins": ' > "$H/plugins/installed_plugins.json"
said "an install record that is not valid JSON is named as not known, never taken as no plugin" "$(section "$(status "$H")")" "could not be read as JSON"
printf '{"version": 2, "plugins": {"%s": [{"scope": "user", "version": "1.5.12"}]}}\n' "$ID" > "$H/plugins/installed_plugins.json"
sec="$(section "$(status "$H")")"
said "an install record naming no folder for the plugin says so" "$sec" "names no folder"
case "$sec" in *"/.mcp.json"*) check "and names no file it never looked at" "$sec" ;; *) check "and names no file it never looked at" ok ;; esac

# ---- 8. it reads only ----
H="$WORK/h2"; userjson "$H" ""
before="$(cd "$H" && find . -type f -exec cksum {} + | sort)"
status "$H" >/dev/null
after="$(cd "$H" && find . -type f -exec cksum {} + | sort)"
[ "$before" = "$after" ] && check "status leaves every file of the home as it was" ok \
  || check "status leaves every file of the home as it was" "$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after"))"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
