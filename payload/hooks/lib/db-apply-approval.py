"""Whether Dan's Apply in the /db-apply picker covers one `supabase db push` (claude-config#2763).

Applying one migration through /db-apply was a dry run, a push and a read back, and db-write-ask.sh
asked about each after Dan had already answered the skill's own Apply or Cancel picker for that
migration, so one decision was put to him up to four times. This file says whether his answer
covers a push, so db-write-ask.sh can let that push through instead of asking again.

WHAT COVERS A PUSH. An AskUserQuestion picker in this session whose metadata names it:

    {"source": "db-apply", "migration": "<absolute path of the migration file>",
     "sha256": "<the file's sha256>", "project_ref": "<the linked project's ref>",
     "pending": ["<each migration the skill's dry run said the push would apply>"]}

answered Apply by Dan. It covers a push when all of these hold, and each failure is said:
  - the picker was in the session making the push: its transcript entry carries the payload's
    session id. One Apply stays good for its migration and project until the session ends (Dan,
    2026-11-11, the issue's open question), so a new session asks again.
  - the answer came from Dan: the picker's input carried no answers of its own (a caller can fill
    them in, and the dialog then returns them without asking), the dialog did not close by itself
    while he was away, and the one question's answer is exactly Apply.
  - the push goes to the project the Apply named: the ref in the push's working directory's
    supabase/.temp/project-ref, where `supabase link` keeps it (read on the personal MacBook on
    2026-11-11, CLI 2.75.0), and the push names no other target (no --db-url, no --local).
  - the migration is that project's, unchanged: it sits in the working directory's
    supabase/migrations, and its sha256 now is the one the Apply named, so an edit after the Apply
    is asked about again.
  - nothing else would go with it. The push applies every migration the database has not had,
    and this cannot ask the database which those are, so it reads two things instead:
      * "pending", the dry run's list the skill copied onto the picker and showed Dan, must be
        exactly one entry, the applied migration (compared by file name, so a full path counts).
        A missing, empty, longer or different list leaves the push uncovered by the Apply: one
        whose files all delete nothing still goes through (claude-config#5964), and one that
        deletes data or cannot be told is asked about, and the question names the
        other migrations listed (Dan held #2800 for this, 2026-11-11), so an older migration the
        database never got cannot ride along on an Apply for a newer one.
      * the migration is the newest file in the folder (migrations are named by a leading
        version, so the newest sorts last). One written after the dry run would be pushed with it
        and is not on its list, so it is asked about.
  - the folder is as the dry run Dan saw found it (claude-config#2829). The pending list is only
    what that dry run printed, and the sha256 only what the file held when the picker was built, so
    each holds only while nothing in supabase/migrations changes after the dry run. So the session
    must hold a dry run before the Apply: a Bash call that is one `supabase db push --dry-run` of
    the linked project (lib/db-write-calls.py dry_push_dir()), on this push's directory, that
    succeeded. A dry run of another project's folder, one only after the Apply, or one that failed
    covers nothing. And no .sql file in the folder may have a status change time (st_ctime, which
    a write, a rename or a new file sets, and which no command can set back) at or after the moment
    that dry run was sent (its tool_use entry's timestamp, stamped before the command runs). That
    asks again about a migration edited, renamed or added after the dry run, an older version
    added under the newest included (the gap #2800 recorded), and a dry run of the other project's
    folder used for this one.

THE AD HOC WRITE (Dan, 2026-11-11, folded into #2763). The skill's path 3, `supabase db query
--linked --yes -f <file>` running a write, is covered by the same Apply when "migration" names that
file: same session, same project, the file unchanged. No newest-migration rule applies to it, since
it runs that one file and nothing else.

WHERE DAN'S ANSWER IS READ. From the session transcript Claude Code writes (transcript_path in the
hook payload): the picker's input on the assistant entry holding its tool_use, and his choice in
toolUseResult.answers on the user entry carrying its tool_result, keyed by the question's text.
That shape was read from this Mac's transcripts on 2026-11-11, metadata included. Nothing here
writes a record of an Apply, so there is no record file a command could forge or leave behind for
one; a transcript that cannot be read covers nothing. (The one record this file writes is of the
test project lines Dan approved, under A LINE COUNTS ONLY WHEN DAN HIMSELF APPROVED IT, below.)

HIS ANSWER COUNTS ONLY FOR A PICKER HE COULD READ (claude-config#3321). An Apply, and a Trust
below, covers what the picker said because Dan read it, and Claude Code's dialog cuts a long
question and draws some characters and markup as nothing. So each picker he answered is first put
through the one check of text a person approves in a picker, askFault in
payload/mods/mod-kit/hooks/shown.ts, as the dialog got it (with the questions its result hands
back). That check is TypeScript and this file is not, so it is run through its command line entry
beside this file, lib/picker-check.mjs, under node (Dan, 2026-11-21: "One check, called"); none of
its limits or character classes is written here.
  - A picker the check refuses is not taken, and the question about the write says what in it he
    could not have read and to ask it again in plain words.
  - When the check cannot run (no node on PATH, a node too old for --experimental-strip-types, no
    answer in picker_check_seconds() or in what is left of the hook's shared deadline, no time left
    of it at all, an answer that cannot be read), no picker is taken and the
    question says so. The write is then asked about, as one with no Apply is: never let through on
    a picker nobody judged, and never refused, since Dan's yes to the hook's own question still
    runs it. That holds while the check's limit ends inside the hook's own (10 seconds in
    settings.hooks.json): the default does, and a check given the shared deadline is held to what
    is left of it. A DB_APPLY_PICKER_CHECK_SECONDS past the hook's limit on a path with no shared
    deadline, the push's Apply among them, lets Claude Code end the hook first, and the hook's
    onFailure "block" then refuses the call: still never let through, but refused, not asked.
  - What it costs: nothing until the session holds a picker of the source he answered with the
    word; then one run of node for each time his pickers are read, however many there are (15
    runs on the personal MacBook under load, 2026-11-21, node 22.22.2: 57 to 115 ms, median 61).

WHAT IT CANNOT SEE: the database itself. The pending list is what the dry run printed before the
picker; a change on the database between that dry run and the push is not reflected in it. Nor a
`supabase link` to another project between the dry run and the Apply in the same directory: the
CLI's own writes to supabase/.temp were not measured, so its files are not timed (#2829).

  covered(workdir, flags, session_id, transcript_path, file=None, dry_dir=None)
      (True, the sentence naming the Apply) or (False, why no Apply covers the run); file is None
      for a push, else the absolute path of the -f file a `db query` runs. dry_dir(command, cwd)
      is the directory a Bash command dry runs a push of, or None (db-write-calls dry_push_dir);
      without it no dry run is found, so no push is covered.

A TEST PROJECT (claude-config#2643). In a work repository every owner step on its test Supabase
project is a SQL file its scripts write, and each run was asked about (four times for one flow
version on 2026-11-10), with no Apply to cover it. Dan, 2026-11-14: the test refs live in a per
project file the hook reads, and a run on one passes silently, with no notice. So a `supabase db
query -f <file>` that is the whole of its command, with only the flags QUERY_FLAGS allows, passes
when the project its directory is linked to (supabase/.temp/project-ref) is listed in that
directory's .claude/supabase-test-projects. It needs no Apply. The same list also exempts, from
the reading of what a database change deletes (claude-config#5964, lib/sql-deletes-data.py): a
`supabase db push` to a listed project whose files do not read as deleting nothing (the push is
read all the same, and one that reads clean needs no exemption), by day and at night; and at night
a statement typed into a
`supabase db query` that is the whole of its command, and a connector call whose project_id is on
the list. It covers no psql. Fails closed: a list missing, unreadable, not text, or holding any line that is neither a
ref nor a comment marks nothing, so the run is asked about as before. What it cannot see: whether a
ref on the list really is a test project. The list is the checkout's own word, so a ref written
into it by mistake is trusted like any other once Dan has approved its line (A LINE COUNTS ONLY
WHEN DAN HIMSELF APPROVED IT, below); one a session wrote is not, until he has.

The list is trusted only as git has committed it (the coordinator's review of #2643): its bytes must
be what `git show HEAD:<it>` gives, so an uncommitted or untracked edit, a live ref added by any shell
command included, is asked about until it is committed. Changing the list, and committing it, is
not asked about (Dan, 2026-12-27, claude-config#5864): a line marks nothing until he approves it, so
those questions decided nothing.

A LINE COUNTS ONLY WHEN DAN HIMSELF APPROVED IT (claude-config#3023). A line can reach HEAD by a
commit, a git alias, `git commit-tree`, a merge, a cherry pick, a rebase or a pull. Naming git
commands could never end that, so the list is judged where it is used. When a write runs, its
project's line must be in HEAD (above) and approved by Dan, and whatever route carried a line to
HEAD, one he has not approved marks nothing.
  - HIS APPROVAL IS A PICKER, read as his Apply is (WHERE DAN'S ANSWER IS READ, above): an
    AskUserQuestion picker in this session, of one question, that he answered TRUST (`Trust`), not
    one that timed out, failed or came with its answer filled in, whose metadata names the line:
        {"source": "db-test-project", "list": "<absolute path of the list>",
         "project_ref": "<the ref on that line>"}
  - THE RECORD keeps it past the session: <record>/approved, where <record> is
    $CLAUDE_HOME/state/supabase-test-projects on this Mac only (the state folder is never synced).
    One sha256 per line, of the clone (its git common directory, so every worktree of it counts and
    another clone does not), the list's path in it and the ref; no ref is written out. A hook run
    that reads Dan's picker for a line writes it there (at a write on its project, or at a Bash call
    naming the list, keep_approvals), unless the call is a subagent's (the payload carries
    agent_id): a subagent's call passes on his picker and writes nothing. When the record
    cannot take a line, the main session's call still passes on his picker (Dan's
    picker answer of 2026-11-16, `Keep #3041's old trust`: a line he approved in a picker is
    trusted for that call even when the record cannot be written), and the failed save is said beside it, naming the line, the record and
    the error (claude-config#3058), since a line the record did not keep is asked about again in
    the next session. Once the record can be written, the same picker is kept.
WHY NOT THE HOOK'S OWN QUESTION. The first build of #3023 took a commit that ran after the hook's
question as Dan's yes. What answers that question was measured on Claude Code 2.1.325 (2026-11-15):
with nobody there, in auto mode, under a permission rule allowing the commit, and from a subagent,
it was refused each time, so neither the classifier nor a rule answers it. But sleep mode
(payload/mods/scope-modes, #834) approves Claude Code's permission prompts for an overnight worker,
so a prompt can be answered with Dan asleep, and a commit having run proves nothing. Sleep mode
never answers a question, and a subagent has no picker to ask with. (That build also paired the
call after a commit with its question by the command's text, which the rtk hook rewrites before
the call runs: the payload after carried `rtk git commit ...`. Nothing here reads a call after.)
The record is what decides, so it is what is held (claude-config#5864): an Edit, Write or MultiEdit
under it (is_list_record) is asked about, and so is a shell command that could write it
(record_shell_change). The record's folder has the list's own file name, so a command holding that
name is asked about unless every place it stands is one of these: the list, written as
.claude/<name> or by its name from inside .claude; a command that only reads; a `git commit`, a `gh`
issue, pull request, search or API call, an `rg` or a `find` given no command to run, none of which
writes a file its words name; or a heredoc in a call that runs nothing but such commands and ones
that run no text (RUNS_NO_TEXT, GIT_RUNS_NO_TEXT), and nothing in it writes a git hook, which a
commit would run. One that can print the record's path is asked about beside a command that runs
what it is handed (a `while read`, or an xargs of anything but a command that only reads). A
setting in front of a command that names the record is asked about whatever the command. The list
itself can become the record, moved there or linked to, so a command naming the list is asked about
when it copies it elsewhere, or when the call names a state folder or runs in one, unless it only
reads.
WHAT THE RECORD CANNOT SEE: a line approved once stays approved for that list in that clone, so one
taken out and put back is trusted again. A line carried here by a pull, or committed before #3023,
is on no record: its write is asked about, the question saying how Dan approves it. And a script
that writes the record is not seen when it runs, where an earlier call wrote it or it builds the
name at run time, nor is one that writes a picker into the transcript, which the Apply shares.

  on_test_project(workdir, flags, session_id=None, transcript_path=None, agent=True, unkept=None)
      (True, the ref) or (False, why the run's project is not one its checkout marks as test).
      agent is whether the call is a subagent's, which writes nothing on the record. A call that
      is not gives unkept, a list: it gets why Dan's picker for the line could not be saved on the
      record, when it could not, for the caller to say beside the run it lets through (#3058).
      Without a list such a call is refused (TypeError) before the record is written.
  keep_approvals(session_id, transcript_path, unkept)
      Puts on the record every line Dan approved in a picker of this session, so a later session's
      first write on it passes. For a main session's call only; unkept is as for on_test_project.
  record_shell_change(command, cwd, sw, strip)
      None, or why a Bash command may write the record of approved lines (#5864).
  is_list_record(tool, tool_input)
      The path an Edit, Write or MultiEdit writes when it is under the record of approved lines.
"""
import json
import math
import os
import re
import subprocess
import time

