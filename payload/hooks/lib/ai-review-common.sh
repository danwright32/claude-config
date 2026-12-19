#!/usr/bin/env bash
#
# ai-review-common.sh: what the two halves of the advisory AI review share (claude-config#433).
#
# Sourced, never executed. ai-review-on-push.sh STARTS a review after a push and ai-review-nudge.sh
# SHOWS it on a later prompt, and the two meet only through files in one state directory. Everything
# that decides whether they meet lives here once: where that directory is, how a repository is keyed,
# how long a review may take, and how the hook payload is read. Two copies of "which repository is
# this" would drift, and the drift is silent in the worst direction: a review written under one key
# and looked for under another is never shown, which reads exactly like a review that found nothing
# (L98, L613).
#
# The state lives under $HOME, never in the project (the brief's rule): a review is about a push,
# not part of the tree it reviewed, and a file in the project would be swept up by the next add.
#
# Environment:
#   AI_REVIEW_STATE_DIR         where reviews are kept (default $HOME/.claude/state/ai-review)
#   AI_REVIEW_DEADLINE_SECONDS  how long one review may run before it is recorded as unfinished
#                               (default 240; the test sets it to one second to drive the expiry)

AR_STATE_DIR="${AI_REVIEW_STATE_DIR:-$HOME/.claude/state/ai-review}"
AR_DEADLINE="${AI_REVIEW_DEADLINE_SECONDS:-240}"
case "$AR_DEADLINE" in ''|*[!0-9]*) AR_DEADLINE=240 ;; esac

# A finished review's name is <repo key>-<head sha>.txt, and while it runs the same name carries
# .pending on the end. The key is a hash of the repository's ORIGIN URL, so every checkout and
# worktree of one repository shares one key and a review started from a worktree is shown to a
# session sitting in the main checkout. A repository with no origin falls back to its top level
# path, which keys it as itself and nothing else.
#
# cksum rather than shasum, deliberately: the nudge runs on every prompt and shasum is a perl
# program that costs about 12 ms to start (measured 2026-09-18), while cksum is a C tool at about
# 2 ms with the same output on macOS and Linux (the POSIX CRC). A dozen repositories cannot collide
# on a 32 bit checksum in any way that matters here, and the two hooks share this one function so
# they can never disagree about a key.
ar_repo_key() {   # $1 = a directory inside the repository -> decimal checksum, or return 1
  local url
  url="$(git -C "$1" remote get-url origin 2>/dev/null)"
  if [ -z "$url" ]; then
    url="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)"
    [ -n "$url" ] || return 1
    url="path:$url"
  fi
  printf '%s' "$url" | cksum | cut -d ' ' -f1
}

# The repository a review belongs to, for the repository= line of its record (claude-config#2236).
# The record's repo= is the checkout's folder name, which for an agent worktree names a folder that
# is deleted with the worktree: on the personal MacBook 7 of the 9 quote misses from 2026-10-25 to
# 11-04 named one, and tracing them to their commits meant searching every checkout. This names the
# repository itself, which every worktree of it shares: the origin's owner/name when origin is a
# hosted URL, else the folder of the main checkout the git common dir belongs to. Only owner/name
# is ever kept, never the URL, which can carry a credential. repo= stays as it was, for the readers
# that show or compare it. The origin is read from config as written, before any insteadOf rewrite.
ar_repository() {   # $1 = a directory inside the repository -> owner/name or a folder name, or return 1
  local url path owner name common
  url="$(git -C "$1" config --get remote.origin.url 2>/dev/null)"
  path=""
  case "$url" in
    file://*) ;;
    *://*) path="${url#*://}"; case "$path" in */*) path="${path#*/}" ;; *) path="" ;; esac ;;
    /*|.*) ;;
    # scp like: git reads it so only when no slash comes before the first colon.
    *:*) case "${url%%:*}" in */*) ;; *) path="${url#*:}" ;; esac ;;
  esac
  path="${path%%[?#]*}"; path="${path%/}"; path="${path%.git}"; path="${path%/}"
  case "$path" in
    */*)
      owner="${path%/*}"; owner="${owner##*/}"; name="${path##*/}"
      if [[ "$owner" =~ ^[A-Za-z0-9._-]+$ && "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
        printf '%s/%s' "$owner" "$name"; return 0
      fi ;;
  esac
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  common="${common%/}"
  case "$common" in */.git) common="${common%/.git}" ;; *) common="${common%.git}" ;; esac
  name="${common##*/}"
  [ -n "$name" ] || return 1
  printf '%s' "$name" | tr -d '\n\r'
}

