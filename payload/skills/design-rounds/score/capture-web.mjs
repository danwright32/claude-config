#!/usr/bin/env node
// capture-web.mjs: the web adapter of the design match score (claude-config#1364).
//
//   node capture-web.mjs --design <settled.html> --build <fixture route URL> --out <capture folder>
//        [--fixture <fixture.json>] [--checks <checks.js>] [--storage <state.json>]
//        [--channel chrome|bundled] [--repo <app checkout>] [--perturb <css>] [--ready <selector>]
//        [--reads-from "<command>"] [--design-only]
//
// Draws every frame the settled design declares twice, in one browser at the frame's own width:
// the design's own frame (the whole document the settled file gives for it from
// designFrameDocument(<id>), drawn as a page of its own) and the built page's fixture route
// (<build>?frame=<id>, which the app renders from the same committed fixture, in development only).
// The design side is a page of its own rather than the frame inside the settled file, since a
// picture taken inside an iframe has the iframe's height as its viewport, which moved a sticky
// sidebar in Slate's trial. It runs the design's decision
// checks on both, writes the capture design_score.py reads, and then scores it, exiting with the
// score's own code: 0 matched, 1 not matched yet, 2 no score.
//
// Learned in Slate's first trial (slate#3934, #3946) and kept here:
//   - both sides drawn by the same browser with deterministic rasterisation, since the GPU drew
//     striped gradients a few levels differently between two renders of one frame (99.9% one run
//     in three);
//   - a picture taken when fonts are decoded, two frames painted and the pointer parked off the page,
//     never after a fixed wait (L290), which made two renders of one frame differ;
//   - one signed in context for the run, closed with the browser, when the page needs a session;
//   - the design's own checks run on the design's frame as the positive control, so a check that
//     fails on the design is reported as a wrong check, not a wrong build;
//   - --perturb <css> changes the built side on purpose, the negative control (L1);
//   - --ready <selector> waits for the built page to show its content before the picture: a streamed
//     page fired load before its content arrived on a slow runner, and CI pictured the loading
//     placeholder at 12.9% where every other run read 100% (slate#3947). A page that never
//     shows it within READY_TIMEOUT_MS is recorded as not loaded, which the score reads as no score.
//
// THE CHECKS are <design stem>.checks.js beside the design unless --checks names another: a script
// that sets window.DESIGN_CHECKS = [{id: "D1", frames: ["f1"], check(doc, ctx) -> {ok, detail}}],
// one entry per decision the map says is verified by a check. ctx is {frame, fixture}: the frame's
// id and the committed fixture's data, so both sides are checked against the same numbers. A check
// reads only what both sides share (text, roles, data attributes, computed colours), never a styling
// class, since the build draws with its own stylesheet.
//
// WHAT THE PREVIEW READS (claude-config#4474). --reads-from names the app's own command that prints,
// as a JSON list, every file the built page's fixture route pulls in: its components, styles and
// tokens, and whatever else decides what it draws. Which files those are differs with each app's
// bundler, so the app's tooling lists them and nothing here guesses it. The close gate carries a
// score to other code only where none of these files differs, so the list is held to three things:
//   - it is made HERE, for the commit drawn: the command is run in the checkout (--repo) by this
//     capture, never read from a file, which could have been written on another commit. A checkout
//     with uncommitted changes is not listed at all, and one that moved or changed while the capture
//     ran has its list left out; either is said in the capture's notes, and the score then counts
//     only on the code it was measured on;
//   - each path is a file git tracks in the checkout, written from the root of the repository as git
//     names it, since a file git does not hold is one whose change could never be seen. A tracked
//     link on the way to a file is recorded beside the file, so pointing it elsewhere is seen;
//   - it is checked against what was seen: every file the built page asked its own server for that
//     maps to a tracked file (a file under the app's public folder, a source file a dev server
//     serves by its path) must be on it, or the capture stops, naming the file, before it writes capture.json
//     (the frames it already drew stay in the output folder).
//     A bundle the server builds maps to no file, so this catches a list that is short, never
//     proves one whole.
// Recorded with it, without being asked for: the adapter's own inputs (the settled design, the checks
// file, the fixture), and the tracked package file, lockfiles and bundler and styling settings in the
// app's folder and the folders above it, which decide what every listed file is built into, and the
// tracked index.html in the app's folder, which a Vite app serves as "/". With no --reads-from no
// list is recorded. An npm script is named as `npm run -s <script>`: plain `npm run` prints a banner
// on standard output, which breaks the JSON.
//
// PLAYWRIGHT, in this order (claude-config#1385), and which one drew is recorded in the capture:
//   1. the app's own, resolved from the app checkout (--repo, default the current folder), as Slate has;
//   2. DESIGN_SCORE_PLAYWRIGHT, a path to a playwright package; one naming nothing is refused, never
//      passed over for another;
//   3. the one shared install on this Mac, where install-playwright.sh puts it (shared-playwright.json
//      names the version and the folder under HOME, outside ~/.claude), with its Chromium beside it.
// With none of them it exits 2 naming the install command, so the design side is never skipped and
// an unmeasured score never reads as matched. Nothing is installed here.
import { createRequire } from "node:module";
import { spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync, existsSync, realpathSync, statSync, lstatSync, readlinkSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, isAbsolute, relative, resolve, join, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SCORE = join(HERE, "design_score.py");
const PIN_FILE = join(HERE, "shared-playwright.json");
const INSTALLER = join(HERE, "install-playwright.sh");
const DEFAULT_HEIGHT = 900;
const DEFAULT_WIDTH = 1280;
// How long a built page may take to show its --ready content: the bound Slate's trial used (#3947).
const READY_TIMEOUT_MS = 30_000;
// How long the app's lister (--reads-from) may run before the capture stops waiting on it.
const LISTER_TIMEOUT_MS = 120_000;
// What decides how every listed file is built, so recorded with any list where git tracks it, in the
// app's folder and each folder above it: the package file, the lockfiles, and the settings of the
// bundlers and styling tools a web app is commonly built with.
const SETTINGS_EXTENSIONS = ["js", "mjs", "cjs", "ts", "mts", "cts"];
export const BUILD_SETTINGS = [
  "package.json", "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "pnpm-workspace.yaml",
  "bun.lock", "bun.lockb", "tsconfig.json", "jsconfig.json", ".babelrc", ".postcssrc", ".postcssrc.json", ".browserslistrc",
  ...["next", "vite", "tailwind", "postcss", "webpack", "rollup", "babel", "svelte", "astro", "nuxt", "remix"]
    .flatMap((tool) => SETTINGS_EXTENSIONS.map((ext) => `${tool}.config.${ext}`)),
];
// Deterministic rasterisation, measured in Slate's trial (see above).
export const LAUNCH_ARGS = ["--disable-gpu", "--force-color-profile=srgb", "--disable-partial-raster",
  "--disable-lcd-text", "--font-render-hinting=none"];

/**
 * The Chrome the "chrome" channel draws in, from headless_chrome.py, the one lookup every hidden Chrome
 * is found by (claude-config#2191), beside this file here and in a vendored copy alike: a separate
 * build, never the Google Chrome Dan uses, whose hidden copies checked in with macOS as
 * com.google.Chrome and took his click on Chrome in the Dock. Throws its refusal, naming the install
 * command, when there is none.
 */
export function findHiddenChrome({ here = HERE, env = process.env, run = spawnSync } = {}) {
  const p = run("python3", [join(here, "headless_chrome.py")], { encoding: "utf8", env });
  if (p.error) throw new Error(`the hidden Chrome could not be looked up: python3 did not run (${p.error.message})`);
  if (p.status !== 0) throw new Error(`${(p.stderr || "").trim() || "headless_chrome.py found no hidden Chrome"}; or draw with --channel bundled, Playwright's own Chromium`);
  return p.stdout.trim();
}

/** headless-dom.sh: beside this file in a vendored copy, one folder up in claude-config's. */
export function findHeadlessDom(here = HERE) {
  const found = [join(here, "headless-dom.sh"), join(here, "..", "headless-dom.sh")].find((p) => existsSync(p));
  if (!found) throw new Error(`headless-dom.sh is not beside ${here} or one folder up, so Chrome cannot be started without leaving a copy of itself behind (claude-config#1537); copy the score again with vendor-score.py`);
  return found;
}

/**
 * The options every Chrome this score draws in is launched with (claude-config#1537). Google Chrome
 * copies its app bundle into a per user folder each time it starts and removes the copy only on a
 * quit it finishes itself, so a run killed, or whose close was cut short under load, left one behind:
 * 19 from two full suite runs on 2026-10-22, every one from here. So "chrome" is run through
 * headless-dom.sh in Chrome's place (HEADLESS_DOM_EXEC), which starts it with the copy switched off,
 * folded into Playwright's own --disable-features; "bundled" is Playwright's own Chromium, which makes
 * no copy (measured the same day) and is launched as it was. check-chrome-launches.py fails on a real
 * Chrome launched any other way. Since claude-config#2191 the Chrome "chrome" runs is the separate
 * build findHiddenChrome gives, never Google Chrome, and headless-dom.sh refuses Google Chrome too.
 */
export function chromeLaunchOptions(channel, args, { here = HERE, env = process.env, find = findHiddenChrome } = {}) {
  if (channel !== "chrome") return { args };
  const headlessDom = findHeadlessDom(here);
  const chrome = find({ here, env });
  return { executablePath: headlessDom, args, env: { ...env, HEADLESS_DOM_EXEC: "1", HEADLESS_DOM_CHROME: chrome } };
}

/** Every Chrome this score draws in, started one way (claude-config#1537). */
export function launchChrome(pw, channel, args) {
  return pw.chromium.launch(chromeLaunchOptions(channel, args));
}

export function parseArgs(argv) {
  const want = { "--design": "design", "--build": "build", "--out": "out", "--fixture": "fixture",
    "--checks": "checks", "--storage": "storage", "--channel": "channel", "--repo": "repo", "--perturb": "perturb", "--ready": "ready",
    "--reads-from": "readsFrom" };
  const o = { channel: "chrome", designOnly: false };
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--design-only") { o.designOnly = true; continue; }
    if (!(a in want)) throw new Error(`unknown argument ${a}`);
    const v = argv[i + 1];
    if (v === undefined || v.startsWith("--")) throw new Error(`${a} needs a value`);
    o[want[a]] = v; i++;
  }
  if (!o.design || !o.out || (!o.build && !o.designOnly)) {
    throw new Error("usage: capture-web.mjs --design <settled.html> --build <fixture route URL> --out <capture folder> [--fixture <json>] [--checks <checks.js>] [--storage <state.json>] [--channel chrome|bundled] [--repo <checkout>] [--perturb <css>] [--ready <selector>] [--reads-from \"<command>\"] [--design-only]");
  }
  if (o.channel !== "chrome" && o.channel !== "bundled") throw new Error("--channel is chrome or bundled");
  return o;
}

