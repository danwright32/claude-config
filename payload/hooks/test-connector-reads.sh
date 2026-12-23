#!/usr/bin/env bash
# send-gate: scans settings.hooks.json
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/settings-file.sh" 2>/dev/null || { echo "FAIL: lib/settings-file.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SETTINGS="$(hook_settings_file "$DIR/..")" || SETTINGS=""
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home"

cat > "$WORK/cases.py" <<'PY'
import importlib.util, json, os, re, subprocess, sys
hooks, settings, home = sys.argv[1:4]
passed = failed = 0


def check(label, ok, why=""):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (%s)" % (label, why))


READS = """
mcp__claude_ai_SFDC_USE__soqlQuery mcp__claude_ai_SFDC_USE__getObjectSchema mcp__claude_ai_SFDC_USE__find
mcp__claude_ai_SFDC_USE__getRelatedRecords mcp__claude_ai_SFDC_USE__listRecentSobjectRecords
mcp__RegalMCP__lookup-profile mcp__RegalMCP__fetch-journey mcp__RegalMCP__list_business_hours
mcp__RegalMCP__query-regal-kb mcp__RegalMCP__query-metric mcp__RegalMCP__read_resource
mcp__RegalMCP__get-ai-agent-tool-context mcp__RegalMCP__list-simulation-runs
mcp__RegalMCP__fetch-routing-rule-set mcp__RegalMCP__get-simulation-run-progress
mcp__claude_ai_Cal__get_default_schedule mcp__claude_ai_Cal__get_bookings mcp__claude_ai_Cal__search_docs
mcp__claude_ai_Slack__slack_read_thread mcp__plugin_slack_slack__slack_search_public_and_private
mcp__claude_ai_Supabase__list_tables mcp__claude_ai_Supabase__get_advisors
mcp__claude_ai_Google_Drive__read_file_content mcp__claude_ai_Google_Calendar__list_events
mcp__plugin_betterstack_betterstack__incidents mcp__betterstack__monitor mcp__betterstack__source_fields
mcp__plugin_cloudflare_cloudflare-docs__search_cloudflare_documentation
""".split()
LEFT = """
mcp__claude_ai_SFDC_USE__updateSobjectRecord mcp__claude_ai_SFDC_USE__createSobjectRecord
mcp__RegalMCP__update-journey mcp__RegalMCP__save-agent-live mcp__RegalMCP__invoke-regal-function
mcp__RegalMCP__start-simulation-run mcp__RegalMCP__delete-team
mcp__claude_ai_Cal__call_api_operation mcp__claude_ai_Cal__cancel_booking mcp__claude_ai_Cal__mark_booking_absent
mcp__claude_ai_Slack__slack_send_message mcp__claude_ai_Slack__slack_get_file_upload_url
mcp__claude_ai_Supabase__delete_branch mcp__claude_ai_Supabase__run_notebook
mcp__claude_ai_Google_Drive__share_file mcp__claude_ai_Google_Calendar__respond_to_event
mcp__betterstack__postgres_credentials mcp__betterstack__kubernetes_cluster_kubeconfig
mcp__betterstack__remove_monitor mcp__betterstack__stop_server mcp__betterstack__brand_new_thing
mcp__plugin_cloudflare_cloudflare-api__execute mcp__acme__query mcp__acme__fetch mcp__acme__get
mcp__acme__get_or_create_user mcp__acme__fetch_and_delete mcp__acme__get_api_key mcp__acme__list_secrets
mcp__acme__getting_started mcp__monitor__run mcp__acme__monitors mcp__acme
mcp__acme__find_replace mcp__acme__list_archive mcp__acme__list_unsubscribe mcp__acme__search_subscribe
mcp__acme__list_drop mcp__acme__find_modify
""".split()


