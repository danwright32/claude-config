#!/usr/bin/env bash
# Tests that the four gates reading a gh command through gh_issue_scan.py judge a Bash command by
# the reading the shared reader gives a caller that asks which lines it is unsure of
# (claude-config#3472, the third group): check-work-names-publish.sh, require-issue-fields.sh,
# no-session-link-in-comments.sh, and announce-label-ask.sh's check of a command that puts the
# announce label on a pull request.
#
# Each read a command through lib/shell-words.py without asking. The reader took a # for a comment
# by a rule the shell does not follow, so a gh command on the rest of that line was left out of
# what the gate judged: 18 shapes, measured against bash and zsh for claude-config#3464 (they are
# test-shell-words-comment-start.sh's, as test-unsure-reading-gates.sh holds them for the second
# group). The reader reads on where every shell does, and names the line where it cannot tell, a
# heredoc it cannot find the end of (#3492, #3566) and an operator a backslash and a line break
# split (#3504), but only for a caller that asks.
#
# What must hold for each gate:
#   - the command it refuses, behind each of the 18 shapes, is refused: in the gate's own words
#     where every shell reads the # inside a word (the reader reads on), and as a command the gate
#     could not check, in the sentence for the mark, where the reader names the line;
#   - the same command in plain sight is refused in the words it always was (the control);
#   - a command the gate has nothing against, behind the same shape, passes (the quiet twin),
#     except behind a line the reader names, which the gate cannot check whatever stands there;
#   - a command that does not name gh never reaches these judges, named line or not;
#   - a real comment and an ordinary heredoc hide nothing and pass as they did;
#   - what the gate refused by the reading it always made, it still refuses, where the asked
#     reading finds nothing (the # opens a heredoc that holds the command as text);
#   - beside a library folder that lacks lib/unsure-reading.py, lib/db-write-calls.py (where the
#     rule lives), or a reader that can be asked, the gate refuses no less than it did.
# And for the door (lib/unsure-reading.py): a gate that keeps the readings its first reading made
# is not made to judge the command a second time where the reader gives a caller that asks the
# very same readings, since three of these gates ask GitHub or git as they judge.
#
# Every command here is only ever text in a payload handed to a gate: nothing a case names runs.
# The only programs started are the gates, python3, and a stand in for gh that answers from files
# in the suite's own folder. Every repository, organisation and name is invented.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

GATE_FILES=(check-work-names-publish.sh work_names_publish_gate.py require-issue-fields.sh issue_field_gate.py no-session-link-in-comments.sh session_link_comment_gate.py announce-label-ask.sh announce_label_gate.py gh_issue_scan.py)
missing=""
for f in "${GATE_FILES[@]}" lib/unsure-reading.py lib/db-write-calls.py lib/shell-words.py lib/work-names.py; do
  [ -f "$DIR/$f" ] || missing="$missing $f"
done
for tool in python3 shasum; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool(on PATH)"
done
if [ -n "$missing" ]; then
  echo "FAIL: test-unsure-reading-gh-gates: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/bin" "$WORK/checkout" "$WORK/state/announce-approvals" "$WORK/declared"

