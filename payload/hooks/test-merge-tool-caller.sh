#!/usr/bin/env bash
# Tests that the merge gates allow the gh call a repository's own merge tool makes, and still
# refuse the same call from anybody else (claude-config#4610).
#
# Run: bash ~/.claude/hooks/test-merge-tool-caller.sh
#
# A repository that carries its own commit pinned merge tool (a `pinned` row of MT_MERGE_TOOLS in
# lib/merge-target.sh) must merge through it, and the tool merges by calling gh. The guard on gh
# hands that call to every merge gate (claude-config#4485), so a gate that refuses it leaves the
# repository with no way to merge. For each pinned tool the declaration names, this suite holds:
#   1. A world every merge gate allows: a twin of the fixture repository that differs only in not
#      carrying the tool, where each gate allows the tool's own call, typed. Without it a gate's
#      refusal of the tool's call could be its refusal of anything.
#   2. Every merge gate, asked the way the guard asks and from under a run of the committed tool,
#      allows the tool's own call. The gates are the ones lib/merge-gates.sh lists from the hooks
#      block, which is the list the guard asks, so a gate registered later is asked here too.
#   3. The whole route: the tool, run by its interpreter and as the declaration says to run it,
#      through the real guard to gh, and the tool rule asked about each other way it is started.
#   4. Everybody else is refused as before: the same call typed or run by a shell, by a copy of
#      the tool under another name or in another folder, by the tool edited, by a file of the
#      tool's name that the commit does not hold, and by the tool named behind an interpreter's
#      option.
#   5. The tool's call is still judged: a pull request whose checks failed is refused for them.
#   6. lib/merge-caller.sh's own answers about a process table, read from a written one.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no stand in gh. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
for tool in jq python3; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: $(basename "$0"): $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  }
done
mpr_gates

# ---- the world ----
# The gh every gate reads through. Pull request 7 stands at the commit in pr-sha, which is the
# tip of the base, so the lessons review has nothing to read; its checks concluded what
# pr-rollup holds. The repository guards no work names and keeps no verification areas, which
# GitHub says with a 404, this Mac's dev update registry lists no repository, and the repository
# is private, which is what the guard's judge of public text asks before a write.
CALLS="$WORK/gh-calls"
# A clean filter that drops the line the rows add to the tool, so git would hash the edited tool
# as the committed one if it ran the filter. It runs no git and ends by itself.
printf '#!/bin/sh\nexec sed "/the commit does not hold/d"\n' > "$WORK/clean-filter"
chmod +x "$WORK/clean-filter"
printf '* filter=mcdrop\n' > "$WORK/attributes"
# Sets the filter in REPO's own config and attributes, or takes it out again.
filter_on() { git -C "$REPO" config filter.mcdrop.clean "'$WORK/clean-filter'"; mkdir -p "$REPO/.git/info"; cp "$WORK/attributes" "$REPO/.git/info/attributes"; }
filter_off() { git -C "$REPO" config --unset filter.mcdrop.clean; rm -f "$REPO/.git/info/attributes"; }
cat > "$WORK/bin/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALLS"
sha="\$(cat "$WORK/pr-sha" 2>/dev/null)"; roll="\$(cat "$WORK/pr-rollup" 2>/dev/null)"
case "\$*" in
  *"pr merge"*|*"/merge "*|*"/merge") printf '%s\n' '{"merged": true}'; exit 0 ;;
  *"repo view"*) printf '%s\n' '{"nameWithOwner":"acme/widget","visibility":"PRIVATE"}' ;;
  *"/contents/"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view"*) printf '{"number":7,"title":"Add a thing","body":"Adds a thing.","closingIssuesReferences":[],"baseRefName":"main","headRefName":"feature","baseRefOid":"%s","headRefOid":"%s","changedFiles":0,"files":[],"commits":[],"url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"%s"}]}\n' "\$sha" "\$sha" "\$roll" ;;
esac
EOF
chmod +x "$WORK/bin/gh"
# The lessons review asks only that a claude is on PATH before it reads the diff, which is empty.
printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/claude"; chmod +x "$WORK/bin/claude"
mkdir -p "$WORK/home/.claude/skills/pennie-dev-update"
printf '%s\n' '{"repos": []}' > "$WORK/home/.claude/skills/pennie-dev-update/repos.local.json"
echo SUCCESS > "$WORK/pr-rollup"

