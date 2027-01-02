#!/usr/bin/env bash
# Every PreToolUse gate that can refuse a call is registered so that a gate Claude Code kills at its
# timeout BLOCKS the call rather than letting it through (claude-config#1899).
#
# Claude Code lets a PreToolUse call go ahead when a hook times out, crashes, cannot start or exits
# with any code other than 0 or 2, unless the hook is registered with "onFailure": "block" (hooks
# documentation, "Block the action when a hook fails"; measured on 2.1.312 on 2026-10-28 by the
# #1881 builder). Under load, which is when overruns happen, every gate without it failed open in
# silence. #1889 gave the scanners gate the field; this suite holds the rest to it.
#
# THE ONE PLACE THE CLASSIFICATION LIVES is the two lists below. Every PreToolUse hook in
# settings.hooks.json must be in exactly one of them, and a hook in none fails here, so a new hook
# cannot arrive unclassified and so unchecked (L96).
#
#   REFUSING   can refuse the call (exit 2, or a deny decision) and is registered with onFailure
#              block, so a killed or crashed gate is a refused call, never a passed one.
#   ADVISORY   never refuses: it only advises, rewrites or records. onFailure block would turn a slow
#              advisory hook into one that blocks work, so it must NOT carry it, and this suite also
#              checks the script holds no refusal, so a hook that starts refusing has to move.
#
# A gate that lets a call through because it could not judge says so with exit 0 and a JSON
# systemMessage (lib/hook-notice.sh, #1906, #1912), never exit 1, which onFailure block refuses.
# The four that used exit 1 for it (#735, #1065) moved off it in #1912 and are REFUSING now.
#
# Because onFailure block also blocks on ANY exit other than 0 or 2, a refusing gate that stumbles on
# an ordinary call would now block every call it is registered for. So each REFUSING gate is also
# run on an ordinary call for every tool its matcher names, and must exit 0 and print nothing that
# could be mistaken for broken JSON. The probe is seen to catch a stray exit 1 and a broken JSON
# line on stubs first (L1).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }

REFUSING=(
  push-scope-notice.sh
  check-style-guide.sh
  check-grep-quiet-invert.sh
  check-duplication.sh
  check-deferrals.sh
  check-doc-issue-refs.sh
  check-bundle-budget.sh
  check-closing-keyword.sh
  block-red-merge.sh
  design-score-gate.sh
  pr-review-gate.sh
  pr-review-push-gate.sh
  review-before-pr-gate.sh
  require-changelog-tag.sh
  check-closing-merge.sh
  check-work-names-merge.sh
  lessons-merge-gate.sh
  check-work-names-publish.sh
  require-verification-run.sh
  require-issue-fields.sh
  linux-sections-before-push.sh
  scanners-before-push.sh
  payload-write-gate.sh
  check-add-scope.sh
  no-verify-gate.sh
  amend-force-push-gate.sh
  env-print-gate.sh
  temp-worktree-gate.sh
  fresh-worktree-base-gate.sh
  builder-project-rules-gate.sh
  check-rtk-init.sh
  check-zsh-builtins.sh
  check-zsh-words.sh
  check-command-rules.sh
  check-screenshot-window.sh
  check-wrapped-commands.sh
  stacked-branch-delete-gate.sh
  superseded-rerun-gate.sh
  scratchpad-subagent-gate.sh
  monitor-action-gate.sh
  handback-claims-gate.sh
  agent-leftovers-gate.sh
  builder-handback-check.sh
  playwright-subagent-gate.sh
  chrome-subagent-tab-gate.sh
  chrome-loopback-post-gate.sh
  no-session-link-in-comments.sh
  announce-label-ask.sh
  slack-drafts-only-gate.sh
  builder-model-gate.sh
  # It asks rather than refuses, but it fails closed (#2521): a crash or a timeout must stop a
  # database write, never let it through unasked.
  db-write-ask.sh
  # It asks before a connector tool deletes or changes something live, and refuses that call while
  # Dan is asleep (#3618): a crash or a timeout must stop the call, never let it through unasked.
  connector-change-ask.sh
  # It asks before a skill shipped by an MCP server loads, and refuses that load while Dan is
  # asleep (#3615): a crash or a timeout must stop the load, never let it through unasked.
  server-skill-ask.sh
  require-tests-before-push.sh
  simplify-before-push.sh
  check-public-assets.sh
  check-gh-watch-interval.sh
  check-gh-view-comments.sh
)

