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

own_suite_commands() {
  local suite
  for suite in "$1/test-slack-drafts-only-gate.sh" "$1"/test-slack-drafts-only-gate-cost-*.sh; do
    [ ! -f "$suite" ] || printf 'bash %s\n' "$suite"
  done
}

cost_each() {
  local label="$1" gate="$2" ceiling="$3" commands="$4" command cache said units most="" broke=""
  shift 4
  cost="no command was named to judge"; dearest=""; dearest_cache=""; each_units=""
  while IFS= read -r command; do
    [ -n "$command" ] || continue
    cache="$(mktemp -d "$T/cold.XXXXXX")"
    : > "$T/each.log"
    said="$(env "$@" SLACK_GATE_COST_LABEL="$label" SLACK_GATE_COST_LOG="$T/each.log" SLACK_GATE_CACHE_DIR="$cache" python3 -B "$T/cost.py" "$gate" "$CS" "$ceiling" --line "$command" 2>&1 < /dev/null)"
    units="$(sed -E -n 's/^[a-z-]+ .*: ([0-9][0-9.]*) \(.*; seconds per reading .*\)$/\1/p' "$T/each.log")"
    case "$units:$said" in
      [0-9]*:ok|[0-9]*:"judging it took"*) ;;
      *) broke="${broke:-$said (from $command, whose record reads ${units:-no} units)}"; continue ;;
    esac
    each_units="$each_units${each_units:+, }${command##*/} $units"
    if [ -z "$most" ] || awk -v a="$units" -v b="$most" -v said="$said" 'BEGIN { exit !(a + 0 > b + 0 || (a + 0 == b + 0 && said != "ok")) }'; then
      most="$units"; dearest="$command"; dearest_cache="$cache"; cost="$said"
      cp "$T/each.log" "$T/dearest.log"
    fi
  done <<< "$commands"
  [ -z "$dearest" ] || cat "$T/dearest.log" >> "$SLACK_GATE_COST_LOG"
  if [ -n "$broke" ]; then cost="$broke"; elif [ -n "$dearest" ] && [ "$cost" != ok ]; then cost="$cost, judging $dearest"; fi
}

cost_each_probe() {
  local probe="$T/each-probe" cost="" dearest="" dearest_cache="" each_units="" got
  mkdir -p "$probe/suites"
  touch "$probe/suites/test-slack-drafts-only-gate.sh" "$probe/suites/test-slack-drafts-only-gate-scripts.sh" \
    "$probe/suites/test-slack-drafts-only-gate-cost-added-later.sh"
  got="$(own_suite_commands "$probe/suites")"
  check "a cost suite added later under the same names is judged with no list to edit, and a suite with no cost case is not (#5901)" \
    "$([ "$got" = "bash $probe/suites/test-slack-drafts-only-gate.sh
bash $probe/suites/test-slack-drafts-only-gate-cost-added-later.sh" ] && echo ok || echo "the commands were '$got'")"
  cat > "$probe/cost.py" <<'PY'
import os, re, sys
ceiling, line, cache = float(sys.argv[3]), sys.argv[5], os.environ["SLACK_GATE_CACHE_DIR"]
with open(os.environ["EACH_SEEN"], "a", errors="replace") as f:
    f.write("%s\t%s\t%d\n" % (line, cache, len(os.listdir(cache))))
open(os.path.join(cache, "kept"), "w", errors="replace").close()
if "refused" in line:
    print("the line was refused (exit 2)"); sys.exit()
units = float(re.search(r"([0-9.]+)[.]sh$", line).group(1))
with open(os.environ["SLACK_GATE_COST_LOG"], "a", errors="replace") as f:
    f.write("%s %s: %.1f (1.00 s of processor time; seconds per reading 1.000)\n" % (os.environ["SLACK_GATE_COST_LABEL"], line, units))
print("ok" if units <= ceiling else "judging it took %.1f units, past %s" % (units, ceiling))
PY
  each_said() {
    : > "$probe/seen.txt"; : > "$probe/cost.log"
    T="$probe" SLACK_GATE_COST_LOG="$probe/cost.log" cost_each probe "$HOOK" "$1" "$2" EACH_SEEN="$probe/seen.txt"
  }
  each_said 13 "bash a-9.5.sh
bash b-12.04.sh
bash c-10.5.sh"
  check "each command of a cost row is judged alone, from an empty cache folder of its own (#5901)" \
    "$([ "$(cut -f1,3 "$probe/seen.txt")" = "$(printf 'bash a-9.5.sh\t0\nbash b-12.04.sh\t0\nbash c-10.5.sh\t0')" ] && [ "$(cut -f2 "$probe/seen.txt" | sort -u | grep -c .)" = 3 ] && echo ok || echo "cost.py was handed: $(cat "$probe/seen.txt")")"
  check "and the row is the dearest one's record alone, whatever order they are judged in (#5901)" \
    "$([ "$cost" = ok ] && [ "$dearest" = "bash b-12.04.sh" ] && [ "$dearest_cache" = "$(sed -n 2p "$probe/seen.txt" | cut -f2)" ] && [ "$(cut -d: -f1 "$probe/cost.log")" = "probe bash b-12.04.sh" ] && echo ok || echo "it said '$cost' of '$dearest' and the log holds: $(cat "$probe/cost.log")")"
  each_said 12 "bash d-12.0.sh
bash b-12.04.sh
bash c-10.5.sh"
  check "one command past the limit fails the row, though the others are inside it and one prints the same reading (#5901)" \
    "$([[ "$cost" == "judging it took"*"judging bash b-12.04.sh" ]] && echo ok || echo "it said '$cost'")"
  each_said 13 "bash refused.sh
bash b-12.04.sh"
  check "a command that could not be judged fails the row in its own words, though a dearer one passed (#5901)" \
    "$([[ "$cost" == "the line was refused"*"from bash refused.sh"* ]] && echo ok || echo "it said '$cost'")"
  each_said 13 ""
  check "and a row with no command to judge fails (#5901)" "$([ -n "$cost" ] && [ "$cost" != ok ] && [ ! -s "$probe/cost.log" ] && echo ok || echo "it said '$cost'")"
}

cost_folder_case() {
  local ceiling cost="" dearest="" dearest_cache="" each_units=""
  ceiling="$(cost_limit own-suite-folder)"
  cost_each own-suite-folder "$HOOK" "$ceiling" "${own_commands:-}" SLACK_GATE_COST_UNIT="$(cost_unit own-suite-folder)" SLACK_GATE_COST_CWD="$REPO" SLACK_GATE_COST_ATTEMPTS=1 HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000
  folder_units="$each_units"
  live_case "each command that starts test-slack-drafts-only-gate.sh or one of its cost suites is judged from the repository folder, the dearest read against $ceiling units, and no run fails on its reading (#4991, #5901)" "$cost"
}
