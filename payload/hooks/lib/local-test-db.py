import json
import os
import re
import subprocess
import unicodedata

DOCKER_SECONDS = 2
MAX_STEPS = 400
LOOPBACK = {"127.0.0.1", "localhost", "::1"}
CONTAINER_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*\Z")
DATABASE_NAME = re.compile(r"[A-Za-z0-9_-]+\Z")
UNNAMED_VOLUME = re.compile(r"[0-9a-f]{64}\Z")
POSTGRES_IMAGES = {"postgres", "postgis", "pgvector", "timescaledb"}
ENVIRONMENT_AIMING_PSQL = {"PGHOST", "PGHOSTADDR", "PGSERVICE", "PGSERVICEFILE", "PGSYSCONFDIR", "PSQLRC"}

EXEC_FLAGS = {"-i", "-t", "-it", "-ti", "--interactive", "--tty"}
EXEC_VALUED = {"-u", "--user"}
DOCKER_KEEPING_CONTAINERS = {"exec", "ps", "inspect", "logs", "port", "version", "info", "images", "cp",
                             "start", "stop", "restart", "top", "stats"}
DOCKER_ONLY_READS = {"ps", "inspect", "logs", "port", "version", "info", "images", "top", "stats"}
CONTAINER_PROGRAM = re.compile(r"docker|podman|nerdctl|colima|limactl|\borb(?:ctl)?\b")
CHANGES_THE_SHELL = {"export", "alias", "unalias", "source", ".", "eval", "function", "declare", "typeset",
                     "local", "readonly", "unset", "shopt", "setopt", "unsetopt", "trap", "exec", "builtin",
                     "command", "hash", "enable", "autoload", "emulate", "zmodload", "pushd", "popd", "env",
                     "read", "mapfile", "readarray", "getopts", "let", "vared", "print", "time", "noglob",
                     "nocorrect", "repeat", "coproc", "-", "break", "continue", "return",
                     "integer", "float", "getln", "zparseopts", "zformat", "zstyle", "zstat", "strftime",
                     "sysread", "disable", "unfunction", "unhash", "chdir"}
SETS_A_VARIABLE = re.compile(r"\$\{[^}]*=|\$\(\(|\$\[")
PLAIN_PROGRAM = re.compile(r"[A-Za-z0-9_./-]+\Z|\[\Z")
SHELL_OPTION = re.compile(r"[-+][euxo]+\Z|pipefail\Z")
FUNCTION = re.compile(r"\s*[^\s=()]+\s*\(\s*\)")
ONLY_READS = {"grep", "egrep", "fgrep", "rg", "head", "tail", "cut", "wc", "tr", "jq", "cat", "echo", "printf",
              "ls", "ps", "date", "sleep", "true", "false", ":", "test", "[", "diff", "shasum", "md5", "pwd",
              "stat", "mkdir", "exit"}
GIT_ONLY_READS = {"status", "log", "diff", "show", "rev-list", "rev-parse", "fetch"}
COPIES = {"cp", "mv", "ln", "ditto"}
FETCHES = {"curl", "wget", "scp", "rsync", "dd"}
GIT_REPLACES_FILES = {"checkout", "restore", "reset", "stash", "switch", "pull", "merge", "rebase", "cherry-pick",
                      "revert", "am", "apply"}
SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
WRITES_NOTHING = re.compile(r"[0-9]*>&[0-9-]|&?[0-9]*>\s*/dev/null")
REPLACES_A_FILE = re.compile(r">|\b(?:tee|" + "|".join(sorted(COPIES | FETCHES)) + r")\b|\bgit\b.*\b(?:"
                             + "|".join(sorted(GIT_REPLACES_FILES)) + r")\b")
OUTPUT = re.compile(r"[0-9]*(?:>|>>|>\||<>|&>|&>>)\Z")
DESCRIPTOR = re.compile(r"[0-9]*>&\Z")

COMMENT_START = re.compile(r"/\*|--")
PSQL_COMMAND = re.compile(r"\\[a-z]")
PSQL_OUTPUT = re.compile(r"\\(?:o|out|g|gx|w|write)(?![a-z_])")
REACHES_OUT = re.compile(r"""
    \\(?:c|connect|!|i|ir|include|include_relative|gexec|setenv|e|edit|ef|ev)(?![a-z_])
  | \\!
  | \bprogram\s*(?:e?'|\$|:|%)
  | \bload\s+(?:e?'|\$|:|%)
  | dblink | _fdw\b | \bforeign\s+data\b | \bcreate\s+server\b | \bimport\s+foreign\b
  | \bpg_net\b | \bnet"?\s*\.\s*"?http | \bhttp(?:_[a-z]+)?"?\s*\( | \bextension\s+(?:if\s+not\s+exists\s+)?"?http
  | \b(?:create|alter)\s+subscription\b
  | \balter\s+system\b | \bprimary_conninfo\b | \barchive_command\b
  | \bpl(?:python|perlu|tclu|sh)\w*
  | \blanguage\s+'?"?c\b
  | \bu&["']
""", re.X)