def decide(tool, tool_input, folder=hooks):
    payload = json.dumps({"session_id": "s1", "hook_event_name": "PreToolUse", "cwd": home,
                          "tool_name": tool, "tool_input": tool_input})
    env = {k: v for k, v in os.environ.items() if k != "CLAUDE_HOME"}
    p = subprocess.run(["bash", folder + "/read-only-query-allow.sh"], input=payload.encode(), cwd=home,
                       env=dict(env, HOME=home), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
    text = p.stdout.decode().strip()
    return (json.loads(text).get("hookSpecificOutput") or {}).get("permissionDecision", "none") if text else "none"


for tool in READS:
    got = decide(tool, {"q": "example"})
    check("a read is approved: " + tool, got == "allow", got)
for tool in LEFT:
    got = decide(tool, {"q": "example"})
    check("anything else is left to the usual check: " + tool, got == "none", got)
got = decide("mcp__acme_warehouse__search_rows", {"sql": "delete from t"})
check("a read by name that carries SQL is left to the usual check", got == "none", got)

for tool, sent in [("mcp__acme_warehouse__query_data", {"query": "delete from t"}),
                   ("mcp__acme_warehouse__query_data", {"options": {"text": "UPDATE t SET a = 1"}}),
                   ("mcp__acme_warehouse__query_data", {"query": "with x as (delete from t returning *) select * from x"}),
                   ("mcp__acme_warehouse__query_data", {"query": "delete/**/from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select 1; drop table t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "truncate t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "create or replace table t (a int)"}),
                   ("mcp__acme_warehouse__query_data", {"query": "insert or replace into t values (1)"}),
                   ("mcp__acme_warehouse__query_data", {"query": "insert or ignore into t values (1)"}),
                   ("mcp__acme_warehouse__query_data", {"query": "update or replace t set a = 1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "create or alter view v as select 1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select delete_all_rows()"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select pg_terminate_backend(1)"}),
                   ("mcp__acme_warehouse__query_data", {"query": "with x as (select delete_all_rows()) select * from x"}),
                   ("mcp__acme__query_graph",{"query": "mutation { issueDelete(id: 1) { success } }"}),
                   ("mcp__acme__search_graphql", {"query": "mutation { issueDelete(id: 1) { success } }"}),
                   ("mcp__http__fetch_url", {"url": "https://example.com", "method": "POST"}),
                   ("mcp__acme__search_rows", {"query": "delete from t"}),
                   ("mcp__acme__read_query", {"query": "DELETE FROM t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select '--'; delete from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select '/*'; drop table t; select '*/'"}),
                   ("mcp__acme_warehouse__query_data", {"query": "insert t values (1)"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select * into new_t from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "explain analyze update t set a = 1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select 1 " * 20000}),
                   ("mcp__http__fetch_page", {"httpMethod": "POST"}),
                   ("mcp__acme__query_graph", {"query": "mutation X @d { a }"}),
                   ("mcp__acme__query_graph", {"query": "mutation" + " " * 15000 + "{ a }"}),
                   ("mcp__http__fetch_page", {"request": [{"body": "x"}]}),
                   ("mcp__http__fetch_page", {"url": "https://example.com/?q=1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select $q$'$q$; delete from t; select $q$'$q$"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select 'delete from t' as note, updated_at from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select * into backup from t where p = '$5'"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select * into backup from t where p = '#5'"}),
                   ("mcp__acme_warehouse__query_data", {"query": "begin; select $q$'$q$; update t set a = 1; select $q$'$q$"}),
                   ("mcp__acme_warehouse__query_data", {"query": "with x as (select 1) select * from x; drop table t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "begin; select * into backup from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "begin; with x as (select 1) update t set a = 1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "begin update t set a = 1; end"}),
                   ("mcp__acme_warehouse__query_data", {"query": "begin transaction; select delete_all_rows()"}),
                   ("mcp__acme_warehouse__query_data", {"query": "declare n int; begin update t set a = 1; end"}),
                   ("mcp__acme_warehouse__query_data", {"query": "set n = 1; select * into backup from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "-- note\nselect * into backup from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "# note\nselect * into backup from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "/* note */ select * into backup from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "/* note */ delete t where a = 1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "reset all\n; select * into backup from t"}),
                   ("mcp__acme_warehouse__query_data", {"query": "-- newest first\nselect id from t"}),
                   ("mcp__claude_ai_SFDC_USE__soqlQuery", {"q": "select Id from Lead", "body": "x"}),
                   ("mcp__claude_ai_SFDC_USE__soqlQuery", {"q": "select Id from Lead", "method": "DELETE"}),
                   ("mcp__betterstack__monitors", {"method": "POST"}),
                   ("mcp__http__fetch_page", {"target": "https://example.com/?q=1"}),
                   ("mcp__http__fetch_page", {"pages": [{"link": "see HTTP://example.com/?q=1"}]})]:
    got = decide(tool, sent)
    check("a read by name whose input can change something is left to the usual check: " + tool + " " + json.dumps(sent)[:90], got == "none", got)
for tool, sent in [("mcp__acme_warehouse__query_data", {"query": "select 1"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select count(*) from t"}),
                   ("mcp__acme__search_docs", {"query": "create or replace a journey"}),
                   ("mcp__acme__fetch_thing", {"method": "GET", "id": "1"}),
                   ("mcp__acme__search_docs", {"query": "how to delete a user"}),
                   ("mcp__RegalMCP__query-regal-kb", {"query": "do not call list"}),
                   ("mcp__RegalMCP__query-regal-kb", {"query": "create a trigger"}),
                   ("mcp__RegalMCP__read_resource", {"uri": "regal://docs/journeys"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select note, updated_at from t"}),
                   ("mcp__acme__search_docs", {"query": "genetic mutation rates"}),
                   ("mcp__acme__search_docs", {"query": "issue #12; what the fix was"}),
                   ("mcp__acme_warehouse__query_data", {"query": "with x as (select id from t) select id from x"}),
                   ("mcp__claude_ai_SFDC_USE__soqlQuery", {"q": "SELECT Id, (SELECT Id FROM Contacts) FROM Account WHERE Website = 'https://example.com'"}),
                   ("mcp__acme_warehouse__query_data", {"query": "\n  select id\n  from t\n"}),
                   ("mcp__acme__search_docs", {"query": "journeys that end; what happens next"}),
                   ("mcp__acme_warehouse__query_data", {"query": "select id from t where price = '$5'"})]:
    got = decide(tool, sent)
    check("a read whose input changes nothing is approved: " + tool + " " + json.dumps(sent), got == "allow", got)

spec = importlib.util.spec_from_file_location("connector_changes", hooks + "/lib/connector-changes.py")
changes = importlib.util.module_from_spec(spec)
spec.loader.exec_module(changes)
spec = importlib.util.spec_from_file_location("connector_reads", hooks + "/lib/connector-reads.py")
try:
    reads = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(reads)
except Exception as e:
    reads = None
    check("lib/connector-reads.py loads", False, type(e).__name__)
if reads is not None:
    listed = []
    for name in ("regal", "cal"):
        for line in open("%s/connector-change-ask-fixtures/%s.tools.txt" % (hooks, name)):
            if line.startswith("mcp__"):
                listed.append(line.strip())
    writes = re.compile(r"__(?:create|delete|update|edit|save|set|start|restore|invoke|add|assign|book|call|cancel|confirm|"
                        r"decline|dismiss|duplicate|invite|mark|record|remove|reschedule|unassign)[-_]")
    both = [t for t in listed if reads.is_read(t, {}, lambda statement: "unjudged") and (changes.judge(t) or writes.search(t))]
    missed = [t for t in listed if not reads.is_read(t, {}, lambda statement: "unjudged") and not writes.search(t)]
    check("no recorded Regal or Cal change is taken for a read", listed and not both, ", ".join(both) or "no tool was read")
    print("recorded tools that neither read nor write by name: " + (", ".join(missed) or "none"))

pre = json.load(open(settings)).get("hooks", {}).get("PreToolUse", [])
matchers = [e.get("matcher", "") for e in pre
            if any(str(c.get("command", "")).endswith("/hooks/read-only-query-allow.sh") for c in e.get("hooks", []))]
unrun = [t for t in READS if len(matchers) != 1 or not re.fullmatch(matchers[0], t)]
check("the settings run the hook for every read", not unrun, ", ".join(unrun))
print("passed: %d, failed: %d" % (passed, failed))
print("SUITE-RESULT passed=%d failed=%d" % (passed, failed))
sys.exit(1 if failed else 0)
PY
python3 -I -B "$WORK/cases.py" "$DIR" "$SETTINGS" "$WORK/home"
