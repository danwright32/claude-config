#!/usr/bin/env bash
# Tests for ar_left_out_sizes in lib/ai-review-common.sh (claude-config#5410): the size a lessons
# review over its cap gives each file it may leave out. That size decides which files are put back
# and which are named as left out, so it must be exactly what one `git diff -- :(literal)<path>` per
# file printed (at no context for a generated file, twenty lines otherwise), measured here by that
# per file run itself, and it must come from a fixed number of git processes, however many files.
#
# Every odd change a candidate can be is made: renames between candidates and out to a code file,
# a delete, mode changes, a file made a symlink, binary data, an empty file, names with a space,
# non-ASCII, a quote and a backslash, a submodule entry, a generated file and a mod-kit copy; then
# a file made a folder of the same name, and git settings that change what it prints. Git is
# reached through a stand in that only logs each call and runs the real one, so each case is also
# judged by how many git processes it took.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# The one wait here, on the review the start launches, takes its ceiling from lib/hang-wait.sh.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's wait has no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$DIR/lib/ai-review-common.sh"
LIB="$DIR/lib/pr-review.sh"
WORKDIR="$(mktemp -d)" || WORKDIR=""
if [ -z "$WORKDIR" ] || [ ! -d "$WORKDIR" ]; then
  echo "FAIL: $(basename "$0"): could not make its work folder (mktemp -d failed), so no case was run and nothing was removed."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
WORKDIR="$(cd "$WORKDIR" && pwd -P)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ local d; if [[ "$3" == "$2" ]]; then ok; else bad "$1"; d="$(diff <(printf '%s\n' "$2") <(printf '%s\n' "$3"))"; printf '%s\n' "${d:0:2000}"; fi; }

# The stand in for git: logs the call, then runs the real git with it unchanged.
REAL_GIT="$(command -v git)"
BIN="$WORKDIR/bin"; mkdir -p "$BIN"
export GIT_CALLS="$WORKDIR/git-calls"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$GIT_CALLS"\nexec %q "$@"\n' "$REAL_GIT" > "$BIN/git"
chmod +x "$BIN/git"
git_calls(){ if [ -f "$GIT_CALLS" ]; then grep -c '' "$GIT_CALLS"; else echo 0; fi; }