# Never refuses: rtk-rewrite.sh rewrites a command for rtk and passes every one through, and
# lessons-advisory.sh hands the push its matching lessons as context and exits 0 by design (its
# header: "ADVISORY, never blocking"). read-only-query-allow.sh only approves a read or says
# nothing, so a crash or a timeout must leave the call to the usual check, never refuse it (#2343).
ADVISORY=(
  rtk-rewrite.sh
  lessons-advisory.sh
  read-only-query-allow.sh
  # It tells the session a review comes after its pull request opened, and never refuses the
  # Agent call it is registered on (#4358).
  review-after-pr-nudge.sh
  slack-message-gate.sh
)

. "$DIR/lib/settings-file.sh" 2>/dev/null || { echo "FAIL: lib/settings-file.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
REG="$(hook_settings_file "$DIR/..")" || REG=""
if [ -z "$REG" ] || ! command -v python3 >/dev/null 2>&1; then
  # Said out loud rather than skipped in silence (L98): with no hooks block there is nothing to judge.
  echo "FAIL: no settings.hooks.json or settings.json beside $DIR, or no python3, so no registration was checked"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# One line per PreToolUse registration: <script>\t<onFailure or ->\t<matcher>
ROWS="$(python3 - "$REG" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for group in d.get("hooks", {}).get("PreToolUse", []):
    m = group.get("matcher", "")
    for h in group.get("hooks", []):
        cmd = h.get("command", "")
        script = cmd.split()[0].rsplit("/", 1)[-1] if cmd else ""
        print("%s\t%s\t%s" % (script, h.get("onFailure", "-"), m))
PY
)"

in_list(){ # in_list <name> <array items...>
  local n="$1"; shift
  local x; for x in "$@"; do [ "$x" = "$n" ] && return 0; done; return 1
}

# Code lines only, so a comment that names exit 1 or a deny decision is not read as one.
code_of(){ grep -v -E '^[[:space:]]*#' "$DIR/$1" 2>/dev/null; }

# --- every PreToolUse hook is classified, and every list entry is registered ---------------------
registered=()
while IFS=$'\t' read -r script onfail matcher; do
  [ -n "$script" ] || continue
  registered+=("$script")
  n=0
  in_list "$script" "${REFUSING[@]}" && n=$((n + 1))
  in_list "$script" "${ADVISORY[@]}" && n=$((n + 1))
  if [ "$n" -eq 1 ]; then ok
  else bad "#1899 $script (PreToolUse, matcher $matcher) is in $n of the lists in $(basename "$0"), not exactly one. Read its exit paths and put it in REFUSING (it can refuse) or ADVISORY (it never refuses)."
  fi

  if in_list "$script" "${REFUSING[@]}"; then
    [ "$onfail" = "block" ] && ok \
      || bad "#1899 $script can refuse the call but its registration (matcher $matcher) has onFailure=$onfail, so Claude Code lets the call through when it kills the gate at its timeout. Add \"onFailure\": \"block\" to it in settings.hooks.json."
  elif in_list "$script" "${ADVISORY[@]}"; then
    [ "$onfail" != "block" ] && ok \
      || bad "#1899 $script never refuses, but its registration has onFailure block, so a slow or failed advisory run would now block the call. Remove it, or move the hook to REFUSING if it now refuses."
  fi
done <<< "$ROWS"

for s in "${REFUSING[@]}" "${ADVISORY[@]}"; do
  in_list "$s" "${registered[@]}" && ok \
    || bad "#1899 $s is listed in $(basename "$0") but registered for no PreToolUse event, so the list is stale. Take it out."
done

