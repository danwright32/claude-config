#!/usr/bin/env python3
import importlib.util
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time

sys.dont_write_bytecode = True
HOOKS = os.path.dirname(os.path.abspath(__file__))
READER = os.path.join(HOOKS, "lib", "shell-words.py")
DOOR = os.path.join(HOOKS, "lib", "unsure-reading.py")
REINSTALL = " (reinstall the hooks with claude-sync pull)"
ISSUE = "(claude-config#5210)"
SECONDS = 20
PAGE = 100
SHOWN = 80
DEPLOY = "deploy"

RERUN_VALUED = {"-R": "repo", "--repo": "repo", "-j": "job", "--job": "job"}
RERUN_ALONE = {"--failed", "-d", "--debug"}
HELP = {"--help", "-h"}
API_VALUED = {
    "-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field", "--input", "-q", "--jq",
    "-t", "--template", "--hostname", "--cache", "-p", "--preview", "-R", "--repo",
}
API_METHOD = {"-X", "--method"}
API_BODY = {"-f", "--raw-field", "-F", "--field", "--input"}
RUN_PATH = re.compile(r"(?:^|/)actions/runs/([^/?#]+)/(?:rerun|rerun-failed-jobs)/?(?:[?#].*)?\Z")
JOB_PATH = re.compile(r"(?:^|/)actions/jobs/([^/?#]+)/rerun/?(?:[?#].*)?\Z")
CHECK_PATH = re.compile(r"(?:^|/)check-runs/([^/?#]+)/rerequest/?(?:[?#].*)?\Z")
ACTIONS = "github-actions"
SUITE_PATH = re.compile(r"(?:^|/)check-suites/([^/?#]+)/rerequest/?(?:[?#].*)?\Z")
REPO_PATH = re.compile(r"(?:^|/)repos/([^/]+)/([^/]+)/(?:actions|check-runs|check-suites)/")
ADDRESS = re.compile(r"https?://([^/]+)/", re.I)
FILLED = re.compile(r"(?:\{[a-z]+\}|:[a-z]+)\Z")
PLACES = ("GH_HOST", "GH_REPO")
TOKENS = ("GH_TOKEN", "GITHUB_TOKEN")
WATCHED = PLACES + TOKENS
ACCOUNT_OPENS = "$(gh auth token -u "
HIDDEN = "<token>"

sw = None
_door = []


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _reader():
    global sw
    if sw is None:
        try:
            sw = _load("shell_words", READER)
        except Exception:  # noqa: BLE001
            return READER + ", the reader of the command, could not be loaded" + REINSTALL
    return None


def _unsure_door():
    if not _door:
        try:
            _door.append(_load("unsure_reading", DOOR))
        except Exception:  # noqa: BLE001
            return None, (DOOR + ", through which the reader is asked which lines it is unsure of, could not "
                          "be loaded" + REINSTALL)
    return _door[0], None


def shown(word):
    flat = " ".join(str(word).split())
    return flat if len(flat) <= SHOWN else flat[:SHOWN] + "..."


def made_as_it_runs(word):
    return any(mark in word for mark in "$`*?[{<")


class Unsettled(Exception):
    pass


class Unread(Exception):
    pass


def unknown(word, what):
    raise Unsettled("gives %s as %s, whose value cannot be read before the command runs. Write %s out in full "
                    "in the command" % (what, shown(word), what))


class Rerun:
    def __init__(self, folder, moved):
        self.folder = folder
        self.moved = moved
        self.env = {}
        self.repo = None
        self.account = None
        self.token = None
        self.token_name = None
        self.runs = []
        self.jobs = []
        self.checks = []
        self.suites = []

    def said(self):
        parts = (["run %s" % r for r in self.runs] + ["job %s" % j for j in self.jobs]
                 + ["check run %s" % c for c in self.checks] + ["check suite %s" % s for s in self.suites])
        return " and ".join(parts)

    def key(self):
        return (self.folder, tuple(sorted(self.env.items())), self.account, self.token)


def _number(word, what):
    if made_as_it_runs(word):
        unknown(word, what)
    if not word.isdigit():
        raise Unsettled("names no run by its number (%s is written where %s belongs). Write the run's id as "
                        "GitHub shows it, a number" % (shown(word), what))
    return word


