import bisect
import fnmatch
import glob
import json
import os
import re
import stat
import subprocess
import unicodedata

DOCKER_SECONDS = 2
MAX_STEPS = 400
LONGEST_PATH = 4096
LOOPBACK = {"127.0.0.1", "localhost", "::1"}
CONTAINER_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*\Z")
DATABASE_NAME = re.compile(r"[A-Za-z0-9_-]+\Z")
UNNAMED_VOLUME = re.compile(r"[0-9a-f]{64}\Z")
POSTGRES_IMAGES = {"postgres", "postgis", "pgvector", "timescaledb"}
ENVIRONMENT_AIMING_PSQL = {"PGHOST", "PGHOSTADDR", "PGSERVICE", "PGSERVICEFILE", "PGSYSCONFDIR", "PSQLRC"}

EXEC_FLAGS = {"-i", "-t", "-it", "-ti", "--interactive", "--tty"}
EXEC_VALUED = {"-u", "--user"}
EXEC_SETS = {"-e", "--env"}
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
OUTPUT = re.compile(r"[0-9]*(?:>|>>|>\||<>|&>|&>>)\Z")
DESCRIPTOR = re.compile(r"[0-9]*>&\Z")
READS_A_FILE = re.compile(r"[0-9]*<[>&]?\Z")
ENDS_A_LINE = (";", "#")
OPENS_A_GROUP = re.compile(r"((?:do\s+)?)\{(?:\s|\Z)")
GROUP_OPENS, GROUP_CLOSES = "local-test-db-group-opens", "local-test-db-group-closes"
FEEDERS = {"cat", "echo", "printf"}
HANDS_OVER_ITS_WORDS = {"echo", "printf"}
FEEDER_WORDS = re.compile(r"""(?:[A-Za-z0-9_./:@%+,= \t-]|'[^']*'|"[^"\\$`]*")*\Z""")
ECHO_OPTION = re.compile(r"-[neE]*\Z")
ECHO_PRINTS_ANOTHER_WAY = re.compile(r"\\(?:[abcefnrtvxuUE0-9\\]|\Z)")
PRINTF_PIECE = re.compile(r"%[s%]|\\[nt\\]|[^%\\]+")
PRINTF_PRINTS = {"%%": "%", "\\n": "\n", "\\t": "\t", "\\\\": "\\"}
MAX_READINGS = 8
FILTER_FLAGS = {
    "sed": re.compile(r"-[nEr]\Z"),
    "grep": re.compile(r"-[EFGivnwxcohs]+\Z"),
    "head": re.compile(r"-[0-9]+\Z|-[nc][0-9]+\Z"),
    "tail": re.compile(r"-[0-9]+\Z|-[nc][+-]?[0-9]+\Z"),
    "cut": re.compile(r"-s\Z|-[dfcb].+\Z"),
    "tr": re.compile(r"-[cCds]+\Z"),
    "sort": re.compile(r"-[bdfghinruVM]+\Z|-[kt].+\Z"),
    "cat": re.compile(r"(?!)"),
}
FILTER_FLAGS["egrep"] = FILTER_FLAGS["fgrep"] = FILTER_FLAGS["grep"]
FILTER_VALUED = {"sed": {"-e"}, "grep": {"-e", "-m", "-A", "-B", "-C"}, "egrep": {"-e", "-m", "-A", "-B", "-C"},
                 "fgrep": {"-e", "-m", "-A", "-B", "-C"}, "head": {"-n", "-c"}, "tail": {"-n", "-c"},
                 "cut": {"-d", "-f", "-c", "-b"}, "sort": {"-k", "-t"}}
FILTER_OWN_WORD = {"sed", "grep", "egrep", "fgrep"}
SHELL_AND_SPLITTER_DIFFER = re.compile(r"\\[$`\n]")
SED_ADDRESS = re.compile(r"[0-9]+|\$")
SED_BRACKET = re.compile(r"\[\^?(?:[^\]\[\\]|\[:[a-z]+:\])+\]")
SED_SWAP_MARKS = re.compile(r"[gpiI0-9]*")
SED_ENDS = re.compile(r"[ \t]*(?:[;\n]|\Z)")

COMMENT_START = re.compile(r"/\*|--")
COMMENT = re.compile(r"--[^\n]*\n|/\*[\s\S]*?\*/")
PSQL_COMMAND = re.compile(r"\\[a-z]")
PSQL_OUTPUT = re.compile(r"\\(?:o|out|g|gx|w|write)(?![a-z_])")
STARTS_A_PSQL_COMMAND = "\\"
REACHES_OUT = [(word, starts_a_word, re.compile(re.escape(word) + after)) for word, starts_a_word, after in (
    (STARTS_A_PSQL_COMMAND, False, r"(?:!|(?:c|connect|i|ir|include|include_relative|gexec|setenv|e|edit|ef|ev)(?![a-z_]))"),
    ("program", True, r"\s*(?:e?'|\$|:|%)"),
    ("load", True, r"\s+(?:e?'|\$|:|%)"),
    ("dblink", False, ""),
    ("_fdw", False, r"\b"),
    ("foreign", True, r"\s+data\b"),
    ("create", True, r"\s+(?:server|subscription)\b"),
    ("import", True, r"\s+foreign\b"),
    ("pg_net", True, r"\b"),
    ("net", True, r'"?\s*\.\s*"?http'),
    ("http", True, r'(?:_[a-z]+)?"?\s*\('),
    ("extension", True, r'\s+(?:if\s+not\s+exists\s+)?"?http'),
    ("alter", True, r"\s+(?:subscription|system)\b"),
    ("primary_conninfo", True, r"\b"),
    ("archive_command", True, r"\b"),
    ("plpython", True, ""),
    ("plperlu", True, ""),
    ("pltclu", True, ""),
    ("plsh", True, ""),
    ("language", True, r"""\s+'?"?c\b"""),
    ("u&", True, r"""["']"""),
)]


LOADS_THE_PLAN_LOGGER = re.compile(r"""\b(?i:load)\s+'auto_explain'(?=\s*(?:;|\Z)|"(?:[\s;)|&]|\Z))""")


def without_comments(text):
    if text.find("/*", max(0, text.rfind("*/") - 1)) < 0:
        return COMMENT.sub(" ", text + "\n")[:-1]
    return one_comment_at_a_time(text)


def one_comment_at_a_time(text):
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


def found_in(reading, ways):
    for starts_a_word, way in ways:
        at = 0
        while True:
            found = way.search(reading, at)
            if found is None:
                break
            at = found.start()
            if not starts_a_word or at == 0 or not (reading[at - 1].isalnum() or reading[at - 1] == "_"):
                return True
            at += 1
    return False


def followed_on_its_line(text, start, mark):
    line_ends = marked = -1
    for found in start.finditer(text):
        if found.end() > line_ends:
            line_ends = text.find("\n", found.end())
            line_ends = len(text) if line_ends < 0 else line_ends
        if marked < found.end():
            marked = text.find(mark, found.end())
            if marked < 0:
                return False
        if marked < line_ends:
            return True
    return False


def reaches_out(text, read_by_psql=True):
    lowered = text.lower()
    ways = [(starts_a_word, way) for word, starts_a_word, way in REACHES_OUT
            if word in lowered and (read_by_psql or word != STARTS_A_PSQL_COMMAND)]
    if ways:
        plans = "auto_explain" in lowered
        for reading in [text, without_comments(text)] if "--" in text or "/*" in text else [text]:
            judged = LOADS_THE_PLAN_LOGGER.sub("load", reading) if plans else reading
            if found_in(lowered if judged is text else judged.lower(), ways):
                return True
    return read_by_psql and STARTS_A_PSQL_COMMAND in lowered and (
        followed_on_its_line(lowered, PSQL_OUTPUT, "|") or followed_on_its_line(lowered, PSQL_COMMAND, "`"))


CANNOT_FOLLOW = ("the run itself or another step in the command cannot be followed, or could change which container "
                 "or folder it runs in")
NOT_LOCAL = "its container is gone, or is not clearly a local test database"
NAMES_ANOTHER_HOST = "it names another host or connection, or has an option this hook cannot follow"
NOT_READABLE = "part of the run, or of the statements it is given, could not be read as it will run"
NOT_PLAIN = "it is not a plain docker exec of psql, or runs where this hook does not follow it"
STATEMENTS_REACH_OUT = "its statements reach another database or run a program"
EARLIER_STEP = ("an earlier step may put text into its file that reaches another database or that this hook "
                "cannot read")
SCRIPT_ON_DISK = ("the script it is in is written over a file that holds, as it is now, a run this hook does not "
                  "pass, and that write may not happen")
SEEN_REACHES_OUT = ("part of it could not be read, and text seen in the command or in a file it names reaches "
                    "another database or runs a program")


class LetThrough(str):
    let_through = True


LET_THROUGH = LetThrough("it is let through as a run in a local test database, although part of the command or of "
                         "the statements it is given could not be read")
LOOP_BODY = re.compile(r"\Ado\s+")
CLOSES_A_BLOCK = (["fi"], ["done"], ["esac"], ["}"])
LEAVES_A_LOOP = {"break", "continue"}
BINDS_NAMES = {"for": 2, "select": 2, "read": None}
SHELL_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z")
IN_CAPITALS = re.compile(r"[A-Z_][A-Z0-9_]*\Z")
NAMES_A_PROGRAM_READS = {
    "PATH", "CDPATH", "FPATH", "MODULE_PATH", "IFS", "HOME", "ENV", "SHELL", "SHELLOPTS", "BASHOPTS", "GLOBIGNORE",
    "EXECIGNORE", "POSIXLY_CORRECT", "PROMPT_COMMAND", "PS4", "PWD", "OLDPWD", "ZDOTDIR", "NULLCMD", "READNULLCMD",
    "STTY", "ARGV0", "USERNAME", "UID", "EUID", "GID", "EGID", "TMPDIR", "TMPPREFIX", "NO_COLOR", "EDITOR", "VISUAL",
    "PAGER", "COLUMNS", "CONTAINER_HOST", "CONTAINER_CONNECTION", "CONTAINER_SSHKEY", "CONTAINER_PASSPHRASE",
    "PG_COLOR", "PG_COLORS", "PROMPT4", "ARGC", "DIRSTACK", "ERRNO", "FUNCNAME", "FUNCNEST", "GROUPS", "HISTCHARS",
    "HISTCMD", "HISTSIZE", "KEYBOARD_HACK", "KEYTIMEOUT", "LINENO", "LINES", "LISTMAX", "MAILCHECK", "OPTIND", "PPID",
    "RANDOM", "SAVEHIST", "SECONDS", "SHLVL", "TRY_BLOCK_ERROR", "TRY_BLOCK_INTERRUPT", "TTYIDLE",
    "ZLE_RPROMPT_INDENT", "ZSH_SUBSHELL"}