/** The frames the settled design declares, read by the score's own reader so the two never differ. */
export function designFrames(design, run = spawnSync) {
  const p = run("python3", [SCORE, "frames", design], { encoding: "utf8" });
  if (p.status !== 0) throw new Error(`the design's frames could not be read: ${(p.stdout || "") + (p.stderr || "")}`.trim());
  return JSON.parse(p.stdout).frames;
}

/** The frame's URL on either side: the same id, as ?frame=<id>, kept beside any query it had. */
export function frameUrl(base, id) {
  const url = new URL(base);
  url.searchParams.set("frame", id);
  return url.toString();
}

/** Runs the checks for one frame in the page, each in its own try, so one throwing is reported by
 * name and the rest still run. A page the checks could not be loaded into is one result that threw.
 *
 * The checks file is evaluated as source through the browser's own tooling, never added as an inline
 * script tag, which a page served with script-src 'self' refuses (PET's are, claude-config#1411). The
 * page's policy is left switched on: a context made with bypassCSP also draws what the policy refuses
 * (an inline style under style-src 'self', measured), so the picture would no longer be what a browser
 * shows. The newline ends a last line comment, and void 0 keeps the file's last value (the checks,
 * functions and all) from being sent back. */
export async function runChecks(page, checksSrc, frame, fixture) {
  if (checksSrc === null) return [];
  try {
    await page.evaluate(`${checksSrc}\n;void 0`);
    return await page.evaluate(({ frame, fixture }) => {
      const all = window.DESIGN_CHECKS;
      if (!Array.isArray(all)) return [{ id: "checks", ok: false, detail: "the checks file sets no window.DESIGN_CHECKS list", threw: true }];
      return all.filter((c) => Array.isArray(c.frames) && c.frames.includes(frame)).map((c) => {
        try {
          const r = c.check(document, { frame, fixture });
          // A check that answers nothing measured nothing: it is reported as having thrown, which
          // the score reads as no score, rather than as a failure or a malformed entry.
          if (!r || typeof r.ok !== "boolean") {
            return { id: c.id, ok: false, detail: "the check answered no {ok, detail}", threw: true };
          }
          return { id: c.id, ok: r.ok, detail: String(r.detail || "") };
        } catch (e) {
          return { id: c.id, ok: false, detail: String(e && e.message ? e.message : e), threw: true };
        }
      });
    }, { frame, fixture });
  } catch (e) {
    return [{ id: "checks", ok: false, detail: `the checks could not be run: ${String(e).split("\n")[0]}`, threw: true }];
  }
}

