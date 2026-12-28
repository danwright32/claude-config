// The one committed set of cases both readers of an overnight question are held to (#3056, L83,
// L342): the morning pickers (notAQuestion and distinctQuestions in hooks/settled.ts, held to these
// in tests/settled.test.ts) and the night's report (not_a_question and distinct_questions in
// payload/hooks/lib/sleep-report.py, held to these in payload/hooks/test-sleep-report.sh). The two
// ask the same question of the same notes, which question is Dan's to answer and which notes are one
// question, but one is TypeScript and the other Python, so the rule cannot be one function: it is
// these cases, and a change to either reader that the other does not make fails a suite.
//
// Everything after each `=` below, to the `]` that closes it at the start of a line, is plain JSON,
// which is what lets the shell suite read it too: keep it JSON (double quotes, no trailing commas,
// no comments inside), or that suite fails.

// Whether a note is no question: it has no answers to pick from, asks nothing, and a part of it says,
// whole, that it asks nothing. A part that only mentions one (no decision needed on the rename) says
// nothing about the rest, and a note that asks anything is offered whatever else it says, so a doubt
// keeps a note offered: a note offered that asked nothing costs Dan a skip, one hidden that asked
// something is never answered (L648).
export const NOT_A_QUESTION_FIXTURES = [
  { "name": "the incident: a build order note saying it is not a question", "text": "Build order for tonight: the schema change lands before the importer. This is not a question, nothing to answer.", "options": [], "notAQuestion": true },
  { "name": "an FYI label and no answer needed", "text": "FYI: the importer waits on the schema change. No answer needed.", "options": [], "notAQuestion": true },
  { "name": "a closing sentence saying no decision is needed", "text": "The importer waits on the schema change. No decision needed.", "options": [], "notAQuestion": true },
  { "name": "fyi at the end, in lower case", "text": "The importer waits on the schema change, fyi", "options": [], "notAQuestion": true },
  { "name": "a web address with a query is no question mark", "text": "The run is at https://example.test/runs?page=2. Nothing to decide.", "options": [], "notAQuestion": true },
  { "name": "a real question", "text": "Round totals up or down?", "options": [], "notAQuestion": false },
  { "name": "a question beside a part that asks nothing about something else (#3056)", "text": "Merge #5 now? No decision needed on the rename.", "options": [], "notAQuestion": false },
  { "name": "no decision needed on one thing says nothing about the rest", "text": "Merge #5 now. No decision needed on the rename.", "options": [], "notAQuestion": false },
  { "name": "a question with no question mark is still asked", "text": "FYI: should the cache be per account", "options": [], "notAQuestion": false },
  { "name": "fyi inside a statement says nothing of the whole note", "text": "The fyi banner stays, it is two lines.", "options": [], "notAQuestion": false },
  { "name": "a note with answers to pick is a question whatever it says", "text": "Build order for tonight. This is not a question, nothing to answer.", "options": ["Yes", "No"], "notAQuestion": false },
  { "name": "one answer to pick is no choice", "text": "FYI: the importer waits. No answer needed.", "options": ["Fine"], "notAQuestion": true }
]

