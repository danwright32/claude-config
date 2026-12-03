#!/usr/bin/env bash
#
# broken-readings-fixture.sh: the states a push gate's suite puts lib/two-base-readings.sh in to
# show that the gate refuses a push, naming the file, when it cannot load the whole of it
# (claude-config#3906).
#
# Sourced by test suites only. No hook uses it.
#
#   brf_copy <hooks dir> <the hook's file name> <state> <into>
#       makes <into>/<state>/ holding a copy of the hook beside a lib folder that links every
#       library of <hooks dir> but lib/two-base-readings.sh, which is put in the state, and prints
#       the copy's path. Returns 1 when the state could not be made, and 3 when this machine
#       cannot hold it (root reads a file that gives nobody permission), so a suite says the state
#       was not measured and never passes a row on a file that loaded.
#     whole       the file itself: the control, where the copy answers as the hook does
#     missing     no file
#     unreadable  the file, with no permission to read it
#     empty       a file of no bytes
#     hollow      a file that loads and defines another function
#     cut-mid     the file cut inside ps_base_readings, which does not parse
#     syntax      the file with a function that does not parse added at its end, so every function
#                 of the file is defined by the time the load fails
#     cut-after   the file cut where ps_base_readings ends, which loads and lacks what follows it
#     scope-empty no file, beside a lib/push-scope.sh of no bytes, which loads and defines nothing,
#                 so the hook has nothing to read a command with
#
#   BRF_BROKEN : every state of the file alone but whole, for a suite to loop over.
#
#   brf_calls <the hook copy> <its state> <a folder to work in> <the name of the gate's override>
#       hands the copy calls that hold the word push and prints a line for each, a verdict and
#       what the call is with a tab between. The verdict is "ok" where the copy answered as the
#       gate does with the file whole, taking for a push only what is one (a command of one line
#       that is no push passes with nothing said, a push in another spelling is refused, naming
#       the file, and a push ps_is_git_push does not read as one passes, as it does whole) and
#       for its override only one the command itself carries (in the description
#       alone, or another gate's, the push is refused), and "bad", with what the copy did, where
#       it did not. A command of more than one line is held to its text: holding the word push
#       it is refused, push or not. A call the copy cannot read a command from (one that is not
#       JSON, or holds no command as text) is held to its whole text the same way. With the state
#       whole only the commands that are no push are handed over, as the control: a push there is the judge's.
#       The last line is "ran" and the number of calls, so a suite can tell a list cut short.
#       BRF_PATH, where set, is the PATH the copy runs with, for a suite that stands a judge in.

BRF_BROKEN="missing unreadable empty hollow cut-mid syntax cut-after"

brf__call() {   # $1 = pass | refuse  $2 = what the call is  $3 = the command  $4 = its description  $5 = the folder it runs in
  BRF_CMD="$3" BRF_DESC="$4" BRF_CWD="$5" python3 -c 'import json, os, sys
call = {"command": os.environ["BRF_CMD"]}
if os.environ["BRF_DESC"]:
    call["description"] = os.environ["BRF_DESC"]
sys.stdout.write(json.dumps({"tool_input": call, "cwd": os.environ["BRF_CWD"]}))' > "$BRF__WORK/call.json" \
    || { BRF__N=$((BRF__N + 1)); printf 'bad\t%s: fixture: the call could not be written\n' "$2"; return 0; }
  brf__judge "$1" "$2" "$5"
}

brf__raw() {   # $1 = pass | refuse  $2 = what the call is  $3 = the whole call, handed over as it is  $4 = the folder it runs in
  printf '%s' "$3" > "$BRF__WORK/call.json" \
    || { BRF__N=$((BRF__N + 1)); printf 'bad\t%s: fixture: the call could not be written\n' "$2"; return 0; }
  brf__judge "$1" "$2" "$4"
}

brf__judge() {   # $1 = pass | refuse  $2 = what the call is  $3 = the folder it runs in; the call is in call.json
  local said rc
  BRF__N=$((BRF__N + 1))
  said="$(cd "$3" && env PATH="${BRF_PATH:-$PATH}" bash "$BRF__HOOK" < "$BRF__WORK/call.json" 2>&1)"; rc=$?
  said="${said//$'\n'/ }"
  case "$1:$rc:$said" in
    pass:0:) printf 'ok\t%s passes with nothing said\n' "$2" ;;
    pass:*) printf 'bad\t%s should pass with nothing said: exit %s, said: %s\n' "$2" "$rc" "${said:0:200}" ;;
    refuse:2:*"/lib/two-base-readings.sh, which judges a push under each reading of its base"*) printf 'ok\t%s is refused, naming the file\n' "$2" ;;
    *) printf 'bad\t%s should be refused, naming the file: exit %s, said: %s\n' "$2" "$rc" "${said:0:200}" ;;
  esac
}

