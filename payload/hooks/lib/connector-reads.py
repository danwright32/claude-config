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
CHANGE_WORDS |= {
    "drop", "modify", "change", "alter", "truncate", "destroy", "erase", "wipe", "append", "duplicate", "clone", "copy",
    "transfer", "refund", "charge", "pay", "buy", "purchase", "invite", "block", "unblock", "ban", "mute", "lock", "unlock",
    "reopen", "resolve", "dismiss", "acknowledge", "snooze", "flush", "kill", "terminate", "restart", "reboot",
}
REQUEST_KEYS = {"url", "body", "headers", "mutation"}
READING_METHODS = {"get", "head"}
LONGEST_READ_VALUE = 20000
SQL_WORD = re.compile(r"\w+(?:-\w+)*")
SQL_QUOTED_OR_COMMENT = re.compile(r"'[^']*'|\"[^\"]*\"|--[^\n]*")
SQL_QUOTING_UNSURE = ("\\", "/*", "#", "$$", "`")
SQL_WRITES = {
    "insert", "update", "delete", "merge", "upsert", "replace", "create", "drop", "alter", "truncate", "grant", "revoke",
    "call", "copy", "exec", "execute", "do", "vacuum", "refresh", "put", "remove", "undrop", "reindex", "comment", "unload",
}
SQL_WRITE_PAIRS = {("insert", "into"), ("insert", "overwrite"), ("delete", "from"), ("merge", "into")}
SQL_OR_FORMS = {("or", "replace"), ("or", "ignore"), ("or", "alter"), ("or", "abort"), ("or", "fail"), ("or", "rollback")}
SQL_OPENINGS = {"select", "with", "explain"}
PROSE_AFTER = {
    "a", "an", "the", "my", "our", "your", "this", "that", "these", "those", "not", "i", "we", "you", "they", "it", "new",
    "how", "to", "on", "in", "of", "for", "and", "or", "is", "are",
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


def statement_words(text):
    return [w.lower() for w in SQL_WORD.findall(text)]


def statement_writes(said):
    if not said:
        return False
    after = said[3:] if tuple(said[1:3]) in SQL_OR_FORMS else said[1:]
    if said[0] in SQL_WRITES and after and after[0] not in PROSE_AFTER:
        return True
    if any(pair in SQL_WRITE_PAIRS for pair in zip(said, said[1:])):
        return True
    return said[0] in SQL_OPENINGS and ("into" in said or "update" in said and "set" in said)


def text_may_change(text, not_a_read):
    if len(text) > LONGEST_READ_VALUE:
        return True
    said = statement_words(text)
    if said and said[0] in SQL_OPENINGS and "(" in text and not_a_read(text) is not None:
        return True
    if "{" in text and ("mutation" in said or "subscription" in said):
        return True
    if said and said[0] in SQL_OPENINGS | SQL_WRITES and any(mark in text for mark in SQL_QUOTING_UNSURE):
        return bool(SQL_WRITES & set(said))
    return any(statement_writes(statement_words(s)) for s in SQL_QUOTED_OR_COMMENT.sub(" ", text).split(";"))


def may_change(tool_input, not_a_read):
    if any(REQUEST_KEYS & set(words(k)) for k in keys(tool_input)):
        return True
    for key, value in fields(tool_input):
        named = set(words(key))
        if named & {"method", "verb"} and str(value).lower() not in READING_METHODS:
            return True
        if isinstance(value, str) and ("uri" in named and value.strip().lower().startswith("http") or text_may_change(value, not_a_read)):
            return True
    return False


def is_read(tool, tool_input, not_a_read):
    """Whether an MCP tool only reads, by its name, and its call carries nothing that could change data.
    not_a_read is judge() in sql-read-only.py: None for a statement it shows to be a read, else why not."""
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
    return (len(said) > 1 or said[0] in READ_ALONE) and not may_change(tool_input, not_a_read)