/** Waits on what the picture depends on, never on the clock (L290). */
export async function settle(page, width) {
  await page.mouse.move(width - 1, 1);
  await page.evaluate(async () => {
    await document.fonts.ready;
    await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
  });
}

export function gitState(dir, run = spawnSync) {
  const head = run("git", ["-C", dir, "rev-parse", "HEAD"], { encoding: "utf8" });
  const status = run("git", ["-C", dir, "status", "--porcelain"], { encoding: "utf8" });
  return {
    commit: head.status === 0 ? head.stdout.trim() : null,
    dirty: status.status === 0 ? status.stdout.trim() !== "" : null,
  };
}

/**
 * What every adapter drawing a settled HTML design shares (the web adapter here, the terminal adapter
 * in capture-terminal.mjs, claude-config#1414): the checks and fixture read once, the settled file
 * opened once, and each frame's design side drawn and checked. One drawing of the design's side, so
 * the two adapters can never picture or check a design differently.
 */
export async function openDesign(o, browser) {
  const design = resolve(o.design);
  const out = resolve(o.out);
  mkdirSync(out, { recursive: true });
  const checksPath = o.checks ? resolve(o.checks) : design.replace(/\.html?$/, "") + ".checks.js";
  const checksSrc = existsSync(checksPath) ? readFileSync(checksPath, "utf8") : null;
  const fixture = o.fixture ? JSON.parse(readFileSync(resolve(o.fixture), "utf8")) : null;
  const notes = [];
  if (checksSrc === null) notes.push(`no checks file at ${checksPath}, so no decision was checked`);
  // The settled file itself, open once, asked for each frame's whole document.
  const source = await browser.newPage({ viewport: { width: DEFAULT_WIDTH, height: DEFAULT_HEIGHT } });
  await source.goto(pathToFileURL(design).toString());
  if (!(await source.evaluate(() => typeof window.designFrameDocument === "function"))) {
    await source.close();
    throw new Error(`the settled design ${design} gives no designFrameDocument(id), so its frames cannot be drawn on their own; make it with the design rounds skill's make-settled.py`);
  }
  return { design, out, checksSrc, checksPath: checksSrc === null ? null : checksPath, fixture, notes, source };
}