SOURCE = "db-apply"
APPLY = "Apply"
# The picker by which Dan approves one line of a test project list, and the word he chooses.
TRUST_SOURCE = "db-test-project"
TRUST = "Trust"
# The push's own flags an Apply covers: a push of the linked project and nothing more. Any other
# (--db-url, --local, --include-seed, --include-roles, --include-all, --password) is asked about.
PUSH_FLAGS = {"--linked", "--yes", "--workdir", "--debug"}
# The same for the skill's ad hoc write, `supabase db query --linked --yes -f <file>`: the file and
# how the result is printed besides. --remote is --linked's name from CLI 3.0.0 on.
QUERY_FLAGS = {"--linked", "--remote", "--yes", "--workdir", "--debug", "-f", "--file", "-o", "--output"}
TRUE_WORDS = {"true", "1", "t"}
REF = re.compile(r"[A-Za-z0-9_-]{1,64}")
# The checkout's list of its test Supabase projects (claude-config#2643): one ref per line, blank
# lines and lines starting with # ignored, read from beside the supabase folder the run uses.
TEST_LIST = os.path.join(".claude", "supabase-test-projects")
TEST_LIST_BYTES = 64 * 1024
GIT_SECONDS = 4
EDIT_TOOLS = ("Edit", "Write", "MultiEdit")
SHA = re.compile(r"[0-9a-f]{64}")
# The command line entry of the shared check of text a person approves in a picker, beside this
# file, and the limit on one run of it that picker_check_seconds() falls back to when
# DB_APPLY_PICKER_CHECK_SECONDS does not set one (HIS ANSWER COUNTS ONLY FOR A PICKER HE COULD READ).
PICKER_CHECK = "picker-check.mjs"
PICKER_CHECK_SECONDS = 3


def picker_check_seconds():
    """How long one run of the picker check may take: DB_APPLY_PICKER_CHECK_SECONDS when it holds a
    positive finite number, else PICKER_CHECK_SECONDS. A suite sets it to its hang ceiling, so a
    verdict it waits for is never cut off by how fast a loaded machine starts node
    (claude-config#5043). Whatever it holds, a check that has not answered is never taken; what
    becomes of the call then is in the module docstring, under when the check cannot run."""
    try:
        limit = float(os.environ.get("DB_APPLY_PICKER_CHECK_SECONDS", ""))
    except ValueError:
        return PICKER_CHECK_SECONDS
    return limit if math.isfinite(limit) and limit > 0 else PICKER_CHECK_SECONDS


class PickerCheckFailed(Exception):
    """The shared check could not be run, or gave no verdict that could be read; str() says why."""


def _sha256(path):
    import hashlib
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def _answered(ask, result, is_error, word):
    """Whether Dan himself chose word (APPLY, TRUST) for this picker's one question."""
    if is_error or not isinstance(result, dict) or "afkTimeoutMs" in result:
        return False
    questions = ask.get("questions")
    answers = result.get("answers")
    if not isinstance(questions, list) or len(questions) != 1 or not isinstance(answers, dict) or len(answers) != 1:
        return False
    chosen = next(iter(answers.values()))
    return isinstance(chosen, str) and chosen.strip() == word


def _stamp_ns(stamp):
    """A transcript entry's ISO timestamp in nanoseconds since the epoch, or None."""
    if not isinstance(stamp, str) or not stamp:
        return None
    import datetime
    try:
        t = datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    except ValueError:
        return None
    if t.tzinfo is None:
        return None
    # Whole seconds plus microseconds, so no float rounding moves the moment later.
    return int(t.timestamp()) * 1_000_000_000 + t.microsecond * 1000


