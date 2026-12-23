#!/usr/bin/env bash
#
# merge-push-route-harness.sh: the one world the suites of a push that lands another branch on the
# default branch run in (claude-config#3772).
#
# test-merge-push-route.sh held every case of this reading, 3,769 checks, until on 2026-12-04 it took
# 752 s on GitHub's runners (725 s on this Mac), past the 600 s line the suite cost guard draws at
# half of run-all-tests.sh's 1,200 second wall limit (claude-config#3575, L315). Its sections are now
# six suites, dealt by their measured cost: test-merge-push-route.sh itself (the reader's answers),
# -gates and -gates-front (the rows of every merge gate the hooks block registers, -gates-front
# dealt again into -gates-front, -gates-pipe and -gates-undone in claude-config#5662), and -zsh,
# -zsh-gates and -zsh-gates-push (a word only zsh reads in front of a command; the last two hand
# every merge gate each form of it). Every check is as it was, and a comment saying "above" or
# "below" means in whichever of the six holds it. The world they all run in, the throwaway
# repositories and script files and the gates' stand ins, is lib/merge-push-route-harness.sh.
#
# Sourced, never run, after the suite has armed its own deadline (lib/suite-deadline.sh) and set
# HOOK_DIR to the hooks folder. Sourcing it sets WORK, a throwaway folder removed when the suite
# exits, with this Mac's git settings shut out and the refused sign in ledger kept inside it;
# lib/merge-target.sh, the reader under test; the passed and failed counters with pass, fail and
# holds; the stand in remote with main at one commit, and fresh and commit; the row helpers lands,
# nomerge, front, rtk_unread, script, in_script and nopy_answer; and the words TYPE_IT, UNPLACED,
# COPROC_WORDS and FRONT_WORDS. Each mpr_make_, mpr_write_ or other stage function below is the lines of
# test-merge-push-route.sh that made one repository or set of script files, moved here unchanged:
# that suite calls each where its lines stood, between the rows that read the state before and
# after it, and mpr_world calls them all in that order, so a suite whose rows came after all of
# them reads the world those rows always read. mpr_gates makes what a gate is run through: the
# stand in gh, a scratch home, gate, gate_bare, refused, as_merge and merge_gates, the merge gates
# listed from the hooks block. mpr_zsh_words, mpr_zsh_forms and mpr_write_quiet_script are lines
# of test-merge-push-route-zsh.sh, for it, -zsh-gates and -zsh-gates-push. Bodies are not indented, which keeps each
# heredoc's end marker at the left margin, where bash looks for it.
#
# USE, in a suite:
#
#   HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   . "$HOOK_DIR/lib/merge-push-route-harness.sh" || { ...refuse to run... }
#   mpr_world; mpr_gates
#   out="$(gate "$h" "$FEAT" 'git push origin HEAD:main')"
#   mpr_harness_result   # last: the totals and the SUITE-RESULT line, returning 1 on a failure
#
# A row line, a line of the suite's own file that calls pass, a row helper of this file or a
# function of the suite's own that a check ran inside, must run at least once: mpr_harness_result
# fails naming each that no check came from, and a suite that ends with success before it fails
# the same way (claude-config#5120). A row bash could not run counts nothing, so without this the
# suite read green. A row that legitimately does not run on some machine carries
# "# row-may-skip: <why>" at the end of its line.

