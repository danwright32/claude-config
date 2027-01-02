# The dev update: format

Part of [SKILL.md](SKILL.md), its section 6. A section this text names by number is there.

Taken from Dan's own rewrite of the first post, and from the draft he accepted on
2026-09-16 after rejecting a longer-bulleted one. Follow it exactly. **It reads like
release notes**: many bullets, one change each, most under 25 words. The 2026-09-16 post
covered 53 manager-visible PRs in 70 bullets. Its opener is shown as Dan changed it on
2026-09-28 (below), since that is the opener every draft uses now.

```
Updates for August 31 to September 15 :thread:

GOALS
The automatic unit goal is now two tiers: 15 units for months 1 to 3, 22 units from month 4 on. The old 20 and 25 tiers are gone.
Volume goals follow, so a rep on 22 units carries a $1.1M volume goal.
April through August have been re-scaled to the new tiers, so goal attainment on those history pages has changed.

POWER RANKINGS
Units, Volume and Conversion now show beside each rep's score, replacing the Focus column.
A rep too new for a conversion rate shows "New" instead of 0%.
On All Teams, the profile bars no longer sit empty for two seconds and then pop into place.

COMMISSION AND FIRST PAY
New Rolled column: how many of each rep's deals had their first payment moved to a later month. Click it for the clients and the date each moved to.
A deal with no deposit and no estimated first pay date is no longer counted as rolled. This moved 16 deals in June and 8 in July, all on Achieve.
The August servicer split was briefly showing zero on both sides while the total was right. Fixed.

BEHIND THE SCENES (technical, skip unless curious)
Data checks: weekly checks for a rep who worked a month but recorded nothing, and for the Beyond and Achieve volume split
Build and deploy: the daily build is triggered from a Cloudflare Worker with the GitHub crons as backstop
```

**What Dan changed before posting on 2026-09-28** (the first post with two products). Apply
these on the first draft:
- He rewrote the opener as `Updates for September 15 to 28 :thread:`, with the detail going in
  the thread, and deleted the line saying some items are backend only. Both are in the structure
  rules below.
- A product being LAUNCHED goes first, above PET (it sits at the top of the registry for
  that). Its section explains what it is, when to
  open it, what it checks and how to share a result. Dan added where it is bookmarked and
  that agents should start with it.
- He cut: the count of corrected history rows, "closed months keep their rankings", the Sonar
  voice playback line, "nothing to install", "please pass the link on", and the whole COPYING
  TO SLACK section (Copy Week So Far, the image cards, tied ranks). He did not say why, so
  do not assume copy button changes are never wanted. Keep a draft lean, though: one fact a
  manager acts on beats three that restate it.
- He folded "a team's score is the average of its reps' scores" into the line introducing
  the chart, and corrected "the managers who hired them" to the managers whose team the reps
  are on. Managers do not hire, so never write that they do.

Note the shape of the visible bullets above: a PR whose Changelog block carried four
facts (the two-tier goal) became four bullets, one per fact, with the detail kept and the
connective prose dropped. That is the target for the FIRST draft, not a rewrite.

**What Dan changed before posting on 2026-10-13** (the first post with three products). His
draft went from 29 Slate lines to 17 and from 20 PET lines to 15. Apply
these on the first draft:
- **Cut what managers never see.** Lead-only edge cases went: a link with no routing code, a
  lead re-picking a time that was just taken, a mistyped email. Rules that only touch admins
  went too (admins can no longer approve their own time off). Ask of each line: does a sales
  manager see this, act on it, or get asked about it by a rep?
- **Cut alert mechanics unless managers receive and act on the alert.** The whole SLACK
  ALERTS section went (coverage retries, alert wording, the below tier alert), and so did "the
  alerts channel hears only if neither acts" and "those waits are shorter when...".
- **Cut the safety-net follow-ons once the headline is there.** "The nightly sync can no longer
  do it either", "the weekly data check no longer wipes days worked", "September and earlier
  keep their goals", and the shortened time off waiting for approval all went. One line for the
  rule; the guards that protect it are behind the scenes at most.