def _picker_faults(asks, deadline=None, sizes=None):
    """For each picker's input in asks, None when Dan would read it as written, else the sentence
    saying what in it he would not (the shared check's own words). Raises PickerCheckFailed, with
    why, when the check could not be run or gave no verdict that could be read for every picker:
    a verdict is never assumed (HIS ANSWER COUNTS ONLY FOR A PICKER HE COULD READ, above).
    deadline, when given, is the time.monotonic() the caller's git runs share (COMMIT_SECONDS): the
    check waits no longer than what is left of it, so the hook ends inside its own limit and asks,
    with the reason, rather than being cut off. sizes, when a list, gets the check's own measure of
    each picker's question as lib/picker-check.mjs words it (rows, units, large and the limits),
    for a caller that must know whether the text is past the dialog's size (lib/lesson-merge.py,
    claude-config#3583); a measure that cannot be read raises as a verdict that cannot."""
    import shutil
    limit = picker_check_seconds()
    if deadline is not None:
        limit = min(limit, deadline - time.monotonic())
        if limit <= 0:
            raise PickerCheckFailed("no time was left in the hook to run it")
    node = shutil.which("node")
    if node is None:
        raise PickerCheckFailed("node is not on PATH, and it runs the check")
    entry = os.path.join(os.path.dirname(os.path.abspath(__file__)), PICKER_CHECK)
    # json.dumps writes ASCII alone (ensure_ascii), a lone surrogate as its escape, so the encode
    # cannot meet a character it refuses; strict says so rather than hiding one.
    sent = {"asks": asks}
    if sizes is not None:
        sent["sizes"] = True
    try:
        r = subprocess.run([node, "--experimental-strip-types", "--no-warnings", entry],
                           input=json.dumps(sent).encode("utf-8", "strict"), capture_output=True,
                           timeout=limit)
    except subprocess.TimeoutExpired:
        raise PickerCheckFailed("the check did not answer in " + ("%.1f" % limit) + " seconds")
    except OSError as e:
        raise PickerCheckFailed("the check could not be started (" + type(e).__name__ + ")")
    if r.returncode != 0:
        # The line naming the error, where node prints a stack ahead of it (a module it could not
        # find, say), else the first line.
        lines = [l.strip() for l in r.stderr.decode("utf-8", "replace").split("\n") if l.strip()]
        said = next((l for l in lines if "Error" in l or l.startswith("picker-check:")), lines[0] if lines else "")[:200]
        raise PickerCheckFailed("the check exited " + str(r.returncode) + (": " + said if said else ""))
    try:
        answer = json.loads(r.stdout.decode("utf-8", "replace"))
        faults = answer.get("faults")
    except (ValueError, AttributeError):
        answer, faults = {}, None
    if not isinstance(faults, list) or len(faults) != len(asks):
        raise PickerCheckFailed("the check's answer could not be read")
    if sizes is not None:
        measured = answer.get("sizes")
        whole = ("rows", "units", "maxRows", "maxUnits", "columns")
        if (not isinstance(measured, list) or len(measured) != len(asks)
                or not all(isinstance(m, dict) and isinstance(m.get("large"), bool)
                           and all(isinstance(m.get(k), int) and not isinstance(m.get(k), bool) for k in whole)
                           for m in measured)):
            raise PickerCheckFailed("the check's measure of the question could not be read")
        sizes.extend(measured)
    out = []
    for f in faults:
        if f is None:
            out.append(None)
        elif isinstance(f, dict) and isinstance(f.get("what"), str) and isinstance(f.get("fault"), str):
            out.append(f["what"] + ": " + f["fault"])
        else:
            raise PickerCheckFailed("the check's answer could not be read")
    return out


def _read_by_dan(answered, word, unread, deadline=None):
    """Those of answered, [(a picker's input as the dialog got it, what to keep of it)], whose
    picker Dan could read as written, as the kept halves in order. Each other is added to unread,
    the caller's list, when it gave one, as (its kept half, why it is not taken), so a caller can
    say the reason of the picker for the very thing it is asked about and of no other. When the
    check cannot run, none is taken and each is given that reason: the caller then asks about the
    write, as it does with no picker at all. deadline is _picker_faults'."""
    if not answered:
        return []
    try:
        faults = _picker_faults([ask for ask, _ in answered], deadline)
    except PickerCheckFailed as e:
        why = ("whether Dan could read the picker he answered " + word + " in could not be checked ("
               + str(e) + "), so his answer is not taken until it can be")
        if unread is not None:
            unread.extend((keep, why) for _, keep in answered)
        return []
    kept = []
    for (_, keep), fault in zip(answered, faults):
        if fault is None:
            kept.append(keep)
        elif unread is not None:
            unread.append((keep, "the picker Dan answered " + word + " in would not have reached him as written ("
                           + fault + "), so that answer is not taken: ask it again in plain words without what "
                           "is at fault"))
    return kept


def applies(transcript_path, session_id, unread=None):
    """(metadata, dry runs) for every /db-apply picker Dan answered Apply in this session, oldest
    first. The dry runs are every Bash call naming --dry-run that had finished without error before
    the picker was put, as (sent at, in ns; the session's directory then; its command; the text it
    printed), oldest first; covered() decides which are dry runs of a push. Raises when the transcript cannot be read.
    unread, the caller's list, gets each Apply he gave that was not taken for want of a picker he
    could read, as ((its metadata, its dry runs), why) (_read_by_dan)."""
    return _pickers(transcript_path, session_id, SOURCE, APPLY, unread)


def answered_asks(transcript_path, session_id, source, word, unread=None, deadline=None):
    """Every picker of one source that Dan answered with one word in this session and could read
    as written, oldest first, each as the dialog got it: its whole input, metadata included, with
    the questions its result hands back. For a gate that holds his answer to what the question
    said (lib/lesson-merge.py, claude-config#3343), read by the one walk his Apply is read by.
    Raises when the transcript cannot be read; unread gets (the input, why) for each not taken."""
    return _pickers(transcript_path, session_id, source, word, unread, deadline, whole=True)


def picker_faults(asks, deadline=None, sizes=None):
    """_picker_faults, for a gate that must know before it names a picker whether Dan could read
    its text as written (lib/lesson-merge.py, claude-config#3343), and with sizes whether its text
    is past the dialog's size (claude-config#3583)."""
    return _picker_faults(asks, deadline, sizes)


def _pickers(transcript_path, session_id, source, word, unread=None, deadline=None, whole=False):
    """applies(), for the pickers of one source that Dan answered with one word. deadline is
    _picker_faults'. whole keeps each picker's input as the dialog got it (answered_asks), where
    applies() keeps its metadata and the dry runs before it."""
    return _read_by_dan(_walk(transcript_path, session_id, source, word, whole)[0], word, unread, deadline)


def _result_text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = [p.get("text") for p in content if isinstance(p, dict) and p.get("type") == "text"]
        if parts and all(isinstance(p, str) for p in parts):
            return "\n".join(parts)
    return None


