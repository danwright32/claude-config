"""chrome_frame.py: one frame of a design, drawn inside the product's REAL chrome (claude-config#1364).

Dan, 2026-10-19: "No stand ins." A design round draws the product's real header, sidebar and
controls, so nothing in a round is masked and the settled design can be compared with the built page
pixel for pixel. Rounds used to draw their own copy of the chrome, by hand, beside the part being
decided; a copy drifts from the product, and a design that differs from the product everywhere
outside the part being decided can never score 100% against it.

So a round names the chrome it was CAPTURED from, in its spec:

    "chrome": {
      "captured": "chrome.html",      the product's page as it renders, saved with its stylesheets
                                      and fonts inlined (capture-chrome.js does this in the browser);
                                      or "chrome.png", a screenshot of a native app's real window
      "from":     "http://localhost:3000/admin/team-capacity, signed in as an admin, 2026-10-19",
                                      where and when it was captured, so it can be captured again
      "slot":     "#main"             the element the round's builder draws into (an id); for a
                                      picture, [x, y, width, height] in its pixels
      "width":    1280                the width it was captured at (a picture's is its own)
    }

and every option, and every frame of the settled design, is drawn as its own document: the captured
page with the round's stylesheet added, the fixture (when given) as window.DESIGN_FIXTURE, the
round's builder, and a few lines that put buildScreen(variant) into the slot. Each is a document of
its own, so it draws at its own width with its own media queries, and nothing in the round's builder
can collide with the page around it.

make-settled.py draws each frame of the settled design this way, in an iframe for the reader, and the
settled file gives each frame's whole document from designFrameDocument(<id>), which the score's web
adapter draws as a page of its own at the frame's width.

A settled design whose frames were captured from different pages (a panel in edit mode, a card in view
mode) names each page in "chromes", with a "name", and each frame names the one it is drawn in
(claude-config#1474); load_chromes reads them, each as load_chrome does. A round's options name theirs
the same way (claude-config#1536), and several_chromes and chrome_names refuse both alike.

A screen that has no product page around it (claude-config#1393) is drawn by no_page(<kind>) instead:
one of the kinds NO_PAGE_KINDS in design_file.py lists, each frame then the round's drawing alone at
its own size, with no margin around it. Any other kind is refused. The Slack message
(claude-config#3971) is the one kind that ships its own drawing: screens/slack.js and slack.css go
ahead of the round's builder in each frame, as a shared screen's do, a round is refused when either
is missing, and slack_sender tells the drawing who the project's own CLAUDE.md says posts. Before
either tool writes anything, slack_wording hands each message to the checker of the slack-alerts
skill and refuses the round or design where one fails it or cannot be judged, and its answer hands
the drawing the texts that passed, the only ones it draws (claude-config#5091).

A Claude Code mod's design is drawn in the shared terminal of screens/, which is itself the mod's chrome
(claude-config#1413): shared_screen(<name>) gives it, and each frame is the terminal window alone, the
screen's script and stylesheet ahead of the round's (on_screen), as the switcher draws it. load_screen
is the one reader of screens/ for the switcher and the settled design, so both draw the same terminal.

A terminal frame declares its width, and its builder gives Terminal.screen the window's (820 when it
names none), so measure_screen_windows draws each frame in Chrome and reads the window's width back,
for make-settled.py to refuse a frame whose two widths differ (claude-config#1422). Measured rather
than read from the builder, because a builder computes it (every round so far wrote width:
variant.width), and the drawn window is what the score's picture half will compare.
"""
import base64
import contextlib
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "score"))
import headless_chrome  # noqa: E402
import pngio  # noqa: E402
import slack_app  # noqa: E402
from design_file import DRAWN_KINDS, NO_PAGE_KINDS, SCREEN_KINDS, no_page_kinds  # noqa: E402

ID = re.compile(r"^#([A-Za-z][\w-]*)$")

SCREENS_DIR = os.path.join(HERE, "screens")

TOP_LEVEL = re.compile(r"^(?:var|let|const|function|class)\s+([A-Za-z_$][\w$]*)", re.M)


class ChromeError(Exception):
    """The spec's chrome cannot be drawn; the message says what to change."""


NO_CHROME = ('this round names no captured chrome. Dan, 2026-10-19: "No stand ins": a design round '
             "draws the product's real chrome and controls, captured from the product, so nothing is "
             'masked and the settled design can be scored against the build. Add "chrome": {"captured": '
             '"<the page saved with capture-chrome.js, or a screenshot of the app\'s window>", "from": '
             '"<where and when>", "slot": "<#id, or [x, y, width, height]>", "width": <pixels>} to the '
             'spec. A round about a Claude Code mod asks for "screen": "terminal" instead, and a screen '
             'with no product page around it names its kind as "screen", one of: ' + no_page_kinds() +
             ' (Dan, 2026-10-20, claude-config#1393).')


def no_page(kind):
    """A design drawn with no product page around it (claude-config#1393), of a kind NO_PAGE_KINDS
    lists. Each frame is then the round's drawing alone, at its own size. Any other kind is refused,
    naming the allowed ones."""
    if kind not in NO_PAGE_KINDS:
        raise ChromeError('the spec names the kind "%s", and a screen drawn with no product page around it is '
                          "one of: %s. Every other round is drawn inside the product's captured page."
                          % (kind, no_page_kinds()))
    return {"kind": "none", "page": kind, "line": NO_PAGE_KINDS[kind] + ".", "slot": None, "width": None,
            "height": None, "source": None}


def top_level_names(source):
    """The names a script declares at column 0, which is where a top level declaration sits
    in every builder and screen this tool has met. A text match, not a parse."""
    return sorted(set(TOP_LEVEL.findall(source)))


def code_only(source):
    """The script with its comments and its quoted strings blanked out. Approximate (a
    regular expression literal holding a quote can fool it), which is enough to tell a
    reference to a name from a sentence that happens to contain it."""
    pattern = re.compile(r"""//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`""",
                         re.S)
    return pattern.sub(" ", source)


def available_screens():
    """The shared screens that ship beside this script: a name with both a .js and a .css
    in screens/. Read from the directory rather than listed, so a screen added there is
    offered, and named in the refusal below, without anybody editing a second list (L41)."""
    if not os.path.isdir(SCREENS_DIR):
        return []
    names = set()
    for entry in os.listdir(SCREENS_DIR):
        stem, ext = os.path.splitext(entry)
        if ext == ".js" and os.path.isfile(os.path.join(SCREENS_DIR, stem + ".css")):
            names.add(stem)
    return sorted(names)


def _read_screen_file(path, what):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as err:
        raise ChromeError("the %s file could not be read: %s (%s)" % (what, path, err))


def screen_global(name, source):
    """The ONE name a shared screen puts at the page's top level. A screen declaring more,
    or none, is a fault in the screen rather than in the round, so it is refused as such."""
    names = top_level_names(source)
    if len(names) != 1:
        raise ChromeError("the shared screen %s declares %s at the top level, and a screen must declare "
                          "exactly one name so a builder's own top level names cannot replace its parts"
                          % (name, ", ".join(names) if names else "nothing"))
    return names[0]


