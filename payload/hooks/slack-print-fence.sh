#!/usr/bin/env bash
set -u

SANDBOX=/usr/bin/sandbox-exec
ME=slack-print-fence
case "${BASH_SOURCE[0]}" in */*) HERE="${BASH_SOURCE[0]%/*}" ;; *) HERE=. ;; esac
PROFILE='(version 1)
(allow default)
(deny network*)
(deny process-exec* (literal "/usr/bin/open") (literal "/usr/bin/osascript") (literal "/bin/launchctl") (literal "/usr/bin/crontab") (literal "/usr/bin/shortcuts"))
(deny lsopen)
(deny appleevent-send)
(deny job-creation)
(deny file-write*)
(allow file-write* (subpath (param "FENCE")))
(allow file-write-data (literal "/dev/null"))
(deny user-preference-write)
(deny signal)
(allow signal (target same-sandbox))
(deny mach-lookup)
(allow mach-lookup (global-name "com.apple.system.opendirectoryd.libinfo") (global-name "com.apple.system.notification_center") (global-name "com.apple.system.logger") (global-name "com.apple.logd") (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.cfprefsd.agent"))'
PROOF="$HERE/lib/slack-messages.py"

refuse() {
  printf '%s: %s Nothing was run.\n' "$ME" "$2" >&2
  exit "$1"
}

mode="${1:-}"
folder="${2:-}"
case "$mode" in
  prove | run) ;;
  *) refuse 64 "the first word is prove or run, then the folder the command may write to, then for run the command." ;;
esac
case "$folder" in
  / | "") refuse 64 "the folder the command may write to was not given, or is the top of the disk." ;;
  /*) ;;
  *) refuse 64 "the folder the command may write to, $folder, is not given by its whole path." ;;
esac
[ -d "$folder" ] && [ ! -L "$folder" ] && [ "$(cd "$folder" 2> /dev/null && pwd -P)" = "$folder" ] \
  || refuse 64 "$folder is not a folder named by its real path, so what the command could write through it cannot be told."
[ -z "$(ls -A "$folder" 2> /dev/null)" ] \
  || refuse 64 "$folder already holds something. The command is given an empty folder made for it, never one in use."
[ -x "$SANDBOX" ] || refuse 69 "$SANDBOX, the macOS tool that fences a command in, is not on this machine."

if [ "$mode" = prove ]; then
  [ "$#" -eq 2 ] || refuse 64 "prove takes the folder and nothing after it."
  command -v python3 > /dev/null 2>&1 || refuse 69 "python3, which checks that the fence holds, is not on this machine."
  python3 -I -B "$PROOF" fence-proof "$SANDBOX" "$PROFILE" "$folder" \
    || refuse 70 "The fence was not shown to stop a write outside $folder and a connection."
  exit 0
fi

shift 2
[ "$#" -gt 0 ] || refuse 64 "no command was given after the folder."
case "$1" in
  -*) refuse 64 "the command starts with a dash ($1), which the sandbox tool would read as its own option." ;;
esac
TMPDIR="$folder" exec "$SANDBOX" -D "FENCE=$folder" -p "$PROFILE" "$@"
