# Bigger is better: the result

Part of [SKILL.md](SKILL.md), its section of the same name. A section this text names, or calls
above or below, is found under its heading there.

1. Measure what the bigger version promised, the way its offer said it would be measured. Then call
   `mcp__bigger-is-better__result` with `offer`, the id of the offer the job was claimed under,
   `path`, the absolute path of a file or folder in the job's repository, `label`, `measured`, one
   sentence Dan reads beside the promise, `basis`, how it was measured, and what the guard judges
   it from:
   - Where the promise has a number: `number`, what you measured, in the promise's unit. A result
     that leaves it out is refused.
   - Where the promise is words alone: `parts`, the promise split into its parts. Each part holds
     `quote`, the words of the promise that part is, copied in the promise's own order, `mark`,
     which is `met` or `short`, and `evidence`, what you measured or read for that part and where
     (a test by its name, a count, a file). Together the quotes hold every word of the promise;
     only a, an, the, and, or, but may be left out between two parts. A result with no parts, or
     whose parts leave words of the promise out, is refused, and the refusal names the words.
     Mark a part `short` when it came in short or you cannot show it was met: the guard reads
     your marks and does not check the evidence, and the merge is let through on them.

   Only the main session calls it. `label` is one of:
   - `measured`: you measured it.
   - `estimated`: it is an estimate, and `basis` says what it rests on.
   - `after-ship`: it can only be measured once the job is live. Leave `measured`, `number` and
     `parts` out, say in `basis` what will be measured and where, and give `date`, the day it can
     be measured, as YYYY-MM-DD.
2. The guard reads the promise from the stored offer, never from your call, and shows Dan one line
   with the two side by side. A promise with a number is met or short by the number. A promise in
   words is met where every part is marked `met`: nothing is asked, the merge is not held for it,
   and Dan's line lists each part with its evidence, as your marks. It is short where any part is
   marked `short`.
3. A result short of the promise, and one the guard could not judge, is Dan's to answer, and he is
   asked only with your recommendation on the question. The tool shows you the question as it
   stands, with its id and the answers it offers. Load `mcp__bigger-is-better__recommend` with
   ToolSearch, then call it with `question`, that id, `why`, one short line of why, `recommend`,
   the answer you recommend, and, only after Dan typed at the question, `reply`, one line that
   answers what he typed. Write the why from the facts the question shows him, and keep it and the
   reply short: each shares one row of the dialog, and the tool refuses one that would be cut and
   says how many characters fit. Under his standing answer (2026-12-22) the tool records the
   answer you recommend, shows him a line and tells you what follows: do that, and list it under
   "Decided for you". Where he typed at the question, or there is no standing answer, it hands back
   the question in the guard's own words: call AskUserQuestion with exactly that input and nothing
   beside it.
   - A result short by its number, or by a part, is one question, and for a part it names the
     parts marked short with their evidence. Before the job ships he chooses between keeping
     building until it meets the promise, shipping it as it is, and shipping what he asked for
     instead. Keeping building means building toward the promise and recording a new result with
     the same tool.
   - A result the guard could not judge is two. That is a result an earlier version of the guard
     recorded with no number or no parts, or one whose promise holds no word a part could quote.
     First he is asked only whether it met what it promised. Yes settles it. Partly or no records
     his judgment, and the guard owes him the second question at once, what happens to it, which
     takes a recommendation of its own.
   - When he types in place of choosing, nothing is recorded as his answer. His words are kept
     with the question on this Mac only. Call the recommend tool again with a `reply` to them, and
     ask again: the dialog then opens with what he typed and your reply.
   - A recommendation stands once the question has been asked with it: the tool takes another
     only after he types at it.