# A stand in for gh, for the work names gate's own reads: two signed in accounts, which invented
# repository is public, and the list of work repositories (its shapes are test-work-names-publish.sh's).
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$1 $2" in
  "auth status")
    printf '{"hosts":{"github.com":[{"login":"alice","active":true,"state":"success"}]}}\n'
    exit 0 ;;
  "auth token")
    printf 'tok-alice\n'; exit 0 ;;
  "repo view")
    slug=""
    [ "$3" != "--json" ] && slug="$3"
    [ -n "$slug" ] || slug="${GH_REPO:-$(cat "$PWD/.fake-default" 2>/dev/null)}"
    [ -n "$slug" ] || { echo "no git remotes found" >&2; exit 1; }
    while read -r s v; do
      [ "$s" = "$slug" ] || continue
      printf '{"nameWithOwner":"%s","visibility":"%s"}\n' "$s" "$v"; exit 0
    done < "$FAKE_VIS"
    echo "GraphQL: Could not resolve to a Repository with the name '$slug'." >&2; exit 1 ;;
  "api -H")
    case "$*" in *contents/repos.json*) cat "$FAKE_LIST"; exit 0 ;; esac ;;
  "api graphql")
    o=""; n=""
    for a in "$@"; do case "$a" in owner=*) o="${a#owner=}" ;; name=*) n="${a#name=}" ;; esac; done
    while read -r s v; do
      [ "$s" = "$o/$n" ] || continue
      printf '{"data":{"repository":{"nameWithOwner":"%s","object":null}}}\n' "$s"; exit 0
    done < "$FAKE_VIS"
    printf '{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","path":["repository"]}]}\n'
    echo "gh: Could not resolve to a Repository with the name '$o/$n'." >&2; exit 1 ;;
esac
echo "fake gh: unexpected call: $*" >&2
exit 1
SH
chmod +x "$WORK/bin/gh"
printf '%s\n' '{"tokenByOwner":{"Acme-Corp":"X"},"repos":[{"owner":"Acme-Corp","name":"acme-widgets","label":"widgets"}]}' > "$WORK/list.json"
printf 'danwright-test/public-notes PUBLIC\ndanwright-test/private-notes PRIVATE\n' > "$WORK/visibility"
printf 'danwright-test/public-notes' > "$WORK/checkout/.fake-default"
printf '# Global\n\n## Projects\n\nOn Dans-MacBook-Pro:\n- `~/thornbury-app`: Vite\n\n## Writing Style\n' > "$WORK/CLAUDE.md"
printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1 > "$WORK/extra-hash"

# Three copies of the gates with every library beside them, each then made to lack one thing, so
# the absence is written here where it can be read: the door the gates ask through, the library the
# rule lives in, and a reader that can be asked (its commands() takes no `unsure`: every use of the
# name is renamed, which leaves a reader that reads as it does and cannot be asked).
copy_hooks() {   # copy_hooks <dest>
  mkdir -p "$1/lib"
  local f
  for f in "${GATE_FILES[@]}"; do cp "$DIR/$f" "$1/"; done
  [ -d "$DIR/bin" ] && cp -R "$DIR/bin" "$1/bin"
  find "$DIR/lib" -mindepth 1 -maxdepth 1 ! -name __pycache__ -exec cp -R {} "$1/lib/" \;
  find "$1/lib" -name __pycache__ -prune -exec rm -rf {} +
}
copy_hooks "$WORK/nohelp" && rm -f "$WORK/nohelp/lib/unsure-reading.py"
copy_hooks "$WORK/norule" && rm -f "$WORK/norule/lib/db-write-calls.py"
copy_hooks "$WORK/oldreader"
renamed="$(python3 -B - "$WORK/oldreader/lib/shell-words.py" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
t, n = re.subn(r"(?<![A-Za-z0-9_])unsure(?![A-Za-z0-9_])", "unsure_not_asked", s)
open(p, "w").write(t)
print(n)
PY
)"
# A rename that matched nothing would leave a reader that CAN be asked, and its cases would prove
# nothing of one that cannot (L100). The count is read by the one test of a number above zero
# (lib/whole-number.sh), into a name of its own so that the failure can still quote what came back.
. "$DIR/lib/whole-number.sh"
if renamed_count="$(whole_above_zero "$renamed")" && [ -n "$renamed_count" ]; then
  check "#3472 the stand in for a reader that cannot be asked was made" ok
else
  check "#3472 the stand in for a reader that cannot be asked was made" "the rename found ${renamed:-nothing} to change"
fi

cat > "$WORK/cases.py" <<'PY'
import importlib.util, json, os, subprocess, sys, types

