"""Which connector tools only read, by name. read-only-query-allow.sh approves a call is_read() is true of."""
import re

NAME_WORD = re.compile(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+")
READ_VERBS = {"get", "list", "fetch", "read", "search", "find", "lookup", "describe", "query"}
READ_ALONE = {"search", "find", "lookup"}
READ_NAMES = {"soql query"}
CHANGE_WORDS = {
    "and", "or", "then", "create", "update", "upsert", "insert", "add", "delete", "remove", "set", "reset", "send",
    "write", "edit", "save", "run", "execute", "invoke", "upload", "share", "publish", "deploy", "apply", "merge",
    "cancel", "pause", "claim", "rotate",
}
NOUNS = re.compile(r"\b(?:public and private|rule set|simulation run)\b")
SECRET_WORDS = {
    "key", "keys", "secret", "secrets", "credential", "credentials", "password", "passwords", "token", "tokens",
    "kubeconfig",
}
BROWSER_WORDS = {"chrome", "browser", "playwright"}
BETTER_STACK_READS = set("""
alert alerts application application_fields applications dashboard dashboard_chart dashboard_charts dashboard_templates
dashboards documentation documentation_article error error_comments errors escalation_policies escalation_policy
exploration explorations explore_logs_query_help chart_alert_help chart_building_help dashboard_query_help
errors_query_help metrics_query_help query_help replays_query_help heartbeat heartbeat_availability heartbeats incident
incident_comments incident_timeline incidents log_pattern log_patterns metric metrics monitor monitor_availability
monitor_response_times monitors on_call_events on_call_schedule on_call_schedules releases service services
source source_field_values source_fields source_group source_groups sources status_page status_pages status_report
status_reports status_updates team_members teams trace traces
""".split())


def words(name):
    return [w.lower() for w in NAME_WORD.findall(name)]


def carries_sql(tool_input):
    return isinstance(tool_input, dict) and any("sql" in words(k) for k in tool_input if isinstance(k, str))


def is_read(tool, tool_input):
    """Whether an MCP tool only reads, by its name, and its call carries no SQL."""
    server, sep, name = tool.rpartition("__")
    if not sep or not server.startswith("mcp__") or carries_sql(tool_input):
        return False
    owner, said = set(words(server)), words(name)
    if owner & BROWSER_WORDS:
        return False
    if "betterstack" in re.sub(r"[^a-z0-9]", "", server.lower()) and name in BETTER_STACK_READS:
        return True
    while said and said[0] in owner and said[0] not in READ_VERBS:
        said = said[1:]
    if " ".join(said) in READ_NAMES:
        return True
    judged = NOUNS.sub("noun", " ".join(said)).split()
    if not said or said[0] not in READ_VERBS or set(judged) & (CHANGE_WORDS | SECRET_WORDS):
        return False
    return len(said) > 1 or said[0] in READ_ALONE