def load_screen(asked, builder, builder_name):
    """The shared screen's script and stylesheet, or two empty strings for a round with none.

    The one reader of screens/ for the switcher and the settled design (claude-config#1413), so a round
    and its settled design are drawn in the same terminal. It refuses each page that would otherwise
    throw at load or draw nothing, where the page could say only that the builder threw: a screen that
    does not exist, a builder declaring the screen's own name (which replaces it for the whole page),
    a builder calling a screen its spec never asked for, and a kind in DRAWN_KINDS whose screen files
    are missing."""
    if asked is not None and not isinstance(asked, str):
        raise ChromeError('"screen" names one shared screen, as text, and this spec gives %s'
                          % json.dumps(asked))
    asked = (asked or "").strip()
    screens = available_screens()
    # First, so a misspelt screen is reported as that rather than as a builder using a screen
    # its spec never asked for, which would send somebody to add a field they already wrote.
    if asked and asked not in screens and asked not in NO_PAGE_KINDS:
        # A kind that ships its own drawing is named once, among the kinds.
        chromes = [name for name in screens if name not in NO_PAGE_KINDS]
        raise ChromeError('the spec asks for the screen "%s". A round is drawn in one of the shared screens that '
                          "ship with this tool (%s), or, with no product page around it, names its kind, one of: %s"
                          % (asked, ", ".join(chromes) if chromes else "none", no_page_kinds()))

    code = code_only(builder)
    for name in screens:
        if name == asked:
            continue
        other = screen_global(name, _read_screen_file(os.path.join(SCREENS_DIR, name + ".js"), "screen script"))
        # Any mention in the CODE, not only Terminal.screen: every round so far wrote
        # var T = Terminal. Strings and comments are left out, so copy reading "Terminal.app"
        # is not mistaken for a call.
        if re.search(r"(?<![\w$])%s(?![\w$])" % re.escape(other), code):
            raise ChromeError('the builder %s calls %s, which is the %s screen, and the spec does not ask for '
                              'it. Add "screen": "%s" to the spec so it is on the page.'
                              % (builder_name, other, name, name))

    # A kind with no product page around it has no shared screen, except one that ships its own
    # drawing (the Slack message, claude-config#3971), which is read like any other.
    if not asked:
        return "", ""
    if asked in NO_PAGE_KINDS and asked not in screens:
        if asked in DRAWN_KINDS:
            raise ChromeError("the %s kind is drawn by screens/%s.js and screens/%s.css beside this script, "
                              "and they are not both there, so the round cannot be drawn. Run claude-sync "
                              "pull to put the design-rounds skill back whole." % (asked, asked, asked))
        return "", ""
    script = _read_screen_file(os.path.join(SCREENS_DIR, asked + ".js"), "screen script")
    styles = _read_screen_file(os.path.join(SCREENS_DIR, asked + ".css"), "screen stylesheet")
    owned = screen_global(asked, script)
    if owned in top_level_names(builder):
        raise ChromeError("the builder %s declares %s at its top level, which is the name the %s screen "
                          "ships under, so it would replace the screen for the whole page. Call it by "
                          "another name. This is a text match on declarations at the start of a line."
                          % (builder_name, owned, asked))
    return script, styles


def on_screen(screen_script, screen_styles, builder, styles):
    """The round's builder and stylesheet with a shared screen ahead of them, as (builder, styles).

    The screen goes FIRST in both: its script so the builder can call it the moment the builder
    runs, its stylesheet so the round's own rules win wherever a round is varying part of the
    screen's look. One composition for the switcher's page and the settled design's frames
    (claude-config#1413), so the two draw the terminal alike."""
    if not screen_script:
        return builder, styles
    return screen_script + "\n" + builder, screen_styles + "\n" + styles


def slack_sender(chrome, spec, base):
    """For a round or design of the slack kind: the line of script that tells the shared drawing who
    the messages are sent as, to go after the drawing's own script, with the sentence saying where the
    sender came from added to the line the page says about the kind (claude-config#3971). The app is
    the project's own, read by slack_app.py from its CLAUDE.md; whatever would draw the wrong sender is
    refused there."""
    try:
        app = slack_app.sender(spec, base)
    except slack_app.Refused as err:
        raise ChromeError(str(err))
    chrome["line"] += " " + app["line"]
    return "\nSlackMock.app = %s;\n" % script_text(json.dumps({"name": app["name"], "picture": app["picture"]}))


# The checker of the Slack alert standard, in the slack-alerts skill beside this one, in the repository
# and once installed alike. It is run as the program a project's own tests run, so one reading of the
# rules judges a message in both places.
SLACK_CHECKER = os.path.normpath(os.path.join(HERE, "..", "slack-alerts", "check_alert.py"))
# The kinds of post the checker takes, so a refusal can list them. test-slack-round.sh holds this
# against the checker's own list.
SLACK_KINDS = ("alert", "recovery", "reminder", "digest", "request")
# The kinds that open with a mention when the problem is urgent, so each such tab says which it is.
SLACK_URGENT_KINDS = ("alert", "reminder")
SLACK_CHECK_SECONDS = 30
# Shortens the wait for one run of the checker, so a test of a checker that never ends need not sit
# through the whole of it.
SLACK_WAIT_SETTING = "DESIGN_ROUNDS_SLACK_CHECK_SECONDS"
# The fields of a payload that hold what Slack shows. A tab holding any of them outside its one
# "message" carries a second message, which no run of the checker would read.
SLACK_MESSAGE_FIELDS = ("text", "blocks", "attachments")
# The parts of an attachment: the ones read as text Slack shows, the ones read by their own shape,
# and the ones known to carry no words. A part outside all three is refused, never passed over.
SLACK_ATTACHMENT_TEXTS = ("pretext", "author_name", "title", "text", "footer")
SLACK_ATTACHMENT_OTHERS = ("fields", "blocks")
SLACK_ATTACHMENT_WORDLESS = ("title_link", "color", "fallback", "image_url", "thumb_url", "author_link",
                             "author_icon", "footer_icon", "ts", "mrkdwn_in")
# Markup Slack reads in mrkdwn and shows as typed in a plain_text object.
_PLAIN_MARKUP = re.compile(r"\*\S|<(?:https?:|mailto:|[@#!])|```")


class _Unread(Exception):
    """A part of a message whose words cannot be read as Slack shows them, said as a sentence."""


def _slack_wait():
    """How many seconds one run of the checker is given."""
    asked = os.environ.get(SLACK_WAIT_SETTING)
    if asked is None:
        return SLACK_CHECK_SECONDS
    try:
        seconds = float(asked)
    except ValueError:
        seconds = 0
    if not 0 < seconds <= 600:
        raise ChromeError("%s is how many seconds one run of the slack-alerts checker is given, a number above 0 "
                          "and at most 600, and it is set to %s. Unset it for the usual %d"
                          % (SLACK_WAIT_SETTING, json.dumps(asked), SLACK_CHECK_SECONDS))
    return seconds


def _slack_text_object(given, where):
    """The words of one text object of a block, as the mrkdwn the checker reads."""
    if not isinstance(given, dict) or not isinstance(given.get("text"), str):
        raise _Unread('%s is no text object, which is {"type", "text"}, and was %s' % (where, json.dumps(given)))
    if given.get("type") == "mrkdwn":
        return given["text"]
    if given.get("type") != "plain_text":
        raise _Unread("%s is a text object of the type %s, and the types are mrkdwn and plain_text"
                      % (where, json.dumps(given.get("type"))))
    if _PLAIN_MARKUP.search(given["text"]):
        raise _Unread("%s is plain_text holding markup, which Slack shows as typed, asterisks and all, so the "
                      "checker would read bold or a link where Slack shows none. Send it as mrkdwn" % where)
    return given["text"]


def _slack_element(given, where, labels):
    """The words of a button or picture inside a block: the link a button opens, written as mrkdwn
    writes one, and nothing for a picture. The label of a button that acts is no line of the
    message, so it goes in labels, to be counted toward the wording."""
    kind = given.get("type") if isinstance(given, dict) else None
    if kind == "image":
        return ""
    if kind != "button":
        raise _Unread("%s is of the type %s, which the tool does not read, so its words cannot be judged"
                      % (where, json.dumps(kind)))
    label = _slack_text_object(given.get("text"), "the label of " + where)
    if given.get("url") is None:
        labels.append(label)
        return ""
    if not isinstance(given["url"], str) or not given["url"].strip():
        raise _Unread("%s opens the link %s, which is no address" % (where, json.dumps(given["url"])))
    return "<%s|%s>" % (given["url"].strip(), label)