DIR, WORK = sys.argv[1], sys.argv[2]
NOHELP, NORULE, OLD = (os.path.join(WORK, n) for n in ("nohelp", "norule", "oldreader"))
ENV = dict(os.environ, HOME=os.path.join(WORK, "home"), PATH=os.path.join(WORK, "bin") + ":" + os.environ.get("PATH", ""),
           FAKE_LIST=os.path.join(WORK, "list.json"), FAKE_VIS=os.path.join(WORK, "visibility"),
           WORK_NAMES_EXTRA_HASHES=open(os.path.join(WORK, "extra-hash")).read().strip(),
           WORK_NAMES_PROJECT_LIST=os.path.join(WORK, "CLAUDE.md"), WORK_NAMES_PROJECT_HASHES="",
           WN_SHELL_SNAPSHOTS=os.path.join(WORK, "shell-snapshots"), HOOK_TESTS_RUNNING="1",
           ANNOUNCE_APPROVALS_DIR=os.path.join(WORK, "state", "announce-approvals"))
for name in ("CLAUDE_HOME", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_BRIDGE_SESSION_ID", "GH_TOKEN", "GH_REPO", "GATE_DIR",
             "PYTHONDONTWRITEBYTECODE"):
    ENV.pop(name, None)
CHECKOUT = os.path.join(WORK, "checkout")
LABEL = "changelog/announce"
LINK = "Claude-Session: https://claude.ai/code/session_0123abc"


class Gate:
    def __init__(self, key, wrapper, hidden, own, quiet, unchecked, degraded):
        self.key, self.name, self.wrapper, self.hidden, self.own = key, wrapper, wrapper, hidden, own
        self.quiet, self.unchecked, self.degraded = quiet, unchecked, degraded