// Which notes are one question: the same words (spacing aside) about the same place. A repository or
// issue only one of them gives is no difference (one noting by repository, one by folder); two
// folders, neither naming its repository, are two places. Each case is the questions in the order
// noted and the questions offered, in the order first noted, each carrying what the other lacked.
export const DISTINCT_FIXTURES = [
  {
    "name": "the incident: once by repository, once by folder, is one carrying both",
    "questions": [
      { "repo": "exampleco/ledger", "issue": 41, "cwd": null, "text": "Apply the migration in PR #52?", "options": ["Apply it", "Leave it"] },
      { "repo": null, "issue": null, "cwd": "/w/ledger", "text": "Apply the  migration in PR #52?" }
    ],
    "distinct": [
      { "repo": "exampleco/ledger", "issue": 41, "cwd": "/w/ledger", "text": "Apply the migration in PR #52?", "options": ["Apply it", "Leave it"] }
    ]
  },
  {
    "name": "the second noting's choices fill the first's",
    "questions": [
      { "repo": null, "issue": null, "cwd": "/w/ledger", "text": "Keep the old flag?" },
      { "repo": "ExampleCo/Ledger", "issue": null, "cwd": null, "text": "Keep the old flag?", "options": ["Keep", "Drop"] }
    ],
    "distinct": [
      { "repo": "ExampleCo/Ledger", "issue": null, "cwd": "/w/ledger", "text": "Keep the old flag?", "options": ["Keep", "Drop"] }
    ]
  },
  {
    "name": "the same words about two repositories stay two",
    "questions": [
      { "repo": "exampleco/ledger", "issue": null, "cwd": null, "text": "Keep it?" },
      { "repo": "exampleco/atlas", "issue": null, "cwd": null, "text": "Keep it?" }
    ],
    "distinct": [
      { "repo": "exampleco/ledger", "issue": null, "cwd": null, "text": "Keep it?" },
      { "repo": "exampleco/atlas", "issue": null, "cwd": null, "text": "Keep it?" }
    ]
  },
  {
    "name": "the same words about two issues stay two",
    "questions": [
      { "repo": "exampleco/ledger", "issue": 3, "cwd": null, "text": "Keep it?" },
      { "repo": "exampleco/ledger", "issue": 4, "cwd": null, "text": "Keep it?" }
    ],
    "distinct": [
      { "repo": "exampleco/ledger", "issue": 3, "cwd": null, "text": "Keep it?" },
      { "repo": "exampleco/ledger", "issue": 4, "cwd": null, "text": "Keep it?" }
    ]
  },
  {
    "name": "two folders, neither naming its repository, stay two",
    "questions": [
      { "repo": null, "issue": null, "cwd": "/w/ledger", "text": "Keep it?" },
      { "repo": null, "issue": null, "cwd": "/w/atlas", "text": "Keep it?" }
    ],
    "distinct": [
      { "repo": null, "issue": null, "cwd": "/w/ledger", "text": "Keep it?" },
      { "repo": null, "issue": null, "cwd": "/w/atlas", "text": "Keep it?" }
    ]
  },
  {
    "name": "one repository noted from two folders, such as a worktree, is one",
    "questions": [
      { "repo": "exampleco/ledger", "issue": null, "cwd": "/w/ledger", "text": "Keep it?" },
      { "repo": "exampleco/ledger", "issue": null, "cwd": "/w/ledger-wt", "text": "Keep it?" }
    ],
    "distinct": [
      { "repo": "exampleco/ledger", "issue": null, "cwd": "/w/ledger", "text": "Keep it?" }
    ]
  }
]