brf_calls() {
  local BRF__HOOK="$1" state="$2" BRF__WORK="$3" over="$4" BRF__N=0
  mkdir -p "$BRF__WORK/push-folder" || return 1
  brf__call pass "a commit whose message holds the word push" 'git commit -m "push later"' "" "$BRF__WORK"
  brf__call pass "an echo of the word push" "echo push" "" "$BRF__WORK"
  brf__call pass "a listing whose description holds the word push" "ls -la" "List files before the push" "$BRF__WORK"
  brf__call pass "a listing in a folder whose name holds the word push" "ls -la" "" "$BRF__WORK/push-folder"
  brf__call pass "a git stash push" "git stash push -m later" "" "$BRF__WORK"
  if [ "$state" != whole ]; then
    brf__call refuse "a push after &&" "true && git push" "" "$BRF__WORK"
    brf__call refuse "a push with -C" "git -C $BRF__WORK push" "" "$BRF__WORK/push-folder"
    brf__call refuse "a push on the line of a heredoc opener" "$(printf 'cat <<EOF; git push\nx\nEOF')" "" "$BRF__WORK"
    brf__call refuse "a push written across a backslash and line break" "$(printf 'git pu\\\nsh')" "" "$BRF__WORK"
    brf__call refuse "a push written across two backslash and line break pairs" "$(printf 'git \\\npu\\\nsh')" "" "$BRF__WORK"
    brf__call refuse "a commit of more than one line whose message holds the word push, where the text decides" "$(printf 'git commit -F - <<EOF\npush later\nEOF')" "" "$BRF__WORK"
    brf__call pass "a command of two lines whose description alone holds the word push" "$(printf 'echo a\necho b')" "Two lines before the push" "$BRF__WORK"
    brf__call refuse "a push whose description alone holds the override" "git push" "$over=1" "$BRF__WORK"
    brf__call refuse "a push with the override of another gate" "SKIP_ANOTHER_CHECK=1 git push" "" "$BRF__WORK"
    brf__call pass "a push after && with the override in its command" "$over=1 true && git push" "" "$BRF__WORK"
    # A push that ps_is_git_push does not read as one passes, as it does on main in every state of
    # the file and with the file whole here: a command of one line is asked what it is asked whole.
    brf__call pass "a push through an alias, which is not read as one" "git -c alias.p=push p" "" "$BRF__WORK"
    brf__call pass "a push through a variable, which is not read as one" 'p=push; git $p' "" "$BRF__WORK"
    # A call the gate cannot read a command from is judged by its whole text, so these are refused.
    brf__raw refuse "a call that is not JSON and names a push" "git push origin main" "$BRF__WORK"
    brf__raw refuse "a call whose command is sent as a list" '{"tool_input": {"command": ["git", "push"]}}' "$BRF__WORK"
    brf__raw refuse "a call whose input is sent as one string" '{"tool_input": "git push"}' "$BRF__WORK"
  fi
  printf 'ran\t%s\n' "$BRF__N"
}

brf_copy() {
  local dir="$1" hook="$2" state="$3" into="$4/$3" two=two-base-readings.sh f n real made
  real="$dir/lib/$two"
  made="$into/lib/$two"
  [ -f "$real" ] && [ -f "$dir/$hook" ] || return 1
  rm -rf "$into"
  mkdir -p "$into/lib" || return 1
  cp "$dir/$hook" "$into/$hook" || return 1
  for f in "$dir"/lib/*; do
    n="${f##*/}"
    [ "$n" = "$two" ] || ln -s "$f" "$into/lib/$n" || return 1
  done
  case "$state" in
    whole) cp "$real" "$made" || return 1 ;;
    missing) ;;
    unreadable)
      cp "$real" "$made" && chmod 000 "$made" || return 1
      [ ! -r "$made" ] || return 3 ;;
    empty) : > "$made" || return 1 ;;
    hollow) printf '%s\n' 'brf_another() { :; }' > "$made" || return 1 ;;
    cut-mid)
      awk '/^ps_base_readings\(\) *\{/ { seen = 1 } { print } seen && ++n >= 40 { exit }' "$real" > "$made" || return 1
      # A cut that still parses would be a file that loads, which is another state.
      grep -q '^ps_base_readings()' "$made" || return 1
      ! bash -n "$made" 2>/dev/null || return 1 ;;
    syntax)
      cp "$real" "$made" || return 1
      printf '%s\n' 'brf_unclosed() {' '  if true; then' >> "$made" || return 1
      ! bash -n "$made" 2>/dev/null || return 1 ;;
    cut-after)
      awk '{ print } /^ps_base_readings\(\) *\{/ { seen = 1 } seen && /^\}$/ { exit }' "$real" > "$made" || return 1
      # It must load, and be shorter than the file: a cut at the file's own end is the file.
      bash -n "$made" 2>/dev/null || return 1
      ! cmp -s "$real" "$made" || return 1 ;;
    scope-empty)
      rm -f "$into/lib/push-scope.sh" || return 1
      : > "$into/lib/push-scope.sh" || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s' "$into/$hook"
}