# For each gate: a command it refuses (hidden), the words of that refusal when the command is read
# (own), a command that reaches its judge and that it has nothing against (quiet), the words of
# its refusal of a command it could not check (unchecked), and the words it has for a command it
# cannot read at all, which it also uses when the second reading cannot be made (degraded).
GATES = (
    Gate("names", "check-work-names-publish.sh",
         'gh issue comment 5 --repo danwright-test/public-notes --body "copied from the acme-widgets issue"',
         ("WORK NAME IN PUBLIC TEXT", "acme-widgets", "Scrub it"),
         'gh issue comment 5 --repo danwright-test/private-notes --body "copied from the acme-widgets issue"',
         ("WORK NAME IN PUBLIC TEXT", "whether this command posts a work organisation or repository name to a "
          "public repository could not be checked"),
         ("WORK NAME IN PUBLIC TEXT", "this command could not be read", "it names a gh command that posts text")),
    Gate("fields", "require-issue-fields.sh", 'gh issue create --title "Bug" --body "words"',
         ("This command would file 1 issue missing",),
         "gh issue list --limit 5",
         ("The issue field gate could not check this command", "whether it files an issue, or posts a body from a "
          "file, could not be told"),
         ("The issue field gate could not read this command",)),
    Gate("link", "no-session-link-in-comments.sh", 'gh pr comment 5 --body "done. %s"' % LINK,
         ("This would post the Claude session link in a comment",),
         'gh pr comment 5 --body "done"',
         ("The session link gate could not check this command", "whether it posts the Claude session link in a "
          "comment, review or reply could not be told"),
         ("The session link gate cannot read this command",)),
    Gate("label", "announce-label-ask.sh", "gh label edit bug --name " + LABEL,
         ("ANNOUNCE LABEL", "it renames another label to " + LABEL),
         "gh pr list --label " + LABEL,
         ("ANNOUNCE LABEL", "in a way that cannot be checked", "whether a command on it puts " + LABEL
          + " on a pull request could not be told"),
         ("ANNOUNCE LABEL", "this hook could not read this command")),
)
# The 18 shapes that hide a command from a caller that does not ask (claude-config#3464): the text
# up to the #, and what follows it up to the hidden command. In the first 17 every shell reads the
# # inside a word and runs the rest of the line. In the last, bash does and zsh does not, so the
# reader names the line.
READ_ON = (
    ("an escaped space", "echo a\\ ", "# c; "),
    ("three backslashes and a space", "echo a\\\\\\ ", "# c; "),
    ("an escaped tab", "echo a\\\t", "# c; "),
    ("an escaped ;", "echo a\\;", "# c; "),
    ("an escaped &", "echo a\\&", "# c; "),
    ("an escaped |", "echo a\\|", "# c; "),
    ("an escaped (", "echo a\\(", "# c; "),
    ("an escaped )", "echo a\\)", "# c; "),
    ("a $( ) right before it", "echo $(echo b)", "# c; "),
    ("a <( ) right before it", "cat <(echo b)", "# c; "),
    ("a $(( )) right before it", "echo $((1))", "# c; "),
    ("a line joined mid word", "echo a\\\n", "# c; "),
    ("a line joined after an escaped space", "echo a\\ \\\n", "# c; "),
    ("two lines joined mid word", "echo a\\\n\\\n", "# c; "),
    ("a line joined after an escaped ;", "echo a\\;\\\n", "# c; "),
    ("a line joined after a $( )", "echo $(echo b)\\\n", "# c; "),
    ("an escaped space, the rest of the line holding a whole string", "echo a\\ ", "# 'x'; "),
)
NAMED = (("an array right before it", "x=(a b)", "# c; "),)
# What each mark's refusal says that no other mark's does, and how it says to write the command.
SAYS = {
    "comment": "holds a # the shared reader cannot tell from a comment",
    "close": "opens a heredoc the shared reader cannot find the end of",
    "joined": "on a line that ends in a backslash before the heredoc's end marker is whole",
    "split": "whose end marker is quoted and holds a line break",
    "dollar": "whose end marker holds a dollar quote",
    "one line": "opens a heredoc in a text with no line break",
    "split operator": "holds an operator that a backslash and a line break split",
    "backquotes": "holds a # with a backquote before it and another after it on its line",
}
HOW = {
    "backquotes": "write a backslash before each of them, or put the whole text in single quotes with no double quotes around them",
    "comment": "Write that # inside quotes, or put the comment on a line of its own",
    "close": "End the heredoc with its marker alone on a line that follows no backslash",
    "joined": "Write the << and its whole end marker on one line",
    "split": "Write the end marker as one word on the line that opens the heredoc",
    "dollar": "Write the end marker as a plain word",
    "one line": "Put the heredoc's body and its end marker on lines of their own",
    "split operator": "Write the operator's two characters together on one line",
}
ISSUE = "claude-config#3472"


def behind(hidden):
    """(the mark, the shape, a command) for every heredoc the reader names: in each, some shell
    runs hidden, and the reader's own reading shows no such command (the shapes are
    test-db-write-ask-unsure-line.sh's)."""
    quoted = "echo '$(" + hidden + ")'"
    return (
        ("close", "a heredoc whose marker stands right after a body line that ends in a backslash",
         "cat <<E\nx\\\nE\n" + quoted + "\nE\n"),
        ("close", "a heredoc that no line ends, with a $( ) after it", "cat <<E\nx\n" + quoted + "\n"),
        ("joined", "a heredoc whose opener line ends in a backslash", "cat <<E\\\nOF\nx\nE\n" + quoted + "\nEOF\n"),
        ("split", "a heredoc whose quoted marker holds a line break", "sh <<'E\nF'\n: '\nE\nF\n' ; " + hidden + "\n: '\n"),
        ("dollar", "a heredoc whose marker holds a dollar quote", "cat <<$'E'\nx\n$E\n" + hidden + "\nE\n"),
        ("one line", "a heredoc typed on one line", "cat <<E; " + hidden + "; E"),
    )