LEAST_LIMIT=30
command_or_file_hooks(){
  python3 - "$1" "$LEAST_LIMIT" "${ADVISORY[@]}" <<'PY'
import json, re, sys
settings, least, advisory = sys.argv[1], int(sys.argv[2]), set(sys.argv[3:])
TOOLS = ("Bash", "Monitor", "Edit", "Write", "MultiEdit", "NotebookEdit")
CLAUDE_CODE_DEFAULT = 600
with open(settings, encoding="utf-8") as f:
    groups = json.load(f)["hooks"]["PreToolUse"]
seen = set()
for group in groups:
    matcher = group.get("matcher", "")
    tools = [t for t in TOOLS if matcher in ("", "*") or re.fullmatch(matcher, t)]
    if not tools:
        continue
    for h in group.get("hooks", []):
        command = h.get("command", "")
        script = command.split()[0].rsplit("/", 1)[-1] if command else "(a hook with no command)"
        if h.get("onFailure") != "block":
            if script not in advisory:
                print("PASSES\t%s\t%s\t%s" % (script, h.get("onFailure", "-"), matcher))
            continue
        seen.update(tools)
        limit = h.get("timeout", CLAUDE_CODE_DEFAULT)
        whole = isinstance(limit, int) and not isinstance(limit, bool)
        kind = "HELD" if whole and limit >= least else "SHORT"
        print("%s\t%s\t%s\t%s" % (kind, script, json.dumps(limit), matcher))
for tool in TOOLS:
    if tool not in seen:
        print("UNGUARDED\t%s\t-\t-" % tool)
PY
}

cat > "$WORK/limits.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "/h/hooks/new-short.sh", "timeout": 29, "onFailure": "block"},
    {"type": "command", "command": "/h/hooks/at-least.sh", "timeout": 30, "onFailure": "block"},
    {"type": "command", "command": "/h/hooks/no-limit.sh", "onFailure": "block"},
    {"type": "command", "command": "/h/hooks/not-a-number.sh", "timeout": "60", "onFailure": "block"},
    {"type": "command", "command": "/h/hooks/new-passes.sh", "timeout": 60},
    {"type": "command", "command": "/h/hooks/rtk-rewrite.sh", "timeout": 5}]},
  {"matcher": "Bash|mcp__.*slack.*", "hooks": [{"type": "command", "command": "/h/hooks/one-of-two.sh", "timeout": 15, "onFailure": "block"}]},
  {"matcher": "Edit|Write", "hooks": [{"type": "command", "command": "/h/hooks/file-short.sh", "timeout": 10, "onFailure": "block"}]},
  {"matcher": "MultiEdit|NotebookEdit", "hooks": [{"type": "command", "command": "/h/hooks/at-least.sh", "timeout": 30, "onFailure": "block"}]},
  {"hooks": [{"type": "command", "command": "/h/hooks/every-tool.sh", "timeout": 10, "onFailure": "block"}]},
  {"matcher": "Skill|mcp__.*", "hooks": [{"type": "command", "command": "/h/hooks/other-tool.sh", "timeout": 10, "onFailure": "block"}]}
]}}
JSON
got="$(command_or_file_hooks "$WORK/limits.json" | sort | cut -f1-3 | tr '\t\n' ' ;')"
want='HELD at-least.sh 30;HELD at-least.sh 30;HELD no-limit.sh 600;PASSES new-passes.sh -;SHORT every-tool.sh 10;SHORT file-short.sh 10;SHORT new-short.sh 29;SHORT not-a-number.sh "60";SHORT one-of-two.sh 15;'
[ "$got" = "$want" ] && ok \
  || bad "#5138 canary: the reading of a made up settings file should be [$want] and is [$got]"
printf '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": []}]}}\n' > "$WORK/limits-none.json"
[ "$(command_or_file_hooks "$WORK/limits-none.json" | grep -c '^UNGUARDED')" = 6 ] && ok \
  || bad "#5138 canary: a settings file with no blocking hook should name all six tools as having none"

if limits="$(command_or_file_hooks "$REG")"; then ok; else
  limits=""; bad "#5138 the limits in $REG could not be read, so none was checked"
