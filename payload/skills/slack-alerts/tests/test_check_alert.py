"""Tests for check_alert.py, the checker beside the slack-alerts skill (claude-config#3159).

Run by hooks/lib/skill-python-tests.py with every other skill's tests, so nothing registers them.
Every rule the checker names is driven to fail here at least once (L1), and a rule that no case
below fails is itself a failure, so a rule added later cannot ship unseen. The passing cases are
the shapes the standard describes, one per kind of post. The skill's own examples are run through
the checker too, because a rule is copied through its worked example (L562). Nothing here reaches
Slack.
"""
import json
import keyword
import os
import re
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL_DIR = os.path.dirname(HERE)
sys.path.insert(0, SKILL_DIR)
# The skill folder is carried to both Macs by the sync, so loading the checker leaves no bytecode
# folder behind in it (claude-config#2600).
sys.dont_write_bytecode = True

import check_alert  # noqa: E402

# Characters the style rules ban from source are built by code point, so this file holds none.
ARROW = chr(0x2192)
LONG_DASH = chr(0x2014)
SHORT_DASH = chr(0x2013)
SIREN = chr(0x1F6A8)
DOT = chr(0x2022) + " "
FENCE = "```"
LINK = "<https://example.com/runs/88|View run>"
MENTION = "<@U012ABCDEF>"
# The default mention on an urgent alert and its reminder (Dan, 2026-11-17: "@here").
HERE_MENTION = "<!here>"

LEAD = "*Pull request 641 has a check stuck on pending*"
CAUSE = "A CI re-run finished without reporting its result."
EXPLAINED = (
    "The export volume filled up while the copy step was still running.",
    "Nobody was told, because the notice goes out only after the last step.",
    "The next run starts from the copy step once the volume has room again.",
)
SHORT_LIST = (
    "Invoice 1042, 9:30 AM ET, Nov 13: Ridgeway Dental and Acme Holdings Inc.",
    "Maya Ortiz for 9:00 AM to 5:00 PM ET, Nov 14",
    "Dr. J. P. de la Cruz, St. Mary's Clinic: none of its 12 advisors is free",
    "priya.nolan@example.com, 1:45 PM ET, Nov 16: the invite was deleted",
    "Introductory call with the new...",
)
LINKED_NAMES = tuple(
    f"<https://example.com/pulls/{n}|Stop the nightly export from running twice when the copy step is slow>, merged"
    for n in range(641, 645)
)

# name: (kind, urgent, the message)
GOOD = {
    "a plain alert": ("alert", False, "\n".join([
        "*Pull request 641 has a check stuck on pending*",
        "A CI re-run finished without reporting its result.",
        "<https://example.com/pulls/641|View pull request>",
    ])),
    "an alert with a list and an error block": ("alert", False, "\n".join([
        "*1 of 3 accounts was not created*",
        DOT + "priya.nolan@example.com",
        FENCE + 'HTTP 503 {"error":{"code":503,"message":"The service is currently unavailable."}}' + FENCE,
        "<https://example.com/onboarding/88|Open onboarding>",
    ])),
    "an alert whose error block sits on its own lines": ("alert", False, "\n".join([
        "*The sales report was not updated for October and November*",
        FENCE,
        "HTTP 503 Service Unavailable",
        FENCE,
        LINK,
    ])),
    "an urgent alert with a full list and an overflow line": ("alert", True, "\n".join([
        HERE_MENTION + " *6 times offered for 4:30 PM ET, Oct 14 have no free advisor*",
        DOT + "North team: none of its 12 advisors is free",
        DOT + "South team: nobody is on its rota",
        DOT + "East team: none of its 9 advisors is free",
        DOT + "West team: none of its 9 advisors is free",
        DOT + "Central team: none of its 9 advisors is free",
        "and 1 more",
        "<https://example.com/logs|Open slot logs>",
    ])),
    "a reminder": ("reminder", True, "\n".join([
        HERE_MENTION + " *Still open after 2 hours: 6 offered times have no free advisor*",
        "<https://example.com/logs|Open slot logs>",
    ])),
    "an urgent alert mentioning the person a project's CLAUDE.md names": ("alert", True, "\n".join([
        MENTION + " *3 of 40 invoices were not sent this morning*",
        "<https://example.com/invoices|View failed invoices>",
    ])),
    "a recovery with no link": ("recovery", False, "*Recovered: every offered time has a free advisor*"),
    "a recovery with a time range": ("recovery", False, "\n".join([
        "*Recovered: the import workflow is back to normal speed*",
        "It ran slow from 9:45 AM to 10:16 AM ET.",
        "<https://example.com/workflows/7|Open workflow>",
    ])),
    "a digest": ("digest", False, "\n".join([
        "*3 imports were skipped last week, 1 of them for a missing column*",
        DOT + 'Orders, 2:46 PM ET, Nov 13: no column named "total"',
        DOT + "Customers, 10:12 AM ET, Nov 14: the file was empty",
        DOT + "Refunds, 4:03 PM ET, Nov 12: the file was empty",
        "<https://example.com/imports|Open import log>",
    ])),
    "a request to a person": ("request", False, "\n".join([
        MENTION + " *Priya asks you to approve a refund of $240 on order 1038*",
        '"The parcel arrived damaged." It is over the $200 she can approve herself.',
        "<https://example.com/refunds/77|Open refund>",
    ])),
    "a time given with its date": ("alert", False, "\n".join([
        "*The nightly export last ran at 3:05 PM ET, Nov 14*",
        LINK,
    ])),
    # Several links, each to a different page the reader must visit (Dan, 18 Nov 2026, #3226).
    "an alert naming four bookings each linked to its own page": ("alert", False, "\n".join([
        "*4 bookings for Nov 21 have no advisor assigned*",
        DOT + "<https://example.com/bookings/1041|Booking 1041>, Ridgeway Dental",
        DOT + "<https://example.com/bookings/1042|Booking 1042>, Corner Bakery",
        DOT + "<https://example.com/bookings/1047|Booking 1047>, Elm Street Books",
        DOT + "<https://example.com/bookings/1050|Booking 1050>, Harbor Florist",
    ])),
    "an alert naming three people each linked to their own page": ("alert", False, "\n".join([
        "*3 advisors have no shifts set for next week*",
        DOT + "<https://example.com/people/12|Maya Ortiz>",
        DOT + "<https://example.com/people/31|Sam Whitfield>",
        DOT + "<https://example.com/people/47|Priya Nolan>",
    ])),
    # One listed thing linked to its own page is the same rule with a list of one: its link is the
    # one the reader acts on, so no closing link is asked for under it.
    "an alert naming one booking linked to its own page": ("alert", False, "\n".join([
        "*1 booking for Nov 21 has no advisor assigned*",
        DOT + "<https://example.com/bookings/1041|Booking 1041>, Ridgeway Dental",
    ])),
    # One link is judged as several are: a listed thing with no page of its own stays unlinked.
    "an alert naming two bookings, only one with a page": ("alert", False, "\n".join([
        "*2 bookings for Nov 21 have no advisor assigned*",
        DOT + "<https://example.com/bookings/1041|Booking 1041>, Ridgeway Dental",
        DOT + "A booking with no page, Corner Bakery",
    ])),
    "linked list lines and a closing link to a different page": ("alert", False, "\n".join([
        "*2 advisors have no shifts set for next week*",
        DOT + "<https://example.com/people/12|Maya Ortiz>",
        DOT + "<https://example.com/people/31|Sam Whitfield>",
        "<https://example.com/rota|Open rota>",
    ])),
    # A link per listed request or booking, each on a closing line and labeled with who and when
    # (Dan, 18 Nov 2026, #5124). The label shapes are the ones a project's builders write, with
    # invented names: a window on one day, across days, whole days, and nobody's name on record.
    "an alert whose closing links each name whose request and its window": ("alert", False, "\n".join([
        "*4 time off requests were approved but their bookings were not moved*",
        DOT + "Maya Ortiz, 9:00 AM to 5:00 PM ET, Nov 7",
        DOT + "Sam Whitfield, 9:00 AM ET, Aug 21 to 5:00 PM ET, Aug 22",
        DOT + "Priya Nolan, Oct 7 (all day, ET)",
        DOT + "An advisor, Oct 26 to Oct 29 (all day, ET)",
        "<https://example.com/time-off?request=501|Open Maya Ortiz's request for 9:00 AM to 5:00 PM ET, Nov 7>",
        "<https://example.com/time-off?request=502|Open Sam Whitfield's request for 9:00 AM ET, Aug 21 to 5:00 PM ET, Aug 22>",
        "<https://example.com/time-off?request=503|Open Priya Nolan's request for Oct 7 (all day, ET)>",
        "<https://example.com/time-off?request=504|Open the request for Oct 26 to Oct 29 (all day, ET)>",
    ])),
    # The fullest shape a builder writes: a link for each of the five listed, then one general link
    # for the ones behind "and 2 more".
    "an alert with five per booking links and a general one for the rest": ("alert", False, "\n".join([
        "*7 upcoming calls had their invites changed in the calendar*",
        DOT + "Maya Ortiz, 4:05 PM ET, Oct 19: moved to 5:05 PM ET, Oct 19",
        DOT + "Sam Whitfield, 9:30 AM ET, Oct 20: the invite was deleted",
        DOT + "Priya Nolan, 10:00 AM ET, Oct 20: the invite was declined",
        DOT + "An advisor, 11:15 AM ET, Oct 20: the invite was deleted",
        DOT + "Maya Ortiz, 1:45 PM ET, Oct 21: now ends 2:30 PM ET, Oct 21",
        "and 2 more",
        "<https://example.com/bookings/1041|Open Maya Ortiz's booking at 4:05 PM ET, Oct 19>",
        "<https://example.com/bookings/1042|Open Sam Whitfield's booking at 9:30 AM ET, Oct 20>",
        "<https://example.com/bookings/1047|Open Priya Nolan's booking at 10:00 AM ET, Oct 20>",
        "<https://example.com/bookings/1050|Open the booking at 11:15 AM ET, Oct 20>",
        "<https://example.com/bookings/1052|Open Maya Ortiz's booking at 1:45 PM ET, Oct 21>",
        "<https://example.com/bookings|Look up bookings>",
    ])),
    "an alert about one request, its one link labeled with who and when": ("alert", False, "\n".join([
        "*1 time off request was approved but its bookings were not moved*",
        "<https://example.com/time-off?request=501|Open Maya Ortiz's request for 9:00 AM to 5:00 PM ET, Nov 7>",
    ])),
    "a sentence on its own bullet within the limit": ("alert", False, "\n".join([LEAD, DOT + CAUSE, LINK])),
    "a sentence on its own hyphen line within the limit": ("alert", False, "\n".join([LEAD, "- " + CAUSE, LINK])),
    "a bullet list of short labels past 200 characters": ("alert", False, "\n".join([LEAD, *(DOT + label for label in SHORT_LIST), "and 3 more", LINK])),
    "a hyphen list of short labels past 200 characters": ("alert", False, "\n".join([LEAD, *("- " + label for label in SHORT_LIST), "and 3 more", LINK])),
    "a list of long linked names": ("digest", False, "\n".join([LEAD, *(DOT + name for name in LINKED_NAMES)])),
    "label lines that each hold an id": ("alert", False, "\n".join([LEAD, *(f"{DOT}Queue row for the nightly warehouse export: {n}" for n in range(4817, 4822)), LINK])),
}