def _walk(transcript_path, session_id, source, word, whole=False, ran=None):
    found, asked, dries, dry_sent = [], {}, [], {}
    with open(transcript_path, "rb") as f:
        for raw in f:
            use = b"AskUserQuestion" in raw or b"dry-run" in raw or (ran is not None and (
                any(named in raw for named in COMMAND_TOOL_BYTES) or APPLIED_TABLE_BYTES in raw.lower()))
            waiting = list(asked) + list(dry_sent)
            if not use and not (waiting and b"tool_result" in raw and any(k in raw for k in waiting)):
                continue
            try:
                e = json.loads(raw.decode("utf-8", "replace"))
            except ValueError:
                continue
            if not isinstance(e, dict) or e.get("sessionId") != session_id:
                continue
            message = e.get("message")
            content = message.get("content") if isinstance(message, dict) else None
            if not isinstance(content, list):
                continue
            for item in content:
                if not isinstance(item, dict):
                    continue
                uid = item.get("id")
                if item.get("type") == "tool_use" and item.get("name") == "AskUserQuestion":
                    ask = item.get("input")
                    meta = ask.get("metadata") if isinstance(ask, dict) else None
                    if (isinstance(uid, str) and uid and isinstance(meta, dict) and meta.get("source") == source
                            and not ask.get("answers")):
                        asked[uid.encode("utf-8", "surrogatepass")] = (ask, list(dries))
                elif item.get("type") == "tool_use" and item.get("name") in COMMAND_TOOLS:
                    ti = item.get("input")
                    command = ti.get(COMMAND_TOOLS[item["name"]]) if isinstance(ti, dict) else None
                    sent = _stamp_ns(e.get("timestamp"))
                    if (item["name"] == "Bash" and isinstance(uid, str) and uid and isinstance(command, str)
                            and "dry-run" in command and sent is not None and isinstance(e.get("cwd"), str)):
                        dry_sent[uid.encode("utf-8", "surrogatepass")] = (sent, e["cwd"], command)
                    if ran is not None and isinstance(command, str):
                        ran.append((sent, e.get("cwd"), command, True))
                elif item.get("type") == "tool_use" and ran is not None:
                    ti = item.get("input")
                    query = ti.get("query") if isinstance(ti, dict) else None
                    if isinstance(query, str):
                        ran.append((_stamp_ns(e.get("timestamp")), e.get("cwd"), query, False))
                elif item.get("type") == "tool_result" and isinstance(item.get("tool_use_id"), str):
                    key = item["tool_use_id"].encode("utf-8", "surrogatepass")
                    dry = dry_sent.pop(key, None)
                    if dry is not None and not item.get("is_error"):
                        dries.append(dry + (_result_text(item.get("content")),))
                    pair = asked.pop(key, None)
                    result = e.get("toolUseResult")
                    if pair is not None and _answered(pair[0], result, item.get("is_error"), word):
                        shown = result.get("questions")
                        got = dict(pair[0], questions=shown) if isinstance(shown, list) and shown else pair[0]
                        found.append((got, got if whole else (pair[0]["metadata"], pair[1])))
    return found, dries


def _pending_why_not(pending, name):
    """None when the dry run's list of pending migrations, recorded on the Apply, is exactly the one
    migration named name, else why not. A push sends every migration the database has not had, so
    an older one never applied would otherwise go with the one Dan applied (Dan, 2026-11-11, #2800)."""
    if not isinstance(pending, list) or not all(isinstance(p, str) and p.strip() for p in pending):
        return ("Dan's Apply recorded no list of the migrations the dry run would push, so what else this "
                "push would send is unknown")
    if not pending:
        return "Dan's Apply recorded an empty list of the migrations the dry run would push"
    names = [os.path.basename(p.strip()) for p in pending]
    if len(names) > 1:
        shown = ", ".join(n[:120] for n in names[:20]) + (", and more" if len(names) > 20 else "")
        return ("the dry run Dan saw would push " + str(len(names)) + " migrations (" + shown
                + "), and an Apply covers a push of the one he applied, " + name)
    if names[0] != name:
        return ("the dry run Dan saw would push " + names[0][:120] + ", not " + name
                + ", the migration he applied")
    return None


def _dry_run_why_not(dries, workdir, folder, names, dry_dir):
    """None when a dry run of workdir's migrations came before the Apply, and nothing in folder
    (holding the .sql files names) has changed since it was sent, else why not (claude-config#2829).
    The latest such dry run is the one judged: the list on the picker was copied from it."""
    latest, unread = _latest_dry(dries, workdir, dry_dir)
    if latest is None and unread is not None:
        return ("a command naming --dry-run before Dan's Apply could not be read (" + unread
                + "), so whether it was a dry run of this project could not be told")
    if latest is None:
        return ("no dry run of this project's migrations finished in this session before Dan's Apply, "
                "so the list of what the push would send was never shown to him")
    changed, why = _changed_since(folder, names, latest[0][0])
    if why is not None:
        return why
    if changed:
        return (changed + " written, renamed or added after "
                "the dry run Dan saw, so the push could send what that dry run did not list")
    return None


def _latest_dry(dries, workdir, read):
    here = os.path.realpath(workdir)
    latest, unread = None, None
    for dry in dries:
        try:
            got = read(dry[2], dry[1]) if read is not None else None
        except Exception as e:
            got, unread = None, type(e).__name__
        d = got[0] if isinstance(got, tuple) else got
        if d is not None and os.path.realpath(d) == here:
            latest = (dry, got)
    return latest, unread


def _changed_since(folder, names, sent):
    changed = []
    for n in names:
        try:
            if os.stat(os.path.join(folder, n)).st_ctime_ns >= sent:
                changed.append(n)
        except OSError as e:
            return None, n + " could not be read (" + type(e).__name__ + ")"
    if not changed:
        return None, None
    shown = ", ".join(n[:120] for n in changed[:20]) + (", and more" if len(changed) > 20 else "")
    return shown + (" was" if len(changed) == 1 else " were"), None


UNDOES_A_DRY_RUN = re.compile(r"\bmigrations?[\s\\]+(?:repair|down)\b|\bdb[\s\\]+reset\b")
APPLIED_TABLE = "schema_migrations"
APPLIED_TABLE_BYTES = APPLIED_TABLE.encode("utf-8", "strict")
COMMAND_TOOLS = {"Bash": "command", "Monitor": "command"}
COMMAND_TOOL_BYTES = tuple(('"' + name + '"').encode("utf-8", "strict") for name in COMMAND_TOOLS)
WRITES_ROWS = re.compile(r"\b(?:delete|update|insert|truncate|drop|alter|merge|copy)\b", re.I)
DRY_RUN_MINUTES = 30
DRY_RUN_NS = DRY_RUN_MINUTES * 60 * 10 ** 9
STAMP_SLACK_NS = 2 * 10 ** 9
AGENT_FILE = re.compile(r"agent-[A-Za-z0-9_-]{1,80}\.jsonl")
PLAIN_SQL = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,250}\.sql")
AGENT_ID = re.compile(r"[A-Za-z0-9_-]{1,80}")
DRY_LIST_HEAD = "Would push these migrations:"
DRY_LIST_LINE = re.compile(r"\s*\u2022\s*(\S+)\s*")


def _dry_list(text):
    if not isinstance(text, str):
        return None
    lines = text.splitlines()
    records = [line.strip() for line in lines if line.strip().startswith("{") and '"dryRun"' in line]
    if len(records) != 1:
        return None
    try:
        got = json.loads(records[0])
    except ValueError:
        return None
    if not isinstance(got, dict) or got.get("dryRun") is not True:
        return None
    names = got.get("migrations")
    if not isinstance(names, list) or not all(isinstance(n, str) and PLAIN_SQL.fullmatch(n) for n in names):
        return None
    if got.get("seeds") != [] or got.get("roles") != [] or got.get("upToDate") is not (not names):
        return None
    listed, listing = [], False
    for line in lines:
        if line.strip() == DRY_LIST_HEAD:
            listing = True
            continue
        if listing:
            m = DRY_LIST_LINE.fullmatch(line)
            if m is None:
                listing = False
            else:
                listed.append(m.group(1))
    if listed != names or len(set(names)) != len(names):
        return None
    return names


def _on_applied_table(text):
    return APPLIED_TABLE in text.lower()


def _unsettles(command, is_shell, cwd, texts_run, files_run=None):
    shown = " ".join(command.split())[:80]
    if _on_applied_table(command) and WRITES_ROWS.search(command):
        return "a command that can change " + APPLIED_TABLE + ", the table of applied migrations (" + shown + "),"
    if not is_shell:
        return None
    if "supabase" in command and UNDOES_A_DRY_RUN.search(command):
        return "a command that can change which migrations are pending (" + shown + ")"
    if texts_run is None:
        return None
    try:
        texts = texts_run(command, cwd if isinstance(cwd, str) else "")
    except Exception as e:
        return "a command that could not be read (" + type(e).__name__ + ": " + shown + ")"
    for text in texts:
        if ("supabase" in text and UNDOES_A_DRY_RUN.search(text)) or (_on_applied_table(text) and WRITES_ROWS.search(text)):
            return ("a command that can change which migrations are pending (" + " ".join(text.split())[:80]
                    + ", run by " + shown + ")")
    if files_run is None:
        return None
    try:
        files = files_run(command, cwd if isinstance(cwd, str) else "")
    except Exception as e:
        return "a command whose statement files could not be read (" + type(e).__name__ + ": " + shown + ")"
    for name, text, why in files:
        if text is None:
            return ("a statement file that could not be read (" + str(name)[:120] + ": " + str(why)[:200]
                    + "), run by " + shown + ",")
        if _on_applied_table(text) and WRITES_ROWS.search(text):
            return ("a statement file that can change " + APPLIED_TABLE + ", the table of applied migrations ("
                    + str(name)[:120] + ", run by " + shown + "),")
    return None


