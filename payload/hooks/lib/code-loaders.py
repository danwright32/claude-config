"""Code a command loads without naming it as a script, for the Slack drafts gate (claude-config#2912,
#2977, #2978).

Before these, four routes ran a file the gate never read:

  * A PHP include (#2978): `php -r 'include "post.php";'` passed with post.php naming an endpoint,
    with -i in front too. Each include, include_once, require and require_once is now followed as a
    JavaScript or Python import is (php_includes), in code given by -r, -B, -R or -E and in a PHP
    script, and one whose path is not a literal string is refused, since the gate cannot tell what
    it names.
  * NODE_OPTIONS (#2912): node loads every --require, --import and loader it names before anything
    else, so `NODE_OPTIONS='--require ./post.mjs' node -e 1` ran post.mjs unread. Each file its value
    names is now read as code, whatever program the command runs, since any of them can start node
    (node_options).
  * A name perl's <> opens as a command (#2912): perl opens each name it is handed with the two
    argument open, which runs a name starting or ending in | as a command. Such a name was judged
    only where a file naming an endpoint was also handed to the code, and never where a glob the
    shell expands named it. Each is now judged as a command line (perl_pipe_names), and where perl
    opens what it is handed, a name built by a substitution, backquotes or a brace expansion is
    refused, as what it becomes cannot be seen, and one from a variable the gate cannot work out is
    refused with the #2683 switch on, as a file run by such a path is.
  * A file with a NUL in its first line run by zsh or dash (#2977): bash, sh and ksh refuse to run
    it, so #2892 only searched it for an endpoint, but zsh and dash run it. It is now read as the
    shell running it reads it (nul_reading).

And one more since (claude-config#3600): input run after the code a program was given. `node -i -e
CODE < post.js` and `perl -d -e CODE < post.pl` go on to run what they are fed once the code ends,
and none of it was read (input_after_code).

slack_drafts_only_gate.py loads this file and gives its Judge the class make() returns as a base, as
it does lib/program-runs.py's, so the methods use the Judge's own readers (line, script, sh_value,
sh_word_end, sh_cwd, is_file, content, made, shell, unfollow).
"""
import glob
import os
import re

# One PHP token the include reading must step over, or a name: a string (an unclosed one runs to the
# end), a comment (a // or # one ends at a line break or at ?>, which also ends the code), the tag
# that ends the code, the start of a heredoc, or a word.
PHP_LEX = re.compile(r"""'(?:[^'\\]|\\.)*'?|"(?:[^"\\]|\\.)*"?|/\*.*?(?:\*/|\Z)|(?://|\#(?!\[))(?:[^\n?]|\?(?!>))*"""
                     r"""|\?>|<<<|([A-Za-z_]\w*)""", re.S)
