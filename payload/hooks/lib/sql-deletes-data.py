import importlib.util
import json
import os
import re
import sys

CLEAN, DELETES, UNKNOWN, EXEMPT = "clean", "deletes", "unknown", "exempt"
WIRES, RUNS, FIRES = "wires", "runs", "fires"
SETTLE_MAX = 8
FILE_MAX = 4 << 20
SHOWN = 200
DEPTH_MAX = 6
PUSH_FLAGS = {"--linked", "--yes", "--workdir", "--debug", "--include-all"}
TARGET_FLAGS = {"--linked", "--db-url", "--project-ref"}
TRUE_WORDS = {"true", "1", "t"}
DRY_HINT = ("Run `supabase db push --dry-run` in that directory first, as the whole of its command with only "
            "cd before it and the push's own flags, then send the push again")
NIGHT_TOOLS = {"execute_sql", "apply_migration"}
NIGHT_UNREAD = {
    "merge_branch": ("merge a database branch with merge_branch", "it applies the migrations of a branch to its production project,"),
    "rebase_branch": ("rebase a database branch with rebase_branch", "it runs production's newer migrations on a branch,"),
    "run_notebook": ("run a saved notebook with run_notebook", "it runs the statements saved in a notebook,"),
}
UNREAD_WHY = " and those are not in the call for the reader of what it deletes to read"
NIGHT_NAMES = ("supabase", "psql")
NIGHT_PROGRAMS = re.compile(r"(?<![A-Za-z0-9_.-])(?:" + "|".join(NIGHT_NAMES) + r")(?![A-Za-z0-9_.-])")

_HIGH = "\x80-\U0010ffff"
_TOKEN = re.compile(
    r"(?P<ws>[ \t\n\r\f\v\ufeff]+)"
    r"|(?P<line>--[^\n\r]*)"
    r"|(?P<block>/\*)"
    r"|(?P<estr>[eE]')"
    r"|(?P<pstr>(?:[bBxXnN]|[uU]&)?')"
    r"|(?P<qid>(?:[uU]&)?\")"
    r"|(?P<dollar>\$(?:[A-Za-z_" + _HIGH + r"][A-Za-z_0-9" + _HIGH + r"]*)?\$)"
    r"|(?P<word>[A-Za-z_" + _HIGH + r"][A-Za-z_0-9$" + _HIGH + r"]*)"
    r"|(?P<num>[0-9]+(?:\.[0-9]*)?|\$[0-9]+)"
    r"|(?P<op>.)", re.S)
_ASCII_LOWER = {c: c + 32 for c in range(ord("A"), ord("Z") + 1)}

DROP_DELETES = {"table": "it drops a table (DROP TABLE)", "schema": "it drops a schema (DROP SCHEMA)",
                "database": "it drops a database (DROP DATABASE)",
                "owned": "it drops everything a role owns (DROP OWNED)"}
DROP_HARMLESS = {"function", "procedure", "routine", "aggregate", "policy", "trigger", "index", "view", "rule",
                 "type", "domain", "role", "user", "group", "publication", "cast", "operator", "statistics", "event"}
DROP_CASCADE_HARMLESS = {"policy", "trigger", "index", "rule"}
DROP_NO_DATA = {"constraint", "default", "not"}
COLUMN_KEEPS = {"default", "not", "expression", "identity"}
MEMBERSHIP_ALTERS = {"publication", "extension"}
NAMES_A_ROUTINE = {"function", "procedure", "routine", "aggregate"}
RUNS_NO_ROUTINE = {"grant", "revoke", "comment", "drop"}
READ_BODIES = {"plpgsql", "sql"}
EVERY_PLACE = None
RUNS_ITS_TEXT = {"schedule": ("cron", "command", -1), "schedule_in_database": ("cron", "command", 2),
                 "alter_job": ("cron", "command", 2), "dblink": (None, None, EVERY_PLACE),
                 "dblink_exec": (None, None, EVERY_PLACE), "dblink_send_query": (None, None, EVERY_PLACE),
                 "dblink_open": (None, None, EVERY_PLACE), "query_to_xml": (None, "query", 0),
                 "query_to_xmlschema": (None, "query", 0), "query_to_xml_and_xmlschema": (None, "query", 0),
                 "ts_stat": (None, "sqlquery", 0)}
NAMES_A_TABLE = {"into", "table", "only", "exists", "on", "references", "copy", "view", "with", "recursive", "analyze", "vacuum"}
PLAIN_VALUES = {"true", "false", "null", "default"}
ESCAPED_STRINGS = ("e", "E", "u", "U")
MADE_SKIPS = {"or", "replace", "constraint"}
TRIGGER_TYPES = {"trigger", "event_trigger"}
JOB_TABLE = ["cron", "job"]
JOB_TEXT = "command"
WRITES_A_ROW = {("insert", "into"), ("merge", "into")}
ENDS_A_SET = {"where", "from", "returning"}
MADE_ON_A_ROUTINE = {"event": "an event trigger", "aggregate": "an aggregate", "operator": "an operator",
                     "cast": "a cast"}