def _slack_rich_inline(given, where, styled=True):
    """The words of one run of rich text, as mrkdwn."""
    if not isinstance(given, list):
        raise _Unread('%s has no list of "elements"' % where)
    said = []
    for element in given:
        kind = element.get("type") if isinstance(element, dict) else None
        if kind == "text" and isinstance(element.get("text"), str):
            piece = element["text"]
            style = element.get("style") if isinstance(element.get("style"), dict) else {}
            for flag, mark in (("code", "`"), ("bold", "*"), ("italic", "_"), ("strike", "~")):
                core = piece.strip()
                if styled and style.get(flag) and core:
                    lead = piece[:len(piece) - len(piece.lstrip())]
                    piece = lead + mark + core + mark + piece[len(lead) + len(core):]
            said.append(piece)
        elif kind == "link" and isinstance(element.get("url"), str):
            shown = element.get("text")
            said.append("<%s|%s>" % (element["url"], shown) if isinstance(shown, str) and shown.strip()
                        else "<%s>" % element["url"])
        elif kind == "emoji" and isinstance(element.get("name"), str):
            said.append(":%s:" % element["name"])
        elif kind == "user" and isinstance(element.get("user_id"), str):
            said.append("<@%s>" % element["user_id"])
        elif kind == "usergroup" and isinstance(element.get("usergroup_id"), str):
            said.append("<!subteam^%s>" % element["usergroup_id"])
        elif kind == "channel" and isinstance(element.get("channel_id"), str):
            said.append("<#%s>" % element["channel_id"])
        elif kind == "broadcast" and isinstance(element.get("range"), str):
            said.append("<!%s>" % element["range"])
        else:
            raise _Unread("%s holds %s, which the tool does not read, so its words cannot be judged"
                          % (where, json.dumps(element)[:120]))
    return "".join(said)


def _slack_rich_text(block, where):
    """The words of a rich_text block, one line for each of its parts and each item of a list."""
    parts = block.get("elements")
    if not isinstance(parts, list):
        raise _Unread('%s has no list of "elements"' % where)
    lines = []
    for part in parts:
        kind = part.get("type") if isinstance(part, dict) else None
        if kind == "rich_text_section":
            lines.append(_slack_rich_inline(part.get("elements"), where))
        elif kind == "rich_text_list" and isinstance(part.get("elements"), list):
            for item in part["elements"]:
                lines.append("• " + _slack_rich_inline(item.get("elements") if isinstance(item, dict) else None, where))
        elif kind == "rich_text_preformatted":
            lines.append("```%s```" % _slack_rich_inline(part.get("elements"), where, styled=False))
        elif kind == "rich_text_quote":
            lines.append("\n".join("> " + line for line in _slack_rich_inline(part.get("elements"), where).split("\n")))
        else:
            raise _Unread("%s holds a part of the type %s, which the tool does not read, so its words cannot be "
                          "judged" % (where, json.dumps(kind)))
    return "\n".join(line.strip("\n") for line in lines)


def _slack_blocks_text(blocks, of, labels=None):
    """The words of a list of blocks as Slack shows them, written as the mrkdwn the checker reads: a
    header as a bold line, a button that opens a link as that link. A picture and a divider hold no
    words. The label of each button that acts is added to labels, where a list is handed in."""
    if not isinstance(blocks, list):
        raise _Unread('the "blocks" of %s are no list' % of)
    labels = [] if labels is None else labels
    lines = []
    for at, block in enumerate(blocks, 1):
        here = "block %d of %s" % (at, of)
        kind = block.get("type") if isinstance(block, dict) else None
        if kind == "header":
            lines.append("*%s*" % _slack_text_object(block.get("text"), "the text of " + here))
        elif kind == "section":
            fields = block.get("fields", [])
            if not isinstance(fields, list) or (block.get("text") is None and not fields):
                raise _Unread('%s is a section with neither "text" nor a list of "fields"' % here)
            if block.get("text") is not None:
                lines.append(_slack_text_object(block["text"], "the text of " + here))
            lines += [_slack_text_object(field, "a field of " + here) for field in fields]
            if block.get("accessory") is not None:
                lines.append(_slack_element(block["accessory"], "the accessory of " + here, labels))
        elif kind in ("context", "actions"):
            elements = block.get("elements")
            if not isinstance(elements, list):
                raise _Unread('%s has no list of "elements"' % here)
            if kind == "actions":
                lines += [_slack_element(element, "an element of " + here, labels) for element in elements]
            else:
                lines.append(" ".join(_slack_text_object(element, "an element of " + here) for element in elements
                                      if not (isinstance(element, dict) and element.get("type") == "image")))
        elif kind == "rich_text":
            lines.append(_slack_rich_text(block, here))
        elif kind == "image":
            if block.get("title") is not None:
                lines.append(_slack_text_object(block["title"], "the title of " + here))
        elif kind != "divider":
            raise _Unread("%s is of the type %s, which the tool does not read, so its words cannot be judged"
                          % (here, json.dumps(kind)))
    return "\n".join(line for line in lines if line.strip())


def _slack_attachments_text(attachments, labels=None):
    """The words of a message's attachments as Slack shows them under it, as mrkdwn: each one's
    older parts in the order Slack lays them out, then its blocks. Every part is either read, known
    to carry no words, or refused: a part passed over would be drawn unjudged."""
    if not isinstance(attachments, list):
        raise _Unread('its "attachments" are no list')
    labels = [] if labels is None else labels
    lines = []
    for at, given in enumerate(attachments, 1):
        here = "attachment %d of its message" % at
        if not isinstance(given, dict):
            raise _Unread("%s is %s, and an attachment is an object" % (here, json.dumps(given)))
        if given.get("actions") is not None:
            raise _Unread('%s carries "actions", the older buttons, which the tool does not read. Send its '
                          "buttons as blocks" % here)
        for key in given:
            if key not in SLACK_ATTACHMENT_TEXTS + SLACK_ATTACHMENT_OTHERS + SLACK_ATTACHMENT_WORDLESS:
                raise _Unread("%s carries %s, a part the tool does not read, so any words Slack shows from it "
                              "would go unjudged. The parts it reads are %s"
                              % (here, json.dumps(key), ", ".join(SLACK_ATTACHMENT_TEXTS + SLACK_ATTACHMENT_OTHERS)))
        for key in SLACK_ATTACHMENT_TEXTS + ("title_link",):
            if given.get(key) is not None and not isinstance(given[key], str):
                raise _Unread('the "%s" of %s is %s, and it is text' % (key, here, json.dumps(given[key])))
        fields = given.get("fields")
        fields = [] if fields is None else fields
        if not isinstance(fields, list) or any(not isinstance(field, dict) for field in fields):
            raise _Unread('the "fields" of %s are no list of objects' % here)
        for field in fields:
            for key, value in field.items():
                if key not in ("title", "value", "short"):
                    raise _Unread('a field of %s carries %s, a part the tool does not read. A field holds "title", '
                                  '"value" and "short"' % (here, json.dumps(key)))
                if key != "short" and value is not None and not isinstance(value, str):
                    raise _Unread('the "%s" of a field of %s is %s, and it is text' % (key, here, json.dumps(value)))
        lines += [given.get("pretext") or "", given.get("author_name") or ""]
        if given.get("title"):
            lines.append("<%s|%s>" % (given["title_link"].strip(), given["title"]) if given.get("title_link")
                         else "*%s*" % given["title"])
        lines.append(given.get("text") or "")
        for field in fields:
            lines += ["*%s*" % field["title"] if field.get("title") else "", field.get("value") or ""]
        if given.get("blocks") is not None:
            lines.append(_slack_blocks_text(given["blocks"], here, labels))
        lines.append(given.get("footer") or "")
    return "\n".join(line for line in lines if line.strip())