PHP_WORD = re.compile(r"([A-Za-z_]\w*)")
# What follows <<<: the label of a heredoc, or a nowdoc's in single quotes, ending its line.
PHP_DOC_LABEL = re.compile(r"""[ \t]*(["']?)([A-Za-z_]\w*)\1[ \t]*\r?\n""")
PHP_INCLUDES = frozenset({"include", "include_once", "require", "require_once"})
# The one shape of include whose path is certain: a single string with no variable and no escape in
# it (a single quoted one may hold \' and \\), bracketed or not, ending the statement or expression.
_PHP_STRING = r"""'(?:[^'\\]|\\['\\])*'|"[^"\\$]*\""""
PHP_LITERAL = re.compile(rf"""\s*(?:\(\s*({_PHP_STRING})\s*\)|({_PHP_STRING}))\s*(?=[;),]|\?>|\Z)""")
PHP_OPEN = re.compile(r"<\?(?:php\b|=)?", re.I)
PHP_CODE_OPTIONS = ("-r", "-B", "-R", "-E")
PHP_BANG = re.compile(r"^#!.*\bphp\b")
# What a name given to perl's <> must look like for the two argument open to run it as a command.
PERL_PIPE = re.compile(r"^\s*\||\|\s*$")
# perl code that reads the names it is handed through <>'s two argument open: <> (never <<>>, whose
# three argument open runs nothing), <ARGV>, readline(ARGV), eof() and the like; $ARGV and @ARGV are
# only the name and the list (#2912).
PERL_READS_HANDED = re.compile(r"(?<!<)<\s*(?:ARGV\s*)?>(?!>)|(?<![$@\w])ARGV\b|\beof\s*\(\s*\)")
# A brace expansion bash makes of an unquoted word, {a,b} or {1..3}, which hands perl names the gate
# does not see written (#2912).
PERL_BRACE = re.compile(r"\{[^{}\s]*(?:,|\.\.)[^{}\s]*\}")
# A variable's own value, which a command adding to it keeps (NODE_OPTIONS="$NODE_OPTIONS ...").
NODE_SELF = re.compile(r"\$\{NODE_OPTIONS\}|\$NODE_OPTIONS(?!\w)")
# One assignment of NODE_OPTIONS among a command's leading assignments.
NODE_ASSIGN = re.compile(r"(?<![\w$])NODE_OPTIONS\+?=")
# Each word of NODE_OPTIONS, which node splits at white space outside double quotes.
NODE_WORD = re.compile(r'"([^"]*)"|(\S+)')
# An option that has a program given code go on to run its input as code once that code ends
# (input_after_code, claude-config#3600), by the program's name: the words that are the option for
# node, and for perl a run of letters holding d before any letter that takes the rest of its word
# (-d, -de, -wd, -d:Trace; never -Mdiagnostics, whose d is part of -M's value).
INPUT_AFTER_CODE = {
    "node": re.compile(r"-i|--interactive"),
    "nodejs": re.compile(r"-i|--interactive"),
    "perl": re.compile(r"-[^-CDEFIMVeimx\W]*d.*", re.S),
}
# The shells that refuse to run a file with a NUL in its first line ("cannot execute binary file",
# measured 2026-11-14 with /bin/bash 3.2, /bin/sh, which runs bash, and /bin/ksh). zsh 5.9 and
# /bin/dash run it. A file run by its path with no #! is refused by the kernel and then by bash, zsh
# and dash alike ("exec format error"), so it is read as bash's.
NUL_REFUSERS = frozenset({"bash", "ksh"})