# The fields of a hook payload these hooks read, in one line separated by the unit separator:
#   cwd, session_id, tool_response.exit_code, tool_response.interrupted
# A field that is not there is empty. tool_response is an object for the Bash tool and may be a
# string for others, so a string is treated as carrying neither field rather than erroring.
ar_payload_fields() {   # $1 = payload JSON
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$1" | jq -j '
      ((.tool_response // {}) | if type == "object" then . else {} end) as $r
      | (.cwd // "") + "" + (.session_id // "") + ""
        + (($r.exit_code // "") | tostring) + "" + (($r.interrupted // "") | tostring)
    ' 2>/dev/null && return 0
  fi
  printf '%s' "$1" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    sys.exit(1)
r = d.get("tool_response")
if not isinstance(r, dict):
    r = {}
def s(v):
    return "" if v is None else str(v)
sys.stdout.write("\x1f".join([s(d.get("cwd")), s(d.get("session_id")), s(r.get("exit_code")), s(r.get("interrupted"))]))
' 2>/dev/null
}

# The words that open the minor findings of a lessons review, which are advisory and need no fix
# round (claude-config#1356). Defined once here, and lib/pr-review.sh writes them. The push and merge
# gates once looked for them to decide which allows to hand to the session and to Dan; since #1924
# they hand over every allow (mt_review_allowed in lib/merge-target.sh), so nothing reads them there.
AR_ADVISORY_LEAD="Advisory, minor findings:"
# The words that open a refusal's request to step back after three rounds of findings
# (claude-config#1358), which lib/pr-review.sh writes and lib/merge-when-ready.sh looks for.
AR_STEP_BACK_LEAD="Step back:"

# A finished review's text, capped (claude-config#560). A hook's output reaches the session through
# additionalContext or a refusal reason, and anything past 10,000 characters is cut by the platform
# with nothing said, so a review with two hundred findings would arrive as its first forty and read
# as the whole of it (L351). Both readers, the nudge (push reviews) and the merge gate (whole branch
# reviews), print through this one function: at most as many lines of the review as its second
# argument allows, each cut at the length its third allows, then how many were left out and the
# file holding all of them.
#
# Every line passes through ar_redact first, before it is cut to length, because a cut JWT no
# longer looks like one (claude-config#581).
ar_capped_body() {   # $1 = finished review file, $2 = max lines, $3 = max chars per line
  ar_redact < "$1" | awk -v max="$2" -v w="$3" -v path="$1" '
    found { n++; if (n <= max) { if (length($0) > w) $0 = substr($0, 1, w) "..."; print } ; next }
    /^$/ { found = 1 }
    END { if (n > max) printf "... and %d more line(s) not shown here; the full review is in %s\n", n - max, path }
  ' 2>/dev/null
}

# The READ KEYS of one pull request review's findings (claude-config#788). The one message that
# shows the findings, the merge gate's refusal, ISSUES a fresh random key each time it shows them and
# prints it, and only a MAC of it is kept, one per line, in <file>.readkeys-<finished stamp>. (The
# nudge issued one too while it showed these reviews; it stopped showing them in
# claude-config#1090.) A merge presenting PR_REVIEW_READ=<key> then proves the findings reached
# the session doing the merge, because the plain key exists nowhere but in a message that carried
# them: a session that never saw them cannot read it off the disk (lessons review of #795). Before this the gate judged findings read because
# it had PRINTED them, and on #774 another hook refused the same merge, only that hook's message
# was shown, and the retry merged unread. The stamp in the name means a review written again for
# the same head starts with no valid key. A line under PIPE_BUF is appended atomically, so
# concurrent issuers never lose each other's key. A key that cannot be issued prints nothing and
# fails, and the caller refuses, since no merge can present a key nobody was shown (L42).
#
# A LINE A SESSION CANNOT MINT (claude-config#1719). Each line was the key's plain sha256, so a
# session's own shell could append the hash of a key it made up and present that key, merging with
# the findings never shown. Each line is now the key's HMAC under the secret the typed helper key's
# record uses (#1700, below), and so is the acknowledgement a read leaves beside the review: it held
# only the review's finish time, which a session could write as easily. pr-review-gate.sh refuses any
# Bash command naming a read keys file or these functions, as it does the helper key's record. A
# line or an acknowledgement written before this change is in the old form and no longer counts, so
# a key shown just before an install is asked for again.
ar__readkeys_file() {   # $1 = finished review file -> the MAC file for its current stamp
  local fin
  fin="$(awk 'index($0, "finished=") == 1 { print substr($0, 10); exit } /^$/ { exit }' "$1" 2>/dev/null)"
  case "$fin" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$1.readkeys-$fin"
}
#
# Exits with WHY a key could not be issued, each its own cause and remedy (L11, L111), read back
# into words by ar_review_key_failure: 2 the review records no finish time, 3 a tool it needs
# (od, python3, /dev/urandom) is missing, 4 nothing could be written beside the review, 5 the
# secret the key is kept under could not be made or read.
ar_readkeys_issue() {   # $1 = finished review file -> prints a fresh key
  local kf k h
  kf="$(ar__readkeys_file "$1")" || return 2
  command -v od >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 && [ -r /dev/urandom ] || return 3
  k="$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  [ "${#k}" -eq 16 ] || return 3
  { mkdir -p "$AR_STATE_DIR"; } 2>/dev/null || return 5
  ar__helper_secret_make || return 5
  h="$(ar__helper_key_mac "$k")"
  [ "${#h}" -eq 64 ] || return 5
  # Braced, so a refused redirection is silenced too: it fails before an inner 2> applies.
  # Only ever appended, never rewritten: a trim raced concurrent appends and dropped keys that had
  # been shown (lessons review of #795). The size is 65 bytes per showing of this one review, so
  # a thousand refusals is 65 KB, and the file goes with the review in the 14 day sweep.
  { printf '%s\n' "$h" >> "$kf"; } 2>/dev/null || return 4
  printf '%s' "$k"
}
# The sentence for an ar_readkeys_issue failure: what went wrong and the remedy that fits it.
ar_review_key_failure() {   # $1 = its exit code, $2 = the review file, $3 = the restart command
  case "$1" in
    2) printf 'this review file records no finish time, so it cannot be given a read key and no merge can show these were read; run it again with: %s' "$3" ;;
    3) printf 'no read key could be issued because od, python3 or /dev/urandom is missing on this machine, so no merge can show these were read; install the missing tool (re-running the review will not help), or merge with the override after telling Dan why' ;;
    4) printf 'no read key could be issued because it could not be written beside %s, so no merge can show these were read; make that folder writable, or merge with the override after telling Dan why' "$2" ;;
    5) printf 'no read key could be issued because the secret it is kept under, in %s, could not be made or read (the folder not writable, or another gate still replacing a damaged one), so no merge can show these were read; try the same command again, and if it is refused the same way make that folder writable, or merge with the override after telling Dan why' "$AR_STATE_DIR" ;;
    *) printf 'no read key could be issued (cause %s unknown), so no merge can show these were read; merge with the override after telling Dan why' "$1" ;;
  esac
}
ar_readkeys_valid() {   # $1 = finished review file, $2 = presented key -> 0 when it was issued
  local kf h
  case "$2" in ''|*[!a-f0-9]*) return 1 ;; esac
  kf="$(ar__readkeys_file "$1")" || return 1
  h="$(ar__helper_key_mac "$2")" || return 1
  [ "${#h}" -eq 64 ] && grep -qxF "$h" "$kf" 2>/dev/null
}
# The acknowledgement a read leaves (claude-config#788, #599): the review's finish time, which names
# the review it read, and a MAC binding that time to the action that presented the key, so a push's
# acknowledgement cannot stand for a merge's. Written by lib/pr-review.sh once a presented key is
# valid, and written again for the later review when a later head carries it over.
#
# WHICH REVIEW IT READ (claude-config#1739). The MAC bound only the finish time and the action, so a
# valid acknowledgement copied beside another review that finished in the same second read that one
# too. It now also binds the review's own identity: the review file's name, which is the repository's
# key and the head it reviewed. A carried review is a new file, so its acknowledgement is signed for
# it afresh, and only from one that is valid for the review it carries.
ar__readkeys_ack_mac() {   # $1 = review file, $2 = finish time, $3 = merge or push -> its MAC, or return 1
  local id="${1##*/}"
  [ -n "$id" ] || return 1
  ar__helper_key_mac "ack:$3:$id:$2"
}
ar_readkeys_ack_write() {   # $1 = acknowledgement file, $2 = review file, $3 = finish time, $4 = merge or push -> 0 once written
  local m
  case "$3" in ''|*[!0-9]*) return 1 ;; esac
  m="$(ar__readkeys_ack_mac "$2" "$3" "$4")" || return 1
  [ "${#m}" -eq 64 ] || return 1
  { printf 'finished=%s\nmac=%s\n' "$3" "$m" > "$1"; } 2>/dev/null
}
ar_readkeys_ack_ok() {   # $1 = acknowledgement file, $2 = review file, $3 = finish time, $4 = merge or push -> 0 when it is one
  local m
  case "$3" in ''|*[!0-9]*) return 1 ;; esac
  m="$(ar__readkeys_ack_mac "$2" "$3" "$4")" || return 1
  [ "${#m}" -eq 64 ] && [ "$(cat "$1" 2>/dev/null)" = "finished=$3"$'\n'"mac=$m" ]
}

# READ KEYS TYPED IN FRONT OF THE MERGE HELPER (claude-config#1673). A gate reads a typed merge's key
# from the command's own text, so only a session that was shown the key can present it. The merge
# helper, lib/merge-when-ready.sh, takes its key from its ENVIRONMENT, and no gate counts the helper
# as a merge, so a Bash call that ran it, grepped the key out of its refusal and ran it again with
# PR_REVIEW_READ="$key" merged with nobody having read the findings (found 2026-10-24 by the #1587
# builder; #1587 closed only the Monitor form). So pr-review-gate.sh, which sees each Bash command
# before it runs, records a key TYPED as a literal in front of the helper, and the helper takes a key
# from its environment only when it was recorded. A key in a variable, an export or a substitution is
# unknown when the command is read, so it is never recorded. Each record is one empty file, swept
# after 14 days with the reviews themselves.
#
# A RECORD A SESSION CANNOT MINT (claude-config#1700). The record was named by the key's sha256, so
# a session's own shell command could make one by hand for a key it had grepped, which is the very
# merge the gate exists to stop. It is now named by an HMAC-SHA256 of the key under a secret that only
# the gate creates, kept beside the folder as helper-keys.secret, readable by its owner alone, and
# pr-review-gate.sh refuses any Bash command naming the folder, the secret or the functions below that
# write them. A file made without the secret is named by nothing the helper looks for. The helper
# reads the secret to check a record and never creates one, so with no secret no key is accepted.
# What this does not stop, being one user's files: a session that hides the name from the gate (a
# glob, an escape, a script file written first) can still read the secret or call the recorder.
ar__helper_keys_dir() { printf '%s/helper-keys' "$AR_STATE_DIR"; }
ar__helper_secret_file() { printf '%s/helper-keys.secret' "$AR_STATE_DIR"; }
ar__helper_secret_ok() {   # $1 = the secret file -> 0 when it holds a secret (64 lowercase hex)
  local s
  s="$(cat "$1" 2>/dev/null)" || return 1
  [ "${#s}" -eq 64 ] || return 1
  case "$s" in *[!a-f0-9]*) return 1 ;; esac
  return 0
}
# Made by the gate alone, the first time it records a key, and in both cases the FIRST maker wins, so
# no gate records under a secret another then replaces (assume it runs twice):
# With none there, each links its own under the name, which only one link can take, and the others
# drop theirs and read the winner's. With one there that is not a secret (cut short, emptied), which
# could check nothing anyway, it is replaced only under a lock (a mkdir, which only one can make),
# and the holder looks again once it has the lock, so a gate that saw it damaged after another had
# already replaced it leaves the new one alone. The rename puts the new secret in place in one step,
# so it is never missing. A gate that finds the lock held waits for the holder and reads its secret,
# and never replaces it itself. A lock over a minute old was left by a gate that died holding it, and
# is cleared.
# AR_HELPER_SECRET_SLEEP and AR_HELPER_SECRET_PAUSE are the test's: the sleep between looks at a held
# lock (L524), and a pair of fifos holding a gate just after it has seen the secret damaged, so the
# race above can be run in a set order. Neither changes what is recorded.
ar__helper_secret_make() {   # -> 0 once a secret is in place
  local f t s lock tries
  f="$(ar__helper_secret_file)"
  ar__helper_secret_ok "$f" && return 0
  if [ -n "${AR_HELPER_SECRET_PAUSE:-}" ]; then
    printf 'reached\n' > "$AR_HELPER_SECRET_PAUSE.reached"; read -r _ < "$AR_HELPER_SECRET_PAUSE.go"
  fi
  command -v od >/dev/null 2>&1 && [ -r /dev/urandom ] || return 1
  s="$(od -An -N32 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  [ "${#s}" -eq 64 ] || return 1
  t="$f.$$.tmp"
  { ( umask 077 && printf '%s' "$s" > "$t" ) && chmod 600 "$t"; } 2>/dev/null || { rm -f "$t" 2>/dev/null; return 1; }
  if ! [ -e "$f" ]; then
    ln "$t" "$f" 2>/dev/null
    if ar__helper_secret_ok "$f"; then rm -f "$t" 2>/dev/null; return 0; fi
  fi
  lock="$f.lock"
  [ -n "$(find "$lock" -maxdepth 0 -type d -mmin +1 2>/dev/null)" ] && rmdir "$lock" 2>/dev/null
  if mkdir "$lock" 2>/dev/null; then
    ar__helper_secret_ok "$f" || mv -f "$t" "$f" 2>/dev/null
    rm -f "$t" 2>/dev/null
    rmdir "$lock" 2>/dev/null
    ar__helper_secret_ok "$f"
    return
  fi
  rm -f "$t" 2>/dev/null
  # Fifty looks a fiftieth of a second apart (set here, not measured): the holder only looks again
  # and renames, so a wait longer than that means it died, and its lock is cleared on a later try.
  tries=0
  while [ "$tries" -lt 50 ]; do
    ar__helper_secret_ok "$f" && [ ! -d "$lock" ] && return 0
    "${AR_HELPER_SECRET_SLEEP:-sleep}" 0.02
    tries=$((tries + 1))
  done
  return 1
}
# The HMAC, in python so the secret is read from its file and never passed on a command line, where
# any process could read it while it ran.
ar__helper_key_mac() {   # $1 = a key -> its HMAC-SHA256 under the secret, or return 1
  local f
  f="$(ar__helper_secret_file)"
  ar__helper_secret_ok "$f" || return 1
  printf '%s' "$1" | python3 -c '
import hashlib, hmac, sys
with open(sys.argv[1], "rb") as fh:
    secret = bytes.fromhex(fh.read().decode("ascii", "strict").strip())
sys.stdout.write(hmac.new(secret, sys.stdin.buffer.read(), hashlib.sha256).hexdigest())
' "$f" 2>/dev/null
}
ar_helper_key_record() {   # $1 = a key typed in front of the helper -> 0 once recorded
  local d m
  case "$1" in ''|*[!a-f0-9]*) return 1 ;; esac
  d="$(ar__helper_keys_dir)"
  { mkdir -p "$d"; } 2>/dev/null || return 1
  ar__helper_secret_make || return 1
  m="$(ar__helper_key_mac "$1")"
  [ "${#m}" -eq 64 ] || return 1
  { : > "$d/$m"; } 2>/dev/null || return 1
  find "$d" -mindepth 1 -maxdepth 1 -type f -mtime +14 -delete 2>/dev/null || true
  return 0
}
ar_helper_key_typed() {   # $1 = the key the helper was given -> 0 when a typed command presented it
  local m
  case "$1" in ''|*[!a-f0-9]*) return 1 ;; esac
  m="$(ar__helper_key_mac "$1")" || return 1
  [ "${#m}" -eq 64 ] && [ -f "$(ar__helper_keys_dir)/$m" ]
}

