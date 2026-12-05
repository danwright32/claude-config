export default {
  "about": "The seven invented sample questions the settled design of claude-config#4402 and #4403 is drawn from. The builder holds the same values as text; the build's preview renders each question from these fields. In \"facts\" each fact is a list of its rows as drawn, and a rule stands between facts; \"question\" is the whole text handed to the dialog, a rule being 76 box drawing characters.",
  "questions": {
    "removal": {
      "name": "deleted file",
      "header": "Removal",
      "sentence": "Let the faster report page delete 2 files it never said it would remove?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-04."
        ],
        [
          "  src/report/query-loader.ts",
          "  src/report/query-loader.test.ts"
        ]
      ],
      "recommended": "Delete them",
      "reason": "Nothing uses either file after this change.",
      "answers": [
        "Delete them",
        "Put them back"
      ],
      "question": "Let the faster report page delete 2 files it never said it would remove?\n────────────────────────────────────────────────────────────────────────────\nYou picked its bigger version on 2026-12-04.\n────────────────────────────────────────────────────────────────────────────\n  src/report/query-loader.ts\n  src/report/query-loader.test.ts\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Delete them. Nothing uses either file after this change."
    },
    "exempt": {
      "name": "pairing, stop asking",
      "header": "Pairing",
      "sentence": "Stop asking you to pick a version for upkeep jobs on config and tooling?",
      "facts": [
        [
          "Your picks for these jobs up to 2026-12-04: as asked 8 times, bigger once."
        ]
      ],
      "recommended": "Stop asking, build as asked",
      "reason": "You rarely pick bigger for these.",
      "answers": [
        "Stop asking, build as asked",
        "Keep asking each time"
      ],
      "question": "Stop asking you to pick a version for upkeep jobs on config and tooling?\n────────────────────────────────────────────────────────────────────────────\nYour picks for these jobs up to 2026-12-04: as asked 8 times, bigger once.\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Stop asking, build as asked. You rarely pick bigger for these."
    },
    "switchBack": {
      "name": "pairing, ask again",
      "header": "Pairing",
      "sentence": "Ask you to pick a version again for upkeep jobs on config and tooling?",
      "facts": [
        [
          "Since you stopped it on 2026-11-20, 14 of these jobs were built as asked."
        ]
      ],
      "recommended": "Keep building as asked",
      "reason": "None of the 14 needed redoing.",
      "answers": [
        "Keep building as asked",
        "Ask again each time"
      ],
      "question": "Ask you to pick a version again for upkeep jobs on config and tooling?\n────────────────────────────────────────────────────────────────────────────\nSince you stopped it on 2026-11-20, 14 of these jobs were built as asked.\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Keep building as asked. None of the 14 needed redoing."
    },
    "deeper": {
      "name": "deeper fix",
      "header": "Deeper fix",
      "sentence": "Build the deeper fix for the export, now that its urgent patch is merged?",
      "facts": [
        [
          "The patch merged on 2026-12-04."
        ],
        [
          "What broke: the export dropped every row past 1,000."
        ]
      ],
      "recommended": "Start the deeper fix",
      "reason": "The patch only moved the limit to 5,000.",
      "answers": [
        "Start the deeper fix",
        "Keep the patch, skip the deeper fix"
      ],
      "question": "Build the deeper fix for the export, now that its urgent patch is merged?\n────────────────────────────────────────────────────────────────────────────\nThe patch merged on 2026-12-04.\n────────────────────────────────────────────────────────────────────────────\nWhat broke: the export dropped every row past 1,000.\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Start the deeper fix. The patch only moved the limit to 5,000."
    },
    "returnBigger": {
      "name": "on return, bigger kept",
      "header": "On return",
      "sentence": "Build the bigger version of the faster report page as well?",
      "facts": [
        [
          "What you asked for was built on 2026-12-03, while you slept."
        ],
        [
          "Risk            the new query may get a figure wrong (checked against the",
          "                old page)"
        ],
        [
          "Recurring cost  none"
        ],
        [
          "You get         Loads in 0.6 s, down from 3.7 s now"
        ]
      ],
      "recommended": "Build the bigger version too",
      "reason": "Far faster, at no new cost.",
      "answers": [
        "Build the bigger version too",
        "Stop at what was built"
      ],
      "question": "Build the bigger version of the faster report page as well?\n────────────────────────────────────────────────────────────────────────────\nWhat you asked for was built on 2026-12-03, while you slept.\n────────────────────────────────────────────────────────────────────────────\nRisk            the new query may get a figure wrong (checked against the\n                old page)\n────────────────────────────────────────────────────────────────────────────\nRecurring cost  none\n────────────────────────────────────────────────────────────────────────────\nYou get         Loads in 0.6 s, down from 3.7 s now\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Build the bigger version too. Far faster, at no new cost."
    },
    "returnNone": {
      "name": "on return, none offered",
      "header": "On return",
      "sentence": "Look for a bigger version of the export button rename?",
      "facts": [
        [
          "The rename was built as you asked on 2026-12-03, while you were away."
        ],
        [
          "No bigger version was offered then: the label is set in one place."
        ]
      ],
      "recommended": "Look for a bigger version",
      "reason": "It would check the 3 other buttons.",
      "answers": [
        "Look for a bigger version",
        "Leave it as built"
      ],
      "question": "Look for a bigger version of the export button rename?\n────────────────────────────────────────────────────────────────────────────\nThe rename was built as you asked on 2026-12-03, while you were away.\n────────────────────────────────────────────────────────────────────────────\nNo bigger version was offered then: the label is set in one place.\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Look for a bigger version. It would check the 3 other buttons."
    },
    "returnNothing": {
      "name": "on return, nothing built",
      "header": "On return",
      "sentence": "No version of the faster report page was built on 2026-12-03: build which?",
      "facts": [
        [
          "                As asked                    Bigger",
          "Risk            a stale figure for up to a  the new query may get a figure",
          "                minute                      wrong (checked against the old",
          "                                            page)",
          "────────────────────────────────────────────────────────────────────────────",
          "Recurring cost  none for both",
          "────────────────────────────────────────────────────────────────────────────",
          "You get         Loads in 3.7 s              Loads in 0.6 s",
          "(now 4.1 s)     10% faster                  85% faster"
        ]
      ],
      "recommended": "Build the bigger version",
      "reason": "As fast as it can go, at no new cost.",
      "answers": [
        "Build the bigger version",
        "Build it as asked"
      ],
      "question": "No version of the faster report page was built on 2026-12-03: build which?\n────────────────────────────────────────────────────────────────────────────\n                As asked                    Bigger\nRisk            a stale figure for up to a  the new query may get a figure\n                minute                      wrong (checked against the old\n                                            page)\n────────────────────────────────────────────────────────────────────────────\nRecurring cost  none for both\n────────────────────────────────────────────────────────────────────────────\nYou get         Loads in 3.7 s              Loads in 0.6 s\n(now 4.1 s)     10% faster                  85% faster\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Build the bigger version. As fast as it can go, at no new cost."
    }
  }
}
