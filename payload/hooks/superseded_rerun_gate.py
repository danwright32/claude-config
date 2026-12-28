#!/usr/bin/env python3
import importlib.util
import json
import os
import re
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
    "-t", "--template", "--hostname", "--cache", "-p", "--preview",
}
API_METHOD = {"-X", "--method"}
API_BODY = {"-f", "--raw-field", "-F", "--field", "--input"}
RUN_PATH = re.compile(r"(?:^|/)actions/runs/([^/?#]+)/(?:rerun|rerun-failed-jobs)/?(?:[?#].*)?\Z")
JOB_PATH = re.compile(r"(?:^|/)actions/jobs/([^/?#]+)/rerun/?(?:[?#].*)?\Z")
REPO_PATH = re.compile(r"(?:^|/)repos/([^/]+)/([^/]+)/actions/")
ADDRESS = re.compile(r"https?://([^/]+)/", re.I)
FILLED = re.compile(r"(?:\{[a-z]+\}|:[a-z]+)\Z")
SETTINGS = ("GH_REPO", "GH_HOST")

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
    def __init__(self, folder, env):
        self.folder = folder
        self.env = env
        self.repo = None
        self.runs = []
        self.jobs = []

    def said(self):
        parts = ["run %s" % r for r in self.runs] + ["job %s" % j for j in self.jobs]
        return " and ".join(parts)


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


def run_rerun(words, rerun):
    k, n = 0, len(words)
    while k < n:
        word = words[k]
        k += 1
        if word in HELP:
            return None
        name, glued, value = word.partition("=")
        kind = RERUN_VALUED.get(name) if word.startswith("-") else None
        if kind:
            if not glued:
                if k >= n:
                    raise Unsettled("ends at %s with no value after it. Write the value" % word)
                value = words[k]
                k += 1
            if kind == "repo":
                rerun.repo = _repo(value)
            else:
                rerun.jobs.append(_number(value, "the job's id"))
        elif word in RERUN_ALONE:
            continue
        elif word.startswith("-") and len(word) > 1:
            raise Unsettled("is written with %s, which this gate does not know of gh run rerun, so which run it "
                            "reruns cannot be told. Write it as gh run rerun <run id>, with --failed, --job <job "
                            "id> or --repo <owner>/<repo> where they are meant" % shown(word))
        else:
            rerun.runs.append(_number(word, "the run's id"))
    if not rerun.runs and not rerun.jobs:
        raise Unsettled("names no run and no job, so gh would ask which run at its own prompt, and which run it "
                        "reruns cannot be told before it runs. Write the run's id: gh run rerun <run id>")
    return rerun


def api_rerun(words, rerun):
    method, body, endpoint, host = None, False, None, None
    k, n = 0, len(words)
    while k < n:
        word = words[k]
        k += 1
        if word.startswith("-") and len(word) > 1:
            name, glued, value = word.partition("=")
            if name in API_VALUED or (len(word) > 2 and not word.startswith("--") and word[:2] in API_VALUED):
                if name not in API_VALUED:
                    name, value, glued = word[:2], word[2:], "="
                if not glued:
                    value = words[k] if k < n else ""
                    k += 1
                if name in API_METHOD:
                    method = value
                elif name in API_BODY:
                    body = True
                elif name == "--hostname":
                    host = value
            continue
        if endpoint is None:
            endpoint = word
    if endpoint is None:
        return None
    run, job = RUN_PATH.search(endpoint), JOB_PATH.search(endpoint)
    if not run and not job:
        return None
    if method is None:
        method = "POST" if body else "GET"
    if made_as_it_runs(method):
        unknown(method, "the method")
    if method.upper() != "POST":
        return None
    if run:
        rerun.runs.append(_number(run.group(1), "the run's id"))
    else:
        rerun.jobs.append(_number(job.group(1), "the job's id"))
    place = REPO_PATH.search(endpoint)
    at = ADDRESS.match(endpoint)
    if at:
        host = at.group(1)
        host = "github.com" if host.lower() == "api.github.com" else host
    if host is not None and made_as_it_runs(host):
        unknown(host, "the host")
    if place:
        owner, name = place.group(1), place.group(2)
        if FILLED.match(owner) and FILLED.match(name):
            if host:
                rerun.env["GH_HOST"] = host
        elif made_as_it_runs(owner) or made_as_it_runs(name):
            unknown(owner + "/" + name, "the repository")
        else:
            rerun.repo = (host + "/" if host else "") + owner + "/" + name
    else:
        raise Unsettled("posts to %s, which names a rerun and no repository this gate can read. Write the "
                        "address as repos/<owner>/<repo>/actions/runs/<run id>/rerun" % shown(endpoint))
    return rerun


