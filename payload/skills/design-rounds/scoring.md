# Design rounds: scoring the build

Part of [SKILL.md](SKILL.md), its section "Scoring the build against the settled design", which says
what the two halves are. What a new score is needed for (below) is in
[score-gate.md](score-gate.md).

A platform adapter draws both sides and leaves a capture (the pictures and the check results) in a
folder; the score reads it:

```bash
python3 ~/.claude/skills/design-rounds/score/design_score.py score <capture folder>
python3 ~/.claude/skills/design-rounds/score/design_score.py show <capture folder>/score.json
```

It prints both halves, every unmet or unchecked decision, every frame's percentage, and the
exceptions it skipped, and writes `score.json` (the one score format, the same for every adapter)
and a `<frame>-diff.png` per frame, differences in red. Exit 0 is matched, 1 not matched yet, and 2
no score: a capture or design it cannot read, a frame with no picture, a design picture not drawn at
its frame's width, a design frame its builder did not draw whole, a check that threw, a check the design itself fails (so the check is wrong, not
the build), or nothing left to measure. Unmeasured is never 100%. The capture's shape is at the top
of `design_score.py`. It reads PNGs with the standard library alone, so it runs the same on both Macs
and on CI: two 1280 by 2000 frames scored in about 7 seconds on 2026-10-19.

**The three adapters.** Each draws the same data on both sides: the design's fixture, committed in the
app's repository, which the settled file's frames are drawn from and which the app renders in a
development only preview (Slate's `?frame=` route on the page itself, honored only under a dev flag
on the local machine, never in a deployment), or for a mod, the mod's own band from its fixture.

- **Web**: `node ~/.claude/skills/design-rounds/score/capture-web.mjs --design <settled.html> --build
  <the page's local URL> --out <capture folder> [--fixture <fixture.json>] [--storage <signed in
  state.json>] [--reads-from "<command>"]`, run from the app's checkout. It asks the settled file
  for each frame's whole document (`designFrameDocument(<id>)`, which the settled file gives) and
  draws it as a page of its own, and opens the app's page with `?frame=<id>`, each at the frame's
  width, screenshots both in one Chrome with deterministic rasterization, runs the
  decision checks on both, writes the capture and scores it. The checks are `<design>.checks.js`
  beside the design: `window.DESIGN_CHECKS = [{id, frames, check(doc, ctx) -> {ok, detail}}]`, one
  per decision verified by a check, reading only what both sides share (text, roles, data
  attributes, computed colors), never a styling class. `--perturb '<css>'` changes the built side on
  purpose, the negative control. `--ready '<selector>'` waits for the built page to show its content
  before the picture (at most 30 seconds, then the frame is no score): a streamed page can fire load
  while its loading placeholder is still on screen, which CI once pictured (slate#3947).
  `--reads-from "<command>"` names the app's own command that prints a JSON list of every file the
  page's preview pulls in, each written from the root of the repository: its components, styles and
  tokens, and whatever else decides what it draws. The app's tooling lists them, since which files a
  route imports differs with each bundler. Name an npm script as `npm run -s <script>`, never plain
  `npm run`, whose banner on standard output breaks the JSON. The adapter runs the command itself, in the checkout it
  draws, so the list is made for the commit captured and never read from a file written earlier: a
  checkout with uncommitted changes is not listed, and one that changed while the capture ran has
  its list left out, each said in the capture's notes. It refuses a path that is no file git
  tracks, records a tracked link beside the file it leads to, and adds by itself the adapter's own
  inputs and the tracked `package.json`, lockfiles and bundler and styling settings (`next.config`,
  `vite.config`, `tailwind.config`, `postcss.config`, `tsconfig.json` and the like) in the app's
  folder and above it, and the app folder's tracked `index.html`, which a Vite app serves as `/`. It also checks the list against what it saw: every file the built page asked
  its own server for that is a tracked file (one under `public/`, a source file a dev server serves
  by its path) must be on the list, or the capture stops, naming it. A bundle the server builds
  maps to no file, so that check catches a short list and never proves a whole one. With the list
  recorded, an update from main that touches none of those files does not need a new score (below);
  without it the score counts only on the code it was measured on, and says so.
- **SwiftUI**: `node capture-web.mjs --design <settled.html> --out <folder> --design-only` draws the
  design's side; then a snapshot test in the app's UI test target, using
  `score/swiftui/DesignScoreTests/DesignScoreCapture.swift` (copied into that target), pictures the
  real view for each frame from the fixture at the frame's size, one pixel a point, in sRGB, with its
  decision checks written in Swift, and fills in the same capture; `design_score.py score <folder>`
  scores it. The picture is the window server's own picture of the view in a window on no screen,
  drawn as the app's front window draws it, so it holds every control and shadow as the app shows
  them (claude-config#5278: the same card pictured by the capture and in a window of the test's
  own, asked of the window server the same way, agrees at every pixel, and flat colors come back
  as the numbers the view set). The view is pictured at rest: its animations are switched off, so
  a view that animates in as it appears is drawn as it ends, and the picture is taken once it has
  stayed the same for a tenth of a second (a view that never rests is pictured after two). It
  throws where the window server hands back no picture, which has not been seen, so its cause is
  not measured (a run outside a logged in session is one to rule out). Its colors are the Mac's
  display's: a color the display cannot
  show comes back as the display shows it, and the score counts that against the build. On a
  MacBook's own display those are the saturated blues with almost no green (pure blue comes back
  0 22 255), so a design that uses one scores below 100% there on a correct build.
  Measured 2026-10-19: a SwiftUI view of two color bands matched Chrome's drawing of the same HTML
  at 100%, and the same view 15 levels off did not. Swift checks cannot run on the HTML design, so a
  SwiftUI score says its checks have no positive control.