def alert(*lines, link=LINK):
    return "\n".join(list(lines) + ([link] if link else []))

STILL = MENTION + " *Still open after 2 hours: 6 offered times have no free advisor*"
TOO_LONG = "A CI re-run finished without reporting its result and " + "the pull request behind it now shows a pending check " * 3 + "today."

PHONE = "+12125550147"

# (what is wrong, kind, urgent, apps, the message, the rule that must fail)
BAD = [
    ("a first line that is not bold", "alert", False, (), alert("Pull request 641 has a check stuck on pending"), "first-line-bold"),
    ("a generic title as the first line", "alert", False, (), alert("*Deploy alert*", "A CI re-run finished without reporting its result."), "first-line-title"),
    ("a three word title", "alert", False, (), alert("*Workflow Execution Failed*"), "first-line-title"),
    ("the app's name opening the message", "alert", False, ("Harbor",), alert("*Harbor deploy failed on main today*"), "app-name"),
    ("an emoji character", "alert", False, (), alert(SIREN + " " + LEAD), "emoji"),
    ("an emoji shortcode", "alert", False, (), alert(":rotating_light: " + LEAD), "emoji"),
    ("wording over 200 characters", "alert", False, (), alert(LEAD, TOO_LONG), "wording-length"),
    ("three bullet sentences over 200 characters", "alert", False, (), alert(LEAD, *(DOT + said for said in EXPLAINED)), "wording-length"),
    ("three hyphen sentences over 200 characters", "alert", False, (), alert(LEAD, *("- " + said for said in EXPLAINED)), "wording-length"),
    ("bullet sentences with no full stop over 200 characters", "alert", False, (), alert(LEAD, *(DOT + said.rstrip(".") for said in EXPLAINED)), "wording-length"),
    ("bullet sentences after a label over 200 characters", "alert", False, (), alert(LEAD, *(f"{DOT}Step {n}: {said}" for n, said in enumerate(EXPLAINED, 1))), "wording-length"),
    ("two sentences under the first line", "alert", False, (), alert(LEAD, "A CI re-run finished without reporting its result. The run was started by hand."), "sentences"),
    ("a sentence under a reminder", "reminder", True, (), alert(STILL, "The same four advisors are affected."), "sentences"),
    ("an error block over 500 characters", "alert", False, (), alert(LEAD, FENCE + "x" * 501 + FENCE), "error-block"),
    ("two error blocks", "alert", False, (), alert(LEAD, FENCE + "HTTP 503" + FENCE, FENCE + "HTTP 500" + FENCE), "error-block"),
    ("an alert with no link", "alert", False, (), alert(LEAD, link=None), "link-missing"),
    ("a link that is not the last line", "alert", False, (), "\n".join([LEAD, LINK, "A CI re-run finished without reporting its result."]), "link-last"),
    # Two links once failed whatever they opened. Dan reversed that on 18 Nov 2026 (#3226): several
    # links are fine when each opens a different page, so two to the same page is what fails now.
    ("two links to the same page", "alert", False, (), alert(LEAD, "<https://example.com/runs/88/|Open run log>"), "link-repeat"),
    ("two links on one list line", "alert", False, (), alert(LEAD, DOT + "<https://example.com/p/1|Maya Ortiz> and <https://example.com/p/2|Sam Whitfield>"), "link-count"),
    ("a link in the first line beside a closing link", "alert", False, (), alert("*Pull request <https://example.com/pulls/641|641> has a check stuck on pending*"), "link-count"),
    ("a single link in the first line", "alert", False, (), alert("*Pull request <https://example.com/pulls/641|641> has a check stuck on pending*", link=None), "link-count"),
    ("a sentence after two closing links", "alert", False, (), "\n".join([LEAD, "<https://example.com/rota|Open rota>", LINK, "A CI re-run finished without reporting its result."]), "link-last"),
    ("a one word label on the first of two closing links", "alert", False, (), alert(LEAD, "<https://example.com/rota|rota>"), "link-label"),
    ("a link inside a sentence", "alert", False, (), alert(LEAD, "Start with the <https://example.com/a|runbook section>."), "link-count"),
    ("an arrow in the link label", "alert", False, (), alert(LEAD, link=f"<https://example.com/x|View execution {ARROW}>"), "link-label"),
    ("a one word link label", "alert", False, (), alert(LEAD, link="<https://example.com/x|open>"), "link-label"),
    ("a link label that only points", "alert", False, (), alert(LEAD, link="<https://example.com/x|Click here>"), "link-label"),
    ("a link labeled with a bare number", "alert", False, (), alert(LEAD, link="<https://example.com/requests/4817|4817>"), "link-label"),
    ("a link labeled with its own address", "alert", False, (), alert(LEAD, link="<https://example.com/requests/4817|https://example.com/requests/4817>"), "link-label"),
    ("a per request link that says who and not when", "alert", False, (), alert(LEAD, link="<https://example.com/requests/4817|Open Maya Ortiz's request>"), "link-label"),
    ("one vague label among per request links", "alert", False, (), "\n".join([
        "*2 time off requests were approved but their bookings were not moved*",
        "<https://example.com/time-off?request=501|Open Maya Ortiz's request for 9:00 AM to 5:00 PM ET, Nov 7>",
        "<https://example.com/time-off?request=502|Open the other request for more details>",
    ]), "link-label"),
    # Dan, 14 Dec 2026: at most five per item links, and one general link for the listed things
    # that have none of their own.
    ("six per booking links", "alert", False, (), "\n".join(
        ["*6 upcoming calls had their invites changed in the calendar*"]
        + [DOT + f"Maya Ortiz, {n}:05 PM ET, Oct 19: the invite was deleted" for n in range(1, 6)]
        + ["and 1 more"]
        + [f"<https://example.com/bookings/10{n}|Open Maya Ortiz's booking at {n}:05 PM ET, Oct 19>" for n in range(1, 7)]
        + ["<https://example.com/bookings|Look up bookings>"]
    ), "link-items"),
    ("per booking links for some of the list and none for the rest", "alert", False, (), "\n".join([
        "*3 upcoming calls had their invites changed in the calendar*",
        DOT + "Maya Ortiz, 4:05 PM ET, Oct 19: the invite was deleted",
        DOT + "Sam Whitfield, 9:30 AM ET, Oct 20: the invite was deleted",
        DOT + "Priya Nolan, 10:00 AM ET, Oct 20: the invite was declined",
        "<https://example.com/bookings/1041|Open Maya Ortiz's booking at 4:05 PM ET, Oct 19>",
        "<https://example.com/bookings/1042|Open Sam Whitfield's booking at 9:30 AM ET, Oct 20>",
    ]), "link-items"),
    ("a bare address", "alert", False, (), alert(LEAD, "https://example.com/actions/runs/19234567890"), "bare-url"),
    ("a month written as digits", "alert", False, (), alert("*The sales report was not updated for 2026-10 and 2026-11*"), "time-format"),
    ("a UTC timestamp", "alert", False, (), alert(LEAD, "The last run recorded was 2026-11-12T12:04:00Z."), "time-format"),
    ("seconds and a named zone", "alert", False, (), alert(LEAD, "It failed at 9:42:07 AM EST."), "time-format"),
    ("a lower case am or pm", "alert", False, (), alert(LEAD, "It failed at 4:30pm ET."), "time-format"),
    ("a 24 hour time", "alert", False, (), alert(LEAD, "It failed at 16:10 today."), "time-format"),
    ("a time with no zone", "alert", False, (), alert(LEAD, "It failed at 4:30 PM today."), "time-format"),
    ("a year beside a date", "alert", False, (), alert(LEAD, "It failed at 4:30 PM ET, Nov 17, 2026."), "time-format"),
    ("a mention on an internal alert", "alert", False, (), alert(MENTION + " " + LEAD), "mention"),
    ("an urgent alert with no mention", "alert", True, (), alert(LEAD), "mention"),
    ("a request that mentions nobody", "request", False, (), alert("*Priya asks you to approve a refund of $240 on order 1038*"), "mention"),
    ("a list of six", "alert", False, (), alert(LEAD, *[f"{DOT}Team {n}: nobody is free" for n in range(6)]), "list-length"),
    ("labelled lines in place of a sentence", "alert", False, (), alert(LEAD, "*Advisors affected:* Maya Ortiz, Sam Whitfield", "*What leads see:* times that may already be taken"), "labelled-lines"),
    ("a closing line that says nothing is needed", "recovery", False, (), "*Recovered: every offered time has a free advisor*\nNo action is needed.", "filler"),
    ("a line saying there is nothing to do yet", "alert", True, (), alert(MENTION + " " + LEAD, "Nothing to do yet."), "filler"),
    ("a sentence about how the check works", "alert", False, (), alert(LEAD, "This check fires after 3 failed runs in a row."), "filler"),
    ("a sentence about when it will post again", "alert", False, (), alert(LEAD, "It posts again at 11:26 AM ET if it is still failing."), "filler"),
    ("a machine plural", "alert", False, (), alert("*2 user(s) could not be created today*"), "machine-plural"),
    ("capitals for emphasis", "alert", False, (), alert(LEAD, "The main branch is NOT live."), "capitals"),
    ("an issue number", "alert", False, (), alert(LEAD, "It is the same fault as #628."), "issue-ref"),
    ("a long dash", "alert", False, (), alert(LEAD, f"A CI re-run finished {LONG_DASH} with no result."), "dash"),
    ("a spaced hyphen", "alert", False, (), alert(LEAD, "A CI re-run finished - with no result."), "dash"),
    ("a bare id", "alert", False, (), alert("*Order 8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3 was skipped at step 8*"), "raw-id"),
    ("a full phone number in the first line", "alert", False, (), alert(f"*The text to {PHONE} was not sent today*"), "phone-number"),
    ("a recovery that does not open with Recovered", "recovery", False, (), "*Every offered time has a free advisor again*", "recovery-opening"),
    ("a recovery header with nothing after it", "recovery", False, (), "*Recovered*", "recovery-opening"),
    ("a reminder that does not open with Still open after", "reminder", True, (), alert(MENTION + " *6 offered times have no free advisor*"), "reminder-opening"),
    ("an empty message", "alert", False, (), "  \n", "empty"),
]