# A repository with main and a branch: <folder> <number of plain fixture files> <with a file made a folder: 0|1>
make_repo(){
  local R="$1" n="$2" fold="$3"
  G(){ "$REAL_GIT" -C "$R" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
  mkdir -p "$R/engine" "$R/scripts/fixtures" "$R/payload/mods/mod-kit/hooks"
  "$REAL_GIT" init -q "$R"; G symbolic-ref HEAD refs/heads/main
  printf 'def create_event():\n    pass\n' > "$R/engine/sync.py"
  printf 'gen.txt linguist-generated\n' > "$R/.gitattributes"
  seq 1 300 | sed 's/^/genbase /' > "$R/gen.txt"
  seq 1 40 | sed 's/^/rename one /' > "$R/scripts/fixtures/r1.json"
  seq 1 40 | sed 's/^/rename two /' > "$R/scripts/fixtures/r3.json"
  seq 1 30 | sed 's/^/to delete /' > "$R/scripts/fixtures/del.json"
  seq 1 50 | sed 's/^/mode only /' > "$R/scripts/fixtures/mode.json"
  seq 1 50 | sed 's/^/mode and text /' > "$R/scripts/fixtures/mode2.json"
  seq 1 80 | sed 's/^/to link /' > "$R/scripts/fixtures/link.json"
  seq 1 80 | sed 's/^/to folder /' > "$R/scripts/fixtures/fd.json"
  printf 'export const reader = 1\n' > "$R/payload/mods/mod-kit/hooks/reader.ts"
  G add -A; G commit -q -m seed
  G checkout -q -b feat/data
  printf 'def create_event():\n    raise OSError\n' > "$R/engine/sync.py"
  LC_ALL=C awk -v n="$n" -v d="$R/scripts/fixtures" 'BEGIN {
    for (i = 1; i <= n; i++) {
      f = sprintf("%s/f%04d.json", d, i); lines = 5 + (i * 7) % 11
      for (j = 1; j <= lines; j++) printf "{\"row\": %d, \"file\": %d}\n", j, i > f
      close(f)
    } }'
  seq 1 350 | sed 's/^/genhead /' > "$R/gen.txt"
  G mv scripts/fixtures/r1.json scripts/fixtures/r2.json
  mkdir -p "$R/src"; G mv scripts/fixtures/r3.json src/r3.txt
  G rm -q scripts/fixtures/del.json
  chmod 755 "$R/scripts/fixtures/mode.json"
  chmod 755 "$R/scripts/fixtures/mode2.json"; echo extra >> "$R/scripts/fixtures/mode2.json"
  rm "$R/scripts/fixtures/link.json"; ln -s ../../engine/sync.py "$R/scripts/fixtures/link.json"
  if [ "$fold" = 1 ]; then
    rm "$R/scripts/fixtures/fd.json"; mkdir -p "$R/scripts/fixtures/fd.json"
    seq 1 40 | sed 's/^/inside the folder /' > "$R/scripts/fixtures/fd.json/inner.json"
  fi
  printf 'a\0b\0binary\n' > "$R/scripts/fixtures/bin.json"
  : > "$R/scripts/fixtures/empty.json"
  seq 1 6 | sed 's/^/spaced /' > "$R/scripts/fixtures/a b.json"
  seq 1 6 | sed 's/^/umlaut /' > "$R/scripts/fixtures/$(printf '\303\274')mlaut.json"
  seq 1 6 | sed 's/^/quoted /' > "$R/scripts/fixtures/q\"x.json"
  seq 1 6 | sed 's/^/slashed /' > "$R/scripts/fixtures/b\\s.json"
  printf 'no newline at the end' > "$R/scripts/fixtures/nonl.json"
  printf 'crlf one\r\ncrlf two\r\n' > "$R/scripts/fixtures/crlf.json"
  mkdir -p "$R/payload/mods/demo/tests/mod-kit/hooks"
  cp "$R/payload/mods/mod-kit/hooks/reader.ts" "$R/payload/mods/demo/tests/mod-kit/hooks/reader.ts"
  G add -A
  G update-index --add --cacheinfo "160000,$(G rev-parse HEAD),scripts/fixtures/sub.json"
  G commit -q -m data
}

# The size of each candidate as it was measured before #5410: one git diff per file.
per_file(){   # <repo> <base> <head> <candidates>
  local p kind why b
  while IFS=$'\t' read -r p kind why; do
    [ -n "$p" ] || continue
    case "$kind" in
      generated) b="$(cd "$1" && "$REAL_GIT" diff --no-color -U0 "$2" "$3" -- ":(literal)$p" 2>/dev/null | wc -c | tr -d '[:space:]')" ;;
      *) b="$(cd "$1" && "$REAL_GIT" diff --no-color -U20 "$2" "$3" -- ":(literal)$p" 2>/dev/null | wc -c | tr -d '[:space:]')" ;;
    esac
    printf '%s\t%s\t%s\t%s\n' "${b:-0}" "$p" "$kind" "$why"
  done <<< "$4"
}
candidates(){ (cd "$1" && . "$COMMON" && ar_left_out_candidates "$2" "$3"); }
one_pass(){ rm -f "$GIT_CALLS"; (cd "$1" && PATH="$BIN:$PATH" && . "$COMMON" && ar_left_out_sizes "$2" "$3" "$4"); }