# THE OPENING CHECK'S RECORD, WHICH A SESSION CANNOT MINT EITHER (claude-config#5136).
# lib/pr-opening-check.sh records what its checks came to for one head of one repository, and
# review-before-pr-gate.sh opens a pull request only on a head whose record says passed. A plain
# file would be a pass anybody could write, so every record ends with one line, `mac`, holding the
# HMAC-SHA256 of the repository's key, the head and the record's own lines under the secret above.
# A record without that line, with another head's or repository's, or made under another secret is
# read as one the check did not write. The signed text begins with a word no typed helper key can
# hold (a key is hex), so neither kind of record can be made from the other's HMAC.
# pr-review-gate.sh refuses a Bash command that could write these the way it refuses one for the
# read keys: every name here is spelled opening-pass or opening_pass, which is what it matches.
# The same limit holds as above: a session that hides the name from that gate can still call these.
ar__opening_pass_dir() { printf '%s/opening-passes' "$AR_STATE_DIR"; }
ar__opening_pass_file() {   # $1 = a repository's key, $2 = a head -> where its record is kept
  printf '%s/%s/%s' "$(ar__opening_pass_dir)" "$1" "$2"
}
ar__opening_pass_mac() {   # $1 = a repository's key, $2 = a head, $3 = the record's lines
  ar__helper_key_mac "$(printf 'opening-pass\n%s\n%s\n%s' "$1" "$2" "$3")"
}
# The lines come on stdin. The secret is made here when this Mac has none yet, as the gate makes it
# when it first records a typed key: the first check on a Mac would otherwise have nothing to sign
# under, and no head there could ever pass.
ar_opening_pass_record() {   # $1 = a repository's key, $2 = a head, whole -> 0 once written
  local f t body m
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  case "$2" in ''|*[!0-9a-f]*) return 1 ;; esac
  body="$(cat)"
  f="$(ar__opening_pass_file "$1" "$2")"
  { mkdir -p "${f%/*}"; } 2>/dev/null || return 1
  ar__helper_secret_make || return 1
  m="$(ar__opening_pass_mac "$1" "$2" "$body")"
  [ "${#m}" -eq 64 ] || return 1
  t="$f.$$.tmp"
  if { printf '%s\nmac\t%s\n' "$body" "$m" > "$t"; } 2>/dev/null && mv -f "$t" "$f" 2>/dev/null; then return 0; fi
  rm -f "$t" 2>/dev/null
  return 1
}
# Prints the record's lines, without its mac, and returns 0 only for a record signed as above.
# 1 = no record is there. 2 = a file is there that the recorder did not write for this head.
# 3 = this Mac has no secret, so nothing there can be checked. It reads the secret and never makes it.
ar_opening_pass_read() {   # $1 = a repository's key, $2 = a head, whole
  local f all m body want
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  case "$2" in ''|*[!0-9a-f]*) return 1 ;; esac
  f="$(ar__opening_pass_file "$1" "$2")"
  [ -f "$f" ] || return 1
  ar__helper_secret_ok "$(ar__helper_secret_file)" || return 3
  all="$(cat "$f" 2>/dev/null)" || return 2
  m="${all##*$'\n'}"
  case "$m" in mac$'\t'*) m="${m#mac$'\t'}" ;; *) return 2 ;; esac
  body="${all%$'\n'*}"
  want="$(ar__opening_pass_mac "$1" "$2" "$body")" || return 2
  [ "${#want}" -eq 64 ] && [ "$m" = "$want" ] || return 2
  printf '%s\n' "$body"
}

# Text from the reviewer, made safe to print (claude-config#581): stdin to stdout through the one
# rule file, lib/review-redact.sed, which says what it drops and what it redacts. The runner
# (lib/ai-review-run.py) sends the reviewer's stderr and any unparsed answer through this BEFORE
# writing them, and ar_capped_body sends every display through it again, so a review file written
# before this existed is redacted on the way out. With the rule file missing it prints NOTHING and
# fails, never the raw text: a redactor that cannot run must withhold, not pass through (L42).
#
# --stderr is for the reviewer's stderr only: it also drops every line that is a settings or
# permission rule warning. Claude Code's warning about a wildcard permission rule quotes the rule
# verbatim, the rule is the person's own configuration and never the reason a review failed, and
# on 2026-09-24 in Bidspoke one held a live Supabase secret key inside a curl command. It is not
# applied to a review's findings, which may legitimately name a settings file.
ar_redact() {   # [--stderr]
  local rules drop='/[Pp]ermission rule|[Pp]ermissions?\.(allow|deny|ask)|settings(\.local)?\.json|[Ss]ettings warning|Bash\(/d'
  # The folder of this file by parameter expansion, never dirname (claude-config#1104).
  rules="${BASH_SOURCE[0]%/*}"; [ "$rules" != "${BASH_SOURCE[0]}" ] || rules=.
  rules="$(cd "${rules:-/}" && pwd)/review-redact.sed"
  if [ ! -r "$rules" ]; then
    cat >/dev/null
    printf '\n(withheld: lib/review-redact.sed is missing, so this text could not be redacted)\n'
    return 1
  fi
  if [ "${1:-}" = "--stderr" ]; then
    LC_ALL=C sed -E -e "$drop" -f "$rules"
  else
    LC_ALL=C sed -E -f "$rules"
  fi
}

# GENERATED FILES, as the repository itself marks them (claude-config#591). A file .gitattributes
# sends to a merge driver of its own (`merge=<name>`, other than git's built in text, binary and
# union, which hand written files use too) or marks `linguist-generated` is produced from the tree,
# so at twenty lines of context its diff is mostly text nobody wrote: on overture PR #4401 the
# generated project.pbxproj (measured 2026-09-30), 30 added lines, was 145 KB of the 373 KB that put an ordinary branch
# over the review cap. Read from the attributes AT the head being reviewed, never the checkout's,
# which may be on another branch entirely (L398). Prints the changed paths so marked, one per line.
ar_generated_paths() {   # $1 = base, $2 = head, $3.. = pathspecs (none means every file)
  local base="$1" head="$2" names
  shift 2
  names="$(git -c core.quotepath=false diff --name-only "$base" "$head" -- "$@" 2>/dev/null)"
  ar_generated_among "$names" "$head"
}

