export default {
  "about": "The seven invented sample questions the settled design of claude-config#4375 part 2 is drawn from. The builder holds the same values as text; the build's preview renders each question from these fields. In \"facts\" each fact is a list of its rows as drawn, and a rule stands between facts; \"typed\" is what Dan typed in place of picking, its day and the reply, or null; \"question\" is the whole text handed to the dialog, a rule being 76 box drawing characters.",
  "questions": {
    "shippedShort": {
      "name": "live, short by number",
      "header": "Result",
      "typed": null,
      "sentence": "The faster report page is live and short of its promise: what now?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-03."
        ],
        [
          "Promised        Loads in 0.6 s"
        ],
        [
          "Measured        Loads in 1.4 s, over 20 loads of the live page"
        ]
      ],
      "recommended": "Close the gap, two versions first",
      "reason": "Over double the promise.",
      "answers": [
        "Close the gap, two versions first",
        "Keep it as shipped",
        "Roll it back, two versions first"
      ],
      "question": "The faster report page is live and short of its promise: what now?\n────────────────────────────────────────────────────────────────────────────\nYou picked its bigger version on 2026-12-03.\n────────────────────────────────────────────────────────────────────────────\nPromised        Loads in 0.6 s\n────────────────────────────────────────────────────────────────────────────\nMeasured        Loads in 1.4 s, over 20 loads of the live page\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Close the gap, two versions first. Over double the promise."
    },
    "shippedJudge": {
      "name": "live, step 1: judge",
      "header": "Result",
      "typed": null,
      "sentence": "The faster report page is live: did it meet what it promised?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-03."
        ],
        [
          "Promised        Under 1 s to load, and every figure matches the old page"
        ],
        [
          "Measured        Loads in 0.6 s; 2 of 40 figures differ from the old page"
        ]
      ],
      "recommended": "Partly or no, ask me what next",
      "reason": "Speed met, figures not.",
      "answers": [
        "Partly or no, ask me what next",
        "Yes, it met it"
      ],
      "question": "The faster report page is live: did it meet what it promised?\n────────────────────────────────────────────────────────────────────────────\nYou picked its bigger version on 2026-12-03.\n────────────────────────────────────────────────────────────────────────────\nPromised        Under 1 s to load, and every figure matches the old page\n────────────────────────────────────────────────────────────────────────────\nMeasured        Loads in 0.6 s; 2 of 40 figures differ from the old page\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Partly or no, ask me what next. Speed met, figures not."
    },
    "shippedDecide": {
      "name": "live, step 2: decide",
      "header": "Result",
      "typed": null,
      "sentence": "The faster report page is live and short of its promise: what now?",
      "facts": [
        [
          "You judged it partly or not met on 2026-12-04."
        ]
      ],
      "recommended": "Close the gap, two versions first",
      "reason": "2 figures are still wrong.",
      "answers": [
        "Close the gap, two versions first",
        "Keep it as shipped",
        "Roll it back, two versions first"
      ],
      "question": "The faster report page is live and short of its promise: what now?\n────────────────────────────────────────────────────────────────────────────\nYou judged it partly or not met on 2026-12-04.\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Close the gap, two versions first. 2 figures are still wrong."
    },
    "heldShort": {
      "name": "not live, short by number",
      "header": "Result",
      "typed": null,
      "sentence": "The faster report page is not live yet and short of its promise: what now?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-03."
        ],
        [
          "Promised        Loads in 0.6 s"
        ],
        [
          "Measured        Loads in 1.4 s, over 20 loads of the preview"
        ]
      ],
      "recommended": "Keep building until it meets it",
      "reason": "Two slow steps are left.",
      "answers": [
        "Keep building until it meets it",
        "Ship it as it is",
        "Ship what I asked for instead"
      ],
      "question": "The faster report page is not live yet and short of its promise: what now?\n────────────────────────────────────────────────────────────────────────────\nYou picked its bigger version on 2026-12-03.\n────────────────────────────────────────────────────────────────────────────\nPromised        Loads in 0.6 s\n────────────────────────────────────────────────────────────────────────────\nMeasured        Loads in 1.4 s, over 20 loads of the preview\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Keep building until it meets it. Two slow steps are left."
    },
    "heldJudge": {
      "name": "not live, step 1: judge",
      "header": "Result",
      "typed": null,
      "sentence": "The faster report page is not live yet: did it meet what it promised?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-03."
        ],
        [
          "Promised        Under 1 s to load, and every figure matches the old page"
        ],
        [
          "Measured        Loads in 0.6 s; 2 of 40 figures differ from the old page"
        ]
      ],
      "recommended": "Partly or no, ask me what next",
      "reason": "Speed met, figures not.",
      "answers": [
        "Partly or no, ask me what next",
        "Yes, it met it, let it ship"
      ],
      "question": "The faster report page is not live yet: did it meet what it promised?\n────────────────────────────────────────────────────────────────────────────\nYou picked its bigger version on 2026-12-03.\n────────────────────────────────────────────────────────────────────────────\nPromised        Under 1 s to load, and every figure matches the old page\n────────────────────────────────────────────────────────────────────────────\nMeasured        Loads in 0.6 s; 2 of 40 figures differ from the old page\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Partly or no, ask me what next. Speed met, figures not."
    },
    "heldDecide": {
      "name": "not live, step 2: decide",
      "header": "Result",
      "typed": null,
      "sentence": "The faster report page is not live yet and short of its promise: what now?",
      "facts": [
        [
          "You judged it partly or not met on 2026-12-04."
        ]
      ],
      "recommended": "Keep building until it meets it",
      "reason": "2 figures are still wrong.",
      "answers": [
        "Keep building until it meets it",
        "Ship it as it is",
        "Ship what I asked for instead"
      ],
      "question": "The faster report page is not live yet and short of its promise: what now?\n────────────────────────────────────────────────────────────────────────────\nYou judged it partly or not met on 2026-12-04.\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Keep building until it meets it. 2 figures are still wrong."
    },
    "typedAgain": {
      "name": "asked again after he typed",
      "header": "Result",
      "typed": {
        "day": "2026-12-04",
        "words": "what does partly mean here?",
        "reply": "Partly means it met one of the two things it promised, not both."
      },
      "sentence": "The faster report page is live: did it meet what it promised?",
      "facts": [
        [
          "You picked its bigger version on 2026-12-03."
        ],
        [
          "Promised        Under 1 s to load, and every figure matches the old page"
        ],
        [
          "Measured        Loads in 0.6 s; 2 of 40 figures differ from the old page"
        ]
      ],
      "recommended": "Partly or no, ask me what next",
      "reason": "Speed met, figures not.",
      "answers": [
        "Partly or no, ask me what next",
        "Yes, it met it"
      ],
      "question": "You typed on 2026-12-04: \"what does partly mean here?\"\nReply: Partly means it met one of the two things it promised, not both.\n────────────────────────────────────────────────────────────────────────────\nThe faster report page is live: did it meet what it promised?\n────────────────────────────────────────────────────────────────────────────\nYou picked its bigger version on 2026-12-03.\n────────────────────────────────────────────────────────────────────────────\nPromised        Under 1 s to load, and every figure matches the old page\n────────────────────────────────────────────────────────────────────────────\nMeasured        Loads in 0.6 s; 2 of 40 figures differ from the old page\n────────────────────────────────────────────────────────────────────────────\n\nRecommended: Partly or no, ask me what next. Speed met, figures not."
    }
  }
}