def without_comments(text):
    kept, at, blocks_close = [], 0, True
    while True:
        found = COMMENT_START.search(text, at)
        if not found:
            return " ".join(kept + [text[at:]])
        ends = "\n" if found.group() == "--" else "*/"
        end = text.find(ends, found.end()) if ends == "\n" or blocks_close else -1
        if end < 0 and ends == "*/":
            blocks_close = False
            kept.append(text[at:found.end()])
            at = found.end()
            continue
        kept.append(text[at:found.start()])
        if end < 0:
            return " ".join(kept)
        at = end + len(ends)


def follows(line, start, mark):
    found = start.search(line)
    return bool(found) and line.find(mark, found.end()) >= 0


def reaches_out(text):
    lowered = text.lower()
    return bool(REACHES_OUT.search(lowered) or REACHES_OUT.search(without_comments(lowered))) or any(
        follows(line, PSQL_OUTPUT, "|") or follows(line, PSQL_COMMAND, "`") for line in lowered.split("\n"))


CANNOT_FOLLOW = ("the run itself or another step in the command cannot be followed, or could change which container "
                 "or folder it runs in")
NOT_LOCAL = "its container is gone, or is not clearly a local test database"
NAMES_ANOTHER_HOST = "it names another host or connection, or has an option this hook cannot follow"
NOT_READABLE = "part of the run, or of the statements it is given, could not be read as it will run"
NOT_PLAIN = "it is not a plain docker exec of psql, or runs where this hook does not follow it"
STATEMENTS_REACH_OUT = "its statements reach another database or run a program"
EARLIER_STEP = ("an earlier step may put text into its file that reaches another database or that this hook "
                "cannot read")


def writes_a_file(op, target):
    return bool(OUTPUT.match(op) or DESCRIPTOR.match(op) and not target.isdigit() and target != "-")


def same_file_key(path):
    return unicodedata.normalize("NFC", unicodedata.normalize("NFC", path).casefold())


def is_postgres_image(image):
    last = image.partition("@")[0].rpartition("/")[2].partition(":")[0]
    return last in POSTGRES_IMAGES


def keeps_nothing(mount):
    return mount.get("Type") == "tmpfs" or (
        mount.get("Type") == "volume" and bool(UNNAMED_VOLUME.match(mount.get("Name") or "")))


def aims_psql_away(setting):
    name, _, value = setting.partition("=")
    if name not in ENVIRONMENT_AIMING_PSQL:
        return False
    return not (name == "PGHOST" and (value in LOOPBACK or value.startswith("/")))


def is_throwaway_postgres(said):
    try:
        (made,) = json.loads(said)
        network = made["HostConfig"]["NetworkMode"]
        return (is_postgres_image(made["Config"]["Image"])
                and made["HostConfig"]["Privileged"] is False
                and network != "host" and not network.startswith("container:")
                and all(keeps_nothing(m) for m in made["Mounts"])
                and not any(aims_psql_away(s) for s in made["Config"]["Env"] or []))
    except (ValueError, KeyError, TypeError, AttributeError):
        return False


class Containers:
    def __init__(self):
        self.answering = True
        self.local = None
        self.known = {}

    def docker_says(self, *words):
        if not self.answering:
            return None
        try:
            done = subprocess.run(["docker", *words], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, timeout=DOCKER_SECONDS)
        except (OSError, subprocess.SubprocessError):
            self.answering = False
            return None
        return done.stdout.decode("utf-8", "replace").strip() if done.returncode == 0 else None

    def docker_is_local(self):
        host = os.environ.get("DOCKER_HOST")
        if host and not host.startswith("unix://"):
            return False
        said = self.docker_says("context", "inspect", "--format", "{{.Endpoints.docker.Host}}")
        return said is not None and said.startswith("unix://")

    def throwaway(self, name):
        if name not in self.known:
            if self.local is None:
                self.local = self.docker_is_local()
            said = self.docker_says("inspect", "--type", "container", name) if self.local else None
            self.known[name] = said is not None and is_throwaway_postgres(said)
        return self.known[name]