# Which of the newline separated names in $1 the repository marks generated, one per line in the
# order asked, read from the attributes at commit $2, or from the working tree when $2 is empty (a
# change not yet committed, which is what the push lessons advisory reads for a commit then push,
# claude-config#1525). The one reader of the signal: the push review and the advisory both ask here.
ar_generated_among() {   # $1 = names, $2 = a commit, or empty for the working tree
  local names="$1" attrs
  [ -n "$names" ] || return 0
  if [ -n "${2:-}" ]; then
    # --source needs git 2.40; an older git reads the working tree's attributes instead, which is the
    # checkout rather than the head and is said nowhere, so it is the fallback and not the rule.
    attrs="$(ar__check_attr "$names" --source "$2")" || attrs="$(ar__check_attr "$names")"
  else
    attrs="$(ar__check_attr "$names")"
  fi
  ar__marked_generated "$attrs"
}

# The attributes that mark a file generated, for each of the newline separated names in $1, read
# with any further arguments (--source <commit>) handed to check-attr. NUL separated both ways (-z),
# because check-attr C-quotes a non-ASCII name in its ordinary output whatever core.quotepath says,
# and a quoted name matches no file. Each answer is then three fields, path, attribute, value,
# turned into three lines. pipefail inside, or the status is tr's and a git refusing --source would
# read as an answer and never reach a fallback.
ar__check_attr() {   # $1 = names, $2.. = check-attr options
  local names="$1"
  shift
  (set -o pipefail; printf '%s\n' "$names" | tr '\n' '\0' \
    | git check-attr -z "$@" --stdin linguist-generated merge 2>/dev/null | tr '\0' '\n')
}

# The names an ar__check_attr answer marks generated, one per line, in the order asked.
ar__marked_generated() {   # $1 = ar__check_attr output
  printf '%s\n' "$1" | awk '
    NR % 3 == 1 { p = $0; next }
    NR % 3 == 2 { a = $0; next }
    {
      v = $0
      if (a == "linguist-generated" && (v == "set" || v == "true")) gen[p] = 1
      if (a == "merge" && v !~ /^(unspecified|unset|set|text|binary|union)$/) gen[p] = 1
      if (!(p in seen)) { seen[p] = 1; order[++n] = p }
    }
    END { for (i = 1; i <= n; i++) if (order[i] in gen) print order[i] }'
}

# A size as the review's messages give it, "812 bytes" or "145.3 KB": one awk function, so the file
# list, the start line, the verdict and the nudge cannot spell one size two ways.
AR_AWK_SIZE='function size(b) { return b >= 1024 ? sprintf("%d.%d KB", int(b / 1024), int((b % 1024) * 10 / 1024)) : sprintf("%d bytes", b) }'
ar_size_text() {   # $1 = bytes
  case "$1" in ''|*[!0-9]*) printf 'an unknown size'; return ;; esac
  awk -v b="$1" "$AR_AWK_SIZE"' BEGIN { printf "%s", size(b) }'
}

# The one sentence naming what a pull request review left out (claude-config#583), from the
# "<bytes><TAB><path><TAB><kind><TAB><why>" rows lib/pr-review.sh writes beside the review as
# <review>.leftout. Largest first, by name only while the names stay under 1,500 characters and ten
# files, then how many more and the file holding them all: a branch with hundreds of fixtures must
# not push a refusal past the 10,000 character hook output cap, which cuts it silently so the first
# names read as the whole list (L351). Prints nothing when nothing was left out. Every surface that
# reports a review prints it (the gate's verdicts and the start line; the nudge no longer reports
# these reviews, claude-config#1090), so none reports a review without saying what it did not
# read. A review refused as too large never ran, so for that outcome ($2) it says what WOULD have
# been left out, never that a review left it out (L11).
#
# The sorted rows reach awk as a here-string rather than through a pipe (claude-config#1120): the
# program starts with $AR_AWK_SIZE, so the pipefail check cannot read all of it and names a pipe
# into it as unjudged. A here-string has no writer that awk could leave behind.
ar_left_out_note() {   # $1 = the .leftout file, $2 = the review's status
  [ -s "$1" ] || return 0
  local rows
  rows="$(LC_ALL=C sort -t "$(printf '\t')" -k1,1nr "$1" 2>/dev/null)"
  LC_ALL=C awk -F '\t' -v file="$1" -v max=10 -v chars=1500 -v status="${2:-}" "$AR_AWK_SIZE"'
    NF >= 4 && $2 != "" {
      n++; total += $1
      item = $2 " (" $4 ", " size($1) ")"
      if (shown < max && length(list) + length(item) <= chars) { list = list (list == "" ? "" : "; ") item; shown++ }
    }
    END {
      if (!n) exit
      more = (n > shown) ? sprintf("%s%d %s, all listed in %s", shown ? "; and " : "", n - shown, shown ? "more" : "file(s)", file) : ""
      if (status == "too-large")
        printf "Would have been left out of the review as proven to need no reading, had the rest fitted: %d file(s), %s in all: %s%s.\n", n, size(total), list, more
      else
        printf "Not read by this review: %d file(s), %s in all, left out because the branch was over the size cap and each is proven to need no reading: %s%s.\n", n, size(total), list, more
    }' <<< "$rows"
}

# FILES A REVIEW OVER THE CAP MAY LEAVE OUT, because each is PROVEN to need no reading
# (claude-config#583). Slate PR #2794 was refused at 314 KB when 219 KB of it was one regenerated
# test fixture, and on 2026-10-08 four claude-config branches went over the cap (315 to 472 KB)
# mostly on byte for byte copies of mod-kit's readers. Prints "<path><TAB><kind><TAB><reason>" for
# each file changed between $1 and $2 that is one of:
#   generated   marked so by .gitattributes (ar_generated_paths' rule) at BOTH the base and the
#               head, so a branch cannot excuse its own file from review by adding the mark in the
#               same branch; a git that cannot read attributes from a commit proves nothing
#   fixture     a data file (json, jsonl, ndjson, csv, tsv, xml, txt) under a fixtures or
#               __fixtures__ folder; code there (a script, a test) is read like any other
#   copy        <prefix>mods/<mod>/tests/mod-kit/<path> whose content at the head is byte for byte
#               that of <prefix>mods/mod-kit/<path> at the head (the copy that
#               tools/check-mod-shared-parts.sh holds identical), proven here by comparing the two
#               blobs, never by trusting that check
#   design      a settled design round page (claude-config#1696): an HTML file under docs/design at
#               the repository's top, the place the design round guard calls a settled design's
#               (isDesignRecord), whose text at the head the design rounds skill's own check,
#               design_file.py --sealed (#1524), answers "sealed": exactly what make-settled.py wrote,
#               the captured product page with the round drawn in, settled by Dan. Slate's #4212 was
#               refused whole for one 521 KB page. The seal proves the text is unchanged since it was
#               sealed, on either Mac; it does not prove who sealed it, since anyone can compute the
#               hash, so a page is left out only on a branch over the cap, and named wherever the
#               review is reported. A hand edited or unsealed page, or one the check cannot be run on
#               (no python3, no design_file.py, an older one that answers in another shape), is read.
# Anything not proven is not printed, and so is read: an unproven file is never left out (L93).
AR_FIXTURE_DATA_RE='(^|/)(fixtures|__fixtures__)/(.*/)?[^/]+\.(json|jsonl|ndjson|csv|tsv|xml|txt)$'
AR_MODKIT_COPY_RE='^(.*/)?mods/([^/]+)/tests/mod-kit/(.+)$'
AR_DESIGN_RECORD_RE='^[Dd][Oo][Cc][Ss]/[Dd][Ee][Ss][Ii][Gg][Nn]/[^/].*\.[Hh][Tt][Mm][Ll]?$'
# The skill's check, beside these hooks in the checkout (payload/skills) and once installed
# (~/.claude/skills) alike, and no setting points it anywhere else: one would let a caller name a
# program that calls every page sealed, so a branch over the cap skips reading any docs/design page,
# and a marker gating it stops nothing, since whoever sets one can set the other. A test of another
# checker sources a copy of this lib with its stand-in beside it (test-pr-review.sh). Made absolute
# here, by parameter expansion and builtins only (test-lib-self-locate.sh), because a caller may cd
# before asking (the lessons advisory reads from the repository's top).
AR_COMMON_DIR="${BASH_SOURCE[0]%/*}"; [ "$AR_COMMON_DIR" != "${BASH_SOURCE[0]}" ] || AR_COMMON_DIR=.
AR_COMMON_DIR="$(cd "${AR_COMMON_DIR:-/}" 2>/dev/null && pwd)"

