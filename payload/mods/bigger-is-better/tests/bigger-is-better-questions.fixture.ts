export default {
  "about": "The seven invented sample questions the settled design of claude-config#4402 and #4403 is drawn from. The builder holds the same values as text; the build's preview renders each question from these fields. In \"facts\" each fact is a list of its lines as drawn, and a blank line stands between facts, except in a question marked \"closed\", which is drawn with no blank line anywhere (the nothing built question, claude-config#4403); \"question\" is the whole text handed to the dialog, laid out by mod-kit's hooks/questionlayout.ts with no column and no rule (claude-config#4501). Every question is worded as the guard draws it: what the question is about, a colon, then the question (claude-config#4402 for the deleted file question and the two pairing questions, claude-config#4403 for the deeper fix question and the three on return questions).",
  "questions": {
    "removal": {
      "name": "deleted file",
      "header": "Removal",
      "sentence": "The bigger version of making the report page faster: let it delete 2 files it never said it would remove?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-02."
        ],
        [
          "src/report/query-loader.ts",
          "src/report/query-loader.test.ts"
        ]
      ],
      "recommended": "Delete them",
      "reason": "Nothing uses either file after this change.",
      "answers": [
        "Delete them",
        "Put them back"
      ],
      "question": "The bigger version of making the report page faster: let it delete 2 files it never said it would remove?\n\nYou picked its bigger version on 2026-12-02.\n\nsrc/report/query-loader.ts\nsrc/report/query-loader.test.ts\n\nRecommended: Delete them. Nothing uses either file after this change."
    },
    "exempt": {
      "name": "pairing, stop asking",
      "header": "Pairing",
      "sentence": "Upkeep jobs on config and tooling: stop asking you to pick a version for them?",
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
      "question": "Upkeep jobs on config and tooling: stop asking you to pick a version for them?\n\nYour picks for these jobs up to 2026-12-04: as asked 8 times, bigger once.\n\nRecommended: Stop asking, build as asked. You rarely pick bigger for these."
    },
    "switchBack": {
      "name": "pairing, ask again",
      "header": "Pairing",
      "sentence": "Upkeep jobs on config and tooling: ask you to pick a version for them again?",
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
      "question": "Upkeep jobs on config and tooling: ask you to pick a version for them again?\n\nSince you stopped it on 2026-11-20, 14 of these jobs were built as asked.\n\nRecommended: Keep building as asked. None of the 14 needed redoing."
    },
    "deeper": {
      "name": "deeper fix",
      "header": "Deeper fix",
      "sentence": "The urgent patch for fix-export in app: build the deeper fix, now that it is merged?",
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
        "Keep the patch"
      ],
      "question": "The urgent patch for fix-export in app: build the deeper fix, now that it is merged?\n\nThe patch merged on 2026-12-04.\n\nWhat broke: the export dropped every row past 1,000.\n\nRecommended: Start the deeper fix. The patch only moved the limit to 5,000."
    },
    "returnBigger": {
      "name": "on return, bigger kept",
      "header": "On return",
      "sentence": "The bigger version of the faster report page: build it as well?",
      "facts": [
        [
          "What you asked for is merged. It went ahead on 2026-12-03, while you slept."
        ],
        [
          "Risk: the new query may get a figure wrong (checked against the old page)"
        ],
        [
          "Recurring cost: none"
        ],
        [
          "You get: Loads in 0.6 s, down from 3.7 s now"
        ]
      ],
      "recommended": "Build the bigger version too",
      "reason": "Far faster, at no new cost.",
      "answers": [
        "Build the bigger version too",
        "Stop at what was built"
      ],
      "question": "The bigger version of the faster report page: build it as well?\n\nWhat you asked for is merged. It went ahead on 2026-12-03, while you slept.\n\nRisk: the new query may get a figure wrong (checked against the old page)\n\nRecurring cost: none\n\nYou get: Loads in 0.6 s, down from 3.7 s now\n\nRecommended: Build the bigger version too. Far faster, at no new cost."
    },
    "returnNone": {
      "name": "on return, none offered",
      "header": "On return",
      "sentence": "The job on rename-export in app: look for a bigger version of it?",
      "facts": [
        [
          "What you asked for is merged. It went ahead on 2026-12-03, while you were away: Rename the export button to Download."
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
      "question": "The job on rename-export in app: look for a bigger version of it?\n\nWhat you asked for is merged. It went ahead on 2026-12-03, while you were away: Rename the export button to Download.\n\nNo bigger version was offered then: the label is set in one place.\n\nRecommended: Look for a bigger version. It would check the 3 other buttons."
    },
    "returnNothing": {
      "name": "on return, nothing built",
      "header": "On return",
      "sentence": "No version of the faster report page was built: build which?",
      "facts": [
        [
          "It was offered on 2026-12-03, while you slept."
        ],
        [
          "Risk",
          "As asked: a stale figure for up to a minute",
          "Bigger: the new query may get a figure wrong (checked against the old page)"
        ],
        [
          "Recurring cost",
          "Both: none"
        ],
        [
          "You get (now 4.1 s)",
          "As asked: Loads in 3.7 s (10% faster)",
          "Bigger: Loads in 0.6 s (85% faster)"
        ]
      ],
      "recommended": "Build the bigger version",
      "reason": "As fast as it can go, at no new cost.",
      "answers": [
        "Build the bigger version",
        "Build it as asked"
      ],
      "question": "No version of the faster report page was built: build which?\nIt was offered on 2026-12-03, while you slept.\nRisk\nAs asked: a stale figure for up to a minute\nBigger: the new query may get a figure wrong (checked against the old page)\nRecurring cost\nBoth: none\nYou get (now 4.1 s)\nAs asked: Loads in 3.7 s (10% faster)\nBigger: Loads in 0.6 s (85% faster)\nRecommended: Build the bigger version. As fast as it can go, at no new cost.",
      "closed": true
    }
  }
}
