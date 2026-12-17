#!/usr/bin/env bash
# Tests for check-trusted-paths.sh (claude-config#2491).
#
# The autoMode.environment list in each Mac's settings.json tells the auto mode classifier which
# checkouts to trust, by absolute path, and nothing checked those paths still existed. On the work
# MacBook one pointed at a folder gone for two weeks after a project move, so the classifier was told
# to trust a checkout that no longer existed while the real one went unrecognised.
#
# Every path below is invented, under a throwaway directory, and HOME is pointed there too, so a
# tilde entry is expanded against the fixture and never against a real home directory.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$DIR/check-trusted-paths.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.trusted.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-check-trusted-paths: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

FAKEHOME="$TMPROOT/home"
mkdir -p "$FAKEHOME/Apps/Present" "$FAKEHOME/Apps/TildeHere" "$FAKEHOME/My Apps/Spaced" \
  "$FAKEHOME/Apps/Brass Lantern" "$FAKEHOME/Apps/Tin  Whistle"

run() { # run <settings file>   -> stdout and stderr together, exit code kept
  HOME="$FAKEHOME" TRUSTED_PATHS_SETTINGS_FILE="$1" bash "$CHECK" 2>&1
}

# The shape a real settings.json carries: other keys around autoMode, one entry per line, entries
# that are free text with paths inside them in several spellings.
mksettings() { # mksettings <name> <environment entries as JSON lines, comma separated>
  local f="$TMPROOT/$1"
  {
    printf '{\n  "permissions": {\n    "allow": ["Bash(ls:*)"]\n  },\n'
    # Both lists keep the built in lines, so a case here stays on the one question it asks: a
    # list without them is a finding of its own (claude-config#5337), with cases of its own below.
    printf '  "autoMode": {\n    "soft_deny": ["$defaults"],\n    "environment": [\n      "$defaults",\n'
    printf '%s\n' "$2"
    printf '    ]\n  }\n}\n'
  } > "$f"
  printf '%s' "$f"
}

PRESENT_ENTRIES="      \"### Trust\",
      \"**Trusted repo**: \`$FAKEHOME/Apps/Present\` (the working directory)\",
      \"**Tilde repo**: ~/Apps/TildeHere\",
      \"**Spaced repo**: \`$FAKEHOME/My Apps/Spaced\`\",
      \"**Source control**: https://github.com/example/app.git and example/app only\",
      \"**Sensitive data locations**: \`.env*\` files, read/write by the app\""
ALL_PRESENT="$(mksettings present.json "$PRESENT_ENTRIES")"

SOME_GONE="$(mksettings gone.json "$PRESENT_ENTRIES,
      \"**Second repo**: $FAKEHOME/Apps/Gone, moved last week.\",
      \"**Tilde gone**: ~/Apps/TildeGone.\"")"

# ---------------------------------------------------------------------------
# Every path present: nothing said. Tilde and backticked paths with a space in them included,
# because a tilde left unexpanded or a path cut at its space would both read as missing.
# ---------------------------------------------------------------------------
out="$(run "$ALL_PRESENT")"; code=$?
[ "$code" -eq 0 ] && check "a list whose paths are all present exits 0" ok \
  || check "a list whose paths are all present exits 0" "exit=$code, said: $out"
[ -z "$out" ] && check "and says nothing" ok || check "and says nothing" "it said: $out"

# ---------------------------------------------------------------------------
# A missing path is named, with the line of the entry holding it.
# ---------------------------------------------------------------------------
out="$(run "$SOME_GONE")"; code=$?
[ "$code" -eq 1 ] && check "a list with a missing path exits 1" ok \
  || check "a list with a missing path exits 1" "exit=$code, said: $out"
case "$out" in
  *"\`$FAKEHOME/Apps/Gone\`"*) check "the missing absolute path is named" ok ;;
  *) check "the missing absolute path is named" "it said: $out" ;;
esac
gone_line="$(grep -n -F 'Apps/Gone,' "$SOME_GONE" | cut -d: -f1)"
case "$out" in
  *"line $gone_line"*) check "and the line of its entry is named (line $gone_line)" ok ;;
  *) check "and the line of its entry is named (line $gone_line)" "it said: $out" ;;
esac
case "$out" in
  *"Second repo"*) check "and the entry itself is named" ok ;;
  *) check "and the entry itself is named" "it said: $out" ;;
