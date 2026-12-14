"""slack_app.py: who a drawn Slack message is sent as (claude-config#3971).

A round of the slack kind shows the name and picture of the app that really posts, never an invented
one (Dan, 2026-12-03: "The real app's"). Both are read from the project's own CLAUDE.md, or its
AGENTS.md where it has no CLAUDE.md, under a heading reading "Slack apps":

    ## Slack apps

    - Harbor Alerts: `docs/slack/harbor-alerts.png`
    - Harbor Digest

One list line per app: its name as Slack shows it, then, after a colon, the path of its picture in
backticks, from the project's root. A line with no picture records the name alone. The round's spec
names the project's checkout in "project" and, where the project records more than one app, the one
that posts in "app".

sender(spec, base) answers {"name", "picture", "line", "recorded", "project"}: the picture as a data
URI, so the page needs nothing from the network, or None; the sentence the page says about where the
sender came from; whether the name is one the project records, since only a recorded name is one a
message can be checked against; and the project's folder. A
project that records no app gets a stand in, said as one. Everything else that would draw the wrong
sender raises Refused with what to change: no project named, a folder that is not there or holds
neither file, several apps and none chosen, an app that is not recorded, and a picture that is
missing, outside the project, not a picture, or too large to carry in a page.

The one reader for make-switcher.py and make-settled.py, through chrome_frame.slack_sender.
"""
import base64
import json
import os
import re

HEADING = re.compile(r"^#{1,6}\s+Slack apps?\s*#*\s*$", re.I)
ANY_HEADING = re.compile(r"^#{1,6}\s")
ENTRY = re.compile(r"^\s*[-*+]\s+(.+?)\s*$")
WITH_PICTURE = re.compile(r"^(.+?)\s*:\s*`([^`]+)`\s*$")

# The picture types Slack takes for an app, by the type a page names each as.
PICTURE_TYPES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif",
                 ".webp": "image/webp", ".svg": "image/svg+xml"}
# Slack shows it at 36 pixels, and the page carries it whole in every round, so a large file is a
# mistake in what was recorded rather than something to embed.
PICTURE_LIMIT = 512 * 1024

STAND_IN_NAME = "Slack app"


class Refused(Exception):
    """The sender cannot be read; the message says what to change."""


def recorded_apps(text):
    """[(name, picture path or None)] from a rules file's text, in the order it lists them."""
    apps = []
    inside = False
    for line in text.splitlines():
        if ANY_HEADING.match(line):
            inside = bool(HEADING.match(line.strip()))
            continue
        if not inside:
            continue
        entry = ENTRY.match(line)
        if not entry:
            continue
        with_picture = WITH_PICTURE.match(entry.group(1))
        if with_picture:
            apps.append((with_picture.group(1).strip(), with_picture.group(2).strip()))
        else:
            apps.append((entry.group(1).strip(), None))
    return apps


def _rules_file(project):
    for name in ("CLAUDE.md", "AGENTS.md"):
        path = os.path.join(project, name)
        if os.path.isfile(path):
            return name, path
    raise Refused("the spec names the project %s, which holds neither a CLAUDE.md nor an AGENTS.md to read the "
                  "Slack app from. Name the root of the project's checkout" % project)


def _picture(project, rules_name, app, relative):
    root = os.path.realpath(project)
    path = os.path.realpath(os.path.join(root, relative))
    if os.path.commonpath([root, path]) != root:
        raise Refused('%s records the picture `%s` for the app "%s", which is outside the project. Record a '
                      "picture kept in the project, by its path from the project's root" % (rules_name, relative, app))
    kind = PICTURE_TYPES.get(os.path.splitext(path)[1].lower())
    if kind is None:
        raise Refused('%s records the picture `%s` for the app "%s", which is not a picture this tool can '
                      "carry in a page. It takes: %s" % (rules_name, relative, app, ", ".join(
                          sorted(ext.lstrip(".") for ext in PICTURE_TYPES))))
    try:
        with open(path, "rb") as handle:
            data = handle.read(PICTURE_LIMIT + 1)
    except OSError as err:
        raise Refused('%s records the picture `%s` for the app "%s", and it could not be read (%s). Put the '
                      "picture there, or correct the path" % (rules_name, relative, app, err.strerror or err))
    if len(data) > PICTURE_LIMIT:
        raise Refused('%s records the picture `%s` for the app "%s", and it is over %d KB. Slack shows an '
                      "app's picture at 36 pixels, so record a small copy of it"
                      % (rules_name, relative, app, PICTURE_LIMIT // 1024))
    return "data:%s;base64,%s" % (kind, base64.b64encode(data).decode("ascii", errors="replace"))


def sender(spec, base):
    """Who the round's messages are sent as, read from the project the spec names."""
    named = spec.get("project")
    if not isinstance(named, str) or not named.strip():
        raise Refused('a Slack round shows the app that really posts, read from the project\'s own CLAUDE.md, so '
                      'name the project\'s checkout in the spec as "project": "<its folder>"')
    project = os.path.join(base, os.path.expanduser(named.strip()))
    if not os.path.isdir(project):
        raise Refused('the spec names the project %s, and there is no such folder' % project)
    rules_name, rules_path = _rules_file(project)
    try:
        with open(rules_path, encoding="utf-8", errors="replace") as handle:
            apps = recorded_apps(handle.read())
    except OSError as err:
        raise Refused("the project's %s could not be read: %s (%s)" % (rules_name, rules_path, err))

    asked = spec.get("app")
    if asked is not None and (not isinstance(asked, str) or not asked.strip()):
        raise Refused('"app" names the app that posts, as text, and this spec gives %s' % json.dumps(asked))
    names = ", ".join(name for name, _ in apps)
    if not apps:
        if asked:
            raise Refused('the spec names the app "%s", and the project\'s %s records no Slack app. Record it there '
                          'under a "Slack apps" heading, as a list line: its name, then a colon and its picture\'s '
                          "path in backticks" % (asked.strip(), rules_name))
        return {"name": STAND_IN_NAME, "picture": None, "recorded": False, "project": project,
                "line":"The sender's name and picture are a stand in: this project's %s records no Slack app."
                        % rules_name}
    if asked:
        chosen = [a for a in apps if a[0] == asked.strip()]
        if not chosen:
            raise Refused('the spec names the app "%s", and the project\'s %s records: %s. Name one of those, as '
                          "it is written there" % (asked.strip(), rules_name, names))
    elif len(apps) > 1:
        raise Refused("the project's %s records more than one Slack app (%s), so say which one posts these "
                      'messages in the spec, as "app": "<its name>"' % (rules_name, names))
    else:
        chosen = apps
    name, relative = chosen[0]
    if relative is None:
        return {"name": name, "picture": None, "recorded": True, "project": project,
                "line":"Sent as %s, the app this project's %s records, with a stand in for its picture, which is "
                        "not recorded there." % (name, rules_name)}
    return {"name": name, "picture": _picture(project, rules_name, name, relative), "recorded": True,
            "project": project, "line": "Sent as %s, the app this project's %s records." % (name, rules_name)}