def fire(gate, command, hooks=DIR):
    d = {"session_id": "s1", "hook_event_name": "PreToolUse", "cwd": CHECKOUT, "tool_name": "Bash",
         "tool_input": {"command": command, "description": "d"},
         "transcript_path": os.path.join(WORK, "no-transcript.jsonl")}
    p = subprocess.run(["bash", os.path.join(hooks, gate.wrapper)], input=json.dumps(d).encode(),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=ENV, cwd=CHECKOUT, timeout=300)
    out, err = p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")
    decision = reason = ""
    try:
        answer = (json.loads(out) if out.strip() else {}).get("hookSpecificOutput") or {}
        decision, reason = answer.get("permissionDecision") or "", answer.get("permissionDecisionReason") or ""
    except (ValueError, AttributeError):
        pass
    said = " ".join((reason + " " + err + ("" if decision else " " + out)).split())
    return p.returncode, decision, said


rows = []


def refused(gate, label, command, words, without=(), hooks=DIR):
    rc, decision, out = fire(gate, command, hooks)
    ok = (rc == 2 or decision == "deny") and all(w in out for w in words) and not any(w in out for w in without)
    rows.append(("ok" if ok else "wanted a refusal holding %r and not %r, got exit %d %s: %s"
                 % (words, without, rc, decision or "and no decision", out[:500]), "%s: %s" % (gate.name, label)))


def allowed(gate, label, command, hooks=DIR):
    rc, decision, out = fire(gate, command, hooks)
    rows.append(("ok" if rc == 0 and not decision and not out else "wanted it passed with nothing said, got exit %d %s: %s"
                 % (rc, decision or "and no decision", out[:500]), "%s: %s" % (gate.name, label)))


def unchecked(gate, mark):
    return gate.unchecked + (SAYS[mark], HOW[mark], ISSUE)


# check-work-names-publish.sh says once a session, beside the first gh command it passes, that the
# guard on gh is not in front of this session's PATH. That notice is spent here, in each copy of the
# hooks, so that a row which passes with nothing said can be told from one that does not.
for hooks in (DIR, NOHELP, NORULE, OLD):
    fire(GATES[0], GATES[0].quiet + "\n", hooks)