fi
held=0
while IFS=$'\t' read -r kind script said matcher; do
  case "$kind" in
    HELD) held=$((held + 1)); ok ;;
    SHORT) bad "#5138 $script can refuse a command or a file write, and its registration (matcher $matcher) gives it $said seconds, under $LEAST_LIMIT. On a busy Mac Claude Code stops a hook that short before it has run, and the harmless call is refused. Give it \"timeout\": $LEAST_LIMIT or more in settings.hooks.json." ;;
    PASSES) bad "#5138 $script runs before a command or a file write (matcher $matcher), is not in ADVISORY, and its registration has onFailure=$said, so a run stopped at its limit lets the call through. Add \"onFailure\": \"block\" to it in settings.hooks.json." ;;
    UNGUARDED) bad "#5138 no blocking hook was found for $script in $REG, so either the settings lost them or this reading no longer finds them" ;;
    *) bad "#5138 the reading of $REG gave a line it cannot: [$kind $script $said $matcher]" ;;
  esac
done <<< "$limits"
echo "  $held registrations that can refuse a command or a file write have $LEAST_LIMIT seconds or more"
nv_limits="$(awk -F'\t' '$2 == "no-verify-gate.sh" { print $1, $3 }' <<< "$limits" | sort -u)"
[ "$nv_limits" = "HELD 60" ] && ok \
  || bad "#5138 no-verify-gate.sh does the most work on an ordinary agent call and should have 60 seconds on every tool it runs before, not [$nv_limits]"

# --- each list's reason is still true of the script ----------------------------------------------
REFUSAL_RE='exit 2|permissionDecision.{0,12}deny|"decision"[[:space:]]*:[[:space:]]*"block"'
# The code is read into a variable before it is matched, never piped into grep -q, which can stop
# reading early and make the producer fail under pipefail (test-pipefail-shortcircuit.sh).
for s in "${ADVISORY[@]}"; do
  code="$(code_of "$s")"
  hit="$(grep -m1 -o -E "$REFUSAL_RE" <<< "$code")"
  if [ -n "$hit" ]; then
    bad "#1899 $s is listed as never refusing, but its code holds a refusal ($hit). Move it to REFUSING and give its registration onFailure block."
  else ok; fi
done

# --- the ordinary call probe ---------------------------------------------------------------------
# payloads <matcher> <agent id or empty>: one PreToolUse payload per line, one per tool the matcher
# names. A matcher alternative with no sample tool is printed as NOSAMPLE so it fails, never skipped.
payloads(){
  python3 - "$1" "$2" "$WORK" <<'PY'
import json, re, sys
matcher, agent, work = sys.argv[1], sys.argv[2], sys.argv[3]
samples = {
    "Bash": {"command": "ls"},
    "Edit": {"file_path": work + "/probe.txt", "old_string": "a", "new_string": "b"},
    "Write": {"file_path": work + "/probe.txt", "content": "a"},
    "MultiEdit": {"file_path": work + "/probe.txt", "edits": [{"old_string": "a", "new_string": "b"}]},
    "NotebookEdit": {"notebook_path": work + "/probe.ipynb", "new_source": "a"},
    "Monitor": {"command": "ls", "description": "probe"},
    "SubagentHandback": {"message": "Done."},
    "EnterWorktree": {"name": "probe"},
    "mcp__playwright__browser_snapshot": {},
    "mcp__plugin_playwright_playwright__browser_snapshot": {},
    "mcp__claude-in-chrome__navigate": {"url": "https://example.com"},
    # After navigate, so the tab gate is still probed with navigate; the loopback post gate's matcher
    # names only the javascript tool and browser_batch, so it takes this one (#2774).
    "mcp__claude-in-chrome__javascript_tool": {"action": "javascript_exec", "text": "document.title", "tabId": 7},
    # For the Slack drafts only gate an ordinary Slack call is a read, since it refuses every send
    # (#2302). It sits ahead of the send so a matcher naming any Slack tool is probed with the read;
    # the session link gate's matcher names only send tools, so its probe still takes the send.
    "mcp__claude_ai_Slack__slack_read_channel": {"channel_id": "C0"},
    "mcp__plugin_slack_slack__slack_send_message": {"channel_id": "C0", "message": "hello"},
    # For the database write question (#2521) an ordinary call is a read, which it passes; the
    # Salesforce write is probed with no settings.local.json under the probe HOME, so it says nothing.
    "mcp__claude_ai_Supabase__execute_sql": {"project_id": "probe", "query": "select 1"},
    "mcp__claude_ai_SFDC_USE__createSobjectRecord": {"sobjectType": "Account", "fields": {}},
    # For the builder model gate (#2027) an ordinary Agent call is a read only one, which it passes.
    "Agent": {"description": "probe", "prompt": "find it", "subagent_type": "Explore"},
    # For the server skill question (#3615) an ordinary Skill call is one of Dan's own skills, which
    # it passes in silence.
    "Skill": {"skill": "next-issue", "args": "probe"},
}
def top_level_alternatives(rx):
    # Split on the bars outside any group, so "a|b_(c|d)" is two alternatives, not three.
    out, depth, cur = [], 0, ""
    for ch in rx:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "|" and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    out.append(cur)
    return out

seen = set()
for alt in top_level_alternatives(matcher or ".*"):
    hits = [t for t in samples if re.fullmatch(alt, t)]
    if not hits:
        print("NOSAMPLE\t" + alt)
        continue
    for t in hits[:1]:
        if t in seen:
            continue
        seen.add(t)
        p = {"session_id": "probe", "transcript_path": work + "/none.jsonl", "cwd": work,
             "hook_event_name": "PreToolUse", "tool_name": t, "tool_input": samples[t]}
        if agent:
            p["agent_id"] = agent
            p["agent_transcript_path"] = work + "/none-agent.jsonl"
        print(t + "\t" + json.dumps(p))
PY
}