NAME_STARTS_A_PROGRAM_READS = ("DOCKER_", "COMPOSE_", "BUILDKIT_", "PSQL", "LD_", "DYLD_", "BASH", "XDG_", "SSH_",
                               "PYTHON", "SUPABASE")
NAMES_A_CONTAINER = ("_CONTAINER", "_CONTAINER_NAME")
ONLY_A_PASSWORD = "PGPASSWORD"
ARITHMETIC = re.compile(r"\s*\(\(")
NAME_IN_ARITHMETIC = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
OUTPUT_OPTIONS = {"o", "output", "L", "log-file"}
WORD_AS_WRITTEN = re.compile(r"""(?:[^\s'"\\]|'[^']*'|"(?:[^"\\]|\\[\s\S])*"|\\[\s\S])+""")
NAME_IN_A_WORD = re.compile(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})")
SETS_A_NAME = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=([\s\S]*)\Z")
KEPT_IN_DOUBLE_QUOTES = '$`"\\\n'
LONGEST_NAME = 1023
HEAD_OF_A_FILE = 8000
LONGEST_WORD_READ = 8192
READ_BY_THE_SHELL = re.compile(r"""['"\\$`~*?\[{]""")
WAYS_TO_READ_A_NAME = 1024
FOLDER_ENTRIES_LISTED = 20000
FILES_READ_UNFOLLOWED = 2000
READ_FOR_ONE_COMMAND = 16 << 20
TOO_MANY_FILES = ("part of it could not be read, and the command names more files on this Mac than this hook looks "
                  "into (%d), so what they hold was not seen" % FILES_READ_UNFOLLOWED)
TOO_MUCH_TO_READ = ("the files it names hold, or the patterns it names them by cover, more than this hook reads for "
                    "one command (%d MB, or %d names in the folders a pattern searches), so what they hold was not "
                    "seen" % (READ_FOR_ONE_COMMAND >> 20, FOLDER_ENTRIES_LISTED))
ONLY_TAKES_IN_TEXT = ONLY_READS | {
    "sort", "uniq", "tee", "column", "less", "more", "nl", "tac", "rev", "fold", "fmt", "paste", "comm", "cmp",
    "base64", "xxd", "od", "hexdump", "strings", "pbcopy", "gzip", "gunzip", "zcat", "bzip2", "xz", "zstd", "iconv",
    "expand", "md5sum", "sha256sum", "read"}
AWK = {"awk", "gawk", "mawk", "nawk"}
AWK_RUNS_OR_READS_MORE = re.compile(r"\bsystem\b|\bgetline\b|@|(?<!\|)\|(?!\|)")
AWK_OPTION_THEN_A_VALUE = {"-F", "-v", "--field-separator", "--assign"}
AWK_OPTION_WITH_ITS_VALUE = re.compile(r"-[Fv].|--(?:field-separator|assign)=")
AWK_READS_ITS_PROGRAM_ELSEWHERE = re.compile(r"-[fEilW]|--(?:file|exec|include|load)\b")
AWK_TAKES_A_PATTERN_NEXT = {"print", "printf", "return", "case", "do", "else"}
AWK_SETS_A_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
AWK_PROGRAM_FILLED_IN_AS_IT_RUNS = re.compile(r'"?(?:\$\(|`)|[\s;"]*(?:\$(?:\w+|[@*]|\{[^}]*\})[\s;"]*)+\Z')
ONLY_LISTS_OR_COUNTS = {"ls", "wc"}
SETS_IFS = "IFS="
OPENS_A_BLOCK = {"{", "while", "until", "for", "if", "case", "select"}
ENDS_A_BLOCK = {"}", "done", "fi", "esac"}
LEADS_INTO_A_COMMAND = {"do", "then", "else", "elif", "!", "time"}
NOT_A_PROGRAM = {"for", "select", "case"}
PIPES = {"|", "|&"}
AROUND_A_PIPE = re.compile(r"[\s()]")
FILLED_IN_A_HEREDOC = re.compile(r"(?<!\\)[$`]")
SCRIPTS_WRITTEN_DEEP = 3
NOT_READ_BY_PSQL = {
    ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".py", ".rb", ".go", ".rs", ".swift", ".java", ".kt", ".c", ".h", ".cpp",
    ".php", ".css", ".scss", ".html", ".htm", ".xml", ".json", ".yml", ".yaml", ".toml", ".md", ".mdx", ".txt", ".csv",
    ".tsv", ".log"}
HANDS_A_FILE_ON = COPIES | {"cat", "tee", "rsync", "install", "dd", "scp"}
SORT_WRITES_A_FILE = re.compile(r"-[A-Za-z]*o|--output(?:=|\Z)")
UNIQ_OPTION_THEN_A_VALUE = {"-f", "-s", "-w"}
OPTION_FOR_A_FILE = {"-f", "--file"}
GOES_INTO_A_PIPE = re.compile(r"(?<!\|)\|(?!\|)")
KEEPS_NOTHING = "/dev/null"
PYTHON = re.compile(r"python(?:3(?:\.\d+)?)?\Z")
TAKES_ITS_CODE_NEXT = {
    "python": re.compile(r"-[IBuEsSOqvbd]*c"),
    "node": re.compile(r"-e|--eval|-p|--print|-pe"),
    "perl": re.compile(r"-[nplaw0-9]*[eE]"),
    "ruby": re.compile(r"-[nplaw]*e"),
}
HOLDS_ITS_CODE = {
    "python": re.compile(r"-[IBuEsSOqvbd]*c."),
    "node": re.compile(r"--(?:eval|print)=."),
    "perl": re.compile(r"-[nplaw0-9]*[eE]."),
    "ruby": re.compile(r"-[nplaw]*e."),
}
CHANGES_NO_CODE = {
    "python": re.compile(r"-[IBuEsSOqvbd]+"),
    "node": re.compile(r"--no-warnings|--no-deprecation"),
    "perl": re.compile(r"-[nplaw0-9]+|-M[A-Za-z:]+"),
    "ruby": re.compile(r"-[nplaw]+|-r[a-z]+"),
}
ENDS_ITS_OPTIONS_AT_ITS_CODE = {"python"}
RUNS_A_SCRIPT_FILE = {"python", "node"}
PYTHON_OPTION_THEN_A_VALUE = {"-W", "-X"}
PYTHON_RUNS_A_MODULE = re.compile(r"-[IBuEsSOqvbd]*m(.*)")
NODE_LOADS_A_FILE_FIRST = {"-r", "--require", "--import", "--loader", "--experimental-loader"}
NODE_OPTION_THEN_A_VALUE = {"--env-file", "--env-file-if-exists", "-C", "--conditions"}
LOADED_FIRST = "loaded first"
CD_OPTION = re.compile(r"-[LP]+\Z")
XARGS_OPTION = re.compile(r"-[0rtpx]+\Z|-[nLPsIJREdS]\S+\Z")
XARGS_OPTION_THEN_A_VALUE = {"-n", "-L", "-P", "-s", "-I", "-J", "-R", "-E", "-d", "-S"}
HANDS_TEXT_TO_CODE_NAMING_A_CLIENT = ("part of it could not be read, and the command hands text to code, written on the "
                                      "line or kept in a script file, that names a database client or docker")
RUNS_CODE_NAMING_A_CLIENT = ("part of it could not be read, and the command runs code, written on the line or kept in a "
                             "script file, that names a database client")
HANDS_TEXT_TO_CODE_THAT_RUNS_IT = ("part of it could not be read, and the command hands text that names a database "
                                   "client or docker, or that could not be read, to code, written on the line or "
                                   "kept in a script file, that holds a word for running what it is handed")
RUNS_CODE_IT_WRITES_UNREAD = ("part of it could not be read, and the command runs a script file it writes itself, "
                              "by text this hook could not read")
RUNS_WHAT_IT_IS_HANDED = re.compile(
    r"""(?i:system|exec|popen|subprocess|spawn|child_process|eval)|\bqx\b|\bIRB\b|`|%x[^\w\s"']|\bOpen3\b"""
    r"""|\bopen\b[^;\n]*(?:["']\s*-?\||\|-?\s*["'])""")
READS_ITS_INPUT_AS_CODE = "PYTHONINSPECT="
STARTS_ANOTHER_PROGRAM = {"nohup", "timeout", "gtimeout", "sudo", "doas", "nice", "stdbuf", "caffeinate"}
SETS_NAMES_FOR_IT = {"sudo"}
WRITES_ITS_INPUT_TO_A_FILE = {"cat", "tee"}
HANDS_A_PROGRAM = ("part of it could not be read, and the command hands a program text, by a heredoc, a here string "
                   "or a pipe, that names a database client or docker, or that could not be read")
CANNOT_TELL_WHAT_IS_HANDED = ("part of it could not be read, and the command could not be read well enough to tell "
                              "whether it hands a program text by a heredoc, a here string or a pipe")


class TooMuchToRead(Exception):
    pass


class Disk:
    def __init__(self):
        self.seen = {}
        self.whole = {}
        self.matched = {}
        self.left = READ_FOR_ONE_COMMAND
        self.entries = FOLDER_ENTRIES_LISTED


def asks(why):
    return why is not None and not isinstance(why, LetThrough)


