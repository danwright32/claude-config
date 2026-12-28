#!/usr/bin/env bash
#
# suite-pile.sh: have this repo's test suites piled up on this Mac? (claude-config#444, #466)
#
# ONE copy of the question, asked by two callers: `claude-sync status`, which prints the whole
# report, and hooks/suite-pile-notice.sh, which says it once in the session on a prompt. The notice
# exists because nobody runs status while a pile is slowing every session, and a second copy of the
# rule beside it would be two definitions drifting apart until status and the notice disagree about
# the same machine (L41, L370).
#
# On 2026-09-18 559 of this repo's suite processes had run for up to seven hours at zero CPU on a
# Mac six agents were working on, 152 of them copies of test-run-all-tests.sh.
#
# A suite process is a `test-*.sh` or the runner, run from anywhere this repo's scripts live: a
# checkout or worktree (whose path holds `claude-config`), the installed hooks, or the named scratch
# the suites build their fixtures in. It is a pile on either of two shapes, each derived in
# DESIGN.md: any one of them older than SYNC_SUITE_MAX_AGE, and more of them started independently
# than SYNC_SUITE_MAX_ROOTS. A run of the runner is judged by its newest suite rather than its own
# age (claude-config#2106): a full run can take more than an hour under load while finishing a suite
# every few seconds, so a runner (and a wrapper whose command names it) counts as past the limit
# only when no suite below it is younger than the limit. A runner waiting in line for this Mac's
# full suite slot (lib/full-run-slot.sh) behind a run that is still going and holds it is not past
# the limit either, nor a wrapper whose command names it (claude-config#4676): it starts no suite
# until its turn, however long the run ahead holds the slot, and the slot bounds that wait itself.
# A waiter with no live holder ahead, the run holding the slot, and every suite are judged as
# before. What to kill is named by pid, and with -9:
# a TERM is not enough, which was measured on 2026-09-18, since a suite with an EXIT trap blocked on
# a child holds a TERM until the child ends, which for a pile is never.
#
# Sourced, never executed. It reads nothing itself except through suite_pile_table and
# suite_pile_line, and the clock (date +%s) when a run is in line, so a caller (and every test)
# decides what process table and what slot line are judged (L2).

# The limits. Age: no suite may run longer than the slowest one's own ceiling, the sync suite's
# SUITE_TIMEOUT, so anything older is waiting on something that will not come. Breadth: more
# suites started independently than a whole run of the runner ever has going at once, which is how
# a pile looks before any of it is old. Both are derived in DESIGN.md's measured numbers table.
# Whether they are readable is each caller's to decide: status refuses to run, and the notice stays
# quiet, since a notice must never stand in the way of a prompt.
SYNC_SUITE_MAX_AGE="${SYNC_SUITE_MAX_AGE:-3600}"
SYNC_SUITE_MAX_ROOTS="${SYNC_SUITE_MAX_ROOTS:-8}"