for g in GATES:
    # ---- 1. the command the gate refuses, behind each of the 18 shapes ----------------------------
    for shape, before, after in READ_ON:
        refused(g, "its command on the line of a # after %s is refused, in the gate's own words" % shape,
                before + after + g.hidden + "\necho done\n", g.own, (ISSUE,))
        # The control: the same command in plain sight, on a line of its own.
        refused(g, "(control) its command in plain sight after %s is refused in the words it always was" % shape,
                before + "\n" + g.hidden + "\necho done\n", g.own, (ISSUE,))
        # The quiet twin: a command the gate has nothing against, behind the same shape.
        allowed(g, "(quiet twin) a command it has nothing against on the line of a # after %s passes" % shape,
                before + after + g.quiet + "\necho done\n")
    for shape, before, after in NAMED:
        refused(g, "its command on the line of a # after %s is refused as a command it could not check" % shape,
                before + after + g.hidden + "\necho done\n", unchecked(g, "comment"))
        refused(g, "(control) its command in plain sight after %s is refused in the words it always was" % shape,
                before + "\n" + g.hidden + "\necho done\n", g.own, (ISSUE,))
        refused(g, "(the cost) a command it has nothing against on the line of a # after %s is refused, since the line could not be read" % shape,
                before + after + g.quiet + "\necho done\n", unchecked(g, "comment"))
        # None of the four judges is reached by a command that does not name gh.
        allowed(g, "(control) a command that does not name gh, with a # after %s, passes" % shape,
                before + after + "printf done\necho done\n")

    # ---- 2. every heredoc the reader names --------------------------------------------------------
    for mark, shape, command in behind(g.hidden):
        if mark == "one line":
            # gh_issue_scan.py ends a text with no line break by one, so the reading these gates
            # always made finds the command after the opener, and each refuses it as it always did.
            refused(g, "(as before) its command behind %s is refused in the words it always was" % shape, command,
                    g.own, (ISSUE,))
        else:
            refused(g, "its command behind %s is refused as a command it could not check, in the words for that mark" % shape,
                    command, unchecked(g, mark), tuple(SAYS[m] for m in SAYS if m != mark))
    for mark, shape, command in behind(g.quiet):
        if mark not in ("close", "one line") or shape.endswith("after it"):
            continue
        if mark == "one line" and g.key != "names":
            # Read with the line break gh_issue_scan.py ends it by, the text holds no line the
            # reader names, and the command after the opener is read and judged, as every shell
            # runs it. The work names gate also reads the text as it was typed, where it is named.
            allowed(g, "(as before) a command it has nothing against behind %s is read, and passes" % shape, command)
            continue
        refused(g, "(the cost) a command it has nothing against behind %s is refused, since the heredoc could not be read" % shape,
                command, unchecked(g, mark))

    # ---- 2b. a # between backquotes ---------------------------------------------------------------
    # The commonest way to meet a named line: backquotes written as text in a double quoted message,
    # with a # after a space between them. The reading the gate always made reaches the end of the
    # two line text (line 2 closes what line 1 left open), so the command after it is judged, and
    # passes, by that reading.
    others = tuple(SAYS[m] for m in SAYS if m != "backquotes")
    refused(g, "(the cost) a command it has nothing against after a line holding a # between backquotes is refused, in the words for that mark",
            'echo "run `date # now` here"\n: `"\n' + g.quiet + "\n", unchecked(g, "backquotes"), others)
    # Written as the refusal says, the same text is read and the command passes.
    allowed(g, "(the advice) with a backslash before each backquote, the same command passes",
            'echo "run \\`date # now\\` here"\n' + g.quiet + "\n")
    allowed(g, "(the advice) with the text in single quotes, the same command passes",
            "echo 'run `date # now` here'\n" + g.quiet + "\n")
    allowed(g, "(the advice) with the comment on a line of its own between backquotes that run a command, the same command passes",
            "x=`date\n# now\n`\n" + g.quiet + "\n")
    # On one line the reading the gate always made gives up. The work names gate refuses a command
    # it cannot read that names a gh command posting text, as it always did; the other three had
    # nothing against the text and passed it.
    said = "the " + LABEL + " label, see `git log # all` here"
    if g.key == "names":
        refused(g, "(as before) a message that quotes a line with a # between backquotes is refused as a command it cannot read",
                'gh pr comment 5 --body "' + said + '"', g.degraded, (ISSUE,))
    else:
        refused(g, "(the cost) a message that quotes a line with a # between backquotes is refused, in the words for that mark",
                'gh pr comment 5 --body "' + said + '"', unchecked(g, "backquotes"), others)
    allowed(g, "(the advice) the same message with a backslash before each backquote passes",
            'gh pr comment 5 --body "' + said.replace("`", "\\`") + '"')
    allowed(g, "(the advice) the same message in single quotes passes", "gh pr comment 5 --body '" + said + "'")

    # ---- 3. what hides nothing passes as it did ---------------------------------------------------
    allowed(g, "(control) its command in a real comment passes", "echo a # c; " + g.hidden + "\necho done\n")
    allowed(g, "(control) a command it has nothing against passes", g.quiet + "\n")
    allowed(g, "(control) a command it has nothing against after an ordinary heredoc and a comment passes",
            "cat <<E\nplain words\nE\n" + g.quiet + " # a note\n")

    # ---- 4. what the reading it always made refuses, it still refuses -----------------------------
    # Every shell reads this # inside its word, so the << after it opens a heredoc and the command
    # is its text: the asked reading finds no command. The reading the gate always made takes the #
    # for a comment and finds one. Refusing by either keeps the gate from refusing less than it did.
    refused(g, "(control) its command on the line after a # that the shells read as text opening a heredoc is still refused",
            "echo a\\ # <<E\n" + g.hidden + "\nE\n", g.own, (ISSUE,))

    # ---- 5. beside a library folder that lacks a part ---------------------------------------------
    HID = "echo a\\ # c; " + g.hidden + "\necho done\n"
    for hooks, what, names in ((NOHELP, "with no lib/unsure-reading.py", "unsure-reading.py"),
                               (NORULE, "with no lib/db-write-calls.py", "db-write-calls.py"),
                               (OLD, "beside a reader that cannot be asked", "cannot say which lines it is unsure of")):
        refused(g, "%s, its command in plain sight is refused in the words it always was" % what,
                "echo a\n" + g.hidden + "\n", g.own, (ISSUE,), hooks)
        refused(g, "%s, its command on the line of a # after an escaped space is refused, never passed" % what,
                HID, g.degraded + (names,), (), hooks)