def a_program_reads(name):
    if name == "CONTAINER_NAME" or name.endswith(NAMES_A_CONTAINER):
        return False
    return (name in NAMES_A_PROGRAM_READS or name.startswith(NAME_STARTS_A_PROGRAM_READS)
            or name.startswith("PG") and not name.startswith("PG_") or "proxy" in name.lower())


def filled_in_as_it_runs(text):
    quote, at = "", 0
    while at < len(text):
        here = text[at]
        if quote == "'":
            quote = "" if here == "'" else quote
        elif here == "\\":
            at += 1
        elif here == '"':
            quote = "" if quote else here
        elif here == "'" and not quote:
            quote = here
        elif here in "$`":
            return True
        at += 1
    return False


def without_a_password(words, stripped=""):
    at = 0
    while at < len(words) and words[at].startswith(ONLY_A_PASSWORD + "="):
        at += 1
    if not at or words[at:at + 1] != ["docker"]:
        return words, stripped
    written = [found.end() for found in WORD_AS_WRITTEN.finditer(stripped)][:at]
    return words[at:], stripped[written[-1]:] if len(written) == at else stripped


def code_it_runs(words):
    program = os.path.basename(words[0]) if words else ""
    kind = "python" if PYTHON.match(program) else program if program in TAKES_ITS_CODE_NEXT else None
    if kind is None:
        return None
    code, at = None, 1
    while at < len(words):
        word = words[at]
        if TAKES_ITS_CODE_NEXT[kind].fullmatch(word):
            if at + 1 >= len(words):
                return None
            code = at + 1 if code is None else code
            if kind in ENDS_ITS_OPTIONS_AT_ITS_CODE:
                break
            at += 2
        elif kind == "python" and word in PYTHON_OPTION_THEN_A_VALUE:
            at += 2
        elif CHANGES_NO_CODE[kind].fullmatch(word):
            at += 1
        elif HOLDS_ITS_CODE[kind].match(word):
            code = at if code is None else code
            if kind in ENDS_ITS_OPTIONS_AT_ITS_CODE:
                break
            at += 1
        elif word[:1] == "-":
            return None
        elif code is None:
            return ("script", at) if kind in RUNS_A_SCRIPT_FILE else None
        else:
            at += 1
    return None if code is None else ("code", code)


def past_what_starts_it(said, runners, words_before_the_program):
    at = 0
    while at < len(said) and os.path.basename(said[at]) in STARTS_ANOTHER_PROGRAM:
        name = os.path.basename(said[at])
        then_a_value, long_then_a_value = runners.get(name, ("", ()))
        at += 1
        while at < len(said) and (said[at][:1] == "-" or name in SETS_NAMES_FOR_IT and SETS_A_NAME.match(said[at])):
            option = said[at]
            at += 2 if option in long_then_a_value or len(option) == 2 and option[1] in then_a_value else 1
            if option == "--":
                break
        at += words_before_the_program.get(name, 0)
    return at


def cd_folders(words):
    at = 1
    while at < len(words) and CD_OPTION.match(words[at]):
        at += 1
    return words[at + (words[at:at + 1] == ["--"]):]


def runs_past_its_options(said):
    program = os.path.basename(said[0]) if said else ""
    kind = "python" if PYTHON.match(program) else program if program in RUNS_A_SCRIPT_FILE else None
    if kind is None:
        return None
    named, loaded, own, at = [], [], None, 1
    while at < len(said) and own is None:
        word = said[at]
        module = PYTHON_RUNS_A_MODULE.fullmatch(word) if kind == "python" else None
        option, _, value = word.partition("=")
        if TAKES_ITS_CODE_NEXT[kind].fullmatch(word):
            own = "code", at + 1
        elif HOLDS_ITS_CODE[kind].match(word):
            own = "code", at
        elif module:
            own = "module", at if module.group(1) else at + 1
        elif kind == "node" and option in NODE_LOADS_A_FILE_FIRST:
            loaded.extend([value] if value else said[at + 1:at + 2])
            at += not value
        elif kind == "node" and word in NODE_OPTION_THEN_A_VALUE or kind == "python" and word in PYTHON_OPTION_THEN_A_VALUE:
            at += 1
        elif word[:1] != "-":
            named.append(at)
        at += 1
    if own and own[1] >= len(said):
        own = None
        if not named:
            return None
    return ("scripts", named, loaded, own) if named or own is None else (*own, loaded)


def in_the_order_written(command, parts):
    ends = []
    for at in sorted(range(len(parts)), key=lambda i: parts[i]["start"]):
        before = bisect.bisect_right(ends, (parts[at]["start"], len(parts)))
        yield at, command[ends[before - 1][0]:parts[at]["start"]] if before else "", ends[before - 1][1] if before else None
        bisect.insort(ends, (parts[at]["end"], at))


def writes_a_copy_of_its_file(words):
    program = os.path.basename(words[0]) if words else ""
    if program == "sort":
        return any(SORT_WRITES_A_FILE.match(word) for word in words[1:])
    files = [word for at, word in enumerate(words) if at and word[:1] != "-" and words[at - 1] not in UNIQ_OPTION_THEN_A_VALUE]
    return program == "uniq" and len(files) > 1


def xargs_only_reads_or_prints(words):
    at = 1
    while at < len(words) and words[at][:1] == "-":
        if words[at] in XARGS_OPTION_THEN_A_VALUE:
            at += 2
        elif XARGS_OPTION.match(words[at]):
            at += 1
        else:
            return False
    return at >= len(words) or os.path.basename(words[at]) in ONLY_READS


def list_in_braces(way, since=0):
    opens = next((i for i in range(since, len(way)) if way[i] == ("{", True)), None)
    closes = None if opens is None else next(
        (i for i in range(opens + 1, len(way)) if way[i] in (("{", True), ("}", True))), None)
    if closes is None or way[closes][0] == "{":
        return None
    choices, choice = [], []
    for piece in way[opens + 1:closes]:
        if piece == (",", True):
            choices.append(choice)
            choice = []
        else:
            choice.append(piece)
    return opens, closes, choices + [choice]


def ways_over_braces(way):
    ways, since = 1, 0
    while True:
        found = list_in_braces(way, since)
        if found is None:
            return ways
        opens, closes, choices = found
        ways, since = ways * len(choices), opens + 1 if len(choices) == 1 else closes + 1


def spread_over_braces(way):
    found = list_in_braces(way)
    if found is None:
        return [way]
    opens, closes, choices = found
    if len(choices) == 1:
        return [way[:opens] + [("{", False)] + rest for rest in spread_over_braces(way[opens + 1:])]
    rests = spread_over_braces(way[closes + 1:])
    return [way[:opens] + choice + rest for choice in choices for rest in rests]


def closes_in_awk(text, at):
    opened, in_brackets = text[at], False
    at += 1
    while at < len(text) and text[at] != "\n":
        here = text[at]
        if here == "\\":
            at += 1
        elif opened == "/" and here == "[" and not in_brackets:
            in_brackets = True
            at += text[at + 1:at + 2] == "^"
            at += text[at + 1:at + 2] == "]"
        elif in_brackets:
            if here == "/":
                return None
            in_brackets = here != "]"
        elif here == opened:
            return at + 1
        at += 1
    return None


def awk_code(text):
    code, at, word, grows, value = [], 0, "", False, False
    while at < len(text):
        here = text[at]
        if here == "#":
            end = text.find("\n", at)
            at = len(text) if end < 0 else end
        elif here == '"' or here == "/" and not (value and word not in AWK_TAKES_A_PATTERN_NEXT):
            at = closes_in_awk(text, at)
            if at is None:
                return None
            code.append(" ")
            word, grows, value = "", False, True
        else:
            named = here.isalnum() or here == "_"
            if named:
                word, value = (word if grows else "") + here, True
            elif not here.isspace():
                word, value = "", here in ")]" or here in "+-" and code[-1:] == [here]
            code.append(here)
            grows = named
            at += 1
    return "".join(code)


def awk_only_takes_in_text(words, written):
    if len(written) != len(words):
        return False
    at, has_its_program, knows_its_options = 1, False, True
    while at < len(words):
        word, as_written = words[at], written[at]
        at += 1
        if not has_its_program and word in AWK_OPTION_THEN_A_VALUE:
            at += 1
        elif not has_its_program and AWK_OPTION_WITH_ITS_VALUE.match(word):
            continue
        elif not has_its_program and AWK_READS_ITS_PROGRAM_ELSEWHERE.match(word):
            return False
        elif not (has_its_program and knows_its_options and AWK_SETS_A_NAME.match(word)):
            code = awk_code(word)
            if code is None or AWK_RUNS_OR_READS_MORE.search(code):
                return False
            an_option = word[:1] == "-" and not has_its_program
            if not has_its_program and AWK_PROGRAM_FILLED_IN_AS_IT_RUNS.match(
                    as_written.partition("=")[2] if an_option else as_written):
                return False
            if an_option:
                knows_its_options = False
            else:
                has_its_program = True
    return True


def past_ifs_set_for_read(words):
    at = 0
    while at < len(words) and words[at].startswith(SETS_IFS):
        at += 1
    return words[at:] if words[at:at + 1] == ["read"] else words


def worse(had, why):
    return had if asks(had) or why is None else why


ONE_ELEMENT = r"\[(?:\*|-?\d+|\$?[A-Za-z_]\w*)\]"
STAYS_ONE_WORD = re.compile(
    r"\$(?:[A-Za-z_]\w*(?!\w)|[\d*#?$!-])(?:" + ONE_ELEMENT + r"|(?!\[))"
    r"|\$\{#(?:(?:[A-Za-z_]\w*|\d+)(?:\[@\]|" + ONE_ELEMENT + r")?|[@*])?\}"
    r"|\$\(\)|``"
    r"|\$(?=[\s\"'.);,/|%:\]}&\\]|\Z)")
OPENS_ONE_VALUE = re.compile(r"\$\{(?:[A-Za-z_]\w*|\d+|\*)(?:" + ONE_ELEMENT + r")?"
                             r"(?=\}|:?[-+?]|:[\s\w$]|[#%/]|\^|,)")