# A gh that asks ONE merge gate about a merge call, with the guard's own words for the call and
# the guard's own way of asking (mg_gh_text and mg_ask_once in lib/merge-gates.sh), and says what
# the gate answered. Run under the tool, it stands where the guard stands among the processes.
# With PROBE_RECORD set it only keeps the call as the guard would write it. Any call that is no
# merge goes to the stand in gh.
mkdir -p "$WORK/probe"
cat > "$WORK/probe/gh" <<EOF
#!/usr/bin/env bash
. "$HOOK_DIR/lib/merge-gates.sh" || { echo "PROBE-BROKEN lib/merge-gates.sh did not load"; exit 9; }
. "$HOOK_DIR/lib/merge-target.sh" || { echo "PROBE-BROKEN lib/merge-target.sh did not load"; exit 9; }
mg_gh_text "\$@"
mt_runs_merge "\$MG_TEXT" "\$PWD" || exec "$WORK/bin/gh" "\$@"
if [ -n "\${PROBE_RECORD:-}" ]; then printf '%s' "\$MG_TEXT" > "\$PROBE_RECORD"; exit 0; fi
if mg_ask_once "$HOOK_DIR/\$PROBE_GATE" "\$MG_TEXT" "\$PWD"; then
  echo "PROBE-ALLOWED \$PROBE_GATE"
else
  echo "PROBE-REFUSED \$PROBE_GATE: \$MG_REASON"
fi
exit 0
EOF
chmod +x "$WORK/probe/gh"

# The stand in for each pinned tool the declaration names: what the real one does at the end,
# reading the head and handing GitHub that commit.
write_tool() {  # $1 = the tool's declared path ; prints the stand in, or returns 1 for a path with none
  case "$1" in
    .github/scripts/merge-pr.sh)
      cat <<'TOOL'
#!/usr/bin/env bash
set -euo pipefail
sha="$(gh pr view "$1" --json headRefOid | jq -r .headRefOid)"
gh pr merge "$1" --squash --delete-branch --match-head-commit "$sha"
TOOL
      ;;
    tools/wait_for_checks.py)
      cat <<'TOOL'
#!/usr/bin/env python3
import json
import subprocess
import sys

number = sys.argv[1]
if "--merge" not in sys.argv[2:]:
    sys.exit(0)
view = subprocess.run(["gh", "pr", "view", number, "--json", "headRefOid"], capture_output=True, text=True)
sha = json.loads(view.stdout)["headRefOid"]
done = subprocess.run(["gh", "api", "-X", "PUT", "-H", "Accept: application/vnd.github+json",
                       f"repos/{{owner}}/{{repo}}/pulls/{number}/merge",
                       "-f", f"sha={sha}", "-f", "merge_method=squash"])
sys.exit(done.returncode)
TOOL
      ;;
    *) return 1 ;;
  esac
}
# How each is run by its interpreter, the words after its path, an option of the interpreter's
# that changes nothing here, and the words of gh's that show its merge reached gh.
tool_runner() { case "$1" in *.py) printf python3 ;; *) printf bash ;; esac; }
tool_words() { case "$1" in *.py) printf '7 --merge' ;; *) printf 7 ;; esac; }
tool_option() { case "$1" in *.py) printf '%s' -B ;; *) printf '%s' -e ;; esac; }
tool_mark() { case "$1" in *.py) printf 'pulls/7/merge' ;; *) printf 'pr merge 7' ;; esac; }

# REPO carries the tool in its commit, on a branch level with the base. TWIN is the same commits
# with the tool's file gone from the folder, so no gate reads it as carrying one. GONE keeps the
# file and drops it from the commit at HEAD.
make_world() {  # $1 = a name for the folders, $2 = the tool's declared path
  local name="$1" path="$2" seed="$WORK/$1-seed" copy
  git clone -q "$WORK/remote.git" "$seed" 2>/dev/null
  mkdir -p "$seed/${path%/*}"
  write_tool "$path" > "$seed/$path"; chmod +x "$seed/$path"
  printf '%s\n' '{"name":"stand-in","version":"1.0.0","private":true,"scripts":{"merge":"bash .github/scripts/merge-pr.sh","merge-direct":"./.github/scripts/merge-pr.sh"}}' > "$seed/package.json"
  git -C "$seed" add -- "$path" package.json && git -C "$seed" commit -q -m "the merge tool"
  for copy in repo twin gone; do
    git clone -q "$seed" "$WORK/$name-$copy" 2>/dev/null
    git -C "$WORK/$name-$copy" checkout -q -b feature
    git -C "$WORK/$name-$copy" remote set-url origin https://github.com/acme/widget.git
    mkdir -p "$WORK/$name-$copy/venv/bin"
    ln -sf "$(command -v python3)" "$WORK/$name-$copy/venv/bin/python"
  done
  REPO="$WORK/$name-repo"; TWIN="$WORK/$name-twin"; GONE="$WORK/$name-gone"
  rm "$TWIN/$path"
  git -C "$GONE" rm -q --cached -- "$path" && git -C "$GONE" commit -q -m "the tool leaves the commit"
  SHA="$(git -C "$REPO" rev-parse origin/main)"
  printf '%s' "$SHA" > "$WORK/pr-sha"
}

