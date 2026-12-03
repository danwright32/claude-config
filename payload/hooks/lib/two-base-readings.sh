#!/usr/bin/env bash
# lib/two-base-readings.sh: a push judged under each reading of its base (claude-config#3906).
#
# Sourced beside lib/push-scope.sh by every hook that reads the base of a push. It holds
# ps_base_readings, which runs the hook once under each reading where the two differ, and what a
# reading keeps and is told on the way (ps_keep, ps_reading_seconds). How a base is read under
# each reading, and which reading a run is, stay in lib/push-scope.sh, whose section "the base
# read two ways" says how the parts fit.
#
# It is a file of its own, and nothing lib/merge-when-ready.sh sources may source it or call into
# it: the Slack drafts gate reads every command of the merge helper and of what it sources within
# a budget of steps, lib/push-scope.sh is in that walk, and the merge helper judges no push.
# test-two-base-readings.sh holds both halves.
#
# Functions only: sourcing it runs nothing, and lib/push-scope.sh must be loaded before any of
# them is called.

ps_reading_seconds() { [ -n "${PS__BASE_TOLD-}" ] || return 1; printf '%s' "$PS__BASE_TOLD"; }

# ps_keep append|replace <file>, with what to write on standard input.
# How a gate writes anything it keeps of a push: a count, a line in a record, a stamp. A push that
# is judged under two readings is still one push, so what the two runs keep is written once: a run
# that is a reading sets its writes aside, and ps_base_readings writes those of the one reading
# whose answer it reports, and drops the other's. So the record of a push says what the push was
# told. A run that is not a reading writes there and then. Returns 1 when the write, or setting it
# aside, failed, and also when a reading can see now that the file could not be written later, so
# the gate says its record was not kept in the same cases as a single run does. A reading that reads
# the file back sees it as it stood before the push: nothing it keeps is there until it has answered.
ps_keep() {   # $1 = append | replace  $2 = the file
  local how="${1-}" file="${2-}" part
  case "$how" in append|replace) ;; *) return 2 ;; esac
  [ -n "$file" ] || return 2
  if [ -z "${PS__BASE_READING-}" ]; then
    if [ "$how" = append ]; then cat 2>/dev/null >> "$file" || return 1
    else cat 2>/dev/null > "$file" || return 1; fi
    return 0
  fi
  [ -n "${PS__KEPT-}" ] && [ -d "$PS__KEPT" ] || return 1
  if [ -e "$file" ]; then [ -f "$file" ] && [ -w "$file" ] || return 1
  else [ -d "${file%/*}" ] && [ -w "${file%/*}" ] || return 1; fi
  part="$(mktemp "$PS__KEPT/k.XXXXXX" 2>/dev/null)" || return 1
  [ -n "$part" ] || return 1
  cat 2>/dev/null > "$part" || return 1
  printf '%s' "$how" 2>/dev/null > "$part.how" || return 1
  printf '%s' "$file" 2>/dev/null > "$part.to" || return 1
  printf '%s\n' "${part##*/}" 2>/dev/null >> "$PS__KEPT/list" || return 1
  return 0
}

# Writes what one reading kept (ps_keep), in the order it kept it. A write that fails is said and
# changes no answer: the push was judged, and only its record is short.
ps__keep_write() {   # $1 = the folder the reading kept in  $2 = the hook's name
  local k how to
  [ -f "$1/list" ] || return 0
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    how="$(cat "$1/$k.how" 2>/dev/null)"; to="$(cat "$1/$k.to" 2>/dev/null)"
    case "$how" in
      append) [ -n "$to" ] && cat "$1/$k" 2>/dev/null >> "$to" ;;
      replace) [ -n "$to" ] && cat "$1/$k" 2>/dev/null > "$to" ;;
      *) false ;;
    esac || printf '%s: what this push was to leave in %s could not be written there, so that record is missing this push.\n' "$2" "${to:-a file it did not name}" >&2
  done < "$1/list"
  return 0
}

