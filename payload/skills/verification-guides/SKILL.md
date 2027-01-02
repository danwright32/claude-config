---
name: verification-guides
description: Use in a project that has, or should have, a `.claude/verification/areas.json`. CREATE writes the project's areas, ownership rules and one verification guide per area; MAINTAIN settles a failing check as a guide fault or a code fault; RUN, before a pull request merges, has one fresh agent serve the PR head locally, drive the touched areas through the project's drive helper, stop serve and post a machine readable run record on the PR.
---

# verification-guides

A verification guide says how a person would check one area of a product by hand: who to be, how
to get there, what state to set up, three to six judgment checks, and what has fooled a checker
before. A run executes the guides an area's changes touch, against the pull request's own head,
and leaves a record on the PR that the merge check (claude-config#1529) reads.

A project opts in only through its own `.claude/verification/areas.json`. This repository keeps no
list of projects, and a project without that file is never touched.

Everything that reads these files goes through one module, [scripts/verification.py](scripts/verification.py):
the skill and the merge check share it, so neither parses a format by hand. The harness that
starts and stops serve is [scripts/run_session.py](scripts/run_session.py). Both print
`verification: <kind>: <message>` for every refusal, and each cause has its own kind.

## The files

`.claude/verification/areas.json` (schema `verification-areas/1`):

| Key | What it holds |
|---|---|
| `schema` | `"verification-areas/1"` |
| `mode` | `"warn"` or `"block"`: how the merge check treats a missing or failing record. Start at `warn`. |
| `url` | Where serve listens. Only `http://127.0.0.1`, `http://localhost` or `http://[::1]`, any port: a run never drives a deployment. Optional with serve and ready when every area is native (below). |
| `commands.setup` | Optional. What must be fetched before the app can be built: a dependency install. Run once from the checkout root, to its end, before serve is started, and judged against `egress.setup_allow` and never `egress.allow` (Setup, in [setup.md](setup.md)). A project with nothing to serve may not give one (`areas-setup-no-serve`). |
| `commands.serve` | Builds and serves the app in the foreground, from the checkout root. A production build, never a dev server, with no URL or key pointing at production (L719). |
| `commands.ready` | Exits 0 once serve answers. Retried every `ready_interval_s` until `ready_s`. |
| `commands.stop` | The project's own cleanup (containers, a seeded database). Run before serve's process group is stopped. |
| `commands.drive` | The project's drive helper. Called with the arguments the runner passes, and with `VERIFICATION_URL` (when the run serves), `VERIFICATION_AREA`, `VERIFICATION_WORKTREE` and `VERIFICATION_RECEIPT_DIR` set; it saves screenshots into `VERIFICATION_RECEIPT_DIR`. |
| `commands.stamp` | Optional. Prints the commit the SERVED build reports (a `/__build` route, a footer). Recorded as the receipt's `build_stamp`; the merge check wants it to equal the head SHA. |
| `commands.native_shot` | Required when any screen is native, else absent. Runs the offscreen test that photographs one native screen, from the checkout root, with the shot named in `VERIFICATION_SHOT_*` (below). The drive helper is handed it in `VERIFICATION_NATIVE_SHOT`, from the run's own copy of areas.json. |
| `timeouts` | Optional seconds: `ready_s` 300, `ready_interval_s` 2, `max_run_s` 3600 (the run's deadline, longer than `ready_s`), `stop_s` 60, `egress_s` 30 (how long each of the egress monitor's canaries may take to show up, at the start and at the end), `setup_s` 600 (how long `commands.setup` may run before it is ended and the run with it). |
| `egress` | Optional `{"allow": [<host>, ...], "setup_allow": [<host>, ...], "method": "measure"}`. `allow` is the hosts serve and the drive helper may reach during a run, as bare host names or IP addresses (no scheme, port, path or wildcard). `127.0.0.1`, `localhost` and `::1` are always allowed, and by default nothing else is. A run's egress verdict is `clean` only when nothing outside this list was reached. `setup_allow`, written the same way, is the hosts `commands.setup` may reach and nothing else may; it is refused (`areas-setup-allow-no-setup`) where there is no setup command. A package registry belongs on `setup_allow`, never on `allow`. `method` is how the run's egress is judged: `measure`, which is what a project that names none gets, or `refuse` (The egress method, in [egress.md](egress.md)). Any other value is refused (`areas-bad-egress-method`), and so is `refuse` with a host on either list that is not this machine (`areas-refuse-outside-host`, naming the host). |
| `areas` | A list of `{"name", "guide", "owns", "screens"}`: a lower case hyphenated name, the guide's repository path, the glob patterns of the files the area owns, and optionally the screens its pull requests are pictured at (below). |
| `exempt` | A list of `{"glob", "why"}`: files no area verifies, each with its reason. |
| `seeds` | Optional `{<name>: {"synthetic": true or false, "why": <one line>}}`: the data each screen is shot with. `synthetic` true declares it made up, the only data a PUBLIC repository may show pictures of. |
| `screenshots` | Optional `{"mode": "warn" or "block"}`, default `warn`: how the merge check treats a UI pull request whose body lacks its pictures, or whose run record says they are owed, apart from `mode` above. |

A screen is `{"name", "path", "seed", "rows", "min_rows"}`: a name, the route on the served app
(starting with `/`), a seed from `seeds`, and optionally a CSS selector and the count of matches the
screen must show before it is shot, so it is pictured at the production count (L606). A pull request
is UI when it touches an area with screens; each such screen is shot on the base build and the head
build, at 1440 and 1280 wide, in light and dark: eight pictures (claude-config#2516). No area
declaring screens is reported as unmeasured, never as passed.

A native screen (claude-config#2696) is `{"name", "test", "frame", "seed", "min_rows"}`: in place of
a route, the offscreen test that photographs it (`Target`, `Target/Suite` or
`Target/Suite/function()`) and the name of the frame that test draws, with optionally the count of
rows the frame must report drawing. A screen gives a `path` or a `test`, never both, and a native
one has no CSS selector. Its pictures are the same eight under the same names, so publish, render
and the merge check treat the two alike. What the native app's test must do is under Screenshots.

`url`, `commands.serve` and `commands.ready` are what a run needs to serve the app
(claude-config#2951). A project whose areas are all native (at least one native screen and no web
screen; an area with no screens is neither) has nothing to serve, so it may leave all three out, or
give all three when it does serve something; a partial set is refused as `areas-serve-incomplete`,
naming what is missing. Any other project needs all three: one with a native screen and a web one
is refused as `areas-web-needs-serve`, naming the web area and each missing setting, and one with no
native screen (web screens only, or none) as `areas-missing-key`, as before. A run with nothing to serve starts no serve and
waits for no ready command; its supervisor still runs the egress monitor around every drive call
and ends the run on `stop` or the deadline, its receipt records `url`, `serve_pid` and `serve_pgid`
as null, and the drive helper gets no `VERIFICATION_URL`.

Ownership: every file in the repository lands in EXACTLY one bucket, an area or `exempt`. A file
in none is unowned and a file in two is ambiguous, and both are refusals, never guesses. Patterns
are repository relative: `*` and `?` stay inside one path segment, `**` as a whole segment spans
any number of them, and brackets and braces are refused (list each pattern instead).
`verification.py bucket <areas.json>` is the areas command: changed paths on stdin, the bucket of
each and the touched areas out, exit 7 on any unowned or ambiguous file.

A guide, `.claude/verification/guides/<area>.md`, follows [guide-template.md](guide-template.md):
the sections Roles, Reach, State setup, Checks and Known traps, with three to six checks written
`- [C1] <one sentence>`. That is a by hand guide. A model check guide, for a rule about the order
things happen in, follows [model-check-template.md](model-check-template.md) instead (Model check
guides, below). A guide is one kind or the other by its sections, the way a screen is web or native
by its keys: a guide with sections of both is refused as `guide-mixed-kinds`.
`verification.py guide check <guide>` refuses any other shape and prints the guide's `kind`.

**Read [run-record.md](run-record.md) before you act on a posted record that was refused, on a
`start`, `drive` or `stop` that exits non zero, or on a receipt's own words.** It holds the run record's shape, what the receipt
says, and how a run ends what it started. On every run the record is rendered by
`verification.py record render`, never typed, and the rendered comment is posted unchanged. The file
is not needed for a run that started, was driven, rendered, posted and stopped with exit 0 each time. Without it a refused record
is mended by hand and refused again, or a process that is not the run's is ended by hand while the
app still holds its port.

**Read [egress.md](egress.md) before you choose a project's `egress.method` or change a host on its
lists, when a run's `egress` is not `clean`, and before you say what a `clean` run proves.** It holds
what each verdict means and "The egress method". It is not needed to go on from a run that read
`clean`. Without it an `unmeasured` run is taken for a
fault of the app, or a `clean` one for proof that the app tried nothing.

**Read [setup.md](setup.md) ("Setup") before you give a project a `commands.setup` or change its
hosts, when `start` is refused as `setup-failed` or `supervisor-failed`, and when a run's `why` names
setup.** It is not needed for a project that neither has a setup command nor needs one. Without it a package registry goes on `egress.allow`, where the served
app can reach it for the whole run and still read `clean`.

**Read [egress-reports.md](egress-reports.md) when a run's `why` names a refused connection, a test
connection, a beat, a canary, a report this Mac did not write or the ledger, and before you change a
profile or choose or change the drive helper's browser.** It is not needed otherwise. Without it a run is repeated against a Mac that withholds its reports, or
a refusal the profile is meant to make is taken for a leak.

**Read [run-folders.md](run-folders.md) when a command or a merge is refused as `run-busy`,
`run-not-kept`, `receipt-disagrees`, `record-held`, `record-not-rendered`, `drive-failed`,
`start-error`, `egress-unavailable`, `stop-command-not-run`, `worktree-left`, `screenshots-edited`,
`screenshots-picture-too-large`, `runs-not-one-version` or a `run-copy-` word, when a config pull
lands while a run is going, and before you change what the harness reads or writes.** It holds what a run keeps, where, and what is decided from it. It is
not needed otherwise. Without it a run is trusted from a folder the served app can
write in, or an app left running keeps the port for the next one.

**Read [kernel-log.md](kernel-log.md) after every macOS update, and when a run's `why` names the
kernel's log or the measuring command.** It holds when that log may stand in for reports this Mac
never wrote, and how to take the reading a new macOS version needs. It is not needed otherwise.
Without that reading every run that loses a report on the new version stays `unmeasured`, and in
`block` mode no pull request that needs one can merge.

## CREATE

For a project that has no `.claude/verification/areas.json` yet.

1. Derive the areas from the code, not from memory. List every route the app serves (the router's
   own files: `app/` or `pages/` in Next.js, `src/routes` in SvelteKit, the router config in a
   React app, the screens of a native app) and every backend entry point (API handlers, workers,
   scheduled jobs, webhook receivers, queue consumers), each with its files. Group them into areas
   by what a person would check together; an area is one guide.
2. Propose ownership rules for each area and the exemptions with their reasons, then prove them
   against every tracked file: `git ls-files | python3 ~/.claude/skills/verification-guides/scripts/verification.py bucket .claude/verification/areas.json`
   must exit 0. Fix the rules until it does.
3. Settle the commands. Serve must be a local production build reading no production credential;
   read its env before writing it down. Where the build first has to fetch something (a
   dependency install), that goes in `setup` and never in serve, with the registry it fetches from
   on `egress.setup_allow` and never on `egress.allow` (Setup, in [setup.md](setup.md)). A project whose areas are all native leaves out serve,
   ready and url unless it has something to serve. If the project has no drive helper, building one (a
   headless browser script or request sender the project owns) is its own issue in that project:
   the runner may never drive through the Playwright tools. Add `stamp` if the build can report
   its commit, and say so if it cannot.
4. Show Dan the areas, their ownership rules and the exemptions as a picker before writing
   anything: these rules decide which runs his merges need.
5. Write each guide from [guide-template.md](guide-template.md). Checks are judgments a person
   makes from what is on screen or in a response, three to six of them, never a restatement of a
   unit test. Run `verification.py guide check` on each.
6. Write areas.json with `"mode": "warn"`, run `verification.py areas validate .claude/verification/areas.json`,
   and land it all in one pull request in that project.

## MAINTAIN

A failing check is settled by the runner, not the builder. The runner saw the screen, so it
decides whether the code is wrong or the guide is, and records that as the check's `blame`:

- `blame: code`: the guide stands. The builder fixes the code and runs again. The guide is not
  touched to make the check pass.
- `blame: guide`: the check itself is wrong (a cache it did not allow for, a renamed control, a
  route that moved). The runner writes the replacement check and why in the record's
  `guide_edits`; the rendered comment shows the old check, the new check and why, side by side.
  The builder applies exactly that text to the guide in the same pull request, puts the same old
  check, new check and why in the PR body, and runs again at the new head. That run is judged by the
  base branch's guide still, so it records the check as not passed there and judges the new wording
  under `proposed`. Where the app meets it, the merge waits for Dan to approve the wording, and the
  failing record passes nothing by itself.

A check the run never got to see is neither. Its result is `unreached`, with no blame, and its note
says what stopped the run (a control the drive helper cannot press, a state nothing could set up).
It says nothing about the app and is never a pass. The builder gives the run a way to reach it, or
rewords the check, and runs again. What the run did see and found wrong is a `fail`, however little
of the check was left to see.

In `mode: block` the merge check refuses all three; in `mode: warn` it names them and merges, except
where a check this pull request rewrites waits on Dan (`check-edit-unapproved`; `held_areas`, below)
or on a new run (`check-edit-untried`). The tally counts them
apart either way (claude-config#5697): a check or a
done when item the app fails is `failing-record`, a check blamed on the guide is `guide-fault`, and
one the run could not reach is `check-unreached`. Each names its own checks and the step that mends
it.

A check keeps its number when it is edited, a new check takes the next free number, and retiring a
check is a pull request of its own saying why. When code moves, its area's `owns` patterns move
with it in the same pull request, proved again with `bucket`. When a runner is fooled, the trap
goes under Known traps.

A pull request that adds files adds their owner in the same pull request (claude-config#5263): a
pattern in the `owns` of an area the base branch already has. `merge_check.py need` names it under
`owner_hints`, each with the `files`, the `area` and the exact `pattern` to add, worked out from
which area owns the most files in the nearest folder above. The pattern is the new folder and
everything under it. It falls back to the file's own path in two cases: where its folder is not
new, and where the new folder also holds a changed file that already has an owner or an
exemption, which a pattern for the whole folder would give a second bucket. Add that pattern to
that area in
`.claude/verification/areas.json`, commit it to the pull request, and ask `need` again: the area is
then one the pull request touches, so it is run like any other. A hint whose `majority` is false
names the area with the most files beside the new ones, but no more than half of them: a folder
several areas share, where the lead says little. Check that area against what the files do before
adding the pattern to it, and add it to another area the base has where that fits better. Where a
hint names no area (no area owns a file in a folder above, or two are tied; `reason` says which),
choose the area by what the files do, and never settle it by exempting them.

The merge check accepts an owner this way only for a file the pull request itself adds. A new
area, an exemption, and an owner for a file the base branch already holds (`same_pull_request`
false) judge nothing until they merge, so each of those is still a pull request of its own first.
So is a new file whose name holds `*` or `?`, which no pattern names alone.

Before adding a pattern, read whether the pull request already holds one that did not count. A
hint's `not_counted`, and `say`, give the reason: the pull request's own areas.json was not used
(`head_areas_not_used`: GitHub did not answer for it, or it does not validate), or it gives the
file to an exemption or to an area it adds (`refused_owners`). For the first, ask `need` again once
that copy reads and validates, and add a pattern only if the file still has no owner then. For the
second, take the file out of that exemption or new area and give it to an area the base has.
Adding the hinted pattern on top of either changes nothing, and `need` would name it again.

## RUN

Before a pull request in an opted in project merges. One run covers every area the PR touches and
dispatches ONE agent, which is paid: say so when proposing it.

The main session:

1. Read the BASE copy of areas.json, so the PR cannot change what judges it:
   `git -C <checkout> show origin/<base>:.claude/verification/areas.json > <scratch>/areas.json`.
2. Find the touched areas: `gh pr diff <n> --name-only | python3 ~/.claude/skills/verification-guides/scripts/verification.py bucket <scratch>/areas.json`.
   An unowned or ambiguous file is covered by no run: run the areas that are owned, and fix the
   ownership rules (MAINTAIN), which block mode needs before the pull request merges. A file the
   pull request adds and gives an owner itself (MAINTAIN) is in no bucket of the base copy:
   `merge_check.py need` lists it under `added_owners` and counts its area in `run_areas`, so run
   that area too.
3. Read the head and base SHAs (`gh pr view <n> --json headRefOid,baseRefOid`) and make a nonce
   (`verification.py nonce`). Dispatch the runner from the MAIN session, never from a subagent: the
   runner proves its agent id from its own transcript, by the nonce in its brief.
4. Brief it with the text below, filled in. Read its hand back; for each failing check, act on its
   blame, and for each unreached one on what stopped the run, as MAINTAIN says. Where it hands back a refusal of the pictures (step 7 of its brief), the
   pull request's description is not known to hold this run's pictures: act on the refusal's own
   words, as Screenshots below says. Where a record says its pictures are owed, that section's
   paragraph beginning "A record cannot leave the pictures out" says how a record that owes none
   replaces it.

The runner's brief:

> You are the verification runner for PR #<n> in <owner/repo>, checkout <path>, head <sha>,
> base <base sha>, areas <a,b>, base areas.json at <scratch>/areas.json. Nonce <nonce>. Follow the
> subagent rules in payload/CLAUDE.md (installed as ~/.claude/CLAUDE.md):
> never call a Playwright tool (the Playwright gate refuses a subagent's call, and the browser
> belongs to the main session), keep your files in `<scratchpad>/verify-<n>/`, run plain commands
> with literal paths, and hand back a report rather than ending your turn to wait on anything. Do
> not edit, commit or push anything in the checkout, and never edit the PR's description yourself.
>
> 1. Start: `python3 ~/.claude/skills/verification-guides/scripts/run_session.py start --repo <path> --sha <sha> --base <base sha> --areas <a,b>`.
>    Run it, and `compare` in step 7, as a background command: while another run has the app, each
>    waits its turn and says so once a minute. Never stop the run it waits for, and never skip a step
>    because the app is in use.
>    It serves the head in a detached worktree and prints the receipt id and receipt folder. If it
>    refuses, report its line word for word and stop: nothing is running.
> 2. Read each area's guide from `<receipt folder>/guides/<area>.md`, which is the base branch's
>    copy and the one you judge by. Where `<receipt folder>/guides/<area>.proposed.md` is there too,
>    the pull request edits that guide's checks: it lists each one it words anew, adds or takes out. Read the PR's `## Done when`
>    (`gh pr view <n> --json body --jq .body > <scratchpad>/verify-<n>/body.md`).
> 3. Drive only through `python3 ~/.claude/skills/verification-guides/scripts/run_session.py drive <receipt id> --area <area> -- <helper arguments>`.
>    Set up the guide's state, reach the area, and judge each check yourself from what you see.
>    Name screenshots `<area>-C<n>-<word>.png`. Then judge the app by the wording of each check the
>    pull request adds or edits as well, from the same app, and put each under `proposed` in the
>    draft of step 8. Those results decide nothing and never change how you judged the base's check.
> 4. Each result is `pass`, `fail` or `unreached`. `unreached` is for a check or a done when item you
>    could not get to see at all; it carries no blame, and its note says what stopped you. Never call
>    that a `fail`, and never call something you saw go wrong `unreached`.
>    A failing check gets a blame: `code` when the product is wrong, `guide` when the check is.
>    For `guide`, write the new check and why. Where the pull request already edits that check and
>    the app passes its wording, that edit is filled in for you, so leave it out of `guide_edits`;
>    where its wording did not pass, write your own. Judge every done when item too.
> 5. Pictures, when `python3 ~/.claude/skills/verification-guides/scripts/screenshots.py shots <scratch>/areas.json --areas <a,b>`
>    lists any: shoot the head's before you stop it,
>    `python3 ~/.claude/skills/verification-guides/scripts/screenshots.py shoot <receipt id> --side head --areas-file <scratch>/areas.json`.
> 6. Stop, always, also when something above failed:
>    `python3 ~/.claude/skills/verification-guides/scripts/run_session.py stop <receipt id>`.
>    When `stop` exits non zero, report its refusal word for word in your hand back and start no
>    further run: the app may still be running and holding its port.
> 7. When step 5 listed pictures and step 6's stop exited 0, take the base's and write the section
>    with one command:
>    `python3 ~/.claude/skills/verification-guides/scripts/run_session.py compare <head receipt id> --base <base sha> --areas-file <scratch>/areas.json --repo <owner/repo> --pr <n>`.
>    It runs the base, shoots it, always stops it, then publishes the pictures and writes the
>    `## Screenshots` section into the PR's description itself. Keep what it printed or its refusal
>    word for word. Where only the write was refused, its last line, `base-run-kept`, names the
>    same command with `--base-receipt <base receipt id>`, which writes again from the base run it
>    kept without running it: run that once the refusal before it is dealt with, never a new base
>    run. After a refusal the description is not known to hold this run's pictures: do not write
>    them in any other way.
> 8. Write the draft `{"receipt_id", "nonce", "areas": [{"area", "checks": [{"id", "result", "note", "blame"}], "done_when": [{"id", "result", "note"}], "proposed": [{"id", "result", "note"}], "screenshots", "guide_edits": [{"check_id", "new", "why"}]}]}`
>    to `<scratchpad>/verify-<n>/draft.json`, render it with
>    `python3 ~/.claude/skills/verification-guides/scripts/verification.py record render --pr-body <scratchpad>/verify-<n>/body.md < <scratchpad>/verify-<n>/draft.json > <scratchpad>/verify-<n>/comment.md`,
>    and post it: `gh pr comment <n> --repo <owner/repo> --body-file <scratchpad>/verify-<n>/comment.md`.
>    Render refuses a running receipt, a check list that is not the guide's, done when items that
>    are not the PR's, a proposed check with no result, a missing screenshot and a guide blame with
>    no edit; fix the draft, never the guide.
>    An area's `screenshots` names every picture its record rests on: your own, and every head
>    picture step 5 shot for it (the `name` of each `head` entry step 5 listed). Render reads from
>    the run's own record which head pictures each area owes and whether step 7 wrote the section,
>    and refuses a draft that leaves one of them out (`render-pictures-left-out`) or whose run
>    wrote no section (`render-pictures-unpublished`). Where the pictures cannot all be shot and
>    written, because step 7 was refused or because `stop` exited non zero and it never ran, add
>    `"pictures_owed": "<one line saying what stopped them>"` to that area: the record then says
>    its pictures are owed, and the merge check reports it. Never add it where nothing is owed.
> 9. Hand back: the receipt id, the comment's URL, each failing check with its blame and note, each
>    unreached one with what stopped you, each area whose record says its pictures are owed, and
>    for the pictures of step 7 what it printed or its refusal word for word.

### Screenshots, when a touched area declares screens

[scripts/screenshots.py](scripts/screenshots.py) takes and publishes them, and the runner's own
`run_session.py compare` runs the base and writes them into the pull request's description
(claude-config#5227, #5277),
so a run that passes leaves the merge check's pictures check nothing to refuse. Steps 5 and 7 of
the runner's brief are these, in the same run:

1. Shoot the head, before step 6 stops the head run: `python3 ~/.claude/skills/verification-guides/scripts/screenshots.py shoot <receipt id> --side head --areas-file <scratch>/areas.json`,
   with the BASE areas.json the main session read. It calls the drive helper once a picture as
   `screenshot <path> <width> <light|dark> <file.png> <rows selector or -> <min rows>`, through
   `run_session.py drive`, and the helper saves the file into `VERIFICATION_RECEIPT_DIR`.
   [scripts/shoot_web.mjs](scripts/shoot_web.mjs) is a helper that does exactly that with the
   Playwright library, so a web project's helper can hand `screenshot` to it. A native screen is
   called as `screenshot-native <test> <frame> <width> <light|dark> <file.png> <min rows>`, and
   [scripts/shoot_native.py](scripts/shoot_native.py) does exactly that: it runs
   `commands.native_shot`, which `run_session.py drive` hands it in `VERIFICATION_NATIVE_SHOT`
   from the run's own copy of areas.json and never from a file in the receipt folder, where the
   served app can write (claude-config#5598). It runs it in the worktree with `VERIFICATION_SHOT_TEST`, `_FRAME`, `_WIDTH`,
   `_HEIGHT` (900), `_THEME`, `_FILE`, `_ROWS_FILE` and `_MIN_ROWS` set, each also with the
   `TEST_RUNNER_` prefix xcodebuild passes into a test. The app's test draws that frame offscreen
   (a window ordered back outside every display, never front), writes the PNG to `_FILE` and the
   rows it drew to `_ROWS_FILE`, and FAILS on a frame it does not know.
   [native/VerificationShot.swift](native/VerificationShot.swift) is that camera: copy it unchanged
   into the app's test target and hand `VerificationShot.shoot` the app's frame list, each frame
   with the rows it drew (its head comment shows the test). An ordinary test run names no frame, so
   the test skips. `scripts/test-shoot-native-swift.sh` builds it and shoots it through
   shoot_native.py on every macOS run of the suites. The picture is kept only when the test exited 0, wrote a PNG the asked width at a
   scale of 1, 2 or 3, and reported at least the minimum rows; a run of zero tests passes, so the
   picture is the proof. A SwiftPM command needs `--disable-sandbox`, since the run's own sandbox
   already wraps it.
2. Shoot the base and write the section, in one command (claude-config#5277):
   `run_session.py compare <head receipt id> --base <the PR's baseRefOid> --areas-file <scratch>/areas.json --repo <owner/repo> --pr <n>`.
   One run at a time per project, so it refuses a head run that has not stopped (`head-running`,
   exit 5) and one whose stop did not end clean, with the refusals `stop` gave it
   (`head-stop-unclean`, exit 8: its app may still hold the port the base run would be checked
   against), and a base run is never taken at the head, so it refuses a `--base` at the head run's
   commit (`base-is-head`, exit 6); neither runs anything, and neither does an areas file that
   names none of the head run's areas (`base-areas-none`) or whose run areas declare no screens
   (`screenshots-no-screens`). It fetches the base commit from origin where the checkout lacks it
   (`base-fetch-failed`, exit 3, when it cannot), starts the base run with `--scripts-of <head
   receipt id>` and only the head run's areas the areas file names (an area the pull request adds
   has no base picture), shoots it with `--side base`, and stops it whatever the shoot did: a stop
   that refuses is said first, with what the shoot refused or did not save after it, and nothing is
   written. A stop signal (SIGTERM, SIGINT or SIGHUP) while the base run is shot ends the shoot;
   one while it starts or stops waits for that to finish; either way the base run is stopped,
   `compare-signalled` is said, beside any refusal of the start or the stop, and nothing is
   written. It prints what the start, the stop and the write each print, in that order.
   Where only the write is refused, a last line, `base-run-kept`, names the rerun:
   `run_session.py compare <head receipt id> --base-receipt <base receipt id> ...` with the rest
   as before, which writes from that kept base run without running it again. It refuses a base
   run that has not stopped (`base-running`), whose stop did not end clean (`base-stop-unclean`,
   where only `--base` and a new base run go on), or that is at the head's commit. `run_session.py
   screenshots`, which `compare` runs for the write, takes the same words with `--base-receipt`.
3. The write publishes the pictures, then writes the `## Screenshots` block into the description on
   GitHub. It refuses a missing picture by area, screen, side, width and theme before uploading anything.
   In a private repository, and in a public one whose screens all use a seed declared synthetic, it
   adds the pictures to the orphan `pr-screenshots` branch through GitHub's git data API (no push),
   under `pr-<n>/<head sha>/`, linked by the commit that added them, keeping everything already
   there: nothing is ever pruned (Dan, 2026-11-10). In a private repository they show inline for
   anyone signed in with access and nowhere else (measured 2026-11-19, claude-config#2699,
   `PRIVATE_REPO_IMAGES`). A public repository with a seed not declared synthetic is refused
   `screenshots-need-private-link`: publish the pictures to a private Artifact page and run it again
   with `--link <that page>`, which uploads nothing.

What the write holds to:

- **Only the section changes.** A description with no block gets one at its end, and one with a
  block has that block replaced where it stands: never any other part of the description, which is
  kept character for character. The description is read from GitHub right before the edit, so a
  change somebody made while the pictures uploaded is kept. Nobody edits the description by hand
  for the pictures, and a block edited by hand is refused: its fingerprint is kept in
  `rendered-screenshots.jsonl` in the head run's own folder, where the served app cannot write.
- **The section shows the head the run checked.** Its manifest names the head receipt's commit. A
  section already in the description for the pull request's present head is never replaced by
  pictures of another commit (`screenshots-older-than-body`). A run whose head the pull request
  has since left still writes, prints `at_pr_head: false`, and the merge check refuses the section
  as stale where a pictured area changed since.
- **A write that failed is said, never passed over.** The command exits non zero with its refusal,
  and the head receipt keeps it as `screenshots_section` (`written`, `kind`, `detail`, the pull
  request and when), which `run_session.py status <head receipt id>` prints. `status` prints the
  run's own record (`kept/<id>/receipt.json`), never the receipt beside the run, and where that
  receipt is not the record it exits 4 with `receipt-disagrees` after printing. The refusals of the
  edit itself: `screenshots-body-unreadable` (GitHub would not give the description, or its answer
  named no head commit; the description was left as it was, and the pictures were uploaded only
  where the refusal came at the second read, just before the edit), `screenshots-body-markers` (the description holds
  block start or end lines that do not mark one block with a manifest that reads: stray ones, the
  two quoted in a person's own words, or a block damaged by hand. A person deletes them by hand,
  since nothing else in a description is ever removed),
  `screenshots-body-not-written` (the edit did not come back as made, its reason quoted; after a
  time out it may still have landed, so read the description before running it again) and
  `screenshots-body-unconfirmed` (GitHub answered the edit and the description it answered with
  does not hold the section). After the last two the pictures are published and only the edit is
  owed: run the command again.
- `screenshots.py publish` and `screenshots.py render` remain, for reading a manifest or a
  description before anything is written: neither one edits the pull request's description.

A record cannot leave the pictures out (claude-config#5632). `run_session.py start` keeps, in the
run's own record as `pictures_due`, the head pictures each of its areas owes: the ones
`screenshots.py shots` lists for it from the base's areas.json. `record render` holds a draft to
them. An area's pictures are all there when its `screenshots` names every one of them and the
run's record shows the section written (`screenshots_section`). Otherwise the draft either says
why in that area's `pictures_owed`, one line, or is refused: `render-pictures-left-out` names the
head pictures the list lacks, and `render-pictures-unpublished` says what the record shows of the
write. A `pictures_owed` where nothing is owed is refused too (`render-pictures-not-owed`), and
so is a run record that does not say what is owed in a way that reads (`render-pictures-unknown`).
A record rendered with `pictures_owed` says "pictures owed" in its area's heading, with the reason
under it, and the merge check reports it under the pictures check as `screenshots-owed` for as
long as it is the record judged, whatever the description holds by then. Where the head run took
every head picture and its stop ended clean, the main session writes the section, takes
`pictures_owed` out of the runner's draft, names every head picture in `screenshots`, renders it
again and posts the new record. Anything else takes a new head run and a new record: a head
picture it never took cannot be taken once it has stopped, since `drive` refuses a stopped run,
and a run whose stop did not end clean can never have its section written (`head-stop-unclean`).

If the runner ends without stopping, `run_session.py stop <receipt id>` from the main session
stops serve, runs the project's stop command and removes the worktree; the run's deadline does the
same unattended.

### When a session merges a pull request

This is the one home of the step the merge steps of `/next-issue` and `/orchestrate` point at
(claude-config#5226). The merge check only judges a run that exists and never starts one: 233 of
the 265 merges one work repository's tally would have refused had no run at all. So in either mode
it refuses a merge that needs a run and has none attempted at its head (claude-config#5284), and
this step is what makes the run. Before the main session merges a pull request, ask:

    python3 ~/.claude/skills/verification-guides/scripts/merge_check.py need --repo <owner/repo> --pr <n>

It makes the reads the merge check's hook makes, at the pull request's BASE commit, and asks the
merge check's own judgment with nothing tallied, receipts on this Mac included. It prints its
`decision` and a `say` sentence:

- `merge`: the base holds no areas.json, the pull request touches no checked area, or the merge
  check would accept the run record of every area it touches. Merge as usual.
- `run`: an area in `run_areas` has no run record the merge check would accept (`faults` says
  why, by area). Run the steps above for those areas, from the main session, and merge only once
  the runner's record is posted and its failing checks have been acted on as step 4 says. Until a
  run is attempted there the merge check refuses the merge, in `mode: warn` too.
- `unverified`: no run is needed or can help, but something no run mends is owed, which `say`
  names: an owner for a changed file no area owns, a model check area's Model check guides steps,
  or a guide missing on the base. In `mode: warn` the merge goes ahead unverified there and the
  merge check records it; in `mode: block` the merge check refuses it until that is done. An area in
  `held_areas` is the exception: its merge is refused in either mode until Dan approves the new
  wording of a check. The refusal gives no picker while something else holds the merge: in `mode:
  block` anything else `say` names, in `mode: warn` a run still owed, a rewritten check that waits on
  a new run (`check-edit-untried`) or a merge that does not pin its head, and in both, where
  `screenshots.mode` is block, pictures that are missing or that a run record says are owed. Settle that first, then send the merge with
  `--match-head-commit` and ask him with the picker its refusal gives.

A changed file no area owns does not stop the run of the areas that are owned: `run` comes with
the file named in `say` as owed. For each such file `owner_hints` and `say` name the area and the
exact pattern to add, and whether this pull request can carry it. Before merging, add the owner of
every file the pull request itself adds to this pull request, as MAINTAIN says, and ask `need`
again, which then counts the file's area: one pull request, where waiting for an owner to merge
first would take two. A hint with `same_pull_request` false is a file the base branch already
holds, whose owner is a pull request of its own.

Any exit but 0 is no answer, never "no run needed": 4 is a read GitHub did not answer, a list of
files GitHub cut short, or an areas.json that does not read, 2 is
a command written wrongly, and any other is the tool failing. Do not merge on any of them: ask
again, and say the line to Dan if it fails again. One run at a time per project, so a second run
waits for the first, and pull requests waiting on runs merge one after another.
A run that refuses to start, or ends at its deadline (`timeouts.max_run_s`), says so word for word:
tell Dan. In `mode: warn` a run that started and ended at its deadline was attempted, so the merge
goes ahead and the merge check records what is missing; one that refused to start left nothing, so
the merge check refuses the merge until a run starts, and merging without one is Dan's call, with
the override `ALLOW_UNVERIFIED_MERGE=1 <the same command>` ([merge-check.md](merge-check.md)). In `mode: block` the merge waits for a passing run. The run starts here, at the merge, rather than when
the pull request opens, because its record counts only at the head it ran at (or at an earlier one
whose area the pull request's own patch has not changed since), and review fixes go on moving the
head until the merge.

## Model check guides

A by hand guide checks what a person sees. Some rules are about the order things happen in: a
retry after a slow reply, a timeout that fires while the reply is on its way, two requests for one
record at once. No screen shows those, and a test covers only the orders somebody thought to write.
A model check writes the code's steps down as a small TLA+ model and has the TLC checker try every
order they can happen in, against rules Dan approved. A rule about every input to a calculation is
not this kind: that is a property test (claude-config#3450).

What one cost, measured once on 2026-11-22 in a work repository (#3471): one agent, about 376,000
tokens and 35 minutes, 61 checker runs, on one defect where an update to an outside system could be
delivered twice after a slow reply. It reproduced that defect, ruled out two of three proposed
fixes and found a gap a code read had missed. One sample: say the cost when proposing one, since
the agent is paid.

The guide is the guide of an area like any other: areas.json lists it, the area's `owns` patterns
are the files the model was written from, and `bucket` finds it touched as it finds any area. Its
`## Last checked` section records the commit it was last checked against and the result.
`verification.py guide stale <areas.json> <area> [--repo <checkout>]` lists the owned files changed
since that commit, committed or not (a new file git ignores is left out), and exits 9
(`guide-stale`) when there are any or the guide says `never`, so a change to those files means
running it again; 3 (`commit-missing`) when the checkout lacks the commit. A model check area is
never served or driven: leave it out of the runner's `--areas`, and run it by the steps below
instead.

When a plan's `Must always be true` list ([../milestone/MUST-ALWAYS-BE-TRUE.md](../milestone/MUST-ALWAYS-BE-TRUE.md),
claude-config#3457) holds a rule about order that nothing keeps true yet, the session offers a model
check for it by AskUserQuestion picker. Offered, never required: whether a plan must name one is
Dan's open question on #3471. The guide keeps the plan's rule numbers, and once it exists the plan's
rule names it as a `model check`, by the guide's path.

### The tools

A model check needs a Java runtime and the TLA+ tools jar (`tla2tools.jar`). Before anything else:

    python3 ~/.claude/skills/verification-guides/scripts/model_tools.py check

Exit 0 with `"ready": true` means java starts and the jar's SHA-256 equals the 64 hex characters
recorded beside it (`<jar>.sha256`), and nothing more: the script compares the jar with that file
and cannot tell where either came from. Any other exit means the model check could not run, with
one `verification: model-tools-<kind>:` line per reason: never report that as a pass, and never
fall back to reasoning about orders by hand and calling it checked.

On first use the tools are absent. Installing them is an asked step, for two reasons: it downloads
and installs software on Dan's Mac, and it decides what the jar is trusted against. Ask him by
AskUserQuestion picker first, naming what goes where (a Java runtime, and the jar from the TLA+
project's own release page into `~/.claude-verification/tools/`, outside `~/.claude`, so the sync
never carries it) and what would be written into `tla2tools.jar.sha256`. The TLA+ project's release
notes give a SHA-1 for the files of some releases and a SHA-256 for none: of its five newest
releases, v1.8.0, v1.7.4 and v1.7.2 had a SHA-1 and v1.7.3 and rolling had none. For the two newest
(v1.8.0 and rolling) GitHub shows a SHA-256 digest of its own beside each file, worked out by
GitHub when the file was uploaded and not by the project. All of that was read from GitHub on
2026-11-29, and it differs from one release to the next, so read the release being installed. A
SHA-1 in the record is refused as `model-tools-unverified`, and so is GitHub's digest with its
`sha256:` prefix left on. A SHA-256 the session computes from the file it has just downloaded
proves nothing, because it matches whatever arrived: never write that into the record and call the
jar verified. Which of these, if any, the jar is trusted against is Dan's decision. Dan decides what
to trust (#3471); until he has, the record stays unwritten and the model check could not run.

### The steps, in order

The agent doing a model check is held to each step, and says in its report which it did.

1. **Rules first.** Write each rule as one sentence in the words a user of the feature would use,
   with its good outcome (what must still be able to happen beside it), and one line on what the
   rules leave out. Take them from the plan's list when there is one. Each rule is approved by Dan,
   one sentence at a time, before anything is modeled: ask with AskUserQuestion, show him what the
   rules leave out in the same question, and wait for his answer. If Dan is asleep or away (sleep
   mode is on), the session holds the question for his return, writes nothing modeled, and goes
   on with other work: it never picks for him, and silence is never approval. His approval date
   goes on each rule's `Approved by Dan:` line.
2. **The model is written from the code**, read at the commit being checked, never from an issue,
   a plan or a memory of how it works. Each step in the model names the file and function it stands
   for in `## Model`, and every bound the model sets is written beside what the code allows.
3. **Each rule is shown not to pass emptily.** For every rule, check that its good outcome can
   happen in the model (state its opposite as a rule and see the checker break it). A rule that
   holds in a model where nothing happens proves nothing; fix the model.
4. **A known defect must fail first.** Where a defect is known, the model of today's code must
   fail the rule it breaks before any fix is modeled. A model of broken code that passes is a
   wrong model: fix the model, never the rule.
5. **Each proposed fix is checked**, one model per fix. Each fix that passes is then broken on
   purpose (take out the part that is meant to matter) and the check must fail; a fix that passes
   both ways is not proved.
6. **No rule is loosened to get a pass**: not its sentence, not a bound made smaller than the code
   allows, not a step left out. A rule that needs changing goes back to Dan as step 1.
7. **The shortest failing path is reported in plain words**: numbered steps of what happens (the
   update is sent, the reply is slow, the retry fires), never a dump of the checker's states.
8. **Record it.** Write the commit and the result under `## Last checked` in the same pull request,
   and run `verification.py guide check` on the guide.

### Where it came from

The steps above are adapted, in our own words, from the `create-formal-verification-skill` skill in
the pstack plugin (MIT license), first tried on 2026-11-22 (#3471). No text of it is copied here.

## The merge check

**Read [merge-check.md](merge-check.md) when a merge is refused by this check or its verdict names a
fault, before you use either override, before you ask Dan about a check the pull request rewords, and
before a project moves to `block`.** It judges every merge
by the base branch's areas.json and guides, and a merge must pin its head with `--match-head-commit`.
It is not needed for a merge it passed with no fault named. Without it Dan is asked to approve a check's wording that a
new run would settle, or a merge is forced past a run that was never attempted.

## Not built yet

These are what the merge check expects that nothing here can supply yet, said rather than faked:

- **Build stamp.** Recorded only when the project's `stamp` command prints one; otherwise
  `build_stamp_source` is `none`.
- **Drive helpers.** Each project supplies its own; only the screenshot verbs ship here
  (shoot_web.mjs for a route, shoot_native.py for a native screen).
- **The native app's frame list.** The camera ships here (native/VerificationShot.swift); each
  native app's test supplies its frames.
- **A model check's record.** The merge check reads no model check guide's `## Last checked`, and
  no run record verifies a model check area, because a served run checks no model. So the merge
  check refuses the area as `model-check-area` whatever record the pull request carries: the guide
  on the base branch decides the kind, and a pull request that rewrites that guide as a by hand
  guide is judged by the guide it found, not the one it wrote. A pull request touching one is
  reported as unverified in `warn`, and in `block` it merges only on the deliberate override
  (#3471).