4. The guard holds a merge this session runs for the job while no result is recorded, while a short
   result or one it could not judge waits on his answer, at either of its two questions, and after
   he chose to keep building. Where it cannot read or word the question a result waits on, it holds the merge
   and says so, and never lets it through. It also holds a
   merge whose pull request deletes a file whose exact path the picked version did not list under
   `removesPaths`, and shows you that question: delete the files, or put them back. It is asked
   as step 3 says, only with your recommendation on it, and what he types at it is answered with
   a `reply` the same way. Where the guard cannot keep, read or word that question, the merge
   stays held and the refusal says so. After "Put it back", restore the files on the branch,
   then send the merge again. A file of
   the same name in another folder is another file, and a sentence of what the version removes
   lists none. So when you make an offer, list every file its bigger version deletes, by its path
   from the root of the repository, under `removesPaths`. An offer Dan answered before offers
   carried that list has none, so every file its pull request deletes is asked about. A held merge
   is no failure: do what the refusal says, then send the same merge again. The guard
   also holds a merge where it cannot read a record it keeps of the job: its result, its offer
   where the pull request deletes a file, the pass of its branch, or the jobs claimed under an
   offer. The refusal names the record and what clears it: recording the result again, claiming
   the work again under an offer Dan picked, or pulling the config and starting a new session.
   A merge the guard cannot place it looks for another way, and holds only where it still cannot
   tell which pull request it is: a merge naming no pull request on a branch with no one open
   pull request, a command it cannot read (its program or its pull request named by a variable,
   a script fed to a shell), or a merge from a folder it could not follow. That refusal names
   what it could not read and the one step past it: name the pull request by its number, write
   out in plain words what the command runs, or run it from a folder written out. Take that
   step. The same command sent again unchanged is held again. Where a merge is sent from makes
   no difference to whether it is judged: one sent from a folder in no checkout, and one that
   names another repository than its folder's, is judged in the repository it is of, as the
   same merge sent from that repository's checkout is. Nor does the route: a merge sent through
   GitHub's API (gh api, to a pull request's merge address) is judged as gh pr merge with that
   pull request's number is, and one sent as a GraphQL document, which names no pull request by
   number, is held where it may be a job's, with the step of sending it as gh pr merge with the
   number. A merge of one branch into another through the API is held only where the branch it
   merges in has an open pull request whose own merge would be held, and the refusal names
   that pull request: merge it instead. Where the command does not write that branch out (its
   head is filled in by the shell, or sent from a file or as a body), the guard cannot tell
   which branch it is, so the merge is held wherever an open pull request could be a job's:
   send it again with the branch written out (-f head=<branch>), and it is judged by that
   branch. A gh command whose word for what it does is
   filled in by the shell (a variable where pr or merge would stand) is held wherever the merge
   of the pull request it names would be, and the refusal says the guard cannot tell whether it
   is a merge: where it merges nothing, send it again with that word written out. A merge
   naming a pull request
   that GitHub did not give the guard (an error, a time out) is held too: send the same merge
   again, and where the same reason comes back, tell Dan what GitHub said. The guard also holds
   a merge of a pull request under no pass (none on its branch or an issue it closes) while this
   session holds a bigger pick of Dan's that no claim, cover or dispatch names, since the result
   tool would refuse a result for that pick. The refusal names each such offer. Where the pull
   request is that job, claim it under the offer as "Before the first change" says (a claim
   with a file in the branch's checkout, or, where the checkout is gone, a cover with the issue
   it closes): the merge is then held for its result. Where it is another job, put that job's
   own pass on record the same way, under the offer Dan picked for it or as an exemption. Never
   claim a pick for a pull request that is not its job. A dispatched agent held this way hands
   back.
5. A result recorded as `after-ship` is listed to Dan at each session start in that repository once
   its day has passed, and so is a bigger pick whose pull request merged with no result. Measure it
   then and record it with the same tool. A shortfall found after shipping is his to answer too,
   asked the same way: close the gap, keep it as shipped, or roll it back. Closing the gap and
   rolling it back are then each a new job with an offer of its own. When he chooses to roll it back, change nothing yet: work out what
   rolling it back takes, make its offer, ask him, and build the version he picks. The guard also
   looks for a bigger pick merged with no result while the session runs, after a command, whichever way it merged (a
   script, an alias, GitHub's API, the website), and says it in the session once it finds one.

The guard also writes down the size of each merged pull request beside the size the version Dan
picked stated, for a job picked as asked or built while he was away too. It holds nothing for
size: that bar only logs until merges have been sized for two weeks and the count is taken again
(#5847). It writes the size once a reading of its own finds the pull request merged, and tries
again at the next reading where the size could not be written. One still open when its merge
command returns is read again for a day, while the session that ran the command is still
running. A merge those readings never find, one that finishes after that session has ended
(#5860), and the oldest of more than 20 waiting in one session are not sized.