# What a reading answers wherever the other may answer differently, one answer a line: the default
# branch, the base, whether the base is a branch on the remote, and the two starts. Names and commit
# ids only: no diff is read, so nothing a checkout's settings do to a diff's text reaches it.
ps__reading_answers() {   # under the reading PS__BASE_READING names
  local base placed=no
  base="$(ps_base_ref)" || base=""
  if ps__placed "$base"; then placed=yes; fi
  printf 'default %s\nbase %s\nplaced %s\nplain %s\npending %s\n' \
    "$(ps__default_ref)" "$base" "$placed" "$(ps_merge_base "$base")" "$(ps_pending_base "$base")"
}

# Do the two readings agree here, so that a run under each would be the same run? Only when every
# answer above is the same under both AND the base is a branch on the remote. The second is not
# implied by the first: an upstream that is a local branch on HEAD, one commit past what the remote
# holds, starts both readings at that one commit, and the commit message check still sets the
# upstream's commits apart under one reading and judges them under the other.
ps__readings_agree() {
  local full short
  full="$(PS__BASE_READING=full; ps__reading_answers)"
  short="$(PS__BASE_READING=short; ps__reading_answers)"
  [ "$full" = "$short" ] || return 1
  case "$full" in *$'\nplaced yes\n'*) return 0 ;; esac
  return 1
}

# The repair for a short name that a local branch or tag answers for, and nothing when $2 is neither
# of those: a sentence is printed only for a reference that was read just now.
ps__in_the_way() {   # $1 = the short name  $2 = what git resolves it to, in full
  case "${2:-}" in
    "refs/heads/$1") printf ' The local branch %s is what answers for that short name, and git branch -m %s <another name> takes it out of the way.' "$1" "$1" ;;
    "refs/tags/$1") printf ' The tag %s is what answers for that short name, and git tag -d %s takes it out of the way.' "$1" "$1" ;;
  esac
}

# How the two readings differ in the checkout the shell stands in, as sentences for a refusal. Each
# says only what git answered just now, and a repair is named only where the reference it removes
# or resets was read.
ps__readings_how() {
  local fd sd fb sb s sym up cur gone rem out=""
  fd="$(PS__BASE_READING=full; ps__default_ref)"; sd="$(PS__BASE_READING=short; ps__default_ref)"
  fb="$(PS__BASE_READING=full; ps_base_ref)"; sb="$(PS__BASE_READING=short; ps_base_ref)"
  if [ "$fd" != "$sd" ]; then
    s="$(ps__short_default_ref)"
    out=" By full names origin's default branch is ${fd:-not known}. By its short name it is ${s:-not known}"
    if [ -n "$s" ]; then
      if git rev-parse --verify --quiet "$sd^{commit}" >/dev/null 2>&1; then out="$out, which git resolves to $sd"
      else out="$out, which names no commit"; fi
    fi
    out="$out.$(ps__in_the_way "$s" "$sd")"
    sym="$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)"
    if [ -n "$sym" ] && [ "$sym" != "$fd" ]; then
      out="$out refs/remotes/origin/HEAD points at $sym, and git remote set-head origin --auto makes it name the remote's default branch again."
    fi
  fi
  if [ "$fb" != "$sb" ] && { [ "$fb" != "$fd" ] || [ "$sb" != "$sd" ]; }; then
    s="$(ps__short_base_ref)"
    out="$out By full names the base of this push is ${fb:-not known}."
    if [ "$s" = '@{u}' ]; then
      # git hands the question back in place of a name when the upstream set for the branch is
      # not a reference this checkout holds, and a short name that is the question tells nobody
      # which branch that was.
      cur="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)"
      gone="$(git config --get "branch.$cur.merge" 2>/dev/null)"
      rem="$(git config --get "branch.$cur.remote" 2>/dev/null)"
      out="$out This branch's upstream, ${gone#refs/heads/} on ${rem:-its remote}, names no commit in this checkout (the branch is gone from the remote, or was never fetched), so by short names the push is its newest commit alone."
    else
      out="$out By its short name it is ${s:-not known}"
      if [ -n "$s" ]; then
        if git rev-parse --verify --quiet "$sb^{commit}" >/dev/null 2>&1; then out="$out, which git resolves to $sb"
        else out="$out, which names no commit"; fi
      fi
      out="$out.$(ps__in_the_way "$s" "$sb")"
    fi
  fi
  if ! ps__placed "$fb"; then
    up="$(git rev-parse --symbolic-full-name '@{u}' 2>/dev/null)"
    case "$fb" in
      refs/heads/?*)
        if [ "$fb" = "$up" ]; then out="$out This branch's upstream is the local branch $(ps_ref_label "$fb"), which says nothing of what the remote holds."
        else out="$out This branch has no upstream and this checkout holds no default branch of origin, so the only base is the local branch $(ps_ref_label "$fb"), which says nothing of what the remote holds."; fi ;;
      *) out="$out This checkout holds nothing of the remote to compare the push against." ;;
    esac
    out="$out By full names the push is every commit no branch of the remote holds, and by short names it is read as it was before."
  elif [ -z "$out" ]; then
    out=" The base, $(ps_ref_label "$fb"), shares no history with the checked out commit, so by full names the push is every commit no branch of the remote holds."
  fi
  printf '%s' "${out# }"
}