R="$WORKDIR/repo"
make_repo "$R" 40 0
BASE="$("$REAL_GIT" -C "$R" rev-parse main)"; HEAD="$("$REAL_GIT" -C "$R" rev-parse feat/data)"
CANDS="$(candidates "$R" "$BASE" "$HEAD")"
n_cands="$(printf '%s\n' "$CANDS" | grep -c .)"
[ "$n_cands" -ge 50 ] && ok || bad "#5410 the fixture makes every kind of candidate ($n_cands found)"
case "$CANDS" in *$'\tgenerated\t'*) ok ;; *) bad "#5410 the fixture has a generated candidate" ;; esac
case "$CANDS" in *$'\tcopy\t'*) ok ;; *) bad "#5410 the fixture has a mod-kit copy candidate" ;; esac

out="$(one_pass "$R" "$BASE" "$HEAD" "$CANDS")"
check_eq "#5410 every candidate's size is what one git diff of that file alone printed" "$(per_file "$R" "$BASE" "$HEAD" "$CANDS")" "$out"
calls="$(git_calls)"
[ "$calls" -le 3 ] && ok || bad "#5410 the sizes of $n_cands candidates come from at most 3 git processes, not one per file ($calls)"

# Settings that change what git prints, as the repository's own config: no a/ b/ prefixes, copies
# found, non-ASCII names unquoted, and the mnemonic prefixes.
"$REAL_GIT" -C "$R" config diff.noprefix true
"$REAL_GIT" -C "$R" config diff.renames copies
"$REAL_GIT" -C "$R" config core.quotepath false
"$REAL_GIT" -C "$R" config diff.mnemonicPrefix true
out="$(one_pass "$R" "$BASE" "$HEAD" "$CANDS")"
check_eq "#5410 under settings that change git's output, every size is still what one git diff per file printed" "$(per_file "$R" "$BASE" "$HEAD" "$CANDS")" "$out"
calls="$(git_calls)"
[ "$calls" -le 3 ] && ok || bad "#5410 and still from at most 3 git processes ($calls)"
"$REAL_GIT" -C "$R" config --unset diff.noprefix; "$REAL_GIT" -C "$R" config --unset diff.renames
"$REAL_GIT" -C "$R" config --unset core.quotepath; "$REAL_GIT" -C "$R" config --unset diff.mnemonicPrefix

# A submodule shown as a log prints no diff header of its own, so the one pass cannot tell where its
# text starts; the sizes are then measured one file at a time, as before, and still agree.
"$REAL_GIT" -C "$R" config diff.submodule log
out="$(one_pass "$R" "$BASE" "$HEAD" "$CANDS")"
check_eq "#5410 with submodules shown as a log, every size is still what one git diff per file printed" "$(per_file "$R" "$BASE" "$HEAD" "$CANDS")" "$out"
"$REAL_GIT" -C "$R" config --unset diff.submodule

# A git that fails gives what it gave one file at a time: nothing printed, so a size of 0.
out="$(one_pass "$R" 0000000000000000000000000000000000000000 "$HEAD" "$CANDS")"
check_eq "#5410 a git that fails gives every size it gave one file at a time" "$(per_file "$R" 0000000000000000000000000000000000000000 "$HEAD" "$CANDS")" "$out"
check_eq "#5410 no candidates, no sizes and no git" "|0" "$(one_pass "$R" "$BASE" "$HEAD" "")|$(git_calls)"

# A file made a folder of the same name: one git diff of the file's path also prints the new files
# under it, which the sizes must keep doing.
R2="$WORKDIR/repo2"
make_repo "$R2" 10 1
BASE2="$("$REAL_GIT" -C "$R2" rev-parse main)"; HEAD2="$("$REAL_GIT" -C "$R2" rev-parse feat/data)"
CANDS2="$(candidates "$R2" "$BASE2" "$HEAD2")"
case "$CANDS2" in *"scripts/fixtures/fd.json"$'\t'*) ok ;; *) bad "#5410 the file made a folder is a candidate" ;; esac
out="$(one_pass "$R2" "$BASE2" "$HEAD2" "$CANDS2")"
check_eq "#5410 a file made a folder of its name gets the size one git diff of its path printed" "$(per_file "$R2" "$BASE2" "$HEAD2" "$CANDS2")" "$out"