def rules_failed(text, kind, urgent=False, apps=()):
    return [rule for rule, _ in check_alert.check(text, kind, urgent=urgent, apps=apps)]


def method_name(prefix, words):
    return prefix + re.sub(r"[^a-z0-9]+", "_", words.lower()).strip("_")


class GoodMessages(unittest.TestCase):
    """The shapes the standard describes pass with no failure at all."""


class BadMessages(unittest.TestCase):
    """Each message breaks one rule, and the checker names that rule."""


def _good(kind, urgent, text):
    def test(self):
        self.assertEqual(check_alert.check(text, kind, urgent=urgent), [])
    return test


def _bad(kind, urgent, apps, text, rule):
    def test(self):
        self.assertIn(rule, rules_failed(text, kind, urgent, apps))
    return test


for _name, (_kind, _urgent, _text) in GOOD.items():
    setattr(GoodMessages, method_name("test_passes_", _name), _good(_kind, _urgent, _text))
for _what, _kind, _urgent, _apps, _text, _rule in BAD:
    setattr(BadMessages, method_name(f"test_fails_{_rule.replace('-', '_')}_on_", _what), _bad(_kind, _urgent, _apps, _text, _rule))


class Coverage(unittest.TestCase):
    def test_no_two_cases_share_a_method_name(self):
        good = [name for name in vars(GoodMessages) if name.startswith("test_")]
        bad = [name for name in vars(BadMessages) if name.startswith("test_")]
        self.assertEqual(len(good), len(GOOD))
        self.assertEqual(len(bad), len(BAD))

    def test_every_rule_the_checker_names_has_a_case_that_fails_it(self):
        seen = {rule for _, kind, urgent, apps, text, rule in BAD if rule in rules_failed(text, kind, urgent, apps)}
        self.assertEqual(sorted(set(check_alert.RULES) - seen), [])

    def test_every_rule_a_case_names_is_one_the_checker_declares(self):
        self.assertEqual(sorted({rule for *_, rule in BAD} - set(check_alert.RULES)), [])

    def test_nothing_inside_the_error_block_is_judged_as_wording(self):
        # That text is the other system's own, so no wording rule reads it.
        inside = alert(LEAD, FENCE + f"2026-11-12T12:04:00Z NOT FOUND {LONG_DASH} see #628 8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3 https://example.com/x user(s)" + FENCE)
        self.assertEqual(check_alert.check(inside, "alert"), [])

    def test_the_length_failure_states_the_measured_length_and_the_limit(self):
        # A refusal can then be acted on without rereading the standard.
        said = dict(check_alert.check(alert(LEAD, TOO_LONG), "alert")).get("wording-length", "")
        self.assertIn("200", said)
        self.assertTrue(any(ch.isdigit() for ch in said.replace("200", "")), said)

    def test_the_length_failure_counts_what_the_reader_sees_and_says_bullet_sentences_count(self):
        for mark in (DOT, "- "):
            with self.subTest(mark=mark):
                text = alert(LEAD, *(mark + said for said in EXPLAINED), DOT + "Queue row: 4817")
                said = dict(check_alert.check(text, "alert")).get("wording-length", "")
                seen = len(" ".join([LEAD.strip("*"), *EXPLAINED]))
                self.assertIn(f"the wording is {seen} characters", said)
                self.assertIn("bullet sentences count", said)

    def test_a_bullet_sentence_is_held_to_the_limit_to_the_character(self):
        room = check_alert.WORDING_LIMIT - len(LEAD.strip("*")) - 1
        for spare, rules in ((0, []), (1, ["wording-length"])):
            with self.subTest(over_by=spare):
                sentence = "It stopped at " + "x" * (room + spare - len("It stopped at .")) + "."
                self.assertEqual(rules_failed(alert(LEAD, DOT + sentence), "alert"), rules)

    def test_which_list_lines_hold_a_sentence(self):
        for line, holds in (
            ("Nobody answered.", True),
            ("Is anyone free?", True),
            ('Order 1038: "The parcel arrived damaged."', True),
            (f"Order 1038: {chr(0x201C)}The parcel arrived damaged.{chr(0x201D)}", True),
            ("The disk was full. Retry by hand", True),
            ("<https://example.com/b/1|Booking 1041> was never sent.", True),
            ("The nightly export stopped at the copy step", True),
            ("The nightly export stopped at the step", False),
            ("Acme Holdings Inc.", False),
            ("Sam W.", False),
            ("The disk is full. 40 orders are waiting", True),
            ("Nobody knows why it can't.", True),
            (f"Nobody knows why it can{CURLY_APOSTROPHE}t.", True),
            ("Dr. Lee, Room 4", False),
            ("Is nobody free in Room A?", True),
            ("Nobody can join Room B!", True),
            ("I said no.", True),
            ("Order no. 4817", False),
            ("Dock No. B12", False),
            ("Maya Ortiz, ext. 4410", False),
            ("Dock No. 4, 3.5 tons", False),
            ("Ridgeway Dental, Nov. 14 at 9:30 a.m. 4 seats", False),
            ("Approx. 40 orders", False),
            ("Introductory call with...", False),
            ("Queue row: 8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3", False),
            *((label, False) for label in SHORT_LIST + LINKED_NAMES),
        ):
            for mark in (DOT, "- "):
                with self.subTest(line=mark + line):
                    self.assertEqual(check_alert.holds_sentence(mark + line), holds)

    def test_the_urgent_mention_failure_names_here_as_the_default(self):
        # Dan, 2026-11-17, asked who an urgent alert mentions: "@here". The failure says so, so the
        # fix it prompts is the default rather than a hunt for one person.
        for kind in ("alert", "reminder"):
            text = alert(STILL.split(" ", 1)[1]) if kind == "reminder" else alert(LEAD)
            said = dict(check_alert.check(text, kind, urgent=True)).get("mention", "")
            self.assertIn(HERE_MENTION, said, kind)
            self.assertIn("CLAUDE.md", said, kind)

    def test_the_request_mention_failure_names_the_person_asked_not_here(self):
        # A request still goes to the person asked (Dan, 2026-11-17).
        text = alert("*Priya asks you to approve a refund of $240 on order 1038*")
        said = dict(check_alert.check(text, "request")).get("mention", "")
        self.assertIn("person asked", said)
        self.assertNotIn(HERE_MENTION, said)

    def test_an_unknown_kind_is_refused_by_the_function_too(self):
        with self.assertRaises(ValueError):
            check_alert.check(LEAD, "banner")


def run(args, text):
    return subprocess.run([sys.executable, "-I", os.path.join(SKILL_DIR, "check_alert.py")] + args, input=text, capture_output=True, text=True)


class CommandLine(unittest.TestCase):
    def test_exits_0_and_reports_the_wording_used_on_a_pass(self):
        done = run(["--kind", "alert"], GOOD["a plain alert"][2])
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("of 200", done.stdout)

    def test_the_wording_it_reports_on_a_pass_counts_a_bullet_sentence_and_not_a_label(self):
        done = run(["--kind", "alert"], alert(LEAD, DOT + CAUSE, "- Queue row: 4817"))
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(done.stdout.strip(), f"OK: wording {len(LEAD.strip('*') + ' ' + CAUSE)} of 200 characters")

    def test_exits_1_and_names_the_rule_on_a_failure(self):
        done = run(["--kind", "alert"], alert("*Deploy alert*"))
        self.assertEqual(done.returncode, 1)
        self.assertIn("first-line-title", done.stdout)

    def test_exits_2_when_no_kind_is_given(self):
        self.assertEqual(run([], GOOD["a plain alert"][2]).returncode, 2)

    def test_exits_2_on_a_kind_the_standard_does_not_have(self):
        self.assertEqual(run(["--kind", "banner"], GOOD["a plain alert"][2]).returncode, 2)

    def test_an_empty_message_exits_1_never_0(self):
        self.assertEqual(run(["--kind", "alert"], "   \n").returncode, 1)

    def test_takes_the_app_name_and_fails_a_message_that_opens_with_it(self):
        done = run(["--kind", "alert", "--app", "Harbor"], alert("*Harbor deploy failed on main today*"))
        self.assertEqual(done.returncode, 1)
        self.assertIn("app-name", done.stdout)

    def test_takes_the_urgent_flag(self):
        done = run(["--kind", "reminder", "--urgent"], GOOD["a reminder"][2])
        self.assertEqual(done.returncode, 0, done.stdout)

    def test_reads_the_message_from_a_file(self):
        path = os.path.join(HERE, "fixture-plain-alert.txt")
        done = run(["--kind", "alert", path], "")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_a_file_that_cannot_be_read_exits_2_and_says_so(self):
        # Exit 1 means the message broke a rule, so a file that is not there must not share it.
        done = run(["--kind", "alert", os.path.join(HERE, "no-such-message.txt")], "")
        self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
        self.assertIn("no-such-message.txt", done.stderr)
        self.assertNotIn("Traceback", done.stderr)

    def with_record(self, record_text, extra, message):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "slack-alerts-record.txt")
            with open(path, "w", encoding="utf-8", errors="strict") as handle:
                handle.write(record_text)
            return run(["--kind", "alert", "--record", path] + extra, message)

    def test_takes_a_record_and_the_alert_a_message_is(self):
        keys = ["--alert-keys", ",".join(KEYS)]
        done = self.with_record(ALL_THREE, ["--alert", "time-off-note"] + keys, time_off("MT"))
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        done = self.with_record(ALL_THREE, ["--alert", "nightly-export"] + keys, time_off("MT"))
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn("time-format", done.stdout)

    def test_a_malformed_record_exits_2_naming_the_file_and_line(self):
        record = ALL_THREE + "\n2026-11-18 page-watch exempt bare-urls"
        done = self.with_record(record, ["--alert", "page-watch", "--alert-keys", ",".join(KEYS)], time_off("ET"))
        self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
        self.assertIn("slack-alerts-record.txt", done.stderr)
        self.assertIn("line 6", done.stderr)
        self.assertNotIn("Traceback", done.stderr)

    def test_a_record_that_cannot_be_read_exits_2(self):
        done = run(["--kind", "alert", "--record", os.path.join(HERE, "no-such-record.txt"),
                    "--alert", "page-watch", "--alert-keys", "page-watch"], time_off("ET"))
        self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
        self.assertIn("no-such-record.txt", done.stderr)
        self.assertNotIn("Traceback", done.stderr)

    def test_a_record_and_an_alert_go_together(self):
        keys = ["--alert-keys", ",".join(KEYS)]
        given = [
            self.with_record(ALL_THREE, keys, time_off("ET")),
            self.with_record(ALL_THREE, ["--alert", "page-watch"], time_off("ET")),
            run(["--kind", "alert", "--alert", "page-watch"] + keys, time_off("ET")),
            self.with_record(ALL_THREE, ["--alert", "not-posted"] + keys, time_off("ET")),
        ]
        for done in given:
            self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
            # Refused for the pairing, by name, never as an option the checker does not know.
            self.assertNotIn("unrecognized arguments", done.stderr)
            self.assertNotIn("Traceback", done.stderr)
        self.assertIn("not-posted", given[3].stderr)

    def test_a_byte_that_is_not_utf8_is_judged_and_quoted_back_not_raised(self):
        # A message can carry any byte. It is still judged on its rules, and the failure line that
        # quotes it back must print, from standard input and from a file alike.
        message = b"*Deploy \xff alert*\n<https://example.com/pulls/641|View pull request>\n"
        command = [sys.executable, "-I", os.path.join(SKILL_DIR, "check_alert.py"), "--kind", "alert"]
        piped = subprocess.run(command, input=message, capture_output=True)
        # Written here, not kept as a fixture, so the repository holds no file with such a byte.
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "message.txt")
            with open(path, "wb") as handle:
                handle.write(message)
            filed = subprocess.run(command + [path], capture_output=True)
        for done in (piped, filed):
            self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
            self.assertIn(b"first-line-title", done.stdout)
            self.assertNotIn(b"Traceback", done.stderr)