// What a question about an issue needs before Dan is asked it at bedtime (#4734), as both of its
// checks read it: sleep_note's writer (bedtime_question_faults in payload/hooks/lib/sleep-report.py,
// held to these in payload/hooks/test-sleep-report.sh) and the before bed picker (questionFaults in
// hooks/bedtime.ts, held to these in tests/bedtime.test.ts). Each case is a note's fields and every
// fault it has, in this order: not-a-question (no sentence of it ends in a question mark),
// too-few-answers (fewer than two different answers), answer-says-nothing (an answer of one word,
// which cannot say what picking it does), recommendation-and-preference, no-recommendation,
// recommended-not-an-answer, no-reason, reason-not-one-line. An answer's own "(Recommended)" label
// is not its words. The shapes of the incident cases are those of real notes from past nights on
// this Mac, with their words invented.
export const BEDTIME_QUESTION_FIXTURES = [
  { "name": "a whole question: a choice, two answers saying what each does, and the one recommended with why", "note": { "text": "Keep the old export flag?", "options": ["Keep it, so old reports still open", "Drop it and convert old reports"], "recommended": "Keep it, so old reports still open", "reason": "Nothing reads the new format yet." }, "faults": [] },
  { "name": "the incident: a status line given answers, which asks nothing", "note": { "text": "Pull request 101 is ready for your sign off: reviewed twice, green at abc123.", "options": ["Sign off as built and merge it", "Leave it open for now"], "recommended": "Sign off as built and merge it", "reason": "Both reviews came back clean." }, "faults": ["not-a-question"] },
  { "name": "the incident: a question with no answers, and none recommended", "note": { "text": "Combine the two push judges into one model call?", "options": [] }, "faults": ["too-few-answers", "no-recommendation"] },
  { "name": "the incident: the question first and its context after the question mark is a question", "note": { "text": "Where should the quota warning show? Only the footer is drawn in every window.", "options": ["In the footer only", "In the footer and the side panel"], "recommended": "In the footer only", "reason": "The side panel is often closed." }, "faults": [] },
  { "name": "the incident: bare numbers say nothing of what picking them does", "note": { "text": "How many builds may run at the same time?", "options": ["3", "2"], "recommended": "2", "reason": "Two is what the runner holds." }, "faults": ["answer-says-nothing"] },
  { "name": "a question mark inside a web address ends no sentence", "note": { "text": "The run is at https://example.test/runs?page=2 and it is green.", "options": ["Merge it tonight", "Leave it for the morning"], "recommended": "Merge it tonight", "reason": "It is green." }, "faults": ["not-a-question"] },
  { "name": "a question in bold still ends in its question mark", "note": { "text": "**Which copy goes on the card?** Both fit.", "options": ["The short copy", "The long copy"], "recommended": "The short copy", "reason": "It fits on one line." }, "faults": [] },
  { "name": "the area check's restructure question, as it notes it asleep", "note": { "text": "Restructure src/lib/sync.ts before this work? It has open structural issue #12 and grew 900 lines in 90 days.", "options": ["Restructure first", "Proceed anyway", "Fold in"], "recommended": "Restructure first", "reason": "The session asked because it judged this work would add to the structural problem the file already has." }, "faults": [] },
  { "name": "the incident: a recommendation written into an answer's own words is none", "note": { "text": "Merge pull request 3 as it is?", "options": ["Merge it as it is (recommended: a nine line change)", "Close it and keep refusing"] }, "faults": ["no-recommendation"] },
  { "name": "bare Yes and No say nothing of what happens", "note": { "text": "Merge pull request 3 tonight?", "options": ["Yes", "No"], "recommended": "Yes", "reason": "It is green." }, "faults": ["answer-says-nothing"] },
  { "name": "an answer labeled (Recommended) by its writer is the same answer", "note": { "text": "Keep the old export flag?", "options": ["Keep it as built (Recommended)", "Drop the flag tonight"], "recommended": "Keep it as built", "reason": "Nothing reads the new format yet." }, "faults": [] },
  { "name": "spacing aside, the recommended answer is one of the answers", "note": { "text": "Keep the  old export flag?", "options": ["Keep it  as built", "Drop the flag tonight"], "recommended": " Keep it as built ", "reason": "Nothing reads it yet." }, "faults": [] },
  { "name": "a question closed by a quote or a bracket still ends in its question mark", "note": { "text": "Should the label read \"Hold the merge?\"", "options": ["Use that label", "Keep the label it has"], "recommended": "Use that label", "reason": "It says what the button does." }, "faults": [] },
  { "name": "the same answer twice is one answer", "note": { "text": "Which copy goes on the card?", "options": ["The short copy", "The  short copy", " "], "recommended": "The short copy", "reason": "It fits on one line." }, "faults": ["too-few-answers"] },
  { "name": "options that are not a list are no answers", "note": { "text": "Which copy goes on the card?", "options": "The short copy or the long one", "preference": true }, "faults": ["too-few-answers"] },
  { "name": "a recommended answer that is not one of the answers", "note": { "text": "Which copy goes on the card?", "options": ["The short copy", "The long copy"], "recommended": "The medium copy", "reason": "It reads best." }, "faults": ["recommended-not-an-answer"] },
  { "name": "a recommended answer with no reason", "note": { "text": "Which copy goes on the card?", "options": ["The short copy", "The long copy"], "recommended": "The short copy" }, "faults": ["no-reason"] },
  { "name": "a blank reason is no reason", "note": { "text": "Which copy goes on the card?", "options": ["The short copy", "The long copy"], "recommended": "The short copy", "reason": "  " }, "faults": ["no-reason"] },
  { "name": "a reason on two lines", "note": { "text": "Which copy goes on the card?", "options": ["The short copy", "The long copy"], "recommended": "The short copy", "reason": "It fits.\nAnd it reads well." }, "faults": ["reason-not-one-line"] },
  { "name": "a choice that is only Dan's preference says so in place of a recommendation", "note": { "text": "Which color should the night band be?", "options": ["A deep blue band", "A dark gray band"], "preference": true }, "faults": [] },
  { "name": "a preference and a recommendation both", "note": { "text": "Which color should the night band be?", "options": ["A deep blue band", "A dark gray band"], "recommended": "A deep blue band", "reason": "It matches.", "preference": true }, "faults": ["recommendation-and-preference"] },
  { "name": "preference set to anything but true is no preference", "note": { "text": "Which color should the night band be?", "options": ["A deep blue band", "A dark gray band"], "preference": "yes" }, "faults": ["no-recommendation"] },
  { "name": "a recommended answer that is not text is none", "note": { "text": "Which color should the night band be?", "options": ["A deep blue band", "A dark gray band"], "recommended": 1, "reason": "The first is best." }, "faults": ["no-recommendation"] },
  { "name": "every fault at once", "note": { "text": "", "options": ["Fine"], "recommended": "Other", "reason": "a\nb", "preference": false }, "faults": ["not-a-question", "too-few-answers", "answer-says-nothing", "recommended-not-an-answer", "reason-not-one-line"] }
]