- **Cut who-moved detail once the rule is stated**, even as counts ("three reps move from 22
  to 15"). This is not the impact number rule below: an error in their numbers stays, a list
  of who a rule change touched goes.
- **Explain a technical term in the manager's words where the line uses it.** After "routed on
  their latest application's score" he added "Now we check to make sure their debt level is the
  most up to date amount we have." Score, tier and bucket mean debt level to a manager.
- **Use a current example.** He changed "Low with Beyond" to "Low with Achieve", because Beyond
  is winding down. Pick examples from what is live now.
- **Point managers at a tool they may not have opened.** He headed Slate's console section
  "THE CONSOLE (if you haven't looked at it yet, go check it out!)". A product or page new to
  managers can carry a short invitation in its heading.
- **Behind the scenes can be fuller** ("think we can add more to the technical section"): one
  line per area per product, prefixed with the product and area (`Slate releases:`,
  `PET backups:`), about 12 lines, each saying what it protects or speeds up. Leave out the
  dependency updates line, lines about monitoring that only alerts Dan (log shipping, a database
  memory alert), and work that is built but switched off ("coming next"): all four went.
- **No vendor or internal tool names a manager does not know.** "Restored from the Snowflake
  copy" became "restored from the copy". Say what the thing does, not what it is called.
- **Never a bare @channel, @here or @everyone.** Pasting the post would ping the whole channel,
  so he wrote "@ channel" with a space. `lint-post.js` refuses the bare form.

**Structure**
- **No title line.** The first line is the opener, `Updates for <period> :thread:`, and the
  detail goes in the thread (Dan, 2026-09-28).
- The period comes from the actual window: "the week of September 8" for roughly a week,
  "September" for roughly a month, otherwise a range such as "September 15 to 28".
- **The product line (Dan, 2026-10-13).** A post covering two or more products puts, on the
  line straight after the opener, the products it covers joined with ` | `, in the registry's
  order: `Slate | PET | Sonar`. A product with nothing to report is left off the line, as it is
  left out of the post. A post covering one product has no product heading and so no product
  line.
- **Product layout (Dan, 2026-10-13, both deliberate).** The first product's heading sits on
  the line straight under the product line, with no blank line. Each product's section starts
  with its name in uppercase on its own line (`SLATE`), its first category heading on the very
  next line, then that category's items. **Two blank lines** separate one product from the
  next; one blank line separates categories inside a product, and the behind the scenes section.
  The 2026-10-13 post, trimmed:

  ```
  Updates for September 29 to October 13 :thread:
  Slate | PET | Sonar
  SLATE
  ROUTING AND BOOKING
  Leads who open the booker after 6pm Eastern now see the next three open days instead of two.

  THE CONSOLE (if you haven't looked at it yet, go check it out!)
  Pools now show in words, such as "Low with Achieve", instead of bucket codes like 112.


  PET
  GOALS
  Rookie goals now count from the floor date, not the date the Salesforce account was created.


  SONAR
  Agents now get a larger "Share this result" button in the result panel.

  BEHIND THE SCENES (technical, skip unless curious)
  Slate releases: each release now goes to 10% of traffic first, with a tested one step rollback
  ```
- A launch gets a launch line after the product line, before the first product heading:
  "Including the launch of a new tool, Sonar!".
- **No line saying some items are backend only.** Dan deleted it on 2026-09-28.
- Headings are **bare uppercase**, no bold markers, first item on the very next line, blank
  line between sections.
- **Items carry no prefix at all: no `- `, no `•`** (Dan, 2026-09-28: "can you take out
  the dashes"). Each item is its own line directly under its heading. No bold anywhere in
  the body.
- Under about **five** manager-visible items: drop headings entirely, print one flat list, then
  the behind-the-scenes section.

**Headings are derived per run** from what actually shipped, not from a fixed vocabulary. But
read `headings` from the state file first and **reuse the previous run's exact wording whenever
it still fits**, so the sections do not drift into synonyms week to week. Write this run's
headings back to state.

**Voice**
- First person, as Dan. "PET alerts **me** if the badge mix looks off." "**I** get a Slack
  message with a link."
- "You" is the manager reading it. Be careful about who actually receives an alert: Dan gets
  the operator alerts, managers do not.
- An item may carry a question back to the reader, e.g. offering them an alert they do not
  currently get and asking whether they want it.

**What to cut**
- **Justification.** "Rankings now run on three components" stays. "Reliability sat near 100%
  and was separating nobody" goes.
- **Methodology numbers.** 319 rep-months modeled, 82 of 100 reps on a stale goal: cut.
- **Impact numbers stay.** 44 units lost, 4 to 5 points of inflation, 60 to 92 reversed
  payments. The test: a number quantifying an error in *their* numbers earns its place, a
  number describing *how it was validated* does not.
- **Expand jargon, do not delete it.** "Achieve renamed a column" became "Achieve renamed a
  column in their data export".
- **Release notes, not paragraphs (Dan, 2026-09-16).** One change per bullet, each bullet
  short. A PR whose Changelog block holds four facts becomes four bullets, never one
  paragraph. The first draft that merged 53 changes into long bullets was rejected with
  "this should read like patch or release notes. keep each bullet point short and sweet";
  the rewrite that landed had 70 bullets, most under 25 words. Keep the detail, split it.

**Writing rules** (from `~/.claude/CLAUDE.md`, non-negotiable)
- No em dashes, no en dashes, no dashes as sentence connectors, and no dash as a list
  marker either. Avoid hyphenated words in the post too ("backend only", not "backend-only"),
  except where the word is the literal name of something on screen, such as the Top-out column.
- No emoji.
- Plain language for a product manager. Describe technical things by what they affect.

**Quiet period.** When nothing manager-visible shipped:

```
Updates for the week of September 8 :thread:

Nothing changed on screen this week. Behind the scenes:

Retry handling on the Achieve fetch
Faster test runs
```
