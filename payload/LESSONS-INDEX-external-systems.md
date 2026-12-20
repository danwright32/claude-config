# Lessons index: External systems (generated, do not edit)

One SHORTENED line per lesson: the condition and the instruction, routinely dropping the
clause saying what the failure looks like. Read the whole entry before a rule decides
anything: `~/claude-config-sync/claude-sync lesson L174`, or the entry in ~/.claude/LESSONS.md,
which is NOT loaded into the session.

- L940. A file only another system parses (a CI workflow) is dropped whole on one syntax error, so tests must parse it as that system does.
- L938. A hand write to one field can fire automation that changes others: snapshot the whole record and its synced copies before, and compare after.
- L932. CI that pulls container images anonymously from Docker Hub fails when Hub refuses the runner; pull from a mirror with no sign-in and scan for it.
- L1044. An inline program or payload passed as ONE argument must stay under 128 KiB: Linux refuses longer, macOS does not, so only CI on Linux fails.
- L925. A key recreated in another account gets that account's plan: check its free limit against real volume, and whether it fails open, before swapping.
- L921. A CI check reading a pull request's title or body must read it live from the API; a re-run replays the old event and misses a fix.
- L913. Send Supabase API keys on the apikey header; Bearer only for a legacy JWT key, since new sb_ keys are refused there as Invalid JWT.
- L906. Before capping replies to a caller's timeout, check whether it still used late replies; hang-up times alone hide what a cap throws away.
- L903. Never spread a whole byte buffer into one call (String.fromCharCode(...bytes)): past 100 KB it overflows the stack, so encode in chunks.
- L871. A quota that refuses everything at its cap warns of nothing, so read each such meter on a schedule and alert at a share of the cap.
- L870. A launchd service with no ProcessType is throttled as a background daemon, so set it on any service whose speed matters and read the spawn type back.
- L846. npm 11 skips install scripts missing from allowScripts and only warns; commit the list and prove a clean install by building, not tests.
- L883. Dependabot and CI can run different npm majors over one lockfile; declare npm once in packageManager and stop any job running another.
- L826. A request timeout cleared when headers arrive leaves the body read unbounded; keep the timer running until the body is fully read.
- L825. In Next.js delete a cookie with Max-Age=0 AND a past Expires, checked in a browser: Next drops a zero Max-Age.
- L819. Wire two managed services by the guide for that exact pair; the host's default string can work lightly and hang under concurrency.
- L810. Check a saved credential by doing its real action on its real destination, never a login check alone: a wrong identity passes login.
- L1031. A React app must survive browser translation: Translate swaps text nodes React owns and its next update crashes, so guard the DOM or opt out.
- L794. Model an RPC binding double so every property read is a remote method, or .call on a method passes tests and throws live.
- L775. Check a change made through another service's API by re-reading on a timer to a deadline; one immediate read calls a landed change a failure.
- L1023. Classifying outside free text by its PREFIX reads any new option sharing it as the old one, so match each known wording whole and refuse the rest.
- L477. A browser error reporter files every uncaught error on the page as yours, including a host in-app browser's injected script: check your bundle first.
- L513. A value a platform REPORTS is what is currently configured, never what is available
- L23. Treat every external response as hostile and every event stream as unordered, late, and duplicated.
- L425. A decoder that declares only the fields it needs today silently discards every sibling in the same object, and nothing anywhere reports the loss
- L24. State the expected data volume before writing any query or loop.
- L81. A batch must be sized in the UNIT the limit is actually expressed in, measured from the real inputs, never in a proxy unit calibrated on one sample.
- L87. A change that multiplies how many items a request carries inherits that request's aggregate limit, and proving it correct says nothing about the fit.
- L25. Pin everything.
- L26. Twin implementations in two languages consume one shared committed fixture
- L127. An identifier you SUPPLY to an external system is a request, never a fact, so read back the one it assigned before storing it as a key.
- L157. An atomic operation guarantees only its own span, so acting on a judgment formed BEFORE it reintroduces the race the atomicity appears to close.
- L159. A test asserting something did NOT happen is satisfied by a fixture where it COULD not, so prove the positive fires in the SAME fixture first.
- L181. Inferring a person DID something must key on the provider's own committed state marker, never an attribute a merely started attempt also has.
- L237. Addressing something by its POSITION measures whatever currently occupies that position, so prove the thing you named is there, and refuse if not.
- L190. A read back verifying another application performed a write must be proved to read the store THAT application writes to, not a second subscriber.
- L193. A feature resolving user values through a stored REFERENCE dataset is only as complete as that dataset, so measure the join's real hit rate first.
- L198. A check verifying another system's work must match values no more strictly than that system does, or it reports failure on every correct run.
- L265. Before building a path that carries on past an external service's negative verdict, check whether that service is also the GATE on the action
- L266. Removing a prefix by SUBSTRING REPLACEMENT matches anywhere in the value, not only at the start
- L271. A cross repository deliverable phrased as what YOUR side must WRITE says nothing about whether the consuming side can READ it
- L273. A normalization written to make a comparison forgiving covers only the character class its author thought of, so state its reason and cover them all.
- L280. A rule enforced at ONE stage of a pipeline is not enforced by the pipeline: every later stage that rewrites the content can reintroduce it.
- L534. A platform setting whose DEFAULT is derived from another setting flips silently when you flip that other one
- L552. Pinning a tool's VERSION pins its output only when the tool works locally; one that delegates to a hosted service emits whatever the server makes today.
- L670. A refusal from an INTERMEDIARY in front of an API
- L674. A fault found only when live traffic HAPPENS to exercise a path has a detection delay set by that path's rate, and its recovery is silent.
- L685. A PostgREST upsert is an INSERT, so a PARTIAL row hits every NOT NULL constraint and can never upsert onto an existing row. A refresh is an UPDATE.
- L705. A bulk upsert with rows of DIFFERENT key sets writes NULL into every key a row omits but a sibling carries, so give every row the same keys.
- L496. A lockfile inside a generated or gitignored directory pins nothing, since the only copy is on the machine that made it and CI resolves afresh.
- L499. A framework's error message names the case its author imagined, not the condition it tests, so read the throw site before believing it.
- L726. Gmail's send API drops quoted-printable and hard wraps plain text at ~72; send an HTML part, and judge only the delivered raw.
- L728. Two callers of one external endpoint build different bodies, so diff them against what the receiver REQUIRES; the pass-through one lacks the field.
- L1014. A list API behind any filter, even one, can answer from a stale index; read the unfiltered list too and apply the predicate yourself before accusing.
- L742. On a rejected token reply, refresh the token and retry that call once; evicting and failing loses every in-flight request.
- L745. An existence check must treat a record marked deleted, such as Google's status cancelled or a trash label, as absent, never only a 404.
- L746. Order every OFFSET or range paged read by a unique key, or pages silently skip and repeat rows while the total looks right.
- L867. Page a table that is written during the read by key position, never OFFSET: a row landing between pages repeats or skips one even under a unique order.
- L753. In a Next.js error boundary wire Try again to retry, never reset: reset re-renders the payload the browser holds, so the button looks dead.
- L866. Never export or pass as an argument a value of unbounded size (commit message, diff, API body): pipe it or use a file, or every later exec fails.
- L902. A Worker fetching another Worker on its own Cloudflare zone needs a service binding or global_fetch_strictly_public; probe through the caller.
- L904. Count a vendor's answer as success only once its body's own verdict says so: many answer 200 with a failure inside.
- L917. Put a framework and the adapter that runs it in one dependency update group, or separate cooldowns ship one ahead of the version that supports it.