/**
 * What the app's lister printed, run by a shell in the checkout `repo`. Throws when it fails. The
 * shell leads a process group of its own, and a lister stopped by its time or a signal has that whole
 * group killed, since the time limit alone stops only the shell and leaves what it started running.
 */
export function runLister(command, repo, run = spawnSync, { timeoutMs = LISTER_TIMEOUT_MS, kill = process.kill } = {}) {
  const p = run(command, { shell: true, cwd: repo, encoding: "utf8", timeout: timeoutMs, maxBuffer: 1 << 28, detached: true });
  if ((p.error || p.signal) && Number.isInteger(p.pid) && p.pid > 0) {
    try { kill(-p.pid, "SIGKILL"); } catch { /* the group has already ended */ }
  }
  if (p.error || p.status !== 0) {
    const how = p.error ? String(p.error.message || p.error).split("\n")[0] : `it ended with ${p.status === null ? `signal ${p.signal}` : p.status}`;
    const said = (p.stderr || "").trim().split("\n")[0];
    throw new Error(`--reads-from: \`${command}\`, run in ${repo}, did not list the files the preview reads: ${how}${said ? `: ${said}` : ""}`);
  }
  return p.stdout;
}

/**
 * Every tracked link `abs` passes through on its way to the file it names, each as git names it:
 * git holds a link as a file of its own, whose content is where it points, so the file a link leads
 * to can become another file with no change to either file.
 */
function trackedLinks(abs, root, tracked) {
  const found = [];
  let path = abs;
  for (let hops = 0; hops < 40; hops++) {
    const parts = path.split(sep).filter(Boolean);
    let at = sep;
    let next = null;
    for (let i = 0; i < parts.length && next === null; i++) {
      const here = join(at, parts[i]);
      let isLink = false;
      try { isLink = lstatSync(here).isSymbolicLink(); } catch { return found; }
      if (!isLink) { at = here; continue; }
      // Everything above `here` has been walked and is no link, so this is the link's own place.
      const name = relative(root, here).split(sep).join("/");
      if (tracked.has(name)) found.push(name);
      next = resolve(at, readlinkSync(here), ...parts.slice(i + 1));
    }
    if (next === null) return found;
    path = next;
  }
  return found;
}

