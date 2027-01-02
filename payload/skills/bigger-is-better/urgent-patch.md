# Bigger is better: an urgent patch

Part of [SKILL.md](SKILL.md), its section of the same name. A section this text names, or calls
above or below, is found under its heading there. How a question gets your recommendation is step 3
of [result.md](result.md), and the items of "While Dan is away" are in [while-away.md](while-away.md).

1. Load `mcp__bigger-is-better__urgent` with ToolSearch, then call it with `broken`, one sentence saying what is broken and for
   whom, and `path`, the absolute path of a file or folder the patch is about to change. The guard
   first puts on record that the deeper fix is owed to Dan, then passes the patch, and shows him a
   line with your sentence. Only the main session calls it. On a branch already being built under
   his pick it is refused: carry on under the pick.
2. Patch what is broken and no more, and ship it.
3. Leave the deeper fix to the guard. It does not take your word that the patch is live. It asks
   once it has seen the patch merge (the merge command run in this session, or GitHub listing the
   branch's pull request as merged) or the is it live card for that pull request say live. At that
   turn's end it stops you with the question to ask, in its own words. It is asked once you have
   recommended an answer, and the hold says how: then call AskUserQuestion with exactly the input
   handed back and nothing beside it.
4. Dan chooses between leaving it at the patch and building the deeper fix. The deeper fix is a new
   job: work out the fix, make the offer for it with `mcp__bigger-is-better__offer`, and ask him.

A patch with no pull request never comes due by itself. One whose checkout has no GitHub remote,
which the guard tells Dan once, comes due only from a merge the guard sees itself (the declaring
checkout's, or the branch an agent built the patch on). The guard lists each to Dan at every session start
in that repository. When he asks to settle one, call AskUserQuestion with
`metadata` set to `{"source": "bigger-is-better-owed:"}`: the guard refuses that call and hands
back each question that waits. A deeper fix or on return question is asked once you have
recommended an answer, so one still waiting on your recommendation comes with the call that gives
it, and is asked with the input that call hands back; any other comes with the call that asks it.
Where the call that gives your recommendation says his standing answer took the question, it
hands back no input and nothing is asked (#5958, item 5 of "While Dan is away").