under_probe() {  # $1 = repository, the rest = a command ; its output, with the probe as gh
  local repo="$1"; shift
  (cd "$repo" && HOME="$WORK/home" PATH="$WORK/probe:$WORK/bin:$PATH" "$@" 2>&1)
}
through() {  # $1 = repository, the rest = a command, run with the real guard first on PATH ; prints its output, then exit=<code>
  local repo="$1" out rc; shift
  out="$(cd "$repo" && HOME="$WORK/home" PATH="$HOOK_DIR/bin:$WORK/bin:$PATH" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
reason() { printf '%s\n' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null; }
TOOL_RULE='merges through its own commit pinned tool'

n_gates="$(printf '%s\n' "$merge_gates" | grep -c .)"
if [ "$n_gates" -ge 1 ] && holds "$merge_gates" "block-red-merge.sh"; then pass; else fail "control: lib/merge-gates.sh lists $n_gates merge gates and block-red-merge.sh must be among them, so the rows below were asked of few gates or none: [$merge_gates]"; fi

# The gate that holds the tool rule loads the reading of who made a call from this file.
caller_lib=0
# shellcheck source=lib/merge-caller.sh
if { . "$HOOK_DIR/lib/merge-caller.sh" 2>/dev/null && declare -F mc_tool_caller >/dev/null; }; then caller_lib=1; pass; else fail "lib/merge-caller.sh did not load, so nothing reads who made a merge call"; fi

# What mc_tool_caller answers about a written process table: this suite, and above it one
# process, HELD, whose command line is the row's. The folder that process is in is read from
# the real one. What else the system holds about it is the row's: its first word as it was
# handed over (ROW_ARG0, else the line's first word, and nothing readable when set empty), the
# program it is (ROW_EXE, else that first word) and the one file it holds open (ROW_OPEN, else
# the tool's, and none when set empty). The rows through the real guard read all three from
# real processes. With ROW_NEAR set, a second process, NEAR, stands between this suite and HELD
# with that command line, its first word and program read from that line and the tool's file
# held open.
table_row() {  # $1 = the tool's path, $2 = what, $3 = the answer wanted, $4 = the command line of the process above, $5 = words MC_WHY must hold, or nothing
  local path="$1" line="$4" got why
  got="$( mc__ps() {
            if [ -n "${ROW_NEAR:-}" ]; then
              printf '%s %s %s\n%s %s %s\n%s 1 %s\n' "$$" "$NEAR" "the suite" "$NEAR" "$HELD" "$ROW_NEAR" "$HELD" "$line"
            else
              printf '%s %s %s\n%s 1 %s\n' "$$" "$HELD" "the suite" "$HELD" "$line"
            fi
          }
          if declare -F mc__look >/dev/null; then eval "real_look() $(declare -f mc__look | sed 1d)"; else real_look() { return 0; }; fi
          mc__arg0() {
            if [ -n "${ROW_NEAR:-}" ] && [ "$1" = "$NEAR" ]; then printf '%s' "${ROW_NEAR%% *}"; return 0; fi
            [ -n "${ROW_ARG0-x}" ] || return 1; printf '%s' "${ROW_ARG0-${line%% *}}"
          }
          mc__look() {
            real_look "$1" || return 1
            if [ -n "${ROW_NEAR:-}" ] && [ "$1" = "$NEAR" ]; then
              MC_P_EXE="${ROW_NEAR%% *}"; MC_P_OPEN=("$REPO/$path"); return 0
            fi
            MC_P_EXE="${ROW_EXE-${line%% *}}"; MC_P_OPEN=()
            [ -z "${ROW_OPEN-x}" ] || MC_P_OPEN=("${ROW_OPEN-$REPO/$path}")
            return 0
          }
          mc_tool_caller "$REPO" "$path"; printf '%s\t%s' "$?" "$MC_WHY" )"
  why="${got#*$'\t'}"; got="${got%%$'\t'*}"
  if [ "$got" != "$3" ]; then fail "$path, $2: mc_tool_caller answered $got, not $3, for a process above running [$line] ($why)"; return; fi
  pass
  [ -n "${5:-}" ] || return 0
  if holds "$why" "$5"; then pass; else fail "$path, $2: the reason does not say [$5]: $why"; fi
}