esac
# A missing tilde path is named as written, so the reader can find it in the file.
case "$out" in
  *"\`~/Apps/TildeGone\`"*) check "a missing tilde path is named as written" ok ;;
  *) check "a missing tilde path is named as written" "it said: $out" ;;
esac
# Trailing punctuation in free text is not part of the path. Paths are named in backticks, so the
# entry's own text (which keeps its punctuation) cannot satisfy or spoil this.
case "$out" in
  *"Gone,\`"*|*"TildeGone.\`"*) check "trailing punctuation is not read as part of a path" "it said: $out" ;;
  *) check "trailing punctuation is not read as part of a path" ok ;;
esac
# Present paths, a URL and words with a slash in them are never named.
for absent in "Apps/Present" "TildeHere" "Spaced" "github.com" "example/app" "read/write" ".env"; do
  case "$out" in
    *"$absent"*) check "a present or non path text ($absent) is not reported" "it said: $out" ;;
    *) check "a present or non path text ($absent) is not reported" ok ;;
  esac
done
lines="$(printf '%s\n' "$out" | grep -c 'is not on this Mac')"
[ "$lines" -eq 2 ] && check "one line per missing path" ok \
  || check "one line per missing path" "counted $lines in: $out"

# ---------------------------------------------------------------------------
# A bare path whose folder name holds a space (claude-config#2549). The Trusted repos entry lists
# checkouts bare, as <path> (<remote url>), <path> (<remote url>), so a folder like "Brass Lantern"
# was cut at its space, read as Apps/Brass, and reported missing on every prompt although it is
# there. It is read whole when the longer reading exists; a reading made by gluing a gone path to
# the words after it never makes that path present.
# ---------------------------------------------------------------------------
BARE_SPACED="$(mksettings bare-spaced.json "      \"**Trusted repos**: $FAKEHOME/Apps/Brass Lantern (https://github.com/example/brass.git), $FAKEHOME/Apps/Present (https://github.com/example/present.git), ~/Apps/Brass Lantern (https://github.com/example/brass.git)\",
      \"**Also**: $FAKEHOME/Apps/Brass Lantern, the main one, and $FAKEHOME/Apps/Tin  Whistle.\"")"
out="$(run "$BARE_SPACED")"; code=$?
[ "$code" -eq 0 ] && check "a bare path with a space in its folder name, present, exits 0" ok \
  || check "a bare path with a space in its folder name, present, exits 0" "exit=$code, said: $out"
[ -z "$out" ] && check "and is not reported cut at its space" ok \
  || check "and is not reported cut at its space" "it said: $out"

BARE_SPACED_GONE="$(mksettings bare-spaced-gone.json "      \"**Trusted repos**: $FAKEHOME/Apps/Copper Kettle (https://github.com/example/copper.git), $FAKEHOME/Apps/Brass Lantern (https://github.com/example/brass.git)\",
      \"**Moved**: $FAKEHOME/Apps/Pewter moved to $FAKEHOME/Apps/Present last week\",
      \"**Next door**: $FAKEHOME/Apps/Iron $FAKEHOME/Apps/Present\"")"
out="$(run "$BARE_SPACED_GONE")"; code=$?
[ "$code" -eq 1 ] && check "a bare spaced path that is gone exits 1" ok \
  || check "a bare spaced path that is gone exits 1" "exit=$code, said: $out"
case "$out" in
  *"\`$FAKEHOME/Apps/Copper\`"*) check "and is still reported when no reading of it exists" ok ;;
  *) check "and is still reported when no reading of it exists" "it said: $out" ;;
esac
case "$out" in
  *"\`$FAKEHOME/Apps/Pewter\`"*) check "a gone path followed by words is still reported" ok ;;
  *) check "a gone path followed by words is still reported" "it said: $out" ;;
esac
case "$out" in
  *"\`$FAKEHOME/Apps/Iron\`"*) check "a gone path followed by a present one is still reported" ok ;;
  *) check "a gone path followed by a present one is still reported" "it said: $out" ;;
esac
case "$out" in
  *"Apps/Brass"*) check "the present spaced path beside them is not reported" "it said: $out" ;;
  *) check "the present spaced path beside them is not reported" ok ;;
esac
lines="$(printf '%s\n' "$out" | grep -c 'is not on this Mac')"
[ "$lines" -eq 3 ] && check "one line for each of the three gone paths" ok \
  || check "one line for each of the three gone paths" "counted $lines in: $out"