/**
 * The files a capture reads (claude-config#4474), each as git names it from the root of the app's
 * checkout, sorted and once each: what the app's lister `command` prints when run in `repo`, `own`
 * (the adapter's own inputs as [path, what it is]), every tracked link on the way to one of those, and
 * the tracked BUILD_SETTINGS files in the app's folder and above it, and the app folder's tracked
 * index.html. Throws, naming the file, on a
 * lister that fails, a list that is not one, a path that is no file in the checkout, and a file git
 * does not track: the close gate compares these files between two commits, so one git does not hold
 * could change unseen. Returned with the checkout's root, the app's folder in it and the set of
 * tracked files, which reading the built page's requests against the list needs.
 */
export function captureReads({ repo, command, own = [] }, deps = {}) {
  const run = deps.run || spawnSync;
  const top = run("git", ["-C", repo, "rev-parse", "--show-toplevel"], { encoding: "utf8" });
  if (top.status !== 0) throw new Error(`--reads-from needs the app's checkout, and ${repo} is not inside a git repository, so the files the preview reads cannot be written as git names them; pass --repo`);
  const root = realOrSame(top.stdout.trim());
  const printed = (deps.runLister || runLister)(command, repo);
  let listed;
  try { listed = JSON.parse(printed); } catch (e) {
    throw new Error(`--reads-from: \`${command}\` did not print JSON (${String(e.message || e).split("\n")[0]}); it prints one JSON list of paths and nothing else`);
  }
  if (!Array.isArray(listed) || listed.some((p) => typeof p !== "string" || p === "")) throw new Error(`--reads-from: what \`${command}\` printed is not a JSON list of paths`);
  if (listed.length === 0) throw new Error(`--reads-from: \`${command}\` lists no file, and a preview reads at least the page it draws`);
  // The whole index in one call, matched by name: a path may hold characters git reads as a pattern
  // (a Next.js folder is named [team]), and a long list as arguments could pass the shell's limit.
  const ls = run("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8", maxBuffer: 1 << 28 });
  if (ls.status !== 0) throw new Error(`the files git tracks in ${root} could not be listed (${(ls.stderr || "").trim().split("\n")[0] || `git ended with ${ls.status}`}), so what --reads-from listed could not be checked`);
  const tracked = new Set(ls.stdout.split("\0"));
  const names = new Set();
  const add = (path, what) => {
    const abs = isAbsolute(path) ? path : join(root, path);
    if (!existsSync(abs) || !statSync(abs).isFile()) throw new Error(`--reads-from lists ${path}, which is not a file in the checkout ${root}; it writes each path from the root of the repository, as git names it`);
    const rel = relative(root, realOrSame(abs));
    if (rel.startsWith("..") || isAbsolute(rel)) throw new Error(`${what} ${path} is outside the checkout ${root}, so git cannot say whether it changed there`);
    const name = rel.split(sep).join("/");
    if (!tracked.has(name)) throw new Error(`${what} ${name} is not a file git tracks in ${root}, so a change to it could never be seen; list the tracked file it is made from in its place (for an installed package, the lockfile)`);
    names.add(name);
    for (const link of trackedLinks(abs, root, tracked)) names.add(link);
  };
  for (const [path, what] of own) add(path, what);
  for (const path of listed) add(path, "the listed file");
  const inApp = relative(root, realOrSame(repo));
  const app = inApp.startsWith("..") || isAbsolute(inApp) ? "" : inApp.split(sep).join("/");
  const folders = app === "" ? [""] : app.split("/").map((_, i, all) => all.slice(0, all.length - i).join("/") + "/").concat("");
  for (const folder of folders) for (const file of BUILD_SETTINGS) if (tracked.has(folder + file)) names.add(folder + file);
  // Vite serves the page from the app's own index.html, requested as "/", which no request names.
  if (tracked.has(folders[0] + "index.html")) names.add(folders[0] + "index.html");
  return { names: [...names].sort(), root, app, tracked };
}

/**
 * The tracked files the built page asked its own server for that `reads.names` leaves off, each as
 * git names it. A request is read three ways, as a web app's server maps a URL to a file: the path
 * under the app's folder (a dev server serving a source file), the path under the app's public
 * folder, and an absolute path after /@fs/ (Vite's). A request to another site, and one that maps
 * to no tracked file (a bundle the server built), names nothing.
 */
