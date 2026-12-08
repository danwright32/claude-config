#!/bin/bash
# The bigger is better guard's stored offer formats, held frozen (claude-config#4178). An offer Dan
# answered is stored under the format that wrote it and read back by that format's module
# (payload/mods/bigger-is-better/hooks/offer-format-<n>.ts) for as long as it is kept. A rule edited
# in place there changes how every offer already stored is read, and no test of the new rule can
# see that, so a format that has shipped is held to its text here.
#   - Each format listed below has a module whose text has the digest recorded for it. Any edit to
#     it fails, in words that say a rule change is a new format.
#   - Each module imports nothing, so its text is the whole of what it reads an offer by.
#   - hooks/offer.ts reads each format through the module's own reader with nothing put around it,
#     where a check added for new offers would reach stored ones too.
#   - Every format module on disk is listed, so a new one cannot ship unheld.
#   - The digest, the imports and the reader are each seen to fail in every run, on a copy changed
#     the way the check guards against.
# Adding a format is docs/mods-design.md, "How a later part is added", which lists every change it
# takes. What it takes here is a new line in FROZEN with its digest, and no change to a line
# already there.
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

if ! command -v shasum >/dev/null 2>&1; then
  echo "FAIL: shasum is not on PATH, so no digest of a format module could be taken and no format was held to its text"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

HOOKS="$ROOT/payload/mods/bigger-is-better/hooks"
OFFER="$HOOKS/offer.ts"

# One line a format that has shipped: its number, then the SHA-256 of its module's text.
FROZEN='1 981385f85869eaab3c0ea51ff02c415c72be15abffa29c25a859c9d7fe921955
2 38fe0590dde802fcc287d668e69f3d5cb1f261cfa732848f5770bc0ce5427004
3 aa386bfae63e28b9271527705079187e208c81c2def024898274e4c636df44a7
4 a2bb1baf5df9c6a90e55eff2ebc5262fd7adc015e924f484e565139f91f85fd6'

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-format-frozen.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

module_of(){ printf '%s/offer-format-%s.ts' "$HOOKS" "$1"; }
digest_of(){ shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }

# "ok" where a module's text is the text its format shipped with, or why it is not.
frozen(){   # $1 = format number  $2 = the module's file  $3 = the digest recorded for it
  local got
  [ -f "$2" ] || { echo "format $1 is frozen, and its module is not there: offers stored under it can no longer be read. Put hooks/offer-format-$1.ts back as it shipped"; return; }
  got="$(digest_of "$2")"
  [ "${#got}" -eq 64 ] || { echo "no digest of hooks/offer-format-$1.ts could be taken (shasum gave '${got:0:80}'), so format $1 was not held to its text"; return; }
  if [ "$got" = "$3" ]; then echo ok; return; fi
  echo "format $1 is frozen: a rule change is a new format with its own module and reader. hooks/offer-format-$1.ts is no longer the text it shipped with (digest $got, shipped as $3), and every offer stored under format $1 is read by it. Put the file back as it shipped, and make the change as docs/mods-design.md says under \"How a later part is added\""
}

# "ok" where a module imports nothing, or the lines that import.
alone(){   # $1 = the module's file
  local found
  found="$(grep -n -E "(^|[^A-Za-z0-9_])from[[:space:]]+['\"]|(^|[^A-Za-z0-9_.])(import|require)[[:space:]]*\(|^[[:space:]]*import[[:space:]]+['\"]" "$1" | cut -c1-160)"
  if [ -z "$found" ]; then echo ok; return; fi
  echo "a format module imports nothing, so that its own text is all an offer stored under it is read by, and this one reaches outside itself: $(printf '%s' "$found" | tr '\n' ' ')"
}

# "ok" where offer.ts reads a format through its module's own reader, or what it does instead.
wired(){   # $1 = format number  $2 = offer.ts
  local reader="readStored$1"
  grep -q -F "from './offer-format-$1.ts'" "$2" || { echo "hooks/offer.ts imports nothing from ./offer-format-$1.ts, so format $1 has no reader"; return; }
  grep -q -F "[$1, $reader]" "$2" || { echo "hooks/offer.ts does not hold \"[$1, $reader]\" in its list of readers: format $1 is read through something other than its module's own reader, where a check meant for new offers reaches stored ones"; return; }
  if grep -q -E "(const|let|var|function)[[:space:]]+$reader([^A-Za-z0-9_]|\$)" "$2"; then
    echo "hooks/offer.ts defines a $reader of its own, which is read in place of the format module's"
    return
  fi
  echo ok
}