def _slack_wordings(message):
    """What Slack shows of one message, as [(where a rule is broken, the wording the checker reads,
    the labels of the buttons that act in it)]. The text alone is the message where nothing else is
    sent. Blocks are shown in the channel in place of the text, which Slack then shows in a
    notification, so both are judged; attachments are shown under whichever the channel shows, and
    are judged with it."""
    labels = []
    under = (_slack_attachments_text(message["attachments"], labels)
             if message.get("attachments") is not None else "")
    if message.get("blocks") is not None and message["blocks"] != []:
        inside = []
        shown = _slack_blocks_text(message["blocks"], "its message", inside)
        if not shown.strip():
            raise _Unread("its blocks hold no words, so the channel would show none of the message")
        return [("in its text, which Slack shows in a notification", message["text"], []),
                ("in its blocks%s, which Slack shows in the channel" % (" with its attachments" if under else ""),
                 "\n".join(part for part in (shown, under) if part), inside + labels)]
    if under or labels:
        return [("with its attachments, which Slack shows under it",
                 "\n".join(part for part in (message["text"], under) if part), labels)]
    return [("", message["text"], [])]


def _slack_second_message(given, at=None):
    """The first field of a tab, outside its "message", that holds a payload or a part of one."""
    if isinstance(given, dict):
        for key, value in given.items():
            if at is None and key == "message":
                continue
            top = key if at is None else at
            if key in SLACK_MESSAGE_FIELDS or key == "messages":
                return top
            found = _slack_second_message(value, top)
            if found is not None:
                return found
    elif isinstance(given, list):
        for value in given:
            found = _slack_second_message(value, at)
            if found is not None:
                return found
    return None


def _slack_record(spec, project):
    """The project's record of what its alerts may do beyond the standard, as (its path, every alert
    key the spec lists), or (None, []) for a spec that names none."""
    named, keys = spec.get("record"), spec.get("alertKeys")
    if named is None:
        if keys is not None:
            raise ChromeError('the spec lists "alertKeys" and names no "record". The keys are what the project\'s '
                              "record of its alerts is read against, so name the record, as its path from the "
                              'project\'s root, or take "alertKeys" out')
        return None, []
    if not isinstance(named, str) or not named.strip():
        raise ChromeError('"record" names the project\'s record of what its alerts may do beyond the standard, as '
                          "its path from the project's root, and this spec gives %s" % json.dumps(named))
    if (not isinstance(keys, list) or not keys
            or any(not isinstance(key, str) or not re.fullmatch(r"[^\s,]+", key) for key in keys)):
        raise ChromeError('the spec names the record %s, which is read against every alert the project posts, so '
                          'list their keys in "alertKeys", each as text with no space or comma in it'
                          % named.strip())
    root = os.path.realpath(project)
    path = os.path.realpath(os.path.join(root, named.strip()))
    if os.path.commonpath([root, path]) != root:
        raise ChromeError("the spec names the record %s, which is outside the project %s. Name the record the "
                          "project keeps, by its path from the project's root" % (named.strip(), root))
    if not os.path.isfile(path):
        raise ChromeError("the spec names the record %s, and the project holds no such file: %s"
                          % (named.strip(), path))
    return path, keys


def _slack_said(variant, record, keys):
    """What a tab leaves unsaid or says wrongly about its message, as sentences; none when the checker
    can be handed it."""
    wrong = []
    kind = variant.get("kind")
    if kind is None:
        wrong.append('it names no "kind". Say which kind of post it is: %s' % ", ".join(SLACK_KINDS))
    elif kind not in SLACK_KINDS:
        wrong.append('its "kind" is %s, and the kinds of post are: %s' % (json.dumps(kind), ", ".join(SLACK_KINDS)))
    if "urgent" in variant:
        if not isinstance(variant["urgent"], bool):
            wrong.append('its "urgent" is %s, and it is true or false' % json.dumps(variant["urgent"]))
    elif kind in SLACK_URGENT_KINDS:
        wrong.append('it names no "urgent". An alert and its reminder open with a mention when the problem is '
                     "urgent, so say true where it is costing money or stopping customers now, and false "
                     "where it is not")
    if record is None:
        if "alert" in variant:
            wrong.append('it names the alert %s, and the spec names no "record". An alert\'s key is read against '
                         "the project's record of what its alerts may do beyond the standard, so name that "
                         'record in the spec, or take "alert" out' % json.dumps(variant["alert"]))
    elif "alert" not in variant:
        wrong.append('it names no "alert". The spec names the project\'s record, so say which of the project\'s '
                     "alerts this message is: %s" % ", ".join(keys))
    elif variant["alert"] not in keys:
        wrong.append('its "alert" is %s, which is not among the spec\'s "alertKeys": %s'
                     % (json.dumps(variant["alert"]), ", ".join(keys)))
    names = variant.get("names", [])
    if not isinstance(names, list) or any(not isinstance(name, str) or not name.strip() for name in names):
        wrong.append('its "names" is %s, and it is a list of texts: each name its message shows on a list line, as '
                     "the code was handed it" % json.dumps(names))
    second = _slack_second_message(variant)
    if second is not None:
        wrong.append('it carries %s beside its "message", a second message or a part of one, which the checker '
                     "would never read. A tab carries one message, the one that is judged and drawn, so give "
                     "any other (a reply, a recovery, the next of a list) a tab of its own" % json.dumps(second))
    message = variant.get("message")
    if not isinstance(message, dict):
        wrong.append('it carries no "message", the payload the code sends, so there is no text to check. A tab '
                     'hands its builder one message, as "message": {"text": "..."}')
    elif not isinstance(message.get("text"), str) or not message["text"].strip():
        if message.get("blocks"):
            wrong.append("its message is sent as blocks with no text. The text is what Slack shows in a "
                         "notification, and it is the only part of a message sent with blocks that is drawn yet "
                         "(claude-config#4343), so a message with none is not drawn. Send a text with the blocks")
        else:
            wrong.append('its message has no "text" to check')
    elif message.get("mrkdwn") is False:
        wrong.append('its message sets "mrkdwn" to false, so Slack shows the text as typed, asterisks and all, '
                     'and no first line of it is bold. Take "mrkdwn" out where the code sends the message')
    return wrong


def _slack_labels_over(label, passed, labels):
    """The rule a passing wording still breaks once the labels of its buttons that act are counted
    toward it, as a list of one or none. Slack shows each label, and the checker reads text that
    holds no button, so the labels are added to the count its OK line gives and held to the limit
    that line gives: the count and the limit stay the checker's own."""
    if not labels:
        return []
    counted = re.fullmatch(r"OK: wording (\d+) of (\d+) characters", passed)
    if not counted:
        raise ChromeError("the slack-alerts checker passed %s in a line the tool cannot read a count from (%s), "
                          "so the labels of its buttons could not be counted toward the wording, and nothing "
                          "was written: %s" % (label, passed[:120], SLACK_CHECKER))
    letters = sum(len(one) for one in labels)
    total, limit = int(counted.group(1)) + letters + len(labels), int(counted.group(2))
    if total <= limit:
        return []
    return ["wording-length: the wording is %d characters with the labels of its buttons that act (%d of them, %d "
            "characters); the limit is %d (bullet sentences count; short list labels, a list line that is only a "
            "listed name, code block and link do not)"
            % (total, len(labels), letters, limit)]


