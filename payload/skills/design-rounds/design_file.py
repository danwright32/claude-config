"""design_file.py: the one reader of the JSON blocks a settled design file carries (claude-config#1364).

A settled design is one self contained HTML file, and what tools need from it sits in blocks of the
form <script type="application/json" id="NAME">...</script>: the decision map (check-decision-map.py,
#1290), and the frames and Dan's exceptions the design match score reads (score/design_score.py).
Each tool reading its own block with its own parser would be two readers of one file that could
disagree about where a block ends, so both use this one. The decision map's optional list of the
design's numbered requirements is read here too (read_requirements, #1401), by make-settled.py, which
writes it, and check-decision-map.py, which holds every decision's number to it. It also holds the kinds of design drawn with
no product page around it, and the shared screens a design may be drawn in, which the frames block may
name, for the same reason: one list, read by the tools that write that block and the score that reads it.
And the seal make-settled.py puts on the file (seal) and the check the design round guard runs on it
(`design_file.py --sealed`, claude-config#1524), so writing and checking it are one rule. And the record
of a design's how far to go round (read_how_far, `design_file.py --how-far`, claude-config#4183).
"""
import hashlib
import json
import re
import sys
from html.parser import HTMLParser

# The kinds of screen a design round may draw with NO product page around it, each with the one plain
# line said wherever the round is shown (claude-config#1393). Dan, 2026-10-20, on #1393: "allow named
# kinds", an email, a document (a PDF, an invoice export) or a new product whose page does not exist
# yet; every other round is drawn inside the product's captured page. The switcher, make-settled.py
# and the score all read this one list, so a kind is a decision of Dan's recorded here, never a
# spelling one tool accepts and another refuses. A message code posts to Slack is also
# the one kind that ships its own drawing, in screens/, so every project's round draws Slack alike.
NO_PAGE_KINDS = {
    "email": "An email, with no product page around it",
    "document": "A document, with no product page around it",
    "new-product": "A new product, whose page does not exist yet",
    "slack": "A Slack message, with no product page around it",
}

# The no page kinds drawn by a screen of their own in screens/, which must be there to draw them.
DRAWN_KINDS = ("slack",)


def no_page_kinds():
    """The allowed kinds as one readable list, for every refusal to name."""
    return ", ".join(NO_PAGE_KINDS)


# The shared screens a SETTLED design may be drawn in (claude-config#1413), each with its plain line. The
# terminal is itself a Claude Code mod's chrome, so a mod's rounds are drawn in it (the switcher's
# "screen": "terminal", #1384) and so is its settled design. The switcher offers whatever screens/ holds;
# the score is copied into apps without screens/, so the kinds a frames block may name are listed here,
# and a screen added to screens/ reaches a settled design only once it is added here too.
SCREEN_KINDS = {
    "terminal": "The Claude Code terminal, which is itself the chrome of a mod",
}

# Every kind a settled design's frames block may name, and what make-settled.py accepts in "screen".
FRAME_KINDS = dict(NO_PAGE_KINDS, **SCREEN_KINDS)


def frame_kinds():
    """Every kind a frames block may name, as one readable list, for every refusal to name."""
    return ", ".join(FRAME_KINDS)


def read_requirements(value):
    """The design's numbered requirements (claude-config#1401), as make-settled.py's spec and the decision
    map both carry them: a list of {"number": "6.4", "text": "the sentence"}, the number written as text
    exactly as the PRD numbers it. Returns the numbers in order; raises ValueError saying what is wrong.
    One reader, so the tool writing the map and the check reading it never disagree about its shape.
    An empty list is refused rather than read as none: leaving the field out is how a design says it
    gives no sentences, and an empty one cannot be told from a list that was never filled in."""
    if not isinstance(value, list):
        raise ValueError('"requirements" must be a list of {"number", "text"}')
    if not value:
        raise ValueError('"requirements" lists none; leave the field out when the design gives no sentences')
    numbers = []
    for n, r in enumerate(value, 1):
        if not isinstance(r, dict):
            raise ValueError("requirement %d is not an object with a number and its sentence" % n)
        number = r.get("number")
        if not isinstance(number, str) or not number.strip():
            raise ValueError("requirement %d has no number written as text in quotes (it was read as %s), "
                             "exactly as the PRD numbers it" % (n, json.dumps(number)))
        if not isinstance(r.get("text"), str) or not r["text"].strip():
            raise ValueError("requirement %s has no sentence (\"text\")" % number)
        if number.strip() in numbers:
            raise ValueError("two requirements share the number %s" % number.strip())
        numbers.append(number.strip())
    return numbers