tool_rows() {  # $1 = a name for the folders, $2 = the tool's declared path
  local name="$1" path="$2" runner words option mark how call out typed_why typed_rule g base got in_repo elsewhere ended keep_repo
  runner="$(tool_runner "$path")"; words="$(tool_words "$path")"; option="$(tool_option "$path")"; mark="$(tool_mark "$path")"
  how="$(mt_pinned_how_for "$path" 7)"
  base="${path##*/}"
  echo "merge-tool-caller: $path, run as: $how"
  make_world "$name" "$path"
  merged() { grep -q -F -e "$mark" "$CALLS" 2>/dev/null; }

  if [ "$(mt_pinned_tool "$REPO")" = "$path" ] && [ -z "$(mt_pinned_tool "$TWIN")" ] && [ "$(mt_pinned_tool "$GONE")" = "$path" ]; then pass; else fail "control: $path: the fixture repository must carry this tool, its twin none, and the third a file of its name: [$(mt_pinned_tool "$REPO")] [$(mt_pinned_tool "$TWIN")] [$(mt_pinned_tool "$GONE")]"; fi
  if git -C "$REPO" diff --quiet HEAD -- "$path" && ! git -C "$GONE" cat-file -e "HEAD:$path" 2>/dev/null && [ -f "$GONE/$path" ]; then pass; else fail "control: $path: the tool must be as committed in the fixture repository, and out of the commit but on disk in the third"; fi

  # The tool's own call, in the words the guard writes it to the gates in.
  rm -f "$WORK/call"
  # shellcheck disable=SC2086
  out="$(PROBE_RECORD="$WORK/call" under_probe "$REPO" "$runner" "$path" $words)"
  call="$(cat "$WORK/call" 2>/dev/null)"
  if holds "$call" "gh " && holds "$call" "$SHA"; then pass; else fail "control: $path: the tool's own call was not recorded, so every row below asks about nothing: [$call] $out"; return; fi

  # ---- 1. a world every gate allows ----
  for g in $merge_gates; do
    out="$(gate "$g" "$TWIN" "$call")"
    if refused "$out"; then fail "control: $g refuses the tool's call typed in a repository that carries no tool, so this world does not satisfy it and its answer about the tool's call says nothing. Give the world what the gate reads: $out"; else pass; fi
  done
  # The guard asks those gates and then its own judge of public text, so the same call run by a
  # shell in the twin shows the world satisfies everything the guard asks.
  : > "$CALLS"; out="$(through "$TWIN" sh -c "$call")"
  if holds "$out" "exit=0" && merged; then pass; else fail "control: the guard on gh does not let the tool's call through from a shell in a repository that carries no tool, so this world does not satisfy something the guard asks and the rows of the whole route say nothing: $out"; fi

  # ---- 2. every gate, asked from under the tool ----
  for g in $merge_gates; do
    # shellcheck disable=SC2086
    out="$(PROBE_GATE="$g" under_probe "$REPO" "$runner" "$path" $words)"
    if holds "$out" "PROBE-ALLOWED $g"; then pass; else fail "$g refuses the call $path makes itself, so a repository carrying that tool cannot merge. A rule about which route a merge takes asks mc_tool_caller (lib/merge-caller.sh) who made the call: $out"; fi
  done

  # ---- 3. the whole route, through the real guard ----
  route() {  # $1 = what, the rest = the command
    local what="$1" out; shift
    : > "$CALLS"
    out="$(through "$REPO" "$@")"
    if holds "$out" "exit=0" && merged; then pass; else fail "$path, $what: the tool's own merge did not reach gh: $out"; fi
  }
  # Each other way the tool is started changes only what the process table shows, which the
  # gate holding the tool rule reads, so that gate alone is asked about those.
  started() {  # $1 = what, the rest = the command
    local what="$1" out; shift
    out="$(PROBE_GATE=block-red-merge.sh under_probe "$REPO" "$@")"
    if holds "$out" "PROBE-ALLOWED block-red-merge.sh"; then pass; else fail "$path, $what: the tool rule refused the tool's own call: $out"; fi
  }
  # shellcheck disable=SC2086
  route "run by its interpreter" "$runner" "$path" $words
  # shellcheck disable=SC2086
  started "run by its own first line" "./$path" $words
  # shellcheck disable=SC2086
  started "run by its full path" "$runner" "$REPO/$path" $words
  # The invocation the declaration hands a refusal, which is what a session is told to type.
  case "$how" in
    npm\ *)
      if command -v npm >/dev/null 2>&1; then
        route "run as the declaration says ($how)" sh -c "$how"  # row-may-skip: a machine with no npm runs the else branch
        started "run by an npm script that starts it by its own first line" npm run --silent merge-direct -- 7  # row-may-skip: a machine with no npm runs the else branch
      else
        echo "SUITE-PART-UNMEASURED the rows of $path run as $how: npm is not on PATH"
      fi ;;
    *) route "run as the declaration says ($how)" sh -c "$how" ;;
  esac

  # ---- 4. everybody else is refused as before ----
  tool_rule() {  # $1 = what, $2 = the output of through, $3 = words the refusal must hold as well, or nothing
    if holds "$2" "exit=0"; then fail "$path, $1: the merge was not refused: $2"; return; fi
    if merged; then fail "$path, $1: the merge reached gh: $(cat "$CALLS")"; return; fi
    if holds "$2" "block-red-merge.sh" && holds "$2" "$TOOL_RULE"; then pass; else fail "$path, $1: the refusal is not the tool rule's: $2"; fi
    [ -n "${3:-}" ] || return 0
    if holds "$2" "$3"; then pass; else fail "$path, $1: the refusal does not say [$3]: $2"; fi
  }
  out="$(gate block-red-merge.sh "$REPO" "$call")"
  if refused "$out" && holds "$out" "$TOOL_RULE"; then pass; else fail "$path: the tool's call typed by a session was not refused by the tool rule: $out"; fi
  typed_rule="$(reason "$out")"
  : > "$CALLS"; out="$(through "$REPO" sh -c "$call")"
  tool_rule "the same call run by a shell" "$out"
  if [ -n "$typed_rule" ] && holds "$out" "$typed_rule"; then pass; else fail "$path: the call run by a shell is not refused in the words a typed one is [$typed_rule]: $out"; fi

  cp "$REPO/$path" "$REPO/${path%/*}/copy-of-$base"
  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$REPO" "$runner" "${path%/*}/copy-of-$base" $words)"
  tool_rule "a copy of the tool under another name" "$out"
  rm -f "$REPO/${path%/*}/copy-of-$base"

  mkdir -p "$WORK/$name-else/${path%/*}"; cp "$REPO/$path" "$WORK/$name-else/$path"
  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$REPO" "$runner" "$WORK/$name-else/$path" $words)"
  tool_rule "a file of the tool's name in another folder" "$out"

  printf '\n# a line the commit does not hold\n' >> "$REPO/$path"
  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$REPO" "$runner" "$path" $words)"
  tool_rule "the tool edited since the commit" "$out" "as committed at HEAD"
  git -C "$REPO" checkout -q -- "$path"
  # shellcheck disable=SC2086
  started "the tool put back as committed" "$runner" "$path" $words

  filter_on; printf '# a line the commit does not hold\n' >> "$REPO/$path"
  if [ "$(git -C "$REPO" hash-object -- "$path")" = "$(git -C "$REPO" rev-parse "HEAD:./$path")" ]; then pass; else fail "control: $path: the clean filter does not make git hash the edited tool as committed, so the row below says nothing"; fi
  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$REPO" "$runner" "$path" $words)"
  tool_rule "the tool edited, under a clean filter in the repository's config that drops the edit" "$out" "as committed at HEAD"
  filter_off; git -C "$REPO" checkout -q -- "$path"

  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$GONE" "$runner" "$path" $words)"
  tool_rule "a file of the tool's name the commit does not hold" "$out" "holds no"

  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$REPO" "$runner" "$option" "$path" $words)"
  tool_rule "the tool named behind an option of its interpreter" "$out" "first word"
  case "$runner" in
    bash) : > "$CALLS"; out="$(through "$REPO" bash -c "$call" "$path")" ;;
    *) : > "$CALLS"; out="$(through "$REPO" "$runner" -c 'import subprocess, sys; sys.exit(subprocess.run(["sh", "-c", sys.argv[2]]).returncode)' "$path" "$call")" ;;
  esac
  tool_rule "a command of the interpreter's own, with the tool's path among its words" "$out"

  # A command line is only what a process was handed or says, so each of these writes the
  # tool's command line over a process that is running something else.
  case "$runner" in
    bash) : > "$CALLS"; out="$(through "$REPO" bash -c 'exec -a "$1" bash -c "$2"' forged "$runner $path $words" "$call || exit 1")" ;;
    *) : > "$CALLS"; out="$(through "$REPO" bash -c 'exec -a "$1" python3 -c "$2" "$3"' forged "$runner $path $words" 'import subprocess, sys; sys.exit(subprocess.run(["sh", "-c", sys.argv[1]]).returncode)' "$call")" ;;
  esac
  tool_rule "a process whose first word is written to read as the tool's command line" "$out"

  # find ends in failure when a command it ran with + did. The shell find starts replaces itself
  # with the call: bash as sh does that unasked and dash does not, and a shell that stays is a
  # nearer process naming the tool's path behind an option, whose reason the refusal would give.
  : > "$CALLS"; out="$(through "$REPO" bash -c 'exec -a "$1" "$2" "$3" -exec sh -c "exec $4" sh {} +' forged "$runner" "$(command -v find)" "$path" "$call")"
  tool_rule "another program started under the interpreter's name" "$out" "is no interpreter"

  # Another script, and beside it a folder named so that the script's name, a space and the
  # tool's path together reach the tool through a link.
  case "$runner" in
    bash) printf '%s\n' "$call" > "$REPO/decoy" ;;
    *) printf 'import subprocess, sys\nsys.exit(subprocess.run(["sh", "%s"]).returncode)\n' "$WORK/call" > "$REPO/decoy" ;;
  esac
  mkdir -p "$REPO/decoy ${path%/*}"; ln -s "$REPO/$path" "$REPO/decoy $path"
  : > "$CALLS"; out="$(through "$REPO" "$runner" ./decoy "$path")"
  tool_rule "another script, with a folder named to make its words read as the tool's path" "$out" "also be read"
  rm -rf "$REPO/decoy" "$REPO/decoy ${path%%/*}"

  if [ "$runner" = bash ]; then
    printf 'unset BASH_ENV\n%s\nexit $?\n' "$call" > "$WORK/start-file"
    # shellcheck disable=SC2086
    : > "$CALLS"; out="$(through "$REPO" env BASH_ENV="$WORK/start-file" "$runner" "$path" $words)"
    tool_rule "a start file of the shell's that makes the call before the tool is read" "$out" "hold that file open"
  fi

  # ---- 5. the tool's call is still judged ----
  echo FAILURE > "$WORK/pr-rollup"
  typed_why="$(reason "$(gate block-red-merge.sh "$TWIN" "$call")")"
  if holds "$typed_why" "FAILURE"; then pass; else fail "control: $path: the typed refusal in the twin is not about the failed check, so the rows below compare with nothing: [$typed_why]"; fi
  # shellcheck disable=SC2086
  : > "$CALLS"; out="$(through "$REPO" "$runner" "$path" $words)"
  if holds "$out" "exit=0" || merged; then fail "$path: the tool merged a pull request whose checks failed: $out"; else pass; fi
  if [ -n "$typed_why" ] && holds "$out" "block-red-merge.sh" && holds "$out" "$typed_why"; then pass; else fail "$path: the tool's merge of a pull request whose checks failed is not refused in the red checks gate's own words [$typed_why]: $out"; fi
  if holds "$out" "$TOOL_RULE"; then fail "$path: the tool's merge of a red pull request was refused by the tool rule, not for its checks: $out"; else pass; fi
  echo SUCCESS > "$WORK/pr-rollup"

  # ---- 6. the reading of a process table ----
  [ "$caller_lib" -eq 1 ] || return 0
  # A process that stays in REPO, one that stays outside it, and one that has ended, to stand
  # above this one.
  (cd "$REPO" && exec sleep 600) & in_repo=$!
  (cd "$WORK" && exec sleep 600) & elsewhere=$!
  true & ended=$!; wait "$ended" 2>/dev/null
  HELD="$in_repo"
  table_row "$path" "an interpreter by name" 0 "$runner $path $words"
  table_row "$path" "an interpreter by its path" 0 "/usr/local/bin/$runner $REPO/$path $words"
  table_row "$path" "the tool with no words after it" 0 "$runner $path"
  table_row "$path" "a path that climbs out and back" 0 "$runner ../${REPO##*/}/$path $words"
  case "$runner" in
    python3)
      table_row "$path" "the interpreter as macOS names it" 0 "/opt/x/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python $path $words"
      table_row "$path" "an interpreter with its version" 0 "python3.12 $path $words" ;;
    *)
      table_row "$path" "another shell" 0 "zsh $path $words"
      table_row "$path" "sh by its path" 0 "/bin/sh $path $words" ;;
  esac
  table_row "$path" "a program that is no interpreter" 1 "find $path -exec gh pr merge 7 ;"
  table_row "$path" "a reader of the file" 1 "cat $path"
  table_row "$path" "another script, handed the tool's path" 1 "$runner ./other.sh $path"
  table_row "$path" "a name that only ends as the tool's does" 1 "$runner ${path%/*}/not-$base $words"
  table_row "$path" "behind an option" 3 "$runner -x $path $words" "first word"
  table_row "$path" "a command of the interpreter's own" 3 "$runner -c gh pr merge 7 $path" "first word"

  # What the line alone cannot show: where its first word ends, what program the process is,
  # and whether it is reading the file its words name.
  ROW_ARG0="$runner $path $words" table_row "$path" "a first word that is the whole of the tool's command line" 1 "$runner $path $words -c gh pr merge 7"
  ROW_ARG0="/opt/my tools/bin/$runner" ROW_EXE="/opt/my tools/bin/$runner" table_row "$path" "an interpreter under a folder named with a space" 0 "/opt/my tools/bin/$runner $path $words"
  ROW_ARG0="" table_row "$path" "a first word that cannot be read" 2 "$runner $path $words" "could not be read again"
  ROW_ARG0="node" table_row "$path" "a command line that is no longer the one listed" 2 "$runner $path $words" "changed while"
  ROW_EXE="/usr/bin/find" table_row "$path" "another program under the interpreter's name" 3 "$runner $path -exec gh pr merge 7 ;" "/usr/bin/find, is no interpreter"
  case "$runner" in
    python3)
      ROW_OPEN="" table_row "$path" "an interpreter that reads its script whole, holding no file open" 0 "$runner $path $words" ;;
    *)
      ROW_OPEN="" table_row "$path" "a shell that holds no file open" 3 "$runner $path $words" "hold that file open"
      ROW_OPEN="$REPO/package.json" table_row "$path" "a shell that holds another file open" 3 "$runner $path $words" "hold that file open"
      ROW_EXE="/usr/bin/dash" table_row "$path" "sh where the program behind it is dash" 0 "sh $path $words" ;;
  esac
  : > "$REPO/decoy"; mkdir -p "$REPO/decoy ${path%/*}"; ln -s "$REPO/$path" "$REPO/decoy $path"
  table_row "$path" "words that read as the tool and as another file" 3 "$runner ./decoy $path" "also be read"
  rm -rf "$REPO/decoy" "$REPO/decoy ${path%%/*}"
  table_row "$path" "more words than are read" 2 "$runner $path $(printf 'w %.0s' $(seq 1 300))" "more than"

  # Whatever the tool starts is the tool's call, so a process running the tool answers for the
  # call even when a nearer one names the tool and does not count, or cannot be read.
  (cd "$REPO" && exec sleep 600) & NEAR=$!
  ROW_NEAR="$runner -x $path $words" table_row "$path" "the tool running, and nearer a process naming it behind an option" 0 "$runner $path $words"
  ROW_NEAR="$runner $path $(printf 'w %.0s' $(seq 1 300))" table_row "$path" "the tool running, and nearer a process with more words than are read" 0 "$runner $path $words"
  kill "$NEAR" 2>/dev/null; wait "$NEAR" 2>/dev/null

  # An edited tool is not as committed, whatever filter git is told to hash it through.
  filter_on; printf '# a line the commit does not hold\n' >> "$REPO/$path"
  table_row "$path" "the tool edited, under a clean filter in the repository's config that drops the edit" 3 "$runner $path $words" "as committed at HEAD"
  filter_off
  if [ "$(GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=filter.mcdrop.clean GIT_CONFIG_VALUE_0="'$WORK/clean-filter'" GIT_CONFIG_KEY_1=core.attributesFile GIT_CONFIG_VALUE_1="$WORK/attributes" git -C "$REPO" hash-object -- "$path")" = "$(git -C "$REPO" rev-parse "HEAD:./$path")" ]; then pass; else fail "control: $path: the clean filter set through the environment does not make git hash the edited tool as committed, so the row below says nothing"; fi
  GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=filter.mcdrop.clean GIT_CONFIG_VALUE_0="'$WORK/clean-filter'" GIT_CONFIG_KEY_1=core.attributesFile GIT_CONFIG_VALUE_1="$WORK/attributes" \
    table_row "$path" "the tool edited, under a clean filter set through the caller's environment" 3 "$runner $path $words" "as committed at HEAD"
  # A git earlier on PATH that answers every question with the committed blob. It runs no git.
  mkdir -p "$WORK/$name-fakegit"
  printf '#!/bin/sh\necho %s\n' "$(git -C "$REPO" rev-parse "HEAD:./$path")" > "$WORK/$name-fakegit/git"
  chmod +x "$WORK/$name-fakegit/git"
  if [ "$(PATH="$WORK/$name-fakegit:$PATH" git hash-object -- "$path")" = "$(git -C "$REPO" rev-parse "HEAD:./$path")" ]; then pass; else fail "control: $path: the git put first on PATH does not answer with the committed blob, so the row below says nothing"; fi
  PATH="$WORK/$name-fakegit:$PATH" table_row "$path" "the tool edited, with a git first on PATH that answers with the committed blob" 3 "$runner $path $words" "as committed at HEAD"
  git -C "$REPO" checkout -q -- "$path"
  MC_GIT_DARWIN="$WORK/no-such-git" MC_GIT_OTHER="$WORK/no-such-git" table_row "$path" "the tool as committed, with no git at the fixed path" 2 "$runner $path $words" "no git"

  # A table that names one process twice, as a line written inside a command line would.
  got="$( mc__ps() { printf '%s %s the suite\n%s 1 cat x\n%s 1 %s %s\n' "$$" "$in_repo" "$in_repo" "$in_repo" "$runner" "$REPO/$path"; }
          mc_tool_caller "$REPO" "$path"; printf '%s\t%s' "$?" "$MC_WHY" )"
  if [ "${got%%$'\t'*}" = 2 ] && holds "$got" "twice"; then pass; else fail "$path: a process table that names one process twice was answered [$got], not 2 saying so"; fi

  # What cannot be compared with the commit is not the tool's own call either.
  got="$( MT_INTERPRETERS=""; mc_tool_caller "$REPO" "$path"; printf '%s\t%s' "$?" "$MC_WHY" )"
  if [ "${got%%$'\t'*}" = 2 ] && holds "$got" "not loaded"; then pass; else fail "$path: with no interpreters declared mc_tool_caller answered [$got], not 2 saying lib/merge-target.sh is not loaded"; fi
  keep_repo="$REPO"
  REPO="$WORK/$name-new"; git init -q "$REPO" 2>/dev/null; mkdir -p "$REPO/${path%/*}"; cp "$keep_repo/$path" "$REPO/$path"
  table_row "$path" "a repository with no commit" 2 "$runner $REPO/$path $words" "no commit could be read"
  REPO="$WORK/$name-shut"; git clone -q "$WORK/$name-seed" "$REPO" 2>/dev/null; chmod 000 "$REPO/$path"
  if [ -r "$REPO/$path" ]; then
    echo "SUITE-PART-UNMEASURED the row of $path as a file git cannot read: this user reads a file of mode 000"
  else
    table_row "$path" "a file git cannot read" 2 "$runner $REPO/$path $words" "could not read that file"  # row-may-skip: root reads a file of mode 000, so there the branch above runs instead
  fi
  chmod 644 "$REPO/$path"
  REPO="$keep_repo"
  HELD="$elsewhere"
  table_row "$path" "the tool's relative path, from a process in another folder" 1 "$runner $path $words"
  table_row "$path" "the tool's full path, from a process in another folder" 0 "$runner $REPO/$path $words"
  HELD="$ended"
  table_row "$path" "the tool's relative path, from a process whose folder cannot be read" 2 "$runner $path $words" "folder"
  kill "$in_repo" "$elsewhere" 2>/dev/null; wait "$in_repo" "$elsewhere" 2>/dev/null

  got="$( mc_tool_caller "$REPO" "$path"; printf '%s' "$?" )"
  if [ "$got" = 1 ]; then pass; else fail "$path: mc_tool_caller answered $got, not 1, asked by this suite, which no run of the tool started"; fi
  got="$( mc__ps() { return 1; }; mc_tool_caller "$REPO" "$path"; printf '%s\t%s' "$?" "$MC_WHY" )"
  if [ "${got%%$'\t'*}" = 2 ] && holds "$got" "could not be listed"; then pass; else fail "$path: with no process table mc_tool_caller answered [$got], not 2 saying the processes could not be listed"; fi
  got="$( mc__ps() { printf '1 0 launchd\n'; }; mc_tool_caller "$REPO" "$path"; printf '%s\t%s' "$?" "$MC_WHY" )"
  if [ "${got%%$'\t'*}" = 2 ]; then pass; else fail "$path: with a process table that does not hold this process mc_tool_caller answered [$got], not 2"; fi
  got="$( mc_tool_caller "$TWIN" "$path"; printf '%s' "$?" )"
  if [ "$got" = 1 ]; then pass; else fail "$path: mc_tool_caller answered $got, not 1, about a folder that does not hold the tool"; fi
}