# ps's elapsed time, read and said, in ONE place (claude-config#3033). ps writes it as `ss`, `mm:ss`,
# `hh:mm:ss` or `d-hh:mm:ss`, so `04:41` is four minutes and `04:41:00` four hours, and a person
# reading either bare cannot tell which. On 2026-11-15 a session read `running 04:41` in status as
# four hours, took a live builder's suites for orphans, and nearly had them stopped. So every age
# status or the notice prints goes through etime_units, which says it with its units: `41s`,
# `4m 41s`, `2h 05m`, `3d 4h`. etime_secs is the same reading as a number, which the scan compares,
# so the age judged and the age said cannot be parsed two ways. A value in none of those forms is
# -1 to etime_secs (never past any limit) and "an unreadable age (<value>)" to etime_units, never
# passed through as though it were an age (L11, L50).
#
# Awk source, prepended to each awk program that needs it, because the scan and the summary are awk
# and the status lines are bash; etime_in_units is the bash way in.
SUITE_PILE_AWK_ETIME='
function etime_secs(et,   d, n, p) {
  if (et !~ /^(([0-9]+-)?[0-9]+:[0-9]+:[0-9]+|[0-9]+:[0-9]+|[0-9]+)$/) return -1
  d = 0
  if (index(et, "-") > 0) { d = substr(et, 1, index(et, "-") - 1); et = substr(et, index(et, "-") + 1) }
  n = split(et, p, ":")
  if (n == 3) return d * 86400 + p[1] * 3600 + p[2] * 60 + p[3]
  if (n == 2) return p[1] * 60 + p[2]
  return p[1] + 0
}
function etime_units(et,   s) {
  s = etime_secs(et)
  if (s < 0) return "an unreadable age (" et ")"
  if (s < 60) return sprintf("%ds", s)
  if (s < 3600) return sprintf("%dm %02ds", int(s / 60), s % 60)
  if (s < 86400) return sprintf("%dh %02dm", int(s / 3600), int(s % 3600 / 60))
  return sprintf("%dd %dh", int(s / 86400), int(s % 86400 / 3600))
}
'
etime_in_units(){   # $1 = an elapsed time as ps writes it  ->  the same age with its units
  awk "$SUITE_PILE_AWK_ETIME"'{ print etime_units($1) }' <<< "$1"
}

# The process table as pid, ppid, etime, command, behind one seam: SYNC_PS_FIXTURE holds the same
# four fields in the same order. Returns non zero when the table could not be read, so a caller can
# tell "nothing running" from "nothing known" (L215).
suite_pile_table(){
  if [ -n "${SYNC_PS_FIXTURE:-}" ]; then cat "$SYNC_PS_FIXTURE" 2>/dev/null
  else ps -eo pid=,ppid=,etime=,command= 2>/dev/null
  fi
}

# The runs in line for this Mac's full suite slot, "<held|waits> <pid> <joined epoch>" a line, from
# the slot's own reader, full_run_slot_line, wherever HOOK_TESTS_SLOT_DIR or CLAUDE_HOME puts the
# queue. The caller that judges a pile sources lib/merge-turn.sh and lib/full-run-slot.sh beside this
# file; this file does not, because the Slack drafts gate walks every file a tool sources, and
# sourcing them here charged that walk to every tool sourcing this library, tools/load-window.sh
# past its ceiling among them (#4676). In a subshell, since the queue's readers set globals. Prints
# nothing without the reader, which leaves every run judged as it was before the slot was consulted.
suite_pile_line(){
  declare -F full_run_slot_line >/dev/null || return 0
  ( full_run_slot_line ) 2>/dev/null
}