class BlockFinder(HTMLParser):
    """Collects the text of every <script id="..."> whose id is one of `ids`, in file order."""

    def __init__(self, ids):
        super().__init__(convert_charrefs=False)
        self.ids = set(ids)
        self.blocks = {i: [] for i in ids}
        self._inside = None

    def handle_starttag(self, tag, attrs):
        if tag == "script":
            block_id = dict(attrs).get("id")
            if block_id in self.ids:
                self._inside = block_id
                self.blocks[block_id].append("")

    def handle_endtag(self, tag):
        if tag == "script":
            self._inside = None

    def handle_data(self, data):
        if self._inside is not None:
            self.blocks[self._inside][-1] += data


def find_blocks(source, ids):
    """{id: [the text of each block with that id]} for every id asked for, empty when there is none."""
    finder = BlockFinder(ids)
    finder.feed(source)
    finder.close()
    return finder.blocks


# The seal make-settled.py puts on every settled design it writes (claude-config#1524), read by the
# design round guard, which lets a settled design under docs/design be committed unasked only while
# its text is exactly what was sealed (Dan, 2026-10-23, on #1524: "Let it through"). It is the file's
# last line, a comment after the page, holding the SHA-256 of every byte above it as UTF-8. Writing it
# (seal) and checking it (unsealed_why, run by the guard as `--sealed`) are both here, so what the
# hash covers is decided in one place. It proves the text is unchanged since it was sealed, so any hand
# edit is caught; it does not prove who sealed it, since anyone can compute the hash.
SEAL_LINE = "<!-- design-settled sha256:%s -->\n"
SEAL_AT_END = re.compile(r"\n<!-- design-settled sha256:([0-9a-f]{64}) -->\n?\Z")
# The blocks only make-settled.py writes together, which a settled design must carry exactly once each.
SETTLED_BLOCKS = ("decision-map", "design-frames")


def _digest(body):
    # replace, as the page is written: a lone surrogate (a spec title holding a lone \ud800 escape)
    # is hashed as the ? the file will hold, so the seal still matches when it is read back (#1944).
    return hashlib.sha256(body.encode("utf-8", "replace")).hexdigest()


def seal(page):
    """The page with its seal added as its last line: the page itself ends with a newline first."""
    body = page if page.endswith("\n") else page + "\n"
    return body + SEAL_LINE % _digest(body)


def unsealed_why(text):
    """None when text is a settled design exactly as it was sealed, else why it is not, in a few words.
    A copy that lost only its final newline is the same design."""
    m = SEAL_AT_END.search(text)
    if not m:
        return "it carries no seal from make-settled.py"
    body = text[:m.start() + 1]
    if _digest(body) != m.group(1):
        return "it has changed since make-settled.py sealed it"
    blocks = find_blocks(body, SETTLED_BLOCKS)
    for name in SETTLED_BLOCKS:
        if len(blocks[name]) != 1:
            return "it carries %d %s blocks where a settled design carries one" % (len(blocks[name]), name)
        try:
            json.loads(blocks[name][0])
        except ValueError:
            return "its %s block is not JSON" % name
    return None