class SlackNamesRefused(ChromeError):
    pass


SLACK_NAMES_REFUSAL = "check_alert.py: names: "


@contextlib.contextmanager
def _slack_names_files(label, names, beside):
    given = []
    with contextlib.ExitStack() as made:
        try:
            folder = made.enter_context(tempfile.TemporaryDirectory()) if names else None
            for option, said in (("--names", json.dumps(names)), ("--beside", beside)) if names else ():
                path = os.path.join(folder, option.strip("-"))
                with open(path, "w", encoding="utf-8", errors="replace") as handle:
                    handle.write(said)
                given.append("%s=%s" % (option, path))
        except OSError as err:
            raise ChromeError("the names of %s could not be written to a file for the slack-alerts checker (%s), so no "
                              "message was judged and nothing was written" % (label, err.strerror or err))
        yield given


def _slack_beside(wordings, at):
    return "\n".join(wording for _, wording, _ in wordings[:at] + wordings[at + 1:])


def _slack_verdict(label, wording, labels, variant, app, record, keys, names=(), beside=""):
    """The checker's verdict on one wording of a tab's message: each rule it breaks as "rule: what was
    measured", none when it passes. A pass is exit 0 with the checker's own "OK:" line and no failure
    named; a fail is exit 1 with each rule named. A run that ends any other way raises, since no
    message was judged by it. labels are those of the wording's buttons that act, counted toward a
    wording that passes."""
    command = [sys.executable, SLACK_CHECKER, "--kind=" + variant["kind"]]
    if variant.get("urgent") is True:
        command.append("--urgent")
    if app is not None:
        command.append("--app=" + app)
    if record is not None:
        command += ["--record=" + record, "--alert=" + variant["alert"], "--alert-keys=" + ",".join(keys)]
    wait = _slack_wait()
    try:
        with _slack_names_files(label, names, beside) as files:
            ran = subprocess.run(command + files, input=wording.encode("utf-8", errors="replace"),
                                 capture_output=True, timeout=wait)
    except subprocess.TimeoutExpired:
        raise ChromeError("the slack-alerts checker did not end within %g second%s on %s, so no message was "
                          "judged and nothing was written: %s" % (wait, "" if wait == 1 else "s", label, SLACK_CHECKER))
    except OSError as err:
        raise ChromeError("the slack-alerts checker could not be started (%s), so no message was judged and "
                          "nothing was written: %s" % (err.strerror or err, SLACK_CHECKER))
    printed = [line.strip() for line in ran.stdout.decode("utf-8", errors="replace").splitlines() if line.strip()]
    failures = [line[len("FAIL "):].strip() for line in printed if line.startswith("FAIL ")]
    passed = [line for line in printed if line.startswith("OK:")]
    if ran.returncode == 0 and not failures and passed:
        return _slack_labels_over(label, passed[0], labels)
    if ran.returncode == 1 and failures:
        return failures
    errors = [line.strip() for line in ran.stderr.decode("utf-8", errors="replace").splitlines() if line.strip()]
    said = errors[-1] if errors else "; ".join(printed)[:300] if printed else "nothing"
    if ran.returncode == 0:
        how = ("ended with exit 0 and named a rule broken on %s, so its verdict cannot be read" if failures
               else 'ended with exit 0 and no "OK:" line on %s, which is how it says a message passes, so the '
                    "message was not judged")
    elif ran.returncode == 1:
        how = "failed %s and named no rule, so the message could not be judged"
    else:
        how = "could not judge %%s (exit %d)" % ran.returncode
    refusal = SlackNamesRefused if names and said.startswith(SLACK_NAMES_REFUSAL) else ChromeError
    raise refusal("the slack-alerts checker %s, and nothing was written: %s. It said: %s"
                  % (how % label, SLACK_CHECKER, said))


def _slack_failures(label, variant, app, record, keys):
    """Every rule one tab's message breaks, in each wording of it Slack shows, with where; a sentence
    in their place where a part of the message cannot be read. None when the whole of it passes."""
    try:
        wordings = _slack_wordings(variant["message"])
    except _Unread as err:
        return [str(err)]
    return [("%s: %s" % (where, failure)) if where else failure
            for at, (where, wording, labels) in enumerate(wordings)
            for failure in _slack_verdict(label, wording, labels, variant, app, record, keys, variant.get("names", []),
                                          _slack_beside(wordings, at))]


def slack_wording(spec, base, tabs, what):
    """Refuses a round or design of the slack kind unless each of its messages passes the checker of
    the Slack alert standard, so a message that fails it is never drawn for approval
    (claude-config#5091). Returns the line of script that hands the shared drawing the texts that
    were judged, to go after the drawing's own script: the drawing draws no other text.

    tabs is [(label, variant)]: what a refusal calls each tab or frame, and the object its builder is
    handed, which says what the message is and carries the payload the code sends:

        "kind":    "alert" | "recovery" | "reminder" | "digest" | "request"
        "urgent":  true | false          on an alert and on a reminder, whose mention depends on it
        "alert":   "<the alert's key>"   where the spec names the project's record
        "names":   ["...", "..."]        the names its list lines show, where one is long (claude-config#5940)
        "message": {"text": "...", "blocks": [...], "attachments": [...]}

    The spec names the project's record of what its alerts may do beyond the standard, where the
    project keeps one, in "record" (its path from the project's root), with every alert the project
    posts in "alertKeys". The checker is run on each wording of a tab's message Slack shows, with the
    name of the app the project records, which a message must not open with: the text, and the words
    of its blocks and attachments where it has them (_slack_wordings), with the labels of its buttons
    that act counted toward the wording (_slack_labels_over). A tab carries one message: a second
    payload anywhere else in it is refused, since nothing would judge it.

    Raises ChromeError naming each tab that fails and every rule it breaks, and likewise where a tab
    does not say what its message is, a part of its message cannot be read, the checker is not
    there, or a run of it ends as neither a pass nor a fail. what is "round" or "design", for the
    refusal's words."""
    if not os.path.isfile(SLACK_CHECKER):
        raise ChromeError("a Slack %s is drawn once each of its messages passes the checker of the slack-alerts "
                          "skill, and the checker is not there: %s. Run claude-sync pull to put the skill back."
                          % (what, SLACK_CHECKER))
    try:
        app = slack_app.sender(spec, base)
    except slack_app.Refused as err:
        raise ChromeError(str(err))
    record, keys = _slack_record(spec, app["project"])
    refused = []
    for label, variant in tabs:
        wrong = _slack_said(variant, record, keys)
        if not wrong:
            wrong = _slack_failures(label, variant, app["name"] if app["recorded"] else None, record, keys)
        if wrong:
            refused.append("  %s:\n%s" % (label, "\n".join("    " + line for line in wrong)))
    if refused:
        raise ChromeError("%d of the %s's %d Slack messages cannot be drawn, so nothing was written. A message is "
                          "drawn once it passes the checker of the slack-alerts skill:\n%s\nA rule a message "
                          "breaks is fixed where the code words the message, as "
                          "~/.claude/skills/slack-alerts/SKILL.md says, and the payload the code then sends goes "
                          "in the %s. What one leaves unsaid is added to the spec. One rule is lifted for one "
                          "alert only by an entry Dan dated in the project's record: never add one to make a "
                          "message pass." % (len(refused), what, len(tabs), "\n".join(refused), what))
    # Frozen, so a builder can neither add a text of its own to the list nor put another in its place.
    return ("SlackMock.checked = %s;\nObject.freeze(SlackMock.checked);\nObject.freeze(SlackMock);\n"
            % script_text(json.dumps([variant["message"]["text"] for _, variant in tabs])))