def psql_in_container(words):
    if words[:2] != ["docker", "exec"]:
        return None
    i = 2
    while i < len(words) and words[i].startswith("-"):
        if words[i] in EXEC_VALUED:
            i += 2
        elif words[i] in EXEC_FLAGS or words[i].startswith("--user="):
            i += 1
        else:
            return None
    if i + 1 >= len(words) or not CONTAINER_NAME.match(words[i]) or words[i + 1] != "psql":
        return None
    return words[i], words[i + 2:]


def psql_options(args, spec):
    options, positional, i = [], [], 0
    while i < len(args):
        word = args[i]
        i += 1
        if word == "--":
            positional.extend(args[i:])
            break
        if not word.startswith("-") or word == "-":
            positional.append(word)
            continue
        if word.startswith("--"):
            name, written, value = word.partition("=")
            if name in spec["long_flags"] and not written:
                continue
            if name not in spec["long_valued"]:
                return None
            if not written:
                if i >= len(args):
                    return None
                value = args[i]
                i += 1
            options.append((name.lstrip("-"), spec["long_valued"][name], value))
            continue
        for at, letter in enumerate(word[1:], 1):
            if letter in spec["flags"]:
                continue
            if letter not in spec["valued"]:
                return None
            value = word[at + 1:]
            if not value:
                if i >= len(args):
                    return None
                value = args[i]
                i += 1
            options.append((letter, spec["valued"][letter], value))
            break
    return options, positional


def stays_inside(options, positional):
    for name, _, value in options:
        if name in ("h", "host") and not (value in LOOPBACK or value.startswith("/")):
            return False
        if name in ("d", "dbname") and not DATABASE_NAME.match(value):
            return False
        if name in ("o", "output", "L", "log-file") and value.lstrip().startswith("|"):
            return False
    return len(positional) <= 2 and all(DATABASE_NAME.match(p) for p in positional)


