// The one committed set of cases both readers of an Open questions section's items are held to
// (#4757, L26): mod-kit's openQuestionsIn and itemChoices (hooks/openquestions.ts, tests/
// openquestions.test.ts), which /sleep asks each open item through, and the filing gate's open_items
// (payload/hooks/issue_field_gate.py, payload/hooks/test-require-issue-fields.sh), which refuses a
// new issue whose question /sleep could not ask with answers to pick. One is TypeScript and the
// other Python, so the rule cannot be one function: it is these cases, and a change to either
// reader that the other does not make fails a suite.
//
// Each case is a body exactly as GitHub holds it and the open items read from its section, in
// order: an item's words (the question alone), the choices it names, and, where it names one, the
// answer it recommends with its reason ("" when it gives none).
//
// The rule both follow. An item is a line of the section opening with a bullet (- or *) or a number
// (1. or 1), up to three digits), then an optional box; a checked box is answered and is no open
// item. An item may end "(choices: A / B)", and after that "Recommended: A, since <why>". The
// recommended answer is the choice those words open with, else the words before ", since"; without
// ", since" it is all of them, less a closing period. "Recommended:" is read only after the choices
// or a sentence's end, and never when the item ends with its choices. An item ending in a closing
// parenthesis ends with its choices unless a whole choices list, its parentheses paired, stands
// before a "Recommended:": then the parenthesis is the reason's or the recommended answer's own.
//
// Everything after the `=` below, to the `]` that closes it at the start of a line, is plain JSON,
// which is what lets the shell suite read it too: keep it JSON (double quotes, no trailing commas,
// no comments inside), or that suite fails.
export const ITEM_FIXTURES = [
  { "name": "bullets, boxed or plain, and never a checked one", "body": "B\n\n## Open questions\n\n- [ ] Keep the old flag?\n- [x] Rename it? (answered 2026-10-16 ET: Yes)\n* Which copy?\n", "items": [{ "words": "Keep the old flag?", "choices": [] }, { "words": "Which copy?", "choices": [] }] },
  { "name": "numbered items are items too, with a period or a bracket, boxed or not", "body": "B\n\n## Open questions\n\n1. Keep the old flag?\n2) Which copy?\n3. [ ] Rename it?\n4. [x] Drop it? (answered 2026-12-01 ET: No)\n", "items": [{ "words": "Keep the old flag?", "choices": [] }, { "words": "Which copy?", "choices": [] }, { "words": "Rename it?", "choices": [] }] },
  { "name": "the whole shape on a numbered item: choices, the recommended one and why", "body": "B\n\n## Open questions\n\n1. Rewrite the old lines in place? (choices: Rewrite them in place / Ask them as free answers) Recommended: Ask them as free answers, since a rewrite changes records other sessions read.\n\nClaude-Session: https://claude.ai/code/session_x", "items": [{ "words": "Rewrite the old lines in place?", "choices": ["Rewrite them in place", "Ask them as free answers"], "recommended": "Ask them as free answers", "reason": "a rewrite changes records other sessions read." }] },
  { "name": "the whole shape on a boxed bullet", "body": "## Open questions\n- [ ] Keep the old export flag? (choices: Keep it for old reports / Drop it and convert them) Recommended: Keep it for old reports, since nothing reads the new format yet.", "items": [{ "words": "Keep the old export flag?", "choices": ["Keep it for old reports", "Drop it and convert them"], "recommended": "Keep it for old reports", "reason": "nothing reads the new format yet." }] },
  { "name": "choices alone, as items were written before they carried a recommendation", "body": "## Open questions\n- [ ] Which copy? (choices: The short copy / The long copy)", "items": [{ "words": "Which copy?", "choices": ["The short copy", "The long copy"] }] },
  { "name": "a recommended answer with no reason, its closing period not part of it", "body": "## Open questions\n- [ ] Which copy? (choices: The short copy / The long copy) Recommended: The short copy.", "items": [{ "words": "Which copy?", "choices": ["The short copy", "The long copy"], "recommended": "The short copy", "reason": "" }] },
  { "name": "a recommendation with no choices before it", "body": "## Open questions\n- [ ] Should this land before the move, or as part of it? Recommended: before, since the hole is live.", "items": [{ "words": "Should this land before the move, or as part of it?", "choices": [], "recommended": "before", "reason": "the hole is live." }] },
  { "name": "a choice holding a since of its own is still the answer recommended", "body": "## Open questions\n- [ ] Keep the flag? (choices: Keep it, since old reports need it / Drop it tonight) Recommended: Keep it, since old reports need it, since nothing reads the new one.", "items": [{ "words": "Keep the flag?", "choices": ["Keep it, since old reports need it", "Drop it tonight"], "recommended": "Keep it, since old reports need it", "reason": "nothing reads the new one." }] },
  { "name": "a recommended answer that is none of the choices is read as written", "body": "## Open questions\n- [ ] Which copy? (choices: The short copy / The long copy) Recommended: The medium copy, since it reads best.", "items": [{ "words": "Which copy?", "choices": ["The short copy", "The long copy"], "recommended": "The medium copy", "reason": "it reads best." }] },
  { "name": "spacing aside, the same item", "body": "## Open questions\n-  [ ]  Keep  it?  (choices:  Keep it on /  Turn it off )   Recommended:   Keep it on,  since   nothing reads it.", "items": [{ "words": "Keep it?", "choices": ["Keep it on", "Turn it off"], "recommended": "Keep it on", "reason": "nothing reads it." }] },
  { "name": "the word recommended inside a sentence is the question's own words", "body": "## Open questions\n- [ ] Route 1 or route 2? Route 1 is recommended: it covers every project.\n- [ ] Which is Recommended: the first?", "items": [{ "words": "Route 1 or route 2? Route 1 is recommended: it covers every project.", "choices": [] }, { "words": "Which is Recommended: the first?", "choices": [] }] },
  { "name": "an item ending with its choices keeps what comes before them as its words", "body": "## Open questions\n- [ ] Which route? Recommended: route 1. (choices: Take route 1 / Take route 2)", "items": [{ "words": "Which route? Recommended: route 1.", "choices": ["Take route 1", "Take route 2"] }] },
  { "name": "a choice labeled (Recommended) is a choice, and names no recommended answer", "body": "## Open questions\n- [ ] Run it? (choices: Run it tonight (Recommended) / Hold it a day)", "items": [{ "words": "Run it?", "choices": ["Run it tonight (Recommended)", "Hold it a day"] }] },
  { "name": "Recommended: with nothing after it names no answer", "body": "## Open questions\n- [ ] Keep it? (choices: Keep it on / Turn it off) Recommended:", "items": [{ "words": "Keep it?", "choices": ["Keep it on", "Turn it off"] }] },
  { "name": "a reason ending in a closing parenthesis is still the reason, and the choices before it the choices", "body": "## Open questions\n- [ ] Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since it fits (see #5)", "items": [{ "words": "Keep the old flag?", "choices": ["Keep it on", "Turn it off"], "recommended": "Keep it on", "reason": "it fits (see #5)" }] },
  { "name": "choices holding parentheses of their own, then a reason ending in one", "body": "## Open questions\n1. Which copy? (choices: Keep the old (2019) copy / Keep the new copy) Recommended: Keep the new copy, since it is newer (see #7)", "items": [{ "words": "Which copy?", "choices": ["Keep the old (2019) copy", "Keep the new copy"], "recommended": "Keep the new copy", "reason": "it is newer (see #7)" }] },
  { "name": "a recommended answer with no reason, ending in a closing parenthesis", "body": "## Open questions\n- [ ] Which copy? (choices: Keep the old copy (2019) / Keep the new copy (2026)) Recommended: Keep the new copy (2026)", "items": [{ "words": "Which copy?", "choices": ["Keep the old copy (2019)", "Keep the new copy (2026)"], "recommended": "Keep the new copy (2026)", "reason": "" }] },
  { "name": "Recommended: inside a choice, after a parenthesis that does not close the choices, is the choice's own words", "body": "## Open questions\n- [ ] Which plan? (choices: Take plan (a) Recommended: by Ana / Take plan (b))", "items": [{ "words": "Which plan?", "choices": ["Take plan (a) Recommended: by Ana", "Take plan (b)"] }] },
  { "name": "an item with no question mark is still an item", "body": "## Open questions\n- [ ] Whether to trim by age or by count.\n1. This waits for pull request 12.", "items": [{ "words": "Whether to trim by age or by count.", "choices": [] }, { "words": "This waits for pull request 12.", "choices": [] }] },
  { "name": "None, a paragraph and a year are no items", "body": "## Open questions\n\nNone\n\nShould the guard refuse it?\n2026. That was the year.\n", "items": [] },
  { "name": "a body with no section has no items", "body": "B\n\n- [ ] Keep it? (choices: Keep it on / Turn it off)", "items": [] },
  { "name": "an item inside a fenced block is code", "body": "## Open questions\n\n```\n1. Keep it?\n```\n1. Really keep it?", "items": [{ "words": "Really keep it?", "choices": [] }] }
]