# A project's record (claude-config#3226). Every key, date and message below is invented; no real
# project's record is held here, since each entry is the owner's to add with his own date.
KEYS = ("time-off-note", "queue-backlog", "page-watch", "nightly-export")
ALL_THREE = "\n".join([
    "# date      alert key       what it allows",
    "2026-11-18  time-off-note   own-zone",
    "",
    "2026-11-18  queue-backlog   labelled-id",
    "2026-11-18  page-watch      exempt bare-url",
])
UUID = "8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3"
QUEUE_LEAD = "*2 queue rows were not picked up in an hour*"
PAGE_LEAD = "*The status page stopped answering at 3:05 PM ET*"


def time_off(zone_text):
    return alert("*Maya Ortiz is off on Nov 20*", f"She is away from 9:00 AM to 1:00 PM {zone_text}.")


def recorded(text=ALL_THREE, keys=KEYS):
    return check_alert.parse_record(text, keys)


def judged(text, alert_key, record_text=ALL_THREE, kind="alert"):
    return rules_failed_with(text, kind, recorded(record_text), alert_key)


def rules_failed_with(text, kind, record, alert_key):
    return [rule for rule, _ in check_alert.check(text, kind, record=record, alert=alert_key)]


# (what is wrong with the record, its text, words the error must carry)
BAD_RECORDS = [
    ("an allowance the checker does not know", "2026-11-18 time-off-note any-zone", "line 1"),
    ("an exemption naming a rule that does not exist", "2026-11-18 page-watch exempt bare-urls", "bare-urls"),
    ("an exemption naming no rule", "2026-11-18 page-watch exempt", "line 1"),
    ("an exemption from saying anything at all", "2026-11-18 page-watch exempt empty", "line 1"),
    ("an exemption from the phone number rule", "2026-11-18 page-watch exempt phone-number", "line 1"),
    ("a file that is not text", "2026-11-18 page-watch exempt bare-url\n" + chr(0) + "x", "line 2"),
    ("an exemption naming two rules", "2026-11-18 page-watch exempt bare-url link-count", "line 1"),
    ("a key the project does not post", "# a comment first\n2026-11-18 page-wacth exempt bare-url", "line 2"),
    ("an entry with no date", "page-watch exempt bare-url", "line 1"),
    ("a date that is not a day on the calendar", "2026-11-31 page-watch exempt bare-url", "2026-11-31"),
    ("a date written another way", "Nov 18 page-watch exempt bare-url", "line 1"),
    ("an own zone carrying a zone of its own", "2026-11-18 time-off-note own-zone MT", "line 1"),
    ("a labelled id carrying a word after it", "2026-11-18 queue-backlog labelled-id always", "line 1"),
    ("a date with nothing after it", "2026-11-18", "line 1"),
    ("a wildcard in place of a key", "2026-11-18 * exempt bare-url", "line 1"),
    ("the same entry twice", "2026-11-18 page-watch exempt bare-url\n2026-11-19 page-watch exempt bare-url", "line 2"),
]


class ProjectRecord(unittest.TestCase):
    """A project records, each with the owner's date, the alerts that take an own zone, a labelled
    id or an exemption from one rule (claude-config#3226). Each is accepted only in its narrow form,
    and only on the alert keys the record names."""

    def test_a_project_that_records_nothing_is_refused_exactly_as_before(self):
        # Every refusing case, judged with an empty record and a key, fails exactly as it does
        # with no record at all: nothing is allowed until the owner records it.
        empty = recorded("", ("any-alert",))
        for what, kind, urgent, apps, text, rule in BAD:
            with self.subTest(case=what):
                self.assertEqual(
                    check_alert.check(text, kind, urgent=urgent, apps=apps, record=empty, alert="any-alert"),
                    check_alert.check(text, kind, urgent=urgent, apps=apps),
                )

    def test_the_three_forms_are_refused_without_a_record(self):
        self.assertIn("time-format", rules_failed(time_off("MT"), "alert"))
        self.assertIn("raw-id", rules_failed(alert(QUEUE_LEAD, DOT + "Queue row: " + UUID), "alert"))
        self.assertIn("bare-url", rules_failed(alert(PAGE_LEAD, "https://status.example.com/health"), "alert"))

    def test_an_own_zone_passes_on_a_recorded_alert(self):
        for zone in check_alert.OWN_ZONES:
            with self.subTest(zone=zone):
                self.assertEqual(judged(time_off(zone), "time-off-note"), [])

    def test_the_own_zones_are_the_ones_the_owner_chose(self):
        # Issue #3226 and its comment, 18 Nov 2026: CT, MT, PT, AKT and HST, and AZ for Arizona.
        self.assertEqual(sorted(check_alert.OWN_ZONES), ["AKT", "AZ", "CT", "HST", "MT", "PT"])

    def test_et_still_passes_on_an_own_zone_alert(self):
        self.assertEqual(judged(time_off("ET"), "time-off-note"), [])

    def test_a_zone_the_list_does_not_hold_fails_on_an_own_zone_alert(self):
        for zone in ("CET", "AEST", "MST", "PDT", "UTC", "Mountain"):
            with self.subTest(zone=zone):
                self.assertIn("time-format", judged(time_off(zone), "time-off-note"))

    def test_an_own_zone_fails_on_an_alert_the_record_does_not_name_for_it(self):
        self.assertIn("time-format", judged(time_off("MT"), "nightly-export"))
        self.assertIn("time-format", judged(time_off("MT"), "queue-backlog"))

    def test_a_labelled_id_on_its_own_list_line_passes_on_a_recorded_alert(self):
        for label in ("Queue row", "Job", "Batch id"):
            with self.subTest(label=label):
                text = alert(QUEUE_LEAD, f"{DOT}{label}: {UUID}", "- Queue row: 0b7e4d11-2c3a-4e5f-8a9b-1c2d3e4f5a6b")
                self.assertEqual(judged(text, "queue-backlog"), [])

    def test_an_id_outside_that_narrow_form_fails_on_a_recorded_alert(self):
        shapes = {
            "an id with no label": alert(QUEUE_LEAD, DOT + UUID),
            "an id in a sentence": alert(QUEUE_LEAD, f"Row {UUID} was retried."),
            "an id in the first line": alert(f"*Row {UUID} was not picked up in an hour*"),
            "a labelled id with more words after it": alert(QUEUE_LEAD, f"{DOT}Queue row: {UUID}, retried twice"),
            "a label that is not a word": alert(QUEUE_LEAD, f"{DOT}#: {UUID}"),
            "a labelled id that is not a list line": alert(QUEUE_LEAD, f"Queue row: {UUID}"),
        }
        for what, text in shapes.items():
            with self.subTest(shape=what):
                self.assertIn("raw-id", judged(text, "queue-backlog"))

    def test_a_short_number_needs_no_record(self):
        # The skill says so: only a long id is refused, so "Queue row: 4817" passes as it is.
        self.assertEqual(check_alert.check(alert(QUEUE_LEAD, DOT + "Queue row: 4817"), "alert"), [])

    def test_a_labelled_id_fails_on_an_alert_the_record_does_not_name_for_it(self):
        text = alert(QUEUE_LEAD, DOT + "Queue row: " + UUID)
        self.assertIn("raw-id", judged(text, "page-watch"))

    def test_a_bare_address_passes_on_an_alert_exempted_from_that_rule(self):
        text = alert(PAGE_LEAD, "https://status.example.com/health")
        self.assertEqual(judged(text, "page-watch"), [])

    def test_a_bare_address_fails_on_an_alert_that_is_not_exempted(self):
        text = alert(PAGE_LEAD, "https://status.example.com/health")
        for key in ("nightly-export", "time-off-note", "queue-backlog"):
            with self.subTest(key=key):
                self.assertIn("bare-url", judged(text, key))

    def test_an_exemption_lifts_that_one_rule_and_no_other(self):
        # An unlabelled link inside a sentence breaks link-count as well as bare-url, and the
        # exemption from bare-url leaves link-count in force.
        text = alert(PAGE_LEAD, "It answers at <https://status.example.com/health>.")
        failed = judged(text, "page-watch")
        self.assertNotIn("bare-url", failed)
        self.assertIn("link-count", failed)

    def test_a_malformed_record_is_an_error_naming_the_line(self):
        for what, text, words in BAD_RECORDS:
            with self.subTest(record=what):
                with self.assertRaises(check_alert.RecordError) as raised:
                    recorded(text)
                self.assertIn(words, str(raised.exception))

    def test_a_malformed_record_never_allows_anything(self):
        # One bad line refuses the whole record, so a record half read never passes a message.
        text = ALL_THREE + "\n2026-11-18 page-watch exempt everything"
        with self.assertRaises(check_alert.RecordError):
            recorded(text)

    def test_a_record_file_that_is_not_utf8_is_refused_not_read_with_replaced_bytes(self):
        # The bad byte sits in a comment, so a record read with replaced bytes would load cleanly
        # and allow the entry below it. Read strictly, the whole file is refused.
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "slack-alerts-record.txt")
            with open(path, "wb") as handle:
                handle.write(b"# note: caf\xe9\n2026-11-18 page-watch exempt bare-url\n")
            with self.assertRaises(check_alert.RecordError) as raised:
                check_alert.load_record(path, KEYS)
        self.assertIn("not UTF-8", str(raised.exception))
        self.assertIn(path, str(raised.exception))

    def test_a_record_with_only_comments_allows_nothing(self):
        record = recorded("# nothing recorded yet\n\n", KEYS)
        self.assertIn("time-format", rules_failed_with(time_off("MT"), "alert", record, "time-off-note"))

    def test_judging_with_a_record_needs_the_alert_it_is(self):
        with self.assertRaises(ValueError):
            check_alert.check(time_off("MT"), "alert", record=recorded())
        with self.assertRaises(ValueError):
            check_alert.check(time_off("MT"), "alert", alert="time-off-note")
        with self.assertRaises(ValueError):
            check_alert.check(time_off("MT"), "alert", record=recorded(), alert="not-a-posted-alert")

    def test_the_calls_an_older_project_makes_still_work(self):
        # A project's copy is refreshed byte for byte, so its existing calls must keep working.
        text = GOOD["a plain alert"][2]
        self.assertEqual(check_alert.check(text, "alert"), [])
        self.assertEqual(check_alert.check(text, "alert", False, ("Shop Admin",)), [])
        self.assertEqual(check_alert.check(text, "alert", urgent=False, apps=()), [])


