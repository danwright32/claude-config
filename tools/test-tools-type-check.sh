#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
OPENING_CHECK_WHEN_CHANGED="tools/"
OPENING_CHECK_WHEN_CHANGED="payload/mods/"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/.." && pwd)"

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
W="$(mktemp -d "${TMPDIR:-/tmp}/tools-type-check.XXXXXX")" || exit 1
trap 'rm -rf "$W"' EXIT
W="$(cd "$W" && pwd -P)"

export PINNED_TS_OFFLINE=1
TSC="$DIR/typescript/node_modules/.bin/tsc"
no_compiler=""
if . "$DIR/lib/pinned-compiler.sh"; then
  pinned_compiler_ensure "$DIR/typescript" || no_compiler="$PINNED_TS_WHY"
else
  no_compiler="tools/lib/pinned-compiler.sh, which installs it, is missing"
fi

typescript_in(){
  find "$1" \( -name node_modules -o -name .git -o -name .claude \) -prune -o -type f \
    \( -name '*.ts' -o -name '*.tsx' -o -name '*.mts' -o -name '*.cts' \) ! -name "${2:-}" -print
}

lay_copy(){
  mkdir -p "$2" || return 1
  (cd "$1" && { typescript_in . && find payload/mods -path '*/.claude-plugin/plugin.json' && echo tools/typescript/claude-code-types/tsconfig.json; } | tar -cf - -T -) | (cd "$2" && tar -xf -) || return 1
  perl -MJSON::PP -MFile::Copy -MFile::Path=make_path -e '
    my $mods = shift;
    my %types;
    for my $manifest (glob("$mods/*/.claude-plugin/plugin.json")) {
      my ($mod) = $manifest =~ m{([^/]+)/\.claude-plugin/plugin\.json$};
      open(my $h, "<", $manifest) or die "cannot read $manifest: $!\n";
      local $/;
      my $named = JSON::PP->new->decode(<$h>)->{types};
      $types{$mod} = "$mods/$mod/$named" if defined $named;
    }
    die "no mod names its types\n" unless %types;
    for my $reader (glob("$mods/*")) {
      for my $mod (keys %types) {
        make_path("$reader/.claude-plugin/types/$mod");
        copy($types{$mod}, "$reader/.claude-plugin/types/$mod/index.d.ts") or die "could not copy the types of $mod: $!\n";
      }
    }
  ' "$2/payload/mods"
}

check_tools(){
  local copy="$1" compiler="$2" list out rc file missed=""
  list="$(typescript_in "$copy/tools" '*.d.ts')" || { echo "the TypeScript files under tools/ could not be listed"; return 1; }
  [ -n "$list" ] || { echo "no TypeScript file was found under tools/, so nothing was checked"; return 1; }
  [ -x "$compiler" ] || { echo "the pinned compiler is not at $compiler${no_compiler:+: $no_compiler}, so nothing was checked"; return 1; }
  printf '%s\n' "$list" | perl -MJSON::PP -e '
    my $copy = shift;
    chomp(my @files = <STDIN>);
    my $types = "$copy/tools/typescript";
    print JSON::PP->new->canonical->encode({
      extends => "$types/claude-code-types/tsconfig.json",
      compilerOptions => {
        allowImportingTsExtensions => JSON::PP::true,
        moduleDetection => "force",
        typeRoots => [$types, "$types/claude-code-types"],
        types => ["claude-code", "claude-code-tools", "claude-code-mcp", "node-stand-in"],
      },
      files => \@files,
      include => [],
    });
  ' "$copy" > "$copy/tsconfig.json" || { echo "the compiler's settings could not be written"; return 1; }
  out="$(cd "$copy" && "$compiler" -p "$copy" --noEmit --listFiles 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    if ! grep 'error TS' <<<"$out"; then
      echo "the compiler exited $rc without naming a type error: $out"
    fi
    return 1
  fi
  while IFS= read -r file; do
    grep -qxF -- "$file" <<<"$out" || missed="$missed ${file#"$copy/"}"
  done <<<"$list"
  [ -z "$missed" ] || { echo "the compiler passed without reading:$missed"; return 1; }
  wc -l <<<"$list" | tr -d ' '
}

laid="$(lay_copy "$REPO" "$W/copy" 2>&1)"; rc=$?
check "a copy of the repository's TypeScript is made to check" "$([ "$rc" -eq 0 ] && echo ok || echo "rc $rc: $laid")"