def shared_screen(name, builder, builder_name):
    """A settled design drawn in a shared screen (claude-config#1413): the terminal, a Claude Code mod's
    own chrome. Each frame is then the screen alone at the size its builder draws it, as the switcher
    draws it, with the screen's script and stylesheet ahead of the round's. A screen the score does not
    know (design_file.SCREEN_KINDS) is refused."""
    if name not in SCREEN_KINDS:
        raise ChromeError('a settled design is drawn in one of the shared screens %s, and the spec asks for "%s"'
                          % (", ".join(SCREEN_KINDS), name))
    script, styles = load_screen(name, builder, builder_name)
    return {"kind": "screen", "page": name, "line": SCREEN_KINDS[name] + ".", "script": script,
            "styles": styles, "slot": None, "width": None, "height": None, "source": None}


HEADLESS_DOM = os.path.join(HERE, "headless-dom.sh")


def find_chrome():
    """The Chrome a terminal design's windows are measured in (claude-config#1422), found by the one
    lookup every hidden Chrome uses, score/headless_chrome.py: a separate build, never the Google Chrome
    Dan uses (claude-config#2191). With none, the design is refused, naming the install command."""
    try:
        return headless_chrome.find()
    except headless_chrome.NoHiddenChrome as err:
        raise ChromeError("a design drawn in the terminal has each frame's window measured in Chrome before it is "
                          "written, so the width it is scored at is the width it draws (claude-config#1422), and "
                          "%s" % err)


# Added to the settled page, which holds designFrameDocument and designFrameTrouble: each frame drawn in an
# iframe at its declared width, as the score's web adapter draws it, and its terminal window's drawn width
# read back, or, for a frame not drawn whole, designFrameTrouble's reading of it (claude-config#1539).
MEASURE = """<script>
(function () {
  var frames = __FRAMES__, out = {}, left = frames.length;
  function done() {
    var pre = document.createElement("pre");
    pre.id = "DR-MEASURE";
    pre.textContent = JSON.stringify(out);
    document.body.append(pre);
  }
  if (!left) return done();
  frames.forEach(function (pair) {
    var f = document.createElement("iframe");
    f.style.cssText = "width:" + pair[1] + "px;height:400px;border:0";
    f.onload = function () {
      var w = f.contentWindow, d = f.contentDocument, trouble = designFrameTrouble(w && w.DR_FRAME);
      var slot = d && d.getElementById("dr-slot"), win = slot && slot.querySelector(".term-window");
      if (trouble) out[pair[0]] = {why: trouble};
      else out[pair[0]] = {width: win ? win.getBoundingClientRect().width : null};
      if (--left === 0) done();
    };
    f.srcdoc = designFrameDocument(pair[0]);
    document.body.append(f);
  });
})();
</script>"""


def measure_screen_windows(page, frames, chrome_bin, deadline=60):
    """{frame id: {"width": pixels or None} or {"why": what kept it from being drawn whole}} for a terminal
    design: the settled page as written, each frame drawn in headless Chrome at its declared width and its
    terminal window's width read, None where the frame draws no window. One Chrome run for every frame."""
    at = page.rfind("</body>")
    if at < 0:
        raise ChromeError("the settled page has no </body> to measure its frames from")
    probe = page[:at] + MEASURE.replace("__FRAMES__", script_text(json.dumps(
        [[f["id"], f["width"]] for f in frames]))) + page[at:]
    work = tempfile.mkdtemp(prefix="dr-measure.")
    try:
        path = os.path.join(work, "measure.html")
        with open(path, "w", encoding="utf-8", errors="replace") as fh:
            fh.write(probe)
        proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox",
                               "--virtual-time-budget=5000", "--dump-dom", "file://" + path],
                              capture_output=True, text=True,
                              env=dict(os.environ, HEADLESS_DOM_CHROME=chrome_bin, HEADLESS_DOM_DEADLINE=str(deadline)), errors="replace")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    m = re.search(r'<pre id="DR-MEASURE">(.*?)</pre>', proc.stdout, re.S)
    if proc.returncode != 0 or not m:
        raise ChromeError("Chrome (%s) did not measure the terminal windows (exit %d): %s"
                          % (chrome_bin, proc.returncode, (proc.stderr.strip() or proc.stdout[-300:]).strip()[-600:]))
    try:
        measured = json.loads(html.unescape(m.group(1)))
    except ValueError as err:
        raise ChromeError("Chrome (%s) measured the terminal windows, and its measurement could not be read (%s): %s"
                          % (chrome_bin, err, m.group(1)[:300]))
    if not isinstance(measured, dict):
        raise ChromeError("Chrome (%s) measured the terminal windows, and its measurement could not be read: %s"
                          % (chrome_bin, m.group(1)[:300]))
    missing = [f["id"] for f in frames if f["id"] not in measured]
    if missing:
        raise ChromeError("Chrome measured no terminal window for frame %s" % ", ".join(missing))
    return measured


def pixels(value):
    """A width as a reader writes it: 820, never 820.0."""
    return "%d" % value if float(value).is_integer() else "%g" % value


def window_width_problems(frames, measured):
    """One sentence for each terminal frame whose declared width is not the width its window draws, or
    that is not drawn whole, naming the frame, both numbers and the fix (claude-config#1422). A frame not
    drawn whole is said in designFrameTrouble's words, its builder or its screenShown throwing (#1539)."""
    problems = []
    for f in frames:
        got = measured[f["id"]]
        if "why" in got:
            problems.append("frame %s is not the design, because %s" % (f["id"], got["why"]))
        elif got.get("width") is None:
            problems.append("frame %s draws no terminal window, so the width it is scored at cannot be held to the "
                            "width it draws: its builder returns no Terminal.screen(...)" % f["id"])
        # A hundredth of a pixel, so a layout engine's rounding is never a mismatch and a real one always is.
        elif abs(got["width"] - f["width"]) > 0.01:
            drawn = pixels(got["width"])
            problems.append('frame %s is declared %s wide, and its terminal window is drawn %s wide, measured in '
                            'Chrome (Terminal.screen draws it at its "width", 820 when the builder names none). The '
                            'frame is scored at its declared width, so give it "width": %s, or have its builder draw '
                            "the window at %s" % (f["id"], pixels(f["width"]), drawn, drawn, pixels(f["width"])))
    return problems


def script_text(text):
    """Text safe inside a <script> element: a closing tag inside it would end the script early."""
    return text.replace("</", "<\\/")


