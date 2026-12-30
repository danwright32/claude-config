# Lessons index: Security and privacy (generated, do not edit)

One SHORTENED line per lesson: the condition and the instruction, routinely dropping the
clause saying what the failure looks like. Read the whole entry before a rule decides
anything: `~/claude-config-sync/claude-sync lesson L174`, or the entry in ~/.claude/LESSONS.md,
which is NOT loaded into the session.

- L954. On a route anyone can call, key a duplicate or rate limit on the thing it protects, never on a header the caller picks: a new value escapes it.
- L1045. A diff a reviewer or gate judges is made with --text --no-ext-diff --no-textconv, or the repo decides what is shown.
- L942. Store every key, token or password in a hosting env store as its encrypted secret type; plain text is readable to anyone with dashboard access.
- L935. A trusted process must never delete, kill or excuse on the word of a file a less trusted one can write, since that file then decides for it.
- L923. Read a test switch's marker from somewhere the guarded caller cannot set, or any program reaching the guard turns on every test seam behind it.
- L956. Never start a tool holding a secret from inside an untrusted checkout, since npx and tools like it run a copy committed there instead of yours.
- L912. A CI job that runs pull request code holds no write permission; do the writes in a separate job that runs none of that code.
- L896. A record passed whole to a browser component ships every field to every visitor, so pass only the fields it reads.
- L895. A signature must cover every field the verifier reads to pick how to verify (key id, format), or a relabel turns altered into cannot be checked.
- L889. Upstream error text can repeat the refused value, so an alert quoting it posts the error kind and record id, never the raw text.
- L868. A key in a page address is read by every script on the page and by an in-app browser, so swap it for a cookie and redirect before rendering.
- L864. A shape filter must run on text in its output form, after every reshape, or the reshape rebuilds what it passed; test a second pass changes nothing.
- L858. An answer to an outside caller carries a fixed failure message and a trace id, never the thrown error's text, which names vendors, fields and data.
- L856. Key browser stored state by the signed in person as well as the record and clear it at sign out, or the next person sees it.
- L851. A proxy marking its own answers must strip that marker from every answer it forwards, or the service behind it can set it and speak as the proxy.
- L809. A log line quoting a value escapes the backslash and line breaks too, or caller text closes the field and forges fields or lines.
- L799. A CSP report's named source is the script running when the load fired, not who added it; never read it as proof your code requested it.
- L1026. A layout's access check does not guard its pages; every protected page checks access itself, with a test.
- L761. A pattern keeping a secret file out of git or a sync must also match its .bak, .orig and ~ copies.
- L18. Enforce authorization at the database layer, not only in application code.
- L19. Secret checks fail closed and compare constant-time through one shared verifier.
- L42. A control that exists to protect someone fails closed, not open.
- L397. A control made of a write that ARMS it and a read that ENFORCES it needs BOTH halves checked, or a failed arming leaves enforcement with nothing to do.
- L43. A platform's built in request authentication is not caller authentication when it accepts your public client key.
- L72. A gate's stored DEFAULT must be its OFF value, so that FORGETTING to set it produces the safe state rather than the live one.
- L75. When identifying WHO or WHAT an outward action targets fails, refuse the action; never fall back to a nearby candidate.
- L124. A platform's DEFAULT grant may already give away what you are about to grant
- L541. A REVOKE that is PRESENT can still be ineffective: revoking from PUBLIC does not remove a grant made DIRECTLY to a role.
- L503. An over-broad permission is invisible, because the code never attempts what it is not meant to do, while a missing one fails loudly on the first run
- L123. Declining to PROVISION someone is not declining to AUTHENTICATE them
- L137. A grant checked only where it is GRANTED is never re-checked for anyone holding a session, so removing someone takes nothing away from them.
- L222. A privacy guard that scans your REPOSITORY cannot see what a tool PRINTS, so any tool reading a live system puts real customer data into transcripts.
- L155. An issue written with REAL measured evidence is what the implementer copies into fixtures, so redact identities where the evidence is RECORDED.
- L268. A BULK query over a protected collection leaks the WHOLE collection in its ERROR message
- L360. A value redacted where an object is CONSTRUCTED is unredacted by any later step that ENRICHES it, so give the enriching function the same gate.
- L388. A search matching a field the viewer cannot READ hands its content back one guess at a time through the result count, without ever displaying it.
- L616. A product whose access is a fixed list of named users needs a maintainer identity from the first migration, excluded from the users' notifications.
- L630. An entitlement DERIVED from a downstream artifact, access from a team or a role from an assignment, is absent for precisely the NEWEST subject.
- L653. A redaction wired to a record's structured fields leaves every free text field untouched, and a diagnostic print of the payload lands in exactly those.
- L657. A wildcard read crossing into a different retention or trust domain makes every future column an automatic disclosure nobody reviewed.
- L658. On a managed runtime a diagnostic print is an EGRESS rather than local output
- L446. A redaction implemented by overriding how a type DESCRIBES itself is bypassed by every renderer that REFLECTS it, and a reference type does not help.
- L669. Lengthening an expiry, TTL or retention window silently removes the ceiling it was placing on every OTHER staleness that window happened to bound
- L697. A robots Disallow and a noindex header cancel out: a disallowed page is never fetched, so allow the crawl and serve noindex to keep it out of search.
- L702. A SQL allow list returning NULL for an unlisted kind makes `if not (x = any(allowed))` skip and permit everything, so give the CASE an else that raises.
- L738. Check untrusted input against a plain object with an own property test or a Map: a bracket lookup finds inherited `constructor`, which is truthy.
- L482. A privacy guard scoped to personal identity exempts everything else the dataset discloses, so define what makes it sensitive before scoping the guard.
- L484. Before a privacy sweep swaps a real name for an invented one, check whether code matches on or writes it; if so, exempt it instead.
- L489. A guard walking the WORKING TREE cannot see history, so a deleted secret stays readable while it reports clean: scan every reachable object.
- L498. An error path an unauthenticated caller can reach is volume they control, so decide who may trigger an error before deciding what it costs.
- L741. A shape-matching scrub cannot see percent-encoded data, so strip query strings and fragments from URLs before logging or alerting them.
- L752. Take personal data or a secret in the request body, never the address: platform request logs record full addresses before your code runs.
- L757. Escape person-edited text for its target format (Slack, HTML, email) at the one shared send point, never per call site.
- L758. Never give the browser a third party credential, even from your own route: every visitor and caller gets it; keep it on the server.
- L1022. An exception keyed on matched text that is constant (a key header) exempts every match; key it on location and whole value.
- L802. A lockfile fix reaches only resolved copies; a CDN-loaded or prebuilt bundled library keeps its own, so check the version the browser loads.
- L805. A fork PR runs its own workflow file, so no runs-on clause keeps it off a self-hosted runner: refuse public repos in its group, approve outsiders.
- L806. Write workflow logs and artifacts as if public: a repo made public exposes every past log, artifact and issue, which no history scan reads.
- L807. A scanner's canary proves it ran, not that its rules see your credential shapes; a pinned version ages, so plant one canary per shape you store.
- L824. Redaction keyed on a field's NAME misses a secret under any other name; redact by the value's source, and test with an unlisted name.
- L1037. A platform's log store keeps the request's address beside your lines, so read one stored record on the real account before deciding what logs keep.
- L945. A filter refusing self-named bots must first list each route's machine senders, since platform webhooks name themselves bots and cannot send your key.
- L947. Never run a job that holds secrets on a runner pull request jobs share: a branch rule limits who is given a secret, not who can read it there.