BLOCK_WORDS = {"then", "else", "elsif", "loop", "begin", "when"}
RUNS_NOTHING = {"create", "alter", "drop", "grant", "revoke", "comment", "set", "reset", "begin", "commit", "start",
                "end", "abort", "rollback", "savepoint", "release", "lock", "security", "notify", "listen",
                "unlisten", "discard", "show"}


class Unreadable(Exception):
    pass


def tokens(text):
    out = []
    i, n = 0, len(text)
    while i < n:
        m = _TOKEN.match(text, i)
        kind, j = m.lastgroup, m.end()
        if kind in ("ws", "line"):
            i = j
        elif kind == "block":
            depth, k = 1, j
            while depth:
                opens, closes = text.find("/*", k), text.find("*/", k)
                if closes < 0:
                    raise Unreadable("a /* comment that never closes")
                if 0 <= opens < closes:
                    depth, k = depth + 1, opens + 2
                else:
                    depth, k = depth - 1, closes + 2
            i = k
        elif kind == "estr":
            k = j
            while True:
                if k >= n:
                    raise Unreadable("a string that never closes")
                c = text[k]
                if c == "\\":
                    k += 2
                elif c == "'":
                    if text[k + 1:k + 2] == "'":
                        k += 2
                    else:
                        break
                else:
                    k += 1
            out.append(("string", text[j:k], i, k + 1))
            i = k + 1
        elif kind == "pstr":
            k = j
            while True:
                q = text.find("'", k)
                if q < 0:
                    raise Unreadable("a string that never closes")
                b = q - 1
                while b >= j and text[b] == "\\":
                    b -= 1
                if (q - 1 - b) % 2:
                    raise Unreadable("a string with a quote just after a backslash, which a database set to "
                                     "read backslashes as escapes reads on past")
                if text[q + 1:q + 2] == "'":
                    k = q + 2
                else:
                    break
            out.append(("string", text[j:q].replace("''", "'"), i, q + 1))
            i = q + 1
        elif kind == "qid":
            k = j
            while True:
                q = text.find('"', k)
                if q < 0:
                    raise Unreadable("a quoted name that never closes")
                if text[q + 1:q + 2] == '"':
                    k = q + 2
                else:
                    break
            out.append(("qident", text[j:q].replace('""', '"'), i, q + 1))
            i = q + 1
        elif kind == "dollar":
            tag = m.group()
            close = text.find(tag, j)
            if close < 0:
                raise Unreadable("a dollar quoted string that never closes")
            out.append(("dollar", text[j:close], i, close + len(tag)))
            i = close + len(tag)
        elif kind == "word":
            out.append(("word", m.group().translate(_ASCII_LOWER), i, j))
            i = j
        else:
            out.append((kind, m.group(), i, j))
            i = j
    return out


def _fragments(toks):
    out, now = [], []
    for t in toks:
        if t[0] == "op" and t[1] == ";":
            if now:
                out.append(now)
            now = []
        else:
            now.append(t)
    if now:
        out.append(now)
    return out


def _shown(text, frag):
    return " ".join(text[frag[0][2]:frag[-1][3]].split())[:SHOWN]


def _defined(frag, risky, depth):
    words = [t[1] if t[0] == "word" else None for t in frag]
    start = next((k for k, w in enumerate(words) if w == "create" and (k == 0 or words[k - 1] in BLOCK_WORDS)), None)
    if start is None:
        return None
    frag, words = frag[start:], words[start:]
    at = next((k for k in range(1, min(len(words), 4)) if words[k] in ("function", "procedure")), None)
    if at is None:
        return None
    name = None
    for k in range(at + 1, len(frag)):
        if frag[k][0] in ("word", "qident"):
            name = frag[k][1]
        elif not (frag[k][0] == "op" and frag[k][1] == "."):
            break
    if not name:
        return None
    gives, k = None, next((k for k in range(at + 1, len(words)) if words[k] == "returns"), len(frag)) + 1
    while k < len(frag) and frag[k][0] in ("word", "qident"):
        gives = frag[k][1]
        if not (k + 1 < len(frag) and frag[k + 1][0] == "op" and frag[k + 1][1] == "."):
            break
        k += 2
    language = None
    for k, w in enumerate(words):
        if w == "language" and k + 1 < len(frag) and frag[k + 1][0] in ("word", "string"):
            language = frag[k + 1][1].translate(_ASCII_LOWER)
    bodies = [frag[k][1] for k in range(1, len(frag)) if frag[k][0] in ("string", "dollar") and words[k - 1] == "as"]
    if language is not None and language not in READ_BODIES:
        risky.add(name)
    elif any(v != RUNS for body in bodies for v, _, _ in _findings(body, risky, depth + 1)):
        risky.add(name)
    return (name, gives) if name in risky and gives in TRIGGER_TYPES else None