def load_chrome(chrome, base):
    """The spec's "chrome", checked and read: {kind, slot, width, height, page | picture, source}."""
    if chrome is None:
        raise ChromeError(NO_CHROME)
    if not isinstance(chrome, dict):
        raise ChromeError('"chrome" must be an object naming what was captured; see the design rounds skill')
    captured = chrome.get("captured")
    source = chrome.get("from")
    if not isinstance(captured, str) or not captured.strip():
        raise ChromeError('"chrome" names no "captured" file. ' + NO_CHROME)
    if not isinstance(source, str) or not source.strip():
        raise ChromeError('"chrome" does not say where it was captured from ("from"): name the page or '
                          "window and when, so the chrome can be captured again when the product changes")
    path = os.path.join(base, captured)
    if not os.path.isfile(path):
        raise ChromeError("the captured chrome %s is not there" % path)
    slot = chrome.get("slot")
    if path.lower().endswith(".png"):
        try:
            width, height, _ = pngio.read_png(path)
        except pngio.PngError as err:
            raise ChromeError("the captured chrome picture cannot be read: %s" % err)
        if (not isinstance(slot, list) or len(slot) != 4
                or not all(isinstance(v, int) and not isinstance(v, bool) and v >= 0 for v in slot)
                or slot[2] == 0 or slot[3] == 0):
            raise ChromeError('a captured chrome picture needs "slot": [x, y, width, height], in whole '
                              "pixels, for where the round draws inside it")
        if slot[0] + slot[2] > width or slot[1] + slot[3] > height:
            raise ChromeError("the slot %s reaches outside the %d by %d chrome picture" % (slot, width, height))
        if chrome.get("width") not in (None, width):
            raise ChromeError("the chrome says it is %s wide, and its picture is %d" % (chrome.get("width"), width))
        with open(path, "rb") as fh:
            picture = base64.b64encode(fh.read()).decode("ascii", "replace")
        return {"kind": "png", "slot": slot, "width": width, "height": height, "picture": picture, "source": source}
    if not path.lower().endswith((".html", ".htm")):
        raise ChromeError("the captured chrome %s is neither a page (.html) nor a picture (.png)" % path)
    with open(path, encoding="utf-8", errors="replace") as fh:
        page = fh.read()
    m = ID.match(slot) if isinstance(slot, str) else None
    if not m:
        raise ChromeError('a captured chrome page needs "slot": "#<id>", the element the round draws into')
    if not re.search(r"""\bid\s*=\s*(["']?)%s\1(?=[\s>/])""" % re.escape(m.group(1)), page):
        raise ChromeError("the captured chrome %s holds no element with the id %s, so there is nowhere to draw"
                          % (path, m.group(1)))
    if not re.search(r"</head\s*>", page, re.I) or not re.search(r"</body\s*>", page, re.I):
        raise ChromeError("the captured chrome %s is not a whole page (it has no </head> or no </body>); save "
                          "it with capture-chrome.js" % path)
    width = chrome.get("width")
    if not isinstance(width, int) or isinstance(width, bool) or width <= 0:
        raise ChromeError('a captured chrome page needs "width": the width in pixels it was captured at')
    return {"kind": "html", "slot": m.group(1), "width": width, "height": None, "page": page, "source": source}


def load_chromes(listing, base):
    """The spec's "chromes" (claude-config#1474): the captured pages a settled design's frames are drawn
    in, each frame naming its own, so a design whose frames were captured from different pages (a panel
    in edit mode, a card in view mode) is one file. {name: chrome as load_chrome reads it}, in the
    spec's order. Each entry is what "chrome" takes, plus its "name"; a nameless one, two sharing a name,
    and one whose capture load_chrome refuses (said with its name) are refused."""
    if not isinstance(listing, list) or not listing:
        raise ChromeError('"chromes" lists the captured pages the frames are drawn in, each what "chrome" takes '
                          'with a "name" its frames name it by, and this spec gives %s' % json.dumps(listing))
    chromes = {}
    for n, entry in enumerate(listing, 1):
        name = entry.get("name") if isinstance(entry, dict) else None
        if not isinstance(name, str) or not name.strip():
            raise ChromeError('chrome %d has no name, which the frames drawn in it name it by ("name")' % n)
        if name in chromes:
            raise ChromeError("two chromes share the name %s, so a frame naming it could be drawn in either; "
                              "give each its own" % name)
        try:
            chromes[name] = load_chrome(entry, base)
        except ChromeError as err:
            raise ChromeError("chrome %s: %s" % (name, err))
    return chromes


def several_chromes(spec, items):
    """True when the spec lists its captured pages in "chromes" (claude-config#1474, #1536), refusing one
    beside "chrome" or a "screen", where one would win over the other. items names what draws in them
    ("frames", "options"). The one place make-settled.py and make-switcher.py ask it, so both refuse alike."""
    if "chromes" not in spec:
        return False
    kind = spec.get("screen")
    if kind is not None:
        raise ChromeError('the spec names the kind "%s", which is drawn with no captured page, and captured pages in '
                          '"chromes" as well; keep one' % kind)
    if spec.get("chrome") is not None:
        raise ChromeError('the spec names one captured page in "chrome" and several in "chromes"; keep one: "chromes" '
                          "when the %s were captured from different pages, each naming its own" % items)
    return True


def chrome_names(items, chromes, noun, whole, one_page):
    """{id: the captured page it is drawn in} for each (id, named) of items, the frames of a settled design
    or the options of a round, each naming its page in "chrome" (claude-config#1474, #1536); {} where the
    spec gives one page or none. chromes is load_chromes' {name: chrome}, or None, and one_page then says
    why there is no page to name. noun and whole name an item and the spec ("frame", "design"). Refused
    alike for both: an item naming a page in a spec of one, naming none or one the spec does not hold in
    a spec of several, and a page no item is drawn in."""
    if chromes is None:
        for iid, named in items:
            if named is not None:
                raise ChromeError('%s %s names the chrome %s, and %s, so there is none to choose: list the captured pages '
                                  'in "chromes" for each %s to name its own' % (noun, iid, json.dumps(named), one_page, noun))
        return {}
    of, used = {}, set()
    for iid, named in items:
        if named is None:
            raise ChromeError('%s %s names no chrome, and this %s is drawn in %d captured pages (%s); give it "chrome": '
                              "the one it was captured in" % (noun, iid, whole, len(chromes), ", ".join(chromes)))
        if not isinstance(named, str) or named not in chromes:
            raise ChromeError("%s %s names the chrome %s, and the %s's chromes are %s"
                              % (noun, iid, json.dumps(named), whole, ", ".join(chromes)))
        of[iid] = named
        # From every item, never from of: a round's options are named for the reader, and two may share a
        # name (only their keys are unique), which would leave one page looking unused (lessons review of #1536).
        used.add(named)
    for name in chromes:
        if name not in used:
            raise ChromeError('the chrome %s is drawn by no %s: name it on the %ss captured in it, or take it out of '
                              '"chromes"' % (name, noun, noun))
    return of


BOOT = """(function () {
  "use strict";
  var V = __VARIANT__;
  var slot = document.getElementById(__SLOT__);
  var report = { built: false, why: "" };
  /* A slot the captured page's text names but its document does not hold (an id inside a comment)
     is said as that, never as the builder throwing (lessons review of #1364). */
  if (!slot) {
    window.DR_FRAME = { built: false, noSlot: true, why: "the captured page holds no element " + __SLOT__ };
    return;
  }
  try {
    var node = buildScreen(V);
    if (!node || !node.nodeType) throw new Error("buildScreen returned no element");
    slot.replaceChildren(node);
    report.built = true;
  } catch (err) {
    report.why = String(err && err.message ? err.message : err);
  }
  window.DR_FRAME = report;
__SHOWN__
  /* A key pressed while this frame has the focus goes to the page around it, unless the design took
     it or it was typed into a field, as the switcher's own keys yield (claude-config#356). */
  document.addEventListener("keydown", function (event) {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
    var t = event.target;
    if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT|OPTION)$/.test(t.tagName || ""))) return;
    if (window.parent && window.parent !== window) window.parent.postMessage({ drKey: event.key }, "*");
  });
})();"""

# An option in the switcher is one of several frames on its stage, one shown at a time, so the switcher
# tells the builder, through report.tell, each time this option is shown, and says a throw on its page
# (claude-config#1522). Calling it as the frame loaded told every hidden option it was showing, and kept
# a throw where nothing read it.
SHOWN_BY_PAGE = """  if (report.built) report.tell = function () {
    if (typeof screenShown === "function") screenShown(V, slot.firstElementChild);
  };"""

# A frame drawn alone, as each frame of a settled design is, is shown once, as it loads, so it tells its
# builder then, through the same report.tell the switcher calls. A throw is kept as report.shownWhy, which
# designFrameTrouble reads, so the settled page, the terminal measurement and the score all say it
# (claude-config#1539): before, nothing read it, and the frame was drawn with no word of it.
SHOWN_AT_LOAD = SHOWN_BY_PAGE + """
  if (report.tell) {
    try { report.tell(); } catch (err) { report.shownWhy = String(err && err.message ? err.message : err); }
  }"""