# One end for every way the two runs cannot be made or finished. From a gate it is a refusal, never
# a pass: a reading that was not judged is not a reading that allowed the push. A hook that told
# ps_base_readings it only advises has nothing to refuse with, so it ends with exit 0 and one line:
# what it could not read, and that the push is not held by it. Claude Code hears a hook that exits
# 0 on standard output alone, so the line goes there, through lib/hook-notice.sh where the hook
# loaded it.
ps__readings_blocked() {   # $1 = the hook's name  $2 = why, as a sentence  $3 = how the readings differ
  local note
  if [ "${PS__BASE_ADVICE-}" = 1 ]; then
    note="NOTICE: $1: this checkout gives the base of this push two readings, and this hook could not read the push under both, so it gives no advice on this push (claude-config#3906). $2 This hook only advises: the push is not held by it, and nothing here asks for it to be sent again."
    if declare -F hook_allow_notice >/dev/null 2>&1; then hook_allow_notice "$note"; exit 0; fi
    printf '%s\n' "$note" >&2
    printf '%s\n' "$note"
    exit 0
  fi
  printf 'BLOCKED: %s: this checkout gives the base of this push two readings, and a push is judged under each and refused when either refuses (claude-config#3906). %s Nothing was let through on the reading that was judged. %s\n' "$1" "$2" "$3" >&2
  exit 2
}

# What a registered limit that holds two runs has beside them: the seconds a hook spends before
# its two runs begin, what is kept back to stop each run, and how late a stop can land on a busy
# machine. DESIGN.md has the measurements it is sized from, and test-base-readings.sh holds every
# hook's registration to two runs and this.
PS__TWO_RUNS_ROOM=30

# The seconds a suite says a run has already spent, under the hooks' test marker alone, and 0
# anywhere else: a suite that drives a real gate cannot wait out that gate's seconds. The number
# only moves a stop nearer, which can refuse a push and never let one through.
ps__suite_spent() {
  if [ "${HOOK_TESTS_RUNNING-}" = 1 ]; then
    case "${PS_BASE_SPENT-}" in ''|*[!0-9]*|0*) ;; *) printf '%s' "$PS_BASE_SPENT"; return 0 ;; esac
  fi
  printf 0
}

# What the stop of a single run runs for itself is the system's own, found with `command -p` and
# never by the PATH: a hook's own waits and readings of the process table are the PATH's to stand
# in for, and a stand in sleep that returns at once would make the stop spin for the whole run,
# as one for ps that never returns would hold it for ever.
ps__nap() { command -p sleep 1; }
# When a process started, as ps says it: with its id, what tells it from a later process handed
# the same id.
ps__born() { command -p ps -o lstart= -p "$1" 2>/dev/null; }
# What is beneath a process is listed by ps__beneath, which lib/push-scope.sh holds beside the
# stop of one of the two runs.

