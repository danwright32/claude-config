"""The files a runner or a compiler runs without the command naming them as a script, for the Slack
drafts gate (claude-config#2844).

Before #2844 and #2869 three routes ran a file the gate never read:

  * A runner from the standard library or installed, handed a script or a module (python3 -m
    cProfile post.py, python3 -m unittest discover, pytest tests): the gate does not read a module
    from the standard library or installed, nor the files after it (py_module_run), so the script it
    runs was not read either. Each runner is now read by its own option table (py_runner): pdb,
    cProfile, profile and trace run one script or module, runpy one module, and unittest and pytest
    the test modules they collect, found as each collects them, with every local module those
    import. A runner the gate does not know stays as it was: whether json.tool or py_compile runs
    what it is handed is not something the gate can tell, and counting them all as running it
    refuses checking any file that names an endpoint.
  * A file a compiler writes and the same command then runs (tsc && node dist/x.js, esbuild
    src/x.ts --outdir=build && node build/x.js): read as it was on disk, or not at all where the build
    had not run yet. Each output is now read as the source it is built from (note_build, built_from),
    at the source's own place, so its imports resolve as the compiler resolves them. bun build is a
    compiler too: its entries were read as a script bun runs, and esbuild's --outfile= marked as a file
    it may write, so building code that names an endpoint was refused though nothing ran it, and a
    quiet --outfile= build was refused when run. Dan chose on 2026-11-12 (#2844) to read both only by
    what they build, where the same command runs it.
  * A tool a native compiler builds and the same command then runs (`[ -x "$T" ] || swiftc -O x.swift
    -o "$T"; ... | "$T"`, #2869): refused as a file swiftc may write, however quiet its source, and
    one built with no -o (clang x.c && ./a.out) read as it was on disk. swiftc, the C compilers,
    rustc, go build and cargo build are now read by every file the build takes in (note_native,
    native_sources), and the tool then as it is on disk, which is what runs where the build is
    skipped. A build in a script on disk or a package script is followed the same way (#2852).

slack_drafts_only_gate.py loads this file and gives its Judge the class make() returns as a base, as
it does lib/program-writes.py's, so the methods use the Judge's own readers (resolve, resolve_py,
imports, every_file, script, py_module_run, tick) and state (py_cmd, made_built).
"""
import fnmatch
import json
import os
import re

# Runners from the standard library or installed that run a script or module they are handed: for
# each, the options that take the next word as their value, and those that say the word after the
# options is a module rather than a script. trace's -m is --missing; --module is its module switch.
PY_SCRIPT_RUNNERS = {
    "pdb": ({"-c", "--command"}, {"-m"}),
    "cProfile": ({"-o", "--outfile", "-s", "--sort"}, {"-m"}),
    "profile": ({"-o", "--outfile", "-s", "--sort"}, {"-m"}),
    "trace": ({"-f", "--file", "-C", "--coverdir", "--ignore-module", "--ignore-dir"}, {"--module"}),
}
PY_RUNNERS = frozenset(PY_SCRIPT_RUNNERS) | {"runpy", "unittest", "pytest"}
PYTESTS = frozenset({"pytest", "py.test"})
# pytest's options that take the next word as their value, so the value is never read as a path.
PYTEST_VALUED = frozenset({
    "-k", "-m", "-p", "-c", "-o", "-W", "-n", "-r", "--rootdir", "--ignore", "--ignore-glob", "--deselect",
    "--confcutdir", "--basetemp", "--junitxml", "--junit-xml", "--tb", "--maxfail", "--durations",
    "--durations-min", "--cov", "--cov-report", "--cov-config", "--log-level", "--log-file", "--log-cli-level",
    "--import-mode", "--capture", "--override-ini", "--config-file", "--inifile", "--color", "--code-highlight",
    "--dist", "--numprocesses", "--maxprocesses", "--timeout", "--count", "--reruns", "--randomly-seed"})