def make(shell_bang, assign, marker, unknown_dir, max_depth, runs_refused):
    """The base class for the gate's Judge (module docstring). shell_bang is its SHELL_BANG, assign its
    CURL_ASSIGN (an assignment at a command's start, past export, env and the like), marker its
    MARKER, unknown_dir its SH_UNKNOWN_DIR, max_depth its MAX_DEPTH and runs_refused its
    unworked_paths_refused, the #2683 switch."""

    class CodeLoaders:
        # ---- PHP includes (#2978) -----------------------------------------------------------------

        @staticmethod
        def php_codes(words):
            """The code each of php's code options is given (-r, -B, -R and -E, separate or glued), in
            the order written: php runs -B's before the input, -R's for each line and -E's after."""
            out, k = [], 1
            while k < len(words):
                w = words[k]
                if w in PHP_CODE_OPTIONS and k + 1 < len(words):
                    out.append(words[k + 1])
                    k += 2
                    continue
                if w[:2] in PHP_CODE_OPTIONS and len(w) > 2:
                    out.append(w[2:])
                k += 1
            return out

        @staticmethod
        def php_lang(first):
            """"php" for a script whose #! names php, else None."""
            return "php" if PHP_BANG.match(first) else None

        def php_includes(self, text, cur_dir, root, tagged):
            """(the include as written, the files it runs, False where it names a file that is not
            there, or "path" where its path is not a literal) for each include in PHP code. tagged is
            True for a file, whose code is only what is inside <?php ... ?>, the rest page text it
            prints; code given inline is code throughout.

            PHP looks for a path with no folder in it on its include path ("." first, the folder it
            runs in, root) and then in the including file's own folder (cur_dir); one starting ./ or
            ../ is from the folder it runs in alone; a path from / is itself. Each place it may be is
            followed, so a file found in either is read. An include whose path is assembled when it
            runs (a variable, a concatenation, __DIR__, an escape in a double quoted string) cannot be
            followed, and is refused rather than passed (the issue's decision). A word include inside
            a string or a comment is not one, nor is a variable, method or namespaced name spelt so."""
            code, i, n, heredoc = not tagged, 0, len(text), False
            doc_end = n
            while i < n:
                if not code:
                    m = PHP_OPEN.search(text, i)
                    if not m:
                        return
                    code, i = True, m.end()
                    continue
                # A heredoc's text can run code ({${...}}), so up to its closing label every word in
                # it is a token, no quote starts a string that could hide an include and no ?> ends
                # the code (an apostrophe in its text would otherwise swallow the rest); past the
                # label the code is read as before. One whose end cannot be found reads so to the end.
                m = PHP_WORD.search(text, i, doc_end) if heredoc else PHP_LEX.search(text, i)
                if heredoc and not m:
                    heredoc, i, doc_end = False, doc_end, n
                    continue
                if not m:
                    return
                i = m.end()
                tok = m.group(0)
                if tok == "<<<":
                    label = PHP_DOC_LABEL.match(text, i)
                    close = label and re.compile(r"^[ \t]*%s(?!\w)" % label.group(2), re.M).search(text, label.end())
                    if close and label.group(1) == "'":
                        i = close.end()  # a nowdoc's text is never code
                        continue
                    heredoc, doc_end = True, close.end() if close else n
                    continue
                if tok == "?>" or (tok[:1] in "/#" and not tok.startswith("/*") and text.startswith("?>", i)):
                    if not heredoc:
                        code = False
                    continue
                word = m.group(1)
                if not word or word.lower() not in PHP_INCLUDES:
                    continue
                before = text[max(0, m.start() - 2):m.start()]
                if before.endswith(("$", "\\")) or before in ("->", "::"):
                    continue  # a variable, a namespaced name or a method, not the statement
                lit = PHP_LITERAL.match(text, i)
                if not lit:
                    end = text.find(";", i)
                    yield f"{word}{text[i:end if end >= 0 else n].rstrip()}", "path"
                    continue
                raw = lit.group(1) or lit.group(2)
                path = raw[1:-1]
                if raw[0] == "'":
                    path = path.replace("\\'", "'").replace("\\\\", "\\")
                yield f"{word} {raw}", self.php_places(path, cur_dir, root)

        def php_places(self, path, cur_dir, root):
            """The files an include of path may run, by their real paths, or False where it is in
            none of the places PHP looks (php_includes)."""
            if path.startswith("/"):
                places = [path]
            elif path.startswith(("./", "../")) or path in (".", ".."):
                places = [os.path.join(root, path)]
            else:
                places = [os.path.join(root, path), os.path.join(cur_dir, path)]
            found = []
            for place in places:
                if self.is_file(place) and os.path.realpath(place) not in found:
                    found.append(os.path.realpath(place))
            return found or False

        # ---- NODE_OPTIONS (#2912) ------------------------------------------------------------------

        def node_options(self, text, d, depth):
            """The reason a command that sets NODE_OPTIONS loads a module that posts, or None. Every
            word of the value that is not an option, and the value glued to any option with =, is read
            as a module node may load (--require, --import, --loader and whatever loader node adds
            next), as JavaScript; a word naming no file is a package or a builtin, which is not ours to
            read. The session's own value, kept by `NODE_OPTIONS="$NODE_OPTIONS ..."`, loads the same
            for every node call, which the gate does not read either. A value the gate cannot work out
            is refused as not checked. Read wherever the command sets it, its own prefix, export, env
            or a plain assignment, whatever program the command runs."""
            if "NODE_OPTIONS" not in text:
                return None
            # Every assignment is read: the shell and env keep the last of `env NODE_OPTIONS=a
            # NODE_OPTIONS=b node`, which one search reached only through the pattern's greedy repeat
            # (measured 2026-11-14), so reading each one stops that depending on the pattern's shape,
            # and an earlier one node never gets costs only a refusal.
            # The assignment pattern ends at one NODE_OPTIONS= of a command's prefix, its assignments
            # before it included, so every NODE_OPTIONS= in what it matched is one of them.
            starts = [k.end() for m in re.finditer(assign % r"NODE_OPTIONS\+?", text, re.M)
                      for k in NODE_ASSIGN.finditer(text, m.start(), m.end())]
            for at in starts:
                raw = NODE_SELF.sub("", text[at:self.sh_word_end(text, at)])
                value = self.sh_value(raw, d) if raw else ""
                if value is None:
                    return self.unfollow("it sets NODE_OPTIONS, the modules node loads before any code it runs, to "
                                         "a value the gate cannot work out, so it cannot see what that loads")
                for quoted, plain in NODE_WORD.findall(value):
                    w = quoted or plain
                    if w.startswith("-"):
                        w = w.partition("=")[2]
                    if not w:
                        continue
                    names = len(self.held_names())
                    reason = self.script(w, d, depth, False, "js", f"the module {w}, which NODE_OPTIONS has node load,")
                    if reason:
                        return reason
                    if len(self.held_names()) > names:
                        # It shares a process with whatever node runs, which can read what it leaves on
                        # the global object, and that code is judged apart from it, so a name it holds
                        # only as data is refused as before (#2913, lessons review at 73967ea).
                        where, name = self.held_names()[names]
                        return (f"{where.rstrip(',')}, which posts to Slack (it names {name}, held there only as data, but "
                                "NODE_OPTIONS has node load it beside code judged apart from it, which can send it)")
            return None

        # ---- Input run after the code a program was given (#3600) ----------------------------------

        @staticmethod
        def input_after_code(name, options, read):
            """The reason a program given code by an option goes on to run input that posts, or
            None (claude-config#3600). Measured 2026-11-25 with stand in scripts that only wrote
            a marker: `node -i -e 1 < post.js` (node 22.22.2) ran the lines of post.js, with -i
            or --interactive before the code or after it, and with -p; `perl -d -e 1 < post.pl`
            and `perl -de 1` (perl 5.34.1) ran those of post.pl, the debugger reading its
            commands from the input where there is no terminal. Without the option neither ran
            its input, and the gate read none of it for either. ruby (2.6.10) has no such
            option: `ruby -e 1 < post.rb` and `ruby -e 1 - < post.rb` ran nothing fed.

            options are the program's words but the code itself, and read the gate's reading of
            what the command is fed on its input as code the program runs (its input_script).
            A word after -- is the code's argument and is not an option."""
            asks = INPUT_AFTER_CODE.get(name)
            if asks is None:
                return None
            for w in options:
                if w == "--":
                    break
                if asks.fullmatch(w):
                    reason = read()
                    return reason and (f"{name} is given {w}, so once the code it was given ends it goes on to "
                                       f"run what it reads on its input (claude-config#3600): {reason}")
            return None

        # ---- A name perl's <> runs as a command (#2912) --------------------------------------------

        def shell_names(self, word, d):
            """The names the shell hands a program for word: each name a glob in it matches on disk or
            in a file written earlier in this command, in the folder it is read from, or the word
            itself where it holds no glob or matches nothing (bash hands an unmatched glob on as
            written). After those, each name the glob matches among the files that only may be
            there (noted_beside): no shell may have made one, so it is listed with the others or
            with the word and never decides whether the word is (claude-config#3878)."""
            if not glob.has_magic(word):
                return [word]
            base = d or os.getcwd()
            names = []
            for found in glob.glob(os.path.join(glob.escape(base), word)):  # a [ or * in the folder is literal
                if os.path.isabs(word):
                    names.append(found)
                else:
                    rel = os.path.relpath(found, base)
                    names.append("./" + rel if word.startswith("./") else rel)
            folder = os.path.realpath(os.path.join(base, os.path.dirname(word)))
            pattern = _glob_regex(os.path.basename(word))

            def matched(reals):
                return [os.path.join(os.path.dirname(word), os.path.basename(made)) for made in reals
                        if os.path.dirname(made) == folder and re.fullmatch(pattern, os.path.basename(made))]
            names += matched(self.noted_files())
            return (names or [word]) + matched(self.noted_beside())

        def perl_opens_handed(self, words, skip):
            """Whether perl opens the names it is handed with <>'s two argument open: a switch -n, -p,
            -i, -a or -F (alone or in a cluster, before any letter that takes the rest of it), code that
            reads <>, <ARGV>, readline(ARGV) or eof() (never <<>>, whose open runs nothing), or code
            the gate is not given here (a script file, or its input), which may do either."""
            if not skip:
                return True
            for w in words[1:]:
                if w in skip:
                    break  # the code: what follows is handed to it
                if not w.startswith("-") or w.startswith("--"):
                    continue
                i = 1
                while i < len(w):
                    ch = w[i]
                    if ch in "npiaF":
                        return True  # -a implies -n, and -F implies -a (perl 5.20 on)
                    if ch == "0":
                        # -0 takes only octal digits, or x and hex ones, and the cluster goes on past
                        # them: -0777ne is -0777 then -n (lessons review at 1b81a0c).
                        i += 1
                        if i < len(w) and w[i] in "xX":
                            i += 1
                            while i < len(w) and w[i] in "0123456789abcdefABCDEF":
                                i += 1
                        else:
                            while i < len(w) and w[i] in "01234567":
                                i += 1
                        continue
                    if ch in "eEMmIxdDC":
                        break  # takes the rest of the word as its value
                    i += 1
            return any(PERL_READS_HANDED.search(code) for code in skip)

        def perl_pipe_names(self, words, skip, d, depth, text=None):
            """The reason a name perl is handed, which its <> opens as a command (a name starting or
            ending in |, two argument open), runs a command that posts, or None. Each word but the
            switches and the code (skip), and each name a glob in one expands to, is looked at, and
            the command such a name holds is judged as a command line. Where perl opens what it is
            handed (perl_opens_handed), a word the gate cannot work out, built from a substitution,
            backquotes or a brace expansion, is refused, as the name it becomes cannot be seen (#2912,
            the lessons review of #3010 at 73967ea: `perl -ne print "$(printf 'bash post.sh|')"`
            passed); one built only from a variable it does not know is refused with the #2683 switch
            on, as a file run by such a path is. text is the command as written."""
            raws = self.raw_words(text) if text is not None else None
            if raws is not None and self.perl_opens_handed(words, skip):
                # A word whose only unknown is a variable names a file the gate cannot read, as
                # `bash "$X/a.sh"` runs one, so it is refused only with the #2683 switch on (runs_refused,
                # pinned off in the gate suite). One the command builds itself, by a substitution,
                # backquotes or a brace expansion, is refused whatever the switch says.
                def built_here(r):
                    return bool(re.search(r"\$\(|`", r) or
                                PERL_BRACE.search(re.sub(r"'[^']*'|\"(?:[^\"\\]|\\.)*\"", "", r)))
                if len(raws) != len(words):
                    built = [r for r in raws[1:] if re.search(r"[$`{]", r) and (runs_refused() or built_here(r))]
                    if built:
                        return self.unfollow(f"perl opens the names it is handed with <>, which runs one starting "
                                             f"or ending in | as a command, and is handed {built[0]}, whose name the "
                                             "gate cannot line up with what it reads")
                else:
                    for w, r in zip(words[1:], raws[1:]):
                        if w in skip or w.startswith("-"):
                            continue
                        why = None
                        if re.search(r"[$`]", r):
                            v, splits = self.sh_word(r, self.sh_cwd(d), self.sh_source_var, self.shell["script"], False)
                            if (v is None or splits) and (runs_refused() or built_here(r)):
                                why = "built from what the gate cannot work out"
                        if why is None and PERL_BRACE.search(re.sub(r"'[^']*'|\"(?:[^\"\\]|\\.)*\"", "", r)):
                            why = "a brace expansion"
                        if why:
                            return self.unfollow(f"perl opens the names it is handed with <>, which runs one starting or "
                                                 f"ending in | as a command, and is handed {r}, {why}, so the name it "
                                                 "opens cannot be seen")
            for w in words[1:]:
                if w in skip or w.startswith("-"):
                    continue
                for name in self.shell_names(w, d):
                    if not PERL_PIPE.search(name):
                        continue
                    cmd = name.strip().strip("|").strip()
                    if not cmd:
                        continue
                    if depth >= max_depth:
                        # A name can hold the command that names it ("perl -ne print *|", which *
                        # matches), so the reading stops where the gate's other nesting does.
                        return self.unfollow(f"perl's <> opens {name!r} as a command nested deeper than "
                                             "the gate reads")
                    try:
                        inner = self.line(cmd, d, depth + 1, cmd)
                    except self.sw.Unreadable:
                        inner = self.unfollow(f"perl's <> opens {name!r} as a command the gate cannot read")
                    if inner:
                        return f"perl's <> opens {name!r} as a command, and that command posts: {inner}"
            return None

        # ---- A file with a NUL in its first line (#2977) ------------------------------------------

        def reading_shell(self, shell_hint, sourced, first):
            """The shell that reads a script as commands, as a name, or None where it cannot be told: a
            sourced file is read by the shell reading the text that sources it, which for the command
            line itself is the session's own, perhaps zsh; a file a shell is handed by that shell;
            one run by its path by the shell its #! names, and with no #! by the kernel, which runs a
            file with a NUL in its first line nowhere (read as bash's). sh is the shell /bin/sh runs."""
            if sourced:
                name = self.shell.get("program")
            elif isinstance(shell_hint, str):
                name = shell_hint
            else:
                m = shell_bang.match(first)
                name = (m.group(1) or "") + "sh" if m else "bash"
            if name == "sh":
                for link in ("/private/var/select/sh", "/bin/sh"):
                    if os.path.islink(link):
                        return os.path.basename(os.path.realpath(link))
                return None
            return name

        def nul_reading(self, word, real, d, depth, label, prog, sourced):
            """script_body() for a shell script holding a NUL in its first line, read as prog reads it
            (reading_shell), or False where prog refuses to run it and #2892's reading stands. dash
            drops each NUL and runs the rest, so the file is read with them dropped. zsh keeps a NUL
            inside its word, and a program's name ends there, so the file is read with them dropped for
            a script it runs that posts, and otherwise refused as one whose commands cannot be worked
            out; so is a file whose shell cannot be told. bash sourcing it runs the text before its
            first NUL and ksh refuses it whole (measured 2026-11-14); both are read as bash is, the
            text before the first NUL read as commands and the whole still searched for an endpoint,
            which for ksh only refuses more."""
            if prog in NUL_REFUSERS and not sourced:
                return False
            data = self.content(real)
            text = data.split(b"\0", 1)[0] if prog in NUL_REFUSERS else data.replace(b"\0", b"")
            text = text.decode("utf-8", "replace")
            try:
                self.next_script, self.next_on_disk = word, True
                # Its $0, as any script's (script_body, #2913): the word that ran it, or for a file
                # that is sourced the script that ran. Left unset, a cd built from $0 was not followed,
                # and what the file sourced after it was read from another folder (claude-config#3020).
                self.next_zero = self.shell.get("zero") if sourced else word
                self.next_cwd_known = self.sh_cwd(d) != unknown_dir
                self.next_program = prog
                inner = self.line(text, d, depth + 1, text)
            except self.sw.Unreadable:
                inner = None
            if inner:
                return f"{label} runs a command that posts: {inner}"
            hit = marker.search(data.replace(b"\0", b"").decode("utf-8", "replace"))
            if hit:
                return f"{label} posts to Slack (it names {hit.group(0)})"
            if prog in NUL_REFUSERS or prog == "dash":
                return None
            shell = prog or "the shell running it, which may be the session's own zsh,"
            return self.unfollow(f"{label} holds a NUL byte in its first line, and {shell} runs it keeping the NUL "
                                 "inside a word, where it ends a program's name, so the commands it runs cannot be "
                                 "worked out (claude-config#2977)")

    return CodeLoaders


def _glob_regex(pattern):
    """A regular expression matching a name as the shell's glob pattern does: * any run, ? one
    character, [...] a set; a name starting with . is matched only by a pattern starting with one."""
    out, i = [], 0
    if not pattern.startswith("."):
        out.append(r"(?!\.)")
    while i < len(pattern):
        c = pattern[i]
        if c == "*":
            out.append(".*")
        elif c == "?":
            out.append(".")
        elif c == "[":
            j = pattern.find("]", i + 2)
            if j < 0:
                out.append(re.escape(c))
            else:
                body = pattern[i + 1:j]
                out.append("[" + ("^" + body[1:] if body[:1] in "!^" else body).replace("\\", "\\\\") + "]")
                i = j
        else:
            out.append(re.escape(c))
        i += 1
    return "".join(out)
