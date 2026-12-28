#!/usr/bin/env bash
# Every end of turn (Stop) hook names a state file it keeps under TMPDIR for the session it runs in,
# never for the project alone (claude-config#4690). Two sessions in one project end turns within
# seconds of each other, so a file named from the project's hash alone is shared by both: the later
# write overwrites the earlier session's, or one session's stamp silences the other's check.
#
# The Stop hooks are read from the settings file lib/settings-file.sh names, so a hook registered
# there is scanned on the day it lands. Each hook script is scanned with every library it sources by a literal lib/ path. A
# program it runs as a child process is not scanned.
#
# What counts, per file, by following its shell assignments to a fixed point:
#   from TMPDIR       the value names TMPDIR, or a variable that does
#   project hash      the value runs shasum (or the spool's sha12), or names a variable that does
#   per session       the value names a session or a transcript, or a variable that does
#   unique per run    the value is made by mktemp
# A file path that is from TMPDIR and from the project hash, and neither per session nor unique per
# run, fails. The scanner is first run on fixtures with a known answer, so a scanner that sees
# nothing cannot pass.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PAYLOAD="$(cd "$DIR/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-stop-state-names.XXXXXX")" || exit 2
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
check() { # check <description> <ok|why-not>
  if [ "$2" = "ok" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

IFS= read -r -d '' SCAN_PY <<'PY' || true
import json, os, re, sys

ASSIGN = re.compile(r"^\s*(?:local\s+|export\s+|readonly\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
REF = re.compile(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)")
DOT = r"(?:^|[;&|(]|\bif|\bthen|\bdo|\belse|!)\s*\.\s+"
SOURCED_LITERAL = re.compile(DOT + r"\"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/lib/([A-Za-z0-9_.-]+\.sh)\"")
SOURCED_VAR = re.compile(DOT + r"\"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?\"")
LIB_ASSIGN = re.compile(r"^\s*(?:local\s+)?([A-Za-z_][A-Za-z0-9_]*)=\"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/lib/([A-Za-z0-9_.-]+\.sh)\"")


def own_labels(text):
    labels = set()
    if "TMPDIR" in text:
        labels.add("tmp")
    if "shasum" in text or "sha12" in text:
        labels.add("hash")
    low = text.lower()
    if "session" in low or "transcript" in low:
        labels.add("session")
    if "mktemp" in text:
        labels.add("unique")
    return labels


def scan_file(path):
    """The lines of one shell file naming a TMPDIR path from the project hash alone."""
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().split("\n")
    assigns = []
    for n, line in enumerate(lines, 1):
        if line.lstrip().startswith("#"):
            continue
        m = ASSIGN.match(line)
        if m:
            assigns.append((n, m.group(1), m.group(2)))
    labels = {}
    changed = True
    while changed:
        changed = False
        for _, name, rhs in assigns:
            got = own_labels(rhs)
            for ref in REF.findall(rhs):
                got |= labels.get(ref, set())
            if not got <= labels.get(name, set()):
                labels[name] = labels.get(name, set()) | got
                changed = True
    bad = []
    for n, line in enumerate(lines, 1):
        if line.lstrip().startswith("#"):
            continue
        m = ASSIGN.match(line)
        text = m.group(2) if m else line
        if not m and "TMPDIR" not in text:
            continue
        got = own_labels(text)
        for ref in REF.findall(text):
            got |= labels.get(ref, set())
        if {"tmp", "hash"} <= got and not got & {"session", "unique"}:
            bad.append("%s:%d: %s" % (path, n, line.strip()))
    return bad


def stop_hooks(settings, payload):
    """The script files of every Stop hook registered in settings, and any command naming none."""
    with open(settings, encoding="utf-8") as fh:
        conf = json.load(fh)
    scripts, unresolved = [], []
    for entry in conf.get("hooks", {}).get("Stop", []) or []:
        for hook in entry.get("hooks", []) or []:
            cmd = hook.get("command") or ""
            found = None
            # The repository's copy names __CLAUDE_HOME__/hooks/<script>, an installed one a full path.
            for word in cmd.split():
                if "/hooks/" in word:
                    candidate = os.path.join(payload, "hooks", word.rsplit("/hooks/", 1)[1])
                    if os.path.isfile(candidate):
                        found = candidate
                    break
            if found:
                scripts.append(found)
            else:
                unresolved.append(cmd)
    return scripts, unresolved


def with_sources(script):
    files = [script]
    lib = os.path.join(os.path.dirname(script), "lib")
    with open(script, encoding="utf-8", errors="replace") as fh:
        text = fh.read().split("\n")
    lib_vars = {}
    for line in text:
        m = LIB_ASSIGN.match(line)
        if m:
            lib_vars[m.group(1)] = m.group(2)
    names = []
    for line in text:
        if line.lstrip().startswith("#"):
            continue
        names += SOURCED_LITERAL.findall(line)
        names += [lib_vars[v] for v in SOURCED_VAR.findall(line) if v in lib_vars]
    for name in names:
        candidate = os.path.join(lib, name)
        if os.path.isfile(candidate) and candidate not in files:
            files.append(candidate)
    return files


mode = sys.argv[1]
if mode == "file":
    for b in scan_file(sys.argv[2]):
        print(b)
elif mode == "hooks":
    scripts, unresolved = stop_hooks(sys.argv[2], sys.argv[3])
    print(json.dumps({"scripts": scripts, "unresolved": unresolved,
                      "files": sorted({f for s in scripts for f in with_sources(s)})}))
PY

scan_file() { python3 -c "$SCAN_PY" file "$1"; }

# --- the scanner, on fixtures whose answer is known ---
FX="$WORK/fixtures"; mkdir -p "$FX"
cat > "$FX/project-only.sh" <<'SH'
proj="${CLAUDE_PROJECT_DIR:-$PWD}"
hash="$(printf '%s' "$proj" | shasum | cut -c1-12)"
dir="${TMPDIR:-/tmp}"
findings_path="${dir}/claude-issue-findings-${hash}.txt"
SH
cat > "$FX/project-only-inline.sh" <<'SH'
hash=$(printf '%s' "$PWD" | shasum | cut -c1-12)
printf '%s' 1 > "${TMPDIR:-/tmp}/claude-x-${hash}.stamp"
SH
cat > "$FX/per-session.sh" <<'SH'
proj="${CLAUDE_PROJECT_DIR:-$PWD}"
hash="$(printf '%s' "$proj" | shasum | cut -c1-12)"
session_name="$(basename "$transcript" .jsonl)"
base="${TMPDIR:-/tmp}/claude-issue-findings-${hash}.${session_name}"
findings_path="$base.txt"
SH
cat > "$FX/unique.sh" <<'SH'
hash="$(printf '%s' "$PWD" | shasum | cut -c1-12)"
err="$(mktemp "${TMPDIR:-/tmp}/claude-x-${hash}.XXXXXX")"
SH
fx_bad="$(scan_file "$FX/project-only.sh")"
case "$fx_bad" in
  *"project-only.sh:4:"*) check "the scanner finds a TMPDIR path built from the project hash through variables" ok ;;
  *) check "the scanner finds a TMPDIR path built from the project hash through variables" "it reported [$fx_bad]" ;;
esac
fx_bad="$(scan_file "$FX/project-only-inline.sh")"
case "$fx_bad" in
  *"project-only-inline.sh:2:"*) check "the scanner finds a TMPDIR path written with the project hash in a redirect" ok ;;
  *) check "the scanner finds a TMPDIR path written with the project hash in a redirect" "it reported [$fx_bad]" ;;