export function requestsOffTheList(urls, build, reads) {
  let origin;
  try { origin = new URL(build).origin; } catch { return []; }
  const { names, root, app, tracked } = reads;
  const listed = new Set(names);
  const under = app === "" ? "" : app + "/";
  const missing = new Set();
  for (const url of new Set(urls)) {
    let asked;
    try { asked = new URL(url); } catch { continue; }
    if (asked.origin !== origin) continue;
    const spellings = new Set([asked.pathname]);
    // A path that is not valid percent encoding is still read as it is written.
    try { spellings.add(decodeURIComponent(asked.pathname)); } catch { /* read as written only */ }
    for (const spelled of spellings) {
      const path = spelled.replace(/^\/+/, "");
      if (path === "" || path.split("/").includes("..")) continue;
      const candidates = [under + path, `${under}public/${path}`];
      if (path.startsWith("@fs/")) {
        const rel = relative(root, realOrSame(sep + path.slice(4)));
        if (!rel.startsWith("..") && !isAbsolute(rel)) candidates.push(rel.split(sep).join("/"));
      }
      for (const name of candidates) if (tracked.has(name) && !listed.has(name)) missing.add(name);
    }
  }
  return [...missing].sort();
}

/**
 * What kept the design's own frame from being drawn whole, or null when nothing did (claude-config#1539):
 * the report its document leaves as window.DR_FRAME, read in the settled file's own words, from its
 * designFrameTrouble, the reading its page says beside the frame, so the score and the page never word a
 * frame differently. A settled file with no reader whose frames do report was written before it, and is
 * said once in the notes, never read as whole; a design made by hand reports nothing and is drawn as
 * before. The report is copied to plain values, since it may carry the frame's own functions. The
 * terminal adapter reads its built side, the design's frame with the mod's band in it, through this too,
 * so the frame's report has this one reader (claude-config#1581).
 */
export async function designTrouble(d, dpage) {
  const report = await dpage.evaluate(() => {
    const r = window.DR_FRAME;
    return r ? { built: !!r.built, why: String(r.why || ""), noSlot: !!r.noSlot, shownWhy: r.shownWhy ? String(r.shownWhy) : "" } : null;
  }, { designReport: true });
  const trouble = await d.source.evaluate(({ troubleOf }) => (typeof window.designFrameTrouble === "function"
    ? window.designFrameTrouble(troubleOf) : undefined), { troubleOf: report });
  if (trouble === undefined) {
    if (report && !d.saidNoReader) {
      d.saidNoReader = true;
      d.notes.push(`the settled design ${d.design} gives no designFrameTrouble, so whether its builder drew each frame whole was not read; write it again with make-settled.py`);
    }
    return null;
  }
  return trouble ? String(trouble) : null;
}

/** Draws one frame's design side at its own width and runs the checks on it: its row, its document,
 * and the viewport and screenshot options the build side is drawn with too. */
export async function drawDesignFrame(d, browser, f) {
  const viewport = { width: f.width, height: f.height || DEFAULT_HEIGHT };
  const shot = { fullPage: !f.height, animations: "disabled", caret: "hide" };
  const row = { id: f.id, designImage: `${f.id}-design.png`, builtImage: `${f.id}-built.png` };
  const doc = await d.source.evaluate((id) => window.designFrameDocument(id), f.id);
  const dpage = await browser.newPage({ viewport });
  try {
    await dpage.setContent(doc, { waitUntil: "load" });
    await settle(dpage, f.width);
    // Still pictured and checked, for whoever looks; the score reads it as no score (claude-config#1539).
    const trouble = await designTrouble(d, dpage);
    if (trouble) row.designError = trouble;
    writeFileSync(join(d.out, row.designImage), await dpage.screenshot(shot));
    row.designChecks = await runChecks(dpage, d.checksSrc, f.id, d.fixture);
  } finally {
    await dpage.close();
  }
  return { row, doc, viewport, shot };
}

/**
 * Draws every frame and writes the capture. `browser` is a Playwright browser (or a stand in with
 * the same few calls), so this can be exercised without one.
 */