# The one reading of a frame's report (claude-config#1539): what kept a settled frame from being drawn
# whole, as the end of a sentence, or "" when nothing did. The settled file carries it, so its own page
# says it beside the frame, make-settled.py's measurement of a terminal design (MEASURE, run on that page)
# refuses on it, and the score's adapters ask the settled file for it, each in the same words. Every cause
# is said as itself (L11): nowhere to draw, the builder throwing, or its screenShown throwing.
FRAME_TROUBLE = """/* What kept a frame of this design from being drawn whole, from the report its document leaves as
   window.DR_FRAME, or "" when nothing did (claude-config#1539). This page says it beside the frame, and the
   design match score asks this file for it, so the two never word a frame differently. */
function designFrameTrouble(report) {
  if (!report) return "its builder never ran, so nothing of the round is drawn in it";
  if (report.noSlot) return String(report.why) + ", so there is nowhere in it to draw the round";
  if (!report.built) return "its builder threw (" + String(report.why) + "), so nothing of the round is drawn in it";
  if (report.shownWhy) return "its builder's screenShown threw (" + String(report.shownWhy) + "), so whatever that draws once the frame is shown is missing from it";
  return "";
}
"""


# How a frame showing one of these documents is sized on the page around it, one copy for the switcher's
# options (claude-config#1795) and a settled design's frames (#1816): as tall as its page, and following it
# as the page changes height, with an h-full root and body reporting their content rather than the frame's
# own height. Before #1816 the settled page sized each frame once, as it loaded, from its root's scroll
# height, which never reads less than the frame, so an h-full page kept whatever height its frame began at.
# Each page names, as a JavaScript expression over the frame, whether that frame was given a height of its
# own, which is kept as given; and each calls drSize(frame) as the frame loads and whenever it is shown.
FRAME_FOLLOWS_PAGE = """/* A frame still loading its page has no root yet, and is left alone: its own load sizes it and tells
   its builder. Reading the root anyway threw, and the page said the builder's screenShown had, whenever
   an option was chosen before its frame loaded (claude-config#1467). */
function drReady(frame) {
  var doc = frame.contentDocument;
  return !!(doc && doc.documentElement && !frame.hidden);
}
/* The frame is as tall as its page, and follows it (claude-config#1795): sized when the option is shown,
   and again whenever the page changes height, a step revealing or a list opening after a click, read by
   a ResizeObserver on the page's root. Before, it was sized only on show, so a page that grew after a
   click stayed clipped inside its frame and scrolled.
   The height read is the root's own, not its scroll height, which never reads less than the frame it
   sits in, so a short screen would keep whatever height its frame started at. A root or body of h-full
   height (Slate's) is as tall as the frame and never grows with its content, so both are given an
   automatic height and a minimum of none, and report their content instead.
   A page can still hold an area as tall as its frame (a min-height: 100vh under a header), which grows
   each time the frame does, so sizing the frame to it again on every resize grew it for ever. So the
   page is read again at once at the height just set, and a resize it then reports is that same
   picture, already answered, and is left alone; only a page that changed since is sized again. Such a
   page keeps the part its own frame height added scrolled inside the frame, as it would in a window. */
function drSize(frame) {
  if (__FIXED__ || !drReady(frame)) return;
  drWatch(frame);
  var root = frame.contentDocument.documentElement;
  var tall = Math.ceil(root.getBoundingClientRect().height);
  var last = frame.drSettled;
  if (last && last.frame === frame.style.height && last.page === tall) return;
  frame.style.height = tall + "px";
  frame.drSettled = { frame: frame.style.height, page: Math.ceil(root.getBoundingClientRect().height) };
}
/* Once per loaded page, shown or hidden, before its picture is read: every option's root and body are
   changed alike, so two options drawing the same thing still read as the same picture (#1512). The
   observer is the frame's own window's, which is told of its own document's layout, and is kept on the
   frame so it lives as long as the frame does. */
function drWatch(frame) {
  var doc = frame.contentDocument;
  if (__FIXED__ || !doc || !doc.documentElement || frame.drWatching === doc) return;
  frame.drWatching = doc;
  [doc.documentElement, doc.body].forEach(function (node) {
    if (!node) return;
    node.style.setProperty("height", "auto", "important");
    node.style.setProperty("min-height", "0", "important");
  });
  var Watch = frame.contentWindow && frame.contentWindow.ResizeObserver;
  if (Watch) { frame.drWatcher = new Watch(function () { drSize(frame); }); frame.drWatcher.observe(doc.documentElement); }
}
"""


def frame_follows_page(fixed):
    """The sizing script above, with fixed, a JavaScript expression over frame that is truthy for a frame
    whose height is its own, put in its place."""
    return FRAME_FOLLOWS_PAGE.replace("__FIXED__", fixed)


def frame_document(chrome, builder, styles, variant, fixture=None, told_by_page=False):
    """The whole document for one option or frame: the captured chrome with the round drawn in it.
    told_by_page: the page around it calls the builder's screenShown each time it shows this frame, as
    the switcher does, rather than the frame calling it once as it loads."""
    # A shared screen, or a kind that ships its own drawing, goes ahead of the round's builder.
    if chrome.get("script"):
        builder, styles = on_screen(chrome["script"], chrome["styles"], builder, styles)
    scripts = ""
    if fixture is not None:
        scripts += "<script>window.DESIGN_FIXTURE = %s;</script>\n" % script_text(json.dumps(fixture))
    scripts += "<script>\n%s\n</script>\n" % script_text(builder)
    boot = BOOT.replace("__SHOWN__", SHOWN_BY_PAGE if told_by_page else SHOWN_AT_LOAD)
    boot = boot.replace("__VARIANT__", script_text(json.dumps(variant))).replace(
        "__SLOT__", json.dumps(chrome["slot"] if chrome["kind"] == "html" else "dr-slot"))
    scripts += "<script>\n%s\n</script>\n" % boot
    style = "<style>\n%s\n</style>\n" % styles if styles else ""
    if chrome["kind"] in ("none", "screen"):
        # Nothing around the round: its drawing is the body's first element, with no margin, so the
        # frame is the email or the document at its own size, as the build draws it alone (#1393), or
        # the terminal window at the size its builder gives it, which is itself the chrome (#1413).
        return ("<!doctype html>\n<html><head><meta charset=\"utf-8\">\n<style>\nhtml, body { margin: 0; }\n</style>\n"
                "%s</head><body><div id=\"dr-slot\"></div>\n%s</body></html>\n" % (style, scripts))
    if chrome["kind"] == "png":
        x, y, w, h = chrome["slot"]
        return ("<!doctype html>\n<html><head><meta charset=\"utf-8\">\n<style>\nhtml, body { margin: 0; }\n"
                ".dr-chrome { position: relative; width: %dpx; height: %dpx; "
                "background: url(data:image/png;base64,%s) no-repeat; }\n"
                "#dr-slot { position: absolute; left: %dpx; top: %dpx; width: %dpx; height: %dpx; overflow: hidden; }\n"
                "</style>\n%s</head><body><div class=\"dr-chrome\"><div id=\"dr-slot\"></div></div>\n%s</body></html>\n"
                % (chrome["width"], chrome["height"], chrome["picture"], x, y, w, h, style, scripts))
    page = chrome["page"]
    head_at = [m.start() for m in re.finditer(r"</head\s*>", page, re.I)][-1]
    page = page[:head_at] + style + page[head_at:]
    body_at = [m.start() for m in re.finditer(r"</body\s*>", page, re.I)][-1]
    return page[:body_at] + scripts + page[body_at:]
