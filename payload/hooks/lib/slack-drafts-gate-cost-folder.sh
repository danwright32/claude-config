#!/usr/bin/env bash
#
# slack-drafts-gate-cost-folder.sh: the drafts gate's own suite judged from the repository folder,
# a cost row no run fails on (claude-config#4991). Sourced, never run, by
# test-slack-drafts-only-gate.sh, after cost.py is written: it uses check, live_case, cost_limit,
# cost_unit, T, DIR, HOOK, CS and REPO as the suite sets them. Kept out of the suite because the
# gate's shared shell reader reads a script of at most 256 KiB (#4952).
#
# WHY (Dan's decision of 2026-12-14, "Keep it judged from / and watch the folder reading as a row no
# single run fails on"). Every other cost case's call is made from "/", so the gate does not follow
# the suite into what it names. Made from the repository folder it does, and on the personal
# MacBook on 2026-12-13 the command that starts this suite read 62.8, 66.2 and 62.8 units (about
# 6.2 s of processor time) against 10.9, 10.9 and 10.4 from "/". Its control, the gate as it was
# before #3255, read 77.5 from the folder, only 1.17 times the case, so no one limit a run fails on
# sits safely between them. So own-suite stays judged from "/" with its limit and control, and this
# reading is printed with every other cost reading and watched over main's runs instead, the way
# suite-live is: tools/gate-cost-rows.py holds it on warn only until nine runs of main carry it,
# and then red until its line is fitted from them.
#
# ITS LIMIT, 75 UNITS ON EACH PLATFORM, ONLY SETS THE SCALE OF ITS SHARE: no run fails on it, and a
# line fitted from its shares is the same verdict at any limit. 75 puts the MacBook's readings near
# 0.85 of it, as suite-live's headroom puts that row's middle. It is judged once, on the step clock,
# from an empty cache: the row reads a run's first reading alone, and at 6.2 s on the MacBook a
# slower runner would run out of the gate's 11 seconds and judge it twice over.

# cost_folder_probe: a stand-in for the gate that writes down the folder its payload names shows
# that the folder SLACK_GATE_COST_CWD names reaches the gate, and that a case naming none is judged
# from "/" as before. The stand-in reads its payload, writes one line and runs nothing else.
cost_folder_probe() {
  local probe="$T/cwd-probe" said
  mkdir -p "$probe"
  cat > "$probe/hook.sh" <<'SH'
#!/usr/bin/env bash
python3 -B -c 'import json, os, sys; open(os.environ["COST_CWD_SEEN"], "w", encoding="utf-8", errors="replace").write(json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))["cwd"])'
SH
  said="$(env -u SLACK_GATE_CACHE_DIR COST_CWD_SEEN="$probe/seen.txt" SLACK_GATE_COST_LOG="$probe/cost.log" SLACK_GATE_COST_LABEL=cwd-probe SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_COST_CWD="$probe" python3 -B "$T/cost.py" "$probe/hook.sh" "$CS" 1000 --line "true" 2>&1)"
  check "a cost case's call is made from the folder SLACK_GATE_COST_CWD names, as the gate reads it from its payload (#4991)" \
    "$([ "$said" = ok ] && [ "$(cat "$probe/seen.txt" 2> /dev/null)" = "$probe" ] && echo ok || echo "cost.py said '$said' and the gate read the folder '$(cat "$probe/seen.txt" 2> /dev/null)'")"
  rm -f "$probe/seen.txt"
  said="$(env -u SLACK_GATE_CACHE_DIR -u SLACK_GATE_COST_CWD COST_CWD_SEEN="$probe/seen.txt" SLACK_GATE_COST_LOG="$probe/cost.log" SLACK_GATE_COST_LABEL=cwd-probe SLACK_GATE_COST_ATTEMPTS=1 python3 -B "$T/cost.py" "$probe/hook.sh" "$CS" 1000 --line "true" 2>&1)"
  check "and a cost case that names no folder is judged from / as before (#4991)" \
    "$([ "$said" = ok ] && [ "$(cat "$probe/seen.txt" 2> /dev/null)" = / ] && echo ok || echo "cost.py said '$said' and the gate read the folder '$(cat "$probe/seen.txt" 2> /dev/null)'")"
}

# cost_folder_case: the command that starts this suite, judged from the repository folder. A
# reading past its limit passes (live_case); any answer that is no reading fails as every case's does.
cost_folder_case() {
  local ceiling cost
  if [ -z "${own_line:-}" ]; then
    check "the line that starts test-slack-drafts-only-gate.sh and its cost suites is judged from the repository folder (#4991)" "the suite set no own_line to judge"
    return
  fi
  ceiling="$(cost_limit own-suite-folder)"
  cost="$(SLACK_GATE_COST_LABEL=own-suite-folder SLACK_GATE_COST_UNIT="$(cost_unit own-suite-folder)" SLACK_GATE_COST_CWD="$REPO" SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cold.XXXXXX")" HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000 python3 -B "$T/cost.py" "$HOOK" "$CS" "$ceiling" --line "$own_line" 2>&1)"
  live_case "the line that starts test-slack-drafts-only-gate.sh and its cost suites is judged from the repository folder, read against $ceiling units, and no run fails on its reading (#4991)" "$cost"
}