esac
fx_bad="$(scan_file "$FX/per-session.sh")"
[ -z "$fx_bad" ] \
  && check "the scanner passes a TMPDIR path that also names the session" ok \
  || check "the scanner passes a TMPDIR path that also names the session" "it reported [$fx_bad]"
fx_bad="$(scan_file "$FX/unique.sh")"
[ -z "$fx_bad" ] \
  && check "the scanner passes a TMPDIR path made unique by mktemp" ok \
  || check "the scanner passes a TMPDIR path made unique by mktemp" "it reported [$fx_bad]"

# --- the Stop hooks registered in this payload ---
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$PAYLOAD")" || SETTINGS=""
hooks_json="$(python3 -c "$SCAN_PY" hooks "$SETTINGS" "$PAYLOAD" 2>&1)" || hooks_json=""
n_scripts="$(printf '%s' "$hooks_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["scripts"]))' 2>/dev/null)" || n_scripts=""
unresolved="$(printf '%s' "$hooks_json" | python3 -c 'import json,sys; print("; ".join(json.load(sys.stdin)["unresolved"]))' 2>/dev/null)" || unresolved="(could not read the hook list)"
case "$n_scripts" in
  ''|0) check "the Stop hooks are read from the settings file" "found none in [${SETTINGS:-no settings file}]: $hooks_json" ;;
  *) check "the Stop hooks are read from the settings file" ok ;;
esac
[ -z "$unresolved" ] \
  && check "every Stop hook command names a script in the payload" ok \
  || check "every Stop hook command names a script in the payload" "no script found for: $unresolved"
echo "scanned $n_scripts Stop hook script(s), with the libraries they source:"
scanned=0
hook_files="$(printf '%s' "$hooks_json" | python3 -c 'import json,sys; print("\n".join(json.load(sys.stdin)["files"]))' 2>/dev/null)" || hook_files=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  scanned=$((scanned + 1))
  echo "  ${f#"$PAYLOAD"/}"
  bad="$(scan_file "$f")"
  [ -z "$bad" ] \
    && check "${f#"$PAYLOAD"/} names no TMPDIR state file from the project hash alone" ok \
    || check "${f#"$PAYLOAD"/} names no TMPDIR state file from the project hash alone" "$bad"
done <<HOOK_FILES
$hook_files
HOOK_FILES
[ "$scanned" -gt 0 ] \
  && check "at least one Stop hook file was scanned" ok \
  || check "at least one Stop hook file was scanned" "none was"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
