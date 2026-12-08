"""One walk of a script's variables for every directory the script is read from, for the Slack
drafts gate (claude-config#4328).

Judge.sh_walk works out what is certain about the variables of a text. Its answer is asked for by
the text, the directory it is read from and whether that directory is certain, so a library sourced
from three directories was walked three times, each walk reading every command of it again. Nearly
every such walk comes to the same answer: a library that finds its files from BASH_SOURCE never
looks at the directory it runs in.

Here the first walk of a text is kept for every directory, where it never turned on its own. What
a walk can turn on beyond its text, its script word and its $0 and $1... (the key it is kept by):

  * The directory. Each place the walk's readers let it decide something counts one on the Judge's
    dir_reads: what pwd prints and where a relative cd goes (sh_subst), a relative path being
    resolved (resolve) or sourced (sh_source_word), whether a cd certainly works (sh_walk). A walk
    during which that count moved is kept for its own directory alone, as every walk was.
  * How deep it is, through the files it sources (sh_bound_in stops past the gate's depth). A walk
    that was cut short counts as one that turned on its directory, and the deepest it went ("rel")
    is kept, so it is given again only where that depth is still inside the limit.
  * A walk still being made, which a text that sources itself finds empty. One that met such a
    walk counts as having turned on its directory, and none is given again while a text it reads
    ("texts"), or its own, is still being walked.
  * Which files are there, a file an earlier command of the call makes included. Each answer the
    walk itself got is kept ("files", "tests") and asked again before the walk is given again.
  * The files it sources. Every reading of one (sh_bound_in) is kept as a call ("calls") and is
    MADE again, for the new directory, each time the walk is given again: that reads the file as
    it now is, counts the steps the walk would have counted, asks for the same walks of the files
    inside it, and its answer must be the one the first walk got. So must the functions known to
    evaluate their argument, after each reading and not only the last: the walk judges every
    command after a reading by them. So the gate takes the same steps, and keeps the same
    readings, as it did walking the text again. A kept walk found not to hold part way is walked
    afresh, after the readings already made again, which costs those readings' steps twice.

Where any of that does not hold the text is walked again, as before. A walk given again is the
first walk's answer with the one part that names the directory's certainty ("lost") written for
the new one.

The reader's cutting of a text into commands is shared the same way (read_once): the directory a
text is read from changes only the directory each command is given, so one cutting serves every
directory, with the directory written in.

Under a test run (HOOK_TESTS_RUNNING=1), SLACK_GATE_WALK_CHECK=1 has every walk given again also
made afresh, with no step counted, and the two compared, and every reading given from another
directory's cutting compared with a cutting of its own: WalkDiffers where they differ. Outside a
test run the setting is ignored.

slack_drafts_only_gate.py loads this file and gives its Judge the class make() returns as a base.
The methods use the Judge's own sh_walk, sh_bound_in, parsed, is_file, sh_path_test, sh_dir,
script_walk_key and sw, and its known_memo.
"""
import os


class WalkDiffers(BaseException):
    """Raised under SLACK_GATE_WALK_CHECK where a walk given again is not the walk made afresh. A
    BaseException, so nothing in the walk reads it as a script that could not be parsed."""


def nothing():
    """What a walk still being made is, for a text that sources itself on the way back in."""
    return {"regions": {}, "top": 0, "lost": [], "bodies": []}


def tail(known, cwd_known):
    """The spans a walk lost the directory in beyond the one a directory that is not certain
    starts it with."""
    return known["lost"][0 if cwd_known else 1:]


def checking():
    """Whether this run compares everything given again with the same thing made afresh."""
    return os.environ.get("HOOK_TESTS_RUNNING") == "1" and os.environ.get("SLACK_GATE_WALK_CHECK") == "1"


# A directory no text names, standing for whichever one a text is read from.
ANYWHERE = "/ any directory "


def read_once(read):
    """read(text, directory), which gives the reader's (commands of the text, their parts), made
    once for every directory the text is read from.

    The reader uses the directory for one thing, the directory it gives each command: the text
    starts there, and each cd joins its target to it or replaces it. So the text read from a
    directory standing for any (ANYWHERE) is the reading from a real one, with the real one
    written where ANYWHERE starts a command's directory. That holds where the real one is not
    empty (an empty one is the session's, which a cd replaces and never joins) and does not end
    in a slash (a join writes none after one), and it is used only where ANYWHERE is in neither
    the text nor the directory and the reading names it nowhere but at the start of a directory.
    Anything else is read as it was, and a text the reader cannot read raises as it did, every
    time it is asked for. Under SLACK_GATE_WALK_CHECK each reading given this way is also made
    afresh and compared (WalkDiffers)."""
    kept, checked, cut = {}, checking(), len(ANYWHERE)

    def reading(s, cwd):
        if not cwd or cwd.endswith("/") or ANYWHERE in s or ANYWHERE in cwd:
            return read(s, cwd)
        if s not in kept:
            cmds, where = read(s, ANYWHERE)
            kept[s] = (cmds, where) if all(
                ANYWHERE not in d or (d.startswith(ANYWHERE) and d[cut:cut + 1] in ("", "/") and ANYWHERE not in d[cut:])
                for d, _ in cmds) else None
        if kept[s] is None:
            return read(s, cwd)
        cmds, where = kept[s]
        got = [(cwd + d[cut:] if d.startswith(ANYWHERE) else d, t) for d, t in cmds], list(where)
        if checked and got != read(s, cwd):
            raise WalkDiffers("the reading of %r from %r given from one reading for every directory differs from "
                              "the reading made afresh" % (s[:200], cwd))
        return got

    return reading