got="$(check_tools "$W/copy" "$TSC")"; rc=$?
check "every TypeScript tool under tools/ passes strict mode" "$([ "$rc" -eq 0 ] && echo ok || printf '%s' "$got")"
want="$(typescript_in "$DIR" '*.d.ts' | wc -l | tr -d ' ')"
check "and every one on disk was read" "$([ "$rc" -eq 0 ] && [ "$got" = "$want" ] && echo ok || echo "read ${got:0:80}, on disk $want")"

mkdir -p "$W/copy/tools/added-later"
printf 'export const planted: number = "a word"\n' > "$W/copy/tools/added-later/new-tool.ts"
got="$(check_tools "$W/copy" "$TSC")"; rc=$?
check "a type error in a tool added later, in a folder of its own, is found with nothing to update" \
  "$([ "$rc" -ne 0 ] && [[ "$got" == *"tools/added-later/new-tool.ts(1,14): error TS2322"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
printf 'export const planted = (value) => value\n' > "$W/copy/tools/added-later/new-tool.ts"
got="$(check_tools "$W/copy" "$TSC")"; rc=$?
check "and so is what only strict mode refuses" \
  "$([ "$rc" -ne 0 ] && [[ "$got" == *"tools/added-later/new-tool.ts(1,25): error TS7006"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
for side in one other; do printf 'export class Same { private kept = 1 }\n' > "$W/copy/tools/added-later/$side.ts"; done
printf '%s\n' 'import { Same } from "./one.ts"' 'import { Same as Other } from "./other.ts"' 'export const planted: Same = new Other()' > "$W/copy/tools/added-later/new-tool.ts"
got="$(check_tools "$W/copy" "$TSC")"; rc=$?
check "an error whose words name a file still says where it is" \
  "$([ "$rc" -ne 0 ] && [[ "$got" == "tools/added-later/new-tool.ts(3,14): error TS2322"*"import("* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
mkdir -p "$W/beside"
got="$(cd "$W/beside" && check_tools "$W/copy" "$TSC")"; rc=$?
check "and says it the same way from a folder beside the copy" \
  "$([ "$rc" -ne 0 ] && [[ "$got" == "tools/added-later/new-tool.ts(3,14): error TS2322"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
rm -rf "$W/copy/tools/added-later"

turn="$W/copy/payload/mods/manual-steps/hooks/turn.ts"
cp "$turn" "$W/turn.ts"
sed 's/^export const turnReadArgv /export const turnReadArgvRenamed /' "$W/turn.ts" > "$turn"
got="$(check_tools "$W/copy" "$TSC")"; rc=$?
check "a change to a mod that breaks the tool reading it is found" \
  "$(! cmp -s "$W/turn.ts" "$turn" && [ "$rc" -ne 0 ] && [[ "$got" == *"tools/steps-phrase-count.ts"*"error TS"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
cp "$W/turn.ts" "$turn"

mkdir -p "$W/none/tools"
got="$(check_tools "$W/none" "$TSC")"; rc=$?
check "a folder holding no TypeScript file fails, never passes" "$([ "$rc" -ne 0 ] && [[ "$got" == *"no TypeScript file was found"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
got="$(check_tools "$W/gone" "$TSC" 2>/dev/null)"; rc=$?
check "and so does one that is not there" "$([ "$rc" -ne 0 ] && [[ "$got" == *"could not be listed"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
got="$(check_tools "$W/copy" "$W/no-compiler")"; rc=$?
check "a compiler that is not there fails, never passes" "$([ "$rc" -ne 0 ] && [[ "$got" == *"the pinned compiler is not at"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
printf '#!/bin/sh\nexit 0\n' > "$W/silent"; chmod +x "$W/silent"
got="$(check_tools "$W/copy" "$W/silent")"; rc=$?
check "and so does one that passes without reading a file" "$([ "$rc" -ne 0 ] && [[ "$got" == *"passed without reading"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"
printf '#!/bin/sh\necho "cannot start" >&2\nexit 9\n' > "$W/broken"; chmod +x "$W/broken"
got="$(check_tools "$W/copy" "$W/broken")"; rc=$?
check "and one that stops without a type error is said to have stopped" "$([ "$rc" -ne 0 ] && [[ "$got" == *"exited 9"*"cannot start"* ]] && echo ok || echo "rc $rc, got: ${got:0:400}")"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
