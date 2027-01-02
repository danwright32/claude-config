---
name: slack-alerts
description: Use when writing, changing or reviewing any message that code posts to Slack by itself, such as an alert, a failure or error notice, a recovery or all clear, a reminder, a daily or weekly digest or report, a request for someone to approve something, a webhook or Block Kit payload, or the name and description of a monitor in a vendor's tool. Also use when an existing alert reads too long, too wordy, or unlike the other alerts.
---

# Slack alerts

One standard for every message code posts to Slack, in every project, so they all read as if one
person wrote them. The reader is not an engineer but is technical: they know what a sync job, a
webhook and an HTTP 503 are, and they have never seen your code.

## Three decisions before any wording

1. **Does it post?** A message posts when the reader has something to look into. When every finding
   is a normal outcome the code posts nothing, and a missed run alert covers the silence.
2. **Which kind?** `alert`, `recovery`, `reminder`, `digest` or `request`.
3. **Urgent or internal?** Urgent means it is costing money or stopping customers now. Everything
   else is internal.

## The message is five slots, in this order

| Slot | What goes in it |
|---|---|
| 1. First line | One bold sentence that says what happened and names the thing, with its numbers. On an urgent message a mention comes first, on the same line: `<!here>`, or the one person the project's CLAUDE.md names instead. |
| 2. One sentence | The one fact that neither the first line nor the error block carries: a cause, or a next step that is specific. Empty on most alerts. Slots 1 and 2 together come to 200 characters at most, and a list line counts with them when it holds a sentence: it ends one with a full stop, a question mark or an exclamation mark, or runs 8 or more words with no comma or colon (counting only words with a lowercase letter, and a link as one). A line that is only a name the caller listed does not count ("Check it" below). |
| 3. List | The affected things, one per line, up to 5 lines, then `and N more`. |
| 4. Error block | What the other system answered, as it sent it, in one code block of up to 500 characters cut on a word boundary. |
| 5. Link | The last line: a link straight to the failed thing, labeled with a verb and the thing it opens (`View run`, `Open sync page`). When the reader opens each listed thing's own page to fix it, each listed thing that has one links it on its list line instead (one link or several), or more closing lines do, each labeled with who and when (`Open Maya Ortiz's booking at 4:05 PM ET, Oct 19`). |

A brief usually holds more facts than the message has slots. Fill the slots, and the message is
finished: every other fact (what it means for customers, how the check decides, when it posts
again, the retry schedule, the runbook) already has a home in the code and the runbook.

## What each kind fills

| Kind | First line | Slot 2 | Mention | Link |
|---|---|---|---|---|
| `alert` | what happened | 0 or 1 sentence | urgent only: `<!here>`, or the person the project's CLAUDE.md names | always |
| `reminder` | `Still open after 2 hours: ` then the alert's first line, shortened | empty | the same as its alert | always |
| `recovery` | `Recovered: ` then what works again | 0 or 1 sentence: how long it lasted and what it cost | none | when there is something to open |
| `digest` | the count that makes it worth opening | 0 or 1 sentence | none | always |
| `request` | who asks the person for what | up to 2: the asker's note in quotes, and the one fact needed to decide | the person asked | always |

- An internal alert posts once, and again only when it changes. An urgent alert gets reminders.
- A recovery is a new message in the channel.
- Several links are allowed when each opens a different page and the reader has to visit every
  one of them to act. Dan, 18 Nov 2026: "Multiple links are fine if they genuinely link to
  different pages and I have to go to each of them to fix the problem." Each link goes on the
  list line of the thing it opens, or on a closing line of its own. The checker checks only that
  their targets differ; whether each is a page to act on, and not a runbook or other reference,
  is yours to judge before it posts.
- A closing link's label takes one of two forms. The short one is a verb and the thing it opens in
  two to four plain words. An alert that lists several bookings or requests and keeps a closing
  link for each labels every one with who and when: the verb, whose it is (the name of up to five
  words with `'s`, or `the` where no name is on record), the thing, then `for`, `at`, `on` or
  `from` and its time as the standard writes one, such as
  `Open Maya Ortiz's request for 9:00 AM to 5:00 PM ET, Nov 7`. Dan, 18 Nov 2026: "keep a link per
  booking and update the standard". A label that names nothing (`Click here`, `Read more`, a bare
  id, an address) fails in either form. The checker reads the form only: that the first word is a
  verb, and that the name and the time are the listed thing's own, are yours to judge.
