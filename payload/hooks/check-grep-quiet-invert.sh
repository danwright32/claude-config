#!/bin/bash
# PreToolUse gate: block a `git push` that ADDS a quiet inverted grep (L645).
#
# WHY. `grep` in Dan's shells is a FUNCTION that shims to ugrep, and ugrep's quiet
# flag combined with the invert flag reports whether the PATTERN matched rather than
# whether any line was SELECTED. Measured 2026-09-08, wanted / ugrep / real grep:
#
#   pattern matches nothing, lines survive        0 / 0 / 0
#   pattern matches some, others still survive    0 / 1 / 0   <- the ordinary case
#   pattern matches every line, none survive      1 / 1 / 1
#
# So the construct answers "no" whenever the pattern matches anything at all. It is
# silent, deterministic, and always wrong in the same direction, which is why a CI
# wait loop built on one polled a merged pull request for two and a half hours.
#
# `command grep` is the REAL binary and is correct, so it is deliberately NOT
# flagged: it is the remedy as well as the exemption.
#
# Distinct from test-pipefail-shortcircuit.sh, which ratchets the neighbouring
# defect (L183): there the PIPELINE's status is corrupted by SIGPIPE under pipefail
# and it depends on the input's size. This is grep's own answer and is deterministic.
#
# Override: SKIP_GREP_QV_CHECK=1 git push ...
# Fails OPEN on a git error, which allows the push. A hook payload it cannot parse is refused when
# its raw text names a push (claude-config#1922).
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_parse_payload >/dev/null; } || {
  # A library this gate cannot load is not a push with nothing to check (claude-config#1900, L10):
  # with it missing nothing here can tell a push from any other command, so a command naming one
  # is refused, naming the file, and any other passes as it would have.
  payload="$(cat)"
  case "$payload" in *SKIP_GREP_QV_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: check-grep-quiet-invert.sh could not load $HOOK_DIR/lib/push-scope.sh, which reads whether this command pushes and what it carries, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Reinstall the hooks with claude-sync pull. For this one command: SKIP_GREP_QV_CHECK=1 <the same command>" >&2
  exit 2
}
# shellcheck source=lib/two-base-readings.sh
{ . "$HOOK_DIR/lib/two-base-readings.sh" 2>/dev/null && declare -F ps_two_readings_whole >/dev/null; } || {
  # The same answer as for lib/push-scope.sh above, which loaded: the call is read through its reader.
  payload="$(ps_read_payload)"
  case "$payload" in *SKIP_GREP_QV_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: check-grep-quiet-invert.sh could not load $HOOK_DIR/lib/two-base-readings.sh, which judges a push under each reading of its base, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Reinstall the hooks with claude-sync pull. For this one command: SKIP_GREP_QV_CHECK=1 <the same command>" >&2
  exit 2
}

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 90

# THE DETECTOR'S OWN READER, asked before anything is measured (claude-config#486, L490).
#
# The scan below is python3 and nothing here asked whether python3 was installed. Without it the
# scan returned an empty string, the findings test found none, and this gate exited 0: on such a
# machine every push passed unread, with nothing said. A detector that cannot run finds nothing,
# and finding nothing is exactly what a clean run looks like (L42, L98).
#
# Asked above the payload read, because python3 is also one of the two tools ps_parse_payload
# reads with: on a machine with neither jq nor python3 the parse below exits 0 first and this
# question would never be reached (L135, L667). Narrowed by a cheap substring on the raw payload,
# since nothing here can tell a push from an `ls` when the payload is unreadable (L36, L54), and
# the override is read the same way so the refusal is never a dead end (L109).
if ps_reader_missing python3; then
  case "$payload" in
    *SKIP_GREP_QV_CHECK=1*) exit 0 ;;
    *push*)
      echo "PUSH BLOCKED: $(ps_detector_absent_why "python3 is not on PATH" \
        "check-grep-quiet-invert.sh reads the lines this push adds with it, looking for a grep that is both quiet and inverted, so with python3 absent nothing here reads the diff at all." \
        "python3")" >&2
      echo "OVERRIDE, this one command: SKIP_GREP_QV_CHECK=1 <your original git push command>" >&2
      exit 2 ;;
  esac
  exit 0
fi

parsed="$(ps_parse_payload "$payload" segmented)" \
  || ps_unparsed_refuse "$payload" check-grep-quiet-invert.sh SKIP_GREP_QV_CHECK "a push" '*push*'
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

ps_is_git_push "$cmd" || exit 0
ps_has_override "$cmd" SKIP_GREP_QV_CHECK && exit 0

