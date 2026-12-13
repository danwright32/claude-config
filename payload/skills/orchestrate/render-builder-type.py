"""Render the builder agent type, or the reader type, from the rules it carries (claude-config#3389, #4412).

  python3 -I render-builder-type.py                  print the agent definition
  --type NAME    builder (the default) or reader: which head, table, mark and agent rules sections
                 are used (TYPES below). The reader is for read and review work: no editing tool,
                 no connected server, and no lessons core (its table leaves those imports out)
  python3 -I render-builder-type.py --out FILE       write it, only when it differs from FILE
  python3 -I render-builder-type.py --check FILE     exit 1, naming a line, when FILE is stale
  python3 -I render-builder-type.py --decisions      print, as a table, what each section came to
  --strict                                           a table that has fallen behind the rules is
                                                     an error, where otherwise it is only said
  --rules DIR    the folder holding CLAUDE.md and the files it imports (default: the config root
                 this script sits in, two folders up: payload/ in a checkout, ~/.claude installed)
  --head FILE    the frontmatter and opening words (default: the type's head beside this)
  --table FILE   the choices (default: the type's table beside this)
  --agent-rules FILE  the rules every orchestrated agent reads (default: agent-rules.md beside this)

WHY IT IS RENDERED. A builder of this type starts without the rule files (omitClaudeMd), so its
prompt has to hold the lessons core and the builder's share of the global rules. That is a copy of
text whose home is CLAUDE.md and the lessons files, and a copy kept by hand is believed long after
it has drifted (L244). So the only things written by hand are the head and the table of choices;
every rule in the output is read from its home on each run.

THE OUTPUT HOLDS NO DATE, COUNT OR HASH. Two renders of the same sources are byte identical, and a
change to one rule changes only that rule's lines, so nothing in a rendered copy can collide with
another edit over content nobody wrote (L554).

WHAT IS CARRIED. CLAUDE.md is walked top to bottom. Each import line at its top (a line that is
only @NAME) is replaced by the file it names, which is how the lessons core arrives. Then every
`## ` section is carried or left out by the table:

  carry<TAB>section<TAB>reason                 the whole section
  leave<TAB>section<TAB>reason                 none of it
  drop<TAB>section<TAB>opening words<TAB>reason  one item of a carried section is left out
  keep<TAB>section<TAB>opening words<TAB>reason  one item of a left out section is carried
  leave-import<TAB>file<TAB>reason             a file CLAUDE.md imports at its top is not written out;
                                               a file ending in * is a prefix, silent when it matches none.
                                               An import no row names is written out, without a word

An item is a bullet with the lines indented under it, or a paragraph. It is named by the words it
opens with, after any list marker and bold marker.

WHAT IS CARRIED FROM THE AGENT RULES. Each section the type's entry in TYPES names is written out
whole from agent-rules.md, after the head and above the mark, so the mark's words about the global
rules stay true. Its home is that file because the orchestrate skill sends every agent there,
reviewers included, and an agent of the type needs it even from a brief that does not. A named
section missing from the file, or there twice, stops the render with exit 2, and the previous
prompt is kept.

EVERY DOUBT IS SETTLED BY CARRYING. A section the table does not name is carried. A drop row that
matches no item drops nothing, a leave-import row naming a file that is not imported leaves
nothing out, and a keep row that matches no item carries its whole section. Each is said on
stderr, and is an error under --strict, which is what the suite holds the payload to: so a
new rule reaches builders the day it is written, and a pull request is where somebody decides
otherwise.

Exit 0 rendered, 1 the checked copy is stale or missing, 2 nothing could be rendered. On 2 nothing
is printed and FILE is left as it was: a prompt missing its lessons must never replace a whole one.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
NAME = "render-builder-type"

# Each type this renders: its head, its table, the mark above the global rules, and the headings of
# agent-rules.md whose sections it carries. The builder's sections (claude-config#4036). The reader
# (claude-config#4412) carries every section of the agent rules but Building, because its brief
# need not send it to that file at all, and reads no lessons core: its table leaves those imports.
TYPES = {
    "builder": {
        "head": "builder-type-head.md",
        "table": "builder-type-rules.tsv",
        "mark": (
            "# Global rules and lessons for a builder (generated, do not edit)\n"
            "\n"
            "Everything from here down is written by skills/orchestrate/render-builder-type.py from the\n"
            "global CLAUDE.md and the files it imports. Sections and items a builder does not need are left\n"
            "out, and skills/orchestrate/builder-type-rules.tsv records each choice with its reason. To change\n"
            "a rule, change it in CLAUDE.md or the lessons file, never here.\n"
        ),
        "sections": ("Git settings that name a program",),
    },
    "reader": {
        "head": "reader-type-head.md",
        "table": "reader-type-rules.tsv",
        "mark": (
            "# Global rules for a reader (generated, do not edit)\n"
            "\n"
            "Everything from here down is written by skills/orchestrate/render-builder-type.py from the\n"
            "global CLAUDE.md and the files it imports. Sections, items and imported files a reader does not\n"
            "need are left out, and skills/orchestrate/reader-type-rules.tsv records each choice with its\n"
            "reason. To change a rule, change it in CLAUDE.md, never here.\n"
        ),
        "sections": ("Scope", "Reading code", "Git settings that name a program", "Never do these yourself", "Tools", "Your report"),
    },
}
AGENT_RULES_SECTIONS = TYPES["builder"]["sections"]


class CannotRender(Exception):
    pass


def read(path, what):
    # errors="strict" is the decision to refuse: a type rendered from rules with characters
    # replaced or dropped would be wrong with nobody told, so a byte that is not UTF-8 stops the
    # render below, exit 2, with nothing rendered.
    try:
        with open(path, encoding="utf-8", errors="strict") as fh:
            return fh.read()
    except OSError as e:
        raise CannotRender("%s %s could not be read (%s)" % (what, path, e.strerror or type(e).__name__))
    except ValueError as e:
        # Bytes that are not UTF-8. Uncaught, Python would exit 1, which here means a stale copy.
        raise CannotRender("%s %s is not readable text (%s)" % (what, path, type(e).__name__))


def opening(item):
    """The words an item opens with, without its list marker or bold marker."""
    first = item[0]
    if first.startswith("- "):
        first = first[2:]
    if first.startswith("**"):
        first = first[2:]
    return first


def split_items(lines):
    """A section's lines as items: a bullet with what is indented under it, or a paragraph.

    An indented line belongs to the item above it even across a blank line (a command or a sub
    list under a bullet), so dropping a bullet never leaves its example behind.
    """
    items, cur, blanks = [], [], 0
    for ln in lines:
        if not ln.strip():
            blanks += 1
            continue
        if cur and ln[0].isspace():
            cur.extend([""] * blanks)
            cur.append(ln)
        elif cur and (ln.startswith("- ") or blanks):
            items.append(cur)
            cur = [ln]
        else:
            cur.append(ln)
        blanks = 0
    if cur:
        items.append(cur)
    return items


IMPORT = re.compile(r"@(\S+)")
COMMENT = re.compile(r"<!--.*-->")


def parse_rules(text, path):
    """CLAUDE.md as (top entries, [(heading, lines)]).

    A top entry is ("import", name) for a line that is only @NAME, or ("text", line). The sync
    wraps the lessons imports in two marker comments (ensure_lesson_index_imports); a line that is
    only a comment is the file's bookkeeping and is passed over, so the imports between the
    markers are found like any other.
    """
    top, sections, cur = [], [], None
    for ln in text.split("\n"):
        bare = ln.strip()
        if ln.startswith("## "):
            cur = (ln[3:].strip(), [])
            sections.append(cur)
        elif cur is None:
            m = IMPORT.fullmatch(bare)
            if m:
                top.append(("import", m.group(1)))
            elif not COMMENT.fullmatch(bare):
                top.append(("text", ln))
        elif IMPORT.fullmatch(bare):
            # Claude Code would load this file for a session. Here it would reach the builder as a
            # bare line naming a file it never sees, with nothing to say so.
            raise CannotRender("%s imports %s inside the section '%s', and only an import above the first section is written out" % (path, bare, cur[0]))
        else:
            cur[1].append(ln)
    return top, sections


def parse_table(text, path):
    """The table as ({section: row}, {imported file: reason left out})."""
    rows, left_imports = {}, {}
    for n, ln in enumerate(text.split("\n"), 1):
        if not ln.strip() or ln.startswith("#"):
            continue
        f = ln.split("\t")
        kind = f[0]
        if kind == "leave-import" and len(f) == 3 and f[1] and f[2]:
            if f[1] in left_imports:
                raise CannotRender("%s line %d leaves out the import %s a second time" % (path, n, f[1]))
            left_imports[f[1]] = f[2]
        elif kind in ("carry", "leave") and len(f) == 3 and f[1] and f[2]:
            sec = rows.setdefault(f[1], {"kind": None, "reason": "", "drop": [], "keep": []})
            if sec["kind"] is not None:
                raise CannotRender("%s line %d gives the section '%s' a second carry or leave row" % (path, n, f[1]))
            sec["kind"], sec["reason"] = kind, f[2]
        elif kind in ("drop", "keep") and len(f) == 4 and f[1] and f[2] and f[3]:
            sec = rows.setdefault(f[1], {"kind": None, "reason": "", "drop": [], "keep": []})
            sec[kind].append((f[2], f[3]))
        else:
            raise CannotRender(
                "%s line %d is not a row this reads: carry or leave take a section and a reason, "
                "drop or keep take a section, the item's opening words and a reason, "
                "leave-import takes a file CLAUDE.md imports and a reason, tab separated" % (path, n)
            )
    for name, sec in rows.items():
        if sec["kind"] is None:
            raise CannotRender("%s has a drop or keep row for the section '%s' and no carry or leave row for it" % (path, name))
        if sec["kind"] == "carry" and sec["keep"]:
            raise CannotRender("%s keeps an item of '%s', which is carried whole already" % (path, name))
        if sec["kind"] == "leave" and sec["drop"]:
            raise CannotRender("%s drops an item of '%s', which is left out already" % (path, name))
    return rows, left_imports


def decide(sections, rows):
    """For each section: what is carried, what the choice is called, and what was left out."""
    out, notes = [], []
    seen = set()
    for heading, lines in sections:
        seen.add(heading)
        items = split_items(lines)
        row = rows.get(heading)
        if row is None:
            notes.append("the section '%s' has no row in the table, so it is carried whole" % heading)
            out.append({"heading": heading, "items": items, "status": "carried", "reason": "no row names it, and a section nobody decided about is carried", "left": [], "kept": []})
            continue
        wanted = row["drop"] if row["kind"] == "carry" else row["keep"]
        matched, unmatched = {}, []
        for words, reason in wanted:
            hits = [k for k, it in enumerate(items) if opening(it).startswith(words)]
            if len(hits) == 1:
                matched[hits[0]] = (words, reason)
            else:
                unmatched.append((words, len(hits)))
        verb = "drop" if row["kind"] == "carry" else "keep"
        for words, count in unmatched:
            notes.append(
                "the %s row for '%s' that opens '%s' matches %d items, where it must match one, so %s"
                % (verb, heading, words, count, "nothing is dropped for it" if verb == "drop" else "the whole section is carried")
            )
        if row["kind"] == "carry":
            carried = [it for k, it in enumerate(items) if k not in matched]
            left = [matched[k] for k in sorted(matched)]
            status = "carried in part" if left else "carried"
            out.append({"heading": heading, "items": carried, "status": status, "reason": row["reason"], "left": left, "kept": []})
        elif unmatched:
            out.append({"heading": heading, "items": items, "status": "carried", "reason": "a keep row no longer matches an item, so all of it is carried until the row is put right", "left": [], "kept": []})
        elif matched:
            carried = [it for k, it in enumerate(items) if k in matched]
            out.append({"heading": heading, "items": carried, "status": "carried in part", "reason": row["reason"], "left": [], "kept": [matched[k] for k in sorted(matched)]})
        else:
            out.append({"heading": heading, "items": [], "status": "left out", "reason": row["reason"], "left": [], "kept": []})
    for name in rows:
        if name not in seen:
            notes.append("the table has a row for the section '%s', which CLAUDE.md does not have" % name)
    return out, notes


def agent_rules_sections(path, wanted=AGENT_RULES_SECTIONS, kind="builder"):
    """Each section `wanted` names, heading included, in that order."""
    found, cur = {}, None
    for ln in read(path, "the agent rules").split("\n"):
        if ln.startswith("## ") or ln.startswith("# "):
            cur = ln[3:].strip() if ln.startswith("## ") and ln[3:].strip() in wanted else None
            if cur is not None:
                found.setdefault(cur, [])
                found[cur].append([ln])
        elif cur is not None:
            found[cur][-1].append(ln)
    out = []
    for name in wanted:
        if len(found.get(name, [])) != 1:
            raise CannotRender("%s has the section '%s' %d times, where the %s type carries it once" % (path, name, len(found.get(name, [])), kind))
        out.append("\n".join(found[name][0]).strip("\n"))
    return out


def build(rules_dir, head_path, table_path, agent_rules_path, kind="builder"):
    head = read(head_path, "the head")
    if not re.match(r"---\n(?:.*\n)+?---\n", head):
        raise CannotRender("the head %s does not open with frontmatter between two --- lines" % head_path)
    carried = agent_rules_sections(agent_rules_path, TYPES[kind]["sections"], kind)
    rules_path = os.path.join(rules_dir, "CLAUDE.md")
    top, sections = parse_rules(read(rules_path, "the rules file"), rules_path)
    rows, left_imports = parse_table(read(table_path, "the table"), table_path)
    decided, notes = decide(sections, rows)
    named = {value for k, value in top if k == "import"}
    for name in left_imports:
        # A row ending in * is a prefix. Which lessons files CLAUDE.md imports depends on the Mac
        # (the core, or the whole index where none is set), so a prefix matching nothing is silent.
        if name not in named and not name.endswith("*"):
            # Said, and refused under --strict, like a drop row that matches nothing: the row is a
            # decision about a file the rules no longer import, and the file it meant may be renamed.
            notes.append("the table leaves out the import %s, which CLAUDE.md does not import, so nothing is left out for it" % name)

    def left_reason(value):
        if value in left_imports:
            return left_imports[value]
        for name, reason in left_imports.items():
            if name.endswith("*") and value.startswith(name[:-1]):
                return reason
        return None
    parts = [head.rstrip("\n")] + carried + [TYPES[kind]["mark"].rstrip("\n")]
    whole = {heading: len("\n".join(lines).strip("\n")) for heading, lines in sections}
    imports, text, before, left = 0, [], len(parts), []
    for entry, value in top + [("end", "")]:
        if entry == "text":
            text.append(value)
            continue
        words = "\n".join(text).strip("\n")
        if words:
            parts.append(words)
        text = []
        if entry == "import":
            if "/" in value or value.startswith("."):
                raise CannotRender("%s imports %s, and only a file beside it is written out" % (rules_path, value))
            body = read(os.path.join(rules_dir, value), "the imported file").strip("\n")
            reason = left_reason(value)
            if reason is not None:
                left.append((value, len(body), reason))
                continue
            parts.append(body)
            imports += 1
    top_size = sum(len(p) for p in parts[before:])
    for sec in decided:
        sec["of"], sec["chars"] = whole[sec["heading"]], 0
        if not sec["items"]:
            continue
        parts.append("## " + sec["heading"])
        block, bullets = [], []
        for it in sec["items"]:
            if it[0].startswith("- "):
                bullets.append("\n".join(it))
            else:
                if bullets:
                    block.append("\n".join(bullets))
                    bullets = []
                block.append("\n".join(it))
        if bullets:
            block.append("\n".join(bullets))
        parts.append("\n\n".join(block))
        sec["chars"] = len(parts[-1])
    return "\n\n".join(parts) + "\n", decided, notes, (imports, top_size, left)


def cell(s):
    return s.replace("|", "\\|").replace("\n", " ")


def decisions(decided, top, kind="builder"):
    """The choices as a table for a person. The sizes are here and never in the rendered prompt."""
    imports, top_size, left = top
    lines = ["| Section of CLAUDE.md | For a %s | Characters carried, of the section's | Why, and what is left out or kept |" % kind, "| --- | --- | --- | --- |"]
    if left:
        why = "Each of the other %d files it imports is written out in full, with the words above the first section." % imports
    elif imports:
        why = "Each of the %d files it imports is written out in full, the lessons core among them, with the words on how to read a lesson in full." % imports
    else:
        why = "The words above the first section."
    lines.append("| The top of the file | carried | {:,} | {} |".format(top_size, why))
    for name, size, reason in left:
        lines.append("| The imported file {} | left out | 0 of {:,} | {} |".format(cell(name), size, cell(reason)))
    for sec in decided:
        why = sec["reason"]
        for words, reason in sec["left"]:
            why += " Left out: \"%s\" (%s)" % (words, reason.rstrip("."))
            why += "."
        for words, reason in sec["kept"]:
            why += " Kept: \"%s\" (%s)" % (words, reason.rstrip("."))
            why += "."
        lines.append("| {} | {} | {:,} of {:,} | {} |".format(cell(sec["heading"]), sec["status"], sec["chars"], sec["of"], cell(why)))
    return "\n".join(lines) + "\n"


def first_difference(want, have):
    w, h = want.split("\n"), have.split("\n")
    for n in range(max(len(w), len(h))):
        a = w[n] if n < len(w) else None
        b = h[n] if n < len(h) else None
        if a != b:
            return n + 1, a, b
    return None


def main(argv):
    opts = {"rules": os.path.normpath(os.path.join(HERE, "..", "..")),
            "agent-rules": os.path.join(HERE, "agent-rules.md"),
            "type": "builder"}
    mode, target, strict = "print", None, False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--rules", "--head", "--table", "--agent-rules", "--type", "--out", "--check") and i + 1 < len(argv):
            if a in ("--out", "--check"):
                mode, target = a[2:], argv[i + 1]
            else:
                opts[a[2:]] = argv[i + 1]
            i += 2
        elif a == "--strict":
            strict = True
            i += 1
        elif a == "--decisions":
            mode = "decisions"
            i += 1
        else:
            sys.stderr.write("%s: '%s' is not an option this takes, or lacks its value. See the top of %s.\n" % (NAME, a, os.path.basename(__file__)))
            return 2
    kind = opts["type"]
    if kind not in TYPES:
        sys.stderr.write("%s: nothing was rendered: there is no type '%s'; the types are %s.\n" % (NAME, kind, ", ".join(sorted(TYPES))))
        return 2
    opts.setdefault("head", os.path.join(HERE, TYPES[kind]["head"]))
    opts.setdefault("table", os.path.join(HERE, TYPES[kind]["table"]))
    try:
        text, decided, notes, top = build(opts["rules"], opts["head"], opts["table"], opts["agent-rules"], kind)
    except CannotRender as e:
        sys.stderr.write("%s: nothing was rendered: %s.\n" % (NAME, e))
        return 2
    for note in notes:
        sys.stderr.write("%s: %s.\n" % (NAME, note))
    if strict and notes:
        sys.stderr.write("%s: nothing was rendered: the table %s has fallen behind %s in the %d ways above. Give each a row, or put the row right.\n"
                         % (NAME, opts["table"], os.path.join(opts["rules"], "CLAUDE.md"), len(notes)))
        return 2
    if mode == "decisions":
        sys.stdout.write(decisions(decided, top, kind))
        return 0
    if mode == "print":
        sys.stdout.write(text)
        return 0
    if mode == "check":
        # Strict: a copy that is not text is not what the sources render, so it is STALE, never a
        # copy with its damage replaced and then compared.
        try:
            with open(target, encoding="utf-8", errors="strict") as fh:
                have = fh.read()
        except (OSError, ValueError) as e:
            print("%s: STALE: %s could not be read (%s), so there is no copy to compare." % (NAME, target, getattr(e, "strerror", None) or type(e).__name__))
            return 1
        diff = first_difference(text, have)
        if diff is None:
            return 0
        n, want, got = diff
        print("%s: STALE: %s is not what its sources render now. First difference, line %d:" % (NAME, target, n))
        print("  the sources give: %s" % ("(no such line)" if want is None else want[:300]))
        print("  the copy holds:   %s" % ("(no such line)" if got is None else got[:300]))
        return 1
    # --out: written beside the target and moved into place, so a reader never sees half a prompt.
    try:
        try:
            # Strict: a copy that is not text never compares equal by way of a replaced byte.
            with open(target, encoding="utf-8", errors="strict") as fh:
                if fh.read() == text:
                    return 0
        except (OSError, ValueError):
            # No copy yet, or one that cannot be read as text. Either is replaced by the write
            # below, and a write that fails is said, with exit 2.
            pass
        tmp = "%s.tmp.%d" % (target, os.getpid())
        try:
            # Strict: every character of text came from a strict UTF-8 read above, so it holds no
            # lone surrogate, and one arriving some other way raises here rather than being written.
            with open(tmp, "w", encoding="utf-8", errors="strict") as fh:
                fh.write(text)
            os.replace(tmp, target)
        finally:
            if os.path.exists(tmp):
                os.remove(tmp)
    except OSError as e:
        sys.stderr.write("%s: nothing was written: %s could not be written (%s).\n" % (NAME, target, e.strerror or type(e).__name__))
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