def _repo(word):
    if made_as_it_runs(word):
        unknown(word, "the repository")
    return word


def _flags(words, valued, alone=None):
    k, n, plain = 0, len(words), False
    while k < n:
        word = words[k]
        k += 1
        if plain or not word.startswith("-") or word == "-":
            yield None, word
            continue
        if word == "--":
            plain = True
            continue
        if word.startswith("--"):
            name, glued, value = word.partition("=")
            names = [(name, value if glued else None, bool(glued))]
        else:
            names, letters = [], word[1:]
            for at, letter in enumerate(letters):
                rest = letters[at + 1:]
                if "-" + letter in valued:
                    names.append(("-" + letter, rest[1:] if rest.startswith("=") else rest, bool(rest)))
                    break
                names.append(("-" + letter, None, False))
        for name, value, glued in names:
            if name in valued:
                if not glued:
                    if k >= n:
                        raise Unsettled("ends at %s with no value after it. Write the value" % name)
                    value = words[k]
                    k += 1
                yield name, value
            elif alone is None or name in alone or name in HELP:
                yield name, ""
            else:
                yield name, None


def run_rerun(words, rerun):
    for flag, value in _flags(words, RERUN_VALUED, RERUN_ALONE):
        if flag is None:
            rerun.runs.append(_number(value, "the run's id"))
        elif flag in HELP:
            return None
        elif value is None:
            raise Unsettled("is written with %s, which this gate does not know of gh run rerun, so which run it "
                            "reruns cannot be told. Write it as gh run rerun <run id>, with --failed, --job <job "
                            "id> or --repo <owner>/<repo> where they are meant" % shown(flag))
        elif RERUN_VALUED.get(flag) == "repo":
            rerun.repo = _repo(value)
        elif RERUN_VALUED.get(flag) == "job":
            rerun.jobs.append(_number(value, "the job's id"))
    if not rerun.runs and not rerun.jobs:
        raise Unsettled("names no run and no job, so gh would ask which run at its own prompt, and which run it "
                        "reruns cannot be told before it runs. Write the run's id: gh run rerun <run id>")
    return rerun


def _cut(words):
    for at, word in enumerate(words):
        later = words[at + 1:]
        if word.count("$(") > word.count(")") and any(w.count(")") > w.count("$(") for w in later):
            return word
        if word.count("`") % 2 and any(w.count("`") % 2 for w in later):
            return word
    return None


GH_FILLS = re.compile(r"\{(?:owner|repo|branch)\}")
SUBSTITUTED = re.compile(r"\$\([^)]*\)|`[^`]*`")
RERUN_AREAS = ("actions", "check-runs", "check-suites")


def _may_rerun(endpoint):
    bare = SUBSTITUTED.sub("$", GH_FILLS.sub("x", endpoint.split("?")[0]))
    if not made_as_it_runs(bare):
        return False
    parts = [part for part in bare.split("/") if part]
    if not parts:
        return True
    last = parts[-1]
    if not made_as_it_runs(last):
        return last.startswith("rerun") or last == "rerequest"
    if made_as_it_runs(parts[0]):
        return True
    if "repos" in parts:
        area = parts[parts.index("repos") + 3:][:1]
        if area and not made_as_it_runs(area[0]) and area[0] not in RERUN_AREAS:
            return False
    return True