OWNER_ON_LINKS = ("Multiple links are fine if they genuinely link to different pages and I have to go "
                  "to each of them to fix the problem.")


class SeveralLinks(unittest.TestCase):
    """Several links pass when each opens a different page (Dan, 18 Nov 2026, #3226). Whether each is
    a page the reader must act on is the writer's to judge: the checker sees only the targets."""

    def test_the_repeat_failure_names_the_target_after_trimming_a_slash_and_a_fragment(self):
        for second in ("https://example.com/runs/88/", "https://example.com/runs/88#logs", "https://example.com/runs/88/#logs"):
            with self.subTest(second=second):
                said = dict(check_alert.check(alert(LEAD, f"<{second}|Open run log>"), "alert")).get("link-repeat", "")
                self.assertIn("https://example.com/runs/88", said)

    def test_a_different_query_or_path_is_a_different_page(self):
        text = alert(LEAD, "<https://example.com/runs/88?attempt=2|Open second attempt>",
                     "<https://example.com/runs/89|View next run>")
        self.assertEqual(check_alert.check(text, "alert"), [])

    def test_a_bare_address_still_fails_beside_several_links(self):
        text = "\n".join([GOOD["an alert naming three people each linked to their own page"][2],
                          DOT + "https://example.com/people/52"])
        self.assertIn("bare-url", rules_failed(text, "alert"))

    def test_the_owners_words_sit_beside_the_rule_in_the_checker(self):
        with open(os.path.join(SKILL_DIR, "check_alert.py"), encoding="utf-8", errors="strict") as handle:
            source = " ".join(line.strip().lstrip("#").strip() for line in handle)
        self.assertTrue(OWNER_ON_LINKS in source, "the checker does not quote the owner's words")
        self.assertTrue("18 Nov 2026" in source)

    def test_the_checker_says_it_checks_only_that_the_targets_differ(self):
        self.assertIn("only that their targets differ", " ".join(check_alert.__doc__.split()))


OWNER_ON_PER_ITEM_LINKS = "keep a link per booking and update the standard"
E_ACUTE = chr(0xE9)
CURLY_APOSTROPHE = chr(0x2019)

# Labels a per item link may carry. The first seven are the shapes a project's builders write
# (a request and its window, a booking and its time, each with and without a name on record); the
# rest are names and times those builders can be handed.
PER_ITEM_LABELS = (
    "Open Maya Ortiz's request for 9:00 AM to 5:00 PM ET, Nov 7",
    "Open Maya Ortiz's request for 9:00 AM ET, Aug 21 to 5:00 PM ET, Aug 22",
    "Open Maya Ortiz's request for Oct 7 (all day, ET)",
    "Open Maya Ortiz's request for Oct 26 to Oct 29 (all day, ET)",
    "Open the request for 9:00 AM to 5:00 PM ET, Nov 7",
    "Open Maya Ortiz's booking at 4:05 PM ET, Oct 19",
    "Open the booking at 4:05 PM ET, Oct 19",
    "Open Maya Ortiz's request for Nov 7 to Nov 9",
    "Open Mary-Jane O'Neil's request for Nov 7",
    "Open J. P. de la Cruz's booking at 4:05 PM ET, Oct 19",
    f"Open Ren{E_ACUTE}e Dubois's booking at 4:05 PM ET",
    "Open James's time off request for Nov 7",
    f"Open Maya Ortiz{CURLY_APOSTROPHE}s booking at 4:05 PM ET, Oct 19",
    "View Sam Whitfield's shift on Sat, Nov 14 at 3:05 PM ET",
    "Retry Priya Nolan's sync from 3:05 PM ET, Nov 14",
)
SHORT_LABELS = ("View run", "Open sync page", "Look up bookings", "Open Team Time Off", "View this run", "Open booking 1041")
# (what is wrong with it, the label)
VAGUE_LABELS = (
    ("only points", "Click here"),
    ("only points", "Read more"),
    ("only points", "View this"),
    ("only points", "Open it"),
    ("only points", "Open link"),
    ("only points", "Go there"),
    ("a bare number", "4817"),
    ("a bare id", "8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3"),
    ("its own address", "https://example.com/requests/501"),
    ("an address with no scheme", "example.com/requests/501"),
    ("who and no when", "Open Maya Ortiz's request"),
    ("words where the when goes", "Open Maya Ortiz's request for an unreadable window"),
    ("a when in words", "Open Maya Ortiz's request for later today"),
    ("a when and nothing named", "Open 9:00 AM to 5:00 PM ET, Nov 7"),
    ("no verb in front", "open Maya Ortiz's request for Nov 7"),
    ("an arrow after the when", "Open Maya Ortiz's request for Nov 7 " + ARROW),
    ("an id in place of who", "Open request 8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3 for Nov 7"),
    ("a sentence", "Open the page where the request can be approved or declined"),
    ("words after the when", "Open Maya Ortiz's request for Nov 7 and tell her manager"),
    ("a date in digits", "Open Maya Ortiz's request for 2026-11-07"),
    ("a 24 hour clock", "Open Maya Ortiz's request for 16:10"),
    ("a sentence where the name goes", "Open the first of the three late advisor's request for Nov 7"),
)


def closing(label):
    return alert(LEAD, link=f"<https://example.com/requests/501|{label}>")


class PerItemLinks(unittest.TestCase):
    """An alert that links several bookings or requests keeps one link each, labeled with who and
    when (Dan, 18 Nov 2026, #5124). A label that names nothing still fails."""

    def test_a_label_naming_who_and_when_passes(self):
        for label in PER_ITEM_LABELS:
            with self.subTest(label=label):
                self.assertEqual(check_alert.check(closing(label), "alert"), [])

    def test_the_short_label_still_passes(self):
        for label in SHORT_LABELS:
            with self.subTest(label=label):
                self.assertEqual(check_alert.check(closing(label), "alert"), [])

    def test_a_vague_label_fails(self):
        for what, label in VAGUE_LABELS:
            with self.subTest(what=what, label=label):
                self.assertIn("link-label", rules_failed(closing(label), "alert"))

    def test_the_zone_in_a_label_is_judged_by_the_time_rule_and_the_record(self):
        # The label rule reads only that a when is there. Which zones an alert may write stays with
        # time-format and the project's record, so the two never disagree about a zone.
        for zone in check_alert.OWN_ZONES:
            with self.subTest(zone=zone):
                text = closing(f"Open Maya Ortiz's request for 9:00 AM to 5:00 PM {zone}, Nov 7")
                self.assertEqual(rules_failed(text, "alert"), ["time-format"])
                self.assertEqual(judged(text, "time-off-note"), [])
        other = closing("Open Maya Ortiz's request for 9:00 AM to 5:00 PM CET, Nov 7")
        self.assertIn("link-label", judged(other, "time-off-note"))

    def test_the_failure_names_both_forms_a_label_may_take(self):
        said = dict(check_alert.check(closing("Open Maya Ortiz's request"), "alert")).get("link-label", "")
        for words in ('"View run"', "who", "when", "4:05 PM ET, Oct 19"):
            self.assertTrue(words in said, f'the failure does not say {words}: {said}')

    def test_the_failure_on_a_pointing_label_says_it_names_nothing(self):
        said = dict(check_alert.check(closing("Click here"), "alert")).get("link-label", "")
        self.assertTrue('"Click here"' in said and "names nothing" in said, said)
        # A label that fails for its shape is not told it only points.
        shape = dict(check_alert.check(closing("open"), "alert")).get("link-label", "")
        self.assertFalse("names nothing" in shape, shape)

    def test_the_example_the_failure_shows_is_a_label_the_checker_passes(self):
        # A rule is copied through its worked example (L562).
        said = dict(check_alert.check(closing("open"), "alert")).get("link-label", "")
        shown = re.findall(r'such as "([^"]+)"', said)
        self.assertEqual(len(shown), 2, said)
        for label in shown:
            with self.subTest(label=label):
                self.assertEqual(check_alert.check(closing(label), "alert"), [])

    def test_a_label_on_a_list_line_is_still_the_name_of_the_thing(self):
        # A link on a list line is labeled with the thing itself, so the closing rule is not put to it.
        text = GOOD["an alert naming three people each linked to their own page"][2]
        self.assertEqual(check_alert.check(text, "alert"), [])

    def test_the_owners_words_sit_beside_the_rule_in_the_checker(self):
        with open(os.path.join(SKILL_DIR, "check_alert.py"), encoding="utf-8", errors="strict") as handle:
            source = " ".join(line.strip().lstrip("#").strip() for line in handle)
        self.assertTrue(OWNER_ON_PER_ITEM_LINKS in source, "the checker does not quote the owner's words")

    def test_the_checker_says_what_it_cannot_tell_about_a_label(self):
        said = " ".join(check_alert.__doc__.split())
        self.assertIn("who and when", said)
        self.assertIn("whether the first word is a verb", said)


FULLEST = GOOD["an alert with five per booking links and a general one for the rest"][2].split("\n")
GENERAL_LINK = FULLEST[-1]
SIXTH_ITEM_LINK = "<https://example.com/bookings/1055|Open Sam Whitfield's booking at 3:00 PM ET, Oct 22>"


def items_failed(lines):
    return dict(check_alert.check("\n".join(lines), "alert")).get("link-items")