# Every pinned tool the declaration names has its rows, and one this suite holds no stand in for
# is a failure: a tool nobody ran here is a tool no gate was asked about.
tool_n=0
for row in "${MT_MERGE_TOOLS[@]}"; do
  rest="${row#*|}"; rest="${rest#*|}"
  [ "${rest%%|*}" = pinned ] || continue
  tool_n=$((tool_n + 1))
  if write_tool "${row%%|*}" >/dev/null; then
    tool_rows "tool$tool_n" "${row%%|*}"
  else
    fail "MT_MERGE_TOOLS declares the pinned tool ${row%%|*}, and this suite holds no stand in for it (write_tool), so no merge gate was asked about the call it makes"
  fi
done
if [ "$tool_n" -ge 1 ]; then pass; else fail "control: MT_MERGE_TOOLS names no pinned tool, so this suite asked nothing"; fi

# A path under a folder whose name holds a space, which a process table writes with nothing
# around it.
if [ "$caller_lib" -eq 1 ]; then
  echo "merge-tool-caller: a checkout whose path holds a space"
  mkdir -p "$WORK/two words"
  git clone -q "$WORK/tool1-seed" "$WORK/two words/repo" 2>/dev/null
  REPO="$WORK/two words/repo"; spath="$(mt_pinned_tool "$REPO")"
  (cd "$WORK" && exec sleep 600) & HELD=$!
  if [ -n "$spath" ]; then
    table_row "$spath" "run by its full path under a folder named with a space" 0 "$(tool_runner "$spath") $REPO/$spath 7"
  else
    fail "control: the checkout under a folder named with a space carries no pinned tool, so its row asked nothing"
  fi
  kill "$HELD" 2>/dev/null; wait "$HELD" 2>/dev/null
fi

# What the gates keep (the lessons review's record of this head) stayed in the scratch home.
if [ -d "$WORK/home/.claude/state" ]; then pass; else fail "control: the scratch home holds no state folder, so the gates kept their records somewhere else"; fi

mpr_harness_result