export async function capture(o, browser, frames, deps = {}) {
  const d = await openDesign(o, browser);
  const { design, out, checksSrc, fixture, notes, source } = d;
  // Before a frame is drawn: a list that cannot be recorded is known now, and drawing first would
  // spend the whole capture to find it out.
  const repo = resolve(o.repo || process.cwd());
  const readGit = deps.gitState || gitState;
  let reads = null;
  let listedAt = null;
  if (o.readsFrom && !o.designOnly) {
    listedAt = readGit(repo);
    if (listedAt.commit === null || listedAt.dirty === null) {
      notes.push(`the checkout ${repo} could not be read as a commit with nothing uncommitted, so the files its preview reads were not listed, and this score counts only on the code it was measured on`);
    } else if (listedAt.dirty) {
      // A list made here would describe files no commit holds, and the close gate takes no score
      // drawn from such a checkout either.
      notes.push(`the checkout ${repo} has uncommitted changes, so the files its preview reads were not listed: a list made there describes no commit`);
    } else {
      const own = [[design, "the settled design"]];
      if (d.checksPath) own.push([d.checksPath, "the checks file"]);
      if (o.fixture) own.push([resolve(o.fixture), "the fixture"]);
      try {
        reads = captureReads({ repo, command: o.readsFrom, own }, { runLister: deps.runLister });
      } catch (e) {
        await source.close();
        throw e;
      }
    }
  }
  const asked = [];
  const ctxBuilt = o.storage && !o.designOnly ? await browser.newContext({ storageState: resolve(o.storage) }) : null;
  const rows = [];
  for (const f of frames) {
    const { row, viewport, shot } = await drawDesignFrame(d, browser, f);
    if (o.designOnly) { rows.push(row); continue; }

    const bpage = ctxBuilt ? await ctxBuilt.newPage() : await browser.newPage({ viewport });
    try {
      if (ctxBuilt) await bpage.setViewportSize(viewport);
      // Heard from before the page is asked for, so nothing it pulls in is missed.
      if (reads) bpage.on("request", (request) => asked.push(request.url()));
      // A page that could not be loaded at all is no score; a page the server answered, an error
      // page included, is a page that does not match yet (L11).
      let err = await bpage.goto(frameUrl(o.build, f.id)).then(() => null, (e) => String(e).split("\n")[0]);
      // Its content, never its loading placeholder: waited on as a condition, not a time (L290).
      if (!err && o.ready) {
        err = await bpage.waitForSelector(o.ready, { timeout: READY_TIMEOUT_MS }).then(() => null,
          (e) => e && e.name === "TimeoutError"
            ? `the page never showed ${o.ready} within ${Math.round(READY_TIMEOUT_MS / 1000)}s`
            // A bad selector or a page that crashed is said as itself, never as a slow page (L11).
            : `waiting for ${o.ready} failed: ${String(e).split("\n")[0]}`);
      }
      if (err) {
        row.builtError = err;
        row.checks = [];
      } else {
        await settle(bpage, f.width);
        if (o.perturb) { await bpage.addStyleTag({ content: o.perturb }); await settle(bpage, f.width); }
        writeFileSync(join(out, row.builtImage), await bpage.screenshot(shot));
        row.checks = await runChecks(bpage, checksSrc, f.id, fixture);
      }
    } finally {
      await bpage.close();
    }
    rows.push(row);
  }
  await source.close();
  if (ctxBuilt) await ctxBuilt.close();
  if (reads) {
    const missing = requestsOffTheList(asked, o.build, reads);
    if (missing.length) {
      const one = missing.length === 1;
      throw new Error(`the built page asked its server for ${missing.slice(0, 10).join(", ")}${missing.length > 10 ? ` and ${missing.length - 10} more` : ""}: ${one ? "a file" : `${missing.length} files`} git tracks that ${one ? "is" : "are"} not on the list \`${o.readsFrom}\` printed, so a score carried on that list could pass over a change to what the page draws; make the command list every file the preview reads, then capture again`);
    }
  }
  const git = readGit(repo);
  if (reads && (git.commit !== listedAt.commit || git.dirty !== false)) {
    notes.push(`the checkout ${repo} changed while the capture ran (it was at ${listedAt.commit.slice(0, 7)} with nothing uncommitted when the files its preview reads were listed, and is ${git.commit === listedAt.commit ? "there with uncommitted changes" : `at ${String(git.commit).slice(0, 7)}`} now), so the list is left out: it may describe another commit than the one drawn`);
    reads = null;
  }
  const cap = {
    format: "design-capture", version: 1, platform: "web", designFile: design,
    build: o.designOnly ? null : o.build, commit: git.commit, dirty: git.dirty, playwright: o.playwright || null,
    capturedAt: new Date().toISOString().replace(/\.\d+Z$/, "Z"), frames: rows, notes,
  };
  if (reads) cap.reads = reads.names;
  writeFileSync(join(out, "capture.json"), JSON.stringify(cap, null, 1));
  return cap;
}

function realOrSame(p) { try { return realpathSync(p); } catch { return resolve(p); } }