def _agent_files(transcript_path):
    top = os.path.join(transcript_path[:-len(".jsonl")], "subagents")
    unlisted = "the transcripts of this session's agents could not be listed ("
    linked = ("among the transcripts of this session's agents is a link, which is not followed, so what its "
              "agents sent cannot be told")
    if os.path.islink(top):
        return None, None, "the folder " + linked
    files, links, folders = [], [], [top]
    while folders:
        folder = folders.pop()
        try:
            with os.scandir(folder) as entries:
                for entry in entries:
                    if entry.is_symlink():
                        if AGENT_FILE.fullmatch(entry.name):
                            links.append(entry.path)
                        elif os.path.isdir(entry.path):
                            return None, None, "a folder " + linked
                    elif entry.is_dir(follow_symlinks=False):
                        folders.append(entry.path)
                    elif AGENT_FILE.fullmatch(entry.name):
                        files.append(entry.path)
        except (FileNotFoundError, NotADirectoryError) as e:
            if folder != top:
                return None, None, unlisted + type(e).__name__ + ")"
        except OSError as e:
            return None, None, unlisted + type(e).__name__ + ")"
    return sorted(files), sorted(links), None


def _own_transcripts(agent_id, files, links):
    if agent_id is None or agent_id == "":
        return [], None
    whose = "the transcript of the agent that sends it "
    if not (isinstance(agent_id, str) and AGENT_ID.fullmatch(agent_id)):
        return None, whose + "could not be found: the agent's id is not a plain name"
    name = "agent-" + agent_id + ".jsonl"
    if any(os.path.basename(path) == name for path in links):
        return None, whose + "is a link, which is not followed, so what that agent sent cannot be told"
    own = [path for path in files if os.path.basename(path) == name]
    if not own:
        return None, whose + "could not be found among this session's agents, so what that agent sent cannot be told"
    return own, None


def _changed_agents(files, links, walked, sent):
    unread = "the transcript of one of this session's agents could not be read ("
    out = []
    for path in files:
        if path in walked:
            continue
        try:
            if os.stat(path).st_mtime_ns >= sent:
                out.append(path)
        except OSError as e:
            return None, unread + type(e).__name__ + ")", False
    for path in links:
        try:
            if os.stat(path).st_mtime_ns >= sent:
                return None, ("the transcript of one of this session's agents is a link, which is not followed, and "
                              "what it points at changed after the dry run, so what that agent sent cannot be told"), True
        except FileNotFoundError:
            continue
        except OSError as e:
            return None, unread + type(e).__name__ + ")", False
    return out, None, False


def pending_push(workdir, include_all, session_id, transcript_path, agent_id, dry_run, texts_run=None, now_ns=None,
                 files_run=None):
    if not isinstance(transcript_path, str) or not transcript_path.endswith(".jsonl"):
        return None, "this session's transcript could not be read (it names no transcript file)", False
    files, links, why = _agent_files(transcript_path)
    if why is not None:
        return None, why, False
    own, why = _own_transcripts(agent_id, files, links)
    if why is not None:
        return None, why, False
    paths = [transcript_path] + own
    dries, ran = [], []
    for k, path in enumerate(paths):
        try:
            dries.extend(_walk(path, session_id, SOURCE, APPLY, ran=ran)[1])
        except (OSError, TypeError, ValueError) as e:
            whose = "this session's transcript" if k == 0 else "the transcript of the agent that sends it"
            return None, whose + " could not be read (" + type(e).__name__ + ")", False
    now = time.time_ns() if now_ns is None else now_ns
    dries.sort(key=lambda dry: dry[0])
    ahead = [dry for dry in dries if dry[0] - now > STAMP_SLACK_NS]
    latest, unread = _latest_dry([dry for dry in dries if dry[0] - now <= STAMP_SLACK_NS], workdir, dry_run)
    if latest is None:
        if _latest_dry(ahead, workdir, dry_run)[0] is not None:
            return None, ("this session's last dry run of it is stamped later than this clock reads, so when it "
                          "ran cannot be told and it does not count"), True
        if unread is not None:
            return None, "a command naming --dry-run in this session could not be read (" + unread + ")", True
        return None, "no dry run of this directory's migrations finished in this session", True
    (sent, _, _, text), (_, dry_all) = latest
    if bool(dry_all) != bool(include_all):
        return None, ("this session's last dry run of it was sent " + ("with" if dry_all else "without")
                      + " --include-all and the push is sent " + ("with" if include_all else "without")
                      + " it, so the two do not send the same files"), True
    if now - sent > DRY_RUN_NS:
        return None, ("this session's last dry run of it is older than " + str(DRY_RUN_MINUTES)
                      + " minutes, and what is pending can have changed since"), True
    others, why, settles = _changed_agents(files, links, paths, sent)
    if why is not None:
        return None, why, settles
    for path in others:
        try:
            _walk(path, session_id, SOURCE, APPLY, ran=ran)
        except (OSError, TypeError, ValueError) as e:
            return None, "the transcript of one of this session's agents could not be read (" + type(e).__name__ + ")", False
    for at, cwd, command, is_shell in ran:
        if at is not None and at < sent:
            continue
        unsettled = _unsettles(command, is_shell, cwd, texts_run, files_run)
        if unsettled is not None:
            return None, unsettled + " was sent after the dry run", True
    names = _dry_list(text)
    if names is None:
        return None, "the list its last dry run printed could not be read", True
    folder = os.path.join(workdir, "supabase", "migrations")
    try:
        present = sorted(n for n in os.listdir(folder) if n.endswith(".sql"))
    except OSError as e:
        return None, "supabase/migrations could not be read (" + type(e).__name__ + ")", False
    missing = [n for n in names if n not in present]
    if missing:
        return None, missing[0][:120] + ", which the dry run lists, is not in supabase/migrations", True
    links = [n for n in names if os.path.islink(os.path.join(folder, n))]
    if links:
        return None, links[0][:120] + " is a link, and what it points at can change with no trace in the folder", False
    changed, why = _changed_since(folder, present, sent)
    if why is not None:
        return None, why, False
    if changed:
        return None, (changed + " written, renamed or added after the dry run, so the push could send what "
                      "that dry run did not list"), True
    try:
        if os.stat(os.path.join(workdir, "supabase", ".temp", "project-ref")).st_ctime_ns >= sent:
            return None, "the project it is linked to was set after the dry run", True
    except FileNotFoundError:
        pass
    except OSError as e:
        return None, "supabase/.temp/project-ref could not be read (" + type(e).__name__ + ")", False
    return [os.path.join(folder, n) for n in names], None, False


def _why_not(meta, dries, ref, folder, names, file, workdir, dry_dir):
    """None when this Apply covers the run, else why not: for a push (file None) of folder's
    migrations, names its .sql files in order; for a `db query` write, of file. Both to project
    ref; dries are the dry runs that finished before the Apply (applies())."""
    newest = names[-1]
    mig, sha, aref = meta.get("migration"), meta.get("sha256"), meta.get("project_ref")
    if not (isinstance(mig, str) and os.path.isabs(mig) and isinstance(sha, str) and SHA.fullmatch(sha.lower())
            and isinstance(aref, str) and aref):
        return "Dan's Apply does not name a file by its absolute path, its sha256 and a project ref"
    name = os.path.basename(mig)
    if aref != ref:
        return "Dan's Apply named project " + aref[:64] + ", and this goes to project " + ref
    if file is not None:
        if os.path.realpath(mig) != os.path.realpath(file):
            return "Dan's Apply named " + mig[:300] + ", not " + file[:300]
    elif os.path.realpath(os.path.dirname(mig)) != os.path.realpath(folder):
        return "Dan's Apply named " + mig[:300] + ", which is not in this project's supabase/migrations"
    elif name != newest:
        return ("Dan's Apply named " + name + ", and " + newest + " is a newer migration this push would "
                "apply too")
    else:
        why = _pending_why_not(meta.get("pending"), name) or _dry_run_why_not(dries, workdir, folder, names, dry_dir)
        if why is not None:
            return why
    try:
        now = _sha256(mig)
    except OSError as e:
        return name + " could not be read (" + type(e).__name__ + ")"
    if now != sha.lower():
        return name + " has changed since Dan's Apply"
    return None