# Folders pytest does not collect from unless named (its norecursedirs default).
PYTEST_SKIP = ("*.egg", ".*", "_darcs", "build", "CVS", "dist", "node_modules", "venv", "{arch}")
UNITTEST_VALUED = frozenset({"-k", "--durations"})
UNITTEST_DISCOVER = {"-s": 0, "--start-directory": 0, "-p": 1, "--pattern": 1, "-t": 2, "--top-level-directory": 2}
# How far a collection walk goes: folders entered, and test modules read. Past either it reads what it
# found; a refusal for running out of time costs more than a module left unread here.
WALK_DIRS = 400
WALK_FILES = 300
IDENT = re.compile(r"[A-Za-z_]\w*$")
DOTTED = re.compile(r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*$")

# Compilers whose outputs are read as their sources (note_build). LAUNCHERS run the word after them.
BUILDERS = frozenset({"tsc", "esbuild", "bun build"})
# bun build's options that take the next word as their value (esbuild's are all written with =).
BUN_VALUED = frozenset({"--outfile", "--outdir", "--target", "--format", "--root", "--entry-naming",
                        "--chunk-naming", "--asset-naming", "--public-path", "-e", "--external", "--define",
                        "--loader", "--env", "--conditions", "--banner", "--footer", "--packages", "--drop"})
LAUNCHERS = frozenset({"npx", "bunx", "pnpx"})
# The first word npx, bunx, pnpx, npm exec, pnpm dlx or yarn dlx is handed, where it names a package
# (package_run, #2865): `@scope/name` or `name`, with an optional `@version`, holding no path separator
# but the scope's. npm reads such a word as a package, never as a file.
PACKAGE_SPEC = re.compile(r"(@[A-Za-z0-9][\w.~-]*/)?[A-Za-z0-9][\w.~-]*(@[\w.^~<>=*|+-]+)?")
# A path npm reads as a package's archive, by its name, where any other path is a folder to it (#3083).
PACKAGE_ARCHIVE = re.compile(r"\.(?:tgz|tar\.gz|tar)$", re.I)
# What a package run by name can do, said as acts() says it: the gate reads no package, so it counts as
# able to send a request or run code, as a package a script imports does (#2844).
PACKAGE_ACTS = ("is a package, which the gate does not read, so it counts as able to send a request or run "
                "code, as a package a script imports does")
# The source extensions each output extension is built from, as tsc and esbuild name outputs.
BUILT_FROM = {".js": (".ts", ".tsx", ".js", ".jsx"), ".mjs": (".mts", ".mjs"), ".cjs": (".cts", ".cjs"),
              ".jsx": (".tsx", ".jsx")}
TS_SOURCES = (".ts", ".tsx", ".mts", ".cts")
# tsc's options that take the next word as their value (the ones that name files or folders, and the
# common ones that take a word), so the value is never read as an input file.
TSC_VALUED = frozenset({
    "-p", "--project", "--outDir", "--rootDir", "--outFile", "--out", "--declarationDir", "--baseUrl",
    "-t", "--target", "-m", "--module", "--lib", "--jsx", "--moduleResolution", "--tsBuildInfoFile",
    "--locale", "--types", "--typeRoots", "--rootDirs", "--sourceRoot", "--mapRoot", "--newLine",
    "--jsxFactory", "--jsxFragmentFactory", "--jsxImportSource", "--moduleDetection", "--generateTrace"})
TSC_WALK = 5000

# Native compilers (#2869), each by the language its sources are read as: a tool one builds is read as
# every file the build takes in (native_sources). go and cargo are read only with their build
# subcommand (cargo b is its short form). A compiler's own name with a version (gcc-14) is not one.
NATIVE = {"swiftc": "swift", "clang": "c", "clang++": "c", "gcc": "c", "g++": "c", "cc": "c", "c++": "c",
          "rustc": "rust"}
# The options whose value is the next word, so the value is never taken for an input: the output, and
# the folders a C include is looked for in. A value taken for an input anyway is only read as one more
# source, and a word naming no file is not read, so a value missing here can only make more be read.
NATIVE_VALUED = {
    "c": frozenset({"-o", "--output", "-I", "-iquote", "-isystem", "-idirafter", "-x", "-arch", "-target",
                    "-MF", "-MT", "-MQ", "-Xlinker", "-Xclang", "-Xpreprocessor", "-Xassembler", "-framework",
                    "-isysroot", "-L", "-F", "-D", "-U"}),
    "swift": frozenset({"-o", "-module-name", "-I", "-L", "-F", "-sdk", "-target", "-Xcc", "-Xlinker", "-j",
                        "-swift-version", "-D", "-module-cache-path", "-emit-module-path"}),
    "rust": frozenset({"-o", "--out-dir", "--crate-name", "--crate-type", "--edition", "--emit", "--target",
                       "-C", "--codegen", "-L", "--extern", "--cfg", "-A", "-W", "-D", "-F", "--cap-lints"}),
    "go": frozenset({"-o", "-C", "-tags", "-ldflags", "-gcflags", "-asmflags", "-mod", "-modfile", "-pkgdir",
                     "-p", "-buildmode", "-compiler", "-installsuffix", "-overlay", "-pgo", "-toolexec",
                     "-coverpkg", "-covermode", "-buildvcs", "-gccgoflags"}),
    "cargo": frozenset({"--manifest-path", "--target-dir", "--artifact-dir", "--out-dir", "-p", "--package",
                        "--bin", "--example", "--test", "--bench", "--features", "-F", "--target", "-j", "--jobs",
                        "--profile", "--color", "--message-format", "--exclude", "--config", "-Z", "--lockfile-path"}),
}
# What a C source takes in that the command does not name: a header by #include or #import, looked
# for beside the file that names it (a quoted name only) and in the folders -I, -iquote and -isystem
# name, never the system's own.
C_INCLUDE = re.compile(r'^[ \t]*#[ \t]*(?:include|import|include_next)[ \t]*([<"])([^>"\n]+)[>"]', re.M)
# A Rust file's text taken in at build time: include!, include_str!, include_bytes! and #[path].
RUST_INCLUDE = re.compile(r'\binclude(?:_str|_bytes)?!\s*\(\s*"([^"\n]+)"\s*\)|#\[path\s*=\s*"([^"\n]+)"\]')
# A file go embeds into what it builds, by a //go:embed line's patterns.
GO_EMBED = re.compile(r"^//go:embed\s+(.+)$", re.M)
# How many files and folders a build's sources are looked for among, and how many headers or included
# files are followed; past either, the tool is refused as one whose sources cannot all be read.
NATIVE_WALK = 5000
NATIVE_FILES = 2000

# The longest word read as the name of a file that starts with a dash (dash_file).
DASH_NAME_MAX = 1024
# A redirection that feeds a program a file on its input (`<`, `0<`), with or without the name glued on.
FEEDS = re.compile(r"0?<(?![<>&])")
# The text before a word glued to such a redirection (pattern_bare): a `<` that ends no longer
# operator, with no descriptor in front of it but 0. Digits that end a word are that word's.
FED_GLUED = re.compile(r"(?:(?<![<\d])|(?<![^\s;&|(])0+|[^\s;&|(<\d]\d+)<\Z")
# A word that may be a file pattern (claude-config#3251), how many files one pattern is expanded to,
# and how many directory entries its walk looks at. Past either the pattern is unread: refused where
# typed, left alone in a script on disk.
PATTERN_CHARS = re.compile(r"[*?\[{]")
PATTERN_FILES = 200
PATTERN_VISITS = 4000
# Folders neither ** nor the walk for workspaces enters unless the pattern names them.
PATTERN_SKIP = frozenset({"node_modules", ".git"})
# How many directory entries the walk for a workspace root's package.json files looks at, how much of
# each is read, and a selector that is one plain name or path.
WORKSPACE_VISITS = 6000
MAX_PACKAGE_JSON = 2 * 1024 * 1024
WORKSPACE_PLAIN = re.compile(r"[@\w./~-]+")
# Words that start a command in a package script and are no program of a package: the shell's
# builtins and reserved words. A name missing here is read as a package handed its words, which can
# only refuse more. And the system's own folders, whose programs are no package's either.
SH_WORDS = frozenset(
    ". : [ [[ alias bg bind break builtin caller case cd command compgen complete continue declare dirs "
    "disown do done echo elif else enable esac eval exec exit export false fc fg fi for function getopts "
    "hash help history if in jobs kill let local logout mapfile popd printf pushd pwd read readarray "
    "readonly return select set shift shopt source suspend test then time times trap true type typeset "
    "ulimit umask unalias unset until wait while { } ! ((".split())
SYSTEM_DIRS = ("/bin", "/usr/bin", "/sbin", "/usr/sbin")


def jsonc(text):
    """A tsconfig's JSON: comments and trailing commas taken away, outside strings."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
        else:
            out.append(c)
            i += 1
    return json.loads(re.sub(r",(\s*[}\]])", r"\1", "".join(out)))


def ts_glob(pattern):
    """A tsconfig include or exclude pattern as a regular expression over a path relative to its
    config: * and ? within a name, **/ any folders. A pattern with no wildcard in its last name is
    a folder, holding everything under it."""
    parts = pattern.replace("\\", "/").strip("/").split("/")
    if not re.search(r"[*?]", parts[-1]) and "." not in parts[-1]:
        parts += ["**", "*"]
    rx = ""
    for k, part in enumerate(parts):
        if part == "**":
            rx += "(?:[^/]+/)*"
            continue
        if part in (".", ""):
            continue
        rx += re.sub(r"\\\*", "[^/]*", re.sub(r"\\\?", "[^/]", re.escape(part)))
        if k < len(parts) - 1:
            rx += "/"
    return re.compile(rx + "$")


def make(marker, judged_by_name, pkg_dir_opts=(), max_depth=3):
    """The base class for the gate's Judge (module docstring). marker is the gate's MARKER, the
    endpoints it refuses, and judged_by_name its judged_by_name(), whether it reads a program by its
    own name (an interpreter, a shell, a sender), which a launcher's word is then left to.
    pkg_dir_opts is the gate's PKG_DIR_OPTS, a package manager's options naming the folder it runs
    in, and max_depth its MAX_DEPTH, how deep one text running another is followed (#3251)."""

    class ProgramRuns:
        # ---- Packages a launcher runs -----------------------------------------------------------

        @staticmethod
        def unversioned(word):
            """A launcher's first word with its @version dropped where the rest is a program the gate
            reads by its own name (npx tsx@4, bunx bash@5), so it is read as that program, its
            imports followed; the word as it is otherwise (#2865, lessons review at e11e1f8)."""
            m = PACKAGE_SPEC.fullmatch(word)
            if not m or m.group(1) or not m.group(2):
                return word
            base = word[:-len(m.group(2))]
            return base if judged_by_name(base) else word

        def package_run(self, words, d, depth, launcher):
            """The reason a package a launcher runs posts, None where it does not, or False where
            the caller is to read words[0] as before (#2865): it is not a package, or it is one that
            does not post as a package and a file of its name is there to be read as well (#3069).

            words is what the launcher runs, its own options gone, and launcher names it (npx, npm
            exec, pnpm dlx). A package spec (PACKAGE_SPEC) is read as the package npm reads it as, never
            as a file: before #2865 `@scope/name@1` was read as a path, holding a /, so a command
            earlier in the call naming it (claude mcp add -- npx -y @scope/name@1) made it a script that
            may be written, and the call was refused. A path (./x.js) is read as the file it names, a
            program the gate reads by its own name (npx tsx) as that program, and a compiler (npx tsc)
            by what it builds.

            A spec is the package whatever is on disk (#3069). Before, one naming a file or a folder
            there, or a file an earlier command wrote (not a program that only names it), was handed
            back as not a package, so beside a folder named vitest `npx vitest run posts.test.ts` was
            read as a path, and a path holding no / is read as nothing: the files the package was
            handed were never opened. No launcher reads such a word as a file (npm takes a word for a
            path only where it starts with . / or ~, or holds a / outside a scope), so the name being
            taken on disk says nothing about what runs. The file of that name is read as well, as
            before, by handing the word back once the package reading finds no post, so the call is
            refused where either reading refuses and nothing refused before #3069 passes after it.

            A package counts as able to act, as an import of one does (#2844): handed an endpoint, or
            a file naming one, it is refused. Each file it is handed is judged by its own text, as a
            data file is (every_file's actor), and a file another program only may have written by
            what is on disk: reading code files as scripts, imports followed, newly refused `npx
            prettier --write x.test.ts && npx vitest run x.test.ts` in the 14 day replay (2026-11-12),
            where what prettier rewrites cannot be read.

            A word that is no spec is a package too unless it names a script on disk (#3083). #3069
            read every such word as the file it names and nothing else, so `npx ./vitest run
            posts.test.ts` beside a local package folder ./vitest, which is no script, read nothing:
            the test file was never opened. npm takes a word starting with . / or ~ for a folder
            holding a package unless it is named as an archive, which is a package as well, and a
            word holding a / anywhere else for a repository (owner/repo). So the package reading is
            made for all of them, a path naming nothing yet included (an earlier command may make
            the folder), and the word is handed back for the path reading as well. Only a script on
            disk, or one an earlier command writes, is read as that script alone, as #3069 left it,
            and a word the gate cannot work out is left as it was (#2683)."""
            spec = words[0]
            if not PACKAGE_SPEC.fullmatch(spec):
                if re.search(r"[$`]", spec):
                    return False
                path = self.resolve(spec, d)
                script = os.path.isfile(path) or any(kind != "maybe" for kind, _, _ in self.made_from(path) or ())
                if script and not PACKAGE_ARCHIVE.search(spec):
                    return False
                label = f"the package {spec}, run by {launcher},"
                hit = marker.search(" ".join(words[1:]))
                if hit:
                    return f"{label} {PACKAGE_ACTS}, and is run with {hit.group(0)} in its arguments"
                return self.every_file(words, d, depth, False, actor=(label, PACKAGE_ACTS)) or False
            name = re.sub(r"(?<=.)@.*$", "", spec)
            base = name.rsplit("/", 1)[-1]
            if spec == base and judged_by_name(base):
                return False  # judged by name where the caller reaches it (npx tsx, npm exec -- bash)
            path = self.resolve(spec, d)
            # A file or a folder of the package's name, on disk or written by an earlier command: read
            # as well, by the caller, where the package reading below finds no post (#3069).
            also_file = os.path.lexists(path) or any(kind != "maybe" for kind, _, _ in self.made_from(path) or ())
            quiet = False if also_file else None
            if name in BUILDERS:
                return quiet  # a build runs nothing it is handed; what it builds is read where run (#2844)
            label = f"the package {spec}, run by {launcher},"
            hit = marker.search(" ".join(words[1:]))
            if hit:
                return f"{label} {PACKAGE_ACTS}, and is run with {hit.group(0)} in its arguments"
            return self.every_file(words, d, depth, False, actor=(label, PACKAGE_ACTS)) or quiet

        def own_command(self, words, d):
            """Where a JavaScript runtime is run on the file that is an installed package's own
            command, (the words up to that file, the package's name and the words after the file,
            the actor every_file takes for the package); else None (claude-config#4558).

            `node node_modules/vitest/vitest.mjs run x.test.ts` runs what `npx vitest run
            x.test.ts` runs. It was read as a script of the repository's own, so the package's
            files were walked and the run refused over what stands in them (an example test the
            package holds in a string). It is now judged as the package a launcher runs is
            (package_run): the package's files are not read, it counts as able to act, and a file
            it is handed that says it is JavaScript, TypeScript or Python is read as a script, its
            imports followed.

            Only where the file is certainly what the runtime runs (held_slot) and is a package's
            command (command_of); anything else is read as a script, as before."""
            slot = self.held_slot(words, d)
            name = self.command_of(slot, d, False) if slot else None
            if not name:
                return None
            k = words.index(slot, 1)
            return words[:k], [name] + words[k + 1:], self.own_actor(name, slot)

        def own_link(self, words, d):
            """Where the program a command runs by its path is the link a package manager puts in
            node_modules/.bin for an installed package's command (`./node_modules/.bin/vitest run
            x.test.ts`), (the package's name and the words after the program, the actor every_file
            takes for the package); else None. It runs what own_command's spelling runs and is
            judged the same way. A file there that is no link (a shell script that starts the
            package) is read as the script it is, as before."""
            name = self.command_of(words[0], d, True)
            return ([name] + words[1:], self.own_actor(name, words[0])) if name else None

        @staticmethod
        def own_actor(name, written):
            return f"the package {name}, run by its own command {written},", PACKAGE_ACTS

        def command_of(self, written, d, link):
            """The name of the installed package whose own command the file written as `written`
            is, or None. link says which spelling is asked about: the package's file itself, or
            the link to it in node_modules/.bin.

            The file is on disk, and nothing earlier in this call writes or builds it or the file
            it leads to. Its path passes through a node_modules folder and it lies inside the
            package folder directly under the last one (node_modules/name or
            node_modules/@scope/name); a link in .bin is placed by where it leads. By its real
            path too it lies under a node_modules folder, so a package of the repository's own
            that a workspace links there is still read. And it is that package's command: its
            package.json names it as bin (bin_named), or a link in node_modules/.bin leads to it
            (bin_linked, or the link the command itself names)."""
            path = os.path.normpath(self.resolve(written, d))
            if not os.path.isfile(path):
                return None
            real = os.path.realpath(path)
            if any(self.made_from(p) or (self.made_built and self.built_from(p)) for p in (path, real)):
                return None
            parts = path.split(os.sep)
            shelved = parts[-3:-1] == ["node_modules", ".bin"] and os.path.islink(path)
            if shelved != link:
                return None
            if shelved:
                parts = real.split(os.sep)
            if "node_modules" not in parts[:-1]:
                return None
            at = len(parts) - 2 - parts[-2::-1].index("node_modules")
            inside = parts[at + 1:]
            take = 2 if inside[0].startswith("@") else 1
            if inside[0].startswith(".") or len(inside) <= take:
                return None
            modules = os.sep.join(parts[:at + 1])
            folder = os.path.join(modules, *inside[:take])
            # A package of the repository's own, linked into node_modules by a workspace, is the
            # repository's code: its real path passes through no node_modules folder.
            if "node_modules" not in real.split(os.sep)[:-1]:
                return None
            if not (shelved or self.bin_named(folder, real) or self.bin_linked(modules, real)):
                return None
            return "/".join(inside[:take])

        def bin_named(self, folder, real):
            """Whether the package.json of the package in folder names the file at the real path
            real as a command: its bin, one path or a path for each name."""
            path = os.path.join(folder, "package.json")
            if not os.path.isfile(path) or self.made_from(path):
                return False
            try:
                named = json.loads(self.content(path).decode("utf-8", "replace")).get("bin")
            except (OSError, ValueError, AttributeError):
                return False
            named = [named] if isinstance(named, str) else list(named.values()) if isinstance(named, dict) else []
            return any(isinstance(b, str) and b and os.path.realpath(os.path.join(folder, b)) == real for b in named)

        @staticmethod
        def bin_linked(modules, real):
            """Whether a link in the .bin folder of modules, a node_modules folder, leads to the
            file at the real path real."""
            shelf = os.path.join(modules, ".bin")
            try:
                names = os.listdir(shelf)
            except OSError:
                return False
            return any(os.path.islink(link) and os.path.realpath(link) == real
                       for link in (os.path.join(shelf, n) for n in names))


        # ---- Python runners -------------------------------------------------------------------

        def py_runner(self, program, name, mod, after, d, depth, here, module=True):
            """The reason a runner from the standard library or installed posts through what it runs,
            or None where mod is not one (PY_RUNNERS). after is the words after the runner; module
            False says the runner was run by its own name (pytest), not with python -m, so the
            command's directory is not on its import path."""
            if mod not in PY_RUNNERS:
                return None
            label = f"{name} -m {mod}" if module else name
            words = self.runner_words(after)
            if mod == "runpy":
                # runpy's own main runs the module its first argument names, as python3 -m would.
                return self.py_module_run(program, f"{name} -m runpy", (words[0], words[1:]), d, depth, here) \
                    if words else None
            if mod in PY_SCRIPT_RUNNERS:
                target = self.runner_target(mod, words)
                if not target:
                    return None
                is_mod, what, rest = target
                if is_mod:
                    return self.py_module_run(program, label, (what, rest), d, depth, here)
                reason = self.script(what, d, depth, False, "py", f"the script {what}, which {label} runs,")
                return reason or self.every_file([program, what] + rest, d, depth, False, "py")
            if mod == "unittest":
                return self.py_unittest(label, words, d, here)
            return self.py_pytest(label, words, d, here, module)

        def runner_words(self, words):
            """words with the shell's redirections taken out: never the runner's."""
            out, k = [], 0
            while k < len(words):
                m = self.sw.REDIRECT_WORD.match(words[k])
                if m:
                    k += 1 if m.group(1) else 2
                    continue
                out.append(words[k])
                k += 1
            return out

        @staticmethod
        def runner_target(mod, words):
            """(whether it is a module, the script or module, the words after it) that a runner
            running one script or module runs, read by its option table, or None for none. pdb
            attaching to a process (-p) runs nothing it is handed."""
            valued, module_flags = PY_SCRIPT_RUNNERS[mod]
            is_mod, k = False, 0
            while k < len(words):
                w = words[k]
                if w == "--":
                    k += 1
                    break
                if not w.startswith("-") or w == "-":
                    break
                key = w.split("=", 1)[0]
                if mod == "pdb" and key in ("-p", "--pid"):
                    return None
                if key in module_flags:
                    is_mod = True
                    k += 1
                    continue
                glued = not key.startswith("--") and len(key) > 2
                k += 2 if key in valued and "=" not in w and not glued else 1
            if k >= len(words):
                return None
            return is_mod, words[k], words[k + 1:]

        def py_unittest(self, label, words, d, here):
            """python3 -m unittest: the test modules it is named, or those discover finds (no names, or
            discover), each read with every local module it imports, as Python finds them from the
            command's directory and, under discover, the top level folder."""
            if words and words[0] == "discover" or not [w for w in words if not w.startswith("-")]:
                start, pattern, top = self.discover_args(words[1:] if words and words[0] == "discover" else words)
                start_dir = os.path.normpath(self.resolve(start, d))
                if not os.path.isdir(start_dir):
                    return None  # a dotted start names a package: not followed here
                top_dir = os.path.normpath(self.resolve(top, d)) if top else start_dir
                mods = self.unittest_find(start_dir, pattern, top_dir)
                return self.read_modules(label, {top_dir: mods}, [here])
            names, k = [], 0
            while k < len(words):
                w = words[k]
                if w.startswith("-"):
                    k += 2 if w in UNITTEST_VALUED else 1
                    continue
                names.append(w)
                k += 1
            mods = []
            for n in names:
                if n.endswith(".py"):
                    rel = os.path.relpath(os.path.normpath(self.resolve(n, d)), here)
                    if rel.startswith(".."):
                        continue
                    n = rel[:-3].replace(os.sep, ".")
                if not DOTTED.match(n):
                    continue
                parts = n.split(".")
                for k in range(len(parts), 0, -1):
                    found = self.resolve_py(0, ".".join(parts[:k]), (), here, here)
                    if found:
                        mods.append(".".join(parts[:k]))
                        break
            return self.read_modules(label, {here: mods}, [])

        @staticmethod
        def discover_args(words):
            """unittest discover's (start, pattern, top): by option or in that order by position."""
            vals, k, pos = [".", "test*.py", None], 0, 0
            while k < len(words):
                w = words[k]
                key, eq = (w.split("=", 1) + [None])[:2] if w.startswith("--") else (w, None)
                if key in UNITTEST_DISCOVER:
                    if eq is not None:
                        vals[UNITTEST_DISCOVER[key]] = eq
                        k += 1
                    else:
                        if k + 1 < len(words):
                            vals[UNITTEST_DISCOVER[key]] = words[k + 1]
                        k += 2
                    continue
                if w.startswith("-"):
                    k += 2 if key in UNITTEST_VALUED else 1
                    continue
                if pos < 3:
                    vals[pos] = w
                pos += 1
                k += 1
            return vals[0], vals[1], vals[2]

        def unittest_find(self, start, pattern, top):
            """The module names unittest discover imports under start: each file matching pattern, in
            start and in every folder below it that is a package (holds __init__.py), named from top."""
            mods, stack, dirs = [], [start], 0
            while stack and dirs < WALK_DIRS and len(mods) < WALK_FILES:
                cur = stack.pop()
                dirs += 1
                try:
                    entries = sorted(os.listdir(cur))
                except OSError:
                    continue
                for e in entries:
                    p = os.path.join(cur, e)
                    if os.path.isdir(p):
                        if IDENT.match(e) and os.path.isfile(os.path.join(p, "__init__.py")):
                            stack.append(p)
                    elif e.endswith(".py") and IDENT.match(e[:-3]) and fnmatch.fnmatch(e, pattern):
                        rel = os.path.relpath(p, top)
                        if not rel.startswith(".."):
                            mods.append(rel[:-3].replace(os.sep, "."))
            return mods

        def py_pytest(self, label, words, d, here, module):
            """pytest: the test files it collects from the paths it is handed (its testpaths, or the
            folder it runs in, where none), and every conftest.py from each up to its rootdir, each
            imported as pytest's default import mode does: from the first folder above it that is not
            a package, which goes on the import path, with the command's directory under python -m."""
            paths, k, pyargs = [], 0, False
            while k < len(words):
                w = words[k]
                if w == "--":
                    paths += words[k + 1:]
                    break
                if w.startswith("-") and w != "-":
                    key = w.split("=", 1)[0]
                    pyargs = pyargs or key == "--pyargs"
                    glued = not key.startswith("--") and len(key) > 2
                    k += 2 if key in PYTEST_VALUED and "=" not in w and not glued else 1
                    continue
                paths.append(w)
                k += 1
            if pyargs:
                return None  # module names, found as installed packages: not followed here
            rootdir, testpaths, pythonpath = self.pytest_root(here)
            if not paths:
                paths = [os.path.join(rootdir, t) for t in testpaths] if testpaths else ["."]
            files, confs = [], []
            for p in paths:
                real = os.path.normpath(self.resolve(p.split("::", 1)[0], d))
                if os.path.isfile(real) and real.endswith(".py"):
                    files.append(real)
                    base = os.path.dirname(real)
                elif os.path.isdir(real):
                    self.pytest_walk(real, files, confs)
                    base = real
                else:
                    continue
                up = base
                while True:
                    conf = os.path.join(up, "conftest.py")
                    if os.path.isfile(conf) and conf not in confs:
                        confs.append(conf)
                    parent = os.path.dirname(up)
                    if up == rootdir or parent == up or not (up + os.sep).startswith(rootdir + os.sep):
                        break
                    up = parent
            groups = {}
            for f in confs + files:
                base, name = os.path.dirname(f), os.path.basename(f)[:-3]
                while os.path.isfile(os.path.join(base, "__init__.py")) and os.path.dirname(base) != base:
                    name = os.path.basename(base) + "." + name
                    base = os.path.dirname(base)
                if all(IDENT.match(n) for n in name.split(".")):
                    groups.setdefault(base, []).append(name)
            return self.read_modules(label, groups, pythonpath + list(groups) + ([here] if module else []))

        @staticmethod
        def pytest_root(here):
            """(pytest's rootdir, its testpaths, its pythonpath) for a run from here: the nearest folder
            at or above here holding pytest.ini, a pyproject.toml with a [tool.pytest.ini_options] table,
            a tox.ini with [pytest] or a setup.cfg with [tool:pytest]; here itself where none does. The
            pythonpath folders, relative to the rootdir, go on the import path before any test runs
            (pytest 7), so a test importing the project's own package is found as pytest finds it."""
            import configparser  # here, not at the top: only a pytest run needs it

            def listed(v):
                v = v if v is not None else []
                return v.split() if isinstance(v, str) else [t for t in v if isinstance(t, str)]
            up = here
            while True:
                for name, section in (("pytest.ini", "pytest"), ("pyproject.toml", None), ("tox.ini", "pytest"),
                                      ("setup.cfg", "tool:pytest")):
                    path = os.path.join(up, name)
                    if not os.path.isfile(path):
                        continue
                    try:
                        if section is None:
                            import tomllib
                            with open(path, "rb") as f:
                                table = tomllib.load(f).get("tool", {}).get("pytest", {}).get("ini_options")
                            if not isinstance(table, dict):
                                continue
                            found = (table.get("testpaths"), table.get("pythonpath"))
                        else:
                            cp = configparser.ConfigParser(interpolation=None)
                            cp.read(path)
                            if not cp.has_section(section):
                                if name == "pytest.ini":
                                    return up, [], []
                                continue
                            found = (cp.get(section, "testpaths", fallback=""), cp.get(section, "pythonpath", fallback=""))
                    except (OSError, ValueError, ImportError, configparser.Error):
                        return up, [], []
                    return up, listed(found[0]), [os.path.normpath(os.path.join(up, p)) for p in listed(found[1])]
                parent = os.path.dirname(up)
                if parent == up:
                    return here, [], []
                up = parent

        def pytest_walk(self, top, files, confs):
            """The test files (test_*.py, *_test.py) and conftest.py files pytest collects under top,
            past the folders it does not enter (PYTEST_SKIP, and a virtual environment)."""
            stack, dirs = [top], 0
            while stack and dirs < WALK_DIRS and len(files) < WALK_FILES:
                cur = stack.pop()
                dirs += 1
                try:
                    entries = sorted(os.listdir(cur))
                except OSError:
                    continue
                for e in entries:
                    p = os.path.join(cur, e)
                    if os.path.isdir(p):
                        if not any(fnmatch.fnmatch(e, pat) for pat in PYTEST_SKIP) \
                                and not os.path.isfile(os.path.join(p, "pyvenv.cfg")):
                            stack.append(p)
                    elif e == "conftest.py":
                        confs.append(p)
                    elif e.endswith(".py") and (e.startswith("test_") or e.endswith("_test.py")):
                        files.append(p)

        def read_modules(self, label, groups, path):
            """The reason any module in groups ({the folder it is imported from: [module names]}) posts,
            with every local module it imports, or None. path is put on the command's import path
            while they are read, as the runner puts it on Python's."""
            saved = self.py_cmd
            self.py_cmd = dict(saved, path=list(path) + [p for p in saved["path"] if p not in path])
            try:
                for root, mods in groups.items():
                    if not mods:
                        continue
                    self.tick(root)
                    code = "\n".join(f"import {m}" for m in dict.fromkeys(mods))
                    reason = self.imports(f"the tests {label} runs", None, root, code, "py")
                    if reason:
                        return reason
            finally:
                self.py_cmd = saved
            return None

        # ---- Compilers ------------------------------------------------------------------------

        def note_build(self, name, vals, d):
            """A compiler run (BUILDERS, or one a launcher runs): its outputs are read as the sources
            they are built from, when a later command of this call runs one (built_from). vals are its
            words as worked out, None for one that cannot be.

            True for an esbuild or bun build whose every word is worked out: what it writes is then
            known (its outputs, or nothing but what it prints), so note_program does not also mark the
            files it names as ones it may write (Dan, 2026-11-12, #2844). tsc keeps that mark on the
            files it is handed, as before; script() skips it only where it reads one as a source.

            A native compiler (NATIVE, go build, cargo build) is note_native's (#2869)."""
            words, writer = list(vals), name  # the program the command runs, a launcher included
            kind = self.native_kind(name, words)
            if kind:
                return self.note_native(kind, name, words, d)
            if name in LAUNCHERS:
                k = 1
                while k < len(words) and words[k] is not None and words[k].startswith("-"):
                    k += 1
                words = words[k:]
                if not words or words[0] is None:
                    return False
                name = os.path.basename(words[0])
            if name == "bun" and len(words) > 1 and words[1] == "build":
                name, words = "bun build", words[1:]
            if name not in BUILDERS or any(w is None for w in words):
                return False  # a word that cannot be worked out: what it builds is not known
            if name == "tsc":
                entry = self.tsc_entry(words[1:], d)
            else:
                entry = self.esbuild_entry(words[1:], d, BUN_VALUED if name == "bun build" else frozenset())
            if entry:
                entry["label"], entry["writer"] = name, writer
                self.made_built.append(entry)
            return name != "tsc"

        # ---- Native compilers (#2869) -----------------------------------------------------------

        @staticmethod
        def native_kind(name, words):
            """The NATIVE_VALUED key a native compiler run is read by, or None: swiftc, a C compiler,
            rustc, go build, or cargo build (after an optional +toolchain word)."""
            if name in NATIVE:
                return NATIVE[name]
            sub = [w for w in words[1:3] if w is None or not w.startswith("+")][:1] if name == "cargo" else words[1:2]
            if name == "go" and sub == ["build"]:
                return "go"
            if name == "cargo" and sub in (["build"], ["b"]):
                return "cargo"
            return None

        def note_native(self, kind, name, words, d):
            """A native compiler's run: the tool it builds is read, when a later command of this call
            runs it, as every file the build takes in (native_sources), and then as it is on disk, which
            is what runs where the build is skipped or fails (`[ -x "$T" ] || swiftc ... -o "$T"`).
            Every other file it names keeps the mark #2772 gives any program's named file, its sources
            included, which script() skips only where it reads one as this build's source.

            False, so nothing is followed and note_program marks what it names as before, where a word
            cannot be worked out or is a response file (@file), whose words are not known, or where the
            build's folder (a go module, a cargo package) cannot be found."""
            if any(w is None for w in words) or any(w.startswith("@") for w in words[1:]):
                return False
            label = f"{name} build" if kind in ("go", "cargo") else name
            args = words[1:]
            if kind in ("go", "cargo"):
                # After the subcommand word native_kind found (after cargo's +toolchain word), never
                # after the first word spelled build: `cargo b -p build` names a package called build.
                args = words[3 if kind == "cargo" and words[1].startswith("+") else 2:]
            opts, inputs, k, valued = {}, [], 0, NATIVE_VALUED[kind]
            while k < len(args):
                w = args[k]
                if w == "--":
                    inputs += args[k + 1:] if kind != "cargo" else []
                    break
                if not w.startswith("-") or w == "-":
                    inputs.append(w)
                    k += 1
                    continue
                key, val = w, None
                if "=" in w and (w.startswith("--") or kind == "go"):
                    key, val = w.split("=", 1)
                elif kind == "c" and not w.startswith("--"):
                    glued = next((p for p in ("-o", "-I", "-L", "-F") if w.startswith(p) and len(w) > len(p)), None)
                    if glued:
                        key, val = glued, w[len(glued):]
                if val is None and key in valued and k + 1 < len(args):
                    val, k = args[k + 1], k + 1
                opts.setdefault(key, []).append(val)
                k += 1

            def last(*keys):
                vals = [v for key in keys for v in opts.get(key, ()) if isinstance(v, str)]
                return vals[-1] if vals else None

            def stem(p):
                return os.path.splitext(os.path.basename(p))[0]

            here = self.resolve(last("-C"), d) if kind == "go" and last("-C") else d
            entry = {"native": kind, "label": label, "writer": name, "inputs": [self.resolve(i, here) for i in inputs],
                     "outs": [], "under": [], "roots": [], "quote": [], "angle": []}
            out = last("-o", "--output")
            if kind == "c":
                entry["outs"] = [out] if out else ["a.out"] + [stem(i) + ".o" for i in inputs]
                entry["quote"] = [self.resolve(v, here) for key in ("-iquote", "-I") for v in opts.get(key, ()) if v]
                entry["angle"] = [self.resolve(v, here) for key in ("-I", "-isystem", "-idirafter")
                                  for v in opts.get(key, ()) if v]
            elif kind == "swift":
                entry["outs"] = [out] if out else [stem(i) for i in inputs if i.endswith(".swift")] + \
                    ["main"] + [v for v in opts.get("-module-name", ()) if v]
            elif kind == "rust":
                rs = [i for i in inputs if i.endswith(".rs")]
                names = [v for v in opts.get("--crate-name", ()) if v] + [stem(i) for i in rs[:1]] + \
                    [stem(i).replace("-", "_") for i in rs[:1]]
                entry["outs"] = [out] if out else [os.path.join(last("--out-dir") or "", n) for n in names]
                entry["roots"] = [os.path.dirname(self.resolve(i, here)) for i in rs[:1]]
            elif kind == "go":
                if not self.go_entry(entry, inputs, out, here):
                    return False
            elif not self.cargo_entry(entry, last("--manifest-path"), last("--target-dir"),
                                      [v for key in ("--artifact-dir", "--out-dir") for v in opts.get(key, ()) if v], here):
                return False
            entry["outs"] = [os.path.realpath(self.resolve(o, here)) for o in entry["outs"]]
            entry["under"] = [os.path.realpath(u) for u in entry["under"]]
            self.made_built.append(entry)
            if not self.shell.get("on_disk"):
                # Every word naming a file but the tool it builds keeps the mark any program's named
                # file has (an option's file, -MF deps.d, is one the build may write).
                outs = set(entry["outs"])
                for w in words[1:]:
                    if not any(os.path.realpath(self.resolve(p, here)) in outs for p in [w] + w.split("=", 1)[1:]):
                        self.note_named(w, w, here, name)
            return True

        def go_entry(self, entry, inputs, out, here):
            """note_native for go build: the tool it writes (-o, or the default name in the folder it
            runs in) and the module folders whose files it builds from. False where a package's module
            cannot be found."""
            files = [i for i in inputs if i.endswith(".go")]
            pkgs = [] if files else (inputs or ["."])
            dirs, names = [], []
            if files:
                dirs.append(os.path.dirname(self.resolve(files[0], here)))
                names.append(os.path.splitext(os.path.basename(files[0]))[0])
            for p in pkgs:
                local = p.startswith((".", "/"))
                where = self.resolve(p.split("/...")[0] if p.endswith("/...") else p, here) if local else here
                dirs.append(where)
                if p.endswith("..."):
                    continue  # several packages: go build writes no tool
                names.append(os.path.basename(os.path.normpath(where)) if local else p.rstrip("/").rsplit("/", 1)[-1])
            for dr in dirs:
                root = dr
                while not os.path.isfile(os.path.join(root, "go.mod")):
                    up = os.path.dirname(root)
                    if up == root:
                        return False
                    root = up
                if root not in entry["roots"]:
                    entry["roots"].append(root)
                if os.path.normpath(dr) == os.path.normpath(root):
                    try:
                        with open(os.path.join(root, "go.mod"), encoding="utf-8", errors="replace") as f:
                            mod = re.search(r"(?m)^\s*module\s+\"?([^\s\"]+)", f.read())
                    except OSError:
                        mod = None
                    if mod:
                        parts = mod.group(1).split("/")
                        names.append(parts[-2] if len(parts) > 1 and re.fullmatch(r"v\d+", parts[-1]) else parts[-1])
            if out:
                full = self.resolve(out, here)
                entry["outs"] = [os.path.join(full, n) for n in names] if out.endswith("/") or os.path.isdir(full) else [out]
            else:
                entry["outs"] = names
            return True

        def cargo_entry(self, entry, manifest, target, more, here):
            """note_native for cargo build: every file under the target folder it writes into, read as
            the package's (or its workspace's) files. False where no Cargo.toml is found."""
            if manifest:
                top = os.path.dirname(self.resolve(manifest, here))
                if not os.path.isfile(self.resolve(manifest, here)):
                    return False
            else:
                top = here
                while not os.path.isfile(os.path.join(top, "Cargo.toml")):
                    up = os.path.dirname(top)
                    if up == top:
                        return False
                    top = up
            root, cur = top, top
            while True:  # a workspace above the package holds the target folder and the members
                try:
                    with open(os.path.join(cur, "Cargo.toml"), encoding="utf-8", errors="replace") as f:
                        if re.search(r"(?m)^\s*\[workspace\]", f.read()):
                            root = cur
                except OSError:
                    pass
                up = os.path.dirname(cur)
                if up == cur:
                    break
                cur = up
            entry["roots"] = [root]
            entry["under"] = [self.resolve(target, here) if target else os.path.join(root, "target")] + \
                [self.resolve(m, here) for m in more] + \
                ([os.environ["CARGO_TARGET_DIR"]] if os.environ.get("CARGO_TARGET_DIR") else [])
            return True

        def native_builds(self, e, real):
            """Whether the native build e writes the file at real path real."""
            return real in e["outs"] or any(real.startswith(u + os.sep) for u in e["under"])

        def native_sources(self, e):
            """Every file native build e takes in, worked out the first time it is asked for: the files
            it is handed, the headers a C source includes, every .rs file under a Rust crate's folder
            and the files one includes, every .go file of a go module with what it embeds, and every
            .rs file of a cargo package or workspace, with the folders a path dependency names. None
            where they cannot all be listed (NATIVE_WALK, NATIVE_FILES), and the tool is refused."""
            if "sources" in e:
                return e["sources"]
            out, seen = [], set()

            def add(p):
                p = os.path.normpath(p)
                if p not in seen:
                    seen.add(p)
                    out.append(p)

            def text_of(p):
                self.tick(p)
                try:
                    return self.content(p).decode("utf-8", "replace")
                except OSError:
                    return ""

            ok = True
            for i in e["inputs"]:
                add(i)
            kind = e["native"]
            if kind == "c":
                k = 0
                while k < len(out) and ok:
                    cur = out[k]
                    k += 1
                    for m in C_INCLUDE.finditer(text_of(cur)):
                        dirs = ([os.path.dirname(cur)] + e["quote"] if m.group(1) == '"' else []) + e["angle"]
                        found = next((os.path.join(dr, m.group(2)) for dr in dirs
                                      if self.native_there(os.path.join(dr, m.group(2)))), None)
                        if found:
                            add(found)
                    ok = len(out) <= NATIVE_FILES
            elif kind in ("rust", "go", "cargo"):
                ext = ".go" if kind == "go" else ".rs"
                roots, r = list(e["roots"]), 0
                while r < len(roots) and ok:
                    walked = self.native_walk(roots[r], ext, e["under"])
                    r += 1
                    if walked is None:
                        ok = False
                        break
                    for p in walked:
                        add(p)
                    for extra in self.native_more(kind, roots[r - 1]):
                        if extra not in roots:
                            roots.append(extra)
                k = 0
                while k < len(out) and ok:
                    cur = out[k]
                    k += 1
                    if not cur.endswith(ext):
                        continue
                    body = text_of(cur)
                    if kind == "go":
                        pats = [w.strip('"`') for m in GO_EMBED.finditer(body) for w in m.group(1).split()]
                        for pat in pats:
                            pat = pat[4:] if pat.startswith("all:") else pat
                            full = os.path.join(os.path.dirname(cur), pat)
                            hits = [full] if os.path.isfile(full) else []
                            if os.path.isdir(full):
                                hits = [os.path.join(a, n) for a, _, ns in os.walk(full) for n in ns]
                            elif any(c in pat for c in "*?["):
                                hits = [os.path.join(os.path.dirname(cur), n) for n in os.listdir(os.path.dirname(cur))
                                        if fnmatch.fnmatchcase(n, os.path.basename(pat))] if "/" not in pat else []
                            for h in hits:
                                add(h)
                    else:
                        for m in RUST_INCLUDE.finditer(body):
                            add(os.path.join(os.path.dirname(cur), m.group(1) or m.group(2)))
                    ok = len(out) <= NATIVE_FILES
            e["sources"] = out if ok else None
            return e["sources"]

        def native_there(self, path):
            """Whether a file a build takes in is there: on disk, or made earlier in this call."""
            return os.path.isfile(path) or bool(self.made_from(path))

        @staticmethod
        def native_walk(top, ext, skip):
            """Every file ending ext under top, past hidden folders and the target folders skip names,
            or None past NATIVE_WALK files and folders."""
            out, seen = [], 0
            skip = {os.path.realpath(s) for s in skip}
            for cur, dirs, names in os.walk(top):
                seen += len(names) + len(dirs)
                if seen > NATIVE_WALK:
                    return None
                dirs[:] = [x for x in dirs if not x.startswith(".") and os.path.realpath(os.path.join(cur, x)) not in skip
                           and not (ext == ".rs" and x == "target")]
                out += [os.path.join(cur, n) for n in names if n.endswith(ext)]
            return out

        @staticmethod
        def native_more(kind, root):
            """The folders outside root a build at root also takes in: a go.mod replace or go.work use
            naming a local folder, or a Cargo.toml path dependency."""
            out = []
            files = [("go.mod", r"=>\s*((?:\.{1,2}/|/)[^\s]*)"), ("go.work", r"(?:^|\s)((?:\.{1,2}/|/)[^\s)]*)")] \
                if kind == "go" else [("Cargo.toml", r'\bpath\s*=\s*"([^"\n]+)"')]
            for name, rx in files:
                try:
                    with open(os.path.join(root, name), encoding="utf-8", errors="replace") as f:
                        text = f.read()
                except OSError:
                    continue
                for m in re.finditer(rx, text, re.M):
                    p = os.path.normpath(os.path.join(root, m.group(1)))
                    if os.path.isdir(p):
                        out.append(p)
            return out

        def native_unlisted(self, path):
            """The label of a native build of this call that writes path but whose sources could not all
            be listed, or None."""
            real = os.path.realpath(path)
            for e in self.made_built:
                if "native" in e and self.native_builds(e, real) and self.native_sources(e) is None:
                    return e["label"]
            return None

        def tsc_entry(self, words, d):
            """What tsc builds: the files it is handed, or the project its config names."""
            opts, files, build, k = {}, [], False, 0
            while k < len(words):
                w = words[k]
                if w.startswith("-"):
                    key, eq = (w.split("=", 1) + [None])[:2]
                    if key in ("-b", "--build"):
                        build = True
                    elif key in TSC_VALUED:
                        val = eq if eq is not None else (words[k + 1] if k + 1 < len(words) else None)
                        opts[key] = val
                        k += 1 if eq is not None else 2
                        continue
                    else:
                        opts[key] = True
                    k += 1
                    continue
                files.append(w)
                k += 1
            if opts.get("--outFile") or opts.get("--out"):
                return None  # one bundled file: not followed, so the files it names stay as before
            if any(opts.get(o) for o in ("--noEmit", "--emitDeclarationOnly", "--watch", "-w", "--help", "-h",
                                         "--version", "-v", "--init", "--showConfig", "--listFilesOnly")):
                return None
            cli = {"outDir": opts.get("--outDir"), "rootDir": opts.get("--rootDir")}
            cli = {k2: self.resolve(v, d) for k2, v in cli.items() if isinstance(v, str)}
            if files and not build and not opts.get("-p") and not opts.get("--project"):
                inputs = [self.resolve(f, d) for f in files if os.path.splitext(f)[1] in BUILT_FROM or f.endswith(TS_SOURCES)]
                return {"configs": [dict(cli, files=inputs)], "roots": None}
            projects = files if build else [opts.get("-p") or opts.get("--project") or "."]
            configs = []
            for p in projects:
                if not isinstance(p, str):
                    continue
                self.tsc_configs(self.tsc_config_path(os.path.normpath(self.resolve(p, d)), search=p == "." and not build),
                                 cli, configs, build, 0)
            return {"configs": configs, "roots": None} if configs else None

        @staticmethod
        def tsc_config_path(path, search):
            """The tsconfig a project word names: a file, a folder's tsconfig.json, or, for tsc run with
            no project, the nearest tsconfig.json at or above the folder it runs in."""
            if os.path.isfile(path):
                return path
            cur = path
            while True:
                cand = os.path.join(cur, "tsconfig.json")
                if os.path.isfile(cand):
                    return cand
                parent = os.path.dirname(cur)
                if not search or parent == cur:
                    return None
                cur = parent

        def tsc_configs(self, path, cli, out, build, depth):
            """Add to out the build each config at path describes (and, under -b, each it references):
            {configDir, outDir, rootDir, include, exclude, files, noEmit}, each option from the config
            that sets it, through its extends chain, relative to that config's folder."""
            if not path or depth > 8 or any(c.get("config") == path for c in out):
                return
            opts, top, chain, cur = {}, None, 0, path
            while cur and chain < 6:
                try:
                    with open(cur, encoding="utf-8", errors="replace") as f:
                        data = jsonc(f.read())
                except (OSError, ValueError):
                    break
                if not isinstance(data, dict):
                    break
                if top is None:
                    top = data
                base = os.path.dirname(cur)
                co = data.get("compilerOptions") if isinstance(data.get("compilerOptions"), dict) else {}
                for key in ("outDir", "rootDir"):
                    if key not in opts and isinstance(co.get(key), str):
                        opts[key] = os.path.normpath(os.path.join(base, co[key]))
                for key in ("noEmit", "emitDeclarationOnly"):
                    if key not in opts and key in co:
                        opts[key] = co[key]
                for key in ("include", "exclude", "files"):
                    if key not in opts and isinstance(data.get(key), list):
                        opts[key] = (base, [x for x in data[key] if isinstance(x, str)])
                ext = data.get("extends")
                ext = ext[0] if isinstance(ext, list) and ext else ext
                cur = os.path.normpath(os.path.join(base, ext)) if isinstance(ext, str) and ext.startswith(".") else None
                if cur and not cur.endswith(".json") and not os.path.isfile(cur):
                    cur += ".json"
                chain += 1
            if top is None:
                return
            opts.update(cli)
            if not (opts.get("noEmit") is True or opts.get("emitDeclarationOnly") is True):
                out.append(dict(opts, config=path, configDir=os.path.dirname(path)))
            if build:
                for ref in top.get("references") or []:
                    rp = ref.get("path") if isinstance(ref, dict) else None
                    if isinstance(rp, str):
                        self.tsc_configs(self.tsc_config_path(os.path.normpath(os.path.join(os.path.dirname(path), rp)),
                                                              False), {}, out, build, depth + 1)

        def tsc_roots(self, c):
            """The folder tsc builds a config's outputs relative to: its rootDir, or the common folder of
            the sources it compiles (the files it is handed, or those its config includes)."""
            if c.get("rootDir"):
                return c["rootDir"]
            if "files" in c and isinstance(c["files"], list):
                srcs = [f for f in c["files"] if not f.endswith(".d.ts")]
            else:
                srcs = self.tsc_sources(c)
            dirs = [os.path.dirname(s) for s in srcs]
            return os.path.commonpath(dirs) if dirs else c.get("configDir")

        def tsc_sources(self, c):
            """The source files a config's include, exclude and files take in, as tsc matches them,
            walking its folder past node_modules, the output folder and hidden folders."""
            top = c["configDir"]
            inc_base, inc = c.get("include") or (top, ["**/*"])
            exc_base, exc = c.get("exclude") or (top, ["node_modules", "bower_components", "jspm_packages"])
            listed = [os.path.normpath(os.path.join(c["files"][0], f)) for f in c["files"][1]] if isinstance(c.get("files"), tuple) else []
            if isinstance(c.get("files"), tuple) and not c.get("include"):
                inc = []
            incs = [(inc_base, ts_glob(p)) for p in inc]
            excs = [(exc_base, ts_glob(p)) for p in exc]
            out, seen = list(listed), 0
            outdir = c.get("outDir")
            for cur, dirs, names in os.walk(top):
                seen += len(names) + len(dirs)
                if seen > TSC_WALK:
                    break
                dirs[:] = [x for x in dirs if not x.startswith(".") and x != "node_modules"
                           and os.path.join(cur, x) != outdir]
                for n in names:
                    if not n.endswith(TS_SOURCES) or n.endswith(".d.ts"):
                        continue
                    p = os.path.join(cur, n)

                    def hits(pats, p=p):
                        return any(rx.match(os.path.relpath(p, b).replace(os.sep, "/")) for b, rx in pats)
                    if hits(incs) and not hits(excs):
                        out.append(p)
            return out

        def esbuild_entry(self, words, d, valued=frozenset()):
            """What esbuild or bun build builds: each entry point, to the file --outfile names or,
            under --outdir, to the name it is given there (bun's --root is esbuild's --outbase).
            valued holds the options whose value is the next word (bun's; esbuild's take =)."""
            entries, opts, k = [], {}, 0
            while k < len(words):
                w = words[k]
                if w.startswith("-"):
                    key, eq = (w.split("=", 1) + [None])[:2]
                    if eq is None and key in valued and k + 1 < len(words):
                        eq, k = words[k + 1], k + 1
                    opts["--outbase" if key == "--root" else key] = eq if eq is not None else True
                    k += 1
                    continue
                out, src = w.split("=", 1) if "=" in w and not valued else (None, w)
                entries.append((out, self.resolve(src, d)))
                k += 1
            if not entries or not (isinstance(opts.get("--outfile"), str) or isinstance(opts.get("--outdir"), str)):
                return None
            outdir = self.resolve(opts["--outdir"], d) if isinstance(opts.get("--outdir"), str) else None
            outbase = self.resolve(opts["--outbase"], d) if isinstance(opts.get("--outbase"), str) else None
            if outdir and not outbase:
                stems = [os.path.dirname(s) for o, s in entries if o is None]
                outbase = os.path.commonpath(stems) if len(stems) > 1 else (stems[0] if stems else outdir)
            return {"entries": entries, "outfile": self.resolve(opts["--outfile"], d) if isinstance(opts.get("--outfile"), str) else None,
                    "outdir": outdir, "outbase": outbase, "names": "--entry-names" in opts or "--entry-naming" in opts}

        def built_from(self, path):
            """[(the source, the compiler as a refusal names it, the program the command ran)] that a
            compiler run earlier in this call builds path from (note_build), each other than path
            itself and a file on disk, one made earlier in this call, or one a native build of this
            call writes (#2869); empty where none does. The program (a launcher, npx, or the compiler) is
            the one whose naming of the source script() skips as a write."""
            real = os.path.realpath(path)
            stem, ext = os.path.splitext(real)
            out = []
            natives = [e for e in self.made_built if "native" in e]
            for e in self.made_built:
                if "native" in e:
                    # Every file the build takes in, each there or made earlier in this call, or built by
                    # another native build of it (cc -c x.c && cc x.o -o app); none where they cannot all
                    # be listed, which script() refuses (native_unlisted).
                    if self.native_builds(e, real):
                        out += [(src, e["label"], e["writer"]) for src in self.native_sources(e) or ()
                                if self.native_there(src) or any(self.native_builds(o, os.path.realpath(src))
                                                                 for o in natives if o is not e)]
                    continue
                if ext not in BUILT_FROM and ("configs" in e or not e["outfile"]):
                    continue  # only a named output file may be anything (bun build --compile's program)
                if "configs" in e:
                    out += [(src, e["label"], e["writer"]) for src in self.tsc_built(e, real, stem, ext)]
                    continue
                for o, src in e["entries"]:
                    if e["outfile"] and os.path.realpath(e["outfile"]) == real:
                        out.append((src, e["label"], e["writer"]))
                    elif e["outdir"]:
                        od = os.path.realpath(e["outdir"])
                        if not real.startswith(od + os.sep):
                            continue
                        want = os.path.join(od, o) if o else \
                            os.path.join(od, os.path.relpath(os.path.splitext(src)[0], e["outbase"]))
                        if e["names"] or os.path.normpath(want) == stem:
                            out.append((src, e["label"], e["writer"]))
            seen, found = set(), []
            # A source is one on disk, or one made earlier in this call, which script() then reads as
            # made (a source downloaded first is unreadable, #2869: it was left out, so the tool built
            # from it was read as it was on disk). A native build's sources are checked above.
            for src, how, writer in out:
                there = os.path.isfile(src) or bool(self.made_from(src)) or any(
                    self.native_builds(o, os.path.realpath(src)) for o in natives)
                if src not in seen and os.path.realpath(src) != real and there:  # never the output itself
                    seen.add(src)
                    found.append((src, how, writer))
            return found

        def tsc_built(self, e, real, stem, ext):
            """built_from for one tsc run: each source a config builds to real."""
            out = []
            for c in e["configs"]:
                outdir = os.path.realpath(c["outDir"]) if c.get("outDir") else None
                if outdir:
                    if not real.startswith(outdir + os.sep):
                        continue
                    if "root" not in c:
                        c["root"] = self.tsc_roots(c)
                    if not c["root"]:
                        continue
                    rel = stem[len(outdir) + 1:]
                    out += [os.path.join(c["root"], rel + x) for x in BUILT_FROM[ext]]
                else:
                    # No output folder: each output sits beside its source, which the build takes in.
                    within = c.get("configDir") or (os.path.commonpath([os.path.dirname(f) for f in c["files"]])
                                                    if c.get("files") else None)
                    if within and real.startswith(os.path.realpath(within) + os.sep):
                        out += [stem + x for x in BUILT_FROM[ext] if x != ext]
            return out

        # ---- Files a command names without writing them out (claude-config#3251) ----------------
        #
        # Three shapes the gate judged without opening the files involved, each measured on
        # 2026-11-18 through the suite's harness: a pattern (`npx playwright test
        # 'tests/*.spec.js'`, `node run-tests.js tests/*.spec.js`) named no file, so nothing was
        # read; a package script's own command (`"test:one": "playwright test tests/job.spec.js"`)
        # had the files it hands a bare runner read only for the words after the script's name
        # (#3143); and a script run through a workspace selector (`pnpm --filter web test`) was
        # never looked up, the selector being read as the script's name or skipped as an option.
        # Each reading here is one more, after the ones there were, so it can only refuse more.

        def unread_typed(self, why):
            """why, recorded as something the gate could not read (unfollow), for a typed command;
            None in a script on disk, where what cannot be worked out is left alone as an unread
            feed is (fed_reason)."""
            return None if self.sh_in_script() else self.unfollow(why)

        def pattern_bare(self, word):
            """Whether the pattern word stands somewhere in the text being read as a word of its
            own outside quotes, where the shell replaces it with its matches before the program
            starts. Told by what stands right around it: a quote on either side, or no such word
            in the text at all (a value a variable carried), is not bare. A word after a package
            script's name counts as bare however it was typed: the package manager adds it to the
            script's command for a shell to read, quoted by some and not by others.

            A word glued to the `<` that feeds a program is bare too (claude-config#3600): the
            shell fills in `<?.sh` as it does `< ?.sh`, zsh feeding the program every match and
            bash the file where there is one (measured with stand in scripts), and the command
            is read once more with a space each side of its redirections (the gate's
            judge_unglued), where the pattern is a word of its own. Only a `<` or `0<` of the
            input: a here string, a heredoc's end word and another descriptor's redirection
            feed it no file the pattern matches."""
            handed = self.shell.get("handed")
            if handed and word in handed[-1]:
                return True
            text = self.shell.get("text") or ""
            for m in re.finditer(re.escape(word), text):
                before = text[m.start() - 1] if m.start() else " "
                after = text[m.end()] if m.end() < len(text) else " "
                if after in " \t\n;&|)<>" and (before in " \t\n;&|(" or FED_GLUED.search(text[:m.start()])):
                    return True
            return False

        def patterned(self, words, d, runner=False, arguments=False):
            """(words with each pattern among them replaced by the files it matches, the reason a
            pattern could not be expanded or None). The shell replaces an unquoted pattern with its
            matches before the program starts, and a runner handed a quoted one expands it itself,
            so either way the matches are what runs. runner says the program is a package a
            launcher or a package script runs, the one kind read as expanding a quoted pattern
            itself. Handed to any other program a quoted pattern is that program's own text, a
            pathspec or a filter far more often than files it runs (pattern_bare): the first build
            expanded those too, and over this Mac's past commands that refused seven harmless
            ones, among them this repository's tests/test-undated-measurements.sh, whose `bash
            "$root/.../repo-files.sh" "$root" '*.md'` had CLAUDE.md read as a script bash may run.
            A pattern is a word holding * ? [ or { that
            names no file as it stands; an option, a word holding a variable and a pattern matching
            nothing stay as written, as the shell leaves a pattern with no match. A word starting
            with a dash is an option only where the program still reads its own (dash_pattern, for
            which arguments says what it says to dash_named, claude-config#3600). So does a word
            holding white space or a parenthesis, which is code or text a program is handed
            (`x[0] = f(*a)`, `SELECT * FROM t`) far more often than a path, and would otherwise
            have the folder listed, and a typed command refused in a very large one, for nothing."""
            if not any(PATTERN_CHARS.search(w) for w in words[1:]):
                return words, None
            dashed = self.dash_pattern(words, d, arguments)
            out = [words[0]]
            for i, w in enumerate(words[1:], 1):
                if (w[:1] in "-+" and i not in dashed) or not PATTERN_CHARS.search(w) or re.search(r"[$`<>\s()]", w) \
                        or self.is_file(self.resolve(w, d)) or not (runner or self.pattern_bare(w)):
                    out.append(w)
                    continue
                got = self.pattern_matches(w, d)
                if got is None:
                    why = self.unread_typed(
                        f"the pattern {w} matches more than {PATTERN_FILES} files, or sits in a folder of more "
                        f"than {PATTERN_VISITS} entries, so the files it hands the program were not read and "
                        "whether one of them posts cannot be checked. Name the files, or a narrower pattern")
                    if why:
                        return words, why
                out.extend(got or [w])
            return out, None

        def feeds_next(self, word):
            """Whether word is a redirection that feeds the program the file the next word names."""
            m = self.sw.REDIRECT_WORD.match(word)
            return bool(m and not m.group(1) and FEEDS.match(word))

        def fed_patterned(self, words, d, runner, arguments):
            """words once for each match, after the first, of a pattern that follows `<`, with
            that match alone in the pattern's place. zsh feeds the program every match in turn
            (measured with stand in scripts: `bash < -?.sh` ran each file the pattern names),
            and once a pattern is filled in only its first match stands where a fed file is
            looked for: the rest read as the program's options or arguments. So each later
            match is read as the one file fed, which the first already is."""
            for i, w in enumerate(words[1:], 1):
                if PATTERN_CHARS.search(w) and self.feeds_next(words[i - 1]):
                    for found in self.patterned([words[0], words[i - 1], w], d, runner, arguments)[0][3:]:
                        yield words[:i] + [found] + words[i + 1:]

        # ---- A file whose name starts with a dash (#3600) -----------------------------------------
        #
        # Measured on main at e4cf5e9919 on 2026-11-25, with stand in scripts that only wrote a
        # marker: `bash -- -sends.sh` and `bash - -sends.sh` ran the file named -sends.sh, as sh,
        # zsh, dash and ksh did, and so did `bash < -sends.sh`, `source -- -sends.sh` (bash, sh
        # and zsh), `ruby -- -post.rb`, `perl -- -post.pl`, `bun -- -post.js` and `deno run --
        # -post.js`; a script that runs the file it is handed ran one named so (`bash runs.sh
        # -sends.sh`, where runs.sh is `bash -- "$1"`). Each passed where the file posts: every
        # word starting with a dash was taken for an option and never read as a file, and
        # `source -- sends.sh` read the word -- for the file, so no file at all. (`python3 --
        # -post.py` is read since #3539, by py_own_reading in lib/py-file-runs.py.)

        def dash_file(self, word, d, lone=True):
            """Whether word starts with a dash and names a file to read in the folder d: the
            words - and -- too, each a name a file can have. lone False leaves out a dash alone,
            for a place where the program takes one for its input."""
            return word[:1] == "-" and (lone or word != "-") and len(word) <= DASH_NAME_MAX \
                and "\0" not in word and "\n" not in word and self.is_file(self.resolve(word, d))

        def dash_named(self, words, d, arguments=False):
            """words with ./ put in front of each word that starts with a dash, names a file on
            disk, and stands where the program reads no option of its own; words itself where
            there is none. Such a word is a file the program runs or is handed, and spelled
            with ./ the gate's readers take it for one. The caller (the gate's every_file)
            reads the words so first and then as they were written, so this can only refuse
            more.

            A program reads no option of its own after `--`, after a lone `-` (which ends a
            shell's options as -- does, and is the code on its input for the rest, whose
            arguments follow), or after the word in its script's place by the gate's table of
            options (operands), every word after which is the script's argument. arguments says
            every word here is an argument already, of code given by an option or of a package
            a launcher runs. A file fed on the input by a redirection is a file wherever it
            stands. A word before those places is an option whatever file shares its name:
            `bash -x calm.sh` runs calm.sh and reads no file named -x.

            The words -- and - past those places are files too. A shell ran the file named -
            in its script's place (`bash -- -`, `bash - -`), and ruby, perl, node and python3
            read their input there (measured 2026-12-01), so a dash alone in the script's
            place is a file for a shell only; among a script's arguments, or fed with <, it is
            one for every program."""
            out = None
            for i, at, lone in self.dash_places(words, arguments):
                if self.dash_file(words[i][at:], d, lone):
                    out = out or list(words)
                    out[i] = words[i][:at] + "./" + words[i][at:]
            return out or words

        def dash_places(self, words, arguments=False):
            """Each place among words where a word that starts with a dash is no option of the
            program's (dash_named): (where the word is, where the name starts in it, whether a
            dash alone is a file there)."""
            slot = None if arguments else self.operands(words)[0]
            shell = self.family(os.path.basename(words[0])) == "shell"
            # past: the script's place is behind, so every word left is an argument.
            over, past, fed = arguments, arguments, False
            for i, w in enumerate(words[1:], 1):
                m = self.sw.REDIRECT_WORD.match(w)
                if m:
                    feeds = bool(FEEDS.match(w))
                    if feeds and m.group(1):
                        yield i, m.start(1), True
                    fed = feeds and not m.group(1)
                elif fed or over:
                    yield i, 0, fed or past or shell
                    past, fed = past or not fed, False
                elif w in ("--", "-") or w == slot:
                    over = True
                    past = w != "--" and (w == slot or not shell)

        def dash_pattern(self, words, d, arguments):
            """The places among words where a word that starts with a dash is a file pattern
            the shell fills in (patterned): where the program reads no option of its own
            (dash_places), in a folder holding a name that starts with a dash. A folder holding
            none has nothing such a pattern matches, so an option that only looks like one
            (`--include=*.py`) costs one listing and is never refused for the folder's size."""
            if not any(w[:1] == "-" and PATTERN_CHARS.search(w) for w in words[1:]):
                return ()
            try:
                if not any(n.startswith("-") for n in os.listdir(self.resolve(".", d))):
                    return ()
            except OSError:
                return ()
            return {i for i, at, _ in self.dash_places(words, arguments) if not at}

        def sourced_pattern(self, words, d, read):
            """The reason a file `source` or `.` is handed by a pattern posts, or None
            (claude-config#3600): `source pos*.sh` and `source -- -pos*.sh` ran the file the
            pattern names in bash and zsh (measured 2026-12-01), and no pattern there was
            read. The shell fills the pattern in before the builtin starts; the first match is
            the file it reads and the rest its arguments, and every match is read (read), so
            more is read than runs. The pattern is the first word, or the one after --, and it
            is expanded as one handed to any other program is (patterned). A name that starts
            with a dash can stand in either place: zsh's source reads no option, so it ran the
            file `source -pos*.sh` names (measured), which bash refuses as an option."""
            at = 2 if len(words) > 2 and words[1] == "--" else 1
            more, unread = self.patterned([words[0], words[at]], d, False, True)
            if unread:
                return unread
            for n, found in enumerate(more[1:] if more[1:] != [words[at]] else ()):
                reason = read("./" + found if found.startswith("-") else found)
                if reason and n:
                    # Not the file the builtin reads: it stays refused, as a check not made.
                    return self.unseen_run(
                        f"{reason}; {words[0]} runs the first file the pattern matches and hands it the "
                        "rest, this one among them, and the gate did not check whether the first runs "
                        "what it is handed")
                if reason:
                    return reason
            return None

        def source_past_dashes(self, words, text, judge):
            """The reason `source -- FILE` or `. -- FILE` posts, or None (claude-config#3600).
            bash, sh and zsh take the word after -- for the file whatever it starts with
            (measured 2026-11-25), and the gate read the word -- as the file, so nothing. The
            command is spelled again without the --, with ./ in front of a name that starts
            with a dash, from its words as written (py_respelled in lib/py-file-runs.py, which
            uses a spelling only once the gate's reader gives back the words it was built for),
            and that text is judged as the command itself is (judge). Where no spelling reads
            back, what it sources is refused as unread where typed. The caller reads the
            command as written afterwards, as before, so this can only refuse more."""
            if len(words) < 3 or words[1] != "--":
                return None

            def spell(ws):
                if len(ws) < 3 or ws[1] != "--":
                    return None
                dashed = ws[2].lstrip("'\"").startswith("-")
                return ws[:1] + [("./" if dashed else "") + ws[2]] + ws[3:]

            again = self.py_respelled(text, spell(words), spell)
            if again is None:
                return self.unread_typed(
                    f"{words[0]} is handed -- and then the file it runs, which the gate cannot spell out as a "
                    "command it reads, so that file is not read and whether it posts cannot be checked "
                    f"(claude-config#3600). Name the file right after {words[0]}, with ./ in front of a name "
                    "that starts with a dash")
            return judge(again)

        @staticmethod
        def braces(word):
            """word with each {a,b} written out, as a list, or None past 64 alternatives. A brace
            holding no comma, or one that never closes, is text."""
            out, todo = [], [word]
            while todo:
                w = todo.pop()
                m = re.search(r"\{([^{}]*,[^{}]*)\}", w)
                if not m:
                    out.append(w)
                    continue
                todo += [w[:m.start()] + alt + w[m.end():] for alt in reversed(m.group(1).split(","))]
                if len(todo) + len(out) > 64:
                    return None
            return out

        def pattern_matches(self, word, d):
            """The files a pattern matches, each written as the pattern writes its folders, or None
            where there are more than PATTERN_FILES of them or the walk looks at more than
            PATTERN_VISITS entries. Matched as the shell matches: * ? and [ ] within one name, a name
            starting with a dot only where the pattern writes the dot, ** for any depth of folders
            (zsh, and bash with globstar), below which node_modules and dot folders are not entered."""
            alts = self.braces(word)
            if alts is None:
                return None
            found, budget = [], [PATTERN_VISITS]
            for alt in alts:
                if not re.search(r"[*?\[]", alt):
                    if self.is_file(self.resolve(alt, d)):
                        found.append(alt)
                    continue
                shown = "/" if alt.startswith("/") else ""
                if not self.pattern_walk(shown, [p for p in alt.split("/") if p], d, found, budget):
                    return None
            return list(dict.fromkeys(found))

        def pattern_walk(self, shown, parts, d, found, budget):
            """pattern_matches for the parts of one pattern left to match below the folder shown
            ("" for where the command runs, else ending in a slash); False once over a limit."""
            if not parts:
                return True
            head, rest = parts[0], parts[1:]
            if not re.search(r"[*?\[]", head):
                path = shown + head
                if rest:
                    return not os.path.isdir(self.resolve(path, d)) or self.pattern_walk(path + "/", rest, d, found, budget)
                if self.is_file(self.resolve(path, d)):
                    found.append(path)
                return len(found) <= PATTERN_FILES
            try:
                names = sorted(os.listdir(self.resolve(shown or ".", d)))
            except OSError:
                return True
            budget[0] -= len(names)
            if budget[0] < 0:
                return False
            if head == "**":
                if rest and not self.pattern_walk(shown, rest, d, found, budget):
                    return False
                for n in names:
                    if n.startswith(".") or n in PATTERN_SKIP:
                        continue
                    full = self.resolve(shown + n, d)
                    if os.path.isdir(full) and not os.path.islink(full):
                        if not self.pattern_walk(shown + n + "/", parts, d, found, budget):
                            return False
                    elif not rest and self.is_file(full):
                        found.append(shown + n)
                return len(found) <= PATTERN_FILES
            for n in names:
                if (n.startswith(".") and not head.startswith(".")) or not fnmatch.fnmatchcase(n, head):
                    continue
                full = self.resolve(shown + n, d)
                if rest:
                    if os.path.isdir(full) and not self.pattern_walk(shown + n + "/", rest, d, found, budget):
                        return False
                elif self.is_file(full):
                    found.append(shown + n)
                    if len(found) > PATTERN_FILES:
                        return False
            return True

        def script_own(self, words):
            """(what runs it, the program and every word it is given) where this command is one a
            package script runs (pkg_scripts, which package() keeps while it reads a script's
            command, a shell script that command runs included) and its program is named bare and
            may be the package's own, else None. The package manager runs a script with
            node_modules/.bin in front of the PATH, so a bare name there is the package a launcher
            would run, and it is read as one handed its words (package_run): the files among them
            are opened. #3143 read it that way only for the words after the script's name, so
            `"test:one": "playwright test tests/job.spec.js"` passed run as `npm run test:one`.
            A shell builtin, a reserved word and a program in one of the system's own folders, such
            as cp, cat or git, are no package, and are judged as before."""
            if not self.pkg_scripts or not words or "/" in words[0]:
                return None
            name = words[0]
            if not name or re.search(r"[$`=<>(){}\s]", name) or name in SH_WORDS:
                return None
            if any(os.path.isfile(os.path.join(p, name)) for p in SYSTEM_DIRS):
                return None
            return f"the package script {self.pkg_scripts[-1]}", list(words)

        def workspace_words(self, name, words):
            """(the selectors, the packager's command with them taken out as one list of words for
            each way it can be read, whether every workspace is selected) for a package manager's
            words that choose workspaces, else None. pnpm: --filter or -F, with = or the next word,
            and -r or --recursive. npm: -w or --workspace, with = or the next word, and --workspaces
            or -ws; npm reads them before or after the script's name. yarn: `workspace NAME` then any
            yarn command, and `workspaces foreach` or `workspaces run` for all of them; foreach's own
            options may take a value, so the command is read from each word after it that is no
            option, one of which is where it starts."""
            if name == "yarn":
                k = 1
                while k < len(words) and words[k].startswith("-"):
                    k += 1
                if words[k:k + 1] == ["workspace"] and len(words) > k + 2:
                    return [words[k + 1]], [["yarn"] + words[k + 2:]], False
                if words[k:k + 1] == ["workspaces"] and len(words) > k + 2:
                    after = words[k + 2:] if words[k + 1] == "foreach" else words[k + 1:]
                    return [], [["yarn"] + after[p:] for p in range(len(after)) if not after[p].startswith("-")], True
                return None
            one = {"pnpm": ("--filter", "-F"), "npm": ("--workspace", "-w")}.get(name, ())
            every_opts = {"pnpm": ("-r", "--recursive"), "npm": ("--workspaces", "-ws")}.get(name, ())
            selectors, rest, every, k = [], [words[0]], False, 1
            while k < len(words):
                w = words[k]
                opt, eq, val = w.partition("=")
                if w == "--":
                    rest += words[k:]
                    break
                if opt in one:
                    if eq:
                        selectors.append(val)
                    elif k + 1 < len(words):
                        selectors.append(words[k + 1])
                        k += 1
                elif w in every_opts:
                    every = True
                else:
                    rest.append(w)
                k += 1
            return (selectors, [rest], every) if selectors or every else None

        def workspace_root(self, where):
            """The nearest folder at or above where that declares workspaces (a pnpm-workspace.yaml,
            or a package.json holding "workspaces"), else the nearest one holding a package.json,
            else None."""
            cur, nearest = os.path.abspath(where or os.getcwd()), None
            while True:
                pkg = os.path.join(cur, "package.json")
                if os.path.isfile(os.path.join(cur, "pnpm-workspace.yaml")):
                    return cur
                if os.path.isfile(pkg):
                    nearest = nearest or cur
                    try:
                        with open(pkg, "rb") as f:
                            if b'"workspaces"' in f.read(MAX_PACKAGE_JSON):
                                return cur
                    except OSError:
                        pass
                parent = os.path.dirname(cur)
                if parent == cur:
                    return nearest
                cur = parent

        def workspace_packages(self, root):
            """(folder, name) for each package.json at or under root, node_modules and dot folders
            left out, or None where that is more than WORKSPACE_VISITS entries to look at. Every
            folder a workspace list can name under the root is among them, so matching a selector
            against these reads no fewer workspaces than the package manager runs."""
            out, todo, seen = [], [root], 0
            while todo:
                cur = todo.pop()
                try:
                    names = sorted(os.listdir(cur))
                except OSError:
                    continue
                seen += len(names)
                if seen > WORKSPACE_VISITS:
                    return None
                for n in names:
                    full = os.path.join(cur, n)
                    if n == "package.json":
                        try:
                            with open(full, "rb") as f:
                                body = json.loads(f.read(MAX_PACKAGE_JSON).decode("utf-8", "replace"))
                            named = body.get("name") if isinstance(body, dict) else None
                        except (OSError, ValueError):
                            named = None
                        out.append((cur, named if isinstance(named, str) else ""))
                    elif not n.startswith(".") and n not in PATTERN_SKIP and os.path.isdir(full) \
                            and not os.path.islink(full):
                        todo.append(full)
            return out

        def package_selected(self, name, words, d, depth):
            """The reason a package script run through a workspace selector posts, or None
            (workspace_words). The script is judged by package() in each folder the selectors
            choose, with the selector taken out of the words, so the words after the script's name
            are handed to it as they are run in its own folder. A selector that is one plain name or
            path chooses the packages of that name (pnpm also takes a bare name for a scoped one,
            @scope/name), the one in that folder and those under it; any other selector (a pattern,
            `...name`, a change since a commit) chooses them all, as a run of every workspace does,
            which reads more than runs and never less. A plain selector matching nothing runs
            nothing. Where the workspaces cannot be listed the typed command is refused as unread."""
            got = self.workspace_words(name, words)
            if got is None or depth >= self.pkg_max_depth:
                return None
            selectors, rests, every = got
            where, kept = d, []
            for rest in rests:
                out, k = [rest[0]], 1
                while k < len(rest):
                    opt, eq, val = rest[k].partition("=")
                    if opt in self.pkg_dir_opts and (eq or k + 1 < len(rest)):
                        where = self.resolve(val if eq else rest[k + 1], d)
                        k += 1 if eq else 2
                        continue
                    out.append(rest[k])
                    k += 1
                kept.append(out)
            root = self.workspace_root(where)
            if root is None:
                return None
            pkgs = self.workspace_packages(root)
            if pkgs is None:
                return self.unread_typed(
                    f"{name} chooses workspaces under {root}, which holds more than {WORKSPACE_VISITS} entries "
                    "outside node_modules, so its workspaces could not be listed and the script it runs in "
                    "them was not read. Run the script from the workspace's own folder")
            chosen = list(pkgs) if every else []
            for s in selectors:
                if not WORKSPACE_PLAIN.fullmatch(s) or "..." in s:
                    chosen = list(pkgs)
                    break
                folders = {os.path.realpath(self.resolve(s, where)), os.path.realpath(os.path.join(root, s))}
                for folder, named in pkgs:
                    real = os.path.realpath(folder)
                    if named == s or (name == "pnpm" and "/" not in s and named.endswith("/" + s)) \
                            or any(real == f or real.startswith(f + os.sep) for f in folders):
                        chosen.append((folder, named))
            for folder, named in dict.fromkeys(chosen):
                for rest in kept:
                    key = (folder, tuple(rest))
                    if key in self.pkg_selecting:
                        continue  # the script that is being read runs this one again: nothing new
                    self.pkg_selecting.add(key)
                    try:
                        reason = self.package(name, rest, folder, depth)
                    finally:
                        self.pkg_selecting.discard(key)
                    if reason:
                        return f"{name} runs it in the workspace {named or folder}: {reason}"
            return None

    ProgramRuns.pkg_dir_opts = frozenset(pkg_dir_opts)
    ProgramRuns.pkg_max_depth = max_depth
    return ProgramRuns