# The stop of a hook that runs once, at the seconds one run of it may take, counted from the
# hook's start. A watcher signals this shell, which then ends what it started, says what happened
# and ends: a gate refuses, since a push it did not judge is not let through, and a hook that only
# advises gives no advice and holds nothing.
#
# The shell acts on the signal only between commands, so a second later the watcher ends every
# process beneath the shell itself, which gives the shell its turn, and a second after that ends
# outright any of them still there. If the shell is still there after that, it is ended too, which
# a registration that blocks on failure reads as a refusal.
#
# The watcher sleeps a second at a time with nothing of the hook's open, so nothing that reads the
# hook waits for it, and it ends within a second of the hook. It is started from a subshell that
# ends at once, so it is no child of the hook: a hook that waits for its children, or whose wait
# for one child bash holds for as long as any other is running, is not held by it. Before each
# signal it asks whether the process with the hook's id still started when the hook did, because
# the id of a hook that has ended can by then belong to some other process. A watcher that could
# not read when the hook started signals nothing.
#
# A gate stopped for time has no finding about the push, so its refusal ends with what the person
# does next (PS__STOPPED_NEXT). Only a gate says it: a hook that only advises holds no push, and a
# push the other reading refused for what it holds must change before it is sent again.
PS__STOPPED_NEXT='Nothing in the push needs to change for this: the gate ran out of time, and how long it takes depends on how busy the Mac is. Send the same push again once the Mac is less busy. If the gate is stopped the same way again, say so to Dan, since the fault is then in the gate or the Mac and not in the push.'
PS__ONE_RUN=""; PS__ONE_RUN_AT=""; PS__ONE_RUN_NAME=""; PS__ONE_RUN_KIND=""
ps__one_run_stop() {   # $1 = the seconds one run may take  $2 = the hook's name  $3 = gate | hook
  case "${1-}" in ''|*[!0-9]*|0*) return 0 ;; esac
  PS__ONE_RUN="$1"; PS__ONE_RUN_AT=$(( $1 - $(ps__suite_spent) ))
  PS__ONE_RUN_NAME="${2-}"; PS__ONE_RUN_KIND="${3:-gate}"
  trap ps__one_run_over USR2
  ( (
    born="$(ps__born "$$")"
    mine() { [ -n "$born" ] && [ "$(ps__born "$$")" = "$born" ]; }
    while [ "$SECONDS" -lt "$PS__ONE_RUN_AT" ]; do
      kill -0 "$$" 2>/dev/null || exit 0
      ps__nap
    done
    mine || exit 0
    kill -USR2 "$$" 2>/dev/null
    ps__nap
    for sig in TERM KILL; do
      mine || exit 0
      for p in $(ps__beneath "$$"); do kill "-$sig" "$p" 2>/dev/null; done
      ps__nap
    done
    mine || exit 0
    kill -TERM "$$" 2>/dev/null
    ps__nap
    mine || exit 0
    kill -KILL "$$" 2>/dev/null
  ) </dev/null >/dev/null 2>&1 & )
}
ps__one_run_over() {
  local note p
  # The signal from anywhere but the watcher, before the stop is due, ends nothing.
  [ "$SECONDS" -ge "${PS__ONE_RUN_AT:-0}" ] || return 0
  # What this run started ends with the run. The watcher ends by itself once the hook has.
  for p in $(ps__beneath "$$"); do kill -TERM "$p" 2>/dev/null; done
  if [ "$PS__ONE_RUN_KIND" != gate ]; then
    note="NOTICE: $PS__ONE_RUN_NAME: this hook did not finish in the $PS__ONE_RUN seconds one run of it may take and was stopped, so it gives no advice on this push. This hook only advises: the push is not held by it, and nothing here asks for it to be sent again."
    if declare -F hook_allow_notice >/dev/null 2>&1; then hook_allow_notice "$note"; exit 0; fi
    printf '%s\n' "$note" >&2
    printf '%s\n' "$note"
    exit 0
  fi
  printf 'BLOCKED: %s: this gate did not finish in the %s seconds one run of it may take and was stopped, so the push was not judged. A push this gate did not judge is not let through. %s\n' "$PS__ONE_RUN_NAME" "$PS__ONE_RUN" "$PS__STOPPED_NEXT" >&2
  exit 2
}