class PerItemLinkBound(unittest.TestCase):
    """Dan, 14 Dec 2026: an alert carries at most five per item links, and one general link closes
    it whenever some listed thing has no link of its own (the list ran past five, or a thing had no
    page). The label tells them apart: a per item link says who and when, a general one is the
    short form."""

    def test_five_per_item_links_and_one_general_link_for_the_rest_pass(self):
        self.assertEqual(check_alert.check("\n".join(FULLEST), "alert"), [])

    def test_a_sixth_per_item_link_fails_and_says_the_count_and_the_limit(self):
        said = items_failed(FULLEST[:-1] + [SIXTH_ITEM_LINK, GENERAL_LINK])
        self.assertIsNotNone(said)
        self.assertTrue("6 per item links" in said and f"at most {check_alert.LIST_LIMIT}" in said, said)

    def test_a_list_past_five_with_no_general_link_fails_and_says_how_many_have_none(self):
        said = items_failed(FULLEST[:-1])
        self.assertIsNotNone(said)
        self.assertTrue("2 listed things" in said, said)

    def test_a_general_link_before_the_per_item_links_does_not_count(self):
        self.assertIsNotNone(items_failed(FULLEST[:7] + [GENERAL_LINK] + FULLEST[7:-1]))

    def test_a_listed_thing_with_no_page_of_its_own_needs_the_general_link(self):
        # Three listed, two linked: the third is covered only by a general link after them.
        some = FULLEST[:4] + FULLEST[7:9]
        self.assertIsNotNone(items_failed(some))
        self.assertIsNone(items_failed(some + [GENERAL_LINK]))

    def test_and_n_more_inside_a_line_counts_as_the_list_running_past(self):
        lines = [
            "*7 upcoming calls had their invites changed in the calendar*",
            "Maya Ortiz, Sam Whitfield and 5 more.",
            FULLEST[7], FULLEST[8],
        ]
        said = items_failed(lines)
        self.assertIsNotNone(said)
        self.assertTrue("5 listed things" in said, said)
        self.assertIsNone(items_failed(lines + [GENERAL_LINK]))

    def test_a_per_item_link_for_every_listed_thing_needs_no_general_link(self):
        text = GOOD["an alert whose closing links each name whose request and its window"][2]
        self.assertEqual(check_alert.check(text, "alert"), [])

    def test_a_list_past_five_with_only_a_general_link_is_not_judged_by_this_rule(self):
        self.assertIsNone(items_failed(FULLEST[:7] + [GENERAL_LINK]))

    def test_the_example_the_failure_shows_is_a_label_the_checker_passes(self):
        # A rule is copied through its worked example (L562).
        for lines in (FULLEST[:-1], FULLEST[:-1] + [SIXTH_ITEM_LINK, GENERAL_LINK]):
            said = items_failed(lines) or ""
            shown = re.findall(r'such as "([^"]+)"', said)
            self.assertEqual(len(shown), 1, said)
            self.assertEqual(check_alert.check(closing(shown[0]), "alert"), [])

    def test_a_when_that_could_not_be_read_still_fails_the_label(self):
        # Dan, 14 Dec 2026: a builder's fallback words say who and not when, so they keep failing.
        for label in (
            "Open Maya Ortiz's request for an unreadable window",
            "Open the request for an unreadable window",
            "Open Maya Ortiz's booking at an unreadable time",
            "Open the booking at an unreadable time",
        ):
            with self.subTest(label=label):
                self.assertIn("link-label", rules_failed(closing(label), "alert"))


def skill_text():
    path = os.path.join(SKILL_DIR, "SKILL.md")
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def skill_examples(skill):
    """(the line that introduces it, the example) for each indented block under Examples."""
    found = []
    section = skill.split("\n## Examples\n")[1].split("\n## ")[0] if "\n## Examples\n" in skill else ""
    heading, block = "", []
    for line in section.split("\n") + ["end:"]:
        if line.startswith("    "):
            block.append(line[4:])
        elif line.strip():
            if block:
                found.append((heading, "\n".join(block)))
            heading, block = line, []
    return found


class TheSkill(unittest.TestCase):
    """The skill is found by the words a session would use, and agrees with the checker it ships."""

    def setUp(self):
        self.skill = skill_text()
        self.front = self.skill.split("---")[1] if self.skill.startswith("---") else ""

    def test_its_name_and_description_are_the_ones_a_session_finds_it_by(self):
        self.assertIn("\nname: slack-alerts\n", self.front)
        self.assertIn("\ndescription: Use when", self.front)
        self.assertTrue(0 < len(self.front) <= 1024, f"{len(self.front)} characters of frontmatter")

    def test_it_tells_the_session_to_run_the_checker(self):
        self.assertIn("check_alert.py", self.skill)

    def test_it_describes_every_kind_the_checker_takes(self):
        self.assertEqual([kind for kind in check_alert.KINDS if f"`{kind}`" not in self.skill], [])

    def test_it_states_the_limits_the_checker_enforces(self):
        self.assertIn(f"{check_alert.WORDING_LIMIT} characters", self.skill)
        self.assertIn(f"{check_alert.ERROR_LIMIT} characters", self.skill)
        self.assertIn(f"{check_alert.LIST_LIMIT} lines", self.skill)

    def test_it_says_which_list_lines_count_toward_the_wording(self):
        flat = " ".join(self.skill.split())
        for words in ("a list line counts with them when it holds a sentence",
                      f"{check_alert.RUN_ON_WORDS} or more words with no comma or colon",
                      "counting only words with a lowercase letter"):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')

    def test_it_holds_no_long_dash(self):
        self.assertNotIn(SHORT_DASH, self.skill)
        self.assertNotIn(LONG_DASH, self.skill)

    def test_it_shows_an_example_of_every_kind(self):
        headings = [heading for heading, _ in skill_examples(self.skill)]
        self.assertEqual([kind for kind in check_alert.KINDS if not any(f"`{kind}`" in h for h in headings)], [])

    def test_its_urgent_examples_open_with_here_and_its_request_with_the_person_asked(self):
        # The examples teach the rule (L562): an urgent alert and its reminder show the default,
        # <!here>, and a request shows a mention of one person.
        examples = skill_examples(self.skill)
        urgent = [text for heading, text in examples if heading.startswith("Urgent") or "`reminder`" in heading]
        requests = [text for heading, text in examples if "`request`" in heading]
        self.assertGreaterEqual(len(urgent), 2)
        self.assertEqual([text.split("\n")[0] for text in urgent if not text.startswith(HERE_MENTION + " ")], [])
        self.assertEqual(len(requests), 1)
        self.assertRegex(requests[0], r"^<@U[A-Z0-9]+> ")

    def test_it_says_an_alert_rewrite_merges_on_its_checks_without_coming_back_to_dan(self):
        # Dan, 2026-11-17: a rewrite of a repo's existing alerts needs no approval from him.
        # Read with its line breaks folded, so rewrapping the paragraph does not fail it, and with
        # assertTrue, not assertIn, so a failure does not print the whole skill (L445).
        flat = " ".join(self.skill.split())
        for words in ("merges when its checks and the lessons review pass", "without me"):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')

    def test_it_quotes_the_owner_on_several_links_and_leaves_the_judgement_to_the_writer(self):
        flat = " ".join(self.skill.split())
        for words in (OWNER_ON_LINKS, "18 Nov 2026", "only that their targets differ"):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')
        self.assertFalse("one link straight to" in flat, "the skill still says one link")

    def test_it_states_the_per_item_label_and_quotes_the_owner_on_it(self):
        flat = " ".join(self.skill.split())
        for words in (OWNER_ON_PER_ITEM_LINKS, "who and when", "names nothing"):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')

    def test_it_shows_an_example_whose_closing_links_each_say_who_and_when(self):
        # The example teaches the label (L562), and the test below runs it through the checker.
        per_item = re.compile(r"^<https://[^|>]+\|[A-Z][a-z]+ [^>]*'s [^>]*\d{1,2}:\d{2} (?:AM|PM) ET[^>]*>$", re.M)
        shown = [heading for heading, text in skill_examples(self.skill) if len(per_item.findall(text)) >= 2]
        self.assertEqual(len(shown), 1, shown)

    def test_it_states_the_bound_on_per_item_links(self):
        flat = " ".join(self.skill.split())
        for words in (f"at most {check_alert.LIST_LIMIT} of these links", "one general link", "14 Dec 2026"):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')

    def test_every_label_it_names_as_vague_fails_the_checker(self):
        flat = " ".join(self.skill.split())
        named = re.search(r"names nothing \(([^)]+)\)", flat)
        self.assertIsNotNone(named, "the skill gives no example of a label that names nothing")
        labels = re.findall(r"`([^`]+)`", named.group(1))
        self.assertGreaterEqual(len(labels), 2)
        for label in labels:
            with self.subTest(label=label):
                self.assertIn("link-label", rules_failed(closing(label), "alert"))

    def test_it_says_how_a_project_records_each_allowance(self):
        # The record is the one place a project names them, so the skill must teach its form.
        flat = " ".join(self.skill.split())
        for words in ("--record", "--alert", "--alert-keys", "own-zone", "labelled-id", "exempt",
                      ", ".join(check_alert.OWN_ZONES)):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')

    def test_every_example_it_shows_passes_the_checker(self):
        examples = skill_examples(self.skill)
        self.assertGreaterEqual(len(examples), len(check_alert.KINDS))
        for heading, text in examples:
            with self.subTest(example=heading):
                kind = next((k for k in check_alert.KINDS if f"`{k}`" in heading), None)
                self.assertIsNotNone(kind, "the line above the example names no kind")
                urgent = heading.startswith("Urgent") or kind == "reminder"
                self.assertEqual(check_alert.check(text, kind, urgent=urgent, apps=("Shop Admin",)), [])