# ---- 6. the door: a gate that keeps its first reading is not made to judge twice ---------------------


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    return lib


sys.dont_write_bytecode = True
door = load("door", os.path.join(DIR, "lib", "unsure-reading.py"))
sw = load("sw", os.path.join(DIR, "lib", "shell-words.py"))
other = load("sw_other", os.path.join(DIR, "lib", "shell-words.py"))
facts = []


def fact(label, ok, got=""):
    facts.append(("ok" if ok else "got %s" % (str(got)[:400],), label))


def twice(read, *readers):
    """(what read() gave first, what the door then answered, how many times read() ran)."""
    ran = []

    def counted():
        ran.append(1)
        return read()

    with door.keeping(*readers) as kept:
        first = counted()
    got, fault = door.again(kept, first, counted)
    return first, got, fault, len(ran)


def texts(reader, text):
    return lambda: [t.strip() for _d, t in reader.commands(text)]


try:
    reads_as = sw.commands
    first, got, fault, ran = twice(texts(sw, "echo a\necho b\n"), sw)
    fact("a command the reader reads the same for a caller that asks is not judged a second time",
         fault is None and got == first == ["echo a", "echo b"] and ran == 1, (first, got, fault, ran))
    first, got, fault, ran = twice(texts(sw, "echo a\\ # c; printf done\n"), sw)
    fact("a command with a # every shell reads inside a word is judged again, by the reading that reads on",
         fault is None and ran == 2 and "printf done" in (got or ()) and "printf done" not in first, (first, got, fault, ran))
    first, got, fault, ran = twice(texts(sw, "x=(a b)# c; printf done\n"), sw)
    fact("a line the reader names comes back as that fault, with the gate's own judging not run again",
         got is None and getattr(fault, "kind", None) == "comment" and SAYS["comment"] in str(fault) and ran == 1,
         (first, got, fault, ran))
    first, got, fault, ran = twice(lambda: texts(sw, "echo a\n")() + texts(other, "x=(a b)# c; printf done\n")(), sw, other)
    fact("with two readers kept, a line the second one names comes back as that fault",
         got is None and getattr(fault, "kind", None) == "comment" and ran == 1, (first, got, fault, ran))
    first, got, fault, ran = twice(lambda: texts(sw, "echo a\n")() + texts(other, "echo a\\ # c; printf done\n")(), sw, other)
    fact("with two readers kept, a reading the second one gives differently has the command judged again",
         fault is None and ran == 2 and "printf done" in (got or ()), (first, got, fault, ran))

    def gives_up():
        try:
            return texts(sw, 'echo "a\n')()
        except sw.Unreadable:
            return None

    first, got, fault, ran = twice(gives_up, sw)
    fact("a reading that gives up the same way for a caller that asks is not judged a second time",
         first is None and got is None and fault is None and ran == 1, (first, got, fault, ran))
    fact("the readers read as they did after the door kept and asked", sw.commands is reads_as, sw.commands)

    # A reading that cannot be kept (an argument that cannot be copied) proves nothing either way,
    # so the command is judged again.
    class NoCopy(str):
        def __deepcopy__(self, memo):
            raise TypeError("no copy")

    stand_in = types.ModuleType("stand_in_reader")

    def commands(s, cwd="", unsure=None):
        return [("", s)]

    stand_in.commands = commands
    first, got, fault, ran = twice(lambda: stand_in.commands("echo one\n", NoCopy("")), stand_in)
    fact("a reading that could not be kept has the command judged again",
         fault is None and got == first == [("", "echo one\n")] and ran == 2, (first, got, fault, ran))
    fact("the stand in reader reads as it did after the door kept and asked", stand_in.commands is commands, stand_in.commands)