# Two spaced paths sharing their first word in one entry stay two paths: the present one must not
# answer for the gone one.
SHARED_WORD="$(mksettings shared-word.json "      \"**Trusted repos**: $FAKEHOME/Apps/Brass Lantern (https://github.com/example/brass.git), $FAKEHOME/Apps/Brass Bell (https://github.com/example/bell.git)\"")"
out="$(run "$SHARED_WORD")"; code=$?
[ "$code" -eq 1 ] && check "a gone spaced path beside a present one sharing its first word exits 1" ok \
  || check "a gone spaced path beside a present one sharing its first word exits 1" "exit=$code, said: $out"
case "$out" in
  *"\`$FAKEHOME/Apps/Brass\`"*) check "and is reported" ok ;;
  *) check "and is reported" "it said: $out" ;;
esac

# A wildcard word after a gone path must not make it present: a longer reading holding it would be
# cut back to the folder before the wildcard, which exists.
GLOBWORD="$(mksettings globword.json "      \"**Old**: $FAKEHOME/Apps/Pewter moved, see *.log for why\"")"
out="$(run "$GLOBWORD")"; code=$?
case "$out" in
  *"\`$FAKEHOME/Apps/Pewter\`"*) check "a gone path followed by a wildcard word is still reported" ok ;;
  *) check "a gone path followed by a wildcard word is still reported" "exit=$code, it said: $out" ;;
esac

# The same gone path written twice in one entry, with different words after each, is one line.
TWICE="$(mksettings twice.json "      \"**Old**: $FAKEHOME/Apps/Gone is old; $FAKEHOME/Apps/Gone moved away\"")"
out="$(run "$TWICE")"; code=$?
lines="$(printf '%s\n' "$out" | grep -c 'is not on this Mac')"
[ "$code" -eq 1 ] && [ "$lines" -eq 1 ] && check "a gone path written twice in one entry is reported once" ok \
  || check "a gone path written twice in one entry is reported once" "exit=$code, counted $lines in: $out"

# ---------------------------------------------------------------------------
# Read only. The settings file is never changed by the check.
# ---------------------------------------------------------------------------
before="$(shasum < "$SOME_GONE")"
run "$SOME_GONE" > /dev/null
after="$(shasum < "$SOME_GONE")"
[ "$before" = "$after" ] && check "the settings file is left unchanged" ok \
  || check "the settings file is left unchanged" "its checksum moved"

# ---------------------------------------------------------------------------
# Nothing to check is nothing said, and never a crash.
# ---------------------------------------------------------------------------
out="$(run "$TMPROOT/no-such-settings.json")"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "a missing settings file is silent and exits 0" ok \
  || check "a missing settings file is silent and exits 0" "exit=$code, said: $out"

NOAUTO="$TMPROOT/noauto.json"
printf '{\n  "permissions": {"allow": ["Bash(ls:*)"]}\n}\n' > "$NOAUTO"
out="$(run "$NOAUTO")"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "settings with no autoMode block are silent" ok \
  || check "settings with no autoMode block are silent" "exit=$code, said: $out"

ODD="$TMPROOT/odd.json"
printf '{"autoMode": {"environment": "not a list"}}\n' > "$ODD"
out="$(run "$ODD")"; code=$?
[ "$code" -eq 0 ] && check "an environment that is not a list does not crash" ok \
  || check "an environment that is not a list does not crash" "exit=$code, said: $out"
ODD2="$TMPROOT/odd2.json"
printf '{"autoMode": {"environment": ["$defaults", 3, null, {"a": "/nowhere/at/all"}]}}\n' > "$ODD2"
out="$(run "$ODD2")"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "non text entries are skipped without a crash" ok \
  || check "non text entries are skipped without a crash" "exit=$code, said: $out"

NOPATHS="$(mksettings nopaths.json "      \"**Organization**: None configured\",
      \"**Source control**: https://github.com/example/app.git only\",
      \"50 / 50 split, and/or either\"")"
out="$(run "$NOPATHS")"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "entries holding no path are silent" ok \
  || check "entries holding no path are silent" "exit=$code, said: $out"