SPACES = (chr(0x00A0), chr(0x2009))
ISOLATE, END_ISOLATE = chr(0x202A), chr(0x202C)
WRITTEN_IN_FULL = (
    PHONE, "+1 212 555 0147", "+1 (212) 555-0147", "+1.212.555.0147", "+1.2125550147", "(212) 555-0147",
    "212-555-0147", "212.555.0147", "212 555 0147", "212/555/0147", "2125550147", "12125550147",
    "1-212-555-0147", f"212{SHORT_DASH}555{SHORT_DASH}0147", f"212{SPACES[0]}555{SPACES[1]}0147",
    f"{ISOLATE}+1 (212) 555-0147{END_ISOLATE}", "212-555-0147x12", "2125550147ext. 12", "*212-555-0147*",
    "_2125550147_", "~212-555-0147~", "tel:2125550147", "to555-555-0147", "5550 1475 5501",
)
WRITTEN_MASKED = (
    "ending 0147", "***-***-0147", "(***) ***-0147", "+1 *** *** 0147", "+1212555****", "xxx-xxx-0147",
    "XXXXXX0147", f"{DOT.strip() * 6}0147", "+1 212 *** 0147", "555-0147",
)
NOT_A_PHONE = {
    "a link": "<https://example.com/orders/2125550147|Open order>",
    "a channel": "<#C0123456789|field-ops>",
    "a bare channel id": "C0123456789",
    "a user": "<@U0123456789>",
    "a user id": "U0123456789",
    "a message id": "p1734567890123456",
    "a message timestamp": "1734567890.123456",
    "a timestamp in seconds": "1734567890",
    "a timestamp in milliseconds": "1734567890123",
    "a Slack date": "<!date^1734567890^{date_short}|Dec 18>",
    "a date": "2026-12-28",
    "a date and time": "2026-12-28T04:48:47.123456Z",
    "a date and time with nine decimals": "2026-12-28 04:48:47.123456789",
    "a date and time with a comma": "2026-12-28 04:48:47,123",
    "a date and time in seconds": "2026-12-28 04:48:47",
    "a date and time with a space": "2026-12-28 04:48",
    "a date and a zone offset": "04:48:47 +0000 2026-12-28",
    "a date with slashes": "12/28/2026 10:12",
    "two dates": "2026-12-21/2026-12-28",
    "a run named by its time": "20261228-044847",
    "a small dollar amount": "$40",
    "a dollar amount with cents": "$40.00",
    "a dollar amount": "$2125550147.00",
    "a dollar amount with commas": "$2,125,550,147.00",
    "a count with commas": "2,125,550,147",
    "an address of a server": "192.168.100.200",
    "an id joined to letters": "evt_2125550147",
    "an id with letters in it": "21255501478ab",
    "an id written as code": "`1234567890123`",
    "an id in groups written as code": "`1234-5678-9012`",
    "a bare id with a long run of digits": "8d41c7e2-5550-4147-8612-212555014721",
    "numbers kept apart by commas": "1038, 1042, 1047",
    "a small sum": "3+4",
    "a sum": "100+200+3000",
    "a sum of four digit counts": "1042+1038+1047",
    "a sum of decimals": "250.300+4500",
    "a sum of three digit counts": "250+300+450+275",
    "counts added since the last run": "+1042+1038+1047",
    "a sum that starts with a plus": "+73669+3+10+44872",
    "a sum with spaces": "250 + 300 + 4500",
}
IN_AN_ANSWER = {
    "a long id": '{"id":1234567890123}',
    "a timestamp in an answer": '{"ts":1734567890}',
    "a date and time in an answer": '{"at":"2026-12-28T04:48:47.123456Z"}',
    "a decimal": '{"ratio":0.2125550147}',
    "an id inside letters": '{"trace":"AbC2125550147xYz"}',
    "an id of eleven digits": '{"cents":21255501470}',
    "a table": "Week  Sent  Read\n2126  5551  0147",
    "an address in the open": "https://example.com/runs/2125550147",
    "an address with a query": "https://example.com:8080/runs?id=2125550147&page=2#top",
}
ALLOWED = {**NOT_A_PHONE, **IN_AN_ANSWER}
SEPARATORS = {
    "a space": " ", "a comma": ",", "a comma and a space": ", ", "a semicolon": ";", "a colon": ":", "a slash": "/",
    "a tab": "\t", "a pipe": "|", "quote comma quote": '","', "a newline": "\n", "an equals sign": "=", "an ampersand": "&",
}
NUMBERS = {"with a plus": "+19175550123", "bare": "9175550123", "dashed": "917-555-0123"}
ESCAPES = {
    "percent": lambda text: "".join(f"%{ord(letter):02X}" for letter in text),
    "percent, twice": lambda text: "".join(f"%25{ord(letter):02X}" for letter in text),
    "backslash": lambda text: json.dumps(text)[1:-1],
    "backslash, twice": lambda text: json.dumps(json.dumps(text)[1:-1])[1:-1],
    "backslash u": lambda text: "".join(f"\\u{ord(letter):04x}" for letter in text),
    "entity": lambda text: "".join(f"&#{ord(letter)};" for letter in text),
}
CANNOT_BE_TOLD_APART = {
    (what, "a slash", "bare", way) for what in ("an address in the open", "an address with a query")
    for way in ("as typed", *ESCAPES)
} | {
    (what, between, "bare", way) for what in ("an address in the open", "an address with a query")
    for between in SEPARATORS for way in ("percent", "percent, twice")
}


def places_shown(row):
    yield alert(LEAD, f"The log holds {row} today.")
    yield alert(LEAD, FENCE + row + FENCE)
    if "\n" not in row:
        yield alert(f"*Texting {row} notice*")


REPEATED = "<https://example.com/c/{}|Open caller>"
QUOTING_A_NUMBER = [
    ("first-line-title", alert("*Texting 212-555-0147*"), ()),
    ("first-line-title", alert(f"*The text to {PHONE} notice*"), ()),
    ("first-line-title", alert(f"*Texting {ISOLATE}+1 (212) 555-0147{END_ISOLATE} notice*"), ()),
    ("app-name", alert("*212-555-0147 Desk could not send a text today*"), ("212-555-0147 Desk",)),
    ("link-label", alert(LEAD, link="<https://example.com/c/1|Call 212-555-0147>"), ()),
    ("link-label", alert(LEAD, link=f"<https://example.com/c/1|{PHONE}>"), ()),
    ("link-label", alert(LEAD, link="<https://example.com/c/1|Call 212%20555%200147>"), ()),
    ("link-repeat", alert(LEAD, REPEATED.format("2125550147"), link=REPEATED.format("2125550147/")), ()),
    ("link-repeat", alert(LEAD, REPEATED.format("%2B12125550147"), link=REPEATED.format("%2B12125550147/")), ()),
    ("issue-ref", alert(LEAD, "It is the same fault as #2125550147."), ()),
]


def phone_failure(text):
    return dict(check_alert.check(text, "alert")).get("phone-number", "")