def api_rerun(words, rerun):
    method, body, endpoint, host = None, False, None, None
    joined = " ".join(words)
    for flag, value in _flags(words, API_VALUED):
        if flag is None:
            endpoint = value if endpoint is None else endpoint
        elif flag in API_METHOD:
            method = value
        elif flag in API_BODY:
            body = True
        elif flag == "--hostname":
            host = value
    if endpoint is None:
        return None
    if endpoint == "graphql" and "rerequestcheck" in joined.lower():
        raise Unsettled("asks GitHub through GraphQL to run checks again (a rerequest mutation), which this gate "
                        "cannot judge as the rerun it is. Rerun the run by its id instead, gh run rerun <run "
                        "id>, which it can judge")
    if method is None:
        method = "POST" if body else "GET"
    posts = method.upper() == "POST" or not method.isalpha()
    cut = _cut(words)
    if cut and posts and ("rerun" in joined or "rerequest" in joined):
        unknown(cut, "one of its words")
    run, job, suite = RUN_PATH.search(endpoint), JOB_PATH.search(endpoint), SUITE_PATH.search(endpoint)
    check = CHECK_PATH.search(endpoint)
    if not run and not job and not suite and not check:
        if posts and rerun.named and _may_rerun(endpoint):
            unknown(endpoint, "the address")
        return None
    if made_as_it_runs(method):
        unknown(method, "the method")
    if method.upper() != "POST":
        return None
    if run:
        rerun.runs.append(_number(run.group(1), "the run's id"))
    elif job:
        rerun.jobs.append(_number(job.group(1), "the job's id"))
    elif check:
        rerun.checks.append(_number(check.group(1), "the check run's id"))
    else:
        rerun.suites.append(_number(suite.group(1), "the check suite's id"))
    place = REPO_PATH.search(endpoint)
    at = ADDRESS.match(endpoint)
    if at:
        host = at.group(1)
        host = "github.com" if host.lower() == "api.github.com" else host
    if host is not None and made_as_it_runs(host):
        unknown(host, "the host")
    if not place:
        raise Unsettled("posts to %s, which names a rerun and no repository this gate can read. Write the "
                        "address as repos/<owner>/<repo>/actions/runs/<run id>/rerun" % shown(endpoint))
    owner, name = place.group(1), place.group(2)
    if FILLED.match(owner) and FILLED.match(name):
        if host:
            rerun.env["GH_HOST"] = host
    elif made_as_it_runs(owner) or made_as_it_runs(name):
        unknown(owner + "/" + name, "the repository")
    else:
        rerun.repo = (host + "/" if host else "") + owner + "/" + name
    return rerun


def _watched(pair):
    name, eq, value = pair.partition("=")
    added = name.endswith("+")
    name = name[:-1] if added else name
    return (name, bool(eq), added, value) if name in WATCHED else None


def _given(rerun, given):
    for name in PLACES:
        if name in given:
            if made_as_it_runs(given[name]):
                unknown(given[name], name)
            rerun.env.setdefault(name, given[name])
    name = next((t for t in TOKENS if given.get(t)), None)
    if name is None or (name == "GITHUB_TOKEN" and os.environ.get("GH_TOKEN")):
        return
    value = given[name]
    written = "GH_TOKEN=" + value + " "
    form = sw.DATA_TOKEN_PREFIX.match(written)
    if form and form.end() == len(written) and value.startswith(ACCOUNT_OPENS):
        rerun.account = value[len(ACCOUNT_OPENS):-1]
    elif "$" in value or "`" in value:
        raise Unsettled("sets %s in a form whose value cannot be read before the command runs, so which GitHub "
                        "account the rerun runs as cannot be told. The one form read is %s=$(gh auth token -u "
                        "<account>) written on the rerun command itself: write that there, "
                        "or leave it out to run as the session's own account" % (name, name))
    else:
        rerun.token, rerun.token_name = value, name