except Exception as e:  # noqa: BLE001  a door without keeping() and again() fails every fact, by name
    for label in ("a command the reader reads the same for a caller that asks is not judged a second time",
                  "a command with a # every shell reads inside a word is judged again, by the reading that reads on",
                  "a line the reader names comes back as that fault, with the gate's own judging not run again",
                  "with two readers kept, a line the second one names comes back as that fault",
                  "with two readers kept, a reading the second one gives differently has the command judged again",
                  "a reading that gives up the same way for a caller that asks is not judged a second time",
                  "the readers read as they did after the door kept and asked",
                  "a reading that could not be kept has the command judged again",
                  "the stand in reader reads as it did after the door kept and asked")[len(facts):]:
        fact(label, False, repr(e))

for verdict, label in rows + facts:
    print("%s\t%s" % (verdict, label))
print("ran\t%d" % (len(rows) + len(facts)))

# Through the gates, with the reader beside this suite, which names such an operator.
if callable(getattr(sw, "split_operator", None)):
    extra = len(rows)
    for g in GATES:
        # The reading these gates always made finds a command inside such a $( ), so each refuses
        # its own command there as it always did. What it cannot vouch for is the rest.
        refused(g, "(as before) its command in a $( ) that a backslash and a line break split is refused in the words it always was",
                "echo $\\\n(" + g.hidden + ")\necho done\n", g.own, (ISSUE,))
        refused(g, "(the cost) a command it has nothing against in a $( ) that a backslash and a line break split is refused as a command it could not check",
                "echo $\\\n(" + g.quiet + ")\necho done\n", unchecked(g, "split operator"), (SAYS["comment"],))
    for verdict, label in rows[extra:]:
        print("%s\t%s" % (verdict, label))
    print("split\t%d" % (len(rows) - extra))
else:
    print("split\tunmeasured")
PY
rows="$(python3 -B "$WORK/cases.py" "$DIR" "$WORK" 2>&1)"
ran=""
split=""
while IFS=$'\t' read -r verdict label; do
  if [ "$verdict" = "ran" ]; then ran="$label"; continue; fi
  if [ "$verdict" = "split" ]; then split="$label"; continue; fi
  if [ -n "$label" ]; then check "#3472 $label" "$verdict"; elif [ -n "$verdict" ]; then check "#3472 the cases program said something that is not a case" "${verdict:0:300}"; fi
done <<< "$rows"
# A program that stopped early checks nothing and would read as a pass (L288).
WANT_RAN=329
[ "$ran" = "$WANT_RAN" ] && check "#3472 all $WANT_RAN cases ran" ok || check "#3472 all $WANT_RAN cases ran" "ran: ${ran:-none}; ${rows: -300}"
# The reader names an operator that a backslash and a line break split since claude-config#3504.
# Beside a reader from before it no gate can be handed one, and that is said, never counted as a
# pass (L411).
case "$split" in
  8) check "#3472 the eight split operator cases ran through the gates" ok ;;
  unmeasured) echo "SUITE-PART-UNMEASURED whether each gate refuses a command behind an operator that a backslash and a line break split, because lib/shell-words.py beside this suite has no split_operator() (it arrives with claude-config#3504)" ;;
  *) check "#3472 the eight split operator cases ran through the gates" "ran: ${split:-none}" ;;
esac

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