# Through the start itself: a branch over the cap whose fixture files are many takes fewer git
# processes in all than it has files to size, so no git per file has come back.
export AI_REVIEW_STATE_DIR="$WORKDIR/state" PR_REVIEW_DEADLINE_SECONDS=60 AI_REVIEW_HOST=suite
unset AI_REVIEW_HOSTS SKIP_PR_REVIEW PR_REVIEW_READ 2>/dev/null || true
export FAKE_STREAM="$DIR/lib/fake-claude-stream.py" FAKE_SEEN="$WORKDIR/seen"
cat > "$BIN/claude" <<'EOS'
#!/usr/bin/env bash
for a in "$@"; do
  if [ "$a" = stream-json ] && [ -z "${FAKE_STREAM_INNER:-}" ]; then
    FAKE_STREAM_INNER=1 "$0" "$@" | python3 "$FAKE_STREAM"; exit "${PIPESTATUS[0]}"
  fi
done
cat > "$FAKE_SEEN"
printf 'No issues found.\n'
EOS
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
case "$*" in "auth status"*) exit 0 ;; *) echo "no pull requests found for branch" >&2; exit 1 ;; esac
EOS
chmod +x "$BIN/claude" "$BIN/gh"
R3="$WORKDIR/repo3"
make_repo "$R3" 300 0
ORIGIN="$WORKDIR/origin.git"
"$REAL_GIT" init -q --bare "$ORIGIN"
"$REAL_GIT" -C "$R3" remote add origin https://github.com/acme/widget.git
"$REAL_GIT" -C "$R3" config url."$ORIGIN".insteadOf https://github.com/acme/widget.git
"$REAL_GIT" -C "$R3" push -q origin main 2>/dev/null
"$REAL_GIT" -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
"$REAL_GIT" -C "$R3" fetch -q origin
"$REAL_GIT" -C "$R3" remote set-head origin main 2>/dev/null || true
HEAD3="$("$REAL_GIT" -C "$R3" rev-parse feat/data)"
n3="$(candidates "$R3" "$("$REAL_GIT" -C "$R3" rev-parse main)" "$HEAD3" | grep -c .)"
# awk is counted too, through a stand in that logs and runs the real one: the file list's mark for
# each file left out once took an awk of its own.
AWKBIN="$WORKDIR/awkbin"; mkdir -p "$AWKBIN"
export AWK_CALLS="$WORKDIR/awk-calls"
printf '#!/usr/bin/env bash\nprintf "x\\n" >> "$AWK_CALLS"\nexec %q "$@"\n' "$(command -v awk)" > "$AWKBIN/awk"
chmod +x "$AWKBIN/awk"
rm -f "$GIT_CALLS" "$AWK_CALLS"
said="$(PATH="$AWKBIN:$BIN:$PATH" PR_REVIEW_MAX_BYTES=60000 bash "$LIB" start --gate push --dir "$R3" --sha "$HEAD3" --branch feat/data 2>&1)"
calls="$(git_calls)"
awks="$(grep -c '' "$AWK_CALLS" 2>/dev/null)"
case "$said" in *"left out"*) ok ;; *) bad "#5410 the start left files out: ${said:0:400}" ;; esac
[ "$calls" -lt "$n3" ] && ok || bad "#5410 a start sizing $n3 candidates ran fewer git processes than that in all ($calls)"
[ "${awks:-0}" -gt 0 ] && [ "${awks:-0}" -lt "$n3" ] && ok || bad "#5410 and fewer awk processes than that, but some, so the count is real (${awks:-0})"
sized="$(grep -c -e '-U20 .*:(literal)scripts/fixtures/' "$GIT_CALLS" 2>/dev/null)"
[ "${sized:-0}" -le 2 ] && ok || bad "#5410 and the fixture files were diffed by at most 2 git processes, one to size them and one to read those put back ($sized)"
# The reviewer the start launched ends before the work folder is removed.
hang_wait '! ls "$AI_REVIEW_STATE_DIR"/*.pending >/dev/null 2>&1' || bad "#5410 the review the start launched finished"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