# Whether the file at $2 in commit $1 is a settled design exactly as make-settled.py sealed it. Only
# an exit 0 that says "sealed" counts, as the design round guard reads it: a design_file.py from
# before #1524 ignores --sealed and exits 0 saying nothing.
ar__design_sealed() {   # $1 = commit, $2 = path
  local py="$AR_COMMON_DIR/../../skills/design-rounds/design_file.py" out
  [ -f "$py" ] || return 1
  out="$(git show "$1:$2" 2>/dev/null | python3 -I "$py" --sealed 2>/dev/null)" || return 1
  [ "$out" = sealed ]
}
ar_left_out_candidates() {   # $1 = base, $2 = head
  local base="$1" head="$2" names gen p src a b
  names="$(git -c core.quotepath=false diff --name-only "$base" "$head" 2>/dev/null)"
  [ -n "$names" ] || return 0
  gen="$(ar_generated_paths "$base" "$head")"
  if [ -n "$gen" ]; then
    # Marked at the base too, read from the base commit itself, or it is not proven.
    if gen="$(ar__check_attr "$gen" --source "$base")"; then gen="$(ar__marked_generated "$gen")"; else gen=""; fi
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "
$gen
" in *"
$p
"*) printf '%s\tgenerated\tmarked generated in .gitattributes\n' "$p"; continue ;; esac
    if [[ "$p" =~ $AR_FIXTURE_DATA_RE ]]; then
      printf '%s\tfixture\tfixture data\n' "$p"; continue
    fi
    if [[ "$p" =~ $AR_DESIGN_RECORD_RE ]] && [[ "/$p/" != */../* ]] && ar__design_sealed "$head" "$p"; then
      printf '%s\tdesign\ta settled design round page, sealed by make-settled.py\n' "$p"; continue
    fi
    if [[ "$p" =~ $AR_MODKIT_COPY_RE ]] && [ "${BASH_REMATCH[2]}" != "mod-kit" ]; then
      src="${BASH_REMATCH[1]}mods/mod-kit/${BASH_REMATCH[3]}"
      a="$(git rev-parse -q --verify "$head:$p" 2>/dev/null)"
      b="$(git rev-parse -q --verify "$head:$src" 2>/dev/null)"
      if [ -n "$a" ] && [ "$a" = "$b" ]; then
        printf '%s\tcopy\tidentical to %s\n' "$p" "$src"; continue
      fi
    fi
  done <<NAMES
$names
NAMES
}

# THE SIZE OF EACH CANDIDATE a review over its cap may leave out (claude-config#5410): exactly what
# one `git diff -- :(literal)<path>` of that file alone prints, at no context for a generated file
# and twenty lines otherwise, which is what decides the files put back. Measured from one git diff
# per context plus one `--raw` listing, never one git per file: a branch of 2000 data files spent
# most of its 35 s start on 2000 git processes. Each pass is cut back into files at the header git
# starts every file with, in the order --raw lists them; a file whose type changes (a file made a
# symlink) is printed as a delete and an add, two headers. Where that cut cannot be trusted, every
# size is measured one file at a time instead: a git that failed; a path the pass printed that is
# not a candidate, or that sits under one (a file made a folder of its name, whose diff also prints
# the folder's files); a header count other than the one expected, or bytes outside every header (a
# submodule shown as a log, an external diff, text that converts to no change).
# Prints "<bytes><TAB><path><TAB><kind><TAB><why>" for each row of $3, in its order.
ar_left_out_sizes() {   # $1 = base, $2 = head, $3 = rows from ar_left_out_candidates
  local base="$1" head="$2" cands="$3" p kind why tmp ok=1 b20 b0
  local -a all=() gen=() rest=()
  while IFS=$'\t' read -r p kind why; do
    [ -n "$p" ] || continue
    all+=(":(literal)$p")
    if [ "$kind" = generated ]; then gen+=(":(literal)$p"); else rest+=(":(literal)$p"); fi
  done <<< "$cands"
  [ "${#all[@]}" -gt 0 ] || return 0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ar-sizes.XXXXXX" 2>/dev/null)" || tmp=""
  if [ -n "$tmp" ] && [ -d "$tmp" ]; then
    printf '%s\n' "$cands" > "$tmp/cands"
    : > "$tmp/u20"; : > "$tmp/u0"
    git -c core.quotepath=false diff --raw --no-renames "$base" "$head" -- "${all[@]}" > "$tmp/raw" 2>/dev/null || ok=0
    [ "$ok" = 0 ] || [ "${#rest[@]}" -eq 0 ] || git diff --no-color --no-renames -U20 "$base" "$head" -- "${rest[@]}" > "$tmp/u20" 2>/dev/null || ok=0
    [ "$ok" = 0 ] || [ "${#gen[@]}" -eq 0 ] || git diff --no-color --no-renames -U0 "$base" "$head" -- "${gen[@]}" > "$tmp/u0" 2>/dev/null || ok=0
    b20="$(wc -c < "$tmp/u20" | tr -d '[:space:]')"; b0="$(wc -c < "$tmp/u0" | tr -d '[:space:]')"
    if [ "$ok" = 1 ] && LC_ALL=C awk -v cf="$tmp/cands" -v rf="$tmp/raw" -v f20="$tmp/u20" -v f0="$tmp/u0" -v b20="${b20:-x}" -v b0="${b0:-x}" '
      function last_slash(s,   i, j) { j = 0; while ((i = index(substr(s, j + 1), "/")) > 0) j += i; return j }
      FILENAME == cf {
        t = index($0, "\t"); if ($0 == "" || t == 1) next
        p = (t ? substr($0, 1, t - 1) : $0)
        n++; path[n] = p; row[n] = $0; cand[p] = 1; size[p] = 0
        grp[p] = (split($0, f, "\t") >= 2 && f[2] == "generated") ? "g" : "r"
        next
      }
      FILENAME == rf {
        t = index($0, "\t"); if (!t) { bad = 1; next }
        p = substr($0, t + 1)
        if (substr(p, 1, 1) == "\"" || !(p in cand)) { bad = 1; next }
        for (q = p; (i = last_slash(q)) > 0; ) { q = substr(q, 1, i - 1); if (q in cand) bad = 1 }
        split(substr($0, 2, t - 2), m, " ")
        k = (m[1] != "000000" && m[2] != "000000" && substr(m[1], 1, 3) != substr(m[2], 1, 3)) ? 2 : 1
        for (j = 0; j < k; j++) owner[grp[p], ++want[grp[p]]] = p
        next
      }
      {
        g = (FILENAME == f0) ? "g" : "r"
        if (substr($0, 1, 11) == "diff --git ") {
          if (++seen[g] > want[g]) { bad = 1; next }
          cur[g] = owner[g, seen[g]]
        } else if (!seen[g]) { bad = 1; next }
        size[cur[g]] += length($0) + 1; got[g] += length($0) + 1
      }
      END {
        if (bad || seen["r"] + 0 != want["r"] + 0 || seen["g"] + 0 != want["g"] + 0) exit 1
        if (got["r"] + 0 != b20 || got["g"] + 0 != b0) exit 1
        for (i = 1; i <= n; i++) printf "%d\t%s\n", size[path[i]], row[i]
      }' "$tmp/cands" "$tmp/raw" "$tmp/u20" "$tmp/u0" > "$tmp/out" 2>/dev/null; then
      cat "$tmp/out"; rm -rf "$tmp"; return 0
    fi
    rm -rf "$tmp"
  fi
  ar__left_out_sizes_each "$base" "$head" "$cands"
}

# The same sizes, one git diff per file: what ar_left_out_sizes falls back to where one pass cannot
# be cut into files it can trust.
ar__left_out_sizes_each() {   # $1 = base, $2 = head, $3 = rows from ar_left_out_candidates
  local p kind why b
  while IFS=$'\t' read -r p kind why; do
    [ -n "$p" ] || continue
    case "$kind" in
      generated) b="$(git diff --no-color -U0 "$1" "$2" -- ":(literal)$p" 2>/dev/null | wc -c | tr -d '[:space:]')" ;;
      *) b="$(git diff --no-color -U20 "$1" "$2" -- ":(literal)$p" 2>/dev/null | wc -c | tr -d '[:space:]')" ;;
    esac
    printf '%s\t%s\t%s\t%s\n' "${b:-0}" "$p" "$kind" "$why"
  done <<< "$3"
}

# EMBEDDED BASE64 IS LEFT OUT of what a review reads (claude-config#2307). The branch behind #2088
# was 6.2 MB of diff, almost all of it image data in saved design captures, and was refused whole
# over content no reviewer can read. Reads stdin, writes stdout. With no argument stdin is a git diff:
# only content lines are touched (hunk counts decide what is content, so a removed line starting
# "--- a/" is content), their one character prefix is kept out of the run, and a line is named by
# its line in the head, or "of the base" for a removed one. With a path, stdin is that file's full
# text. Each run of base64 characters is replaced by "[base64 left out of this review: <size>,
# <path> line <n>]" when it is AR_EMBEDDED_MIN (1,000) or more long, or AR_EMBEDDED_DATA_MIN (100)
# or more right after "data:<type>;base64,", whose prefix stays visible. Measured over every first
# parent commit of four repositories (6,040): no run that was not a data URI's payload reached 109
# characters, and the data URI payloads under 100 were test fixtures whose few bytes are the test.
# With AR_EMBEDDED_LOG set, each replacement appends "<bytes><TAB><path><TAB>line <n>[ of the
# base]" to it, for ar_embedded_note. Linear in the line: runs are bracketed by one gsub and split,
# never cut out one substr at a time, so a 6 MB line costs one pass; a line shorter than the
# smaller minimum is printed untouched, and a line already holding the bracket bytes is too.
AR_EMBEDDED_MIN="${AR_EMBEDDED_MIN:-1000}"
AR_EMBEDDED_DATA_MIN="${AR_EMBEDDED_DATA_MIN:-100}"
ar_elide_embedded() {   # [$1 = the path whose full text stdin is]
  LC_ALL=C awk -v plain="${1:-}" -v min="$AR_EMBEDDED_MIN" -v dmin="$AR_EMBEDDED_DATA_MIN" -v logf="${AR_EMBEDDED_LOG:-}" "$AR_AWK_SIZE"'
    BEGIN { least = (dmin < min) ? dmin : min }
    function datauri(recent) { return recent ~ /data:[^;,"'"'"' ]*(;[^;,"'"'"' ]*)*;base64,$/ }
    function elide(s, path, where,   n, parts, i, recent, hit, len, note) {
      if (length(s) < least || index(s, "\001") || index(s, "\002")) return s
      gsub(/[A-Za-z0-9+\/]+=*/, "\001&\002", s)
      n = split(s, parts, /[\001\002]/)
      recent = ""; hit = 0
      for (i = 1; i <= n; i++) {
        keep[i] = 1
        if (i % 2 == 0) {
          len = length(parts[i])
          if (len >= min || (len >= dmin && datauri(recent))) { keep[i] = 0; hit = 1 }
        }
        recent = recent parts[i]
        if (length(recent) > 120) recent = substr(recent, length(recent) - 119)
      }
      if (!hit) { gsub(/[\001\002]/, "", s); return s }
      s = ""
      for (i = 1; i <= n; i++) {
        if (keep[i]) { printf "%s", parts[i]; continue }
        len = length(parts[i])
        printf "[base64 left out of this review: %s, %s %s]", size(len), path, where
        if (logf != "") printf "%d\t%s\t%s\n", len, path, where >> logf
      }
      return "\001"
    }
    function emit(prefix, s, path, where,   r) {
      if (length(s) < least) { print prefix s; return }
      printf "%s", prefix
      r = elide(s, path, where)
      if (r == "\001") printf "\n"; else print r
    }
    plain != "" { emit("", $0, plain, "line " NR); next }
    (ob > 0 || nb > 0) && /^[ +-]/ {
      c = substr($0, 1, 1)
      if (c == " ") { o++; n++; ob--; nb--; w = "line " n }
      else if (c == "-") { o++; ob--; w = "line " o " of the base" }
      else { n++; nb--; w = "line " n }
      emit(c, substr($0, 2), path, w); next
    }
    /^diff --git / { path = ""; ob = nb = 0 }
    /^--- a\// { path = substr($0, 7) }
    /^\+\+\+ b\// { path = substr($0, 7) }
    /^@@ -[0-9]/ {
      split(substr($2, 2), a, ","); o = a[1] - 1; ob = (2 in a) ? a[2] + 0 : 1
      split(substr($3, 2), a, ","); n = a[1] - 1; nb = (2 in a) ? a[2] + 0 : 1
    }
    { print }
    END { if (logf != "") close(logf) }'
}