- An alert carries at most 5 of these links, one for each of the first 5 listed things. When any
  listed thing has no link of its own (the list ends `and N more`, or a thing has no page), one
  general link in the short form closes the message after them, such as `Look up bookings`, so
  none is dropped silently. Dan decided this on 14 Dec 2026. The checker tells the two apart by
  the label's form, and fails a sixth link that says who and when, or such links with a listed
  thing left over and no general link after them.
- A request carries buttons when pressing one does the thing (Approve, Decline).
- A thread reply exists to add a diagnosis the message lacks, in projects that opted in.

## Wording

- Counts are digits, and the noun matches the count (1 account, 2 accounts).
- Things are named the way the reader's screen names them (an advisor's name, pull request 641).
- A time appears when it differs from the time of the post, written `3:05 PM ET`, or
  `3:05 PM ET, Nov 14` when it is not today.
- Sentence case, plain words, and commas, colons and full stops for punctuation.
- A credential inside the other system's answer (a token, a key, a password) is cut out of the
  error block. A cleaner the project already runs on error text stays in place.

## Examples

Internal `alert`, the usual size:

    *The nightly warehouse export has not run since 3:05 AM ET, Nov 14*
    <https://shop.example.com/admin/jobs/nightly-export|Open export job>

Urgent `alert` with a list and an error block, which already says why:

    <!here> *3 of 40 invoices were not sent this morning*
    • Invoice 1042, Ridgeway Dental
    • Invoice 1043, Corner Bakery
    • Invoice 1047, Elm Street Books
    ```HTTP 413 {"message":"Attachment exceeds 10 MB"}```
    <https://shop.example.com/admin/invoices?status=failed|View failed invoices>

Internal `alert` where each listed thing has its own page to fix:

    *3 bookings for Nov 21 have no advisor assigned*
    • <https://shop.example.com/admin/bookings/1041|Booking 1041>, Ridgeway Dental
    • <https://shop.example.com/admin/bookings/1042|Booking 1042>, Corner Bakery
    • <https://shop.example.com/admin/bookings/1047|Booking 1047>, Elm Street Books

Internal `alert` that keeps a closing link for each listed request, labeled with who and when:

    *3 time off requests were approved but their bookings were not moved*
    • Maya Ortiz, 9:00 AM to 5:00 PM ET, Nov 7
    • Sam Whitfield, 1:00 PM to 3:00 PM ET, Nov 12
    • Priya Nolan, Nov 13 to Nov 14
    <https://shop.example.com/admin/time-off/501|Open Maya Ortiz's request for 9:00 AM to 5:00 PM ET, Nov 7>
    <https://shop.example.com/admin/time-off/502|Open Sam Whitfield's request for 1:00 PM to 3:00 PM ET, Nov 12>
    <https://shop.example.com/admin/time-off/503|Open Priya Nolan's request for Nov 13 to Nov 14>

`reminder`:

    <!here> *Still open after 2 hours: 3 invoices have not been sent*
    <https://shop.example.com/admin/invoices?status=failed|View failed invoices>

`recovery`:

    *Recovered: all 40 invoices have been sent*
    3 were held from 8:05 AM to 11:20 AM ET.

`digest`:

    *4 imports were skipped last week, 1 of them for a missing column*
    • Orders, 2:46 PM ET, Nov 13: no column named "total"
    • Customers, 10:12 AM ET, Nov 14: the file was empty
    • Refunds, 4:03 PM ET, Nov 12: the file was empty
    • Stock, 9:30 AM ET, Nov 11: the file was empty
    <https://shop.example.com/admin/imports|Open import log>

