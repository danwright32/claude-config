# Bigger is better: an exempt pairing

Part of [SKILL.md](SKILL.md), its section of the same name. A section this text names, or calls
above or below, is found under its heading there. Step 3 of "The result" is in
[result.md](result.md): read it before you ask Dan about a pairing.

- **Building a job of an exempt pairing.** In place of an offer, load
  `mcp__bigger-is-better__pairing` with ToolSearch, then call it with `kindOfWork`, `whatItIsFor` and `path`, the absolute path
  of a file or folder the job is about to change. Only the main session calls it. The guard checks
  the pairing against the list and shows Dan a line with the pairing, the day he decided and the
  issue. A pairing that is not on the list is refused: make the offer with
  `mcp__bigger-is-better__offer`. Where the branch is already being built under his pick, the call
  is refused too: carry on under the pick.
- **Asking Dan about a pairing.** Call the same tool with `kindOfWork`, `whatItIsFor` and `asking`
  in place of `path`. `asking` is `exempt`, for whether its jobs stop getting an offer, or
  `switch back`, for whether an exempt pairing gets its offer back. The tool shows you the
  question as it stands, with his picks for the pairing or the jobs it let through, its id and
  the answers it offers. He is asked only with your recommendation on it: give it as step 3 of
  "The result" says, with the tool that step names, then call AskUserQuestion with exactly the
  input it hands back and nothing beside it. What he types in place of choosing is answered
  with a reply, the same way. His answer comes back with
  what to do next. A yes is a pull request that changes the list, never a change of your own to
  the file on this Mac.
- **When to ask.** When Dan raises it, or when the review lists the pairing. Never ask to get a
  job past its offer.

The review prints what the guard has counted on this Mac, as tallies with no name beside them.
Run it with
`node --experimental-strip-types --no-warnings ~/.claude/hooks/lib/bigger-is-better-review.mjs`,
and add `--since` with a day as YYYY-MM-DD to count from that day on. It writes no file. It lists
every exempt pairing with how many jobs went through under it and the call that has Dan asked
again, and it lists a pairing for exemption only once it has 8 of his picks or more, some of them
between two versions, with at least half of those going to the version asked for. A pairing with
fewer picks prints as not yet measured, and one with 8 or more that falls short of that half is
not listed: do not ask him to exempt either because of the review.
