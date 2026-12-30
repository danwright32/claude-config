import importlib.util
import json
import os
import re
import sys

CLEAN, DELETES, UNKNOWN, EXEMPT = "clean", "deletes", "unknown", "exempt"
FILE_MAX = 4 << 20
SHOWN = 200
DEPTH_MAX = 6
PUSH_FLAGS = {"--linked", "--yes", "--workdir", "--debug", "--include-all"}
TARGET_FLAGS = {"--linked", "--db-url", "--project-ref"}
TRUE_WORDS = {"true", "1", "t"}
DRY_HINT = ("Run `supabase db push --dry-run` in that directory first, as the whole of its command with only "
            "cd before it and the push's own flags, then send the push again")
LONE_HINT = "send `supabase db push` as the whole of its command with only cd before it, after its dry run"
NIGHT_TOOLS = {"execute_sql", "apply_migration"}
NIGHT_PROGRAMS = re.compile(r"(?<![A-Za-z0-9_.-])(?:supabase|psql)(?![A-Za-z0-9_.-])")

_HIGH = "\x80-\U0010ffff"
_TOKEN = re.compile(
    r"(?P<ws>[ \t\n\r\f\v]+)"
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
    if not words or words[0] != "create":
        return
    at = next((k for k in range(1, min(len(words), 4)) if words[k] in ("function", "procedure")), None)
    if at is None:
        return
    name = None
    for k in range(at + 1, len(frag)):
        if frag[k][0] in ("word", "qident"):
            name = frag[k][1]
        elif not (frag[k][0] == "op" and frag[k][1] == "."):
            break
    if not name:
        return
    language = None
    for k, w in enumerate(words):
        if w == "language" and k + 1 < len(frag) and frag[k + 1][0] in ("word", "string"):
            language = frag[k + 1][1].translate(_ASCII_LOWER)
    bodies = [frag[k][1] for k in range(1, len(frag)) if frag[k][0] in ("string", "dollar") and words[k - 1] == "as"]
    if language is not None and language not in READ_BODIES:
        risky.add(name)
    elif any(_findings(body, risky, depth + 1) for body in bodies):
        risky.add(name)


def _scan(text, frag, risky, depth, out):
    n = len(frag)

    def word(k):
        return frag[k][1] if 0 <= k < n and frag[k][0] == "word" else None

    def kind(k):
        return frag[k][0] if 0 <= k < n else None

    def op(k):
        return frag[k][1] if 0 <= k < n and frag[k][0] == "op" else None

    def add(verdict, why):
        out.append((verdict, _shown(text, frag), why))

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
    table_at, membership = None, False
    i = 0
    while i < n:
        x = word(i)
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
        elif x == "then" and y == "delete":
            add(DELETES, "it is a MERGE that deletes rows (THEN DELETE)")
        elif x == "truncate" and ((y is not None and y not in ("on", "or")) or kind(i + 1) == "qident"):
            add(DELETES, "it empties a table (TRUNCATE)")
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
                membership = True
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
            elif not membership:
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
        _defined(frag, risky, depth)
        _scan(text, frag, risky, depth, out)
    return out


def judge_sql(text, risky=None):
    if not isinstance(text, str):
        return UNKNOWN, None, "it is not text"
    try:
        found = _findings(text, set() if risky is None else risky)
    except RecursionError:
        return UNKNOWN, None, "it is nested deeper than this reader follows"
    for verdict in (DELETES, UNKNOWN):
        for v, statement, why in found:
            if v == verdict:
                return v, statement, why
    return CLEAN, None, None


def judge_file(path, risky=None):
    try:
        with open(path, "rb") as f:
            data = f.read(FILE_MAX + 1)
    except OSError as e:
        return UNKNOWN, None, "it could not be read (" + type(e).__name__ + ")"
    if len(data) > FILE_MAX:
        return UNKNOWN, None, "it is larger than " + str(FILE_MAX) + " bytes, more than this reader reads"
    try:
        text = data.decode("utf-8", "strict")
    except UnicodeDecodeError:
        return UNKNOWN, None, "it is not UTF-8 text"
    return judge_sql(text, risky)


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
    try:
        files, why, settles = ap.pending_push(workdir, _flag_on(flags, "--include-all"), session_id, transcript_path,
                                              agent_id, lambda c, w: calls.dry_push_run(c, sw, w))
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
    risky, unknown = set(), None
    for path in files:
        verdict, statement, why = judge_file(path, risky)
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
    spec = importlib.util.spec_from_file_location(name, path)
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    return lib


def _refuse(what, why, deletes, retry=False):
    return {"verdict": "refuse", "deletes": deletes, "what": what, "why": why, "retry": retry}


PASS = {"verdict": "pass"}


def _night_bash(command, cwd, session_id, transcript_path, agent_id, calls, sw, ap):
    judged = {}

    def judge(q):
        verdict, statement, why = judge_sql(q)
        judged[q] = (verdict, why)
        return None if verdict == CLEAN else why

    found = calls.bash_findings(command, judge, sw, cwd)
    local = None
    for f in found:
        how = calls.unsure_fix(f)
        if how is not None:
            return _refuse("run a database command", f[0] + ". " + how, False, True)
        if calls.is_applicable(f) and f.file is None:
            verdict, why = push_verdict(f.workdir, f.flags, session_id, transcript_path, agent_id, calls, sw, ap)
            if verdict in (DELETES, UNKNOWN):
                return _refuse("run supabase db push", why, verdict == DELETES, verdict == UNKNOWN and DRY_HINT in why)
            continue
        client = calls.night_client(f)
        if client is None or (client == "unread" and not NIGHT_PROGRAMS.search(command)):
            continue
        if local is None:
            local = calls.supabase_runs_local(command, sw, cwd)
        if local:
            continue
        if calls.is_applicable(f):
            try:
                is_test, _ = ap.on_test_project(f.workdir, f.flags, session_id, transcript_path, True, None)
            except Exception:
                is_test = False
            if is_test:
                continue
        if client == "push":
            return _refuse("run supabase db push", "it is not the whole of its command, so which files it applies "
                           "could not be read; " + LONE_HINT, False, True)
        if client == "migration up":
            return _refuse("run supabase migration up", "it goes to a database that is not on this Mac, and "
                           "which files it applies there is not something this reader can tell; use `supabase db "
                           "push`, after its dry run", False, True)
        if client == "migration down":
            return _refuse("run supabase migration down", "it takes applied migrations back, which drops what "
                           "they made", True)
        statement = f[1]
        if isinstance(statement, str) and statement in judged:
            verdict, why = judged[statement]
            return _refuse("run a statement with " + client, said(verdict, "it", " ".join(statement.split())[:SHOWN], why),
                           verdict == DELETES)
        return _refuse("run " + ("a database command" if client == "unread" else "a statement with " + client),
                       "whether it deletes data cannot be told: " + f[0][:400], False)
    return PASS


def night(payload):
    tool, ti = payload.get("tool"), payload.get("input")
    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else ""
    session_id, transcript_path, agent_id = payload.get("session_id"), payload.get("transcript_path"), payload.get("agent_id")
    if not isinstance(tool, str) or not isinstance(ti, dict):
        return _refuse("run a call", "the call could not be read", False)
    calls = _load("db_write_calls_shared", "db-write-calls.py")
    if tool.startswith("mcp__"):
        name = tool.rpartition("__")[2]
        if "supabase" not in tool.rpartition("__")[0].lower() or name not in NIGHT_TOOLS:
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
                is_test, _ = ap.on_test_project(cwd, [], session_id, transcript_path, True, None, ref=project)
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
        answer = _night_bash(text, cwd, session_id, transcript_path, agent_id, calls, sw, ap)
        if answer["verdict"] != "pass":
            return answer
    return PASS


def main(argv):
    if argv[1:2] == ["night"]:
        try:
            payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "strict"))
            answer = night(payload if isinstance(payload, dict) else {})
        except Exception as e:
            answer = _refuse("run a database call", "the reader of what it deletes failed (" + type(e).__name__ + ")", False)
        sys.stdout.write(json.dumps(answer))
        return 0
    if argv[1:2] == ["judge"]:
        risky = set()
        for path in argv[2:]:
            verdict, statement, why = judge_file(path, risky)
            sys.stdout.write(json.dumps({"file": path, "verdict": verdict, "statement": statement, "why": why}) + "\n")
        return 0
    sys.stderr.write("usage: sql-deletes-data.py night < payload.json | judge <file>...\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