# The how far to go round (claude-config#4183). A design has one round whose single variable is how far
# to go, the expected direction beside an ambitious one, asked as the job's bigger is better offer. The
# settled design records which direction Dan chose and the offer his choice is kept under, or the reason
# the design had no such round. make-settled.py writes the record from its spec's "howFar" and the bigger
# is better guard reads it back (`design_file.py --how-far`), both through read_how_far, so the tool that
# writes the record and the guard that binds the pick to the job never disagree about its shape.
HOW_FAR_BLOCK = "how-far"
HOW_FAR_CHOICES = ("expected", "ambitious")
# An offer's id as the bigger is better guard writes one (its OFFER_ID); tests/test-bigger-is-better-
# design-rounds.sh fails when the two differ.
OFFER_ID = re.compile(r"^[A-Za-z0-9_-]{1,80}$")
NO_HOW_FAR = "it records no how far to go round"


def read_how_far(value):
    """The record of a design's how far to go round: {"offer": "<the offer's id>", "chose": "expected" or
    "ambitious"}, or {"none": "<why the design had no such round>"}. Returns it with nothing else in it;
    raises ValueError saying what is wrong. A reason is at least two words, since one word names a reason
    without giving it."""
    if not isinstance(value, dict):
        raise ValueError('"howFar" must be an object: {"offer", "chose"} for the round Dan answered, or '
                         '{"none"} with the reason the design had no such round')
    known = ("offer", "chose", "none")
    for key in value:
        if key not in known:
            raise ValueError('"howFar" has no place for %s; it holds "offer" and "chose", or "none"' % json.dumps(key))
    if "none" in value:
        if "offer" in value or "chose" in value:
            raise ValueError('"howFar" gives a reason there was no round ("none") beside the round\'s own '
                             'record; keep one')
        reason = value["none"]
        if not isinstance(reason, str) or len(reason.split()) < 2:
            raise ValueError('"howFar" gives no reason the design had no how far to go round: "none" must '
                             "say why, in more than one word")
        return {"none": reason.strip()}
    offer, chose = value.get("offer"), value.get("chose")
    # fullmatch, since match lets "$" stand before a newline at the end, and the mod's test does not.
    if not isinstance(offer, str) or not OFFER_ID.fullmatch(offer):
        raise ValueError('"howFar" names no offer: "offer" must be the id of the bigger is better offer the '
                         "round was asked under (it was read as %s)" % json.dumps(offer))
    if not isinstance(chose, str) or chose not in HOW_FAR_CHOICES:
        raise ValueError('"howFar" does not say which direction Dan chose: "chose" must be one of %s (it was '
                         "read as %s)" % (", ".join(HOW_FAR_CHOICES), json.dumps(chose)))
    return {"offer": offer, "chose": chose}


def how_far(text):
    """(record, None) for a settled design's how far record, or (None, why it gives none). The text is
    one already known to be sealed."""
    blocks = find_blocks(text, (HOW_FAR_BLOCK,))[HOW_FAR_BLOCK]
    if not blocks:
        return None, NO_HOW_FAR
    if len(blocks) != 1:
        return None, "it carries %d %s blocks where a settled design carries one" % (len(blocks), HOW_FAR_BLOCK)
    try:
        return read_how_far(json.loads(blocks[0])), None
    except ValueError as err:
        return None, str(err)


USAGE = ("usage: python3 design_file.py --sealed < settled.html\n"
         "       python3 design_file.py --how-far < settled.html")


def main(argv):
    """`design_file.py --sealed`, the text on standard input: exit 0 when it is a settled design exactly
    as make-settled.py sealed it, 1 saying why not, 2 when run any other way.
    `design_file.py --how-far`, the same way: exit 0 printing the design's how far record as one line of
    JSON, 1 saying why it gives none (not sealed, or no record that reads), 2 when run any other way."""
    if argv[1:] not in (["--sealed"], ["--how-far"]):
        print(USAGE, file=sys.stderr)
        return 2
    try:
        text = sys.stdin.buffer.read().decode("utf-8", "strict")
    except UnicodeDecodeError:
        print("not sealed: it is not UTF-8 text")
        return 1
    why = unsealed_why(text)
    if why is not None:
        print("not sealed: " + why)
        return 1
    if argv[1] == "--how-far":
        record, none = how_far(text)
        if record is None:
            print("no how far record: " + none)
            return 1
        print(json.dumps(record, sort_keys=True))
        return 0
    print("sealed")
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