def reruns(command, cwd):
    exported, loose, found = {}, set(), []
    for folder, text, _wrapper, _why, _depth in sw.every_command(command, cwd):
        rest, settings = sw.command_rest(text)
        words = sw.tool_words(rest)
        pairs = [got for got in map(_watched, settings.split("\n")) if got]
        if not words:
            loose.update(name for name, _eq, _added, _value in pairs)
            continue
        if words[0] == "export" or (words[0] in ("typeset", "declare") and "-x" in words):
            for name, eq, added, value in filter(None, map(_watched, words[1:])):
                if eq and not added:
                    exported[name] = value
                    loose.discard(name)
                else:
                    loose.add(name)
            continue
        got = sw.gh_command(words)
        if not got:
            continue
        sub, act, front, after = got
        rerun = Rerun(folder, bool(folder) and bool(cwd) and folder != cwd)
        rerun.named = "rerun" in command or "rerequest" in command
        if sub == "run" and act == "rerun":
            rerun = run_rerun(front + after, rerun)
        elif sub == "api":
            rerun = api_rerun(front + after, rerun)
        else:
            continue
        if rerun is None:
            continue
        given = dict(exported)
        for name, _eq, added, value in pairs:
            if added:
                raise Unsettled("adds to %s with +=, so its value cannot be read before the command runs. Write "
                                "the whole value on the rerun" % name)
            given[name] = value
        left = sorted(loose - {name for name, _eq, _added, _value in pairs})
        if left:
            raise Unsettled("comes after %s is set on a line of its own, or exported with no value, so whether "
                            "gh is given it, and with what value, cannot be told from the command. Write it on "
                            "the rerun itself, as %s=<value> gh run rerun <run id>" % (left[0], left[0]))
        _given(rerun, given)
        if (rerun.moved and not rerun.repo and "GH_REPO" not in rerun.env
                and (made_as_it_runs(folder) or not os.path.isdir(folder))):
            raise Unsettled("comes after a cd to %s, a folder that cannot be read before the command runs or is "
                            "not there, so which repository gh would find cannot be told. Write the folder out "
                            "in full, or name the repository on the rerun with --repo <owner>/<repo>"
                            % shown(folder))
        found.append(rerun)
    return found