# probe <script path> <payload> <allowed codes, e.g. "0" or "0 2">: prints why it would fail, or nothing.
probe(){
  local out rc
  out="$(cd "$WORK" && printf '%s' "$2" | HOME="$WORK/home" bash "$1" 2>/dev/null)"; rc=$?
  case " $3 " in *" $rc "*) ;; *) echo "exited $rc"; return ;; esac
  case "$out" in
    '{'*) printf '%s' "$out" | python3 -c 'import json, sys; json.load(sys.stdin)' 2>/dev/null \
      || echo "printed output that starts like JSON and does not parse: ${out:0:200}" ;;
  esac
}
mkdir -p "$WORK/home"

# The probe is seen to fail first, on stubs, so a quiet probe means the gates passed (L1).
printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 1\n' > "$WORK/stub-exit1.sh"
printf '#!/usr/bin/env bash\ncat >/dev/null\necho "{not json"\nexit 0\n' > "$WORK/stub-badjson.sh"
printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n' > "$WORK/stub-clean.sh"
sample="$(payloads Bash "" | cut -f2-)"
[ -n "$(probe "$WORK/stub-exit1.sh" "$sample" "0")" ] && ok || bad "#1899 canary: the probe did not catch a gate that exits 1 on an ordinary call"
[ -n "$(probe "$WORK/stub-badjson.sh" "$sample" "0")" ] && ok || bad "#1899 canary: the probe did not catch a gate that prints broken JSON"
[ -z "$(probe "$WORK/stub-clean.sh" "$sample" "0")" ] && ok || bad "#1899 control: the probe failed a stub that exits 0 in silence"
[ -n "$(payloads 'NoSuchTool' "" | grep '^NOSAMPLE')" ] && ok || bad "#1899 canary: a matcher naming a tool with no sample was not reported"

probed=0
while IFS=$'\t' read -r script onfail matcher; do
  in_list "$script" "${REFUSING[@]}" || continue
  for agent in "" "probe-agent"; do
    # The main session's ordinary call must pass. A subagent's may be refused (the Playwright gate
    # refuses every one), but never fail any other way.
    allowed="0"; who="the main session"
    [ -n "$agent" ] && { allowed="0 2"; who="a subagent"; }
    # A matcher the sample builder cannot read is a failure, never a gate quietly left unprobed (L98).
    calls="$(payloads "$matcher" "$agent" 2>&1)" \
      || { bad "#1899 $script: the matcher '$matcher' could not be read to build sample calls: ${calls:0:300}"; continue; }
    [ -n "$calls" ] || { bad "#1899 $script: no sample call was built for the matcher '$matcher'"; continue; }
    while IFS=$'\t' read -r tool p; do
      if [ "$tool" = NOSAMPLE ]; then
        bad "#1899 $script: its matcher alternative '$p' names no tool this suite has a sample call for. Add one to payloads() so the gate is probed."
        continue
      fi
      probed=$((probed + 1))
      [ -z "$agent" ] && printf '%s\t%s\n' "$script" "$tool" >> "$WORK/received.tsv"
      why="$(probe "$DIR/$script" "$p" "$allowed")"
      [ -z "$why" ] && ok \
        || bad "#1899 $script, registered with onFailure block, $why on an ordinary $tool call from $who, so Claude Code would block every such call. Make that path exit 0."
    done <<< "$calls"
  done