# ps_base_readings <payload> <limit> [after | <directory> [advice]]
# Called by every hook that reads the base of a push, once it stands in the repository (or handed
# the repository's directory) and before it reads a base. Returns 0 to carry on as one run: in a run
# that is already one of the two readings, where the two agree, outside a work tree, handed an
# empty directory by a gate that found no repository, and in a hook that runs after the command,
# which has nothing left to refuse and reads by full names, except in a question that answers for
# both readings in a run that is neither (ps_on_default_branch).
# Otherwise it runs the hook's own file once under each reading, by short names and then by full
# names, and never returns. Each of the two is a full run: it is stopped at the seconds one run of
# the hook may take, counted from its own start, and told that number (ps_reading_seconds). Neither
# is given what the other left. A run that could not be started or did not finish is a refusal
# (ps__readings_blocked) unless the other reading had refused already, whose refusal then stands.
#
# A hook that only advises says so here and nowhere else, with the word advice after the directory.
# Where a reading cannot be made it then gives no advice, says so in one line, and exits 0
# (ps__readings_blocked). A caller that does not say it is a gate. The word is read from the call
# alone, so nothing in the environment turns a gate's refusal into a notice.
#
# Every hook that can run twice sets PS_BASE_RUN before the call to the seconds one run of it may
# take, which is the limit it would be registered with if it only ever ran once, and is registered
# with a limit that holds two of those and PS__TWO_RUNS_ROOM beside them. A limit that does not is
# a fault in the hook, and the push is refused. Only the hook's own line sets the name:
# lib/push-scope.sh takes it out of the environment when it loads, which is before a hook sets it.
#
# The registered limit is the only stop Claude Code keeps, and it holds two runs. So where the
# hook carries on as one run, that run is stopped here at the seconds one run may take, counted
# from the hook's start (ps__one_run_stop): a run that hangs is refused at the second a limit sized
# for one run would have ended it, never at the limit that holds two.
#
# One reading is the answer, and these are always that one reading's: the words reported,
# the note under a refusal naming the reading and saying what the other answered, and whatever the
# gate keeps of the push (ps_keep). Which one, the first of these that holds:
#   1. the run by full names refused (exit 2): it is the answer, since it is the one that reads
#      what the remote holds;
#   2. the run by short names refused (exit 2);
#   3. a run that exited 0 with a refusal on standard output, the run by full names before the other;
#   4. a run that ended on any other error, which refuses nothing, the run by full names first;
#   5. both allowed: the run by full names, or the run by short names where it alone printed an
#      answer on standard output.
# A refusal by short names ends the judging there, with the run by full names not made, since the
# push is refused whatever that run would say. A gate sets PS_BASE_BOTH=1 before the call when that
# is not enough for it: its refusal is another program's report about the base it was handed, so
# the report is of the push only when both readings were run. Then the run by full names is made
# whatever the run by short names answered. Only the gate's own line sets it:
# lib/push-scope.sh takes the name out of the environment when it loads.
ps_base_readings() {   # $1 = the payload as the hook read it  $2 = the hook's time limit, in seconds  $3 = after, or the repository's directory  $4 = advice, from a hook that only advises
  local payload="${1-}" limit="${2-}" dir="${3-.}" whole="${PS_BASE_BOTH-}" hook="${BASH_SOURCE[1]-}" name how work rc r other said mine theirs
  local short_rc=0 full_rc=0 unrun="" ans="" ans_rc=0 short_out full_out run="${PS_BASE_RUN-}" stop
  local kind=gate again
  PS__BASE_ADVICE=""
  if [ "${4-}" = advice ]; then PS__BASE_ADVICE=1; kind=hook; fi
  [ -z "${PS__BASE_READING-}" ] || return 0
  [ "$dir" != after ] || return 0
  name="${hook##*/}"
  # One run. A directory handed over empty is the gate saying it found no repository for the
  # push, and the directory the hook stands in is not the push's, so it is not read in its place.
  if [ -z "$dir" ] || [ "$(git -C "$dir" rev-parse --is-inside-work-tree 2>/dev/null)" != true ] \
    || ( cd "$dir" 2>/dev/null && ps__readings_agree ); then
    ps__one_run_stop "$run" "${name:-a push gate}" "$kind"
    return 0
  fi
  how="$(cd "$dir" 2>/dev/null && ps__readings_how)"
  [ -n "$hook" ] && [ -f "$hook" ] \
    || ps__readings_blocked "${name:-a push gate}" "This $kind could not find its own file to run once under each, which is a fault in the $kind and not in the push." "$how"
  # Beneath a run of this same hook that was started as a reading, and not told which one it is:
  # going on would start two more runs from each of the two, without end.
  [ "${PS_BASE_SPLIT_OF-}" != "$hook" ] \
    || ps__readings_blocked "$name" "This run was started beneath a run of the same $kind under one of the two readings and was not told which, so it cannot judge either." "$how"
  case "$limit" in
    ''|*[!0-9]*|0*) ps__readings_blocked "$name" "This $kind did not say how long it may take (it handed ps_base_readings \"$limit\" where its time limit in seconds belongs), so it is not known to hold two runs. That is a fault in the $kind and not in the push." "$how" ;;
  esac
  case "$run" in
    ''|*[!0-9]*|0*) ps__readings_blocked "$name" "This $kind did not say how long one of its two runs may take (it set PS_BASE_RUN to \"$run\" where seconds belong), so neither could be given a full run's time. That is a fault in the $kind and not in the push." "$how" ;;
  esac
  [ $(( 2 * run + PS__TWO_RUNS_ROOM )) -le "$limit" ] \
    || ps__readings_blocked "$name" "This $kind says one run may take $run seconds and has $limit for two, which cannot hold both and the $PS__TWO_RUNS_ROOM seconds kept beside them. That is a fault in the $kind and not in the push." "$how"
  # A suite's row about the stop moves the clock in place of waiting, as in ps__one_run_stop.
  stop=$(( run - $(ps__suite_spent) ))
  [ "$stop" -ge 1 ] || stop=1
  work="$(mktemp -d "${TMPDIR:-/tmp}/ps-base-readings.XXXXXX" 2>/dev/null)" && [ -d "$work" ] \
    && printf '%s' "$payload" > "$work/in" || {
    [ -z "${work:-}" ] || rm -rf "$work"
    ps__readings_blocked "$name" "No working folder could be made under ${TMPDIR:-/tmp} to hold the two runs." "$how"
  }
  trap 'kill -TERM "$PS__CHILD" 2>/dev/null; [ -z "$PS__WATCH" ] || kill "$PS__WATCH" 2>/dev/null; wait "$PS__CHILD" 2>/dev/null; rm -rf "$work"; exit 143' TERM HUP INT
  for r in short full; do
    # Each run has the seconds one run may take, from its own start. What the other took, and how
    # much of the registered limit is spent, change nothing here: the limit holds both.
    rm -f "$work/over" "$work/late"
    mkdir "$work/kept.$r" 2>/dev/null
    ps__run_reading "$r" "$hook" "$work" "$stop"; rc=$?
    if [ -e "$work/late" ]; then
      if [ "$r" = full ] && [ "$short_rc" -eq 2 ]; then
        unrun="did not finish in the $run seconds one run may take and was stopped, so it was not judged"
        break
      fi
      rm -rf "$work"
      again=""
      [ "$kind" != gate ] || again=" $PS__STOPPED_NEXT"
      ps__readings_blocked "$name" "The reading by $r names did not finish in the $run seconds one run of this $kind may take and was stopped, so it was not judged. A single run of this $kind is stopped at the same second.$again" "$how"
    fi
    if [ "$r" = full ]; then full_rc="$rc"; continue; fi
    short_rc="$rc"
    # A refusal by short names ends the judging, unless the gate asked for both readings.
    if [ "$rc" -eq 2 ] && [ "$whole" != 1 ]; then unrun="was not run"; break; fi
  done
  # Which reading is the answer (the order is in the header). Claude Code reads an answer on
  # standard output only from a run that exited 0, so a refusal there counts only from such a run.
  short_out="$(cat "$work/out.short" 2>/dev/null)"; full_out=""
  [ -n "$unrun" ] || full_out="$(cat "$work/out.full" 2>/dev/null)"
  if [ -z "$unrun" ] && [ "$full_rc" -eq 2 ]; then ans=full; ans_rc=2
  elif [ "$short_rc" -eq 2 ]; then ans=short; ans_rc=2
  elif [ "$full_rc" -eq 0 ] && ps__refused_aloud "$full_out"; then ans=full; ans_rc=0
  elif [ "$short_rc" -eq 0 ] && ps__refused_aloud "$short_out"; then ans=short; ans_rc=0
  elif [ "$full_rc" -ne 0 ]; then ans=full; ans_rc="$full_rc"
  elif [ "$short_rc" -ne 0 ]; then ans=short; ans_rc="$short_rc"
  fi
  if [ -n "$ans" ]; then
    ps__keep_write "$work/kept.$ans" "$name"
    ps__say_reading "$ans" "$work"
    rm -rf "$work"
    # A note under a refusal by exit, and under the error of the run by full names as before. A
    # run that exited 0 is heard on standard output alone, and an error of the run by short names
    # is passed on as it was.
    if [ "$ans_rc" -eq 0 ] || { [ "$ans" = short ] && [ "$ans_rc" -ne 2 ]; }; then exit "$ans_rc"; fi
    if [ "$ans" = short ]; then
      other=full; said="This refusal is from the reading by short names, which is how the base of a push was read before, and the reading by full names"
      if [ -n "$unrun" ]; then said="$said $unrun."
      elif [ "$full_rc" -eq 0 ]; then said="$said allowed the push."
      else said="$said ended on an error (exit $full_rc) and refused nothing."; fi
    else
      other=short; said="This refusal is from the reading by full names; the reading by short names"
      if [ "$short_rc" -eq 2 ]; then said="$said refused it too."
      elif [ "$short_rc" -ne 0 ]; then said="$said ended on an error (exit $short_rc) and refused nothing."
      else said="$said allowed the push."; fi
    fi
    # Whether the refusing reading judged a merge of the default branch whole where the other
    # sets it apart, asked of the range a plain push starts.
    mine="$(cd "$dir" 2>/dev/null && PS__BASE_READING="$ans" && ps_merged_apart "$(ps_merge_base "$(ps_base_ref)")")"
    theirs="$(cd "$dir" 2>/dev/null && PS__BASE_READING="$other" && ps_merged_apart "$(ps_merge_base "$(ps_base_ref)")")"
    case "$theirs" in "apart "*)
      case "$mine" in "apart "*) ;; *) said="$said By $ans names the merge of origin's default branch in this push is not set apart, so it judged both what that merge brought in and the branch's own changes." ;; esac ;;
    esac
    printf 'NOTE: %s: this checkout gives the base of this push two readings, and a push is judged under each and refused when either refuses (claude-config#3906). %s %s\n' "$name" "$said" "$how" >&2
    exit "$ans_rc"
  fi
  # Both allowed. What the run by short names said on the way is what was said before, a notice
  # that a gate could not judge included, so it is not lost where the run by full names said
  # something else: its standard error is passed on first, and its standard output where the other
  # printed none (one answer at most may stand on standard output). Its words are true of its
  # reading alone (a gate that skipped by short names may have judged by full names), so a line
  # under them says whose they are.
  if [ -s "$work/err.short" ] && ! cmp -s "$work/err.short" "$work/err.full"; then
    cat "$work/err.short" >&2 2>/dev/null
    printf 'NOTE: %s: what stands above is from the reading by short names, which is how the base of a push was read before (claude-config#3906). The reading by full names allowed the push as well, and whatever it said follows.\n' "$name" >&2
  fi
  if [ ! -s "$work/out.full" ] && [ -s "$work/out.short" ]; then
    ps__keep_write "$work/kept.short" "$name"
    cat "$work/out.short" 2>/dev/null; cat "$work/err.full" >&2 2>/dev/null
    rm -rf "$work"
    exit 0
  fi
  ps__keep_write "$work/kept.full" "$name"
  ps__say_reading full "$work"
  rm -rf "$work"
  exit 0
}

# Is what a run printed on standard output a refusal: a decision to deny, to ask, or to block? An
# ask and a block stop the command from running unasked as a denial does, so one reading's must
# not be lost to the allowing answer the other reading printed.
ps__refused_aloud() {   # $1 = what the run printed on standard output
  case "$1" in
    *'"permissionDecision": "deny"'*|*'"permissionDecision":"deny"'*|*'"permissionDecision": "ask"'*|*'"permissionDecision":"ask"'*|*'"decision": "block"'*|*'"decision":"block"'*) return 0 ;;
  esac
  return 1
}

# The last function this file defines, and what a hook asks for after sourcing the file: a copy
# cut short anywhere above this line loads without it. A function added to this file goes above
# this one: test-two-base-readings.sh fails every hook when another function is the file's last.
# A file that defined this function and lacked what stands above it would read as whole, which no
# cut and no failed copy of this file makes.
ps_two_readings_whole() { :; }