class Walk:
    def __init__(self, reader, words, containers, cwd):
        self.reader = reader
        self.words = words
        self.containers = containers
        self.env = {}
        self.folder = os.path.normpath(cwd)
        self.written = {}
        self.any_file_may_have_changed = False
        self.a_program_ran = False
        self.said = []
        self.just_said = []
        self.something_said_reaches_out = False
        self.steps = 0
        self.verdicts = {}

    def path(self, name):
        if os.path.isabs(name):
            return os.path.realpath(name)
        return None if self.folder is None else os.path.realpath(os.path.join(self.folder, name))

    def moved_to(self, name):
        if self.folder is None and not os.path.isabs(name):
            return None
        joined = os.path.join(self.folder or "/", name)
        by_name, by_link = os.path.normpath(joined), os.path.realpath(joined)
        return by_name if os.path.isdir(by_link) and os.path.realpath(by_name) == by_link else None

    def run(self, nodes):
        before = None
        for node in nodes:
            self.steps += 1
            if self.steps > MAX_STEPS:
                return False
            if node[0] == "for":
                if before in ("&&", "||") or not self.loop(node):
                    return False
                before = "||"
                continue
            if not self.command(node, conditional=before in ("&&", "||")):
                return False
            before = node[2]
        return True

    def loop(self, node):
        text = self.reader.expand(node[1], self.env)
        try:
            words = self.words.shell_split(text) if text is not None else []
        except ValueError:
            return False
        if len(words) < 3 or words[0] != "for" or words[2] != "in" or not self.reader.name_ok(words[1]):
            return False
        for value in words[3:]:
            self.env[words[1]] = value
            if not self.run(node[2]):
                return False
        return True

    def command(self, node, conditional):
        _, raw, how, heredoc, piped = node
        in_pipeline = piped or how == "|"
        if FUNCTION.match(raw) or SETS_A_VARIABLE.search(raw):
            return False
        text = self.reader.expand(raw, self.env)
        self.said.extend(self.just_said)
        self.just_said = [raw if text is None else text] + ([heredoc[2]] if heredoc is not None else [])
        if text is None:
            return self.command_in_part(raw, in_pipeline, heredoc, piped)
        redirects = []
        try:
            words = self.words.shell_split(self.reader.strip_redirects(text, redirects))
            redirects = [(op, self.words.shell_split(target)) for op, target in redirects]
        except ValueError:
            return False
        if any(len(target) != 1 for _, target in redirects):
            return False
        redirects = [(op, target[0]) for op, target in redirects]
        if not words:
            self.note_files(words, redirects, heredoc, piped)
            return True
        if in_pipeline and self.sets_the_shell(words) or not self.shell_stays_known(
                words, conditional, uses_a_value="$" in raw):
            return False
        stayed_inside = False
        if "psql" in words and words[0] == "docker":
            why = NOT_READABLE if piped else self.why_not_throwaway(words, redirects, heredoc)
            self.verdicts[raw.strip()] = self.verdicts.get(raw.strip()) or why
            stayed_inside = why is None
        self.note_files(words, redirects, heredoc, piped, stayed_inside)
        return True

    def sets_the_shell(self, words):
        return words[0] in ("cd", "set") or all(self.words.ASSIGNMENT.match(w) for w in words)

    def command_in_part(self, raw, in_pipeline, heredoc, piped):
        try:
            redirects = []
            words = self.words.shell_split(self.reader.strip_redirects(raw, redirects))
        except ValueError:
            return False
        if not words or in_pipeline and self.sets_the_shell(words):
            return False
        if self.words.ASSIGNMENT.match(words[0]):
            name = words[0].partition("=")[0]
            if len(words) > 1 or not self.reader.name_ok(name):
                return False
            self.env.pop(name, None)
            return True
        if words[0] == "cd":
            self.folder = None
            return True
        if not PLAIN_PROGRAM.match(words[0]) or not self.shell_stays_known(words, True):
            return False
        if "psql" in words:
            self.verdicts[raw.strip()] = NOT_READABLE
        if any(writes_a_file(op, target) and target.strip() != "/dev/null" for op, target in redirects):
            self.any_file_may_have_changed = True
        if not self.only_reads(words):
            if self.names_one_of(words, COPIES | {"tee"}):
                self.any_file_may_have_changed = True
            self.note_program(words, redirects, heredoc, piped)
        return True

    def shell_stays_known(self, words, conditional, uses_a_value=False):
        if self.words.ASSIGNMENT.match(words[0]):
            program = next((i for i, w in enumerate(words) if not self.words.ASSIGNMENT.match(w)), None)
            if program is not None:
                return not self.names_docker(words) and self.shell_stays_known(words[program:], conditional)
            for word in words:
                name, _, value = word.partition("=")
                if not self.reader.name_ok(name):
                    return False
                if conditional or uses_a_value and len(words) > 1:
                    self.env.pop(name, None)
                else:
                    self.env[name] = value
            return True
        program = os.path.basename(words[0])
        if program in CHANGES_THE_SHELL or program == "printf" and any(
                w.startswith("-v") for w in words):
            return False
        if program == "set":
            return all(SHELL_OPTION.match(w) for w in words[1:])
        if program == "cd":
            self.folder = self.moved_to(words[1]) if len(words) == 2 and not conditional else None
            return True
        if program == "docker":
            return words[0] == "docker" and len(words) > 1 and words[1] in DOCKER_KEEPING_CONTAINERS
        return self.only_reads(words) or not self.names_docker(words)

    def names_docker(self, words):
        return any(CONTAINER_PROGRAM.search(w) for w in words)

    def note_files(self, words, redirects, heredoc, piped, stayed_inside=False):
        outputs = [target for op, target in redirects if writes_a_file(op, target)]
        texts = None
        if words == ["cat"] and heredoc is not None and len(redirects) == 2 and [
                op for op, _ in redirects if op in (">", ">|")]:
            texts = self.heredoc_text(heredoc)
        for target in outputs:
            path = None if target.startswith("!") else self.path(target)
            if path is None:
                self.any_file_may_have_changed = True
            elif path != "/dev/null":
                self.written.setdefault(same_file_key(path), []).append(texts)
        if words and not stayed_inside and not self.only_reads(words):
            self.note_program(words, redirects, heredoc, piped)

    def names_one_of(self, words, programs):
        return any(os.path.basename(w) in programs for w in words)

    def a_shell_replaces_a_file(self, words, redirects, heredoc, piped):
        if not self.names_one_of(words, SHELLS):
            return False
        given = "\n".join([" ".join(words)] + [target for op, target in redirects if op == "<<<"]
                          + ([heredoc[2]] if heredoc is not None else []))
        return piped or bool(REPLACES_A_FILE.search(WRITES_NOTHING.sub(" ", given)))

    def note_program(self, words, redirects, heredoc, piped):
        self.a_program_ran = True
        if (self.names_one_of(words, FETCHES) or words[:2] == ["docker", "cp"]
                or self.names_one_of(words, {"git"}) and GIT_REPLACES_FILES & set(words)
                or self.a_shell_replaces_a_file(words, redirects, heredoc, piped)):
            self.any_file_may_have_changed = True
            return
        named = [w for w in words[1:] if not w.startswith("-")]
        if self.names_one_of(words, {"tee"}):
            for path in map(self.path, named):
                if path is None:
                    self.any_file_may_have_changed = True
                else:
                    self.written.setdefault(same_file_key(path), []).append(None)
            return
        copies = self.names_one_of(words, COPIES)
        if copies and not all(self.is_known_file(w) for w in self.copied(words)):
            self.any_file_may_have_changed = True
            return
        script = [] if copies else words[:1]
        for name in script + named + [target for op, target in redirects if op == "<"]:
            texts = self.file_texts(name) if self.is_known_file(name) else []
            if texts is None and copies or any(reaches_out(t) for t in texts or []):
                self.any_file_may_have_changed = True

    def copied(self, words):
        at = next(i for i, w in enumerate(words) if os.path.basename(w) in COPIES)
        return [w for w in words[at + 1:] if not w.startswith("-")][:-1] or [""]

    def is_known_file(self, name):
        path = self.path(name)
        return path is not None and (os.path.isfile(path) or same_file_key(path) in self.written)

    def only_reads(self, words):
        program = words[0]
        if self.sets_the_shell(words):
            return True
        as_git = self.words.git_read(words)
        if as_git is not None:
            subcommand, front, after = as_git
            return ("/" not in program and subcommand in GIT_ONLY_READS and all(w == "-C" for w in front[::2])
                    and not any(w.startswith("--output") for w in after))
        if program == "docker":
            return words[1] in DOCKER_ONLY_READS or words[1] in ("start", "restart", "stop") and all(
                CONTAINER_NAME.match(w) and self.containers.throwaway(w) for w in words[2:])
        return program in ONLY_READS

    def heredoc_text(self, heredoc):
        quoted, _, body = heredoc
        return body if quoted else self.reader.expand(body, self.env, heredoc=True)

    def file_texts(self, name):
        path = self.path(name)
        if path is None or self.any_file_may_have_changed:
            return None
        texts = list(self.written.get(same_file_key(path), []))
        if any(t is None for t in texts):
            return None
        if not texts or os.path.lexists(path):
            present, _ = self.reader.read_file("/", path, ())
            if present is None:
                return None
            texts.append(present)
        return texts

    def an_earlier_step_reaches_out(self):
        if not self.a_program_ran:
            return False
        said, self.said = self.said, []
        self.something_said_reaches_out = self.something_said_reaches_out or any(reaches_out(t) for t in said)
        return self.something_said_reaches_out

    def input_texts(self, redirects, heredoc):
        texts, inputs = [], 0
        for op, target in redirects:
            if writes_a_file(op, target) or DESCRIPTOR.match(op):
                continue
            inputs += 1
            if op == "<":
                held = self.file_texts(target)
            elif op == "<<<":
                held = [target]
            elif op in ("<<", "<<-") and heredoc is not None:
                held = [self.heredoc_text(heredoc)]
            else:
                held = None
            if held is None or any(t is None for t in held):
                return None
            texts.extend(held)
        return texts if inputs <= 1 else None

    def why_not_throwaway(self, words, redirects, heredoc):
        found = psql_in_container(words)
        if found is None:
            return NAMES_ANOTHER_HOST
        container, args = found
        read = psql_options(args, self.reader.psql)
        if read is None or not stays_inside(*read):
            return NAMES_ANOTHER_HOST
        options = read[0]
        if any(kind == "file" and value != "-" for _, kind, value in options):
            return NOT_READABLE
        from_a_file = any(op == "<" for op, _ in redirects)
        if from_a_file and (self.any_file_may_have_changed or self.an_earlier_step_reaches_out()):
            return EARLIER_STEP
        fed = self.input_texts(redirects, heredoc)
        if fed is None:
            return NOT_READABLE
        needs_input = any(kind == "file" for _, kind, _ in options) or not any(
            kind == "stmt" for _, kind, _ in options)
        if needs_input and not fed:
            return NOT_READABLE
        if any(reaches_out(t) for t in fed) or any(reaches_out(value) for _, _, value in options):
            return STATEMENTS_REACH_OUT
        return None if self.containers.throwaway(container) else NOT_LOCAL


def why_not_in_throwaway(tree, reader, words, containers, cwd):
    if tree is None or not cwd.startswith("/"):
        return {}, CANNOT_FOLLOW
    walk = Walk(reader, words, containers, cwd)
    return (walk.verdicts, NOT_PLAIN) if walk.run(tree) else ({}, CANNOT_FOLLOW)
