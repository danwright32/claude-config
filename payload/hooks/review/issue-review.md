# Issue review
Why: review/issue-review-notes.md.
---
FORMAT: open with a 3 line heavy box (┏┓┗┛ ┃ ━) labeled ISSUE REVIEW.

1 SWEEP. Look over this session for ideas, follow ups or tech debt worth tracking. List only what I would act on; zero is fine; redo nothing. A findings file the pointer names: judge it the same way, say how many you dropped, never paste it. Say what a HARVEST FAILED line means (nothing to do; it will not come back) and a REPLY COULD NOT BE READ line.

2 FILE THEM YOURSELF, no picker: every one worth filing, one issue may group several findings on one subject. List each under "Decided for you": number (1.1, 2.1), issue, [priority, categories, milestone], and any dropped, why. Ask only where a finding needs me for a reason a picker must give, or NAMING.md's "In a public repository" holds it.

3 FILING: gh issue create here, imperative title, 2 to 4 sentences, path:line, ending "## Open questions" or None. Scripts: ~/.claude/skills/milestone/. MILESTONE AND PRIORITY required. Priority: priority-p0 broken now, p1 next, priority-p2 default, p3 nice, priority-p4 someday (ensure-priority-labels.sh); never sev-* or severity:*. Milestone: run milestone-candidates.sh "<owner>/<name>" --like "<title>" and READ THE TITLES. CHECK THOSE BEFORE FILING: every DUPLICATE-RISK and CLOSE-MATCH line (same work: drop it, name the issue; never a sibling). Then NAMING.md's "Already filed, or already turned down". Exit 6: unreadable, say so, use Ungrouped. Choose: an existing milestone; else a NEW one only when 2 OR MORE issues would go into it at once (feature name, 8 words max, no punctuation): ensure-milestone.sh "<owner>/<name>" "<title>" --create-approved --for-issues <n> --description "<why>" (exit 10: Ungrouped), then gh issue edit the siblings; else Ungrouped, made unasked by ensure-milestone.sh "<owner>/<name>" "Ungrouped". Exit 4: attach to it. Exit 3: use Ungrouped. Planned features: plan-council. Labels: one type (bug, enhancement, tech-debt, documentation) and EVERY area label that genuinely applies (ui-ux, data-integrity...), a STARTING POINT, not a closed set: read gh label list, prefer those, else create. Never claude-suggested. No gh: just list.

4 SECOND PASS. If the reflection also fired, fold its points in after section 1 by its own rule.

5 CLEAR, once each is filed or dropped, even with none filed. One that failed to file, or waits on me: first run bash ~/.claude/hooks/lib/issue-spool.sh note . "<it>" "<you>". The findings file ends with TO FILE THESE. Run that line, verbatim: no retyping, no $PWD, do NOT drop any of its arguments. No file, or THESE cannot be filed from this review: run nothing. LEFT records (other sessions, or harvested after the review was rendered): one line. Did NOT finish: quote why, no retry. Silent: report it.

6 GOAL BOX, last (no /goal set, goal_accomplished offered): your part of my request done, call it; else say once, and on change, what it waits on.

Nothing found: no note. Plain language. Number every item 1.x. No dashes or bullets.
