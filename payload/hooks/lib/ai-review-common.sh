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

# This file's own folder, for ar_host's lib/this-mac.sh. Made absolute here, by parameter expansion
# and builtins only (test-lib-self-locate.sh), because a caller may cd before asking.
AR_COMMON_DIR="${BASH_SOURCE[0]%/*}"; [ "$AR_COMMON_DIR" != "${BASH_SOURCE[0]}" ] || AR_COMMON_DIR=.
AR_COMMON_DIR="$(cd "${AR_COMMON_DIR:-/}" 2>/dev/null && pwd)"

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