def _runs(text, frag):
    head = frag[0][1] if frag[0][0] == "word" else None
    if head not in RUNS_NOTHING:
        return True
    if head != "create":
        return False
    words = [t[1] for t in frag[1:6] if t[0] == "word"]
    if "materialized" in words:
        return True
    d = 0
    for t in frag:
        if t[0] == "op" and t[1] == "(":
            d += 1
        elif t[0] == "op" and t[1] == ")":
            d = max(0, d - 1)
        elif d == 0 and t[0] == "word" and t[1] == "as" and "table" in words:
            return True
    return False


def _scan(text, frag, risky, depth, out):
    n = len(frag)
    merges = any(t[0] == "word" and t[1] == "merge" for t in frag)

    def word(k):
        return frag[k][1] if 0 <= k < n and frag[k][0] == "word" else None

    def kind(k):
        return frag[k][0] if 0 <= k < n else None

    def op(k):
        return frag[k][1] if 0 <= k < n and frag[k][0] == "op" else None

    def add(verdict, why):
        out.append((verdict, _shown(text, frag), why))

    def text_runner(k):
        if kind(k) not in ("word", "qident") or op(k + 1) != "(" or frag[k][1] not in RUNS_ITS_TEXT:
            return None
        name, first = frag[k][1], k
        if op(k - 1) == "." and kind(k - 2) in ("word", "qident"):
            schema, first = frag[k - 2][1], k - 2
            if RUNS_ITS_TEXT[name][0] not in (None, schema):
                return None
            name = schema + "." + name
        if word(first - 1) in NAMES_A_TABLE or names_a_routine(k):
            return None
        return name, RUNS_ITS_TEXT[frag[k][1]]

    def call_args(k):
        args, now, d = [], [], 0
        for j in range(k + 1, n):
            t = frag[j]
            if t[0] == "op" and t[1] == "(":
                d += 1
            elif t[0] == "op" and t[1] == ")":
                if d == 0:
                    return args + [now]
                d -= 1
            elif t[0] == "op" and t[1] == "," and d == 0:
                args.append(now)
                now = []
                continue
            now.append(t)
        return None

    def handed(name, spec, k):
        args = call_args(k + 1)
        if args is None:
            add(UNKNOWN, "it hands " + name + " text to run in a call that never closes, so the text cannot be read")
            return
        _, param, place = spec
        for at, a in enumerate(args):
            if (len(a) >= 3 and a[0][0] in ("word", "qident") and a[1][0] == "op" and a[2][0] == "op"
                    and a[1][1] + a[2][1] in ("=>", ":=")):
                if place is not EVERY_PLACE and a[0][1] != param:
                    continue
                a = a[3:]
            elif place is not EVERY_PLACE and at != (place if place >= 0 else len(args) + place):
                continue
            while (len(a) >= 4 and a[-1][0] == "word" and a[-2][0] == "op" and a[-2][1] == ":"
                   and a[-3][0] == "op" and a[-3][1] == ":"):
                a = a[:-3]
            if len(a) == 2 and a[0][0] == "op" and a[0][1] in "+-" and a[1][0] == "num":
                continue
            if not a or (len(a) == 1 and (a[0][0] == "num" or (a[0][0] == "word" and a[0][1] in PLAIN_VALUES))):
                continue
            if len(a) != 1 or a[0][0] not in ("string", "dollar"):
                add(UNKNOWN, "it hands " + name + ", which runs the text it is given, a value built as the "
                    "statement runs, so what that text does cannot be read")
                continue
            if a[0][0] == "string" and text[a[0][2]:a[0][2] + 1] in ESCAPED_STRINGS and "\\" in a[0][1]:
                add(UNKNOWN, "it hands " + name + ", which runs the text it is given, a string with backslash "
                    "escapes, which this reader does not work out")
                continue
            for v, _, why in _findings(a[0][1], risky, depth + 1):
                if v in (DELETES, UNKNOWN):
                    add(v, why + ", in the text it hands " + name + ", which runs the text it is given")
                elif v == WIRES:
                    out.append((v, _shown(text, frag), why))

    def made(k):
        what = next((word(j) for j in range(k + 1, min(n, k + 5)) if word(j) not in MADE_SKIPS), None)
        if what == "trigger":
            for j in range(k + 1, n - 1):
                if word(j) == "execute" and word(j + 1) in ("function", "procedure"):
                    name, j = None, j + 2
                    while kind(j) in ("word", "qident"):
                        name = frag[j][1]
                        if op(j + 1) != ".":
                            break
                        j += 2
                    if name in risky:
                        out.append((WIRES, _shown(text, frag), name))
                    return
        elif what in MADE_ON_A_ROUTINE:
            name = next((frag[j][1] for j in range(k + 1, n) if kind(j) in ("word", "qident") and frag[j][1] in risky), None)
            if name is not None:
                add(UNKNOWN, "it makes " + MADE_ON_A_ROUTINE[what] + " that runs " + name[:60] + ", which this change "
                    "defines with a body that deletes data or cannot be read, and what sets it off cannot be told")

    def table_after(k):
        names = []
        if word(k) == "only":
            k += 1
        while kind(k) in ("word", "qident"):
            names.append(frag[k][1])
            if op(k + 1) != ".":
                break
            k += 2
        return names, k + 1

    def sets_job_text(k):
        for j in range(k, n):
            if word(j) in ENDS_A_SET and depths[j] == depths[k - 1]:
                return False
            if kind(j) in ("word", "qident") and frag[j][1] == JOB_TEXT and op(j + 1) in ("=", ",", ")"):
                return True
        return False

    def names_a_routine(k):
        if word(0) in RUNS_NO_ROUTINE:
            return True
        k -= 1
        while op(k) == "." and kind(k - 1) in ("word", "qident"):
            k -= 2
        if word(k) == "exists" and word(k - 1) == "if":
            k -= 2
        return word(k) in NAMES_A_ROUTINE

    depths, d = [], 0
    for t in frag:
        if t[0] == "op" and t[1] == ")":
            d = max(0, d - 1)
        depths.append(d)
        if t[0] == "op" and t[1] == "(":
            d += 1
    table_at, membership = None, None
    i = 0
    while i < n:
        x = word(i)
        runner = text_runner(i)
        if runner is not None:
            handed(runner[0], runner[1], i)
        if x is None:
            if op(i) == "\\":
                add(UNKNOWN, "it holds a backslash outside a string, as a client command does (\\i runs a file), "
                    "and what that runs cannot be read")
            elif kind(i) == "qident" and frag[i][1] in risky and op(i + 1) == "(" and not names_a_routine(i):
                add(UNKNOWN, "it calls " + frag[i][1][:60] + ", which this change defines with a body that "
                    "deletes data or cannot be read")
            i += 1
            continue
        y = word(i + 1)
        in_table = table_at is not None and i > table_at and depths[i] == depths[table_at]
        if x == "delete" and y == "from":
            add(DELETES, "it deletes rows (DELETE FROM)")
        elif x == "then" and y == "delete" and (merges or word(i + 2) != "from"):
            add(DELETES, "it is a MERGE that deletes rows (THEN DELETE)" if merges else "it deletes rows (THEN DELETE)")
        elif x == "truncate" and ((y is not None and y not in ("on", "or")) or kind(i + 1) == "qident"):
            add(DELETES, "it empties a table (TRUNCATE)")
        elif (x, y) in WRITES_A_ROW and table_after(i + 2)[0] == JOB_TABLE:
            add(UNKNOWN, "it writes a row of cron.job, whose command a scheduled job runs, and this reader does "
                "not read the command it sets")
        elif x == "update" and table_after(i + 1)[0] == JOB_TABLE:
            after = table_after(i + 1)[1]
            at = next((j for j in range(after, n) if word(j) == "set" and depths[j] == depths[i]), None)
            if at is not None and sets_job_text(at + 1):
                add(UNKNOWN, "it sets the command of a row of cron.job, which a scheduled job runs, and this "
                    "reader does not read the command it sets")
        elif x == "alter":
            j = i + 2 if y == "foreign" else i + 1
            if table_at is None and word(j) == "table":
                table_at = i
            elif in_table:
                j = i + 2 if y == "column" else i + 1
                if kind(j) in ("word", "qident") and (
                        word(j + 1) == "type" or (word(j + 1), word(j + 2), word(j + 3)) == ("set", "data", "type")):
                    add(UNKNOWN, "it changes a column's type (ALTER COLUMN ... TYPE), which can lose data, and "
                        "whether this one does cannot be told")
            elif y in MEMBERSHIP_ALTERS:
                membership = i
            elif y == "attribute":
                add(UNKNOWN, "it changes the type of a type's attribute, which can lose data, and whether this "
                    "one does cannot be told")
        elif x == "detach" and in_table:
            add(DELETES, "it detaches a partition, which takes its rows out of the table")
        elif x == "drop":
            if word(i - 1) == "commit" and word(i - 2) == "on":
                pass
            elif in_table:
                column_action = ((word(i - 2) == "alter" and i - 2 > table_at)
                                 or (word(i - 2) == "column" and word(i - 3) == "alter"))
                if not ((y == "constraint" and not column_action) or (column_action and y in COLUMN_KEEPS)):
                    add(DELETES, "it drops a column (ALTER TABLE ... DROP)")
            elif membership is None or depths[i] != depths[membership]:
                cascade = any(t[0] == "word" and t[1] == "cascade" for t in frag[i + 1:])
                if y == "materialized":
                    add(DELETES, "it drops a materialized view (DROP MATERIALIZED VIEW)")
                elif y == "foreign" and word(i + 2) == "table":
                    add(DELETES, "it drops a table (DROP FOREIGN TABLE)")
                elif y in DROP_DELETES:
                    add(DELETES, DROP_DELETES[y])
                elif y == "attribute":
                    add(DELETES, "it drops an attribute of a type, and with it that column of every table of the type")
                elif y in DROP_HARMLESS:
                    if cascade and y not in DROP_CASCADE_HARMLESS:
                        add(DELETES, "it drops a " + y + " with CASCADE, which also drops whatever depends on it, "
                            "and that can be a column or a materialized view")
                elif y not in DROP_NO_DATA:
                    add(UNKNOWN, "it drops something this reader does not know (DROP "
                        + (y.upper()[:30] if y else "of a name it could not read") + "), so whether data goes "
                        "with it cannot be told")
        elif x == "execute":
            if y not in ("function", "procedure", "on") and op(i + 1) != ",":
                add(UNKNOWN, "it runs a statement made as it runs or prepared earlier (EXECUTE), which cannot be read")
        elif x == "do":
            j, language = i + 1, None
            if word(j) == "language" and kind(j + 1) in ("word", "string"):
                language, j = frag[j + 1][1], j + 2
            if kind(j) in ("string", "dollar"):
                if word(j + 1) == "language" and kind(j + 2) in ("word", "string"):
                    language = frag[j + 2][1]
                if language is not None and language.translate(_ASCII_LOWER) != "plpgsql":
                    add(UNKNOWN, "it is a DO block in a language this reader does not read (" + language[:30] + ")")
                else:
                    out.extend(_findings(frag[j][1], risky, depth + 1))
                i = j
        elif x == "create":
            made(i)
        elif x in BLOCK_WORDS:
            membership = None
        elif x == "standard_conforming_strings":
            add(UNKNOWN, "it names standard_conforming_strings, which changes how every later string is read")
        elif x in risky and op(i + 1) == "(" and not names_a_routine(i):
            add(UNKNOWN, "it calls " + x[:60] + ", which this change defines with a body that deletes data or "
                "cannot be read")
        i += 1