# JSON can spell a lone surrogate (\udcff), which Python decodes into a string no encoder will write.
# A missing path holding one must still be reported, not end in a traceback on the way out.
SURR="$(mksettings surrogate.json "      \"Checkout at \`/nowhere/caf\\udcff/app\`\"")"
out="$(run "$SURR")"; code=$?
[ "$code" -eq 1 ] && check "a missing path holding a lone surrogate exits 1" ok \
  || check "a missing path holding a lone surrogate exits 1" "exit=$code, said: $out"
case "$out" in
  *Traceback*) check "and is reported without a traceback" "it said: $out" ;;
  *"/nowhere/caf"*) check "and is reported without a traceback" ok ;;
  *) check "and is reported without a traceback" "it did not name the path: $out" ;;
esac

BROKEN="$TMPROOT/broken.json"
printf '{\n  "autoMode": {\n    "environment": [\n      "/x",\n  }\n' > "$BROKEN"
out="$(run "$BROKEN")"; code=$?
[ "$code" -eq 2 ] && check "an unparsable settings file exits 2" ok \
  || check "an unparsable settings file exits 2" "exit=$code, said: $out"
case "$out" in
  *Traceback*) check "and says so without a traceback" "it said: $out" ;;
  *"$BROKEN"*) check "and says so without a traceback" ok ;;
  *) check "and says so without a traceback" "it did not name the file: $out" ;;
esac
n="$(printf '%s\n' "$out" | grep -c .)"
[ "$n" -eq 1 ] && check "in one line" ok || check "in one line" "$n lines: $out"

# ---------------------------------------------------------------------------
# A check that cannot run says so rather than passing for silence (L98).
# ---------------------------------------------------------------------------
BASH_BIN="$(command -v bash)"
out="$(HOME="$FAKEHOME" TRUSTED_PATHS_SETTINGS_FILE="$SOME_GONE" PATH="$TMPROOT/empty-path" "$BASH_BIN" "$CHECK" 2>&1)"; code=$?
[ "$code" -eq 3 ] && check "with no python3 it exits 3" ok \
  || check "with no python3 it exits 3" "exit=$code, said: $out"
case "$out" in
  *python3*) check "and names what it could not find" ok ;;
  *) check "and names what it could not find" "it said: $out" ;;
esac

# ---------------------------------------------------------------------------
# The three questions about the lines themselves (claude-config#5337): are the built in lines kept,
# does every project on this Mac's list have a line, and does each line match what GitHub said at
# the last daily read. The Mac is automode-environment-fixtures/fixture.sh's, its lines written by
# the command that owns them and its reading made by that command's own read, so the check is held
# to the records the real thing writes.
# ---------------------------------------------------------------------------
. "$DIR/automode-environment-fixtures/fixture.sh"
has() { case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in: ${3:0:1500}" ;; esac; }
lacks() { case "$3" in *"$2"*) check "$1" "unexpected [$2] in: ${3:0:1500}" ;; *) check "$1" ok ;; esac; }
asked() { ae_run bash "$CHECK" 2>&1; }
healthy_mac() { # healthy_mac <name> [what to change in GitHub's answers first]: a Mac whose lines the command wrote from them
  ae_fixture "$TMPROOT/$1"
  [ -z "${2:-}" ] || ae_github "$2"
  local shown id
  shown="$(ae_run python3 "$AE_GEN" 2>&1)"
  id="$(printf '%s\n' "$shown" | sed -n 's/.*--yes \([0-9a-f]\{12\}\).*/\1/p' | head -1)"
  ae_run python3 "$AE_GEN" --yes "$id" > /dev/null 2>&1 \
    || { check "the fixture Mac's lines could be written ($1)" "the save failed: ${shown:0:600}"; return 1; }
}
edit_settings() { # edit_settings <python statements with d, the parsed settings, in scope>
  python3 - "$AE_SETTINGS" "$1" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
exec(sys.argv[2])
json.dump(d, open(sys.argv[1], "w"), indent=2)
EOF
}

healthy_mac healthy
out="$(asked)"; code=$?
[ "$code" -eq 0 ] && check "a Mac whose lines match its projects and GitHub exits 0" ok \
  || check "a Mac whose lines match its projects and GitHub exits 0" "exit=$code, said: $out"
[ -z "$out" ] && check "and a healthy day prints nothing" ok || check "and a healthy day prints nothing" "it said: $out"
before="$(shasum < "$AE_SETTINGS")"