function packageVersion(dir) {
  try { return JSON.parse(readFileSync(join(dir, "package.json"), "utf8")).version || null; } catch { return null; }
}

/**
 * Which Playwright draws the design: the app's own, then DESIGN_SCORE_PLAYWRIGHT, then the shared
 * install. Returns {from, path, version, browsersPath}; browsersPath is set only for the shared
 * install, whose Chromium sits beside it rather than in Playwright's default cache. Throws, naming
 * the install command, when there is none.
 */
export function findPlaywright({ repo, env = process.env, home = homedir() }) {
  let pin;
  try { pin = JSON.parse(readFileSync(PIN_FILE, "utf8")); } catch (e) {
    throw new Error(`the shared Playwright's settings could not be read from ${PIN_FILE} (${String(e).split("\n")[0]})`);
  }
  const sharedRoot = join(home, pin.root);
  const sharedPkg = join(sharedRoot, "node_modules", "playwright");
  // Compared as real paths: node resolves a package through symlinks (macOS's /var is /private/var).
  const found = (from, path) => ({ from, path, version: packageVersion(path),
    browsersPath: realOrSame(path) === realOrSame(sharedPkg) ? join(sharedRoot, "browsers") : null });

  let own = null;
  try { own = dirname(createRequire(join(resolve(repo), "package.json")).resolve("playwright")); } catch { own = null; }
  if (own) return found("app", own);

  const named = env.DESIGN_SCORE_PLAYWRIGHT;
  if (named) {
    if (!existsSync(join(resolve(named), "package.json"))) {
      throw new Error(`DESIGN_SCORE_PLAYWRIGHT names ${named}, which holds no Playwright package; point it at one, or unset it to use the shared install`);
    }
    return found("env", resolve(named));
  }
  if (existsSync(join(sharedPkg, "package.json"))) return found("shared", sharedPkg);

  const installer = existsSync(INSTALLER) ? INSTALLER : "~/.claude/skills/design-rounds/score/install-playwright.sh";
  throw new Error(`no Playwright to draw the design with: the app at ${resolve(repo)} has none, DESIGN_SCORE_PLAYWRIGHT is not set, and the shared install is not at ${sharedPkg}. Install it with: bash ${installer}`);
}

export function loadPlaywright(found) {
  // Read by Playwright when it loads, so it is set before the require.
  if (found.browsersPath && !process.env.PLAYWRIGHT_BROWSERS_PATH) process.env.PLAYWRIGHT_BROWSERS_PATH = found.browsersPath;
  return createRequire(join(found.path, "package.json"))(found.path);
}

async function main() {
  let o;
  try { o = parseArgs(process.argv); } catch (e) { console.error(`capture-web: ${e.message}`); return 2; }
  let pw;
  try {
    const found = findPlaywright({ repo: o.repo || process.cwd() });
    pw = loadPlaywright(found);
    o.playwright = { from: found.from, path: found.path, version: found.version };
    console.error(`capture-web: drawing with Playwright ${found.version || "(version unknown)"}, the ${{ app: "app's own", env: "one DESIGN_SCORE_PLAYWRIGHT names", shared: "shared install" }[found.from]}, at ${found.path}`);
  } catch (e) {
    console.error(`capture-web: could not score: ${String(e.message || e).split("\n")[0]}`);
    return 2;
  }
  const frames = designFrames(o.design);
  const browser = await launchChrome(pw, o.channel, LAUNCH_ARGS);
  try {
    await capture(o, browser, frames);
  } finally {
    await browser.close();
  }
  if (o.designOnly) {
    console.log(`capture-web: drew the design's ${frames.length} frame(s) into ${o.out}; the platform's own test draws the build side`);
    return 0;
  }
  const s = spawnSync("python3", [SCORE, "score", o.out], { stdio: "inherit" });
  return s.status === null ? 2 : s.status;
}

// Run directly, as opposed to imported by the tests. Compared as real paths: node gives
// import.meta.url the script's real path but argv[1] the path as typed, so through a symlink (macOS's
// /var is /private/var) a plain comparison never matched and the adapter exited 0 having drawn nothing.
if (process.argv[1] && realOrSame(resolve(process.argv[1])) === realOrSame(fileURLToPath(import.meta.url))) {
  // Anything unexpected is no score, exit 2: left to node it exits 1, which reads as "not matched yet".
  main().then((code) => process.exit(code), (e) => { console.error(`capture-web: could not score: ${String(e)}`); process.exit(2); });
}