class GitHub:
    def __init__(self, seconds):
        self.until = time.monotonic() + seconds
        self.limit = "%d second%s" % (seconds, "" if seconds == 1 else "s")
        self.answers = {}
        self.tokens = {}

    def ask(self, rerun, args):
        key = (tuple(args), rerun.key())
        if key not in self.answers:
            self.answers[key] = self._ask(rerun, args)
        return self.answers[key]

    def _token(self, account):
        if account not in self.tokens:
            code, out, _err = self._run(["gh", "auth", "token", "-u", account], dict(os.environ), None)
            token = out.strip()
            if code != 0 or not token:
                raise Unread("no token for the GitHub account %s could be read on this Mac (gh auth token -u %s "
                             "failed), so GitHub cannot be asked as the account the rerun runs as"
                             % (account, account))
            self.tokens[account] = token
        return self.tokens[account]

    def _ask(self, rerun, args):
        env = dict(os.environ)
        env.update(rerun.env)
        secret = self._token(rerun.account) if rerun.account else rerun.token
        if secret:
            env["GH_TOKEN"] = secret
        folder = rerun.folder if rerun.folder and os.path.isdir(rerun.folder) else None
        code, out, err = self._run(args, env, folder)
        if secret:
            out, err = out.replace(secret, HIDDEN), err.replace(secret, HIDDEN)
        if code != 0:
            raise Unread("%s failed, exit %d, saying: %s" % (shown(" ".join(args[:4])), code, shown(err or out)))
        return out

    def _run(self, args, env, folder):
        left = self.until - time.monotonic()
        asked = shown(" ".join(args[:4]))
        if left <= 0:
            raise Unread("GitHub did not answer within %s, the time this gate gives it" % self.limit)
        env["GH_PROMPT_DISABLED"] = "1"
        env["NO_COLOR"] = "1"
        try:
            child = subprocess.Popen(args, cwd=folder, env=env, stdin=subprocess.DEVNULL,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        except OSError as fault:
            raise Unread("gh could not be started (%s)" % fault) from None
        try:
            out, err = child.communicate(timeout=left)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except OSError:
                pass
            child.communicate()
            raise Unread("GitHub did not answer within %s, the time this gate gives it (it was asked %s)"
                         % (self.limit, asked)) from None
        return child.returncode, out.decode("utf-8", "replace"), err.decode("utf-8", "replace")


def _repo_words(rerun):
    return ["-R", rerun.repo] if rerun.repo else []


def _api_place(rerun, rest):
    if rerun.repo:
        parts = rerun.repo.split("/")
        host = ["--hostname", parts[0]] if len(parts) == 3 else []
        return ["gh", "api", "repos/%s/%s/%s" % (parts[-2], parts[-1], rest)] + host
    return ["gh", "api", "repos/{owner}/{repo}/" + rest]


def _job_run(github, rerun, job):
    said = github.ask(rerun, _api_place(rerun, "actions/jobs/%s" % job) + ["--jq", ".run_id"]).strip()
    if not said.isdigit():
        raise Unread("GitHub named no run for job %s (it said: %s)" % (job, shown(said)))
    return said


def _suite_runs(github, rerun, suite):
    said = github.ask(rerun, _api_place(rerun, "actions/runs?check_suite_id=%s" % suite)
                      + ["--jq", ".workflow_runs[].id"]).split()
    if not all(word.isdigit() for word in said):
        raise Unread("GitHub named no run for check suite %s (it said: %s)" % (suite, shown(" ".join(said))))
    return said


def _app(github, rerun, rest):
    return github.ask(rerun, _api_place(rerun, rest) + ["--jq", ".app.slug"]).strip()


def _json(said, what):
    try:
        return json.loads(said)
    except ValueError:
        raise Unread("%s was not JSON (it began: %s)" % (what, shown(said))) from None


def _whole(value):
    return isinstance(value, int) and not isinstance(value, bool)


def _newer(rows, number, what):
    if not isinstance(rows, list):
        raise Unread("%s was not a list" % what)
    newer = []
    for row in rows:
        if not isinstance(row, dict) or not _whole(row.get("number")):
            raise Unread("%s held a run with no number" % what)
        if row["number"] > number:
            newer.append(row)
    return sorted(newer, key=lambda row: -row["number"])


def fresh_deploy(rerun, workflow, branch):
    parts = [name + "=" + shlex.quote(rerun.env[name]) for name in PLACES if name in rerun.env]
    if rerun.account:
        parts.append("GH_TOKEN=%s%s)" % (ACCOUNT_OPENS, rerun.account))
    parts.append("gh workflow run %d --ref %s" % (workflow, shlex.quote(branch)))
    if rerun.repo:
        parts.append("-R " + shlex.quote(rerun.repo))
    command = " ".join(parts)
    there = rerun.moved and os.path.isdir(rerun.folder)
    return "cd %s && %s" % (shlex.quote(rerun.folder), command) if there else command


def superseded(github, rerun, run):
    view = _json(github.ask(rerun, ["gh", "run", "view", run] + _repo_words(rerun) + [
        "--json", "number,workflowName,workflowDatabaseId,headBranch,headSha,status,conclusion,url"]),
        "GitHub's answer about run %s" % run)
    if not isinstance(view, dict) or not isinstance(view.get("workflowName"), str):
        raise Unread("GitHub's answer about run %s named no workflow" % run)
    name = view["workflowName"]
    if DEPLOY not in name.lower():
        return None
    number, workflow, branch = view.get("number"), view.get("workflowDatabaseId"), view.get("headBranch")
    if not _whole(number) or not _whole(workflow) or not isinstance(branch, str) or not branch:
        raise Unread("GitHub's answer about run %s gave no run number, workflow id or branch to compare by" % run)
    listing = ["gh", "run", "list"] + _repo_words(rerun) + ["--workflow", str(workflow), "--branch", branch]
    fields = ["--json", "databaseId,number,status,conclusion,headSha,url"]
    what = "GitHub's list of the runs of %s on %s" % (name, branch)
    rows = _json(github.ask(rerun, listing + ["--limit", str(PAGE)] + fields), what)
    newer = _newer(rows, number, what)
    winner = next((row for row in newer if row.get("status") != "completed" or row.get("conclusion") == "success"), None)
    if winner is None and len(rows) >= PAGE and len(newer) == len(rows):
        rows = _json(github.ask(rerun, listing + ["--status", "success", "--limit", "1"] + fields), what)
        winner = next(iter(_newer(rows, number, what)), None)
    if winner is None:
        return None
    sha = view.get("headSha") if isinstance(view.get("headSha"), str) else ""
    commit = " (%s)" % sha[:8] if sha else ""
    where = " (%s)" % winner["url"] if isinstance(winner.get("url"), str) and winner["url"] else ""
    if winner.get("status") == "completed":
        state = "has succeeded"
        harm = "it would put that older code back over what number %d put live" % winner["number"]
        fix = "Start a fresh deploy on %s instead" % branch
    else:
        state = "is in progress (GitHub says %s)" % shown(winner.get("status"))
        harm = "landing after it, it would undo it just the same"
        fix = "Let number %d finish, or start a fresh deploy on %s instead" % (winner["number"], branch)
    same = " Run it with the same %s the rerun was written with." % rerun.token_name if rerun.token else ""
    return ("this reruns run %s of the deploy workflow \"%s\" on %s, which is that workflow's run number %d, and a "
            "newer run of it on %s, number %d%s, %s. A rerun deploys the old run's own commit%s, not the "
            "branch's newest, so %s. %s: %s, or the way that repository starts its deploys.%s A workflow counts "
            "as a deploy when its name holds \"deploy\" %s"
            % (run, shown(name), branch, number, branch, winner["number"], where, state, commit, harm, fix,
               fresh_deploy(rerun, workflow, branch), same, ISSUE))


def _seconds():
    given = os.environ.get("SUPERSEDED_RERUN_SECONDS", "")
    if given.isdigit() and 0 < int(given) < SECONDS:
        return int(given)
    return SECONDS


def _judge(github, found):
    for rerun in found:
        try:
            runs = list(rerun.runs) + [_job_run(github, rerun, job) for job in rerun.jobs]
            for check in rerun.checks:
                if _app(github, rerun, "check-runs/%s" % check) == ACTIONS:
                    runs.append(_job_run(github, rerun, check))
            for suite in rerun.suites:
                if _app(github, rerun, "check-suites/%s" % suite) == ACTIONS:
                    runs += _suite_runs(github, rerun, suite)
            for run in runs:
                refusal = superseded(github, rerun, run)
                if refusal:
                    return refusal
        except Unread as fault:
            return ("this reruns a GitHub Actions run (%s), and GitHub could not be read to tell whether it is a "
                    "deploy run that a newer deploy has superseded: %s. So the rerun was not judged, and it is "
                    "refused, never let through unchecked: a rerun of a superseded deploy puts older code back "
                    "live. Send the same command again once gh answers, as the account and in the folder the "
                    "command itself runs in %s" % (rerun.said(), fault, ISSUE))
    return None


def verdict(command, cwd=""):
    if not isinstance(command, str) or not command.strip():
        return "pass", ""
    why = _reader()
    if why:
        return "unread", why
    cwd = cwd if isinstance(cwd, str) else ""
    github = GitHub(_seconds())

    def read():
        try:
            return reruns(command, cwd)
        except Unsettled as fault:
            return fault

    def settle(found):
        if isinstance(found, Unsettled):
            return "refuse", "this reruns a GitHub Actions run, and it %s %s" % (fault_text(found), ISSUE)
        refusal = _judge(github, found)
        return ("refuse", refusal) if refusal else None

    failed = False
    try:
        found = read()
    except Exception:  # noqa: BLE001
        found, failed = None, True
    settled = settle(found) if found else None
    if settled:
        return settled
    door, why = _unsure_door()
    got, fault = door.second(sw, read) if door else (None, why)
    settled = settle(got) if got else None
    if settled:
        return settled
    if failed:
        return "unread", READER + " could not read the command"
    if fault is not None:
        return "unread", door.told(fault) if door and door.named(fault) else str(fault)
    return "pass", ""


def fault_text(fault):
    text = str(fault)
    return text if text.endswith(".") else text + "."


def say(text, code):
    sys.stdout.buffer.write(text.encode("utf-8", "replace"))
    sys.exit(code)


def main():
    raw = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    try:
        data = json.loads(raw)
    except ValueError:
        say("it could not read the hook payload (it is not JSON)", 4)
    unread = "it could not read the hook payload as a call (JSON without the command as text where it belongs)"
    if not isinstance(data, dict):
        say(unread, 4)
    if data.get("tool_name") != "Bash":
        sys.exit(0)
    tool_input = data.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        say(unread, 4)
    command = (tool_input or {}).get("command")
    if command is not None and not isinstance(command, str):
        say(unread, 4)
    kind, said = verdict(command or "", data.get("cwd") or "")
    if kind == "pass":
        sys.exit(0)
    say(said, 4 if kind == "unread" else 3)


if __name__ == "__main__":
    main()