# 1. The built in lines.
edit_settings 'd["autoMode"]["environment"].remove("$defaults")'
out="$(asked)"; code=$?
[ "$code" -eq 1 ] && check "an environment list without the built in lines exits 1" ok \
  || check "an environment list without the built in lines exits 1" "exit=$code, said: $out"
has "naming the list" "autoMode.environment" "$out"
has "and what it lacks" '"$defaults"' "$out"
edit_settings 'd["autoMode"]["environment"].insert(0, "$defaults"); d["autoMode"]["soft_deny"] = ["no rm"]'
out="$(asked)"
has "any other auto mode list without them is named too" "autoMode.soft_deny" "$out"
lacks "and a list that has them is not" "autoMode.environment" "$out"

# 2. Every project has a line.
healthy_mac project
ae_checkout "Apps/Gamma" "https://github.com/example-org/gamma.git"
printf -- '- `~/Apps/Gamma`: a project added after the lines were written\n' >> "$AE_PROJECTS"
out="$(asked)"; code=$?
[ "$code" -eq 1 ] && check "a project on this Mac's list with no line exits 1" ok \
  || check "a project on this Mac's list with no line exits 1" "exit=$code, said: $out"
has "naming the project" '`~/Apps/Gamma`' "$out"
has "and the command that shows the corrected lines" "automode_environment.py" "$out"
lacks "a project that has its line is not named" "Apps/Alpha" "$out"
lacks "nor a folder the last read found to be no GitHub checkout" "NoOrigin" "$out"
python3 - "$AE_INPUTS" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
d["leave_out"] = ["~/Apps/Gamma"]
json.dump(d, open(sys.argv[1], "w"))
EOF
out="$(asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "a project this Mac's file leaves out is not asked about" ok \
  || check "a project this Mac's file leaves out is not asked about" "exit=$code, said: $out"

# 3. Each line against GitHub's last answers.
healthy_mac github
ae_github 'repos["example-org/alpha"]["visibility"] = "PUBLIC"; repos["example-org/two-words"]["rulesets"] = {"totalCount": 0, "nodes": []}; repos["example-org/extra"]["isArchived"] = True; repos["other-org/beta"]["defaultBranchRef"]["name"] = "trunk"'
ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(asked)"; code=$?
[ "$code" -eq 1 ] && check "lines GitHub no longer agrees with exit 1" ok \
  || check "lines GitHub no longer agrees with exit 1" "exit=$code, said: $out"
has "a changed visibility is named, with both sides" "example-org/alpha (visibility: the line says private, GitHub said PUBLIC" "$out"
has "a changed protection is named" "example-org/two-words (what main requires)" "$out"
has "a changed archive state is named" "example-org/extra (archive state" "$out"
has "a changed default branch is named" "other-org/beta (default branch" "$out"
lacks "a line GitHub still agrees with is not" "example-org/old" "$out"
has "and it says when GitHub said so" "2026-12-17" "$out"
n="$(printf '%s\n' "$out" | grep -c .)"
[ "$n" -eq 1 ] && check "in one line" ok || check "in one line" "$n lines: $out"

# What a line was edited to stop saying, and a line nobody checks.
healthy_mac edited
edit_settings '
env = d["autoMode"]["environment"]
for i, line in enumerate(env):
    if line.startswith("**Trusted repo: other-org/beta**"):
        cut = line.index("This repository is public")
        env[i] = line[:cut] + line[line.index("Default branch"):]
    if line.startswith("**Trusted repo: example-org/alpha**"):
        apps = line.split("Checkout ")[1].split("/Alpha.")[0]
env.append("**Trusted repo: example-org/stray** (private): Checkout %s. Default branch main, protected by one active ruleset with no bypass: force pushes to main are blocked." % apps)'
out="$(asked)"; code=$?
[ "$code" -eq 1 ] && check "a public line edited to drop its caution, and a line for no project, exit 1" ok \
  || check "a public line edited to drop its caution, and a line for no project, exit 1" "exit=$code, said: $out"
has "the public repository's line is named for the sentence it lost" "other-org/beta (the sentence saying it is public" "$out"
has "a Trusted repo line for a checkout this Mac keeps no line for is named" "example-org/stray" "$out"
has "as a line nothing checks against GitHub" "nothing checks" "$out"
lacks "a line for a checkout it does keep one for is not named as that" "example-org/alpha" "$out"

