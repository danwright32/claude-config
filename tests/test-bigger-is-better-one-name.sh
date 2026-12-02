#!/bin/bash
# The bigger is better feature has one name (claude-config#4178). Its skill, its guard, the guard's
# tool, records folder and folder variable, the kit file both mods read and the session start
# reminder were all first named with "version" where "is better" now stands. A machine reads those
# names (a skill's name, a tool's, a picker's source, a path), so one place left on the old name is
# a skill nothing finds or a picker the guard never sees. This suite fails when the old name comes
# back, in any spelling a machine reads and in any case:
#   - joined by a hyphen, by an underscore, or by nothing, in any tracked file's lines;
#   - in any tracked file's or folder's path.
# The two words with a space between them are not looked for: they stay as the name of the larger
# of the two versions in one offer. A line that must keep an old spelling is listed in ALLOWED with
# the reason, and an entry no line uses any more fails, so the list cannot outlive its lines.
# The old name is written nowhere in this file: the pattern holds a bracket between its halves, and
# the planted examples are put together from the two halves.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v git >/dev/null 2>&1; then
  echo "FAIL: git is not on PATH, so the tree could not be read for the old name"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

OLD='bigger[-_]?version'
NEW='bigger[-_]?is[-_]?better'

# One line to an allowance: a pattern for the path, a part of the line, and why the line may stay.
# Tabs between the three. No line needs one today. The part of the line is written without the old
# name, so an entry does not make this file a hit of its own scan.
ALLOWED=''

# scan <root> <pattern>: one pass over every tracked file's lines and one over the tracked paths.
# Prints a line hit as "path:line:text" and a path hit as "PATH path". Returns 2, having printed
# why, when git could not answer, so a tree that was never read is not a clean one.
scan(){
  local root="$1" pattern="$2" out rc paths
  out="$(git -C "$root" grep --no-color -n -i -E -e "$pattern" 2>&1)"; rc=$?
  # git grep ends 0 with lines, 1 with none, and anything else when it could not search.
  if [ "$rc" -gt 1 ]; then printf 'CANNOT: git grep ended %s: %s\n' "$rc" "$out"; return 2; fi
  [ -z "$out" ] || printf '%s\n' "$out"
  paths="$(git -C "$root" ls-files 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then printf 'CANNOT: git ls-files ended %s: %s\n' "$rc" "$paths"; return 2; fi
  if [ -z "$paths" ]; then printf 'CANNOT: git lists no tracked file under %s\n' "$root"; return 2; fi
  printf '%s\n' "$paths" | grep -i -E -e "$pattern" | sed 's/^/PATH /'
  return 0
}

# judge <hits> <allowances>: BAD is every hit no allowance covers, one to a line, and USED the
# number of each allowance that covered a line. A path hit is covered by none.
judge(){
  local line path rest text n glob frag why covered
  BAD=""; USED=" "
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    covered=0
    case "$line" in
      "PATH "*) ;;
      *)
        path="${line%%:*}"; rest="${line#*:}"; text="${rest#*:}"; n=0
        while IFS=$'\t' read -r glob frag why; do
          [ -n "$glob" ] || continue
          n=$((n + 1))
          # shellcheck disable=SC2254
          case "$path" in
            $glob) if [[ "$text" == *"$frag"* ]]; then covered=1; USED="$USED$n "; fi ;;
          esac
        done <<<"$2"
        ;;
    esac
    [ "$covered" -eq 1 ] || BAD="$BAD$line"$'\n'
  done <<<"$1"
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-one-name.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------- 1. the scan sees each spelling
A='bigger'; B='version'; UA='BIGGER'; UB='VERSION'
P="$TMP/planted"; mkdir -p "$P/mods/$A-$B" "$P/kit"
git -C "$P" init -q >/dev/null 2>&1
printf 'follow the `%s-%s` skill\n' "$A" "$B" > "$P/hyphen.md"
printf "import { rows } from './%s%s.ts'\n" "$A" "$B" > "$P/joined.ts"
printf 'CLAUDE_%s_%s_DIR=/x\n' "$UA" "$UB" > "$P/upper.sh"
printf '%s_%s = 1\n' "$A" "$B" > "$P/under.py"
printf 'export type Bigger%sHeadless = boolean\n' "Version" > "$P/camel.d.ts"
printf 'clean\n' > "$P/mods/$A-$B/inside.txt"
printf 'Look for a %s %s of the job.\nthe bigger-is-better skill, biggerisbetter.ts, CLAUDE_BIGGER_IS_BETTER_DIR\n' "$A" "$B" > "$P/kept.md"
printf ' * (rows in hooks/%s%s.ts). Held here.\nexport const SOURCE = "%s-%s"\n' "$A" "$B" "$A" "$B" > "$P/kit/shown.ts"
git -C "$P" add . >/dev/null 2>&1
planted="$(scan "$P" "$OLD")"; planted_rc=$?
check "(control) the scan reads a planted tree" "$([ "$planted_rc" -eq 0 ] && echo ok || echo "exit=$planted_rc out=$planted")"
for want in "hyphen.md:1:" "joined.ts:1:" "upper.sh:1:" "under.py:1:" "camel.d.ts:1:" "PATH mods/$A-$B/inside.txt"; do
  case "$want" in PATH*) shown="a path holding the old name" ;; *) shown="${want%%:*}" ;; esac
  if printf '%s\n' "$planted" | grep -q -F -e "$want"; then check "(control) the scan finds the old name in $shown" ok
  else check "(control) the scan finds the old name in $shown" "not among the hits: $planted"; fi