def _flags_why_not(flags, allowed, covers):
    """None when flags [(name, written with =, value)] name only the linked project and flags in
    allowed, else why not, ending with covers ("an Apply covers only a push")."""
    extra = sorted({name for name, _, _ in flags} - allowed)
    if extra:
        return "it carries " + ", ".join(extra) + ", and " + covers + " to the linked project"
    for name, eq, value in flags:
        if name == "--linked" and eq and value.lower() not in TRUE_WORDS:
            return "it carries " + name + "=" + value[:20] + ", and " + covers + " to the linked project"
    return None


def _linked_ref(workdir):
    """(the ref of the project workdir is linked to, None), or (None, why it could not be read)."""
    try:
        with open(os.path.join(workdir, "supabase", ".temp", "project-ref"), "rb") as f:
            # A ref that is not UTF-8 is no ref: refusing it is the decision.
            ref = f.read(200).decode("utf-8", "strict").strip()
    except (OSError, UnicodeDecodeError) as e:
        return None, ("the project it is linked to could not be read from supabase/.temp/project-ref ("
                      + type(e).__name__ + ")")
    if not REF.fullmatch(ref):
        return None, "supabase/.temp/project-ref does not hold a project ref"
    return ref, None


def is_list_record(tool, tool_input):
    """The file_path an Edit, Write or MultiEdit writes when it is under the record of the list
    lines Dan approved (a state/supabase-test-projects folder, wherever it sits), else None."""
    if tool not in EDIT_TOOLS or not isinstance(tool_input, dict):
        return None
    path = tool_input.get("file_path")
    if not isinstance(path, str):
        return None
    parts = os.path.normpath(path.replace("\\", "/")).lower().split("/")
    held = list(RECORD_PARTS)
    return path if any(parts[i:i + len(held)] == held for i in range(len(parts))) else None


def _uncommitted(path, raw, deadline):
    """None when raw, the bytes of the file at path, are what git has committed for it at HEAD,
    else why not. Only a committed list is trusted, so a session that adds a live ref to it, which
    it can do with any shell command, is asked about until the change is committed."""
    folder, name = os.path.split(path)
    r, why = _git(folder, ["show", "HEAD:./" + name], deadline)
    if r is None:
        return "could not be compared with what git has committed: " + why
    if r.returncode != 0:
        return "is not committed in git, and only a committed list is trusted"
    if r.stdout != raw:
        return "differs from what git has committed, and only a committed list is trusted"
    return None


RECORD_PARTS = ("state", TEST_LIST.split(os.sep)[-1])


def _record_dir():
    home = os.environ.get("CLAUDE_HOME") or os.path.join(os.path.expanduser("~"), ".claude")
    return os.path.join(home, *RECORD_PARTS)


def _digest(*parts):
    import hashlib
    return hashlib.sha256("\0".join(parts).encode("utf-8", "surrogateescape")).hexdigest()


def _clone(folder, deadline):
    """(the clone folder is a checkout of, folder's path inside the checkout, None), or (None, None,
    why git could not say). The clone is its git common directory, resolved, which every worktree
    of one clone shares and no other clone does; the path is "" at the top, else ends with a slash."""
    r, why = _git(folder, ["rev-parse", "--git-common-dir", "--show-prefix"], deadline)
    if r is None:
        return None, None, why
    if r.returncode != 0:
        return None, None, "git rev-parse failed (exit " + str(r.returncode) + ")"
    out = r.stdout.decode("utf-8", "surrogateescape").split("\n")
    if not out[0]:
        return None, None, "git named no clone"
    return os.path.realpath(os.path.join(folder, out[0])), (out[1] if len(out) > 1 else ""), None


def _on_record():
    """(the lines on this Mac's record of approved lines, None), or (None, why it could not be
    read). No record yet is an empty one."""
    record = os.path.join(_record_dir(), "approved")
    try:
        with open(record, "rb") as f:
            return set(f.read().decode("ascii", "replace").split()), None
    except FileNotFoundError:
        return set(), None
    except OSError as e:
        return None, ("the record of the lines Dan approved, " + record + ", could not be read ("
                      + type(e).__name__ + "), so no line is trusted")