- **A Claude Code mod** (a design with `"screen": "terminal"`, claude-config#1414): `node
  ~/.claude/skills/design-rounds/score/capture-terminal.mjs --design <settled.html> --mod <the mod's
  screen fixture.json> --out <capture folder> [--fixture <the design's fixture.json>]`. A mod draws
  inside Claude Code, and a picture of the real terminal differs from the design's drawing
  everywhere, so the build is drawn in the design's own form: the mod's band rows, exactly as it
  hands them to `$.modkit.bandRow`, read from a fixture committed with the mod, put through mod-kit's
  own composer and refusals (`mods/mod-kit/hooks/band.ts`), and drawn through the shared terminal in
  place of the band the design's frame draws. Both pictures come from one renderer at the frame's
  width. Everything else in the window (title, transcript, prompt, status line) is the design's on
  both sides, so only the band is the build's, the score says so on every such capture, and the
  build's checks run on the window with everything but the band left out, so a check about the
  transcript can never pass on the mod's behalf. A check for a mod's design therefore reads the band
  (`.term-band`); a decision about anything else in the window is not the mod's to draw and is
  `"verify": "elsewhere"`. Measured 2026-10-21 with the status bar's real rows: 738000 of 738000
  pixels at 820 wide, and 737965 (99.9%) with one character of the band changed. Where the mod's band
  makes the design's own builder or its `screenShown` throw, the build side is no score, said in the
  settled file's `designFrameTrouble` words, the ones the page says beside a frame (claude-config#1581).

  **How a mod milestone produces its capture.** Commit, beside the mod's tests, its screen fixture:

  ```json
  {"format": "mod-screen", "version": 1, "mod": "status-bar",
   "provenBy": "payload/mods/status-bar/tests/register.test.tsx",
   "frames": [{"id": "f1", "band": [{"mod": "status-bar", "id": "look", "slot": "needs-a-look",
                                     "lines": [[{"text": "PR #636 checks failing", "color": "warning"}]]}],
               "clickable": true}]}
  ```

  one frame per frame of the design, holding the rows the mod publishes in that frame's state, and
  `clickable` false for a frame drawn where a click cannot land (its buttons then show their
  `instead` text, as mod-kit draws them). The test `provenBy` names must hold the file to the mod: it
  drives the mod into each frame's state through its mod-kit stand in, reads the rows the mod
  published, and asserts they equal the fixture's band, so the fixture changes only when the mod's
  output does. The adapter refuses a fixture with no `provenBy`, a frame the design does not declare,
  and a row of another mod; a design frame with no band in the fixture, and a band the shared
  terminal has no drawing for (a color other than `warning`, `error`, `magenta` or `gray`,
  strikethrough, a button's hotkey or plain style), are no score for that frame, naming what, never
  drawn plain. Run the adapter on the mod's pull request and post its score as for any other.

**Which Playwright draws.** `capture-web.mjs` uses, in order: the app's own (resolved from its
checkout, as Slate has), the package `DESIGN_SCORE_PLAYWRIGHT` names (one naming nothing is refused),
then the one shared install on this Mac. With none it exits 2 naming the install command, so the
design side is never skipped. The capture records which one drew. The Mac apps have no
`node_modules`, so they use the shared install (Dan, 2026-10-20: one per Mac, outside the app
repositories):

```bash
bash ~/.claude/skills/design-rounds/score/install-playwright.sh
```

It installs the Playwright version `score/shared-playwright.json` pins, and its headless Chromium,
under `~/.local/share/design-score/playwright` (outside `~/.claude`, so the sync never carries it),
never prompts, installs nothing when it is already usable, and prints the path to export. About 216 MB
installed, plus npm's 38 MB download cache, measured 2026-10-20. `--check` says whether it is usable
and installs nothing. Its headless shell is also the one Chrome every hidden run uses (terminal width
measuring, the score's `chrome` channel, every suite), on both Macs and in CI, which runs this
installer first (claude-config#2191); without it those refuse, or the suites say unmeasured.

**A copy for an app's CI.** An app whose CI should run the score (Slate, Dan 2026-10-20) keeps the
tools in its own repository, since its CI has no `~/.claude`:

```bash
python3 ~/.claude/skills/design-rounds/score/vendor-score.py copy <app folder for the copy>
python3 <app folder for the copy>/vendor-score.py check <app folder for the copy>
```

`copy` writes the score's files flat in one folder (`capture-web.mjs`, `design_score.py` and its
helpers, `design_file.py`, `headless-dom.sh`, `headless_chrome.py` (the lookup of the separate
build the `chrome` channel draws in, which needs the shared Playwright on that runner), the shared
Playwright's settings and `vendor-score.py` itself) and
`vendor-manifest.json`, each file's hash as claude-config had it. `check` compares the folder with its
manifest everywhere, CI included, which catches a hand edit, a missing file or a stranger in the
folder; and, wherever claude-config's copy is on disk (`~/.claude`, or `--against <score folder>`),
with that too, which catches claude-config having moved on. In CI it says it did not compare with
claude-config rather than claiming to. Exit 0 matches, 1 drift (each file named, and the command that
refreshes the copy), 2 could not check. CI never fetches claude-config to compare, since every change
to the score here would then fail the app's next unrelated pull request; refreshing is a deliberate
change made on a Mac.
