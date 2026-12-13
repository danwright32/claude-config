export default {
  "about": "The invented sample offer both settled designs of claude-config#4364 are drawn from. The round builders hold the same values as text; the build's preview renders its picker and its explainer page from these fields.",
  "header": "Two versions",
  "recommended": "bigger",
  "reason": "It makes the page as fast as it can go, at no new cost.",
  "asked": {
    "what": "Cache the slowest query.",
    "plan": "The page asks the database 38 separate questions every time it opens. This keeps all 38 and saves the answer to the slowest one for up to a minute, so most opens skip it.",
    "removes": [],
    "risk": "a stale figure for up to a minute",
    "riskLine": {"breaks": "A figure up to a minute old", "notices": "someone who just changed that record"},
    "recurringCost": "none",
    "gets": {"seconds": 3.7, "change": "10% faster"}
  },
  "bigger": {
    "what": "Replace the 38 queries with one.",
    "plan": "This replaces the 38 separate questions with one combined question that fetches everything at once, so the page waits on the database once instead of 38 times.",
    "removes": [],
    "risk": "the new query may get a figure wrong (checked against the old page)",
    "riskLine": {"breaks": "A wrong figure, if the check before shipping misses it", "notices": "whoever reads the report"},
    "recurringCost": "none",
    "gets": {"seconds": 0.6, "change": "85% faster"}
  },
  "now": {"seconds": 4.1},
  "page": {"title": "Two versions of making the report page faster", "date": "Friday, December 4, 2026"}
}