RUNS_CAT = re.compile(r"\$\(\s*cat\s*")
ENDS_THE_LINE = re.compile(r"[ \t]*(?=\n)")
ENDS_THE_SUBSTITUTION = re.compile(r"\n\s*\)")


def prints_a_heredoc(text, at, words):
    opens, doubts = RUNS_CAT.match(text, at), []
    opener = words.heredoc_opener(text, opens.end(), doubts=doubts) if opens else None
    body = ENDS_THE_LINE.match(text, opener[3]) if opener and not doubts else None
    if body is None:
        return None
    marker, strip_tabs, quoted, _ = opener
    _, closing, sure = words.heredoc_close(text, body.end(), marker, strip_tabs, quoted)[:3]
    return ENDS_THE_SUBSTITUTION.match(text, closing.end()) if closing and sure else None


def past_one_value(text, at, words):
    found = STAYS_ONE_WORD.match(text, at) or prints_a_heredoc(text, at, words)
    if found:
        return found.end()
    opened = OPENS_ONE_VALUE.match(text, at)
    if opened is None:
        return None
    at = opened.end()
    while at < len(text) and text[at] != "}":
        if text[at] in "\"'{":
            return None
        if text[at] in "$`":
            at = past_one_value(text, at, words)
            if at is None:
                return None
        else:
            at += 2 if text[at] == "\\" else 1
    return at + 1


def may_be_several_words(text, words):
    quote, at = "", 0
    while at < len(text):
        here = text[at]
        if here == "\\" and quote != "'":
            at += 2
            continue
        if here in "$`" and quote != "'":
            at = past_one_value(text, at, words) if quote else None
            if at is None:
                return True
            continue
        if quote:
            quote = "" if here == quote else quote
        elif here in "'\"":
            quote = here
        at += 1
    return bool(quote)


def writes_a_file(op, target):
    return bool(OUTPUT.match(op) or DESCRIPTOR.match(op) and not target.isdigit() and target != "-")


def reads_a_file(op, target):
    return bool(READS_A_FILE.match(op)) and not (op[-1] == "&" and (target.isdigit() or target == "-"))


def same_file_key(path):
    return unicodedata.normalize("NFC", unicodedata.normalize("NFC", path).casefold())


def with_groups_marked(text, words, cwd):
    if "{" not in text:
        return text
    if GROUP_OPENS in text or GROUP_CLOSES in text:
        return None
    parts, marks, opened = [], [], False
    try:
        read = words.commands(text, cwd, parts=parts)
    except Exception:
        return None
    if len(read) != len(parts):
        return None
    for part in parts:
        if tuple(part["scope"]) != (0,):
            continue
        said = text[part["start"]:part["end"]]
        word, at = said.strip(), part["start"] + len(said) - len(said.lstrip())
        opens = OPENS_A_GROUP.match(word)
        if opens:
            if opened:
                return None
            opened = True
            marks.append((at + opens.end(1), GROUP_OPENS if opens.end(1) + 1 == len(word) else GROUP_OPENS + ";"))
        elif word == "}":
            if not opened:
                return None
            opened = False
            marks.append((at, GROUP_CLOSES))
        elif word[:1] == "}":
            return None
    if opened:
        return None
    for at, mark in reversed(marks):
        text = text[:at] + mark + text[at + 1:]
    return text


def together(outputs):
    from_a_file = any(named for _, named in outputs)
    whole = [""] if outputs else None
    for readings, _ in outputs:
        if readings is None:
            return None, from_a_file
        whole = [before + text for before in whole for text in dict.fromkeys(readings)]
        if len(whole) > MAX_READINGS:
            return None, from_a_file
    return whole, from_a_file


def sed_part(script, at, pattern):
    if at >= len(script) or script[at] in "\\\n":
        return None
    mark, at = script[at], at + 1
    while at < len(script) and script[at] != mark:
        if script[at] == "\\":
            at += 2
        elif pattern and script[at] == "[":
            bracket = SED_BRACKET.match(script, at)
            if not bracket or mark in bracket.group():
                return None
            at = bracket.end()
        else:
            at += 1
    return at if at < len(script) else None


def sed_address(script, at):
    plain = SED_ADDRESS.match(script, at)
    if plain:
        return plain.end()
    if script[at:at + 1] == "/":
        end = sed_part(script, at, True)
        return None if end is None else end + 1
    return at


def sed_only_edits_its_lines(script):
    at = 0
    while True:
        while at < len(script) and script[at] in " \t\n;":
            at += 1
        if at >= len(script):
            return True
        first = sed_address(script, at)
        if first is None:
            return False
        if first > at and script[first:first + 1] == ",":
            second = sed_address(script, first + 1)
            if second is None or second == first + 1:
                return False
            first = second
        at = first
        while script[at:at + 1] in (" ", "\t"):
            at += 1
        if script[at:at + 1] == "!":
            at += 1
        does = script[at:at + 1]
        if does in ("s", "y"):
            end = sed_part(script, at + 1, does == "s")
            if end is None:
                return False
            end = sed_part(script, end, False)
            if end is None:
                return False
            at = SED_SWAP_MARKS.match(script, end + 1).end() if does == "s" else end + 1
        elif does and does in "dpq":
            at += 1
        else:
            return False
        ends = SED_ENDS.match(script, at)
        if not ends:
            return False
        at = ends.end()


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
        elif words[i] in EXEC_SETS and words[i + 1:i + 2] and words[i + 1].partition("=")[0] == ONLY_A_PASSWORD:
            i += 2
        elif words[i].startswith("--env=") and words[i][6:].partition("=")[0] == ONLY_A_PASSWORD:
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
        if name in OUTPUT_OPTIONS and (value.lstrip().startswith("|") or "$" in value or "`" in value):
            return False
    return len(positional) <= 2 and all(DATABASE_NAME.match(p) for p in positional)