repo="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo" ] || exit 0
cd "$repo" 2>/dev/null || exit 0

# Where the base of this push reads two ways, it is judged under each, in a full run of this hook
# per reading, and refused when either refuses (claude-config#3906). One run may take the seconds
# set here, where a single run is stopped too, and the registered limit holds two.
PS_BASE_RUN=30
ps_base_readings "$payload" 90

# Where the range starts, from the shared contract. This asked ps_merge_base with no base at all,
# which always lands on HEAD~1, so a push of several commits was judged on its last one only
# (claude-config#457). A command that commits first has its own entry point.
base="$(ps_base_ref || true)"
if ps_commit_in_chain "$cmd"; then
  mb="$(ps_pending_base "$base")"
else
  mb="$(ps_merge_base "$base")"
fi
# A line is this push's only when the branch itself adds it (claude-config#3015): what a merge of
# the default branch brought in is set apart by the shared answer every push gate reads, and a line
# the conflict resolution adds is still judged. When it cannot be set apart the whole range is read
# as before, and the refusal says why.
from="$mb"
merge_unsplit=""
if [ -n "$mb" ]; then
  apart="$(ps_merged_apart "$mb")"
  case "$apart" in
    "apart "*) apart="${apart#apart }"; from="${apart%% *}" ;;
    "whole "*) merge_unsplit="${apart#whole }" ;;
  esac
fi
diff=""
[ -n "$from" ] && diff="$(git diff "$from" HEAD 2>/dev/null)"
diff="${diff}
$(git diff HEAD 2>/dev/null)"
[ -n "$diff" ] || exit 0

findings="$(printf '%s' "$diff" | python3 -c '
import io, sys, re

# The literal being banned is never written in this file: it is assembled from the
# flag letters, so this guard and the style gate have nothing to catch in the code
# that implements them (the same trick CLAUDE.md records for the dash rule).
QUIET = {"q", "quiet", "silent"}
INVERT = {"v", "invert-match"}

# grep, then every following token that starts with a dash. Stops at the pattern.
CALL = re.compile(r"(?<![\w./-])(command\s+|/\S*/)?grep((?:\s+--?[A-Za-z][\w-]*)*)")

def flags(blob):
    got = set()
    for tok in blob.split():
        if tok.startswith("--"):
            got.add(tok[2:])
        elif tok.startswith("-"):
            got.update(tok[1:])
    return got

current = "(unknown file)"
out = []
for line in io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace"):
    line = line.rstrip("\n")
    if line.startswith("+++ "):
        f = line[4:]
        current = f[2:] if f.startswith("b/") else f
        continue
    if not line.startswith("+") or line.startswith("+++"):
        continue
    content = line[1:]
    for m in CALL.finditer(content):
        # `command grep` and an absolute path reach the real binary, which is right.
        if m.group(1):
            continue
        got = flags(m.group(2))
        if (got & QUIET) and (got & INVERT):
            out.append(f"{current}: {content.strip()[:160]}")
            break

for o in out[:25]:
    print(o)
if len(out) > 25:
    print(f"... and {len(out) - 25} more")
' 2>/dev/null)"

[ -n "$findings" ] || exit 0

{
  echo "PUSH BLOCKED: this push adds a grep that is both quiet and inverted."
  echo ""
  echo "In Dan's shells grep is a function shimming to ugrep, and that flag pair asks"
  echo "whether the PATTERN matched rather than whether any line SURVIVED the filter."
  echo "So it answers no whenever the pattern matches anything at all, which is the"
  echo "ordinary case. It is silent and always wrong in the same direction (L645)."
  echo ""
  echo "Offending lines:"
  printf '%s\n' "$findings"
  if [ -n "$merge_unsplit" ]; then
    echo ""
    echo "These commits merge the default branch in, and what that merge brought could not be"
    echo "set apart, so a line above may already be on the default branch rather than this"
    echo "branch's own: $merge_unsplit."
  fi
  echo ""
  echo "Fix it one of two ways:"
  echo "  1. filter and count:  n=\$(... | grep -cE 'pat'); [ \"\$n\" -gt 0 ]"
  echo "  2. call the real binary, which behaves correctly:  command grep ..."
  echo ""
  echo "OVERRIDE: if this line is documenting the rule itself, or genuinely wants the"
  echo "shim's semantics, re-run with:"
  echo "    SKIP_GREP_QV_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical"
  echo "language, WHY skipping is legitimate here. Never override silently."
} >&2
exit 2