def _put_on_record(keys):
    """Add lines Dan approved in a picker to the record: None once they are on it, else why not,
    which is said beside the call his picker still lets through (_keep,
    claude-config#3058). Before, the failure was swallowed: his picker let the call through,
    nothing was kept, and the next session asked him to approve the same line again with no
    reason given."""
    folder = _record_dir()
    record = os.path.join(folder, "approved")
    try:
        # A key is a hex digest, so strict is the decision: a key holding anything else is refused
        # before the record is opened, and never written as a line that would trust nothing. The
        # leading newline ends any fragment an earlier short write left, so the first key here is
        # never fused onto it; the record is read by whitespace, so a blank line costs nothing.
        data = ("\n" + "\n".join(keys) + "\n").encode("ascii", "strict")
    except UnicodeError as e:
        return ("the record of the lines Dan approved, " + record + ", was not written: a key for it was not "
                "a hex digest (" + type(e).__name__ + ")")
    try:
        os.makedirs(folder, mode=0o700, exist_ok=True)
        fd = os.open(record, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
        try:
            written = os.write(fd, data)
        finally:
            os.close(fd)
    except OSError as e:
        return ("the record of the lines Dan approved, " + record + ", could not be written ("
                + type(e).__name__ + (": " + e.strerror if e.strerror else "") + ")")
    if written != len(data):
        return ("the record of the lines Dan approved, " + record + ", took only " + str(written) + " of the "
                + str(len(data)) + " bytes written to it")
    return None


def _not_kept(ref, why):
    return ("Dan approved the test project line " + _shown(ref, 80) + " in a picker in this session, but that "
            "approval could not be saved: " + why)


def _keep(key, ref, unkept):
    """Put the key of ref's line, which Dan approved in a picker, on the record, for a call that is
    not a subagent's. When the record cannot take it, his picker counts for the call all the same
    (his answer of 2026-11-16, module docstring), and why is put on unkept, the caller's list of
    notices, to be said beside the call and never as a question (claude-config#3058). A caller
    giving no list is refused before the write, so the omission shows on its first call and not on
    the first save that fails."""
    if unkept is None:
        raise TypeError("a call that writes the record of approved lines gave no list for what could not be saved")
    why = _put_on_record([key])
    if why is None:
        return
    unkept.append(_not_kept(ref, why) + ". His picker still counts for this call, but the line is "
                  "on no record, so a later session will ask him to approve it again until that record can be "
                  "written (claude-config#3058).")


def _trusted_by_dan(session_id, transcript_path, deadline=None):
    """({(a list's resolved path, a ref)} for every picker of this session Dan answered TRUST, None,
    untaken), or (nothing, why his pickers could not be looked for, {}). Fails closed: no
    transcript, one that cannot be read, or a picker naming no absolute list path or no ref gives
    nothing. The reason is kept apart so no question says he approved a line in no picker when
    none was read (L11). untaken is {(a list's resolved path, a ref): why} for each line he
    answered TRUST for in a picker that was not taken, because he could not have read it as
    written or the check of that could not run (#3321): the question about that line says so, and
    the question about any other line does not. deadline is the one the caller's git runs share,
    so the check of his pickers waits only for what is left of it (_picker_faults)."""
    if not isinstance(transcript_path, str) or not transcript_path or not isinstance(session_id, str) or not session_id:
        return set(), "the call named no session transcript" + UNLOOKED, {}
    unread = []
    try:
        found = _pickers(transcript_path, session_id, TRUST_SOURCE, TRUST, unread, deadline)
    except (OSError, ValueError) as e:
        return set(), ("this session's transcript could not be read (" + type(e).__name__ + ")"
                       + UNLOOKED), {}

    def line_of(meta):
        listed, ref = meta.get("list"), meta.get("project_ref")
        if isinstance(listed, str) and listed.startswith("/") and isinstance(ref, str) and REF.fullmatch(ref):
            return os.path.realpath(listed), ref
        return None
    lines = {line_of(meta) for meta, _ in found} - {None}
    untaken = {line_of(meta): why for (meta, _), why in unread if line_of(meta) not in lines}
    untaken.pop(None, None)
    return lines, None, untaken


# How a reason his pickers could not be looked for at all ends.
UNLOOKED = ", so a picker of his in this session could not be looked for"


def _unlooked(unread):
    """What a question adds, of lines the record does not hold, when Dan's pickers could not be
    looked for, or his picker for the line was not taken (unread, from _trusted_by_dan)."""
    return ", and " + unread


# How Dan approves a line, said by every question about one he has not.
HOW_TO_TRUST = ("To have it trusted, the main session asks Dan with an AskUserQuestion picker of one question whose "
                "options are labelled exactly `" + TRUST + "` and `Cancel`, carrying the metadata {\"source\": \""
                + TRUST_SOURCE + "\", \"list\": \"<absolute path of the list>\", \"project_ref\": \"<the ref>\"}, "
                "with no answers filled in (claude-config#3023)")
LIST_PATH = "/".join(TEST_LIST.split(os.sep))


def _unapproved(workdir, ref, deadline, session_id=None, transcript_path=None, agent=True, unkept=None):
    """None when Dan approved ref's line of workdir's TEST_LIST: it is on this Mac's record, or this
    session's transcript holds his picker for it, which is then put on the record unless the call
    is a subagent's (agent). Else why the line is not trusted. Fails closed: a clone git cannot
    name and a record that cannot be read approve nothing. A record that cannot take his picker
    still leaves the line approved for this call, and unkept, the caller's list, gets why (_keep)."""
    clone, prefix, why = _clone(workdir, deadline)
    if why is not None:
        return "whether Dan approved that line could not be told: " + why
    approved, why = _on_record()
    if why is not None:
        return why
    key = _digest("1", clone, prefix + LIST_PATH, ref)
    if key in approved:
        return None
    dan, unread, untaken = _trusted_by_dan(session_id, transcript_path, deadline)
    line =(os.path.realpath(os.path.join(workdir, TEST_LIST)), ref)
    if line in dan:
        if not agent:
            _keep(key, ref, unkept)
        return None
    unread = untaken.get(line, unread)
    if unread is not None:
        return ("that line is not on this Mac's record of the lines Dan approved" + _unlooked(unread)
                + ". A line counts only once he has approved it, whatever "
                "commit, merge, pull, rebase or cherry pick carried it to HEAD. " + HOW_TO_TRUST)
    return ("Dan has approved that line in no picker, on this Mac's record or in this session, and a line counts "
            "only once he has, whatever commit, merge, pull, rebase or cherry pick carried it to HEAD. " + HOW_TO_TRUST)


def on_test_project(workdir, flags, session_id=None, transcript_path=None, agent=True, unkept=None, ref=None):
    """(True, the ref) when a Supabase run in workdir with flags (a `db query` from a file or typed
    in, or a `db push`) goes to a project its checkout marks as test (TEST_LIST, claude-config#2643),
    else (False, why not). The project is the one workdir is linked to, or ref when the caller
    names one, as the night reader does for a connector call's project_id, which is then looked up
    in workdir's list. Fails closed: a
    list missing, unreadable, not text, larger than TEST_LIST_BYTES, other than what git has committed
    for it, or holding any line that is not a ref or a comment marks nothing, and nor does a line
    Dan has not approved in a picker (_unapproved, claude-config#3023), read from this Mac's record
    or from the transcript of session_id; agent is whether the call is a subagent's, and unkept
    the list of a call that is not, which gets why his picker for the line could not be saved on
    the record when it could not: the run passes on his picker all the same (_keep)."""
    why = _flags_why_not(flags, QUERY_FLAGS, "a test project's list covers only a run")
    if why is not None:
        return False, why
    if ref is None:
        ref, why = _linked_ref(workdir)
        if ref is None:
            return False, why
    elif not isinstance(ref, str) or not REF.fullmatch(ref):
        return False, "the call names no project ref"
    path = os.path.join(workdir, TEST_LIST)
    try:
        with open(path, "rb") as f:
            raw = f.read(TEST_LIST_BYTES + 1)
    except OSError as e:
        return False, "project " + ref + " is not marked as test: " + TEST_LIST + " could not be read (" + type(e).__name__ + ")"
    if len(raw) > TEST_LIST_BYTES:
        return False, "project " + ref + " is not marked as test: " + TEST_LIST + " is larger than a list of refs"
    deadline = time.monotonic() + COMMIT_SECONDS
    why = _uncommitted(path, raw, deadline)
    if why is not None:
        return False, "project " + ref + " is not marked as test: " + TEST_LIST + " " + why
    try:
        text = raw.decode("utf-8", "strict")
    except UnicodeDecodeError:
        return False, "project " + ref + " is not marked as test: " + TEST_LIST + " is not text"
    refs = set()
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if not REF.fullmatch(line):
            return False, ("project " + ref + " is not marked as test: " + TEST_LIST
                           + " holds a line that is not a project ref, so none of it is read")
        refs.add(line)
    if ref not in refs:
        return False, "project " + ref + " is not marked as test in " + TEST_LIST
    # In HEAD is not enough: the line counts only when Dan himself approved it, whatever route
    # carried it here (claude-config#3023).
    why = _unapproved(workdir, ref, deadline, session_id, transcript_path, agent, unkept)
    if why is not None:
        return False, "project " + ref + " is on " + TEST_LIST + " as committed, but is not trusted as test: " + why
    return True, ref


LIST_READERS = {"cat", "head", "tail", "grep", "egrep", "fgrep", "wc", "ls", "stat", "file", "diff",
                "cmp", "md5", "shasum", "sha256sum", "test", "["}
GIT_LIST_READS = {"diff", "show", "log", "status", "blame", "ls-files", "cat-file", "grep"}
GH_WRITES_NO_FILE = {"issue", "pr", "search", "api"}
RG_RUNS_A_COMMAND = ("--pre", "--hostname-bin")
FIND_ACTING = ("-exec", "-ok", "-delete", "-fprint", "-fls")
LIST_ENDS = r"[\"'\\]*($|[\s;&|()<>,:.?!`\]])"
PRINTS_PATHS = {"find", "ls", "rg"}
PRINTS_PATHS_GIVEN = (LIST_READERS - {"cat", "test", "["}) | {"git"}
PRINTS_TEXT = {"echo", "printf"}
GIT_HOOK_FOLDER = re.compile(r"\.git(/.*)?/hooks(/|$)|/(\.husky|\.githooks)(/|$)")
RUNS_ITS_INPUT = {"xargs", "parallel", "read", "sh", "bash", "zsh"}
COPIES_TO_LAST = {"mv", "cp", "ln", "rsync", "ditto", "install"}
ARCHIVES = {"tar", "bsdtar", "zip", "cpio", "pax"}
RUNS_NO_TEXT = {"cd", "echo", "printf", "mkdir", "true"}
GIT_RUNS_NO_TEXT = GIT_LIST_READS | {"add", "rm", "mv", "push", "fetch", "rev-parse", "branch"}
COMMIT_SECONDS = 6


def _list_name():
    return TEST_LIST.split(os.sep)[-1]


def _shown(text, most=160):
    t = " ".join(text.split())
    return t if len(t) <= most else t[:most] + " ..."


GIT_ACTING = ("--output", "-O", "--open-files-in-pager", "--ext-diff")


def _is_reader(words, sw, subs, also=()):
    if not words:
        return False
    if os.path.basename(words[0]) in LIST_READERS or words[0] in also:
        return True
    g = sw.git_read(words)
    return (bool(g) and g[0] in subs and "-c" not in g[1]
            and not any(w.startswith(GIT_ACTING) for w in words))


def _simple_command(text, sw, strip):
    body, assigns = sw.command_rest(text)
    redirects = []
    strip(text, redirects)
    return sw.command_words(strip(body)), redirects, assigns


def _only_reads(text, sw, strip, subs, also=()):
    """Whether one simple command reads and writes nothing: a reader from LIST_READERS, a word in
    also, or git with a subcommand in subs and none of GIT_ACTING, every redirection an input, a
    descriptor copy or /dev/null."""
    words, redirects, _ = _simple_command(text, sw, strip)
    for op, target in redirects:
        if ">" not in op:
            continue
        if target == "/dev/null" or (op.endswith("&") and re.fullmatch(r"\d+|-", target)):
            continue
        return False
    return _is_reader(words, sw, subs, also)


def _reads_past_record(words, redirects, sw):
    return (not any(_names_record(target) for op, target in redirects if ">" in op)
            and _is_reader(words, sw, GIT_LIST_READS))


def _only_mentions(words, redirects, sw):
    if not words or any(_names_record(target) for _, target in redirects):
        return False
    g = sw.git_read(words)
    if g:
        return g[0] == "commit" and "-c" not in g[1] and not _names_record(" ".join(g[1]))
    tool = sw.tool_read(words)
    if tool:
        return tool[1] in GH_WRITES_NO_FILE
    program = os.path.basename(words[0])
    if program == "rg":
        return not any(w.split("=", 1)[0] in RG_RUNS_A_COMMAND for w in words)
    return program == "find" and not any(w.startswith(FIND_ACTING) for w in words)


def _git(folder, args, deadline):
    """(the CompletedProcess, None) or (None, why git could not be run in folder before deadline)."""
    left = deadline - time.monotonic()
    if left <= 0:
        return None, "git took longer than " + str(COMMIT_SECONDS) + " seconds"
    env = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0")
    try:
        return subprocess.run(["git", "-C", folder, "-c", "core.quotepath=off"] + args, capture_output=True,
                              timeout=min(GIT_SECONDS, left), env=env, stdin=subprocess.DEVNULL), None
    except (OSError, subprocess.SubprocessError) as e:
        return None, "git could not be run (" + type(e).__name__ + ")"


def _runs_no_text(words, sw):
    if not words or os.path.basename(words[0]) in RUNS_NO_TEXT:
        return True
    g = sw.git_read(words)
    return bool(g) and g[0] in GIT_RUNS_NO_TEXT and "-c" not in g[1]


def _names_record(text, folder=""):
    text, name = text.lower(), _list_name()
    in_list_folder = os.path.basename(folder.rstrip("/")) == os.path.dirname(TEST_LIST)
    for m in re.finditer(re.escape(name), text):
        before, after = text[:m.start()], text[m.end():]
        by_path = before.endswith(LIST_PATH[:-len(name)])
        by_name = in_list_folder and re.search(r"(^|[\s>])$", before)
        if not (by_path or by_name) or not re.match(LIST_ENDS, after):
            return True
    return False


def _prints_record_path(program, words, by_state):
    if program in PRINTS_PATHS:
        return True
    return program in PRINTS_PATHS_GIVEN and (by_state or any("/" in w and _names_record(w) for w in words))


def _reaches_state(rest, acting, folders):
    state = RECORD_PARTS[-2]
    word = r"(^|[/\s\"'=])" + state + r"($|[/\s\"';&|)])"
    path = r"/" + state + r"($|[^\w.-])|(^|[^\w.-])" + state + r"/|[\"']" + state + r"[\"']"
    return (any(state in folder.lower().split("/") for folder in folders)
            or any(re.search(word, text, re.I) for text in acting) or re.search(path, rest, re.I) is not None)


def _writes_git_hook(folder, redirects):
    return any(">" in op and not target.isdigit() and GIT_HOOK_FOLDER.search(os.path.join("/", folder, target.strip("\"'")))
               for op, target in redirects)


def _without(command, texts):
    for text in sorted(texts, key=len, reverse=True):
        command = command.replace(text, "", 1)
    return command


def _carries_list_away(words):
    program = os.path.basename(words[0]) if words else ""
    if program in ARCHIVES:
        return True
    return program in COPIES_TO_LAST and (
        any(w == "-t" or w.startswith("--target-directory") for w in words) or _list_name() not in words[-1].lower())


def keep_approvals(session_id, transcript_path, unkept):
    deadline = time.monotonic() + COMMIT_SECONDS
    lines, _, _ = _trusted_by_dan(session_id, transcript_path, deadline)
    approved, unread = _on_record()
    if unread is not None:
        unkept.extend(_not_kept(ref, unread) for _, ref in sorted(lines))
        return
    for listed, ref in sorted(lines):
        if not listed.endswith("/" + LIST_PATH):
            continue
        folder = listed[:-len(LIST_PATH)]
        if not os.path.isdir(folder):
            continue
        clone, prefix, why = _clone(folder, deadline)
        if why is not None:
            unkept.append(_not_kept(ref, why))
            continue
        key = _digest("1", clone, prefix + LIST_PATH, ref)
        if key not in approved:
            _keep(key, ref, unkept)


def record_shell_change(command, cwd, sw, strip):
    name = _list_name()
    if name not in command.lower():
        return None
    record = "this hook's record of the test project lines Dan approved (" + "/".join(RECORD_PARTS) + ")"
    here = cwd if isinstance(cwd, str) and cwd.startswith("/") else ""
    runs_no_text, runs_input, readers = not sw.read_crudely(command, here), False, []
    harmless, others = [], []
    for folder, text, _, unread, _ in sw.every_command(command, here):
        folder = folder or here
        words, redirects, assigns = _simple_command(text, sw, strip)
        program = os.path.basename(words[0]) if words else ""
        if _writes_git_hook(folder, redirects):
            runs_no_text = False
        if not unread and not _names_record(assigns) and (_reads_past_record(words, redirects, sw)
                                                          or _only_mentions(words, redirects, sw)):
            harmless.append(text)
            if _names_record(text) and (program in PRINTS_PATHS or _is_reader(words, sw, GIT_LIST_READS)):
                readers.append((text, program, words))
            continue
        others.append((folder, text, words, program))
        if not RUNS_ITS_INPUT.isdisjoint([program] + [os.path.basename(w) for w in text.split()]):
            runs_input = True
        if unread or not _runs_no_text(words, sw):
            runs_no_text = False
    by_state = _reaches_state(_without(command, harmless), [text for _, text, _, program in others if program not in PRINTS_TEXT],
                              [here] + [folder for folder, _, _, _ in others])
    for folder, text, words, _ in others:
        if _names_record(text, folder) or name in text.lower() and (by_state or _carries_list_away(words)):
            return ("the command `" + _shown(text) + "` could write " + record
                    + ", which only a picker he answered Trust adds to")
    if runs_input:
        whole = _reaches_state(command, [], [here] + [folder for folder, _, _, _ in others])
        for text, program, words in readers:
            if _prints_record_path(program, words, whole):
                return ("the command `" + _shown(text) + "` can print the path of " + record + " beside a command "
                        "that runs what it is handed")
    rest = _without(command, harmless + [text for _, text, _, _ in others])
    if not runs_no_text and (_names_record(rest) or by_state and name in rest.lower()):
        return ("the command holds the name of " + record + " where this hook cannot tell whether it writes "
                "it (a heredoc, or a string it cannot read)")
    return None


def covered(workdir, flags, session_id, transcript_path, file=None, dry_dir=None):
    """(True, the sentence naming the Apply) when Dan's Apply in this session covers a run in
    workdir with flags [(name, written with =, value)]: a `db push` when file is None, else a
    `db query` running the statements of file, an absolute path. Else (False, why not). dry_dir
    reads which directory a Bash command dry runs a push of (module docstring)."""
    why = _flags_why_not(flags, PUSH_FLAGS if file is None else QUERY_FLAGS, "an Apply covers only "
                         + ("a push" if file is None else "a run"))
    if why is not None:
        return False, why
    if not isinstance(session_id, str) or not session_id:
        return False, "the call names no session, so no Apply in it could be found"
    if not isinstance(transcript_path, str) or not transcript_path:
        return False, "the call names no session transcript, where Dan's Apply would be"
    ref, why = _linked_ref(workdir)
    if ref is None:
        return False, why
    folder, names = os.path.join(workdir, "supabase", "migrations"), [None]
    if file is None:
        try:
            names = sorted(n for n in os.listdir(folder) if n.endswith(".sql"))
        except OSError as e:
            return False, "its supabase/migrations folder could not be read (" + type(e).__name__ + ")"
        if not names:
            return False, "its supabase/migrations folder holds no migration"
    unread = []
    try:
        given = applies(transcript_path, session_id, unread)
    except OSError as e:
        return False, ("the session's transcript, where Dan's Apply would be, could not be read ("
                       + type(e).__name__ + ")")
    why = None
    for meta, dries in reversed(given):
        why = _why_not(meta, dries, ref, folder, names, file, workdir, dry_dir)
        if why is None:
            what = "migration " + names[-1] if file is None else os.path.basename(file)
            return True, ("Dan answered Apply for " + what + " on project " + ref
                          + " in this session, and the file is unchanged since")
    # An Apply that would have covered this run, given in a picker he could not read or one the
    # check could not judge, is the reason said, ahead of any other (#3321, L11).
    for (meta, dries), reason in reversed(unread):
        if _why_not(meta, dries, ref, folder, names, file, workdir, dry_dir) is None:
            return False, reason
    if given:
        return False, why
    # Never reported as no Apply at all when he gave one that was not taken.
    return False, unread[-1][1] if unread else "Dan has answered no /db-apply Apply in this session"