# Judges a table on stdin. Prints NOTHING when there is no pile. Otherwise prints
#   SUMMARY <suite processes> <independent starts> <past the age limit> <oldest etime, or ->
#   ROOT <pid> <etime> <command, cut to 160>          at most 20 of them
#   MORE <how many roots were not listed>             only when there were more than 20
#   KILL <pid> <pid> ...                              only when some are past the age limit
suite_pile_scan(){   # $1 = max age in seconds  $2 = max independent starts
  local line now=0
  line="$(suite_pile_line)" || line=""
  line="${line//$'\n'/ }"
  # The clock is read only when a run is in line, so the common case stays one ps and one awk. A
  # clock that cannot be read spares nobody, since no ticket can then be matched to its process.
  if [ -n "$line" ]; then
    now="$(date +%s 2>/dev/null)" || now=""
    case "$now" in ''|*[!0-9]*) line=""; now=0 ;; esac
  fi
  awk -v maxage="$1" -v maxroots="$2" -v line="$line" -v now="$now" "$SUITE_PILE_AWK_ETIME"'
    # Is process p the run a ticket that joined at epoch j names? A pid is reused, so the process
    # must have started no later than the run joined: a minute is allowed for the two clock reads.
    function ticket_proc(p, j,   s) {
      if (!(p in etime) || j !~ /^[0-9]+$/) return 0
      s = etime_secs(etime[p])
      return s >= 0 && now - s <= j + 60
    }
    {
      p = $1; pp = $2; et = $3; cmd = ""
      for (i = 4; i <= NF; i++) cmd = cmd (i > 4 ? " " : "") $i
      parent[p] = pp; etime[p] = et
      if (cmd ~ /(\/test-[A-Za-z0-9_.-]+\.sh|\/run-all-tests\.sh)( |$)/ \
          && (cmd ~ /claude-config/ || cmd ~ /\/\.claude\/hooks\// || cmd ~ /\/claude-sync-work\./)) {
        suite[p] = 1; age[p] = et; keep[p] = cmd
        if (cmd ~ /\/run-all-tests\.sh( |$)/) runner[p] = 1
      }
    }
    END {
      # A runner is still progressing when any suite below it, through any processes between, is
      # younger than the age limit. Walked up from each young suite, with a step cap so a table with
      # a parent loop in it cannot hang the scan.
      for (p in suite) {
        if (etime_secs(age[p]) >= maxage) continue
        a = parent[p]; steps = 0
        while (a != "" && (a in parent) && steps < 1000) {
          if (a in runner) fresh[a] = 1
          a = parent[a]; steps++
        }
      }
      # A runner waiting in line for the slot, and every runner above it, but only while a run that
      # is still going holds the slot ahead of it. A waiter is told from the holder by the mark only a
      # run looking at the line writes, so a waiter that hangs with nobody ahead is never marked as
      # holding and would otherwise be spared at any age. And a holder whose mark could not be written
      # (a full disk) reads as waiting: it is spared only while another ticket holds with a live
      # process, its suites are judged by their own age either way, and alone it is judged as before.
      nl = split(line, w, " "); held = 0
      for (i = 1; i + 2 <= nl; i += 3) if (w[i] == "held" && ticket_proc(w[i + 1], w[i + 2])) held = 1
      for (i = 1; held && i + 2 <= nl; i += 3) {
        p = w[i + 1]
        if (w[i] != "waits" || !(p in runner) || !ticket_proc(p, w[i + 2])) continue
        fresh[p] = 1
        a = parent[p]; steps = 0
        while (a != "" && (a in parent) && steps < 1000) {
          if (a in runner) fresh[a] = 1
          a = parent[a]; steps++
        }
      }
      n = 0; roots = 0; old = 0; oldest = -1; kill = ""
      for (p in suite) {
        n++
        if (!(parent[p] in suite)) { roots++; root[p] = 1 }
        s = etime_secs(age[p])
        if (s >= maxage && !(p in fresh)) { old++; kill = kill " " p; if (s > oldest) { oldest = s; oldest_et = age[p] } }
      }
      if (n == 0 || (old == 0 && roots <= maxroots)) exit
      printf "SUMMARY %d %d %d %s\n", n, roots, old, (old > 0 ? oldest_et : "-")
      shown = 0
      for (p in root) {
        if (shown < 20) printf "ROOT %s %s %s\n", p, age[p], substr(keep[p], 1, 160)
        shown++
      }
      if (shown > 20) printf "MORE %d\n", shown - 20
      if (old > 0) printf "KILL%s\n", kill
    }'
}

# The sentences both callers say about a pile, from the scan's records on stdin, so status and the
# notice cannot word the same finding two ways (L605).
suite_pile_summary(){   # $1 = max age in seconds  $2 = max independent starts
  awk -v maxage="$1" -v maxroots="$2" "$SUITE_PILE_AWK_ETIME"'$1 == "SUMMARY" {
    printf "%d suite process(es) from this repo, %d started independently (a whole run of the runner is one, and never has more than %d suites going at once).\n", $2, $3, maxroots
    if ($4 > 0) printf "%d of them older than %ds, the longest any suite may run, the oldest running %s. Those are waiting on something that will not come.\n", $4, maxage, etime_units($5)
  }'
}

# The pids to kill, space separated, from the scan's records on stdin, or nothing.
suite_pile_kill_pids(){
  sed -n 's/^KILL //p'
}