# The one sentence naming the embedded base64 a review did not read, from the rows ar_elide_embedded
# logged, deduplicated into <review>.embedded by lib/pr-review.sh. Largest first, under the same ten
# names and 1,500 characters as ar_left_out_note, for the same reason. Prints nothing when none.
ar_embedded_note() {   # $1 = the .embedded file, $2 = the review's status
  [ -s "$1" ] || return 0
  local rows
  rows="$(LC_ALL=C sort -t "$(printf '\t')" -k1,1nr "$1" 2>/dev/null)"
  LC_ALL=C awk -F '\t' -v file="$1" -v max=10 -v chars=1500 -v status="${2:-}" "$AR_AWK_SIZE"'
    NF >= 3 && $2 != "" {
      n++; total += $1
      item = $2 " " $3 " (" size($1) ")"
      if (shown < max && length(list) + length(item) <= chars) { list = list (list == "" ? "" : "; ") item; shown++ }
    }
    END {
      if (!n) exit
      more = (n > shown) ? sprintf("%s%d %s, all listed in %s", shown ? "; and " : "", n - shown, shown ? "more" : "run(s)", file) : ""
      printf "%s %d run(s) of embedded base64, %s in all, which no reviewer can read as text, the code around each still read: %s%s.\n", (status == "too-large" ? "Would have been left out of the review:" : "Not read by this review:"), n, size(total), list, more
    }' <<< "$rows"
}

# The review diff: every file at -U20, except the generated ones, which follow under a header saying
# so, at -U0, every changed line and none of the context (claude-config#591). Printed to stdout, with
# embedded base64 left out (ar_elide_embedded, #2307), so every size measured from it is too.
ar_review_diff() {   # $1 = generated paths (newline list, from ar_generated_paths), $2 = base, $3 = head, $4.. = pathspecs
  local gen="$1" base="$2" head="$3" p short rc=0
  local -a excl=() incl=()
  shift 3
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    excl+=(":(exclude,literal)$p"); incl+=(":(literal)$p")
  done <<GEN
$gen
GEN
  # A failure of git or of the filter is the diff's failure: a part read is never passed as whole.
  local -a st
  git diff --no-color -U20 "$base" "$head" -- "$@" ${excl[@]+"${excl[@]}"} | ar_elide_embedded; st=("${PIPESTATUS[@]}")
  [ "${st[0]}" -eq 0 ] || rc="${st[0]}"; [ "${st[1]}" -eq 0 ] || rc="${st[1]}"
  [ "${#incl[@]}" -gt 0 ] || return "$rc"
  short="$(git rev-parse --short "$head" 2>/dev/null || printf '%s' "$head")"
  printf '\n===== GENERATED FILES (marked so by .gitattributes at %s): only the changed lines, no context, and their full text is left out: %s =====\n' \
    "$short" "$(printf '%s\n' "$gen" | sed '/^$/d' | paste -sd ' ' -)"
  git diff --no-color -U0 "$base" "$head" -- "${incl[@]}" | ar_elide_embedded; st=("${PIPESTATUS[@]}")
  [ "${st[0]}" -eq 0 ] || rc="${st[0]}"; [ "${st[1]}" -eq 0 ] || rc="${st[1]}"
  return "$rc"
}

# Appends the full text at $3 of each file changed between $2 and $3 (added or modified, matching the
# pathspecs after $5, or every file when none are given) to $1, smallest first, while $4 bytes of
# budget last. Prints "<files in> <files out> <names left out>" for the caller's start line. Moved
# here from ai-review-on-push.sh when the pull request review needed the same context (#560): two
# copies of "which files fit" would drift (L613). Smallest first, because a change touching one
# large generated file and five small real ones should still show the five, and a file that does
# not fit is named rather than silently absent (L98).
ar_append_full_files() {   # $1 = input file, $2 = base, $3 = head, $4 = byte budget, $5.. = pathspecs
  local out="$1" base="$2" head="$3" budget="$4" line fsize f in=0 left=0 names="" short gen st=()
  shift 4
  short="$(git rev-parse --short "$head" 2>/dev/null || printf '%s' "$head")"
  # A generated file's full text is the bulk ar_review_diff exists to leave out (claude-config#591),
  # and its header already says so, so it is skipped here rather than counted as not fitting.
  gen="$(ar_generated_paths "$base" "$head" "$@")"
  local loop_input
  loop_input="$(git -c core.quotepath=false diff --name-only --diff-filter=AM "$base" "$head" -- "$@" 2>/dev/null \
           | while IFS= read -r f; do [ -n "$f" ] && printf '%s %s\n' "$(git cat-file -s "$head:$f" 2>/dev/null || echo x)" "$f"; done \
           | sort -n)" || true
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    fsize="${line%% *}"; f="${line#* }"
    case "$fsize" in ''|*[!0-9]*) continue ;; esac
    case "