// What an open item of an issue's Open questions section is (#5177): a line that records a decision
// already made (a sentence of it opens "Decided by" or "Decided:", any bold mark or bracket first),
// a line saying there are no open questions (it opens None, N/A or No open questions and asks
// nothing), a question (a question mark ends one of its sentences), or else a statement, which asks
// nothing. /sleep checks a decision off and asks only a question (lineKind in hooks/bedtime.ts),
// and the filing gate refuses a new issue's statement or decision (open_line_kind in
// payload/hooks/lib/sleep-report.py, which payload/hooks/issue_field_gate.py asks). `words` is the
// item without the choices and the recommendation it names; `item`, where a case gives it, is the
// whole line, which a decision is looked for in. The first two lines are the ones asked before bed
// on 2026-12-14, in the words claude-config#5177 quotes them by, its elisions kept; the next two
// are the open questions of claude-config#5177 and claude-config#4757 as filed; the three named
// "as a session wrote it" are lines read from sessions' transcripts under an Open questions
// heading, shortened; the rest are invented to mark the rule's edges.
export const OPEN_LINE_FIXTURES = [
  { "name": "the incident: a line recording a decision Dan had made, asked as if open", "words": "Decided by Dan on 2026-12-14 (offer ..., the bigger version): yes, a weekly check is built in this issue", "kind": "decision" },
  { "name": "the incident: a line stating that a cause is not known, asked as a question", "words": "Where X comes from ... is not established.", "kind": "statement" },
  { "name": "a filed question: the open question of claude-config#5177", "words": "What happens to an open question whose line names no answers?", "kind": "question" },
  { "name": "a filed question: the open question of claude-config#4757", "words": "Should old Open questions lines be rewritten in place on each issue, or should bedtime ask a line with no choices as a free answer question that says no choices were given?", "kind": "question" },
  { "name": "a decision opening with Decided and a colon", "words": "Decided: keep the old flag on for old reports.", "kind": "decision" },
  { "name": "a decision whose opening is in bold", "words": "**Decided by Dan, 2026-12-14:** the gate refuses it.", "kind": "decision" },
  { "name": "a decision that quotes the question it settled is still a decision", "words": "Decided by Dan on 2026-12-10: Rewrite the old lines in place? No, ask them as they are.", "kind": "decision" },
  { "name": "decided in any case, spacing aside", "words": "decided  by the review on 2026-12-01: the cap stays.", "kind": "decision" },
  { "name": "the word decided inside a sentence opens no decision", "words": "It was decided by the review that the cap stays.", "kind": "statement" },
  { "name": "undecided is not decided", "words": "Undecided: which cap should the guard use?", "kind": "question" },
  { "name": "decidedly is not decided", "words": "Decidedly slow: is the cache cold?", "kind": "question" },
  { "name": "an indirect question ends no sentence in a question mark", "words": "Whether to trim by age or by count.", "kind": "statement" },
  { "name": "a status line", "words": "This waits for pull request 12.", "kind": "statement" },
  { "name": "a question mark inside a web address ends no sentence", "words": "The run is at https://example.test/runs?page=2 and it is green.", "kind": "statement" },
  { "name": "the question first and its context after the question mark is a question", "words": "Should the proof be the path, or the record? The record is stronger.", "kind": "question" },
  { "name": "a question closed by a quote still ends in its question mark", "words": "Should the label read \"Hold the merge?\"", "kind": "question" },
  { "name": "None written as an item means none", "words": "None", "kind": "none" },
  { "name": "None with a period, in any case", "words": "none.", "kind": "none" },
  { "name": "the word none opening a sentence is a statement", "words": "None of the three caps is measured.", "kind": "statement" },
  { "name": "no words at all ask nothing", "words": "", "kind": "statement" },
  { "name": "a decision written after its question on the same line is a decision", "words": "Keep the old flag? Decided by Dan on 2026-12-14: yes", "kind": "decision" },
  { "name": "a decision with the bold marks around the one word", "words": "**Decided**: yes, a weekly check is built.", "kind": "decision" },
  { "name": "a decision in parentheses before the question it settled", "words": "(Decided by Dan 2026-12-14) Keep the old flag?", "kind": "decision" },
  { "name": "a decision written after a whole question's recommendation is found in the whole line", "words": "Keep the old flag?", "item": "Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since nothing reads the new one. Decided by Dan 2026-12-14: Keep it on.", "kind": "decision" },
  { "name": "decided by inside a later sentence opens no decision", "words": "Which cap should the guard use? The old one was decided by the review.", "kind": "question" },
  { "name": "a choice and a recommendation that open Decided by are no decision", "words": "Who picks the flag's default?", "item": "Who picks the flag's default? (choices: Decided by Dan each time / Decided by the team once) Recommended: Decided by Dan each time, since it changes weekly.", "kind": "question" },
  { "name": "as a session wrote it: None with the phase it is none for", "words": "None for this phase.", "kind": "none" },
  { "name": "None yet", "words": "None yet.", "kind": "none" },
  { "name": "None for now, with no period", "words": "None for now", "kind": "none" },
  { "name": "None in bold", "words": "**None**", "kind": "none" },
  { "name": "None as code", "words": "`None`", "kind": "none" },
  { "name": "None with its reason after a colon", "words": "None: the fix has one way to go.", "kind": "none" },
  { "name": "N/A", "words": "N/A", "kind": "none" },
  { "name": "No open questions, as a sentence", "words": "No open questions.", "kind": "none" },
  { "name": "a line opening None that goes on to ask is a question", "words": "None yet. Should one be added before the merge?", "kind": "question" },
  { "name": "as a session wrote it: a line opening No that states something is a statement", "words": "No batch holding a close has ever run on this Mac, so what its result carries is not measured.", "kind": "statement" },
  { "name": "as a session wrote it: a line opening Nothing that states something is a statement", "words": "Nothing visible changes: this only runs the test suite.", "kind": "statement" },
  { "name": "a question in italics ends in its question mark", "words": "_Keep the old flag?_", "kind": "question" },
  { "name": "a question whose mark is followed by a colon and its context", "words": "Keep the old flag?: two reports read it", "kind": "question" },
  { "name": "a question whose mark is followed by a comma", "words": "Keep the old flag?, or drop it", "kind": "question" },
  { "name": "a quoted question closed by a period", "words": "Should the label read \"Hold the merge?\".", "kind": "question" },
  { "name": "a question mark before a query's first name, an underscore, ends no sentence", "words": "The run is at https://example.test/runs?_page=2 and it is green.", "kind": "statement" }
]
