#!/usr/bin/env bash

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