$gen
" in *"
$f
"*) continue ;; esac
    # Measured and appended with embedded base64 left out (#2307), so a page whose bulk is image
    # data is read for its code. Only text over the budget is filtered to measure it: the filtered
    # text is never longer, so one already under the budget fits as it is.
    if [ "$fsize" -gt "$budget" ]; then
      fsize="$(git show "$head:$f" 2>/dev/null | AR_EMBEDDED_LOG= ar_elide_embedded "$f" | wc -c | tr -d '[:space:]')"
    fi
    if [ "$fsize" -le "$budget" ] \
       && { printf '\n\n===== FULL FILE at %s: %s =====\n' "$short" "$f"; git show "$head:$f" | ar_elide_embedded "$f"
            st=("${PIPESTATUS[@]}"); [ "${st[0]}" -eq 0 ] && [ "${st[1]}" -eq 0 ]; } >> "$out" 2>/dev/null; then
      budget=$((budget - fsize)); in=$((in + 1))
    else
      left=$((left + 1)); names="$names $f"
    fi
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  printf '%s %s%s' "$in" "$left" "$names"
}

# The durable record of every lessons review of a pull request's branch (claude-config#562). The
# review files themselves are swept after 14 days, and the measurement #562 gates the lessons core on
# runs for two to three weeks per Mac, so each finished pr review also appends ONE line here, which
# nothing sweeps. Written from the finished file, by every path that finishes one (the runner, the
# refusals lib/pr-review.sh records itself, the nudge's abandoned conversion), so no outcome has a
# second spelling (L613). Bash rather than python so a review that could not run BECAUSE python3 is
# missing is still counted.
#
# Tab separated: finished, host, repo, repo dir, sha, base, status, findings, seconds, files the
# findings name (comma joined), lessons they cite (comma joined), and since claude-config#1168 what
# reading the pull request's description and comments at the review's start came to (read, none for
# no open pull request, failed, or empty where it was never asked, as on every row written before)
# and what gh said, from <review>.prread beside the review. A failed read is counted here, with the
# review's other outcomes, so a read that keeps failing shows in pr-review-report.sh (L77).
AR_PR_LEDGER="$AR_STATE_DIR/pr-reviews.tsv"
AR_PR_OPENED="$AR_STATE_DIR/pr-opened.tsv"

# Which Mac this is, the one reading every hook makes (lib/this-mac.sh, claude-config#2561), or
# AI_REVIEW_HOST's for the suites. Loaded here only when first asked, so the hooks that source this
# file and never ask go on without it. Empty when no name can be read or the helper is missing; a
# caller that decides something by it loads lib/this-mac.sh itself first (ai-review-on-push.sh).
ar_host() {
  local h=""
  declare -F this_mac_name >/dev/null || . "$AR_COMMON_DIR/this-mac.sh" 2>/dev/null
  declare -F this_mac_name >/dev/null && h="$(this_mac_name ${AI_REVIEW_HOST:+"$AI_REVIEW_HOST"})"
  printf '%s' "$h"
}

ar_pr_ledger() {   # $1 = a finished pr review file, $2 = the repository's directory
  [ -f "$1" ] || return 1
  mkdir -p "$AR_STATE_DIR" 2>/dev/null
  # The outcome is what precedes the first tab; what gh said is the rest, put on one line with no
  # tab, so it can never add a column or a row.
  local pr_read="" pr_said="" rec=""
  [ -f "$1.prread" ] && rec="$(cat "$1.prread" 2>/dev/null)"
  if [ -n "$rec" ]; then
    pr_read="${rec%%$'\t'*}"; pr_read="${pr_read%%$'\n'*}"
    case "$rec" in *$'\t'*) pr_said="${rec#*$'\t'}" ;; esac
    pr_said="$(printf '%s' "$pr_said" | tr '\t\r\n' '   ' | awk '{ $1 = $1; print substr($0, 1, 300) }')"
  fi
  # Through the environment, never -v, which would turn a backslash gh printed into an escape.
  AR_PR_READ="$pr_read" AR_PR_SAID="$pr_said" awk -v host="$(ar_host)" -v dir="$2" -F '\t' '
    BEGIN { FS = "\n" }
    !body && /^$/ { body = 1; next }
    !body { i = index($0, "="); if (i) m[substr($0, 1, i - 1)] = substr($0, i + 1); next }
    body && match($0, /^[^ :]+:[0-9]+: /) {
      f = substr($0, 1, RLENGTH); sub(/:[0-9]+: $/, "", f)
      if (!(f in seen)) { seen[f] = 1; files = files (files == "" ? "" : ",") f }
      rest = $0
      while (match(rest, /\(L[0-9]+\)/)) {
        l = substr(rest, RSTART + 1, RLENGTH - 2)
        if (!(l in cited)) { cited[l] = 1; lessons = lessons (lessons == "" ? "" : ",") l }
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
    END {
      secs = (m["finished"] ~ /^[0-9]+$/ && m["started"] ~ /^[0-9]+$/) ? m["finished"] - m["started"] : ""
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", m["finished"], host, m["repo"], dir, m["sha"], m["base"], m["status"], m["findings"], secs, files, lessons, ENVIRON["AR_PR_READ"], ENVIRON["AR_PR_SAID"]
    }' "$1" >> "$AR_PR_LEDGER" 2>/dev/null
}

# pr-opened.tsv, tab separated: when, host, repo label, repo dir, head sha, and since
# claude-config#1006 the pull request URL gh printed (empty when it printed none). The URL is what
# lets lib/pr-review-report.sh count by pull request without asking GitHub; rows written before it
# have five columns, and the report looks those up.
ar_pr_opened() {   # $1 = repository label, $2 = its directory, $3 = the head sha, $4 = pull request URL
  mkdir -p "$AR_STATE_DIR" 2>/dev/null
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$(ar_host)" "$1" "$2" "$3" "${4:-}" >> "$AR_PR_OPENED" 2>/dev/null
}

# The pull request URL a `gh pr create` printed, from a PostToolUse payload's stdout and stderr. gh
# prints it on stdout when it opens one, and on stderr when it refuses because one already exists
# ("a pull request for branch ... already exists:" then the URL), which is the repeat that records a
# second opening of the same pull request. Prints nothing when there is none.
ar_payload_pr_url() {   # $1 = payload JSON
  local text
  if command -v jq >/dev/null 2>&1; then
    text="$(printf '%s' "$1" | jq -r '(.tool_response // "") | if type == "object" then ((.stdout // "") + "\n" + (.stderr // "")) elif type == "string" then . else "" end' 2>/dev/null)"
  else
    text="$(printf '%s' "$1" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    r = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace")).get("tool_response") or ""
except Exception:
    sys.exit(0)
if isinstance(r, dict):
    r = str(r.get("stdout") or "") + "\n" + str(r.get("stderr") or "")
sys.stdout.write(r if isinstance(r, str) else "")' 2>/dev/null)"
  fi
  printf '%s\n' "$text" | grep -oE 'https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+' | tail -1
}

# THE START OF A PULL REQUEST REVIEW (lib/pr-review.sh, claude-config#5410) runs in a process of its
# own, named in its pending marker (phase=starting) by pid and by that process's start time in the
# fixed form, the C locale and UTC0. ps prints a start time in the reader's own zone and language, so
# any other form makes a live start read as gone to a check run under another zone (#2828).
ar_proc_startc() {   # $1 = pid -> its start time in the fixed form, or nothing
  ( . "$AR_COMMON_DIR/merge-turn.sh" 2>/dev/null && turn_proc_start "$1" c )
}
ar__marker_field() {   # $1 = file, $2 = field
  awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' "$1" 2>/dev/null
}

# 0 when the process is no longer running: no process has its pid, or one that started at another
# time does. A pid or a start time that cannot be read says nothing either way, so it never makes a
# live process read as gone.
ar__proc_gone() {   # $1 = pid, $2 = its start time as recorded, in the fixed form
  local cur
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$1" 2>/dev/null || return 0
  [ -n "$2" ] || return 1
  cur="$(ar_proc_startc "$1")"
  [ -n "$cur" ] && [ "$cur" != "$2" ]
}
ar_start_gone() {   # $1 = pending marker: 0 when the start it names is no longer running
  ar__proc_gone "$(ar__marker_field "$1" starter)" "$(ar__marker_field "$1" starter_start)"
}

