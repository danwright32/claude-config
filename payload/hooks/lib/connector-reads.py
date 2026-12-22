"""Which connector tools only read, by name. read-only-query-allow.sh approves a call is_read() is true of."""
import re

NAME_WORD = re.compile(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+")
READ_VERBS = {"get", "list", "fetch", "read", "search", "find", "lookup", "describe", "query"}
READ_ALONE = {"search", "find", "lookup"}
READ_NAMES = {"soql query"}
CHANGE_WORDS = {
    "and", "or", "then", "create", "update", "upsert", "insert", "add", "delete", "remove", "set", "reset", "send",
    "write", "edit", "save", "run", "execute", "invoke", "upload", "share", "publish", "deploy", "apply", "merge",
    "cancel", "pause", "claim", "rotate", "replace", "archive", "unarchive", "subscribe", "unsubscribe", "move", "rename",
    "assign", "unassign", "post", "put", "patch", "restore", "trash", "purge", "clear", "close", "start", "stop",
    "approve", "reject", "import", "register", "revoke", "grant", "enable", "disable", "submit", "trigger", "mark",
}
REQUEST_KEYS = {"url", "uri", "body", "headers", "mutation"}
READING_METHODS = {"get", "head"}
SQL_COMMENT = re.compile(r"/\*.*?\*/|--[^\n]*", re.S)
SQL_OBJECT = r"(?:table|view|index|schema|database|function|procedure|role|user|policy|trigger|type|sequence|warehouse|stage|task)\b"
WRITES_DATA = re.compile(r"\binsert\s+(?:overwrite\s+)?into\b|\bupdate\s+[^;]*?\sset\s|\bdelete\s+from\b|\bmerge\s+into\b"
                         r"|\bselect\b[^;]*\binto\s"
                         r"|\bcreate\s+(?:or\s+replace\s+)?(?:\w+\s+){0,2}" + SQL_OBJECT +
                         r"|\b(?:drop|alter)\s+(?:\w+\s+)?" + SQL_OBJECT +
                         r"|(?:^|;)\s*(?:truncate|grant|revoke|call|copy|exec|execute|do|vacuum|refresh|put|remove)\s+\S", re.I)
GRAPHQL_CHANGE = re.compile(r"\b(?:mutation|subscription)\b\s*\w*\s*(?:\([^)]*\)\s*)?\{", re.I)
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


def fields(value, key=""):
    if isinstance(value, dict):
        for k, v in value.items():
            yield from fields(v, str(k))
    elif isinstance(value, list):
        for v in value:
            yield from fields(v, key)
    else:
        yield key, value


def keys(value):
    if isinstance(value, dict):
        for k, v in value.items():
            yield str(k)
            yield from keys(v)
    elif isinstance(value, list):
        for v in value:
            yield from keys(v)


def may_change(verb, tool_input):
    if any(REQUEST_KEYS & set(words(k)) for k in keys(tool_input)):
        return True
    for key, value in fields(tool_input):
        if key.lower() == "method" and str(value).lower() not in READING_METHODS:
            return True
        if isinstance(value, str) and (GRAPHQL_CHANGE.search(value) or verb == "query" and WRITES_DATA.search(SQL_COMMENT.sub(" ", value))):
            return True
    return False


def is_read(tool, tool_input):
    """Whether an MCP tool only reads, by its name, and its call carries nothing that could change data."""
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
    return (len(said) > 1 or said[0] in READ_ALONE) and not may_change(said[0], tool_input)