# A failed read is never a wrong line: the last answers GitHub gave still stand.
healthy_mac unread
: > "$AE_GH_DIR/down"
ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "one failed read of GitHub says nothing" ok \
  || check "one failed read of GitHub says nothing" "exit=$code, said: $out"
out="$(AE_NOW_IS=$((AE_NOW + 2 * 86400 + 80000)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "nor does a second day without one" ok \
  || check "nor does a second day without one" "exit=$code, said: $out"
AE_NOW_IS=$((AE_NOW + 2 * 86400 + 80000)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
AE_NOW_IS=$((AE_NOW + 3 * 86400 + 30)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 3 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 4 ] && check "three days without a successful read exits 4" ok \
  || check "three days without a successful read exits 4" "exit=$code, said: $out"
has "saying it could not read GitHub" "could not read GitHub" "$out"
has "for how long" "3 days" "$out"
has "and why the last try failed" "error connecting to api.github.com" "$out"
lacks "and never that a line is wrong" "wrong" "$out"
lacks "nor that one no longer matches" "no longer match" "$out"

# The three days are counted from when a read fell due and did not work, never from the age of the
# last reading: a Mac nobody used for five days has had no read to fail.
healthy_mac away
out="$(AE_NOW_IS=$((AE_NOW + 5 * 86400)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "a Mac not used for five days says nothing on its first prompt back" ok \
  || check "a Mac not used for five days says nothing on its first prompt back" "exit=$code, said: $out"
: > "$AE_GH_DIR/down"
AE_NOW_IS=$((AE_NOW + 5 * 86400)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 5 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "nor after the one try that failed that day" ok \
  || check "nor after the one try that failed that day" "exit=$code, said: $out"
AE_NOW_IS=$((AE_NOW + 8 * 86400 + 30)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 8 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 4 ] && check "three days of tries that failed since then exit 4" ok \
  || check "three days of tries that failed since then exit 4" "exit=$code, said: $out"
has "counted from the first try that failed" "could not read GitHub for 3 days" "$out"
rm -f "$AE_GH_DIR/down"
AE_NOW_IS=$((AE_NOW + 8 * 86400 + 90)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 8 * 86400 + 120)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "and a read that works ends it" ok \
  || check "and a read that works ends it" "exit=$code, said: $out"

# A read that fell due and was never tried is a different fault, and is said as that.
healthy_mac notstarted
printf '%s\n' "$((AE_NOW + 86400))" > "$AE_STATE/asked-since"
out="$(AE_NOW_IS=$((AE_NOW + 4 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 4 ] && check "a read due for three days that nothing tried exits 4" ok \
  || check "a read due for three days that nothing tried exits 4" "exit=$code, said: $out"
has "saying no read was tried" "none has been tried" "$out"
lacks "and never that a line is wrong" "wrong" "$out"

# A Mac whose read has never worked says so too, counted from when one was first due.
ae_fixture "$TMPROOT/never"
python3 - "$AE_SETTINGS" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
d["autoMode"]["environment"].insert(0, "$defaults")
json.dump(d, open(sys.argv[1], "w"), indent=2)
EOF
# No checkout to keep a line for, so the one thing left to say is that GitHub was never read.
: > "$AE_PROJECTS"
printf '{}\n' > "$AE_INPUTS"
mkdir -p "$AE_STATE"; printf '%s\n' "$AE_NOW" > "$AE_STATE/asked-since"
out="$(AE_NOW_IS=$((AE_NOW + 86400)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "a first read one day overdue says nothing" ok \
  || check "a first read one day overdue says nothing" "exit=$code, said: $out"
out="$(AE_NOW_IS=$((AE_NOW + 3 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 4 ] && check "a first read three days overdue exits 4" ok \
  || check "a first read three days overdue exits 4" "exit=$code, said: $out"
has "saying GitHub has never been read" "has never been read" "$out"

# The check only announces.
healthy_mac readonly
edit_settings 'd["autoMode"]["environment"].remove("$defaults")'
before="$(shasum < "$AE_SETTINGS")"
asked > /dev/null
[ "$before" = "$(shasum < "$AE_SETTINGS")" ] && check "a finding changes no byte of the settings file" ok \
  || check "a finding changes no byte of the settings file" "its checksum moved"

# A settings file the check is pointed at is not this Mac's, so this Mac's project list and
# reading say nothing about it; only the question the file itself answers is asked.
healthy_mac pointed
ae_checkout "Apps/Gamma" "https://github.com/example-org/gamma.git"
printf -- '- `~/Apps/Gamma`: a project with no line\n' >> "$AE_PROJECTS"
POINTED="$TMPROOT/pointed.json"
printf '{"autoMode": {"environment": ["$defaults", "**Organization**: None configured"]}}\n' > "$POINTED"
out="$(TRUSTED_PATHS_SETTINGS_FILE="$POINTED" ae_run bash "$CHECK" 2>&1)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "a settings file named by TRUSTED_PATHS_SETTINGS_FILE is not judged by this Mac's project list" ok \
  || check "a settings file named by TRUSTED_PATHS_SETTINGS_FILE is not judged by this Mac's project list" "exit=$code, said: $out"

# One repository GitHub stops answering for is named once it has gone three days unread, while
# the reads themselves go on working.
healthy_mac onegone
ae_github 'top["gone"] = repos.pop("example-org/extra")'
ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "a repository GitHub did not answer for today is not named yet" ok \
  || check "a repository GitHub did not answer for today is not named yet" "exit=$code, said: $out"
AE_NOW_IS=$((AE_NOW + 2 * 86400)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 2 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "nor after two days of reads without it" ok \
  || check "nor after two days of reads without it" "exit=$code, said: $out"
AE_NOW_IS=$((AE_NOW + 3 * 86400 + 30)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 3 * 86400 + 60)) asked)"; code=$?
[ "$code" -eq 4 ] && check "a repository unread for three days exits 4" ok \
  || check "a repository unread for three days exits 4" "exit=$code, said: $out"
has "naming it and for how long" "could not read example-org/extra from GitHub for 3 days" "$out"
has "and what GitHub said of it" "Could not resolve to a Repository" "$out"
has "and that its line has not been checked" "so its line has not been checked" "$out"
lacks "and never that GitHub as a whole could not be read" "could not read GitHub for" "$out"
ae_github 'repos["example-org/extra"] = top.pop("gone")'
AE_NOW_IS=$((AE_NOW + 3 * 86400 + 90)) ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(AE_NOW_IS=$((AE_NOW + 3 * 86400 + 120)) asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "and a read that answers for it ends the count" ok \
  || check "and a read that answers for it ends the count" "exit=$code, said: $out"

# A reading kept as one account is not what the lines of a Mac that records another are judged by.
healthy_mac otheraccount
python3 - "$AE_INPUTS" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
d["account"] = "pat-example"
json.dump(d, open(sys.argv[1], "w"))
EOF
edit_settings '
env = d["autoMode"]["environment"]
for i, line in enumerate(env):
    if line.startswith("**Trusted repo: example-org/alpha**"):
        env[i] = line.replace("(private)", "(internal)")'
out="$(asked)"; code=$?
[ "$code" -eq 4 ] && check "a reading kept as an account other than the one this Mac's file names exits 4" ok \
  || check "a reading kept as an account other than the one this Mac's file names exits 4" "exit=$code, said: $out"
has "saying which account it was read as" "was read as sam-example" "$out"
has "and which one the lines are written for" "written for pat-example" "$out"
lacks "and no line is judged by it" "no longer match" "$out"

# The sentence saying the account can change a repository's rulesets is checked like the rest of
# its line: an account that is no longer an admin there is a line that no longer matches.
healthy_mac adminrole "repos['example-org/two-words']['viewerPermission'] = 'ADMIN'"
grep -q "is an admin of this repository, so it can edit or delete its rulesets" "$AE_SETTINGS" \
  && check "the saved line says the account can edit or delete the repository's rulesets" ok \
  || check "the saved line says the account can edit or delete the repository's rulesets" "no such sentence in $AE_SETTINGS"
out="$(asked)"; code=$?
[ "$code" -eq 0 ] && [ -z "$out" ] && check "while GitHub still shows the role, the check says nothing" ok \
  || check "while GitHub still shows the role, the check says nothing" "exit=$code, said: $out"
ae_github "repos['example-org/two-words']['viewerPermission'] = 'WRITE'"
ae_run python3 "$AE_GEN" --read > /dev/null 2>&1
out="$(asked)"; code=$?
[ "$code" -eq 1 ] && check "an account that is no longer an admin there exits 1" ok \
  || check "an account that is no longer an admin there exits 1" "exit=$code, said: $out"
has "naming the repository whose line no longer matches" "example-org/two-words (what main requires)" "$out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
