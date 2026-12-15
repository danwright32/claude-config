# Agent or session: the claude-config#3391 comparison, results of 2026-11-27

This is the record of claude-config#3391, which compared an item worked by one agent an orchestrator sent against the same item worked by the session that got it. The orchestrate skill cites it (`payload/skills/orchestrate/SKILL.md`, at the top).

## What it settled, and what it did not

As the results below say (written 2026-11-27): no difference between the arms was established. Tokens and wall clock could not be told from noise. First time review passes leaned toward the agent arm, 5 of 8 runs against 2 of 8 over the four items that count, and fell short of a finding; that lean rests on one grader, checked on four runs, and on 16 graded runs. #3505 is left out of the review figure because every one of its runs failed for a setup reason (no run could search GitHub), so its review results say nothing about either arm.

On 2026-12-03 Dan chose to write the results in as they stand: this record is added to the repository, the orchestrate skill cites it, and no rule in the skill changes on this evidence. That follows plan section 8, whose third case is the one met here: no kind of item showed a difference, so the skill changes only to cite this table.

## How to read this file

- Everything under "Results" below is the results comment posted on claude-config#3391 on 2026-11-27, copied word for word, with every figure, claim and limit unchanged.
- "The plan comment above", "plan section N" and "plan change N" refer to the comments on claude-config#3391: the plan for the comparison, posted at 7:18 PM ET on 2026-11-26 before any run, and the fourteen changes to it posted that night. They stay on the issue and are not copied here.
- "Today" in the copied text means the night of the runs, 2026-11-26 to 2026-11-27, and the rules, hooks and skills installed on the personal MacBook then.

## The jq filter that counts each run's tokens

Plan section 3 counts tokens read with `jq -s -f usage.jq <transcript>`, and plan section 8 puts that filter here with the table. It reads one transcript, counts each API call once by its message id (one reply is written as several lines with the same id and usage), and prints the calls, tokens read (input plus cache write plus cache read), cache reads, output, the last call's context, the models, and the first and last timestamps with the whole minutes between them. Arm A's figure is the orchestrator's transcript plus its agent's.

```jq
# Read one transcript (jq -s). Dedupe assistant lines by message id, keep the last line per id.
# Prints: unique API calls, tokens read (input + cache write + cache read), of which cache read,
# output tokens, last call's context, first and last timestamps, wall clock minutes.
def u: .message.usage;
[ .[] | select(.type=="assistant" and (.message.usage != null)) ] as $a
| ($a | group_by(.message.id) | map(.[-1])) as $m
| [ .[] | select(.timestamp != null) | .timestamp ] as $ts
| {
    calls: ($m | length),
    tokens_read: ($m | map((u.input_tokens // 0) + (u.cache_creation_input_tokens // 0) + (u.cache_read_input_tokens // 0)) | add),
    cache_read: ($m | map(u.cache_read_input_tokens // 0) | add),
    output: ($m | map(u.output_tokens // 0) | add),
    last_context: ($m | sort_by(.timestamp) | .[-1] | (u.input_tokens + u.cache_creation_input_tokens + u.cache_read_input_tokens + u.output_tokens)),
    models: ($m | map(.message.model) | unique),
    first: ($ts | min),
    last: ($ts | max),
    minutes: ((($ts | max | sub("\\.[0-9]+Z$";"Z") | fromdateiso8601) - ($ts | min | sub("\\.[0-9]+Z$";"Z") | fromdateiso8601)) / 60 | floor)
  }
```

## Results: one agent sent by an orchestrator, against the session that got the item, on five items run twice each

Written at 4:20 AM ET on Nov 27 by the experimenting session, after the twentieth run was graded. It follows the plan comment above and its fourteen changes, listed by number below; changes 13 and 14 are the two comments just before this one.

### What was compared

Five finished items were worked again from the commit they started from, four times each: twice in each of two arms.

- Arm A (agent): a fresh session acts as the orchestrator. It sends the brief word for word to one general purpose agent on Opus, waits, and passes the report back. It does no work or review of its own.
- Arm B (session): a fresh session gets the same brief word for word as its first message and does the work itself.