class PhoneNumbers(unittest.TestCase):
    def test_a_number_in_full_fails_however_it_is_written(self):
        for written in WRITTEN_IN_FULL:
            with self.subTest(written=written):
                self.assertTrue(phone_failure(alert(LEAD, f"The text to {written} was not sent.")))

    def test_a_masked_number_passes(self):
        for written in WRITTEN_MASKED:
            with self.subTest(written=written):
                self.assertEqual(phone_failure(alert(LEAD, f"The text to {written} was not sent.")), "")

    def test_a_full_number_fails_wherever_the_message_shows_it(self):
        places = {
            "the first line": alert(f"*The text to {PHONE} was not sent today*"),
            "a sentence": alert(LEAD, f"The text to {PHONE} was not sent."),
            "a list line": alert(LEAD, f"{DOT}Maya Ortiz, {PHONE}: no reply"),
            "a field": alert(LEAD, f"*Phone:* {PHONE}"),
            "a button that opens a link": alert(LEAD, f"<https://example.com/c/1|Call {PHONE}>"),
            "the closing link": alert(LEAD, link=f"<https://example.com/c/1|Call {PHONE}>"),
            "a link that dials": alert(LEAD, "<tel:2125550147|Call customer>"),
            "code": alert(LEAD, f"The text to `{PHONE}` was not sent."),
            "code with no plus": alert(LEAD, "The text to `2125550147` was not sent."),
            "a number half in code": alert(LEAD, "The text to +1 `212-555-0147` was not sent."),
            "a mention's fallback": alert(LEAD, f"<!date^1734567890^{{date}}|{PHONE}>"),
            "an address the reader sees": alert(LEAD, f"https://example.com/send?to={PHONE}"),
            "after a date": alert(LEAD, "It failed on 2026-12-28 2125550147 was the number."),
            "an unclosed code block": alert(LEAD, FENCE + PHONE),
        }
        for place, text in places.items():
            with self.subTest(place=place):
                self.assertTrue(phone_failure(text))

    def test_a_full_number_in_the_other_systems_answer_fails(self):
        for answer in (f"The To number {PHONE} is not valid", '{"to":"2125550147"}', '{"to":"1 (212) 555-0147"}',
                       r'{"error":"no route to\n2125550147"}', r'{"to":"\u002b12125550147"}', "To=%2B12125550147&From=1"):
            with self.subTest(answer=answer):
                self.assertTrue(phone_failure(alert(LEAD, FENCE + answer + FENCE)))

    def test_long_numbers_in_the_other_systems_answer_that_are_no_phone_number_pass(self):
        for what, answer in ALLOWED.items():
            with self.subTest(what=what):
                self.assertEqual(phone_failure(alert(LEAD, FENCE + answer + FENCE)), "")

    def test_what_alerts_print_that_is_no_phone_number_passes(self):
        for what, thing in NOT_A_PHONE.items():
            with self.subTest(what=what):
                self.assertEqual(phone_failure(alert(LEAD, f"The log holds {thing} today.")), "")
                self.assertEqual(phone_failure(alert(LEAD, f"The log holds {thing}.")), "")

    def pairings(self, way, escaped, places):
        passed, printed = set(), []
        for what, thing in ALLOWED.items():
            for between, separator in SEPARATORS.items():
                for form, number in NUMBERS.items():
                    number = number.replace("+", escaped("+"))
                    for row in (thing + escaped(separator) + number, number + escaped(separator) + thing):
                        for text in list(places_shown(row))[:places]:
                            said = dict(check_alert.check(text, "alert"))
                            if "phone-number" not in said:
                                passed.add((what, between, form, way))
                            if any("9175550123" in re.sub(r"\D", "", words) for words in said.values()):
                                printed.append(row)
        self.assertEqual(sorted(passed ^ {row for row in CANNOT_BE_TOLD_APART if row[3] == way}), [])
        self.assertEqual(printed, [])

    def test_nothing_allowed_takes_the_number_beside_it_along(self):
        self.pairings("as typed", lambda text: text, 3)

    def test_no_escape_beside_a_number_hides_it(self):
        for way, escaped in ESCAPES.items():
            with self.subTest(way=way):
                self.pairings(way, escaped, 2)

    def test_a_long_message_of_any_allowed_thing_is_read_in_under_a_second(self):
        for what, thing in ALLOWED.items():
            text = ((thing + " ") * (40000 // len(thing) + 1))[:40000]
            for message in (alert(LEAD, text), alert(LEAD, FENCE + text + FENCE)):
                with self.subTest(what=what, in_code=FENCE in message):
                    started = time.process_time()
                    check_alert.check(message, "alert")
                    self.assertLess(time.process_time() - started, 1)

    def test_an_amount_or_a_time_stops_where_a_number_begins(self):
        for row in ("$40,917-555-0123", "$917-555-0123", "2026-12-28 04:48:47,917-555-0123", "2026-12-28 04:48:47.9175550123",
                    "(https://example.com/x)(917) 555-0123", "917-555-0123x12 40", "2026-12-28 9175550123",
                    "https://example.com/x:917 555 0123", "https://example.com/x/917 555 0123", "C0123456789_917-555-0123",
                    "C0123456789*9175550123", "2026-12-28 04:48:47,123*917 555 0123", "19175550123*04:48:47 +0000"):
            for text in places_shown(row):
                with self.subTest(text=text):
                    self.assertTrue(phone_failure(text))
                    said = " ".join(words for _, words in check_alert.check(text, "alert"))
                    self.assertNotIn("9175550123", re.sub(r"\D", "", said))

    def test_a_links_address_passes(self):
        for address in ("https://example.com/orders/2125550147", "https://example.com/c?q=1212-555-0147",
                        "https://example.com/reports/Q4%20calls/2125550147", "https://example.com/c?to=%2B12125550147",
                        "https://example.com/c?to=+12125550147", "https://example.com/a\\n2125550147",
                        "https://example.com/a\\t2125550147", "https://example.com/c?a=1&amp;to=2125550147",
                        "https://example.com/c?next=https%3A%2F%2Fexample.com%2F2125550147"):
            with self.subTest(address=address):
                self.assertEqual(check_alert.check(alert(LEAD, link=f"<{address}|Open order>"), "alert"), [])
                for shown in ("2125550147", "212%20555%200147", "%2B12125550147", "+1 212 555 0147"):
                    self.assertTrue(phone_failure(alert(LEAD, link=f"<{address}|Call {shown}>")), shown)

    def test_an_address_in_the_open_is_read_whole_with_its_escapes(self):
        for address in ("https://example.com/reports/Q4%20calls/2125550147", "https://example.com/a%20b?id=2125550147&amp;page=2",
                        "https:\\/\\/example.com\\/runs\\/2125550147", "next=https%3A%2F%2Fexample.com%2Fruns%2F2125550147"):
            for text in places_shown(address):
                with self.subTest(text=text):
                    self.assertEqual(phone_failure(text), "")

    def test_a_whole_number_in_an_address_in_the_open_fails_with_its_escapes(self):
        for address in ("https://example.com/Q4%20calls?to=%2B12125550147", "https://example.com/c/212%20555%200147",
                        "https://example.com/c/212%2D555%2D0147", "https://example.com/c?to=(212)%20555-0147"):
            for text in places_shown(address):
                with self.subTest(text=text):
                    self.assertTrue(phone_failure(text))

    def test_a_percent_sign_or_an_ampersand_never_takes_a_numbers_digits(self):
        for row in ("100%9175550123", "100%917-555-0123", "%202-555-0147", "%2125550147", "&#9175550123;", "&#917-555-0123;"):
            for text in places_shown(row):
                with self.subTest(text=text):
                    self.assertTrue(phone_failure(text))

    def test_a_number_whose_spaces_are_written_as_pluses_fails(self):
        for row in ("To=%28212%29+555-0147", "phone=212+555+0147", "To=%28212%29+555+0147", "To=%2B1+212+555+0147",
                    "To=%2B1+%28212%29+555-0147", "to=1+212+555+0147", "to=212+5550147", "to=212-555+0147", "to=%2B12+5550+1475+01", "to=%2B12+%285550%29+1475+01",
                    "to=%2B12+5550\u200b+1475+01",
                    "https://example.com/c?to=212+555+0147"):
            for text in places_shown(row):
                with self.subTest(text=text):
                    self.assertTrue(phone_failure(text))
                    said = " ".join(words for _, words in check_alert.check(text, "alert"))
                    self.assertNotRegex(re.sub(r"\D", "", said), "2125550147|1255501475")

    def test_a_sum_in_the_shape_of_a_us_number_falls_to_refused(self):
        self.assertTrue(phone_failure(alert(LEAD, "The log holds 250+300+4500 today.")))

    def test_the_skill_names_every_rule_no_record_can_exempt(self):
        named = "any rule but " + " and ".join(f"`{rule}`" for rule in check_alert.NEVER_EXEMPT)
        self.assertTrue(named in " ".join(skill_text().split()), f'the skill does not say "{named}"')
        for rule in check_alert.NEVER_EXEMPT:
            with self.subTest(rule=rule), self.assertRaises(check_alert.RecordError):
                recorded(f"2026-11-18 page-watch exempt {rule}")

    def test_an_escaped_mark_never_makes_a_link_a_reference_or_code(self):
        for row in ("&lt;https://example.com/a|+12125550147&gt;", "&lt;@U0123456789|2125550147&gt;", "%60 5550 1475 5501 %60",
                    "&lt;!date^1734567890^x|2125550147&gt;"):
            with self.subTest(row=row):
                self.assertTrue(phone_failure(alert(LEAD, f"The log holds {row} today.")))

    def test_numbers_on_lines_of_their_own_are_not_read_as_one(self):
        self.assertEqual(phone_failure(alert(LEAD, "2125", "5501", "4747")), "")

    def test_the_failure_shows_only_the_last_4_digits(self):
        said = phone_failure(alert(LEAD, f"The text to {PHONE} was not sent."))
        self.assertIn("0147", said)
        self.assertNotRegex(said, r"555|\d{5}")

    def test_the_command_line_fails_a_full_number_and_never_prints_it(self):
        result = run(["--kind", "alert"], alert(LEAD, f"The text to {PHONE} was not sent."))
        self.assertEqual(result.returncode, 1)
        self.assertIn("FAIL phone-number", result.stdout)
        self.assertNotIn("2125550147", result.stdout + result.stderr)

    def test_no_rule_that_quotes_the_message_repeats_a_full_number(self):
        for rule, text, apps in QUOTING_A_NUMBER:
            with self.subTest(rule=rule, text=text):
                said = dict(check_alert.check(text, "alert", apps=apps))
                self.assertIn(rule, said)
                self.assertNotIn("2125550147", re.sub(r"\D", "", " ".join(said.values())))
                self.assertIn("ending 0147", said[rule])

    def test_the_command_line_never_prints_a_number_another_rule_quotes(self):
        for rule, text, apps in QUOTING_A_NUMBER:
            with self.subTest(rule=rule, text=text):
                result = run(["--kind", "alert"] + [word for app in apps for word in ("--app", app)], text)
                self.assertIn(f"FAIL {rule}", result.stdout)
                self.assertNotIn("2125550147", re.sub(r"\D", "", result.stdout + result.stderr))

    def test_a_masked_failure_still_says_which_text_it_means(self):
        said = dict(check_alert.check(alert(LEAD, link="<https://example.com/c/1|Call 212-555-0147>"), "alert"))
        self.assertIn('"Call (number ending 0147)" is neither', said["link-label"])

    def test_nothing_the_rule_would_refuse_is_left_in_a_failure(self):
        text = alert("*Texting 21255501x12 47 notice*")
        said = dict(check_alert.check(text, "alert"))
        self.assertEqual(check_alert.full_number(said["first-line-title"]), "")
        self.assertIn('"Texting ', said["first-line-title"])

    def test_a_date_a_failure_quotes_is_left_as_written(self):
        said = dict(check_alert.check(alert("*Report 2026-12-28 04:48:47*"), "alert"))
        self.assertIn('"Report 2026-12-28 04:48:47" is a title', said["first-line-title"])

    def test_a_number_beside_other_values_in_code_fails(self):
        for answer in ("1042,2125550147,failed", "[1,2125550147]", "1042-2125550147", "2125550147-1042",
                       "2125550147,1042", "row 7, 212-555-0147, failed", '{"to":2125550147.0}'):
            for text in (alert(LEAD, FENCE + answer + FENCE), alert(LEAD, f"The answer was `{answer}` today.")):
                with self.subTest(text=text):
                    self.assertTrue(phone_failure(text))

    def test_a_decimal_in_code_passes(self):
        for answer in ("0.2125550147", "3.2125550147", "2125550147.25"):
            with self.subTest(answer=answer):
                self.assertEqual(phone_failure(alert(LEAD, FENCE + answer + FENCE)), "")

    def test_only_a_real_slack_reference_is_left_out(self):
        for text in (
            alert(LEAD, FENCE + f"<!-- caller {PHONE} -->" + FENCE),
            alert(LEAD, FENCE + f"<!doctype\ncaller {PHONE}\n>" + FENCE),
            alert(LEAD, f"<#caller {PHONE}>"),
            alert(LEAD, "<@2125550147>"),
            alert(LEAD, link="<https://example.com/c/1|@2125550147>"),
            alert(LEAD, link="<https://example.com/c/1|#2125550147>"),
            alert(LEAD, "<!date^1734567890^Call 212-555-0147 {date}|Dec 18>"),
        ):
            with self.subTest(text=text):
                self.assertTrue(phone_failure(text))

    def test_every_real_slack_reference_passes(self):
        for reference in ("<@U2125550147>", "<@W2125550147|maya>", "<#C2125550147>", "<#C2125550147|field-ops>",
                          "<!here>", "<!channel>", "<!everyone>", "<!here|here>", "<!subteam^S2125550147|@ops>",
                          "<!date^2125550147^{date} at {time}^https://example.com/2125550147|Dec 18>"):
            with self.subTest(reference=reference):
                self.assertEqual(phone_failure(alert(LEAD, f"It went to {reference} today.")), "")

    def test_no_record_can_exempt_an_alert_from_the_rule(self):
        with self.assertRaises(check_alert.RecordError) as raised:
            recorded("2026-11-18 page-watch exempt phone-number")
        self.assertIn('"phone-number" is not a rule', str(raised.exception))
        with self.assertRaises(check_alert.RecordError) as listing:
            recorded("2026-11-18 page-watch exempt bare-urls")
        self.assertNotIn("phone-number", str(listing.exception))
        self.assertIn("raw-id", str(listing.exception))

    def test_the_skill_states_the_line(self):
        flat = " ".join(skill_text().split())
        for words in ("10 or more digits", "last 4 digits", "the hidden address of an http or https link",
                      "a number in a `tel:` link is refused"):
            self.assertTrue(words in flat, f'the skill does not say "{words}"')


def repeated_lines(source):
    """(the line, where it first appears, where it appears again) for each line of the source that
    appears more than once word for word, leading and trailing space ignored. A line holding no name
    but Python's own keywords (blank, a bracket, "else:", "try:", "break", "return 2") is left out,
    since nothing can be written once there."""
    first, found = {}, []
    for number, raw in enumerate(source.split("\n"), 1):
        line = raw.strip()
        if all(name in keyword.kwlist for name in re.findall(r"[A-Za-z_]\w*", line)):
            continue
        if line in first:
            found.append((line, first[line], number))
        else:
            first[line] = number
    return found


class WrittenOnce(unittest.TestCase):
    """A project keeps a byte for byte copy of check_alert.py, and one project's duplication check
    refuses a line repeated word for word, so a repeat here is a file that project cannot take
    (claude-config#3222). Caught here, before another repository's check finds it."""

    def test_the_scan_finds_a_repeat_and_skips_keyword_lines(self):
        sample = "if x:\n    say(x)\nelse:\n    return 2\n)\nif y:\n    say(x)\nelse:\n    return 2\n)\n"
        self.assertEqual(repeated_lines(sample), [("say(x)", 2, 7)])

    def test_no_line_of_the_checker_is_repeated(self):
        with open(os.path.join(SKILL_DIR, "check_alert.py"), encoding="utf-8", errors="strict") as handle:
            source = handle.read()
        said = [f"line {again} repeats line {at} word for word: {line}" for line, at, again in repeated_lines(source)]
        if said:
            self.fail("\n".join(said))


if __name__ == "__main__":
    unittest.main()