# THE HAND OVER. A start hands its head to the reviewer (writes the reviewer's marker over its own,
# then launches the reviewer) only while it holds <marker>.handover, and whoever takes a start's
# marker down holds the same file while it looks at the marker again and stops the start. So a start
# is never stopped between writing the reviewer's marker and launching the reviewer, and a marker a
# start has handed over is never taken down as the start's. The file names its holder by pid, start
# time and when it was taken. Every holder keeps it for seconds, so one whose holder is gone, or that
# is older than AR_HANDOVER_HOLD_SECONDS, is taken back: a holder that can never be proved gone (its
# start time unread, its pid reused) cannot keep a head waiting.
# Taking it back, giving it back, and the holder's writes to the marker (ar_handover_put,
# ar_handover_drop) each run under a kernel lock on <marker>.handover.guard and act only when the
# hand over file is still exactly the one judged or held. The kernel lets go of that lock when its
# holder dies, so no file left by a killed taker can let two takers in, and a holder whose file was
# taken back writes nothing to the marker. Never called inside $( ), whose $$ is the caller's.
AR_HANDOVER_HOLD="${AR_HANDOVER_HOLD_SECONDS:-120}"
case "$AR_HANDOVER_HOLD" in ''|*[!0-9]*) AR_HANDOVER_HOLD=120 ;; esac
AR_HANDOVER_HELD=""   # the hand over file this process holds, as written, or nothing
ar__text_field() {   # $1 = a file's text, $2 = field
  awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' <<< "$1"
}
ar__handover_stale() {   # $1 = a hand over file's text, $2 = now, $3 = seconds it may be held
  [ -n "$1" ] || return 1
  local tk
  tk="$(ar__text_field "$1" taken)"
  case "$tk" in ''|*[!0-9]*) ;; *) [ $(($2 - tk)) -gt "$3" ] && return 0 ;; esac
  ar__proc_gone "$(ar__text_field "$1" pid)" "$(ar__text_field "$1" start)"
}
# perl, because a shell has no lock the kernel takes back from a dead holder (lib/detached-start.sh
# takes one the same way). The hand over file is compared without its trailing newlines, as $( )
# reads it. Exit 0 when it acted, 1 when the file was not the one named, 2 when the guard could not
# be taken within the alarm set below (a setting, not a measurement), and 127 when there is no perl.
ar__handover_guarded() {   # $1 = take|give|put|drop|signal, $2 = marker, then: take mine judged; give held; put held from to; drop held file; signal held pid...
  perl -e '
    use Fcntl qw(:flock O_RDWR O_CREAT);
    my ($op, $m, @a) = @ARGV;
    my $lock = "$m.handover"; my $g = "$m.handover.guard";
    sysopen(my $gh, $g, O_RDWR | O_CREAT, 0600) or exit 2;
    utime(undef, undef, $g);
    $SIG{ALRM} = sub { exit 2 }; alarm 10;
    flock($gh, LOCK_EX) or exit 2;
    alarm 0;
    my $cur;
    if (open(my $fh, "<", $lock)) { local $/; $cur = <$fh>; close $fh; $cur = "" unless defined $cur; $cur =~ s/\n+\z//; }
    if ($op eq "take") {
      my ($mine, $judged) = @a;
      exit(link($mine, $lock) ? 0 : 1) unless defined $cur;
      exit 1 unless $cur eq $judged;
      exit(rename($mine, $lock) ? 0 : 1);
    }
    exit 1 unless defined $cur && $cur eq $a[0];
    exit(unlink($lock) ? 0 : 1) if $op eq "give";
    exit(rename($a[1], $a[2]) ? 0 : 1) if $op eq "put";
    exit((unlink($a[1]) || !-e $a[1]) ? 0 : 1) if $op eq "drop";
    if ($op eq "signal") { shift @a; kill("TERM", grep { /^[0-9]+$/ } @a); exit 0; }
    exit 2;
  ' "$@" 2>/dev/null
}
ar_handover_take() {   # $1 = pending marker -> 0 when this process now holds its hand over
  local lock="$1.handover" mine="$1.handover.$$" now text cur
  now="$(date +%s)"
  text="$(printf 'pid=%s\nstart=%s\ntaken=%s' "$$" "$(ar_proc_startc "$$")" "$now")"
  printf '%s\n' "$text" > "$mine" 2>/dev/null || { rm -f "$mine" 2>/dev/null; return 1; }
  if ln "$mine" "$lock" 2>/dev/null; then rm -f "$mine"; AR_HANDOVER_HELD="$text"; return 0; fi
  cur="$(cat "$lock" 2>/dev/null)"
  if ar__handover_stale "$cur" "$now" "$AR_HANDOVER_HOLD" && ar__handover_guarded take "$1" "$mine" "$cur"; then
    rm -f "$mine" 2>/dev/null; AR_HANDOVER_HELD="$text"; return 0
  fi
  rm -f "$mine" 2>/dev/null; return 1
}
# With no perl at all no process can take a hand over back (a take back needs it too), so a holder
# then gives back, or takes its marker down, by a look and a removal (the 127 arms below).
ar_handover_give() {   # $1 = pending marker; gives back only the hand over this process holds
  if [ -n "$AR_HANDOVER_HELD" ]; then
    ar__handover_guarded give "$1" "$AR_HANDOVER_HELD"
    [ $? = 127 ] && ar_handover_held "$1" && rm -f "$1.handover" 2>/dev/null
  fi
  AR_HANDOVER_HELD=""
  return 0
}
ar_handover_put() {   # $1 = pending marker, $2 = a file renamed onto it only while the hand over is held
  [ -n "$AR_HANDOVER_HELD" ] && ar__handover_guarded put "$1" "$AR_HANDOVER_HELD" "$2" "$1"
}
ar_handover_drop() {   # $1 = pending marker, removed only while the hand over is held
  [ -n "$AR_HANDOVER_HELD" ] || return 1
  ar__handover_guarded drop "$1" "$AR_HANDOVER_HELD" "$1"
  case $? in
    0) return 0 ;;
    127) ar_handover_held "$1" && rm -f "$1" 2>/dev/null ;;
    *) return 1 ;;
  esac
}
# Signals the processes named, in the same step as the look that this process still holds the hand
# over, so no take back can come between the look and the signal. 1 when it no longer holds it.
ar_handover_signal() {   # $1 = pending marker, then the process ids
  [ -n "$AR_HANDOVER_HELD" ] && ar__handover_guarded signal "$1" "$AR_HANDOVER_HELD" "${@:2}"
}
ar_handover_held() {   # $1 = pending marker: 0 while this process still holds its hand over
  [ -n "$AR_HANDOVER_HELD" ] && [ "$(cat "$1.handover" 2>/dev/null)" = "$AR_HANDOVER_HELD" ]
}

# Looked at again with the hand over held: the marker is still the start judged dead (the pid read
# before judging it) and still starting.
ar_start_marker_of() {   # $1 = pending marker, $2 = the starter judged
  [ "$(ar__marker_field "$1" phase)" = starting ] && [ "$(ar__marker_field "$1" starter)" = "$2" ]
}

# With the hand over held, settles the marker of a start judged gone: one left beside the head's
# record (the start wrote it, then could not take its marker down) is removed, and one with no record
# is taken down for the next check to start again. Anything else is left. 0 when it took one down.
ar_settle_gone_start() {   # $1 = pending marker, $2 = the starter judged, $3 = why, as a sentence
  local final="${1%.pending}"
  ar_start_marker_of "$1" "$2" || return 1
  if [ -e "$final" ]; then
    ar_handover_drop "$1" && rm -f "$final.startsaid.part" "$final.startlog" 2>/dev/null
    touch "$AR_STATE_DIR/.updated" 2>/dev/null || true
    return 1
  fi
  ar_take_down_start "$1" "$3"
}

# 0 when the start the marker names is provably still that process: its pid runs, with the start time
# the marker recorded.
ar_start_is_live() {   # $1 = pending marker
  local pid st cur
  pid="$(ar__marker_field "$1" starter)"; st="$(ar__marker_field "$1" starter_start)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  [ -n "$st" ] || return 1
  cur="$(ar_proc_startc "$pid")"
  [ -n "$cur" ] && [ "$cur" = "$st" ]
}

# Takes a start's marker down, never recording it abandoned (an abandoned record is one the pull
# request gate does not hold), so the next check starts it again. What the start last said and its
# error output are kept in <review>.startfail, first line the reason it was taken down, which the next
# check and the pull request gate name, and which stays until a start ends as a start should.
ar_take_down_start() {   # $1 = pending marker, $2 = why, as a sentence
  local final="${1%.pending}"
  # Only while the hand over is still this process's: one taken back from it meanwhile belongs to
  # whoever took it, and so do the marker and the start's files. The dead start's files are gathered
  # and cleared before its marker goes, so a check that finds no marker never has a new start's files
  # cleared under it.
  ar_handover_held "$1" || return 1
  {
    printf '%s\n' "$2"
    if [ -s "$final.startsaid.part" ]; then printf '\nWhat it said:\n'; cat "$final.startsaid.part"; fi
    if [ -s "$final.startlog" ]; then printf '\nIts error output:\n'; tail -n 40 "$final.startlog"; fi
  } > "$final.startfail.tmp" 2>/dev/null
  mv -f "$final.startfail.tmp" "$final.startfail" 2>/dev/null
  rm -f "$final.startsaid.part" "$final.startlog" "$final.startfail.tmp" 2>/dev/null
  ar_handover_drop "$1" || return 1
  touch "$AR_STATE_DIR/.updated" 2>/dev/null || true
}