class Walk:
    def __init__(self, reader, words, containers, cwd):
        self.reader = reader
        self.words = words
        self.containers = containers
        self.env = {}
        self.cwd = cwd
        self.folder = os.path.normpath(cwd)
        self.written = {}
        self.scripts = {}
        self.changes = 0
        self.in_a_script = False
        self.a_shell_may_be_handed_a_run = False
        self.piped_in = None
        self.output = None
        self.stopped = CANNOT_FOLLOW
        self.any_file_may_have_changed = False
        self.a_program_ran = False
        self.said = []
        self.just_said = []
        self.something_said_reaches_out = False
        self.read = []
        self.something_read_reaches_out = False
        self.judged = {}
        self.asked_of = {}
        self.hands_no_client = {}
        self.scripts_handed_text = set()
        self.whole_command = None
        self.steps = 0
        self.verdicts = {}
        self.disk = Disk()

    def reaches(self, text):
        if text not in self.judged:
            self.judged[text] = reaches_out(text)
        return self.judged[text]

    def note(self, run, why):
        self.verdicts[run] = worse(self.verdicts.get(run), why)

    def path(self, name):
        if len(name) > LONGEST_PATH:
            return None
        if os.path.isabs(name):
            return os.path.realpath(name)
        return None if self.folder is None else os.path.realpath(os.path.join(self.folder, name))

    def moved_to(self, name):
        if self.folder is None and not os.path.isabs(name) or len(name) > LONGEST_PATH:
            return None
        joined = os.path.join(self.folder or "/", name)
        by_name, by_link = os.path.normpath(joined), os.path.realpath(joined)
        return by_name if os.path.isdir(by_link) and os.path.realpath(by_name) == by_link else None

    def tree(self, text):
        marked = with_groups_marked(text, self.words, self.cwd)
        return None if marked is None else self.reader.tree(marked)

    def run(self, nodes):
        before, group = None, None
        for node in nodes:
            self.steps += 1
            if self.steps > MAX_STEPS:
                return False
            if group is not None or node[0] == "cmd" and node[1] in (GROUP_OPENS, GROUP_CLOSES):
                if node[0] != "cmd" or node[3] is not None or node[4]:
                    return False
                if node[1] == GROUP_OPENS:
                    if group is not None or node[2] not in ENDS_A_LINE:
                        return False
                    group = []
                elif group is None:
                    return False
                elif node[1] == GROUP_CLOSES:
                    self.piped_in = together(group) if node[2] == "|" else None
                    group, before = None, node[2]
                elif node[2] not in ENDS_A_LINE or not self.command(node, conditional=False) or self.output is None:
                    return False
                else:
                    group.append(self.output)
                continue
            if node[0] == "for":
                if before in ("&&", "||") or not self.loop(node):
                    return False
                before = "||"
                continue
            if not self.command(node, conditional=before in ("&&", "||")):
                return False
            self.piped_in = self.output if node[2] == "|" else None
            before = node[2]
        return group is None

    def may_set(self, name):
        return not a_program_reads(name) and (IN_CAPITALS.match(name) is not None or self.reader.name_ok(name))

    def loop(self, node):
        text = self.reader.expand(node[1], self.env)
        try:
            words = self.words.shell_split(text) if text is not None else []
        except ValueError:
            return False
        if len(words) < 3 or words[0] != "for" or words[2] != "in" or not self.may_set(words[1]):
            return False
        for value in words[3:]:
            self.env[words[1]] = value
            if not self.run(node[2]):
                return False
        return True

    def command(self, node, conditional):
        _, raw, how, heredoc, piped = node
        handed, self.output = self.piped_in, None
        in_pipeline = piped or how == "|"
        if FUNCTION.match(raw) or SETS_A_VARIABLE.search(raw):
            return False
        if ARITHMETIC.match(raw):
            names = NAME_IN_ARITHMETIC.findall(raw)
            for name in names:
                self.env.pop(name, None)
            return not any(a_program_reads(name) for name in names)
        self.note_words_a_shell_may_run(raw, heredoc)
        text = self.reader.expand(raw, self.env)
        self.said.extend(self.just_said)
        self.just_said = [raw if text is None else text] + ([heredoc[2]] if heredoc is not None else [])
        if text is None:
            return self.command_in_part(raw, in_pipeline)
        redirects = []
        try:
            words = self.words.shell_split(self.reader.strip_redirects(text, redirects))
            redirects = [(op, self.words.shell_split(target)) for op, target in redirects]
        except ValueError:
            return False
        if any(len(target) != 1 for _, target in redirects):
            return False
        redirects = [(op, target[0]) for op, target in redirects]
        words = without_a_password(words)[0]
        if not words:
            self.note_files(words, redirects, heredoc, piped)
            return True
        if in_pipeline and self.sets_the_shell(words) or not self.shell_stays_known(
                words, conditional, uses_a_value="$" in raw):
            return False
        followed = self.follows_its_script(words, redirects, heredoc, piped)
        if followed is False or followed is None and self.a_shell_may_be_handed_a_run and self.hands_a_shell_lines(
                words, redirects, heredoc, piped):
            return False
        stayed_inside = bool(followed)
        if "psql" in words and words[0] == "docker":
            why = self.why_not_throwaway(words, redirects, heredoc, piped, handed)
            self.note(raw.strip(), why)
            stayed_inside = not asks(why)
        self.output = self.printed(text, words, redirects, heredoc)
        self.note_files(words, redirects, heredoc, piped, stayed_inside,
                        self.filtered(text, words, redirects, heredoc, piped, handed))
        return True

    def filter_reads(self, words):
        program, at = words[0], 1
        scripts = None if program in FILTER_OWN_WORD else []
        while at < len(words) and words[at].startswith("-"):
            word = words[at]
            if word in FILTER_VALUED.get(program, ()):
                if at + 1 >= len(words):
                    return None
                if word == "-e":
                    scripts = (scripts or []) + [words[at + 1]]
                at += 2
            elif FILTER_FLAGS[program].match(word):
                at += 1
            else:
                return None
        rest = words[at:]
        if any(word.startswith("-") for word in rest):
            return None
        if program == "tr":
            return (rest, []) if 1 <= len(rest) <= 2 else None
        if scripts is None:
            if not rest:
                return None
            scripts, rest = rest[:1], rest[1:]
        if program == "sed" and not all(sed_only_edits_its_lines(script) for script in scripts):
            return None
        return scripts, rest

    def filtered(self, text, words, redirects, heredoc, piped, handed):
        if words[0] not in FILTER_FLAGS or heredoc is not None or SHELL_AND_SPLITTER_DIFFER.search(text):
            return None
        kept = [target for op, target in redirects if op in (">", ">|", ">>")]
        given = [target for op, target in redirects if reads_a_file(op, target)]
        if len(kept) != 1 or len(kept) + len(given) != len(redirects):
            return None
        read = self.filter_reads(words)
        if read is None:
            return None
        files = read[1] + given
        if piped:
            if files or handed is None or handed[0] is None:
                return None
            return list(handed[0]) + [text]
        if not files or len(given) > 1 or given and read[1] or not all(self.is_known_file(name) for name in files):
            return None
        held = [self.file_texts(name) for name in files]
        if any(texts is None for texts in held):
            return None
        return [reading for texts in held for reading in texts] + [text]

    def note_words_a_shell_may_run(self, raw, heredoc):
        held = [heredoc[2]] if heredoc is not None else []
        if raw.split(None, 1)[0] in HANDS_OVER_ITS_WORDS or "<<<" in raw:
            held.append(raw)
        if any(CONTAINER_PROGRAM.search(text) for text in held):
            self.a_shell_may_be_handed_a_run = True

    def hands_a_shell_lines(self, words, redirects, heredoc, piped):
        return (self.a_shell_is_given_lines(words, redirects, heredoc, piped) or self.is_written_here(words[0])
                or self.names_one_of(words, SHELLS) and any(self.is_written_here(word) for word in words))

    def script_written_here(self, words, redirects, heredoc, piped):
        if (self.in_a_script or piped or heredoc is not None or len(words) < 2 or words[0] not in SHELLS
                or words[1].startswith("-")
                or not all(writes_a_file(op, target) or DESCRIPTOR.match(op) for op, target in redirects)):
            return None
        path = self.path(words[1])
        key = None if path is None else same_file_key(path)
        written, clock = self.scripts.get(key, (None, None))
        if written is None or clock != self.changes or self.written.get(key) != [written]:
            return None
        try:
            if os.path.lexists(path) and os.stat(path).st_nlink > 1:
                return None
        except OSError:
            return None
        readings = self.file_texts(words[1])
        return None if readings is None else (written, list(dict.fromkeys(readings)))

    def follows_its_script(self, words, redirects, heredoc, piped):
        found = self.script_written_here(words, redirects, heredoc, piped)
        if found is None:
            return None
        written, readings = found
        trees = [self.tree(text) for text in readings]
        if any(tree is None for tree in trees):
            return None
        outside = self.env, self.folder
        self.in_a_script = True
        try:
            for text, tree in zip(readings, trees):
                self.env, self.folder, before = {}, outside[1], dict(self.verdicts)
                if not self.run(tree):
                    return False
                if text != written and any(asks(why) and before.get(run) != why
                                           for run, why in self.verdicts.items()):
                    self.stopped = SCRIPT_ON_DISK
                    return False
        finally:
            self.env, self.folder = outside
            self.in_a_script = False
        return True

    def printed(self, text, words, redirects, heredoc):
        program, given = words[0], words[1:]
        if program not in FEEDERS:
            return None
        if redirects or heredoc is not None or not FEEDER_WORDS.match(text):
            return None, program == "cat"
        if program == "cat":
            if not given or any(word.startswith("-") for word in given):
                return None, True
            return together([(self.file_texts(word), True) for word in given])
        if program == "echo":
            if given and ECHO_OPTION.match(given[0]) or any(ECHO_PRINTS_ANOTHER_WAY.search(word) for word in given):
                return None, False
            return [" ".join(given) + "\n"], False
        if not given or given[0].startswith("-"):
            return None, False
        pieces, values = PRINTF_PIECE.findall(given[0]), given[1:]
        slots = pieces.count("%s")
        if "".join(pieces) != given[0] or values and not slots:
            return None, False
        rounds, value = max(1, -(-len(values) // slots)) if slots else 1, iter(values)
        return ["".join(next(value, "") if piece == "%s" else PRINTF_PRINTS.get(piece, piece)
                        for _ in range(rounds) for piece in pieces)], False

    def sets_the_shell(self, words):
        return words[0] in ("cd", "set") or all(self.words.ASSIGNMENT.match(w) for w in words)

    def filled_where_settled(self, raw):
        if "$" not in raw or not self.env:
            return raw
        filled, at = [], 0
        for found in WORD_AS_WRITTEN.finditer(raw):
            settled = self.reader.expand(found.group(), self.env) if "$" in found.group() else None
            filled.append(raw[at:found.start()] + (found.group() if settled is None else settled))
            at = found.end()
        return "".join(filled) + raw[at:]

    def command_in_part(self, raw, in_pipeline):
        filled = self.filled_where_settled(raw)
        if filled != raw:
            self.just_said.append(filled)
        try:
            redirects = []
            stripped = self.reader.strip_redirects(filled, redirects)
            words, stripped = without_a_password(self.words.shell_split(stripped), stripped)
        except ValueError:
            return False
        if not words or in_pipeline and self.sets_the_shell(words):
            return False
        if self.a_shell_may_be_handed_a_run and (self.names_one_of(words, SHELLS) or self.is_written_here(words[0])):
            return False
        if words[0] in FEEDERS:
            self.output = None, words[0] == "cat"
        if self.words.ASSIGNMENT.match(words[0]):
            name = words[0].partition("=")[0]
            if len(words) > 1 or not self.may_set(name):
                return False
            self.env.pop(name, None)
            return True
        if words[0] == "cd":
            self.folder = None
            return True
        if not PLAIN_PROGRAM.match(words[0]) or not self.shell_stays_known(words, True):
            return False
        stayed_inside = False
        if "psql" in words and words[0] == "docker":
            why = self.why_not_in_part(words, stripped)
            for op, target in redirects:
                if reads_a_file(op, target):
                    self.file_texts(target)
            if not asks(why):
                why = self.something_seen_reaches_out() or why
            self.note(raw.strip(), why)
            stayed_inside = not asks(why)
        if not (stayed_inside or self.only_reads(words)) or any(
                writes_a_file(op, target) and target.strip() != "/dev/null" for op, target in redirects):
            self.any_file_may_have_changed = True
            self.changes += 1
        return True

    def rest_of_the_command_asks(self, command):
        if command not in self.asked_of:
            folder, self.folder = self.folder, os.path.normpath(self.cwd)
            try:
                self.scripts_handed_text = set()
                self.asked_of[command] = self.hands_a_program_text(command) or self.a_named_file_reaches_out(command)
            except TooMuchToRead:
                self.asked_of[command] = TOO_MUCH_TO_READ
            except Exception:
                self.asked_of[command] = SEEN_REACHES_OUT
            finally:
                self.folder = folder
        return self.asked_of[command]

    def on_disk(self, path):
        if path not in self.disk.seen:
            text = None
            try:
                about = os.stat(path)
                if stat.S_ISREG(about.st_mode):
                    with open(path, "rb") as f:
                        head = f.read(HEAD_OF_A_FILE)
                        if b"\0" not in head:
                            self.disk.left -= about.st_size
                            if self.disk.left < 0:
                                raise TooMuchToRead()
                            text = (head + f.read(max(0, about.st_size - len(head)))).decode("utf-8", "replace")
            except OSError:
                text = None
            self.disk.seen[path] = text
        return self.disk.seen[path]

    def whole_on_disk(self, path):
        self.on_disk(path)
        if path not in self.disk.whole:
            self.disk.whole[path] = self.reader.read_file("/", path, ())[0]
        return self.disk.whole[path]

    def value_of(self, name, values):
        if name in values:
            return values[name]
        if name == "PWD":
            return [self.folder] if self.folder else []
        return [os.environ["HOME"]] if name == "HOME" and os.environ.get("HOME") else []

    def ways_to_read(self, word, values):
        ways, at, quote = [[]], 0, ""
        if word[:1] == "~" and word[1:2] in ("", "/"):
            ways, at = [[(home, False)] for home in self.value_of("HOME", values)], 1
        picks = [{} for _ in ways]
        while at < len(word) and ways:
            here = word[at]
            if quote == "'":
                end = word.find("'", at)
                if end < 0:
                    return []
                at, quote = self.added(ways, word[at:end], False, end + 1), ""
            elif here == "\\" and at + 1 < len(word):
                kept = quote and word[at + 1] not in KEPT_IN_DOUBLE_QUOTES
                at = self.added(ways, "\\" if kept else word[at + 1], False, at + (1 if kept else 2))
            elif here == "'" and not quote or here == '"':
                quote, at = "" if quote else here, at + 1
            elif here == "`":
                return []
            elif here == "$":
                named = NAME_IN_A_WORD.match(word, at)
                name = (named.group(1) or named.group(2)) if named else None
                held = self.value_of(name, values) if named else []
                both = [(way + [(value, False)], {**picked, name: value}) for way, picked in zip(ways, picks)
                        for value in ([picked[name]] if name in picked else held)]
                ways, picks = [way for way, _ in both], [picked for _, picked in both]
                if len(ways) > WAYS_TO_READ_A_NAME:
                    raise TooMuchToRead()
                at = named.end() if named else at
            else:
                at = self.added(ways, here, not quote, at + 1)
        return [] if quote else ways

    def added(self, ways, text, plain, then):
        for way in ways:
            way.append((text, plain))
        return then

    def listed(self, folder):
        try:
            with os.scandir(folder) as entries:
                for entry in entries:
                    self.disk.entries -= 1
                    if self.disk.entries < 0:
                        raise TooMuchToRead()
                    yield entry
        except OSError:
            return

    def matching(self, way):
        pattern = "".join(text if plain else glob.escape(text) for text, plain in way)
        base = "/" if pattern.startswith("/") else self.folder
        if base is None:
            return []
        if (base, pattern) not in self.disk.matched:
            self.disk.matched[base, pattern] = self.found_by(base, pattern.lstrip("/"))
        return self.disk.matched[base, pattern]

    def found_by(self, base, pattern):
        found = [base]
        for part in pattern.split("/"):
            if part == "**":
                found = [os.path.join(folder, *under) for folder in found for under in self.folders_under(folder)]
            elif glob.has_magic(part):
                found = [entry.path for folder in found for entry in self.listed(folder)
                         if fnmatch.fnmatchcase(entry.name, part) and (part[:1] == "." or entry.name[:1] != ".")]
            else:
                found = [os.path.join(folder, part) for folder in found]
            if len(found) > FOLDER_ENTRIES_LISTED:
                raise TooMuchToRead()
        return found

    def folders_under(self, folder):
        under, waiting = [()], [()]
        while waiting:
            at = waiting.pop()
            for entry in self.listed(os.path.join(folder, *at)):
                if entry.name[:1] != "." and entry.is_dir(follow_symlinks=False):
                    under.append(at + (entry.name,))
                    waiting.append(at + (entry.name,))
        return under

    def names(self, word, values):
        found = []
        if len(word) > LONGEST_WORD_READ:
            return found
        reads = self.ways_to_read(word, values) if READ_BY_THE_SHELL.search(word) else [[(word, False)]]
        if sum(map(ways_over_braces, reads)) > WAYS_TO_READ_A_NAME:
            raise TooMuchToRead()
        for read in reads:
            for way in spread_over_braces(read):
                if any(plain and text in "*?[" for text, plain in way):
                    found.extend(self.matching(way))
                else:
                    found.append("".join(text for text, _ in way))
        return [name for name in dict.fromkeys(found) if name and len(name) <= LONGEST_NAME and name[:1] != "-"]

    def code_run_by(self, written, however_started=False):
        at = 0
        while at < len(written) and (written[at] in self.words.RESERVED or self.words.ASSIGNMENT.match(written[at])):
            at += 1
        said = ["".join(self.words.shell_split(word)) for word in written[at:]]
        if however_started:
            past = past_what_starts_it(said, self.words.RUNNERS, self.words.POSITIONALS)
            at, said = at + past, said[past:]
        runs = code_it_runs(said)
        if runs is None and however_started:
            runs = runs_past_its_options(said)
        if runs is None:
            return None
        where = [at + one for one in runs[1]] if runs[0] == "scripts" else at + runs[1]
        filled_in = any(filled_in_as_it_runs(word) for word in written[at:])
        many = runs[0] == "scripts"
        loaded, own = runs[2:] if many else (runs[2] if len(runs) > 2 else [], runs)
        own = own and (own[0], at + own[1], " ".join(said[own[1] if many else 1:]))
        return runs[0], " ".join(said[1:]), where, filled_in, loaded, own

    def texts_handed(self, command, deep=0):
        heredocs, parts, spans = [], [], []
        try:
            read = self.words.commands(command, self.cwd, heredocs=heredocs, parts=parts, spans=spans)
        except Exception:
            read = None
        if read is None or len(read) != len(parts) or len(heredocs) != len(spans):
            return {}
        body_at, handed = {span[0]: k for k, span in enumerate(spans)}, {}
        for at, gap, before in in_the_order_written(command, parts):
            held = [heredocs[body_at[opener[0]]] if opener[0] in body_at else None for opener in parts[at]["openers"]]
            texts = []
            if held:
                readable = all(one and (one[0] or not FILLED_IN_A_HEREDOC.search(one[2])) for one in held)
                texts.append("\n".join(one[2] for one in held) if readable else None)
                for one in held if readable and deep < SCRIPTS_WRITTEN_DEEP else []:
                    for inner, inner_texts in self.texts_handed(one[2], deep + 1).items():
                        handed.setdefault(inner, []).extend(inner_texts)
            texts.extend(None if filled_in_as_it_runs(target) else target
                         for op, target in self.words_of(read[at][1])[2] if op == "<<<")
            if AROUND_A_PIPE.sub("", gap) in PIPES and ")" not in gap and self.prints_its_words(read[before][1]):
                texts.append(self.printed_as_written(read[before][1]))
            if texts:
                handed.setdefault(read[at][1], []).extend(texts)
        return handed

    def text_it_writes(self, text, words, handed):
        at = 0
        while at < len(words) and self.words.ASSIGNMENT.match(words[at]):
            at += 1
        program = os.path.basename("".join(self.words.shell_split(words[at]))) if at < len(words) else ""
        if program in HANDS_OVER_ITS_WORDS:
            return [self.printed_as_written(text)]
        if program in WRITES_ITS_INPUT_TO_A_FILE and (program == "tee" or words[at + 1:] in ([], ["-"])):
            return handed.get(text, [])
        return []

    def code_handed_text_asks(self, code):
        if self.names_a_client_or_docker(code):
            return HANDS_TEXT_TO_CODE_NAMING_A_CLIENT
        return HANDS_TEXT_TO_CODE_THAT_RUNS_IT if RUNS_WHAT_IT_IS_HANDED.search(code) else None

    def names_files_to_no_client(self, command):
        parts = []
        read = self.words.commands(command, self.cwd, parts=parts)
        order = sorted(range(len(parts)), key=lambda i: parts[i]["start"])
        named, handed_on, blocks = set(), set(), []
        for nth, at in enumerate(order):
            text = read[at][1]
            _, words, redirects = self.words_of(text)
            after = command[parts[at]["end"]:parts[order[nth + 1]]["start"]] if nth + 1 < len(order) else ""
            while words and words[0] in LEADS_INTO_A_COMMAND:
                words = words[1:]
            first, since = words[0] if words else "", nth
            if first in ENDS_A_BLOCK:
                since = blocks.pop() if blocks else 0
            if first in OPENS_A_BLOCK:
                blocks.append(nth)
            if GOES_INTO_A_PIPE.search(after) or any(
                    writes_a_file(op, target) and target != KEEPS_NOTHING for op, target in redirects):
                handed_on.update(read[order[k]][1] for k in range(since, nth + 1))
            if len(parts[at]["scope"]) > 1 or writes_a_copy_of_its_file(words) or any(
                    os.path.basename(word) in HANDS_A_FILE_ON for word in words):
                handed_on.add(text)
            named.add(text)
        return named - handed_on

    def psql_may_read(self, path, text, command):
        if os.path.splitext(path)[1].lower() not in NOT_READ_BY_PSQL:
            return True
        return not self.hands_its_files_to_no_client(text, command)

    def hands_its_files_to_no_client(self, text, command):
        if command not in self.hands_no_client:
            self.hands_no_client[command] = self.names_files_to_no_client(command)
        return text in self.hands_no_client[command]

    def a_named_file_reaches_out(self, command):
        files, settled, values, scripts_read = set(), set(), {}, set()
        handed, wrote, ran, folders, moving = None, {}, [], {}, None
        for where, text, _, _, _ in self.words.every_command(command, self.cwd):
            if moving is not None and where == moving[0]:
                self.folder = moving[1]
            elif where in folders:
                self.folder = folders[where]
            folders[where], moving = self.folder, None
            redirects = []
            stripped = self.reader.strip_redirects(self.words.bare(text), redirects)
            words = WORD_AS_WRITTEN.findall(stripped)
            while words and words[0] in self.words.RESERVED:
                words.pop(0)
            runs = self.code_run_by(words, however_started=True)
            kind = None if runs is None else runs[0]
            own, runs_at, code = runs[5] if runs and runs[5] else (None, None, "")
            if own == "code" and self.names_a_client_to_run(code):
                return RUNS_CODE_NAMING_A_CLIENT
            scripts = [runs[2]] if kind == "script" else runs[2] if kind == "scripts" else []
            outputs = [target for op, target in redirects if writes_a_file(op, target)]
            led = [word for at, word in enumerate(words) if not all(map(self.words.ASSIGNMENT.match, words[:at + 1]))]
            if led and os.path.basename(led[0]) == "tee":
                outputs.extend(word for word in led[1:] if word[:1] != "-")
            if outputs:
                handed = self.texts_handed(command) if handed is None else handed
                texts = self.text_it_writes(text, words, handed)
                for target in outputs:
                    for name in self.names(target, values):
                        if self.path(name) is not None:
                            wrote.setdefault(same_file_key(self.path(name)), []).extend(texts)
            if words[:1] == ["cd"]:
                to, target = cd_folders(words), self.words.cd_target(text)
                went = self.names(to[0], values) if len(to) == 1 else []
                moving = (None if target is None else self.words.moved(where, None, target)[0],
                          self.moved_to(went[0]) if len(went) == 1 else None)
            if words[:1] == ["for"] and words[2:3] == ["in"] and SHELL_NAME.match(words[1]):
                values[words[1]] = [name for word in words[3:] for name in self.names(word, values)]
            sent = [target for op, target in redirects if reads_a_file(op, target) and target != KEEPS_NOTHING]
            reads_its_script = kind == "scripts" and not scripts
            sent_asks = self.sent_to_its_input_asks(stripped, sent, values) if sent and not reads_its_script else None
            named = [(target, True, reads_its_script) for op, target in redirects if reads_a_file(op, target)]
            if own == "module":
                module = "".join(self.words.shell_split(words[runs_at]))
                module = (PYTHON_RUNS_A_MODULE.fullmatch(module).group(1) if module[:1] == "-" else module).replace(".", "/")
                named.extend((name, False, LOADED_FIRST) for name in (module + ".py", module + "/__main__.py"))
            named.extend((name, False, LOADED_FIRST) for name in (runs[4] if runs else []))
            ran_one = False
            only_lists = bool(led) and os.path.basename(led[0]) in ONLY_LISTS_OR_COUNTS and (
                self.hands_its_files_to_no_client(text, command))
            for at, word in enumerate([] if only_lists else words):
                sets = SETS_A_NAME.match(word)
                if sets:
                    values[sets.group(1)] = list(dict.fromkeys(
                        values.get(sets.group(1), []) + self.names(sets.group(2), values)))
                named.append((word, at > 0 and words[at - 1] in OPTION_FOR_A_FILE, at in scripts))
                if "=" in word:
                    named.append((word.partition("=")[2], True, False))
                if word[:1] == "-" and word[1:2] != "-":
                    named.append((word[2:], True, False))
            for written, handed_to_a_client, as_a_script in named:
                run_as_a_script = as_a_script == LOADED_FIRST or bool(as_a_script) and not ran_one
                for name in self.names(written, values):
                    path = self.path(name)
                    if path is not None and run_as_a_script:
                        ran.append((written, path))
                    if path is None or path in settled and not run_as_a_script or not os.path.isfile(path):
                        continue
                    ran_one = ran_one or run_as_a_script and as_a_script is True and kind == "scripts"
                    files.add(path)
                    if len(files) > FILES_READ_UNFOLLOWED:
                        return TOO_MANY_FILES
                    read = self.on_disk(path)
                    read = self.whole_on_disk(path) if read is None else read
                    held = read or ""
                    if not self.reaches(held):
                        settled.add(path)
                    elif handed_to_a_client or reaches_out(held, False) or self.psql_may_read(path, text, command):
                        return SEEN_REACHES_OUT
                    if run_as_a_script and read is not None:
                        why = self.script_asks(written, held)
                        if why:
                            return why
                        scripts_read.add(written)
            if sent_asks:
                return sent_asks
        for written, path in ran:
            for held in wrote.get(same_file_key(path), []):
                why = RUNS_CODE_IT_WRITES_UNREAD if held is None else self.script_asks(written, held)
                if why:
                    return why
                scripts_read.add(written)
        return HANDS_A_PROGRAM if self.scripts_handed_text - scripts_read else None

    def sent_to_its_input_asks(self, stripped, sent, values):
        try:
            words = self.words.shell_split(stripped)
        except ValueError:
            return HANDS_A_PROGRAM
        while words and (words[0] in self.words.RESERVED or words[0] in LEADS_INTO_A_COMMAND
                         or self.words.ASSIGNMENT.match(words[0])):
            words = words[1:]
        if not words or words[0] in ENDS_A_BLOCK or words[0] in NOT_A_PROGRAM or self.only_takes_in_text(words, stripped):
            return None
        texts = [self.sent_from(name) for target in sent for name in self.names(target, values) or [None]]
        if any(text is None or self.names_a_client_or_docker(text) for text in texts):
            return self.handed_text_asks(stripped, 0)
        return None

    def sent_from(self, name):
        path = None if name is None else self.path(name)
        if path is None or not os.path.isfile(path):
            return None
        read = self.on_disk(path)
        return self.whole_on_disk(path) if read is None else read

    def script_asks(self, written, held):
        why = self.code_handed_text_asks(held) if written in self.scripts_handed_text else None
        return why or (RUNS_CODE_NAMING_A_CLIENT if self.names_a_client_to_run(held) else None)

    def names_a_client_to_run(self, text):
        return any(text[found.end():found.end() + 1] != "/" or text[max(found.start() - 1, 0):found.start()] == "@"
                   for found in self.reader.clients.finditer(text))

    def names_a_client_or_docker(self, text):
        return bool(self.reader.clients.search(text) or CONTAINER_PROGRAM.search(text))

    def only_takes_in_text(self, words, stripped):
        program = os.path.basename(words[0])
        if words[0] == "docker" and "psql" in words:
            return True
        if program == "sed":
            return self.filter_reads(["sed"] + [word for word in words[1:] if word != "-"]) is not None
        if program == "xargs":
            return xargs_only_reads_or_prints(words)
        if program in AWK:
            return awk_only_takes_in_text(words, WORD_AS_WRITTEN.findall(stripped)[-len(words):])
        return program in ONLY_TAKES_IN_TEXT

    def handed_text_asks(self, stripped, deep):
        written = WORD_AS_WRITTEN.findall(stripped)
        runs = None if deep else self.code_run_by(written)
        if runs is None or runs[0] == "code" and runs[3] or any(
                word.startswith(READS_ITS_INPUT_AS_CODE) for word in written[:runs[2]]):
            return HANDS_A_PROGRAM
        if runs[0] == "code":
            return self.code_handed_text_asks(runs[1])
        self.scripts_handed_text.add(written[runs[2]])
        return None

    def words_of(self, text):
        redirects = []
        try:
            stripped = self.reader.strip_redirects(self.words.bare(text), redirects)
            return stripped, self.words.shell_split(stripped), redirects
        except ValueError:
            return "", None, redirects

    def prints_its_words(self, text):
        stripped, words, _ = self.words_of(text)
        while words and (words[0] in self.words.RESERVED or self.words.ASSIGNMENT.match(words[0])):
            words = words[1:]
        return stripped if words and os.path.basename(words[0]) in HANDS_OVER_ITS_WORDS else None

    def printed_as_written(self, text):
        stripped = self.prints_its_words(text)
        return None if stripped is None or filled_in_as_it_runs(stripped) else stripped

    def hands_a_program_text(self, command, deep=0):
        if "<<" not in command and "|" not in command:
            return None
        heredocs, parts, spans = [], [], []
        try:
            read = self.words.commands(command, self.cwd, heredocs=heredocs, parts=parts, spans=spans)
        except Exception:
            read = None
        if read is None or len(read) != len(parts) or len(heredocs) != len(spans):
            return CANNOT_TELL_WHAT_IS_HANDED if not deep or self.names_a_client_or_docker(command) else None
        body_at = {span[0]: k for k, span in enumerate(spans)}
        fed = []
        for at, gap, before in in_the_order_written(command, parts):
            part, scope = parts[at], tuple(parts[at]["scope"])
            fed = [feed for feed in fed if feed[0] is None or scope[:len(feed[0])] == feed[0]]
            piped = AROUND_A_PIPE.sub("", gap) in PIPES
            if not (piped or fed or part["openers"] or "<<<" in read[at][1]):
                continue
            stripped, words, redirects = self.words_of(read[at][1])
            led = list(words) if words is not None else read[at][1].split()
            while led and led[0] in LEADS_INTO_A_COMMAND:
                led.pop(0)
            first = led[0] if led else ""
            source = None if ")" in gap or not piped else self.printed_as_written(read[before][1])
            handed = [source] if piped else [feed[2] for feed in fed]
            for opener in part["openers"]:
                held = heredocs[body_at[opener[0]]] if opener[0] in body_at else None
                handed.append(held[2] if held and (held[0] or not FILLED_IN_A_HEREDOC.search(held[2])) else None)
            handed.extend(None if filled_in_as_it_runs(target) else target for op, target in redirects if op == "<<<")
            for feed in fed:
                if feed[0] is None:
                    feed[1] += (first in OPENS_A_BLOCK) - (first in ENDS_A_BLOCK)
            fed = [feed for feed in fed if feed[0] is not None or feed[1] > 0]
            if piped and first in OPENS_A_BLOCK:
                fed.append([None, 1, source])
            if piped and "(" in gap:
                fed.append([scope, 0, source])
            while words and (words[0] in self.words.RESERVED or self.words.ASSIGNMENT.match(words[0])):
                words = words[1:]
            if words is None:
                if handed:
                    return HANDS_A_PROGRAM
                continue
            if not words or first in ENDS_A_BLOCK or words[0] in NOT_A_PROGRAM:
                continue
            if not self.only_takes_in_text(words, stripped):
                if any(text is None or self.names_a_client_or_docker(text) for text in handed):
                    why = self.handed_text_asks(stripped, deep)
                    if why:
                        return why
            elif deep < SCRIPTS_WRITTEN_DEEP and (os.path.basename(words[0]) == "tee" or any(
                    writes_a_file(op, target) for op, target in redirects)):
                for opener in part["openers"]:
                    why = opener[0] in body_at and self.hands_a_program_text(heredocs[body_at[opener[0]]][2], deep + 1)
                    if why:
                        return why
        return None

    def runs_what_was_just_written(self, words, before, stopped, nested):
        if before is None or nested or len(words) < 2 or words[0] not in SHELLS:
            return False
        wrote, outputs = before
        if (wrote != ["cat"] or len(outputs) != 2 or [t for op, t in outputs if op in (">", ">|")] != [words[1]]
                or not any(op in ("<<", "<<-") and target[:1] in ("'", '"', "\\") for op, target in outputs)):
            return False
        path = self.path(words[1])
        held = self.reader.read_file("/", path, ())[0] if path is not None and os.path.lexists(path) else None
        return held is None or self.unfollowed(held, stopped, nested=True)[1] == NOT_PLAIN

    def unfollowed(self, command, stopped, nested=False):
        try:
            records = self.words.every_command(command, self.cwd)
        except Exception:
            return {}, stopped
        runs, written_here, before = {}, {}, None
        for _, text, wrapper, why, depth in records:
            if why and self.words.script_file(why) is None:
                return {}, stopped
            redirects = []
            try:
                stripped = self.reader.strip_redirects(self.words.bare(text), redirects)
                words = self.words.shell_split(stripped)
            except ValueError:
                return {}, stopped
            while words and words[0] in self.words.RESERVED:
                words.pop(0)
            words, stripped = without_a_password(past_ifs_set_for_read(words), stripped)
            if wrapper:
                written_here[depth + 1] = not why or self.runs_what_was_just_written(words, before, stopped, nested)
            before = words, redirects
            if not words or words in CLOSES_A_BLOCK or words[0] in LEAVES_A_LOOP and all(w.isdigit() for w in words[1:]):
                continue
            if words[0] in BINDS_NAMES:
                names = [w for w in words[1:BINDS_NAMES[words[0]]] if w != "-r"]
                if not (names or words[0] == "read") or not all(
                        SHELL_NAME.match(w) and self.may_set(w) for w in names):
                    return {}, stopped
                continue
            if FUNCTION.match(text) or FUNCTION.match(" ".join(words)) or SETS_A_VARIABLE.search(text):
                return {}, stopped
            if words[0] != "[[" and not (
                    (self.words.ASSIGNMENT.match(words[0]) or PLAIN_PROGRAM.match(words[0]))
                    and self.shell_stays_known(words, False)):
                return {}, stopped
            if words[0] == "docker" and "psql" in words:
                if not all(written_here.get(inside, True) for inside in range(1, depth + 1)):
                    return {}, stopped
                why = self.why_not_in_part(words, stripped)
                if asks(why):
                    return {}, why
                runs[LOOP_BODY.sub("", text.strip())] = why
        seen = SEEN_REACHES_OUT if self.reaches(command) else self.rest_of_the_command_asks(command)
        return ({}, seen) if seen else (runs, NOT_PLAIN)

    def why_not_in_part(self, words, stripped):
        found = psql_in_container(words)
        if found is None or may_be_several_words(stripped, self.words):
            return NOT_READABLE
        read = psql_options(found[1], self.reader.psql)
        if read is None or not stays_inside(*read):
            return NAMES_ANOTHER_HOST
        return LET_THROUGH if self.containers.throwaway(found[0]) else NOT_LOCAL

    def shell_stays_known(self, words, conditional, uses_a_value=False):
        if self.words.ASSIGNMENT.match(words[0]):
            program = next((i for i, w in enumerate(words) if not self.words.ASSIGNMENT.match(w)), None)
            if program is not None:
                return not self.names_docker(words) and self.shell_stays_known(words[program:], conditional)
            for word in words:
                name, _, value = word.partition("=")
                if not self.may_set(name):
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

    def note_files(self, words, redirects, heredoc, piped, stayed_inside=False, filtered=None):
        outputs = [target for op, target in redirects if writes_a_file(op, target)]
        texts = None
        if words == ["cat"] and heredoc is not None and len(redirects) == 2 and [
                op for op, _ in redirects if op in (">", ">|")]:
            texts = self.heredoc_text(heredoc)
        for target in outputs:
            path = None if target.startswith("!") else self.path(target)
            if path is None:
                self.any_file_may_have_changed = True
                self.changes += 1
            elif path != "/dev/null" and filtered is not None:
                self.written.setdefault(same_file_key(path), []).extend(filtered)
            elif path != "/dev/null":
                self.written.setdefault(same_file_key(path), []).append(texts)
                if texts is not None and heredoc[0]:
                    self.scripts[same_file_key(path)] = texts, self.changes
        if words and not stayed_inside and not self.only_reads(words):
            self.note_program(words, redirects, heredoc, piped)

    def names_one_of(self, words, programs):
        return any(os.path.basename(w) in programs for w in words)

    def a_shell_is_given_lines(self, words, redirects, heredoc, piped):
        at = next((i for i, w in enumerate(words) if os.path.basename(w) in SHELLS), None)
        if at is None:
            return False
        a_script = at + 1 < len(words) and self.is_known_file(words[at + 1])
        return not a_script or piped or heredoc is not None or any(op == "<<<" for op, _ in redirects)

    def note_program(self, words, redirects, heredoc, piped):
        self.a_program_ran = True
        self.changes += 1
        if (self.names_one_of(words, FETCHES) or words[:2] == ["docker", "cp"]
                or self.names_one_of(words, {"git"}) and GIT_REPLACES_FILES & set(words)
                or self.a_shell_is_given_lines(words, redirects, heredoc, piped)):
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
        handed = [target for op, target in redirects if reads_a_file(op, target) and self.path(target) != "/dev/null"]
        for name in handed + [word for word in named if self.is_known_file(word)] + self.run_as_a_script(words[0]):
            texts = self.file_texts(name, os.path.splitext(name)[1].lower() not in NOT_READ_BY_PSQL)
            if texts is None or any(self.reaches(t) for t in texts):
                self.any_file_may_have_changed = True

    def run_as_a_script(self, name):
        path = self.path(name)
        if not self.is_known_file(name):
            return []
        if self.is_written_here(name):
            return [name]
        try:
            with open(path, "rb") as f:
                return [] if self.words.compiled(f.read(self.words.COMPILED_HEAD)) else [name]
        except OSError:
            return [name]

    def copied(self, words):
        at = next(i for i, w in enumerate(words) if os.path.basename(w) in COPIES)
        return [w for w in words[at + 1:] if not w.startswith("-")][:-1] or [""]

    def is_written_here(self, name):
        path = self.path(name)
        return path is not None and same_file_key(path) in self.written

    def is_known_file(self, name):
        path = self.path(name)
        return path is not None and (os.path.isfile(path) or self.is_written_here(name))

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

    def file_texts(self, name, read_by_psql=True):
        path = self.path(name)
        if path is None:
            return None
        texts = list(self.written.get(same_file_key(path), []))
        if not texts or os.path.lexists(path):
            texts.append(self.whole_on_disk(path))
            if texts[-1] is None and self.on_disk(path):
                self.read.append(self.on_disk(path))
        self.read.extend(t for t in texts if t is not None and read_by_psql)
        return None if self.any_file_may_have_changed or any(t is None for t in texts) else texts

    def something_seen_reaches_out(self):
        said, read, self.said, self.read = self.said, self.read, [], []
        self.something_said_reaches_out = self.something_said_reaches_out or any(self.reaches(t) for t in said)
        self.something_read_reaches_out = self.something_read_reaches_out or any(self.reaches(t) for t in read)
        if (self.something_said_reaches_out or self.something_read_reaches_out
                or any(self.reaches(t) for t in self.just_said)):
            return SEEN_REACHES_OUT
        return None if self.whole_command is None else self.rest_of_the_command_asks(self.whole_command)

    def an_earlier_step_reaches_out(self):
        if not self.a_program_ran:
            return False
        said, self.said = self.said, []
        self.something_said_reaches_out = self.something_said_reaches_out or any(self.reaches(t) for t in said)
        return self.something_said_reaches_out

    def input_texts(self, redirects, heredoc, handed):
        texts, inputs = [], 0 if handed is None else 1
        if handed is not None:
            if handed[0] is None:
                return None
            texts.extend(handed[0])
        for op, target in redirects:
            if not reads_a_file(op, target) and (writes_a_file(op, target) or DESCRIPTOR.match(op)):
                continue
            inputs += 1
            if reads_a_file(op, target):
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

    def why_not_throwaway(self, words, redirects, heredoc, piped, handed):
        found = psql_in_container(words)
        if found is None:
            return NAMES_ANOTHER_HOST
        container, args = found
        read = psql_options(args, self.reader.psql)
        if read is None or not stays_inside(*read):
            return NAMES_ANOTHER_HOST
        if not self.containers.throwaway(container):
            return NOT_LOCAL
        options = read[0]
        from_a_file = any(reads_a_file(op, target) for op, target in redirects) or bool(
            piped and handed is not None and handed[1])
        fed = self.input_texts(redirects, heredoc, handed if piped else None)
        needs_input = any(kind == "file" for _, kind, _ in options) or not any(
            kind == "stmt" for _, kind, _ in options)
        unread = (any(kind == "file" and value != "-" for _, kind, value in options) or piped and handed is None
                  or fed is None or needs_input and not fed or from_a_file and self.any_file_may_have_changed)
        if any(self.reaches(t) for t in fed or []) or any(self.reaches(value) for _, _, value in options):
            return STATEMENTS_REACH_OUT
        if from_a_file and self.an_earlier_step_reaches_out():
            return EARLIER_STEP
        if unread:
            return self.something_seen_reaches_out() or LET_THROUGH
        return None


def why_not_in_throwaway(command, reader, words, containers, cwd):
    if not cwd.startswith("/"):
        return {}, CANNOT_FOLLOW
    walk, flat = Walk(reader, words, containers, cwd), Walk(reader, words, containers, cwd)
    walk.whole_command, flat.disk = command, walk.disk
    try:
        tree = walk.tree(command)
        if tree is not None and walk.run(tree):
            return walk.verdicts, NOT_PLAIN
        return flat.unfollowed(command, walk.stopped)
    except TooMuchToRead:
        return {}, TOO_MUCH_TO_READ