`request`:

    <@U045GHIJKL> *Priya asks you to approve a refund of $240 on order 1038*
    "The parcel arrived damaged." It is over the $200 she can approve herself.
    <https://shop.example.com/admin/refunds/77|Open refund>

## Check it

Render the message with the longest values the code can produce, save it as the text Slack
receives, and run the checker beside this file:

    python3 ~/.claude/skills/slack-alerts/check_alert.py --kind alert --urgent --app "Shop Admin" message.txt

`--kind` is required. `--urgent` goes on an urgent alert and its reminder. `--app` is the name of
the bot that posts, which already tells the reader which app is speaking. Exit 0 is a pass. Each
`FAIL` line names the rule and what it measured, so fix that and run it again. The checker cannot
tell whether the first line is true, whether the link opens the failed thing, or whether the
problem is urgent: read the rendered message once for those.

**A long name on a list line.** Where a list shows names the code was handed (a step, a task, a
file), a name of 8 or more words reads as a sentence and counts toward the 200 characters. So list
the names, and the checker leaves out a list line that is only one of them, however long it is:

    python3 ~/.claude/skills/slack-alerts/check_alert.py --kind alert --names names.json message.txt

`names.json` is a JSON list, such as `["Reconcile each signature with its row and mark it"]`. Write
it with the language's JSON writer, from the same values the message was built from. A Python test
passes the list itself: `check_alert.check(text, "alert", names=[step.name for step in steps])`.
Never put a name on the command line: somebody typed it, and a shell could run it.

- Give each name as typed or as the message shows it: `&`, `<` and `>` match either way. A name the
  code cuts short is listed cut short.
- A line that holds the name and anything else, a label in front (`Step: ` and the name) included,
  is judged like any other list line, so it counts whole when it reads as a sentence. A link, bold or
  italics around the name does not change that the line is only the name.
- A listed name that stands nowhere in the message is an error (exit 2, or `NamesError` in Python),
  so a misspelled one is never passed over. For a message sent as text and blocks, judge each with
  `--beside` (`beside=` in Python) naming the other, where a name may stand instead.
- The first line and the sentence under it count as before, whatever names they hold, and every
  other rule still reads the name.
- Never list words the code wrote. The checker cannot tell them from a name, and a sentence listed
  as one would go uncounted.

## The wording is yours to choose