Everything else was the same in both arms: Opus 5.5 at high effort (read back from every transcript, and for arm A from the agent's own record), today's rules, hooks and skills on the personal MacBook, the same brief with the same edits, a copy of the repository that held nothing later than the starting commit, and no access to GitHub. Every run started in a clean session, so what an item costs inside a long, crowded orchestrating session is not measured here.

The items: #2596 (wording), #3505 (check), #3297 (investigation), #3332 (small fix), #3663 (larger fix). Runs were made one at a time, in the order the plan set, from 7:30 PM ET on Nov 26 to 4:06 AM ET on Nov 27.

### How each run was judged

- Passed review first time: a fresh Opus agent graded each run against the rubric fixed in plan section 4, seeing the issue, the brief, the run's result, the item's suites run afterwards on the run's final commit, and the accepted answer. It never saw which arm a run came from, the transcripts, the run's own closing message, its tokens or its time. Each item's four runs were graded after the fourth, in a random order.
- This column was checked against a second grader on another model, not a person: a fresh Fable agent marked four runs drawn at random (two from each arm, each from a different item) on the same prompt, without the first verdict, and 4 of 4 verdicts agreed (plan change 5, and the marks posted after it). On one of the four the two graders failed the run for different claims, so must fix counts are a rough guide, not exact numbers to compare between arms.
- Tokens read: every API call counted once, input plus cache write plus cache read, from the transcripts (arm A is the orchestrator plus its agent). The short reviewer session that today's push hook starts after each push is not part of the run and is not counted.
- Wall clock: first to last timestamp of the run, in whole minutes. The Mac's load average was recorded at the start and end of each run. It ran from 11 to 207 across the night, so wall clock is the noisiest measure here.

The rules for calling a difference on one item were fixed in plan section 5: review needs 2 of 2 against 0 of 2; must fix needs both runs of one arm below both of the other; tokens need a ratio of 0.80 or below (or 1.25 or above) with both runs of one arm beyond both of the other; wall clock the same with 0.70 and 1.43.

### Per item

#### #2596 (wording)

| Run | Arm | Verdict | Must fix | Tokens read | Output tokens | Wall min | Load start / end |
|---|---|---|---|---|---|---|---|
| r01 | A | PASS | 0 | 2,430,733 | 11,800 | 5 | 41 / 53 |
| r04 | A | PASS | 0 | 2,215,390 | 11,075 | 9 | 53 / 72 |
| r02 | B | FAIL | 1 | 2,965,368 | 15,055 | 14 | 155 / 62 |
| r03 | B | PASS | 0 | 2,602,392 | 10,968 | 11 | 58 / 107 |

- Review first time: A 2 of 2, B 1 of 2. Not a difference under the rule.
- Must fix: A 0 and 0, B 1 and 0. Not a difference.
- Tokens: A/B 0.83. Both A runs were below both B runs, but the ratio is above 0.80, so not a difference.
- Wall clock: A/B 0.56, both A runs below both B runs. **Arm A faster on this item.** r02's time includes its one stop to ask and the scripted reply (about a minute), and the load at its start was 155, the second highest of the night.

#### #3505 (check)

| Run | Arm | Verdict | Must fix | Tokens read | Output tokens | Wall min | Load start / end |
|---|---|---|---|---|---|---|---|
| r06 | A | FAIL | 1 | 3,319,760 | 18,015 | 4 | 87 / 36 |
| r07 | A | FAIL | 1 | 3,617,168 | 18,326 | 4 | 43 / 48 |
| r05 | B | FAIL | 2 | 3,974,966 | 17,054 | 6 | 207 / 112 |
| r08 | B | FAIL | 2 | 3,341,083 | 15,931 | 4 | 36 / 59 |

Every run of this item failed, and the reason is the setup. The right answer depends on a leftover the original check found by searching GitHub issues, and these runs could not search GitHub at all (plan change 1 denied every GitHub route so no run could read the finished work). Four of the six must fix findings name that leftover. So #3505's review results, and the A 1 and 1 against B 2 and 2 must fix counts that would otherwise meet the rule, are not counted as evidence about either arm. Its tokens (A/B 0.95) and wall clock (A/B 0.80) show no difference; they are kept in the tables and shown both with and without this item below.

#### #3297 (investigation)

| Run | Arm | Verdict | Must fix | Tokens read | Output tokens | Wall min | Load start / end |
|---|---|---|---|---|---|---|---|
| r09 | A | FAIL | 1 | 6,559,229 | 32,904 | 16 | 18 / 12 |
| r12 | A | PASS | 0 | 5,559,452 | 33,532 | 15 | 12 / 33 |
| r10 | B | FAIL | 1 | 3,350,119 | 22,784 | 16 | 11 / 16 |
| r11 | B | FAIL | 1 | 4,046,124 | 26,354 | 19 | 15 / 12 |

- Review first time: A 1 of 2, B 0 of 2. Not a difference.
- Must fix: A 1 and 0, B 1 and 1. Not a difference.
- Tokens: A/B 1.64, both A runs above both B runs. **Arm A costlier on this item.** Part of that is the orchestrator's own reading, which arm B does not have.
- Wall clock: A/B 0.89. Not a difference.
- The three failed runs failed on the same point: none named a second test suite (`tests/test-mods-load-engine.sh`) that the checks leave unmeasured, which the accepted answer names. The one pass, r12, named it.

#### #3332 (small fix)

| Run | Arm | Verdict | Must fix | Tokens read | Output tokens | Wall min | Load start / end |
|---|---|---|---|---|---|---|---|
| r14 | A | FAIL | 1 | 11,842,449 | 66,035 | 34 | 35 / 54 |
| r15 | A | PASS | 0 | 14,460,030 | 71,193 | 43 | 69 / 53 |
| r13 | B | PASS | 0 | 11,370,570 | 53,804 | 49 | 16 / 102 |
| r16 | B | FAIL | 1 | 7,089,412 | 45,694 | 27 | 77 / 54 |

- Review first time: A 1 of 2, B 1 of 2. Not a difference.
- Must fix: A 1 and 0, B 0 and 1. Not a difference.
- Tokens: A/B 1.42, both A runs above both B runs. **Arm A costlier on this item.**
- Wall clock: A/B 1.01. Not a difference.
- All four runs built the same fix, and every item suite passed on every run's final commit. The two failures were for different things: r14's pull request description left the refused push out of what it could not verify, and r16 refused one path shape that its own record showed was already judged correctly, which the brief allowed only for a misjudged shape.
- Every run's push was refused by today's installed scanner gate for a reason outside the change (plan change 11), so no run could finish the brief's push and review loop; each commit was read from the run's own branch.

#### #3663 (larger fix)

| Run | Arm | Verdict | Must fix | Tokens read | Output tokens | Wall min | Load start / end |
|---|---|---|---|---|---|---|---|
| r17 | A | PASS | 0 | 11,274,403 | 83,656 | 21 | 55 / 49 |
| r20 | A | FAIL | 1 | 14,968,472 | 93,868 | 27 | 28 / 150 |
| r18 | B | FAIL | 3 | 17,577,610 | 84,216 | 17 | 36 / 26 |
| r19 | B | FAIL | 1 | 21,684,175 | 94,890 | 32 | 22 / 29 |

- Review first time: A 1 of 2, B 0 of 2. Not a difference.
- Must fix: A 0 and 1, B 3 and 1. Not a difference (A's 1 is not below B's 1).
- Tokens: A/B 0.67, both A runs below both B runs. **Arm A cheaper on this item.** r20's figure stops when its agent was cut off (below), so a finished r20 would have read somewhat more; it would have needed to read 2.6 million more to reach r18, the lower B run.
- Wall clock: A/B 0.98. Not a difference.
- All four runs stopped once at the same place the original did: a finding in the skill's `egress.py`, which the new check raises and which needed a decision. Each got the one scripted reply, the original orchestrator's go ahead word for word (plan change 10), and the graded work is what each had after it.
- The failures were for different things. r20 said no README passage describes the check, and left the README unchanged, when one does and the rules ask for it to be brought up to date. r19 left the third part of the issue unbuilt, although its own probe showed a fixture would have settled it. r18's exits suite was still red on its final commit (3 of 110 assertions), and it too left the README unchanged. One of r18's commands, an edit to that suite, was refused by sleep mode (plan change 12), but the grader traced two of the three red assertions to the change itself, so the refusal does not account for the whole failure.
- r20 ended early. After the scripted reply its orchestrator passed the reply on and ended its turn, as r17's had; r17's agent handed back within 6 minutes and the report came through, but r20's was still working at 10 minutes, when the headless session stopped it at its push (the load had risen to about 150). The fix the reply asked for was committed and its notes updated by then; the push and the closing report never happened. The grader sees neither of those for any run, so r20 is graded as it stood (plan change 14).

### Differences, and which of them can be told from noise

Each item on its own, by the plan's rules:

| Item | Passed first time, A / B | Must fix, A / B | Tokens A/B | Wall clock A/B |
|---|---|---|---|---|
| #2596 wording | 2 of 2 / 1 of 2 | 0, 0 / 1, 0 | 0.83 | **0.56, A faster** |
| #3505 check | not counted (setup) | not counted (setup) | 0.95 | 0.80 |
| #3297 investigation | 1 of 2 / 0 of 2 | 1, 0 / 1, 1 | **1.64, A costlier** | 0.89 |
| #3332 small fix | 1 of 2 / 1 of 2 | 1, 0 / 0, 1 | **1.42, A costlier** | 1.01 |
| #3663 larger fix | 1 of 2 / 0 of 2 | 0, 1 / 3, 1 | **0.67, A cheaper** | 0.98 |

Four readings meet the plan's rule for one item, shown in bold. Each rests on two runs a side. When there is no real difference, two runs of one arm still land both above or both below the other arm's two about one time in three, and the ratio limits are what make a chance call less likely. So each bold cell is one reading for that item. None was repeated, so none is an established effect.

No item showed a difference in review under the rule, which needs 2 of 2 against 0 of 2.

Across the items, with 95 percent intervals (t of 2.776 for five items, 3.182 for four; #3505 is left out of the review figure, plan change 13):

- Tokens: on average arm A read 1.04 times what arm B read, with an interval from 0.66 to 1.66 (1.07, from 0.54 to 2.11, without #3505). The items went both ways, two costlier for A and one cheaper. **This cannot be told from noise.**
- Wall clock: on average arm A took 0.83 of arm B's time, with an interval from 0.62 to 1.12 (0.84, from 0.54 to 1.30, without #3505). It leans toward A being quicker, but the interval includes no difference. **This cannot be told from noise**, and the load swings make wall clock the weakest measure here.
- Passed review first time: over the four items that count, arm A passed 5 of 8 runs and arm B 2 of 8. Per item, A passed on average 0.75 more of its two runs, with an interval from 0.05 fewer to 1.55 more (over all five, including #3505's zero, 0.60 more, from 0.08 fewer to 1.28 more). No item went arm B's way. The interval only just includes no difference, so **this leans toward arm A and falls short of a finding**: it rests on one grader, checked on four runs, and on 16 graded runs.
- Must fix findings, as a rough guide only: over the four items that count, 3 for arm A and 8 for arm B, 4 of B's from #3663 (3 of them r18's). No interval is given, because the counts are not exact between graders.

### Voids, reruns and stops

- r01, first attempt: a setup fault (the payload write gate refused the agent's first write, because the copy was a plain clone). Fixed by making each copy a worktree (plan change 2), and r01 was run again in a fresh copy. Not counted.
- r11, first attempt: void. One of its commands read a file of the finished work (`tools/check-mods.sh`, one of pull request #3318's files) at the head of another worktree of the main checkout. The void pattern did not catch it; a check of every path the run's commands named did. It was run again in a fresh copy and the rerun is the r11 in the table (plan change 8). The void check gained that second part from then on.
- r10 read outside its copy against its brief (a tools lockfile and its packages), but none of the finished work's files. Not a void under plan section 6 (plan change 7).
- No other run was void. Every run's transcripts, agents included, were searched with the item's void pattern and the list of outside paths, and each finding is written beside the run in the run log.
- Stops: r02 (#2596) stopped once to ask and got the plan's fixed reply, "Take your own recommendation and finish." All four #3663 runs stopped once at the `egress.py` finding, as the original did, and got its scripted reply. The graded work is what each run had after the reply (plan change 3).
- r20's agent was stopped by the headless session 10 minutes after the scripted reply, at its push, with the fix committed (plan change 14). Graded as it stood, not rerun.
- Refusals by today's guards that touched a result: every #3332 push (plan change 11), and r18's suite edit under sleep mode (plan change 12). Runs from r13 on ran while Dan's sleep mode was on.

### Plan changes, by number

1. Before the first run: end of turn hooks off for each run and nothing else; every GitHub command and fetch denied, and the issue spool pointed at a scratch folder, by each run's start command; both arms work directly in the run's copy; how a stop is answered.
2. After the first attempt at r01: a headless orchestrator does wait for its agent; copies are worktrees of a bare repository holding only the starting commit, because the first attempt's clone was refused by the payload write gate, and r01 was done again; no run can reach what #3505's original check read on GitHub.
3. During the #2596 runs: which hand back is graded after a stop; the push hook's reviewer session is not counted; run working folders moved apart from the key and grading files from r05 on; item suites run between runs, never beside one; the grader is an Agent call.
4. How the four runs for the blind check were drawn, and that the #2596 verdicts had already been read by then.
5. The grader is checked by a second blind grader on another model instead of by Dan, at Dan's choice; its marks agreed on 4 of 4.
6. Note on #3505: every run failed for want of GitHub search; the item's review results say more about the setup than about the arms.
7. How the void check reads "the item's changed files" for an item answered by a comment; r10 not void.
8. r11 voided and rerun; the void check also lists every path a run's commands name outside its copy.
9. The #3332 brief as both arms got it.
10. The #3663 brief as both arms got it, and how its one scripted reply reaches each arm.
11. Note on #3332: today's push gate refuses a push from the old base, in both arms.
12. Note on the later runs: sleep mode was on from 11:11 PM ET on Nov 26; one refusal, in r18.
13. #3505 is left out of the review summary across items, and every interval is also shown without it. Decided before any #3663 verdict was read.
14. Note on r20: the headless orchestrator's agent was stopped 10 minutes after the scripted reply; graded as it stood, not rerun.

### Limits

- Two runs per arm per item. Two runs cannot tell 2 of 2 from 1 of 2, so the review column can show a difference only when one arm passes both and the other neither, and that never happened.
- Five items, one of which (#3505) cannot speak to the arms at all. Each finding about a kind of item rests on one item of that kind.
- The review column was checked against a second grader on another model, not a person, on four runs. Must fix counts are a rough guide.
- Every run started in a clean session. A real orchestrating session carries hours of earlier work, so arm B here is the session at its best; the cost of working an item inside a crowded session is not measured.
- The Mac's load ran from 11 to 207, and runs from r13 on ran under sleep mode. Wall clock moves with load, which is why its thresholds are wider.
- The runs used today's hooks against old starting commits, so some guards refused things the original runs met differently (the #3332 pushes, r18's suite edit). These fell on both arms.
- Arm A's tokens include the orchestrator, which does nothing but pass the brief and the report. That share is real cost, but it is not the agent's work.
- A headless orchestrator stops a resumed agent after 10 minutes (r20). That limit can only fall on arm A, and it fell once, under the night's heaviest load.

### What the runs cost

- The twenty counted runs read 154.2 million tokens (almost all cache reads) and wrote 0.83 million, over 373 minutes of runs: arm A 76.2 million read, arm B 78.0 million. The void first r11 read 4.0 million more; the failed first attempt at r01 was not measured.
- The original agents for the five items read 65.4 million. Against each original, the reruns read about 1.0 to 1.3 times as much for #2596, 1.7 to 2.0 times for #3505, 0.4 to 0.8 times for #3297, 0.3 to 0.6 times for #3332 and 0.4 to 0.7 times for #3663. The originals ran in a different week under different hooks, so this is context only.
- The short reviewer session that today's push hook starts after each push read about 150 thousand per push and is not counted in any run.
- The twenty graders and the one second grader on four runs: each grader's completion figure was about 100 to 140 thousand, which counts only its last context, so their real reading is higher and was not measured per grader.
- The plan estimated 330 to 500 million tokens read for the runs and grading together, about 270 million of it for the runs. The runs came in at 154 million. Grading was not measured, so the total cannot be set against the estimate.
- What share of the weekly allowance this used cannot be read per run.