done
if printf '%s\n' "$planted" | grep -q -e '^kept\.md:'; then
  check "(control) the two words apart, and the new name, are no hit" "kept.md is among the hits: $planted"
else check "(control) the two words apart, and the new name, are no hit" ok; fi

judge "$planted" "kit/*.ts	(rows in hooks/	an allowed line"
case "$BAD" in
  *"kit/shown.ts:1:"*) check "(control) a line an allowance covers is let through" "kit/shown.ts:1 is still refused: $BAD" ;;
  *) check "(control) a line an allowance covers is let through" ok ;;
esac
case "$BAD" in
  *"kit/shown.ts:2:"*"PATH mods/"*) check "(control) another line of an allowed file, and a path, are still refused" ok ;;
  *) check "(control) another line of an allowed file, and a path, are still refused" "refused: $BAD" ;;
esac
judge "$planted" "nowhere/*.ts	(rows in hooks/	an allowance for a file that is gone"
check "(control) an allowance no line uses is seen as unused" "$([ "$USED" = " " ] && echo ok || echo "used=$USED")"

mkdir -p "$TMP/no-repo"
norepo="$(GIT_CEILING_DIRECTORIES="$TMP" scan "$TMP/no-repo" "$OLD")"; norepo_rc=$?
check "(control) a folder git cannot read is refused, never passed as clean" "$([ "$norepo_rc" -eq 2 ] && echo ok || echo "exit=$norepo_rc out=$norepo")"

# ---------------------------------------------------------------- 2. this repository
reach="$(scan "$ROOT" "$NEW")"; reach_rc=$?
if [ "$reach_rc" -eq 0 ] && printf '%s\n' "$reach" | grep -q -e '^PATH payload/skills/bigger-is-better/SKILL\.md$'; then
  check "the scan reaches this repository: it finds the skill under the new name" ok
else
  check "the scan reaches this repository: it finds the skill under the new name" "exit=$reach_rc and no path payload/skills/bigger-is-better/SKILL.md among $(printf '%s\n' "$reach" | grep -c .) hits"
fi

hits="$(scan "$ROOT" "$OLD")"; hits_rc=$?
if [ "$hits_rc" -ne 0 ]; then
  check "the tree was read for the old name" "exit=$hits_rc out=$hits"
else
  check "the tree was read for the old name" ok
  judge "$hits" "$ALLOWED"
  bad_lines="$(printf '%s' "$BAD" | grep -v -e '^PATH ' | grep -c .)"
  bad_paths="$(printf '%s' "$BAD" | grep -c -e '^PATH ')"
  # The whole list is printed, one hit to a line, so one run names every place still to rename.
  if [ "$bad_lines" -eq 0 ]; then check "no tracked line holds the old name outside the allowed lines" ok
  else check "no tracked line holds the old name outside the allowed lines" "$bad_lines lines:"; printf '%s' "$BAD" | grep -v -e '^PATH ' | cut -c 1-220; fi
  if [ "$bad_paths" -eq 0 ]; then check "no tracked path holds the old name" ok
  else check "no tracked path holds the old name" "$bad_paths paths:"; printf '%s' "$BAD" | grep -e '^PATH '; fi
  unused=""; n=0
  while IFS=$'\t' read -r glob frag why; do
    [ -n "$glob" ] || continue
    n=$((n + 1))
    case "$USED" in *" $n "*) ;; *) unused="$unused [$glob]" ;; esac
  done <<<"$ALLOWED"
  check "every allowed line is still there to allow" "$([ -z "$unused" ] && echo ok || echo "no line uses:$unused. Take the entry out of ALLOWED.")"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