Dan, 2026-12-29 (claude-config#5957): "I thought we updated it so that if there's a
recommended/non-desctructive option, claude should just run with that without asking". A minute
later he sent a picker approving an alert's wording as "example of one I just got". This rule
replaces his rule of 2026-11-30 (claude-config#3971), under which every message was
drawn for him before its wording merged. That rule put 58 of the 181 questions that reached him in
two and a half days in front of him: 31 about wording, 27 asking whether the drawing was settled.

So for a message code posts only to our own Slack, choose the wording yourself. Write it to this
skill, run `check_alert.py` on the message as the code renders it, and list the message under
"Decided for you" in your reply with the words chosen, since they can be changed again at any
time. It gets no design round, no picker about how it reads and no "Is this design settled?". No
guard refuses such a picker, because none could tell it from a question that is his, so the rule
is yours to keep.

Still Dan's, asked as any question for him is, in words that say why it is his:

- The wording of anything that reaches a customer, an email, a text, a screen or anybody outside
  our own Slack, such as a channel shared with another company.
- A Slack message he sends himself, and one to a named person: those are drafts, under the Slack
  section of the global rules. A changelog announcement is such a draft, which only he can send:
  nobody approves its wording before the merge (claude-config#6204).
- Everything about a message code posts that is not its wording: whether it posts at all, which
  channel it posts in, who it mentions or pages, how often, and a count or limit only he has.
- An exception to a rule about alerts: one that posts on a clean day, or one that keeps its own
  layout in the project's record.

A message is drawn for him in two cases: Dan asks to see it, or it is a Slack message that reaches
people outside our own Slack. The drawing is the Slack kind of design round (`design-rounds`,
"Rounds about a Slack message"): a spec with `"screen": "slack"`, one tab per message or per
wording, and a builder that hands the drawing the payload the code sends. For such a round:

- **Build each message from the values the code produces**, never retyped: run the code that words
  the message (or its test) with the longest values it can produce, and put the payload it returns
  in the round, text or blocks as it sends them. A retyped message is a second copy, and the copy
  is what gets approved.
- **Blocks are not drawn yet** (claude-config#4343). A message sent with blocks shows its text, when it
  has any, and a line counting its blocks, so tell Dan, when the page opens, that the round does not show that
  message as Slack will.
- **Every message the change can post gets a tab**: each kind, each state (the alert, its reminder,
  its recovery), and an empty or longest case where the wording changes with it.
- **Run the checker first.** A message that fails `check_alert.py` is fixed before it is drawn, and
  the round tool refuses to draw one that does (claude-config#5091). Each tab says its `kind`, its
  `urgent` on an alert and on a reminder, and its `alert` key where the spec names the project's
  record, and lists in `names` the names its list lines show; the tool runs the checker on each tab's
  `message` and, where one fails, writes nothing and names the tab and each rule it breaks. Fix the message in the code and build the round from what
  the code then sends. A failing message is never offered to Dan to be drawn as it is. The tool
  judges the text and, where the message has them, the words of its blocks and attachments as Slack
  shows them, so a passing text beside failing blocks is refused; a message sent as blocks with no
  text is refused too, since none of its words would be drawn.
- **One message to a tab.** A tab's builder draws the `message` its tab carries and nothing else:
  the drawing throws on a text the tool did not judge, and the tool refuses a tab carrying a second
  payload (a reply, a list). A thread is a tab for the alert and a tab for each reply.
- **Never a saved copy of the real channel.** It carries other people's names and whatever customers
  were being discussed, and it was 85 MB the one time it was tried. The drawing shows the channel's
  name, the app and the message, and nothing else.
- The round closes as every round does: the picker of its tabs, read from the picker file the tool
  writes, then "Is this design settled?".

## A project's record

Three forms the standard refuses are allowed on one alert only when the project has recorded it,
with the date Dan decided it. The record is one text file the project keeps beside its copy of
the checker, one entry per line: the date, the alert's key, and what that alert may do.

    # date      alert key       what it allows
    2026-11-18  time-off-note   own-zone
    2026-11-18  queue-backlog   labelled-id
    2026-11-18  page-watch      exempt bare-url

- `own-zone`: a clock time may name the person's own zone in place of ET, one of CT, MT, PT, AZ,
  AKT, HST (`9:00 AM to 1:00 PM MT`), for text about that person's own time. Any other zone fails.
- `labelled-id`: a bare id in the dashed 8, 4, 4, 4 and 12 character form the checker refuses,
  such as `8d41c7e2-5b9a-4f03-b6de-2c7a91e4f5b3`, may stand alone on a list line after a label saying
  what it is (`Queue row: ` and the id). An id with no label, in a sentence, or with more words
  after it fails. A short number such as `Queue row: 4817` passes with no record at all.
- `exempt` and one rule: that alert is not judged on that one rule, such as `bare-url` for an
  alert that keeps the address of the page it is about. Every other rule still applies.

The project's test passes the record with every message it renders:

    python3 check_alert.py --kind alert --record slack-alerts-record.txt --alert page-watch --alert-keys time-off-note,queue-backlog,page-watch message.txt

`--alert` is the key of the message being judged and `--alert-keys` is every alert the project
posts, so an entry naming any other key is refused rather than left to do nothing. A line the
checker cannot read (no date, a date that is not a day, an allowance or rule it does not know, a
second copy of an entry) exits 2 naming the line, and the whole record is refused with it. With no
record nothing beyond the standard is allowed. Each entry is Dan's to add, with his date: never
add one to make a failing message pass.

## What is recorded at an edit and at a commit

A guard, `~/.claude/hooks/slack-message-gate.sh`, runs before every edit and every `git commit`
(claude-config#5091). **Today it only records.** It refuses nothing and says nothing about any
message, in every repository (its one notice is that it could not write its own record or count
an edit). It writes what it would have held, and why, to a log on this Mac, and whether it ever
holds anything is Dan's decision once the counts from both MacBooks are in. Nothing in this section
is a hold yet, and nothing here asks you to wait for it.

**At an edit** it asks one thing: has this session, or this agent, loaded this skill (the Skill
tool, `/slack-alerts` typed, or a read of this file)? It asks that only about a file the repository
lists (below), or a file that names a Slack posting method or address and is neither a test nor a
document. It never searches the repository to work out which text reaches Slack. An edit made
without the skill loaded is recorded as `skill-not-loaded`.

**At a commit** it judges the messages themselves, in a repository that says how to print them.
Such a repository keeps two files:

- `.claude/slack-messages.json`, its declaration:

      {"print": ["python3", "tools/print-slack-messages.py"],
       "files": ["alerts/heartbeat.py", "alerts/words.json"],
       "conversionIssue": 41,
       "record": "slack-alerts-record.txt"}

  `print` is a command, one word to an entry, that writes every message the code posts to its
  standard output, each with the longest values the code can produce. The guard runs it from the
  top of the repository behind `~/.claude/hooks/slack-print-fence.sh`, so it has no network, can
  post nothing, and is refused every file write but its temp folder (`TMPDIR`, an empty folder
  made for that run and removed after), every preference write, every signal to a program it did
  not start, and nearly every service of the login session, the pasteboard among them. So write
  it to read files and print, and nothing else: a print that needs more fails, and is recorded as
  a print that failed. Of the settings in the session's environment it is handed only `PATH`,
  `HOME`, `LANG`, `LC_ALL`, `LC_CTYPE` and that `TMPDIR`, so it cannot read a key or token from
  one. It has 60 seconds. `files` names
  each file that words a message, as a path
  from the top of the repository. `conversionIssue` is the issue that tracks the messages marked
  `waiting`. `record` is the project's record (above), and is left out where there is none.
- `.claude/slack-messages.printed.json`, what that command printed, committed with the change:

      {"messages": [
        {"key": "heartbeat-missed", "kind": "alert", "urgent": true,
         "payload": {"text": "*Heartbeat missed for 2 hours*"}},
        {"key": "queue-backlog", "kind": "alert", "urgent": false, "waiting": true,
         "payload": {"text": "Queue is backed up", "blocks": []}}]}

  `key` names the message (a letter or digit first, then letters, digits, dot, colon, dash and
  underscore, 64 characters at most, each key once). `kind` and `urgent` are what the checker is
  told. `payload` is exactly what Slack receives. `names`, left out where there are none, is the
  list of names its list lines show, such as
  `"names": ["Reconcile each signature with its row and mark it"]`, written by the print command
  from the values it built the message from ("A long name on a list line" above). `"waiting": true` marks a message that failed the
  standard before the repository declared its messages and has not been reworded yet. The print
  command never writes that mark: it lives in the committed file only. So each time the file is
  written again from the print command, put the mark back on every message the last commit marks
  that has not been reworded to pass.

When a commit changes a listed file, the declaration, the printed file or a file that names a
posting method, the guard prints again, compares the result with the printed file of the last
commit, and runs `check_alert.py` on each message whose payload, kind, urgency or names differ: on its
text and on the words of its blocks and attachments, as Slack shows them. A message sent as blocks
or attachments with no text is judged on those words. A message that did not change is never
judged, waiting or not. A commit is judged on the working tree as it stands before its command
runs, changes the commit does not take included: a file changed but not staged, and a new file git
does not track yet. A change the same command makes before it commits is not seen.

A `git commit` that ends a merge (after a conflict, or after `git merge --no-commit`) has two
parents or more, and is judged on what differs from every one of them. A message the other branch
brought in is that branch's change, judged where it was committed, so it is not judged again. A
message reworded while the merge is ended is in neither parent's printed file and is judged like
any other, and so are words no parent holds that come from joining two branches. "The last
commit" in the tables below means every parent for such a commit: a file is a changed file only
where it differs from each of them, a mark or a declaration is added or taken away only where no
parent or every parent held it. Two rows go parent by parent instead, so two listed files that
each differ from only one parent count in both. `no-listed-file-changed` is recorded, and the
print not run, only where the commit differs from some one parent in no listed file, neither of
the two files and no file naming a posting method. `words-changed-no-listed-file` is recorded
only where it differs from some one parent that holds a printed file in no listed file. A file
that is a test by the push gates' own rule (`is_test` in
`hooks/lib/source-class.sh`, which the guard asks and keeps no copy of) is never judged as a
sender, and neither is a document or a fixtures folder. What it records as something it would have
held:

| Recorded | What happened | What clears it |
|---|---|---|
| `skill-not-loaded` | an edit to a listed file, or to one naming a posting method, with this skill not loaded | load this skill before the edit |
| `fails-checker` | a message that changed fails the standard | reword it until the checker passes |
| `waiting-still-fails` | a waiting message changed and still fails, recorded with the conversion issue | bring a message you change up to the standard in the same change |
| `waiting-mark-kept` | a waiting message changed and now passes, and still carries the mark | take `"waiting"` off it |
| `waiting-mark-added` | a message carries the mark and the last commit's printed file did not hold it as waiting, with its words changed or not and whatever the checker says of it. The commit that first adds the printed file records nothing for a marked message | take the mark off and reword the message |
| `cannot-be-judged` | a message that changed gives the checker nothing it can judge, recorded with why: `kind` (its kind is none of alert, recovery, reminder, digest, request), `mrkdwn-off` (its payload sets `"mrkdwn": false`), `part-unread` (its blocks or attachments hold a part the reading does not know, such as a table block, an attachment's `actions`, or a `plain_text` object holding markup, or are not the shape Slack takes, such as `blocks` or `attachments` that is not a list, or a block that is not an object, whatever words the rest holds), `blocks-no-words` (its text or attachments hold words and its blocks, which Slack shows in place of the text, hold none), `no-words` (no text, and no words in its blocks or attachments), `names-refused` (it lists a name it does not show, or one that is only marks such as asterisks), `other` (the reading refused it for a reason this list does not name; none is known today) | give it a kind from the list; take `"mrkdwn": false` out; send `blocks` and `attachments` as lists of objects, and the part as a section, header, context, actions or rich text block, with markup as `mrkdwn`; put the words in the blocks or drop the blocks; send words; or list each name as the message shows it |
| `words-changed-no-listed-file` | a message is new or its words or names differ from the last commit's printed file, and no changed file is listed in `files`. Never the commit that first adds the printed file, and never a mark added with the words unchanged | add the file that words them to `files` |
| `print-failed`, `print-timed-out`, `print-unreadable` | the print command ended with an error, ran past its 60 seconds, or printed something that is not the format above or more than 8 MB (it is stopped as it passes that) | fix the print command |
| `sender-added-no-declaration` | a repository with no declaration gained a file that names a posting method (one git sees as moved is not a new one) | add the two files above |
| `declaration-unreadable` | the commit changes the declaration and it cannot be read | fix the declaration |
| `declaration-removed` | the commit takes away the declaration the last commit held, so nothing in the repository is judged after it | keep the declaration while any code there posts to Slack |

A print that failed is recorded as a print that failed, never as a failing message, and so is a
checker that could not run. Every other record holds nothing:

| Recorded | What happened | What clears it |
|---|---|---|
| `skill-loaded`, `judged` (each changed message as `passes`), `no-message-changed`, `sender-changed-no-declaration` | judged, and nothing to hold: the skill was loaded, each changed message passes, the print matches the last commit's printed file, or a repository with no declaration changed a file that already named a posting method | nothing to clear |
| `nothing-to-check`, `no-listed-file-changed` | nothing to judge, counted apart: no declaration and no changed file that names a posting method, or a declaration and no changed file that is listed, names a posting method or is one of the two files, so the print was not run | nothing to clear |
| `checker-not-run` | the checker could not be loaded or run on a changed message, or it refused the project's record (a line it cannot read, or an entry for a message the print no longer holds); a commit that held nothing and changed such a message is counted as not judged | run `check_alert.py` with the record: where it refuses a line, fix that line or take out the entry; where it does not run, run `claude-sync pull`, which installs the checker and the reading it uses |
| `transcript-unreadable` | at an edit, the session's or agent's own transcript could not be read, so whether the skill was loaded is not known | nothing in the repository clears it |
| `fence-failed` | the fence around the print could not be set up or shown to hold, so the print was not run | nothing in the repository clears it |
| `printed-unreadable`, `last-printed-unreadable` | the printed file in the folder, or the last commit's, is not the format above | write it again from the print command, and put back the `waiting` marks of the last commit whose file can be read |
| `record-unreadable` | the `record` the declaration names is not in the repository or is outside it, so no message was judged | name the record's real path in `record`, or leave `record` out where there is none |
| `declaration-unreadable`, holding nothing | the declaration cannot be read and the commit does not change it | fix the declaration |
| `changes-unread` | git could not list what the commit changes (a damaged index, for one, or a merge whose other parent is no commit in the repository) | repair the repository until `git status` works |
| `merge-unread` | whether the commit ends a merge could not be read: git's own folder was not found, or its `MERGE_HEAD` names no commit | end or abort the merge with git until `git status` reads cleanly |
| `folder-untold` | the folder the commit runs in is made as the line runs (a variable, a substitution) | name the folder in the command |
| `not-a-repository` | the folder the commit names is in no git repository | nothing to clear |
| `crashed`, `no-python`, `timed-out` | the guard's own failure: it raised, python3 is not on the path, or it ran past its own limit. The call goes through | nothing in the repository clears it |

The rows from `checker-not-run` to `not-a-repository` are counted apart as not judged, and the
last row as the guard's own failures. A judged commit also
records `stale`: whether the printed file in the folder differs from what the print command
printed, or is not there. It holds nothing; to clear it, print again, put back the `waiting` marks
as above and commit the result. A commit's record also says how many parents it has (`parents`: 2
or more ends a merge) and what else was under way (`during`: `rebase`, `am`, `cherry-pick`,
`revert` or `squash`). A commit made with one of those five under way has one parent and is
judged against it, so what a picked, replayed or squashed commit brings in is counted as that
commit's own change, and the counts say how many such commits there were. The one such commit
with more is a merge that `git rebase --rebase-merges` stopped on: it has two parents or more and
is judged as a merge, against every parent. The log keeps the repository's folder name, the
message's key, the rules it failed and the outcome.
It keeps no word of any message, no path and no command.

Read the counts with `python3 tools/count-slack-edits.py` from a checkout of claude-config. It
reads `~/.claude/state/slack-message-gate/` and changes nothing. That folder is on one Mac and is
not synced, so for both MacBooks copy the other Mac's folder over and name both.

## Around the message

- **The project's CLAUDE.md** records the bot and channel, which alerts are urgent, the one person
  an urgent alert mentions in place of `<!here>` when there is one, and any alert that keeps its
  own layout, named with the date it was approved. An alert recorded there is left exactly as it
  posts. Asked who an urgent alert mentions, Dan answered "@here" (2026-11-17).
- **The project's tests** run the checker over every message the code can render. CI has no
  Claude config folder, so the project keeps its own copy of `check_alert.py`, with a test that
  runs where this one exists and fails when the two differ (Dan, 2026-11-17).
- **The route has to render formatting.** Read one posted message in Slack. If the asterisks and
  angle brackets show as typed, which is what a workflow builder variable does, move the alert to
  an app webhook.
- **A monitor in a vendor's tool** is drawn by the vendor. Write its name as a first line and its
  description as slot 2.
- **Rewriting a repo's existing alerts** is one issue per repo, and the change merges when its
  checks and the lessons review pass, with nothing brought back to Dan to approve. His words,
  2026-11-17: "This shouldn't require my approval on them at all. it should literally just go
  through in every repo (separate issues for each repo) and update all alerts without me".