def _findings(text, risky, depth=0):
    if depth > DEPTH_MAX:
        return [(UNKNOWN, None, "it holds blocks inside blocks deeper than this reader follows")]
    try:
        toks = tokens(text)
    except Unreadable as e:
        return [(UNKNOWN, None, "it could not be read: it holds " + str(e))]
    out = []
    for frag in _fragments(toks):
        fires = _defined(frag, risky, depth)
        if fires is not None and fires[1] == "event_trigger":
            out.append((UNKNOWN, _shown(text, frag), "it defines or replaces " + fires[0][:60] + ", an event trigger "
                        "function, with a body that deletes data or cannot be read, and an event trigger already in "
                        "the database would run it on this change's own statements"))
        elif fires is not None:
            out.append((FIRES, _shown(text, frag), fires[0]))
        _scan(text, frag, risky, depth, out)
        if depth == 0 and _runs(text, frag):
            out.append((RUNS, _shown(text, frag), None))
    return out


def _settled(texts):
    risky = set()
    for _ in range(SETTLE_MAX):
        before = len(risky)
        founds = [None if text is None else _findings(text, risky) for text in texts]
        if len(risky) == before:
            return founds
    return None


def _judged(texts, unread):
    try:
        founds = _settled(texts)
    except RecursionError:
        return [(UNKNOWN, None, "it is nested deeper than this reader follows")] * len(texts)
    if founds is None:
        return [(UNKNOWN, None, "the functions this change defines call each other in a chain longer than this "
                 "reader follows")] * len(texts)
    runs = next((s for found in founds if found is not None for v, s, _ in found if v == RUNS), None)
    out = []
    for k, found in enumerate(founds):
        if found is None:
            out.append((UNKNOWN, None, unread[k]))
            continue
        pick = next((f for verdict in (DELETES, UNKNOWN) for f in found if f[0] == verdict), None)
        wired = next((f for f in found if f[0] == WIRES), None)
        fired = next((f for f in found if f[0] == FIRES), None)
        if pick is None and wired is not None and runs is not None:
            pick = (UNKNOWN, wired[1], "it makes a trigger that runs " + wired[2][:60] + ", which this change defines "
                    "with a body that deletes data or cannot be read, and the same change also runs a statement "
                    "that can set the trigger off (" + runs[:SHOWN // 2] + ")")
        elif pick is None and fired is not None and runs is not None:
            pick = (UNKNOWN, fired[1], "it defines or replaces " + fired[2][:60] + ", a trigger function, with a body "
                    "that deletes data or cannot be read, and the same change also runs a statement that can set off "
                    "a trigger already in the database that runs it (" + runs[:SHOWN // 2] + ")")
        out.append(pick or (CLEAN, None, None))
    return out


def judge_sql(text):
    if not isinstance(text, str):
        return UNKNOWN, None, "it is not text"
    return _judged([text], [None])[0]


def _file_text(path):
    try:
        with open(path, "rb") as f:
            data = f.read(FILE_MAX + 1)
    except OSError as e:
        return None, "it could not be read (" + type(e).__name__ + ")"
    if len(data) > FILE_MAX:
        return None, "it is larger than " + str(FILE_MAX) + " bytes, more than this reader reads"
    try:
        return data.decode("utf-8", "strict"), None
    except UnicodeDecodeError:
        return None, "it is not UTF-8 text"


def judge_files(paths):
    read = [_file_text(path) for path in paths]
    return _judged([text for text, _ in read], [why for _, why in read])


def _flag_on(flags, name):
    on = False
    for n, eq, value in flags:
        if n == name:
            on = not eq or value.lower() in TRUE_WORDS
    return on


def said(verdict, where, statement, why):
    head = where + (" deletes data: " if verdict == DELETES else " cannot be told to delete nothing: ") + why
    return head + ("" if statement is None else ". Statement: " + statement)


def push_verdict(workdir, flags, session_id, transcript_path, agent_id, calls, sw, ap):
    names = {name for name, _, _ in flags}
    if _flag_on(flags, "--local") and not names & TARGET_FLAGS:
        return EXEMPT, "it goes to the database on this Mac (--local)"
    extra = sorted(names - PUSH_FLAGS)
    if extra:
        return UNKNOWN, ("it carries " + ", ".join(e[:30] for e in extra) + ", and where such a push goes, or "
                         "which files it applies, is not something this reader can tell")
    if "--linked" in names and not _flag_on(flags, "--linked"):
        return UNKNOWN, "it carries --linked written as off, so where it goes is not something this reader can tell"
    read = {}

    def records(command, cwd):
        if (command, cwd) not in read:
            read[(command, cwd)] = sw.every_command(command, cwd, scripts=[])
        return read[(command, cwd)]

    try:
        files, why, settles = ap.pending_push(workdir, _flag_on(flags, "--include-all"), session_id, transcript_path,
                                              agent_id, lambda c, w: calls.dry_push_run(c, sw, w),
                                              lambda c, w: ([t for _, t, _, _, _ in records(c, w)]
                                                            + calls.supabase_paths(records(c, w), sw)),
                                              files_run=lambda c, w: calls.statement_files(records(c, w), sw))
    except Exception as e:
        files, why, settles = None, "the session's dry runs could not be read (" + type(e).__name__ + ")", False
    if files is None:
        verdict, told = UNKNOWN, "which files it applies cannot be told: " + why + (". " + DRY_HINT if settles else "")
    else:
        verdict, told = _files_verdict(files)
    if verdict == CLEAN:
        return verdict, told
    try:
        is_test, ref = ap.on_test_project(workdir, [f for f in flags if f[0] != "--include-all"], session_id,
                                          transcript_path, True, None)
    except Exception:
        is_test = False
    if is_test:
        return EXEMPT, "project " + ref + " is on this checkout's approved test project list"
    return verdict, told


def _files_verdict(files):
    unknown = None
    for path, (verdict, statement, why) in zip(files, judge_files(files)):
        if verdict == DELETES:
            return DELETES, said(verdict, os.path.basename(path), statement, why)
        if verdict == UNKNOWN and unknown is None:
            unknown = said(verdict, os.path.basename(path), statement, why)
    if unknown is not None:
        return UNKNOWN, unknown
    if not files:
        return CLEAN, "this session's last dry run of it found nothing to push"
    return CLEAN, ("the " + str(len(files)) + " migration file" + ("" if len(files) == 1 else "s")
                   + " its dry run listed (" + ", ".join(os.path.basename(p)[:80] for p in files[:5])
                   + (", and more" if len(files) > 5 else "") + ") were read and delete nothing")


def _load(name, file):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), file)
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location(name, path)
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    return lib


def _refuse(what, why, deletes, retry=False):
    return {"verdict": "refuse", "deletes": deletes, "what": what, "why": why, "retry": retry}


PASS = {"verdict": "pass"}
COUNTED_AS_A_CHANGE = ("push", "migration up")


def _night_bash(command, cwd, session_id, transcript_path, agent_id, calls, sw, ap, reached):
    judged = {}

    def judge(q):
        verdict, statement, why = judge_sql(q)
        judged[q] = (verdict, why)
        return None if verdict == CLEAN else why

    try:
        fed = calls.fed_by(command, sw, cwd, NIGHT_NAMES)
    except Exception:
        fed = next((name for name in calls.FEEDS_A_COMMAND if name in command), None)
    if fed:
        return _refuse("run a database command", "whether it deletes data cannot be told: " + fed + " hands the "
                       "database client words from " + calls.FEEDS_A_COMMAND[fed] + ", so the statement it runs is "
                       "not one this reader read", False)
    found = calls.bash_findings(command, judge, sw, cwd)
    local = None
    plain = []
    for f in found:
        how = calls.unsure_fix(f)
        if how is not None:
            return _refuse("run a database command", f[0] + ". " + how, False, True)
        if calls.is_applicable(f) and f.file is None:
            reached.append(f)
            verdict, why = push_verdict(f.workdir, f.flags, session_id, transcript_path, agent_id, calls, sw, ap)
            if verdict in (DELETES, UNKNOWN):
                return _refuse("run supabase db push", why, verdict == DELETES, verdict == UNKNOWN and DRY_HINT in why)
            continue
        client = calls.night_client(f)
        if client is None or (client == "unread" and not NIGHT_PROGRAMS.search(command)):
            continue
        if client in COUNTED_AS_A_CHANGE:
            reached.append(f)
        if local is None:
            local = calls.supabase_runs_local(command, sw, cwd)
        if local:
            continue
        where = (f.workdir, f.flags) if calls.is_applicable(f) else None
        if where is None and client == "db query":
            if not plain:
                plain.append(calls.plain_run(command, sw, cwd))
            where = plain[0]
        if where is not None:
            try:
                is_test, _ = ap.on_test_project(where[0], where[1], session_id, transcript_path, True, None)
            except Exception:
                is_test = False
            if is_test:
                continue
        if client == "push":
            why, how = calls.unread_push(command, sw, cwd)
            return _refuse("run supabase db push", why + ", so which files it applies could not be read; " + how,
                           False, True)
        if client == "migration up":
            named = calls.cli_path(command, sw, cwd)
            if named is not None:
                return _refuse("run supabase migration up", "it is run by a path to the CLI (" + named[:120] + "), a "
                               "file this reader does not open, so which database it goes to could not be told; send "
                               "`supabase migration up`, the CLI by its name alone", False, True)
            kind, shown = calls.why_up_is_not_local(command, sw, cwd) or (calls.NOT_ITS_OWN_COMMAND, "")
            if kind == calls.NAMES_A_TARGET:
                return _refuse("run supabase migration up", "it goes to a database that is not on this Mac (it "
                               "carries " + shown + "), and which files it applies there is not something this "
                               "reader can tell; use `supabase db push`, after its dry run", False, True)
            if kind == calls.READ_ANOTHER_WAY:
                return _refuse("run supabase migration up", "the call holds `" + shown + "`, which the shell and this "
                               "reader take in different ways, so which words the run is handed could not be told; "
                               "send `supabase migration up` alone", False, True)
            if kind == calls.BESIDE_A_CLIENT:
                return _refuse("run supabase migration up","another command in the call names a database client ("
                               + shown + ") and is not one this reader knows to reach no database, so the run is "
                               "not taken to stay on this Mac; send `supabase migration up` alone", False, True)
            if kind == calls.SET_IN_FRONT:
                return _refuse("run supabase migration up", "a run in the call has a setting or another program in "
                               "front of it (" + shown + "), in a call that also names a database client outside the "
                               "run: this reader lets that stand only where each run is sent bare; send `supabase "
                               "migration up` alone", False, True)
            if kind == calls.BESIDE_AN_UNKNOWN:
                return _refuse("run supabase migration up", "it is beside a command this reader does not know to "
                               "reach no database (" + shown + "), in a call that also names a database client "
                               "outside the run: this reader lets that stand only where it knows every command in "
                               "the call; send `supabase migration up` alone", False, True)
            if kind == calls.NOT_PLAIN:
                return _refuse("run supabase migration up", "the call names a database client outside the run, or runs "
                               "it through pnpx, and holds more than plain words: a variable, a redirection, a "
                               "bracket or another character the shell acts on, which this reader does not follow "
                               "there; send `supabase migration up` alone", False, True)
            return _refuse("run supabase migration up", "it is not sent as its own command: another program or a "
                           "shell runs it, or its words are filled in as it runs" + (" (" + shown + ")" if shown else "")
                           + ", so which database it goes to could not be told; send `supabase migration up` alone, "
                           "the CLI by its name", False, True)
        if client == "migration down":
            return _refuse("run supabase migration down", "it takes applied migrations back, which drops what "
                           "they made", True)
        statement = f[1]
        if isinstance(statement, str) and statement in judged:
            verdict, why = judged[statement]
            return _refuse("run a statement with " + client, said(verdict, "it", " ".join(statement.split())[:SHOWN], why),
                           verdict == DELETES)
        return _refuse("run " + ("a database command" if client == "unread" else "a statement with " + client),
                       "whether it deletes data cannot be told: " + getattr(f, "unread", f[0])[:400], False)
    return PASS


def _counted(said):
    if isinstance(said, list):
        return [c for c in said if c]
    return [said] if said else []


def night(payload):
    reached = []
    answer = _night(payload, reached)
    counted = _counted(payload.get("database"))
    most = max(reached, default=0)
    if answer["verdict"] != "pass" or len(counted) <= most:
        return answer
    named = " ".join("; ".join(str(c) for c in counted).split())[:120]
    if most == 0:
        return _refuse("run a database command", "the guard counts it as a database change (" + named
                       + "), and the reader of what it deletes found no such command in it to judge", False)
    return _refuse("run a database command", "the guard counts " + str(len(counted)) + " database changes in it ("
                   + named + "), and the reader of what it deletes found only " + str(most) + " of them to judge", False)


def _night(payload, reached):
    tool, ti = payload.get("tool"), payload.get("input")
    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else ""
    session_id, transcript_path, agent_id = payload.get("session_id"), payload.get("transcript_path"), payload.get("agent_id")
    if not isinstance(tool, str) or not isinstance(ti, dict):
        return _refuse("run a call", "the call could not be read", False)
    calls = _load("db_write_calls_shared", "db-write-calls.py")
    if tool.startswith("mcp__"):
        name = tool.rpartition("__")[2]
        if "supabase" not in tool.rpartition("__")[0].lower():
            return PASS
        if name in NIGHT_UNREAD:
            what, does = NIGHT_UNREAD[name]
            return _refuse(what, does + UNREAD_WHY, False)
        if name not in NIGHT_TOOLS:
            return PASS
        query = ti.get("query")
        verdict, statement, why = judge_sql(query) if isinstance(query, str) and query.strip() else (
            UNKNOWN, None, "the call holds no text statement")
        if verdict == CLEAN:
            return PASS
        project = ti.get("project_id")
        if isinstance(project, str) and project:
            ap = _load("db_apply_approval_shared", "db-apply-approval.py")
            try:
                root = calls.project_root(cwd) if cwd.startswith("/") else cwd
                is_test, _ = ap.on_test_project(root, [], session_id, transcript_path, True, None, ref=project)
            except Exception:
                is_test = False
            if is_test:
                return PASS
        return _refuse("run a statement with " + name, said(verdict, "it", statement, why), verdict == DELETES)
    command = ti.get("command")
    if not isinstance(command, str):
        return PASS
    sw = _load("shell_words_shared", "shell-words.py")
    readings = [command]
    try:
        plain = sw.quoting_off(command)
    except Exception as e:
        return _refuse("run a command", "its quoting could not be taken off (" + type(e).__name__
                       + "), so whether it runs a database client could not be told", False)
    if plain != command:
        readings.append(plain)
    readings = [text for text in readings if calls.CLIENT_WORD.search(text)]
    if not readings:
        return PASS
    ap = _load("db_apply_approval_shared", "db-apply-approval.py")
    for text in readings:
        found = []
        answer = _night_bash(text, cwd, session_id, transcript_path, agent_id, calls, sw, ap, found)
        reached.append(len(found))
        if answer["verdict"] != "pass":
            return answer
    return PASS


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    if argv[1:2] == ["night"]:
        try:
            payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "strict"))
            answer = night(payload if isinstance(payload, dict) else {})
        except Exception as e:
            answer = _refuse("run a database call", "the reader of what it deletes failed (" + type(e).__name__ + ")", False)
        sys.stdout.write(json.dumps(answer))
        return 0
    if argv[1:2] == ["judge"]:
        for path, (verdict, statement, why) in zip(argv[2:], judge_files(argv[2:])):
            sys.stdout.write(json.dumps({"file": path, "verdict": verdict, "statement": statement, "why": why}) + "\n")
        return 0
    sys.stderr.write("usage: sql-deletes-data.py night < payload.json | judge <file>...\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