def _settings(pairs, into):
    for pair in pairs:
        name, eq, value = pair.partition("=")
        if eq and name in SETTINGS:
            if len(value) > 1 and value[0] == value[-1] and value[0] in "'\"":
                value = value[1:-1]
            into[name] = value


def reruns(command, cwd):
    exported, found = {}, []
    for folder, text, _wrapper, _why, _depth in sw.every_command(command, cwd):
        rest, settings = sw.command_rest(text)
        words = sw.tool_words(rest)
        if not words:
            continue
        if words[0] == "export" or (words[0] in ("typeset", "declare") and "-x" in words):
            _settings(words[1:], exported)
            continue
        got = sw.gh_command(words)
        if not got:
            continue
        sub, act, front, after = got
        env = dict(exported)
        _settings(settings.split("\n"), env)
        rerun = Rerun(folder, env)
        if sub == "run" and act == "rerun":
            rerun = run_rerun(front + after, rerun)
        elif sub == "api":
            rerun = api_rerun(after, rerun)
        else:
            continue
        if rerun is None:
            continue
        for name, value in rerun.env.items():
            if made_as_it_runs(value):
                unknown(value, name)
        found.append(rerun)
    return found


class GitHub:
    def __init__(self, seconds):
        self.until = time.monotonic() + seconds
        self.limit = "%d second%s" % (seconds, "" if seconds == 1 else "s")
        self.answers = {}

    def ask(self, rerun, args):
        key = (tuple(args), rerun.folder, tuple(sorted(rerun.env.items())))
        if key not in self.answers:
            self.answers[key] = self._ask(rerun, args)
        return self.answers[key]

    def _ask(self, rerun, args):
        left = self.until - time.monotonic()
        if left <= 0:
            raise Unread("GitHub did not answer within %s, the time this gate gives it" % self.limit)
        env = dict(os.environ)
        env.update(rerun.env)
        env["GH_PROMPT_DISABLED"] = "1"
        env["NO_COLOR"] = "1"
        folder = rerun.folder if rerun.folder and os.path.isdir(rerun.folder) else None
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
                         % (self.limit, shown(" ".join(args[:4])))) from None
        if child.returncode != 0:
            said = (err or out).decode("utf-8", "replace")
            raise Unread("%s failed, exit %d, saying: %s" % (shown(" ".join(args[:4])), child.returncode, shown(said)))
        return out.decode("utf-8", "replace")


def _repo_words(rerun):
    return ["-R", rerun.repo] if rerun.repo else []


def _job_run(github, rerun, job):
    if rerun.repo:
        parts = rerun.repo.split("/")
        host = ["--hostname", parts[0]] if len(parts) == 3 else []
        path = "repos/%s/%s/actions/jobs/%s" % (parts[-2], parts[-1], job)
    else:
        host, path = [], "repos/{owner}/{repo}/actions/jobs/%s" % job
    said = github.ask(rerun, ["gh", "api", path] + host + ["--jq", ".run_id"]).strip()
    if not said.isdigit():
        raise Unread("GitHub named no run for job %s (it said: %s)" % (job, shown(said)))
    return said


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
    fresh = "gh workflow run %s --ref %s%s" % (workflow, branch, " -R " + rerun.repo if rerun.repo else "")
    where = " (%s)" % winner["url"] if isinstance(winner.get("url"), str) and winner["url"] else ""
    if winner.get("status") == "completed":
        state = "has succeeded"
        harm = "it would put that older code back over what number %d put live" % winner["number"]
        fix = "Start a fresh deploy on %s instead" % branch
    else:
        state = "is in progress (GitHub says %s)" % shown(winner.get("status"))
        harm = "landing after it, it would undo it just the same"
        fix = "Let number %d finish, or start a fresh deploy on %s instead" % (winner["number"], branch)
    return ("this reruns run %s of the deploy workflow \"%s\" on %s, which is that workflow's run number %d, and a "
            "newer run of it on %s, number %d%s, %s. A rerun deploys the old run's own commit%s, not the "
            "branch's newest, so %s. %s: %s, or the way that repository starts its deploys. A workflow counts "
            "as a deploy when its name holds \"deploy\" %s"
            % (run, shown(name), branch, number, branch, winner["number"], where, state, commit, harm, fix,
               fresh, ISSUE))


def _seconds():
    given = os.environ.get("SUPERSEDED_RERUN_SECONDS", "")
    if given.isdigit() and 0 < int(given) < SECONDS:
        return int(given)
    return SECONDS


def _judge(github, found):
    for rerun in found:
        try:
            runs = list(rerun.runs) + [_job_run(github, rerun, job) for job in rerun.jobs]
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