expected=0
listed=''
while read -r n digest; do
  [ -n "$n" ] || continue
  listed="$listed $n"
  expected=$((expected + 3))
  check "format $n's module is the text it shipped with" "$(frozen "$n" "$(module_of "$n")" "$digest")"
  if [ -f "$(module_of "$n")" ]; then
    check "format $n's module imports nothing" "$(alone "$(module_of "$n")")"
  else
    check "format $n's module imports nothing" "hooks/offer-format-$n.ts is not there to be read"
  fi
  check "hooks/offer.ts reads format $n through its module's own reader" "$(wired "$n" "$OFFER")"
done <<<"$FROZEN"

# Every format module on disk is listed above, and one that is not has no digest to be held to.
expected=$((expected + 1))
unlisted=''
on_disk=0
for f in "$HOOKS"/offer-format-*.ts; do
  [ -f "$f" ] || continue
  on_disk=$((on_disk + 1))
  n="$(basename "$f" .ts)"; n="${n#offer-format-}"
  case " $listed " in *" $n "*) ;; *) unlisted="$unlisted offer-format-$n.ts" ;; esac
done
if [ "$on_disk" -eq 0 ]; then
  check "every format module on disk is listed" "no hooks/offer-format-*.ts was found under $HOOKS, so nothing was held"
elif [ -n "$unlisted" ]; then
  check "every format module on disk is listed" "not listed in FROZEN, so held to no text:$unlisted. Add each with the digest of its text in the change that ships it"
else
  check "every format module on disk is listed" ok
fi

# ---- Each check seen to fail, on a copy changed the way it guards against ----
first="${listed# }"; first="${first%% *}"
first_digest="$(printf '%s\n' "$FROZEN" | awk -v n="$first" '$1 == n { print $2 }')"
expected=$((expected + 3))
if [ -f "$(module_of "$first")" ]; then
  # A rule edited in place: one more state an offer may be in.
  sed "s/'pending', 'picked', 'declined'/'pending', 'picked', 'declined', 'withdrawn'/" "$(module_of "$first")" >"$TMP/edited.ts"
  if cmp -s "$TMP/edited.ts" "$(module_of "$first")"; then
    check "a rule edited in place in a format module fails, in words that say it is frozen" "the edit this check makes matched nothing in hooks/offer-format-$first.ts, so nothing was proved"
  else
    said="$(frozen "$first" "$TMP/edited.ts" "$first_digest")"
    case "$said" in
      "format $first is frozen: a rule change is a new format with its own module and reader."*) check "a rule edited in place in a format module fails, in words that say it is frozen" ok ;;
      *) check "a rule edited in place in a format module fails, in words that say it is frozen" "an edited copy was answered with: $said" ;;
    esac
  fi
  { printf "import { shownFault } from './mod-kit/shown.ts'\n"; cat "$(module_of "$first")"; } >"$TMP/importing.ts"
  said="$(alone "$TMP/importing.ts")"
  case "$said" in
    ok) check "a format module that imports something fails" "a copy importing the display check was passed" ;;
    *"reaches outside itself"*) check "a format module that imports something fails" ok ;;
    *) check "a format module that imports something fails" "a copy importing the display check was answered with: $said" ;;
  esac
else
  check "a rule edited in place in a format module fails, in words that say it is frozen" "hooks/offer-format-$first.ts is not there to copy"
  check "a format module that imports something fails" "hooks/offer-format-$first.ts is not there to copy"
fi
# The reader of a format wrapped in a check of today's.
sed "s/\[$first, readStored$first\]/[$first, (id, kept) => tightened(readStored$first(id, kept))]/" "$OFFER" >"$TMP/wrapped.ts"
if cmp -s "$TMP/wrapped.ts" "$OFFER"; then
  check "a format read through anything but its module's own reader fails" "the edit this check makes matched nothing in hooks/offer.ts, so nothing was proved"
else
  said="$(wired "$first" "$TMP/wrapped.ts")"
  case "$said" in
    ok) check "a format read through anything but its module's own reader fails" "a copy of offer.ts with the reader wrapped was passed" ;;
    *) check "a format read through anything but its module's own reader fails" ok ;;
  esac
fi

# Judged by the count run against the count expected, so a check that never ran is a failure.
ran=$((pass + fail))
[ "$ran" -eq "$expected" ] && [ "$expected" -ge 7 ] && check "all $expected checks ran" ok || check "all the checks ran" "$ran ran of $expected expected, and a list of one format makes 7"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