def make(max_depth, unknown_dir):
    """The base class for the gate's Judge (module docstring), given its MAX_DEPTH and its
    SH_UNKNOWN_DIR."""
    checked = checking()

    class WalkOnce:
        def walk_start(self):
            """The Judge's own record of its walks, set as it is made. known_shared: the walk each
            kept answer is, where it is one kept for every directory. walk_shared: that walk, by
            (text, script word, $0 and $1...). walk_frames: the walks being made, innermost last.
            walk_open: how many walks of each text are being made. dir_reads: the count in the
            module docstring. walk_alone: above zero while a check walks afresh."""
            self.known_shared, self.walk_shared, self.walk_frames, self.walk_open = {}, {}, [], {}
            self.dir_reads = self.walk_alone = 0

        def walk_frame(self, depth):
            return {"depth": depth, "reads": self.dir_reads, "inside": 0, "fixed": False, "rel": 0,
                    "texts": set(), "calls": [], "files": [], "tests": [], "shape": None, "evals": None}

        def sh_known(self, s, cwd, script, cwd_known=True, depth=0):
            """sh_walk(), worked out once for each text, which is asked about from several places. A text
            that sources itself finds nothing certain on the way back in."""
            key = (s, cwd, script, cwd_known, self.script_walk_key(s))  # and its $0 and $1... (#3395)
            frame = self.walk_frames[-1] if self.walk_frames else None
            if frame is not None and not frame["inside"]:
                self.dir_reads += 1  # asked for by the walk itself: not a call it can make again
            if key not in self.known_memo:
                kind = (s, script, key[4])
                if self.walk_again(kind, key, depth) is None:
                    self.walk_first(kind, key, depth)
            if frame is not None:
                shared = self.known_shared.get(key)
                if shared is None:
                    self.dir_reads += 1  # a walk kept for its own directory, or one still being made
                else:
                    frame["texts"].add(s)
                    frame["texts"].update(shared["texts"])
                    if not frame["fixed"]:
                        frame["rel"] = max(frame["rel"], depth - frame["depth"] + shared["rel"])
            return self.known_memo[key]

        def walk_shut(self, s):
            if self.walk_open[s] == 1:
                del self.walk_open[s]
            else:
                self.walk_open[s] -= 1

        def walk_first(self, kind, key, depth):
            """Walk the text of key, keep the answer for the key, and for every directory where
            the walk turned on nothing but what kind holds."""
            s, cwd, script, cwd_known, _ = key
            frame = self.walk_frame(depth)
            self.known_memo[key] = nothing()
            self.walk_frames.append(frame)
            self.walk_open[s] = self.walk_open.get(s, 0) + 1
            try:
                got = self.sh_walk(s, cwd, script, cwd_known, depth)
            finally:
                self.walk_frames.pop()
                self.walk_shut(s)
            self.known_memo[key] = got
            if self.dir_reads != frame["reads"] or frame["shape"] is None:
                return got
            shared = self.walk_shared.get(kind)
            if shared is None:
                shared = self.walk_shared[kind] = {
                    "known": got, "tail": tail(got, cwd_known), "shape": frame["shape"], "evals": frame["evals"],
                    "calls": frame["calls"], "files": frame["files"], "tests": frame["tests"],
                    "rel": frame["rel"], "texts": frozenset(frame["texts"])}
            elif tail(got, cwd_known) != shared["tail"] or \
                    any(got[k] != shared["known"].get(k) for k in got if k != "lost"):
                return got  # not the kept walk's answer, so nothing says this one holds elsewhere
            self.known_shared[key] = shared
            return got

        def walk_again(self, kind, key, depth):
            """The kept walk of kind as the answer for key, kept for it too; None where there is
            none or it cannot be shown to hold for key (module docstring), with nothing kept."""
            shared = self.walk_shared.get(kind)
            s, cwd, script, cwd_known, _ = key
            if shared is None or self.walk_alone or depth + shared["rel"] > max_depth or s in self.walk_open or \
                    not self.walk_open.keys().isdisjoint(shared["texts"]):
                return None
            if any(self.is_file(p) != was for p, was in shared["files"]) or \
                    any(self.sh_path_test(flag, p) != was for flag, p, was in shared["tests"]):
                return None
            got = None
            self.known_memo[key] = nothing()
            self.walk_frames.append(self.walk_frame(depth))
            self.walk_open[s] = self.walk_open.get(s, 0) + 1
            try:
                got = self.walk_given(shared, s, cwd, cwd_known, depth)
            finally:
                # Where a reader raised, the empty answer stays kept for key, as it does where
                # sh_walk raises.
                self.walk_frames.pop()
                self.walk_shut(s)
            if got is None:
                del self.known_memo[key]
                return None
            self.known_memo[key], self.known_shared[key] = got, shared
            if checked:
                self.walk_checked(key, depth, got)
            return got

        def walk_given(self, shared, s, cwd, cwd_known, depth):
            """The kept walk's answer for a text read from cwd, each reading of a sourced file it
            made, made again from there; None where the text's commands are not the ones the walk
            read, a file it read is gone, or a reading answers otherwise."""
            try:
                cmds, parts = self.parsed(s, cwd)
            except self.sw.Unreadable:
                return None
            if [t for _, t in cmds] != shared["shape"][0] or parts != shared["shape"][1]:
                return None
            evals = {f: set(v) for f, v in shared["evals"].items()}
            for how, path, names, word, bound, after in shared["calls"]:
                if how[0] == "fixed":
                    d, known, deep, given = unknown_dir, False, 1, None
                else:
                    # As sh_walk's where() settles it: certain where the walk's own directory is,
                    # the walk had not lost it by this command, and the folder is there.
                    d = cmds[how[1]][0]
                    known = how[0] == "walk" and cwd_known and not how[2] and self.sh_dir(d) != unknown_dir
                    deep, given = depth + 1, evals
                if not self.is_file(path) or self.walk_bound(how, path, names, d, known, word, deep, given) != bound:
                    return None
                # The walk reads its evaluating functions between readings, to judge each command
                # after one, so they must stand after every reading as they stood in the kept
                # walk, not only after the last.
                if given is not None and evals != after:
                    return None
            if evals != shared["known"]["evals"]:
                return None
            got = dict(shared["known"])
            got["lost"] = ([] if cwd_known else [(0, len(s))]) + list(shared["tail"])
            got["evals"] = evals
            return got

        def walk_bound(self, how, path, names, cwd, cwd_known, word, depth, evals=None):
            """sh_bound_in() for a walk, which keeps the call so that walk_given can make it again.
            how says where the call's directory and depth come from: ("walk", the command's place
            among the text's commands, whether the walk had lost the directory there), ("last",
            that place) for a file the walk did not follow, read with the directory not certain,
            or ("fixed",) for a call whose directory and depth are the same wherever the text is
            read from."""
            frame = self.walk_frames[-1] if self.walk_frames else None
            if frame is None:
                return self.sh_bound_in(path, names, cwd, cwd_known, word, depth, set(), evals)
            was = frame["fixed"]
            frame["inside"] += 1
            frame["fixed"] = how[0] == "fixed"
            try:
                got = self.sh_bound_in(path, names, cwd, cwd_known, word, depth, set(), evals)
            finally:
                frame["inside"] -= 1
                frame["fixed"] = was
            frame["calls"].append((how, path, frozenset(names), word, frozenset(got),
                                   None if evals is None else {f: set(v) for f, v in evals.items()}))
            return got

        def walk_note(self, what, entry):
            """Keep an answer about the disk the walk being made got itself, outside any reading
            of a sourced file (which is made again, and asks again)."""
            if self.walk_frames and not self.walk_frames[-1]["inside"]:
                self.walk_frames[-1][what].append(entry)

        def walk_checked(self, key, depth, got):
            """Walk key's text afresh, as the gate did before walks were kept for every
            directory, and raise WalkDiffers where that is not got. Nothing the walk keeps or
            counts outlasts it."""
            s, cwd, script, cwd_known, _ = key
            kept = dict(self.known_memo), dict(self.known_shared), dict(self.walk_shared), self.dir_reads
            self.known_memo[key] = nothing()
            self.walk_frames.append(self.walk_frame(depth))
            self.walk_open[s] = self.walk_open.get(s, 0) + 1
            self.walk_alone += 1
            self.tick = lambda reading=None: None
            try:
                fresh = self.sh_walk(s, cwd, script, cwd_known, depth)
            finally:
                del self.tick
                self.walk_alone -= 1
                self.walk_frames.pop()
                self.walk_shut(s)
                self.known_memo, self.known_shared, self.walk_shared, self.dir_reads = kept
            if fresh != got:
                differ = sorted(k for k in set(fresh) | set(got) if fresh.get(k) != got.get(k))
                raise WalkDiffers("the walk of %r read from %r (certain: %s) given again differs from the walk "
                                  "made afresh in %s" % (script, cwd, cwd_known, ", ".join(differ)))

    return WalkOnce