done <<< "$ROWS"

# #2350: each gate is sent the FIRST sample its matcher matches, so moving a sample in payloads()
# would quietly hand a gate a different call and weaken what this suite checks (the Slack drafts only
# gate is probed with a read only because that sample sits before the send). This names the tools
# each gate is expected to receive from the main session. A gate not listed must get only Bash.
EXPECTED_SAMPLES="payload-write-gate.sh Bash,Edit,Write,MultiEdit,NotebookEdit
no-verify-gate.sh Bash,Edit,Write,MultiEdit,NotebookEdit
lessons-merge-gate.sh Bash,Edit,Write,MultiEdit,NotebookEdit
scratchpad-subagent-gate.sh Write,Bash
temp-worktree-gate.sh Bash,EnterWorktree
fresh-worktree-base-gate.sh Edit,Write,MultiEdit,NotebookEdit
builder-project-rules-gate.sh Edit,Write,MultiEdit,NotebookEdit
monitor-action-gate.sh Monitor
handback-claims-gate.sh SubagentHandback
agent-leftovers-gate.sh SubagentHandback
builder-handback-check.sh SubagentHandback
playwright-subagent-gate.sh mcp__playwright__browser_snapshot,mcp__plugin_playwright_playwright__browser_snapshot
chrome-subagent-tab-gate.sh mcp__claude-in-chrome__navigate
chrome-loopback-post-gate.sh mcp__claude-in-chrome__javascript_tool
builder-model-gate.sh Agent
no-session-link-in-comments.sh Bash,mcp__plugin_slack_slack__slack_send_message
announce-label-ask.sh Bash,Edit,Write,MultiEdit,NotebookEdit
slack-drafts-only-gate.sh Bash,mcp__claude_ai_Slack__slack_read_channel
db-write-ask.sh Bash,Edit,Write,MultiEdit,mcp__claude_ai_Supabase__execute_sql,mcp__claude_ai_SFDC_USE__createSobjectRecord,mcp__playwright__browser_snapshot
connector-change-ask.sh mcp__playwright__browser_snapshot
server-skill-ask.sh Skill"
if [ -s "$WORK/received.tsv" ]; then
  received_gates="$(cut -f1 "$WORK/received.tsv" | awk '!seen[$0]++')"
  while IFS= read -r script; do
    want="$(grep -m1 -F "$script " <<< "$EXPECTED_SAMPLES" | cut -d' ' -f2)"
    [ -n "$want" ] || want="Bash"
    got="$(awk -F'\t' -v s="$script" '$1 == s { printf "%s%s", sep, $2; sep = "," }' "$WORK/received.tsv")"
    [ "$got" = "$want" ] && ok \
      || bad "#2350 $script was sent the samples '$got' but is expected to get '$want'. A sample moved in payloads(), so this gate is probed with a different call than the suite means it to be."
  done <<< "$received_gates"
else
  bad "#2350 no gate recorded which sample it was sent, so the expected sample table was never checked"
fi

# Judged by the count it ran (L288): every refusing gate is probed at least once from the main
# session and once from a subagent, so fewer probes than that means some gate was never run.
if [ "$probed" -ge $(( ${#REFUSING[@]} * 2 )) ]; then ok
else bad "#1899 only $probed ordinary calls were probed for ${#REFUSING[@]} refusing gates, fewer than two each, so some gate was never run"
fi
echo "  probed $probed ordinary calls across ${#REFUSING[@]} refusing gates"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