# The files this one sources are named from its own folder, set plainly here, because a reader
# that follows this file on its own (the Slack drafts gate does, before a suite is run) can name
# them only from a value set in it. HOOK_DIR stays the suite's, so the suite's own sources keep a
# value that reader can work out.
MPR_LIB="${BASH_SOURCE[0]%/*}"; [ "$MPR_LIB" != "${BASH_SOURCE[0]}" ] || MPR_LIB=.; MPR_LIB="$(cd "${MPR_LIB:-/}" && pwd)"
# The suite's own file, as bash names it in BASH_SOURCE, and where to read it from once the suite
# may have moved to another folder.
MPR_SUITE_SRC="${BASH_SOURCE[${#BASH_SOURCE[@]}-1]}"
case "$MPR_SUITE_SRC" in
  /*) MPR_SUITE_FILE="$MPR_SUITE_SRC" ;;
  "") MPR_SUITE_FILE="" ;;
  *) MPR_SUITE_FILE="$PWD/$MPR_SUITE_SRC" ;;
esac
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-push.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
MPR_RESULT_DONE=0
# A suite that ends with success before mpr_harness_result has rows that never ran, and says
# nothing of them, so it ends failing and naming them. One that ends failing keeps its own code.
mpr__exit() {
  local rc=$?
  if [ "$rc" -eq 0 ] && [ "$MPR_RESULT_DONE" != 1 ]; then
    local before="$failed"
    echo "  FAIL: $(basename "$MPR_SUITE_SRC") ended with success before mpr_harness_result, so the row lines it had not reached never ran"
    mpr__unrun_rows
    [ "$failed" -ne "$before" ] || failed=$((failed + 1))
    echo "  $passed passed, $failed failed"
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
    rc=1
  fi
  rm -rf "$WORK"
  exit "$rc"
}
trap mpr__exit EXIT
# The refused sign ins a gate could record are this suite's own, never this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/ledger"
# This Mac's git settings and hooks are not the suite's.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=suite GIT_AUTHOR_EMAIL=suite@example.invalid GIT_COMMITTER_NAME=suite GIT_COMMITTER_EMAIL=suite@example.invalid
# shellcheck source=lib/merge-target.sh
. "$MPR_LIB/merge-target.sh"

passed=0
failed=0
# Every line of the suite's own file on the call stack of a check, and every function of the
# suite's own a check ran inside, each once between spaces. A row line is one of the suite's lines
# that calls pass or a row helper; mpr_harness_result fails on each that is not here
# (claude-config#5120). A check in a subshell is lost with its count, so its line reads as unrun.
MPR_RAN=" "
MPR_ROW_FUNCS=" "
# The row helpers below, by name, kept here so no command line of this file names them as words.
MPR_ROW_HELPERS="pass lands nomerge front rtk_unread in_script"
mpr__note_row() {
  local j=1 n=${#BASH_SOURCE[@]} l
  while [ "$j" -lt "$n" ]; do
    if [ "${BASH_SOURCE[$j]}" = "$MPR_SUITE_SRC" ]; then
      l="${BASH_LINENO[$((j - 1))]}"
      case "$MPR_RAN" in *" $l "*) ;; *) MPR_RAN="$MPR_RAN$l " ;; esac
      if [ "${FUNCNAME[$j]}" != main ]; then
        case "$MPR_ROW_FUNCS" in *" ${FUNCNAME[$j]} "*) ;; *) MPR_ROW_FUNCS="$MPR_ROW_FUNCS${FUNCNAME[$j]} " ;; esac
      fi
    fi
    j=$((j + 1))
  done
}
fail() { mpr__note_row; echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { mpr__note_row; passed=$((passed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

# A repository whose remote holds main at one commit, with origin/HEAD naming it.
git init -q --bare -b main "$WORK/remote.git"
fresh() {  # $1 = the folder's name ; a clone standing on main, level with the remote
  git clone -q "$WORK/remote.git" "$WORK/$1" 2>/dev/null
  git -C "$WORK/$1" remote set-head origin main >/dev/null 2>&1
}
commit() {  # $1 = repository, $2 = a file's name
  printf '%s\n' "$2" > "$1/$2"
  git -C "$1" add "$2" && git -C "$1" commit -q -m "add $2"
}
git clone -q "$WORK/remote.git" "$WORK/seed" 2>/dev/null
git -C "$WORK/seed" checkout -q -b main 2>/dev/null
commit "$WORK/seed" base.txt
git -C "$WORK/seed" push -q origin main 2>/dev/null

# Lands another branch: a merge to both questions, untold, with a sentence naming the default branch.
lands() {  # $1 = repository, $2 = command, $3 = a word the sentence must hold, $4 = what, $5 = session directory
  local dir="${5:-$1}"
  if ! mt_is_pr_merge "$2" "$dir"; then fail "$4: mt_is_pr_merge did not read it as a merge: $2"; return; fi
  if ! mt_runs_merge "$2" "$dir"; then fail "$4: mt_runs_merge did not read it as a merge: $2"; return; fi
  if ! mt_api_merge_untold "$2"; then fail "$4: mt_api_merge_untold let it through as a merge it can name: $2"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$4: the route was [$MT_API_ROUTE], not untold: $2"; return; fi
  if ! holds "$MT_API_WHY" "the default branch"; then fail "$4: the sentence does not name the push route: $MT_API_WHY"; return; fi
  if holds "$MT_API_WHY" "$3"; then pass; else fail "$4: the sentence does not say [$3]: $MT_API_WHY"; fi
}
# No merge at all.
nomerge() {  # $1 = repository, $2 = command, $3 = what, $4 = session directory
  local dir="${4:-$1}"
  if mt_is_pr_merge "$2" "$dir" || mt_runs_merge "$2" "$dir"; then fail "$3: read as a merge ($MT_ROUTE_WHY): $2"; return; fi
  if mt_api_merge_untold "$2"; then fail "$3: refused as a merge nothing can name ($MT_API_WHY): $2"; else pass; fi
}
# Refused for what stands in front of a push that can reach the default branch, or runs beside it:
# a merge nothing can name, in the words that say what to type instead.
TYPE_IT='Run what stands in front of the push as a command of its own first, then the push as a command of its own'
front() {  # $1 = repository, $2 = command, $3 = what, $4 = session directory
  lands "$1" "$2" "$TYPE_IT" "$3" "${4:-}"
}

# The rows of an option of rtk's the reading does not know, in front of a push.
rtk_unread() {  # $1 = repository, $2 = command, $3 = what
  if ! mt_is_pr_merge "$2" "$1"; then fail "$3: mt_is_pr_merge did not refuse it: $2"; return; fi
  if ! mt_api_merge_untold "$2"; then fail "$3: mt_api_merge_untold let it through: $2"; return; fi
  if holds "$MT_API_WHY" "an option of rtk's"; then pass; else fail "$3: the sentence does not name rtk's option: $MT_API_WHY"; fi
}
# A script file written and made runnable, and the rows of a push read inside one.
script() {  # $1 = the file, stdin = its text
  cat > "$1"; chmod +x "$1"
}
in_script() {  # the arguments of lands ; the same, and the sentence names the script file
  MT_API_WHY=""
  lands "$@"
  holds "$MT_API_WHY" "script file" && pass || fail "$4: the sentence does not name the script file: $MT_API_WHY"
}
UNPLACED='no push of the script can be placed'
# With no python3 a command of plain text has its push found by the crude cut at every separator,
# and its words are read as they are with one. Any other that can run git is refused unread.
nopy_answer() {  # $1 = repository, $2 = command ; prints "untold <the sentence>" or "passed"
  ( cd "$1" && PATH="$NOPY" "$NOPY/bash" -c '. "$1"
    if mt_is_pr_merge "$2" "$3" && mt_runs_merge "$2" "$3" && mt_api_merge_untold "$2" && [ "$MT_API_ROUTE" = untold ]; then
      printf "untold %s" "$MT_API_WHY"
    else printf passed; fi' _ "$MPR_LIB/merge-target.sh" "$2" "$1" 2>&1 )
}

# Each word the shell lets stand in front of a command, with @X@ where the command goes. Both
# questions every gate asks must read the merge and the push to the default branch behind each one.
# coproc starts its command beside the shell, and bash reads a name between it and a compound.
COPROC_WORDS='coproc @X@
coproc { @X@; }
coproc P { @X@; }
coproc ( @X@ )
coproc P ( @X@ )
coproc P ( true; @X@ )
coproc P if true; then @X@; fi
time coproc @X@
! coproc @X@
{ coproc @X@; }
true && coproc @X@
coproc nohup @X@
bash -c '"'"'coproc @X@'"'"'
bash -c '"'"'coproc P { @X@; }'"'"''
FRONT_WORDS="$COPROC_WORDS"'
time @X@
time -p @X@
! @X@
exec @X@
command @X@
nohup @X@
env @X@
nice -n 5 @X@
{ @X@; }
( @X@ )
if true; then @X@; fi
if @X@; then true; fi
while @X@; do break; done
until @X@; do break; done
for i in 1; do @X@; done
case x in x) @X@ ;; esac
function f { @X@; }; f
f() { @X@; }; f
bash -c '"'"'time @X@'"'"''

# FEAT: a branch named feature with a commit main lacks.
mpr_make_feat() {
FEAT="$WORK/feat"; fresh feat
git -C "$FEAT" checkout -q -b feature
commit "$FEAT" feature.txt
}
# DET: a detached checkout with a commit main lacks.
mpr_make_det() {
DET="$WORK/det"; fresh det
commit "$DET" loose.txt
git -C "$DET" checkout -q --detach
}
# LEVEL: a branch level with the remote's main.
mpr_make_level() {
LEVEL="$WORK/level"; fresh level
git -C "$LEVEL" checkout -q -b idle
}
# OWN: main with a commit of its own.
mpr_make_own() {
OWN="$WORK/own"; fresh own
commit "$OWN" own.txt
}
# A branch standing on OWN's newest commit.
mpr_stand_branch_on_own() {
git -C "$OWN" branch standing
}
# MERGED: main beside a branch named topic.
mpr_make_merged() {
MERGED="$WORK/merged"; fresh merged
git -C "$MERGED" checkout -q -b topic
commit "$MERGED" topic.txt
git -C "$MERGED" checkout -q main
}
# Topic merged into MERGED's main by a merge commit.
mpr_land_topic_in_merged() {
git -C "$MERGED" merge -q --no-ff -m "land topic" topic
}
# FF: main fast forwarded to a branch the remote holds.
mpr_make_ff() {
FF="$WORK/ff"; fresh ff
git -C "$FF" checkout -q -b pushed
commit "$FF" pushed.txt
git -C "$FF" push -q origin pushed 2>/dev/null
git -C "$FF" checkout -q main
git -C "$FF" merge -q --ff-only pushed
git -C "$FF" branch -q -D pushed
}
# TOPIC, RB and FB: the remote's topic and level, RB on main, FB on its branch.
mpr_make_moved() {
TOPIC="$WORK/topic"; fresh topic
git -C "$TOPIC" checkout -q -b topic
commit "$TOPIC" topic-work.txt
git -C "$TOPIC" push -q origin topic 2>/dev/null
git -C "$TOPIC" push -q origin origin/main:refs/heads/level 2>/dev/null
RB="$WORK/rb"; fresh rb
git -C "$RB" checkout -q -b feature
commit "$RB" rb-feature.txt
git -C "$RB" checkout -q main
FB="$WORK/fb"; fresh fb
git -C "$FB" checkout -q -b feature
commit "$FB" fb-feature.txt
}
# A folder that is no repository.
mpr_make_norepo() {
mkdir -p "$WORK/norepo"
}
# UP: a clone whose one remote is named upstream.
mpr_make_up() {
git clone -q "$WORK/remote.git" "$WORK/up" 2>/dev/null
git -C "$WORK/up" remote rename origin upstream >/dev/null 2>&1
git -C "$WORK/up" remote set-head upstream main >/dev/null 2>&1
UP="$WORK/up"
git -C "$UP" checkout -q -b feature
commit "$UP" up-feature.txt
}
# UP's upstream/HEAD taken away.
mpr_drop_up_head() {
git -C "$UP" remote set-head upstream -d >/dev/null 2>&1
}
# A second remote, fork, on UP.
mpr_add_fork_to_up() {
git -C "$UP" remote add fork "$WORK/remote.git" >/dev/null 2>&1
git -C "$UP" fetch -q fork 2>/dev/null
}
# TWO: main level with a second remote's main.
mpr_make_two() {
git init -q --bare -b main "$WORK/other.git"
git clone -q "$WORK/remote.git" "$WORK/oseed" 2>/dev/null
commit "$WORK/oseed" theirs.txt
git -C "$WORK/oseed" push -q "$WORK/other.git" HEAD:main 2>/dev/null
TWO="$WORK/two"; fresh two
git -C "$TWO" remote add upstream "$WORK/other.git" >/dev/null 2>&1
git -C "$TWO" fetch -q upstream 2>/dev/null
git -C "$TWO" merge -q --ff-only upstream/main >/dev/null 2>&1
}
# The script files that push, in FEAT, RB, FB, OWN and the work folder.
mpr_write_scripts() {
script "$FEAT/pushmain.sh" <<'EOF'
#!/usr/bin/env bash
echo landing
git push origin HEAD:main
EOF
script "$FEAT/pushown.sh" <<'EOF'
#!/usr/bin/env bash
git push -u origin HEAD
git push origin feature
EOF
script "$FEAT/pushvar.sh" <<'EOF'
B=main
git push origin HEAD:$B
EOF
script "$FEAT/pushtalk.sh" <<'EOF'
# git push origin HEAD:main comes later
echo "then run git push origin HEAD:main"
EOF
script "$FEAT/outer-push.sh" <<'EOF'
echo first
./pushmain.sh
EOF
script "$FEAT/pushdir.sh" <<EOF
GIT_DIR=$OWN/.git git push origin HEAD:main
EOF
script "$WORK/into-feat.sh" <<'EOF'
cd feat
git push origin HEAD:main
EOF
script "$WORK/aside.sh" <<'EOF'
(cd feat && git status)
git push origin HEAD:main
EOF
script "$RB/switch-push.sh" <<'EOF'
git checkout feature
git push origin HEAD:main
EOF
script "$FB/merge-push.sh" <<'EOF'
git switch main
git merge feature
git push
EOF
script "$OWN/pushmain.sh" <<'EOF'
git push origin main
EOF
}
# The scripts whose push cannot be placed.
mpr_write_unplaced_scripts() {
script "$FEAT/cdpush.sh" <<'EOF'
#!/usr/bin/env bash
cd "$(git rev-parse --show-toplevel)" && git push origin HEAD
EOF
script "$FEAT/push-cd-push.sh" <<'EOF'
git push origin feature:main
cd ..
git push origin x
EOF
script "$FEAT/cd-gone-push.sh" <<EOF
cd $WORK/no-such-folder
git push origin feature:main
EOF
script "$FEAT/push-gone-push.sh" <<EOF
git push origin feature:main
cd $WORK/no-such-folder && git push origin x
EOF
script "$FEAT/push-norepo-push.sh" <<EOF
git push origin feature:main
cd $WORK && git push origin x
EOF
script "$FEAT/push-dashc-gone.sh" <<EOF
git push origin feature:main
git -C $WORK/no-such-folder push origin x
EOF
script "$FEAT/cd-var-push.sh" <<'EOF'
D=.
cd "$D"
git push origin feature:main
EOF
script "$FEAT/cd-out-push.sh" <<'EOF'
cd ..
git push origin feature:main
EOF
script "$FEAT/pushd-push.sh" <<'EOF'
pushd .. >/dev/null
popd >/dev/null
git push origin feature:main
EOF
script "$FEAT/cd-nopush.sh" <<'EOF'
cd ..
echo done
EOF
script "$FEAT/cd-back-push.sh" <<'EOF'
cd ..
cd feat
git push origin feature
EOF
}
# The scripts whose lines hold substitutions.
mpr_write_answer_scripts() {
script "$FEAT/pushamong.sh" <<'EOF'
out="$(answer "$gate" "git push origin topic-1")"
out="$(answer "$gate" 'git push origin HEAD:main')"
kept="$(git push origin HEAD:main 2>&1)"
out="$(answer "$gate" "git push origin topic-2")"
EOF
script "$FEAT/pushafter.sh" <<'EOF'
out="$(answer "$gate" "git push origin topic-1")"
out="$(answer "$gate" 'git push origin topic-2')"
git push origin HEAD:main
EOF
script "$FEAT/pushwritten.sh" <<'EOF'
out="$(answer "$gate" 'git push origin HEAD:main')"
out="$(answer "$gate" "git push origin HEAD:main")"
git push origin feature
EOF
}
# RB's script that pushes HEAD to main.
mpr_write_rb_script() {
script "$RB/pushmain.sh" <<'EOF'
git push origin HEAD:main
EOF
}
# OWN's scripts behind a checkout, a status and a move.
mpr_write_own_scripts() {
script "$OWN/push-after.sh" <<'EOF'
git checkout main
git push origin main
EOF
script "$OWN/push-bare.sh" <<'EOF'
git status
git push origin main
EOF
script "$OWN/move.sh" <<'EOF'
git branch -f main feature
EOF
cp "$OWN/move.sh" "$RB/move.sh"
}
# NOPY: a folder of tools with no python3 among them.
mpr_make_nopy() {
NOPY="$WORK/nopy"; mkdir -p "$NOPY"
for t in bash sh git grep sed awk tr cat cut head wc dirname basename env uname mkdir mv rm paste; do
  p="$(command -v "$t" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$NOPY/$t" 2>/dev/null
done
}

# The world as every row of test-merge-push-route.sh leaves it, for a suite whose rows came after.
mpr_world() {
mpr_make_feat
mpr_make_det
mpr_make_level
mpr_make_own
mpr_stand_branch_on_own
mpr_make_merged
mpr_land_topic_in_merged
mpr_make_ff
mpr_make_moved
mpr_make_norepo
mpr_make_up
mpr_drop_up_head
mpr_add_fork_to_up
mpr_make_two
mpr_write_scripts
mpr_write_unplaced_scripts
mpr_write_answer_scripts
mpr_write_rb_script
mpr_write_own_scripts
mpr_make_nopy
}

# What every merge gate is run through, for the suites that hand the gates a hook payload.
mpr_gates() {
mkdir -p "$WORK/bin" "$WORK/home"
cat > "$WORK/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view"*) printf '%s\n' '{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}' ;;
esac
EOF
chmod +x "$WORK/bin/gh"
export BRM_SLEEP=true BRM_READ_BUDGET_SECONDS=3600
json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.buffer.read().decode("utf-8", "replace")))'; }
gate() {  # $1 = the gate's file, $2 = repository, $3 = command ; prints its output, then a line with its exit code
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$3")" "$(json "$2")" \
    | (cd "$2" && HOME="$WORK/home" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
gate_bare() {  # $1 = the gate's file, $2 = repository, $3 = command ; the same with no cwd in the payload
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(json "$3")" \
    | (cd "$2" && HOME="$WORK/home" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || holds "$1" "exit=2"; }
# The changelog gate asks for this Mac's dev update registry before it asks which pull request a
# merge names, and the scratch home holds none, so its refusal of a merge is the registry's. It is
# a refusal only a merge reaches, as the push of a branch to its own name shows on the row after.
as_merge() { refused "$1" && { holds "$1" "the default branch" || holds "$1" "dev update registry"; }; }

# Listed from the hooks block, never by hand (L96): every hook on Bash that asks the reader whether
# the command merges. The list is lib/merge-gates.sh's, the one the guard on gh asks the gates
# from, so a suite here and that guard cannot come to hold different gates. A library that did not
# load leaves the list empty, and a suite looping over an empty list asks its rows of no gate, so
# that is a failure here and not left to each suite's own control.
. "$MPR_LIB/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
merge_gates=""
# shellcheck source=lib/merge-gates.sh
if { . "$MPR_LIB/merge-gates.sh" 2>/dev/null && declare -F mg_gate_files >/dev/null; }; then
  merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
else
  fail "lib/merge-gates.sh did not load, so no merge gate is listed and every row asked of each gate was asked of none"
fi
}

# What the suites of a word only zsh reads in front of a command ask with, moved unchanged from
# test-merge-push-route-zsh.sh, which calls each where its lines stood: the reader asked through
# zsh-words.py and ZSH_MODIFIERS, the reader's own list of zsh's precommand modifiers.
mpr_zsh_words() {
cat > "$WORK/zsh-words.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
if sys.argv[2] == "past":
    sw.COPROC_PAST = True
if sys.argv[2] == "names":
    sw.MODIFIERS_NAME = True
spec.loader.exec_module(sw)
if sys.argv[3:] == ["modifiers"]:
    print("\n".join(sw.ZSH_MODIFIERS))
elif sys.argv[3:] == ["in-shell"]:
    print(" ".join("%s:%s" % (w, "moves" if sw.cd_target(w + " cd /x") == "/x" else "stays") for w in sorted(sw.ZSH_MODIFIERS)),
          sorted(set(sw.ZSH_IN_SHELL) - set(sw.ZSH_MODIFIERS)))
elif sys.argv[3:] == ["untold"]:
    print([t for _, t, _, _, _ in sw.every_command('repeat $[ "1 " ] echo "a b"')][1:],
          sw.wrapped('repeat $[ "1 " ] echo "a b"')[1:] == (None, sw.WHY_QUOTE),
          [[d for d, t, _, _, _ in sw.every_command(c + "; ls", "/own") if t == " ls"]
           for c in ('repeat $[ 1 + "0" ] cd /x', 'repeat $[ 1 + "0" ] echo cd /x /y', 'timeout $[ 60 + "0" ] cd /x',
                     'repeat $[ 1 ] cd /x')])
else:
    print([sw.command_rest(t)[0] for t in ("noglob gh pr merge 7", "repeat 2 git push", "for x (1) gh pr view 7", "- ./ship.sh")],
          [sw.cd_target(t) for t in ("noglob cd /x", "builtin cd /x", "repeat 2 cd /x", "for d (1) cd /x", "command cd /x", "exec cd /x")],
          [t for _, t in sw.commands("{ true } always { git status }")],
          sorted(set(sw.RUNNERS) & {"noglob", "nocorrect", "builtin", "-", "repeat"}))
PY
ZSH_MODIFIERS="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" name modifiers 2>/dev/null)"
}
# ZSH_FORMS, each modifier and each kind of short form with @X@ where the command goes, the merging
# script ship.sh, and CURL_MERGE. It reads ZSH_MODIFIERS, so it runs after mpr_zsh_words.
mpr_zsh_forms() {
ZSH_FORMS="$(while IFS= read -r w; do [ -z "$w" ] || printf '%s @X@\n' "$w"; done <<< "$ZSH_MODIFIERS")"'
"noglob" @X@
repeat 1 ( @X@ )
for x (1) ( @X@ )
if [[ -n x ]] ( @X@ )
repeat 1 @X@
repeat $(( 1 )) @X@
repeat $( echo 1 ) @X@
repeat `echo 1` @X@
repeat $[ 1 ] @X@
repeat "$( echo "1 " )" @X@
timeout $(( 60 )) @X@
for x (1) @X@
if [[ -n x ]] @X@
function { @X@ }
() { @X@ }
{ true } always { @X@ }
case x { x) @X@ ;; }'
script "$FEAT/ship.sh" <<'EOF'
#!/usr/bin/env bash
gh pr merge 7 --squash
EOF
CURL_MERGE='curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge'
}
# quiet.sh, a script in OWN that merges nothing.
mpr_write_quiet_script() {
script "$OWN/quiet.sh" <<'EOF'
#!/usr/bin/env bash
echo nothing lands
EOF
}

# The row lines of the suite's own file, one to a line as "first last text": a code line where pass,
# a row helper of this file, or a function of the suite's own that a check ran inside stands as a
# command, read on its code alone (no quoted text, comment or heredoc body), with the lines a
# trailing backslash or an open quote joins to it. Which lines are code is lib/shell_code_lines.py's
# answer, the one reader of shell quoting and heredocs (claude-config#2080). A line holding only
# fail is no row: it is the branch a check takes when it fails. A line marked
# "# row-may-skip: <why>" is left out, for a row that does not run on some machine. "ERROR" first
# says the file cannot be read that way: the reader did not load, or a heredoc it cannot vouch for.
mpr__row_lines() {  # $1 = the suite's file, $2 = the row helpers' names, space separated
python3 -B -c '
import re
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import shell_code_lines as scl
if scl.READER_ERROR is not None:
    print("ERROR lib/shell_code_lines.py could not load lib/shell-words.py (%s)" % scl.READER_ERROR)
    sys.exit(0)
with open(sys.argv[2], encoding="utf-8", errors="replace") as f:
    text = f.read()
for opened, why in scl.unsure_heredocs(text):
    print("ERROR the heredoc opened at line %d cannot be read: %s" % (opened, why))
names = "|".join(re.escape(n) for n in sys.argv[3].split())
post = r"(?=[^A-Za-z0-9_(=:./-]|$)"
# Names set in front of the command, as in X=1 pass: their quoted values are already left out.
sets = r"(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*"
row = re.compile(r"(?:^|[;&|({!)])\s*" + sets + "(?:" + names + ")" + post
                 + r"|(?:^|[;&|({!)\s])(?:then|do|else|elif|if|while|until|time)\s+" + sets + "(?:" + names + ")" + post)
marker = re.compile(r"#\s*row-may-skip:\s*\S")
group = None
def finish():
    if group and row.search(group["bare"]) and not group["marked"]:
        print(group["first"], group["last"], group["shown"][:120])
joins = False
for n, line, kind, bare, _ in scl.read_lines(text):
    if group and (kind == "quoted" or joins):
        group["last"] = n
        group["bare"] += " " + bare
        group["marked"] = group["marked"] or bool(marker.search(line))
    else:
        finish()
        group = None
        if kind == "code":
            group = {"first": n, "last": n, "bare": bare, "shown": line.strip(), "marked": bool(marker.search(line))}
    tail = len(line) - len(line.rstrip("\\"))
    joins = kind in ("code", "quoted") and tail % 2 == 1 and not line.lstrip().startswith("#")
finish()
' "$MPR_LIB" "$1" "$2"
}
# Each row line of the suite's own file that no check ran from, as a failure naming it.
mpr__unrun_rows() {
  local rows first last text l ran me
  me="$(basename "$MPR_SUITE_SRC")"
  if [ -z "$MPR_SUITE_FILE" ] || [ ! -r "$MPR_SUITE_FILE" ]; then
    echo "  FAIL: the suite's own file [$MPR_SUITE_SRC] cannot be read, so no row line of it can be shown to have run"
    failed=$((failed + 1)); return
  fi
  if ! rows="$(mpr__row_lines "$MPR_SUITE_FILE" "$MPR_ROW_HELPERS $MPR_ROW_FUNCS")"; then
    echo "  FAIL: $me: its row lines could not be listed (python3 and lib/shell_code_lines.py read them), so none of them can be shown to have run"
    failed=$((failed + 1)); return
  fi
  while IFS=' ' read -r first last text; do
    [ -n "$first" ] || continue
    if [ "$first" = ERROR ]; then
      echo "  FAIL: $me: $last $text, so its row lines cannot be listed"; failed=$((failed + 1)); continue
    fi
    ran=no; l="$first"
    while [ "$l" -le "$last" ]; do
      case "$MPR_RAN" in *" $l "*) ran=yes; break ;; esac
      l=$((l + 1))
    done
    [ "$ran" = yes ] || { echo "  FAIL: $me: row line $first never ran: $text"; failed=$((failed + 1)); }
  done <<< "$rows"
}

# The totals and the agreed result line run-all-tests.sh reads, returning 1 when anything failed,
# so a suite whose last command this is exits as it should. A row line of the suite's own file
# that never ran is a failure, named.
mpr_harness_result() {
MPR_RESULT_DONE=1
mpr__unrun_rows
echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
}
