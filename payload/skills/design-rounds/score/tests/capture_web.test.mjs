// The web adapter's own logic, against a stand in browser, so it runs wherever node does (CI
// included) with no Playwright and no Chrome. The real browser run is in test-score-adapters.sh.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, readFileSync, realpathSync, symlinkSync, writeFileSync, existsSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { capture, chromeLaunchOptions, findHiddenChrome, findPlaywright, frameUrl, parseArgs, runChecks, runLister } from "../capture-web.mjs";

const SCORE_DIR = join(dirname(fileURLToPath(import.meta.url)), "..");
const PIN = JSON.parse(readFileSync(join(SCORE_DIR, "shared-playwright.json"), "utf8"));

const PNG = Buffer.from("89504e470d0a1a0a", "hex");

/** A stand in browser: records every page's viewport, what it drew and its screenshot options. */
// reports: {frame id: the DR_FRAME report its design document leaves}, none when left out, as a
// document made by hand has; reader: the settled file's designFrameTrouble, none when left out, as a
// file made by hand or before claude-config#1539 has. requests: the URLs a built page asks for as it
// loads, handed to whoever listens for its requests, as Playwright hands them.
function fakeBrowser({ failBuilt = null, checks = null, noFrames = false, neverReady = false, reports = null, reader = null, requests = [] } = {}) {
  const log = [];
  const page = (viewport) => {
    const me = { viewport, url: null, content: null, shots: [], scripts: [], waited: [], steps: [], heard: [] };
    log.push(me);
    return {
      on: (event, fn) => { me.heard.push([event, fn]); },
      goto: async (url) => {
        me.url = url;
        if (failBuilt && !url.startsWith("file:")) throw new Error(failBuilt);
        if (!url.startsWith("file:")) for (const [event, fn] of me.heard) if (event === "request") for (const u of [url, ...requests]) fn({ url: () => u });
      },
      setContent: async (doc) => { me.content = doc; },
      mouse: { move: async () => {} },
      evaluate: async (fn, arg) => {
        // The checks file, evaluated as source; a script tag is refused, as a strict policy refuses it.
        if (typeof fn === "string") { me.scripts.push(fn); return undefined; }
        if (arg && typeof arg === "object" && "designReport" in arg) {
          const id = /frame (\w+)/.exec(me.content || "");
          return reports && id && reports[id[1]] !== undefined ? reports[id[1]] : null;
        }
        if (arg && typeof arg === "object" && "troubleOf" in arg) return reader ? reader(arg.troubleOf) : undefined;
        if (arg && typeof arg === "object" && "frame" in arg) {
          return checks ? checks(arg.frame, me.content !== null ? "design" : "built") : [];
        }
        if (typeof arg === "string") return `<!doctype html><p>frame ${arg}</p>`;
        return !noFrames;
      },
      waitForSelector: async (selector, opts) => {
        me.waited.push([selector, opts && opts.timeout]);
        me.steps.push("ready");
        if (neverReady === "crash") throw new Error("Target page, context or browser has been closed");
        if (neverReady) throw Object.assign(new Error(`Timeout ${opts && opts.timeout}ms exceeded waiting for ${selector}`), { name: "TimeoutError" });
      },
      screenshot: async (opts) => { me.shots.push(opts); me.steps.push("shot"); return PNG; },
      addScriptTag: async () => { throw new Error("page.addScriptTag: Executing inline script violates the following Content Security Policy directive 'script-src 'self''"); },
      addStyleTag: async () => {},
      setViewportSize: async (v) => { me.viewport = v; },
      close: async () => { me.closed = true; },
    };
  };
  return {
    log,
    newPage: async ({ viewport } = {}) => page(viewport),
    newContext: async () => ({ newPage: async () => page(null), close: async () => {} }),
  };
}

function setup() {
  const dir = mkdtempSync(join(tmpdir(), "capture-web-test."));
  writeFileSync(join(dir, "settled.html"), "<!doctype html><p>design</p>");
  writeFileSync(join(dir, "settled.checks.js"), "window.DESIGN_CHECKS = [];");
  writeFileSync(join(dir, "fixture.json"), JSON.stringify({ advisors: 3 }));
  return dir;
}
const FRAMES = [{ id: "f1", title: "Tomorrow", width: 1280 }, { id: "f2", title: "Phone", width: 390, height: 844 }];
const GIT = () => ({ commit: "a".repeat(40), dirty: false });
const drawn = (b) => b.log.slice(1);  // every page after the settled file itself

test("the frame's id is added to the build's URL, keeping a query it had", () => {
  assert.equal(frameUrl("http://127.0.0.1:3000/admin/capacity?day=2", "f1"), "http://127.0.0.1:3000/admin/capacity?day=2&frame=f1");
});

test("arguments: the usage is refused without a design, a build or an out folder", () => {
  assert.throws(() => parseArgs(["node", "x", "--design", "d.html", "--out", "o"]), /usage/);
  assert.throws(() => parseArgs(["node", "x", "--design", "d.html", "--build"]), /needs a value/);
  assert.throws(() => parseArgs(["node", "x", "--bogus", "1"]), /unknown argument/);
  assert.equal(parseArgs(["node", "x", "--design", "d.html", "--out", "o", "--design-only"]).designOnly, true);
});

test("every frame is drawn on both sides at its own width, full page unless it declares a height", async () => {
  const dir = setup();
  const b = fakeBrowser();
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap"), fixture: join(dir, "fixture.json") }, b, FRAMES, { gitState: GIT });
  assert.ok(b.log[0].url.startsWith("file://") && b.log[0].url.endsWith("settled.html"), "the settled file is opened once");
  assert.deepEqual(drawn(b).map((p) => [p.viewport.width, p.viewport.height]), [[1280, 900], [1280, 900], [390, 844], [390, 844]]);
  assert.deepEqual(drawn(b).map((p) => p.shots[0].fullPage), [true, true, false, false]);
  assert.equal(drawn(b)[0].content, "<!doctype html><p>frame f1</p>", "the design side is the frame's own document, drawn as a page");
  assert.equal(drawn(b)[1].url, "http://127.0.0.1:3000/p?frame=f1");
  assert.ok(b.log.every((p) => p.closed), "every page is closed, the settled file's included");
  assert.equal(cap.format, "design-capture");
  assert.equal(cap.version, 1);
  assert.equal(cap.platform, "web");
  assert.equal(cap.commit, "a".repeat(40));
  assert.equal(cap.dirty, false);
  for (const f of ["f1-design.png", "f1-built.png", "f2-design.png", "f2-built.png", "capture.json"]) {
    assert.ok(existsSync(join(dir, "cap", f)), `${f} is written`);
  }
  assert.deepEqual(JSON.parse(readFileSync(join(dir, "cap", "capture.json"), "utf8")).frames.map((f) => f.id), ["f1", "f2"]);
  rmSync(dir, { recursive: true, force: true });
});

test("a settled file that cannot give a frame's document is refused, never drawn as a whole page", async () => {
  const dir = setup();
  await assert.rejects(
    capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") }, fakeBrowser({ noFrames: true }), FRAMES, { gitState: GIT }),
    /designFrameDocument/);
  assert.ok(!existsSync(join(dir, "cap", "capture.json")), "and no capture is written");
  rmSync(dir, { recursive: true, force: true });
});

test("a built page that cannot be loaded is recorded by frame, for the score to call no score", async () => {
  const dir = setup();
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:9/p", out: join(dir, "cap") },
    fakeBrowser({ failBuilt: "net::ERR_CONNECTION_REFUSED at http://127.0.0.1:9/p" }), FRAMES, { gitState: GIT });
  assert.match(cap.frames[0].builtError, /ERR_CONNECTION_REFUSED/);
  assert.deepEqual(cap.frames[0].checks, []);
  rmSync(dir, { recursive: true, force: true });
});

// A settled frame whose builder or screenShown threw was pictured as if whole: the frame's report was
// read by nothing (claude-config#1539). Its words come from the settled file's own reader, the one its
// page says beside the frame, so the score and the page can never word a frame differently.
test("a design frame its builder did not draw whole is recorded by frame, in the settled file's own words", async () => {
  const dir = setup();
  const asked = [];
  const reader = (r) => { asked.push(r); return r.shownWhy ? `the builder's screenShown threw: ${r.shownWhy}` : ""; };
  const reports = { f1: { built: true, why: "", noSlot: false, shownWhy: "" }, f2: { built: true, why: "", noSlot: false, shownWhy: "no partner list" } };
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") },
    fakeBrowser({ reports, reader }), FRAMES, { gitState: GIT });
  assert.equal(cap.frames[0].designError, undefined, "a frame drawn whole records nothing");
  assert.equal(cap.frames[1].designError, "the builder's screenShown threw: no partner list");
  assert.deepEqual(asked, [reports.f1, reports.f2], "each frame's own report is what the reader is handed");
  assert.ok(existsSync(join(dir, "cap", "f2-design.png")), "it is still pictured, for whoever looks");
  rmSync(dir, { recursive: true, force: true });
});

test("a settled file older than its reader, whose frames do report, is said once, never read as whole", async () => {
  const dir = setup();
  const reports = { f1: { built: true, why: "", noSlot: false, shownWhy: "x" }, f2: { built: true, why: "", noSlot: false, shownWhy: "" } };
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") },
    fakeBrowser({ reports }), FRAMES, { gitState: GIT });
  assert.ok(cap.frames.every((f) => f.designError === undefined));
  const said = cap.notes.filter((n) => /designFrameTrouble/.test(n));
  assert.equal(said.length, 1, cap.notes.join("\n"));
  assert.match(said[0], /make-settled\.py/);
  rmSync(dir, { recursive: true, force: true });
});

test("a design made by hand, whose frames report nothing, is drawn as before with nothing said", async () => {
  const dir = setup();
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") },
    fakeBrowser(), FRAMES, { gitState: GIT });
  assert.ok(cap.frames.every((f) => f.designError === undefined));
  assert.ok(!cap.notes.some((n) => /designFrameTrouble/.test(n)), cap.notes.join("\n"));
  rmSync(dir, { recursive: true, force: true });
});

test("--ready names what the built page shows once its content is there", () => {
  assert.equal(parseArgs(["node", "x", "--design", "d.html", "--build", "http://h/p", "--out", "o", "--ready", "main [data-tc]"]).ready, "main [data-tc]");
  assert.equal(parseArgs(["node", "x", "--design", "d.html", "--build", "http://h/p", "--out", "o"]).ready, undefined);
});

test("with --ready the built page is pictured only once it shows that, and the design side never waits", async () => {
  // Slate's trial (slate#3947): a streamed page fired load before its content arrived on a
  // slow runner, and CI pictured the loading placeholder, 12.9% where every run since reads 100%.
  const dir = setup();
  const b = fakeBrowser();
  await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap"), ready: "main [data-tc]" }, b, FRAMES, { gitState: GIT });
  const [d1, b1, d2, b2] = drawn(b);
  assert.deepEqual([d1.waited, d2.waited], [[], []], "the design side is drawn from a document already whole");
  for (const p of [b1, b2]) {
    assert.equal(p.waited.length, 1);
    assert.equal(p.waited[0][0], "main [data-tc]");
    assert.ok(p.waited[0][1] > 0, "the wait is bounded");
    assert.deepEqual(p.steps, ["ready", "shot"], "the wait comes before the picture");
  }
  rmSync(dir, { recursive: true, force: true });
});

test("a built page that never shows its --ready content is recorded by frame as unloaded, never pictured", async () => {
  const dir = setup();
  const b = fakeBrowser({ neverReady: true, checks: () => [{ id: "D1", ok: true, detail: "" }] });
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap"), ready: "main [data-tc]" }, b, FRAMES, { gitState: GIT });
  for (const f of cap.frames) {
    assert.match(f.builtError, /never showed main \[data-tc\]/);
    assert.deepEqual(f.checks, []);
  }
  assert.deepEqual(drawn(b)[1].shots, [], "no picture of a page that is not there yet");
  assert.ok(!existsSync(join(dir, "cap", "f1-built.png")));
  rmSync(dir, { recursive: true, force: true });
});

test("a wait for --ready that fails for another reason says that reason, never that the page was slow", async () => {
  const dir = setup();
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap"), ready: "main [data-tc]" },
    fakeBrowser({ neverReady: "crash" }), FRAMES, { gitState: GIT });
  assert.match(cap.frames[0].builtError, /waiting for main \[data-tc\] failed: .*has been closed/);
  assert.doesNotMatch(cap.frames[0].builtError, /never showed/);
  rmSync(dir, { recursive: true, force: true });
});

test("without --ready nothing is waited on, as before", async () => {
  const dir = setup();
  const b = fakeBrowser();
  await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") }, b, FRAMES, { gitState: GIT });
  assert.ok(drawn(b).every((p) => p.waited.length === 0));
  rmSync(dir, { recursive: true, force: true });
});

test("the checks run on both sides with the frame and the committed fixture", async () => {
  const dir = setup();
  const seen = [];
  const b = fakeBrowser({ checks: (frame, side) => { seen.push([frame, side]); return [{ id: "D1", ok: true, detail: "" }]; } });
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") }, b, FRAMES, { gitState: GIT });
  assert.deepEqual(seen, [["f1", "design"], ["f1", "built"], ["f2", "design"], ["f2", "built"]]);
  assert.deepEqual(cap.frames[0].designChecks, [{ id: "D1", ok: true, detail: "" }]);
  assert.deepEqual(cap.frames[0].checks, [{ id: "D1", ok: true, detail: "" }]);
  assert.match(drawn(b)[0].scripts[0], /DESIGN_CHECKS/);
  rmSync(dir, { recursive: true, force: true });
});

test("no checks file is said, and no decision is reported checked", async () => {
  const dir = setup();
  rmSync(join(dir, "settled.checks.js"));
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap") }, fakeBrowser(), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.frames[0].checks, []);
  assert.match(cap.notes[0], /no checks file/);
  rmSync(dir, { recursive: true, force: true });
});

test("design only draws the design's side and leaves the build to the platform's own test", async () => {
  const dir = setup();
  const b = fakeBrowser();
  const cap = await capture({ design: join(dir, "settled.html"), out: join(dir, "cap"), designOnly: true }, b, FRAMES, { gitState: GIT });
  assert.equal(drawn(b).length, 2);
  assert.ok(drawn(b).every((p) => p.content !== null && p.url === null));
  assert.equal(cap.build, null);
  assert.ok(!existsSync(join(dir, "cap", "f1-built.png")));
  rmSync(dir, { recursive: true, force: true });
});

// What the build's preview reads (claude-config#4474): --reads-from names the app's own command that
// lists the files its preview route pulls in. The capture runs it in the checkout it draws, so the
// list and the pictures come from one commit, and records the files with its own inputs, as git names
// them, so the close gate can carry the score across a branch update that touches none of them. A
// real checkout here, since which files git tracks is git's to say.
function checkout(more = {}) {
  const dir = setup();
  const files = { "src/tokens.css": ":root{}", "src/[team]/page.tsx": "export default 1;", ...more };
  for (const [name, text] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, name)), { recursive: true });
    writeFileSync(join(dir, name), text);
  }
  writeFileSync(join(dir, "generated.css"), "/* built, never committed */");
  const git = (...args) => assert.equal(spawnSync("git", ["-C", dir, ...args], { encoding: "utf8" }).status, 0, `git ${args.join(" ")}`);
  git("init", "-q");
  git("add", "settled.html", "settled.checks.js", "fixture.json", ...Object.keys(files));
  return dir;
}
// The app's lister is `cat reads.json`, run in the checkout: a relative name that only resolves there.
const withReads = (dir, list, more = {}) => {
  writeFileSync(join(dir, "reads.json"), typeof list === "string" ? list : JSON.stringify(list));
  return { design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap"), repo: dir, readsFrom: "cat reads.json", ...more };
};
const BASE_READS = ["settled.checks.js", "settled.html", "src/[team]/page.tsx", "src/tokens.css"];

test("arguments: --reads-from names the command that lists the files the preview reads, and a list in a file is not taken", () => {
  assert.equal(parseArgs(["node", "x", "--design", "d.html", "--build", "http://x/", "--out", "o", "--reads-from", "node tools/reads.mjs"]).readsFrom, "node tools/reads.mjs");
  assert.throws(() => parseArgs(["node", "x", "--design", "d.html", "--build", "http://x/", "--out", "o", "--reads", "r.json"]), /unknown argument --reads/);
});

test("the capture runs the lister in the checkout and records what it lists, with the adapter's own inputs, as git names them", async () => {
  const dir = checkout();
  // A path with pattern characters, a path given twice and an absolute one: each is the one file.
  const o = withReads(dir, ["src/tokens.css", "src/[team]/page.tsx", "src/tokens.css", join(dir, "src", "[team]", "page.tsx")], { fixture: join(dir, "fixture.json") });
  const cap = await capture(o, fakeBrowser(), FRAMES, { gitState: GIT });
  const want = ["fixture.json", ...BASE_READS];
  assert.deepEqual(cap.reads, want);
  assert.deepEqual(JSON.parse(readFileSync(join(dir, "cap", "capture.json"), "utf8")).reads, want);
  rmSync(dir, { recursive: true, force: true });
});

test("a capture given no lister records no list, so its score is never carried", async () => {
  const dir = checkout();
  const cap = await capture({ design: join(dir, "settled.html"), build: "http://127.0.0.1:3000/p", out: join(dir, "cap"), repo: dir }, fakeBrowser(), FRAMES, { gitState: GIT });
  assert.ok(!("reads" in cap));
  assert.ok(!("reads" in JSON.parse(readFileSync(join(dir, "cap", "capture.json"), "utf8"))));
  rmSync(dir, { recursive: true, force: true });
});

test("a checkout with uncommitted changes records no list and says why, since the list would describe no commit", async () => {
  const dir = checkout();
  let ran = 0;
  const cap = await capture(withReads(dir, ["src/tokens.css"]), fakeBrowser(), FRAMES,
    { gitState: () => ({ commit: "a".repeat(40), dirty: true }), runLister: () => { ran++; return "[]"; } });
  assert.ok(!("reads" in cap));
  assert.equal(ran, 0, "the lister is not run");
  assert.match(cap.notes.join("\n"), /uncommitted changes.*not listed/s);
  rmSync(dir, { recursive: true, force: true });
});

test("a checkout that moved to another commit while the capture ran records no list and says why", async () => {
  const dir = checkout();
  const heads = ["a".repeat(40), "b".repeat(40)];
  const cap = await capture(withReads(dir, ["src/tokens.css"]), fakeBrowser(), FRAMES, { gitState: () => ({ commit: heads.shift(), dirty: false }) });
  assert.ok(!("reads" in cap));
  assert.match(cap.notes.join("\n"), /changed while the capture ran/);
  rmSync(dir, { recursive: true, force: true });
});

test("a tracked file changed while the capture ran, on the same commit, leaves the list out and says so, read from real git", async () => {
  const committed = () => {
    const dir = checkout();
    writeFileSync(join(dir, ".git", "info", "exclude"), "generated.css\nreads.json\ncap/\n");
    const git = (...args) => spawnSync("git", ["-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com", ...args], { encoding: "utf8" });
    assert.equal(git("commit", "-q", "-m", "fixture").status, 0, "the fixture commits");
    return { dir, head: git("rev-parse", "HEAD").stdout.trim() };
  };
  const clean = committed();
  const control = await capture(withReads(clean.dir, ["src/tokens.css"]), fakeBrowser(), FRAMES);
  assert.deepEqual(control.reads, ["settled.checks.js", "settled.html", "src/tokens.css"], "control: a checkout left alone keeps its list");
  assert.equal(control.dirty, false);
  const changed = committed();
  // The lister runs after the checkout was read clean, so the change lands while the capture runs.
  const cap = await capture(withReads(changed.dir, ["src/tokens.css"], { readsFrom: "echo '/* edited */' >> src/tokens.css; cat reads.json" }), fakeBrowser(), FRAMES);
  assert.ok(!("reads" in cap), "no list is recorded");
  assert.equal(cap.commit, changed.head);
  assert.equal(cap.dirty, true, "the capture records the checkout as dirty, which the close gate refuses");
  assert.match(cap.notes.join("\n"), /changed while the capture ran.*there with uncommitted changes/s);
  rmSync(clean.dir, { recursive: true, force: true });
  rmSync(changed.dir, { recursive: true, force: true });
});

test("a lister that fails, or prints something that is no list, is refused before anything is drawn", async () => {
  const dir = checkout();
  const b = fakeBrowser();
  await assert.rejects(capture(withReads(dir, [], { readsFrom: "echo broken >&2; exit 3" }), b, FRAMES, { gitState: GIT }), /ended with 3.*broken/s);
  assert.equal(drawn(b).length, 0, "no frame was drawn");
  assert.ok(b.log.every((p) => p.closed), "the settled file's page is closed");
  assert.ok(!existsSync(join(dir, "cap", "capture.json")), "no capture is written");
  const refused = (list, said) => assert.rejects(capture(withReads(dir, list), fakeBrowser(), FRAMES, { gitState: GIT }), said);
  await refused("{not json", /did not print JSON/);
  await refused({ files: ["src/tokens.css"] }, /not a JSON list of paths/);
  await refused(["src/tokens.css", 7], /not a JSON list of paths/);
  await refused([], /lists no file/);
  rmSync(dir, { recursive: true, force: true });
});

test("a list naming a file git does not track is refused before anything is drawn", async () => {
  const dir = checkout();
  const b = fakeBrowser();
  await assert.rejects(capture(withReads(dir, ["src/tokens.css", "generated.css"]), b, FRAMES, { gitState: GIT }),
    /generated\.css is not a file git tracks.*could never be seen/s);
  assert.equal(drawn(b).length, 0, "no frame was drawn");
  assert.ok(!existsSync(join(dir, "cap", "capture.json")), "no capture is written");
  rmSync(dir, { recursive: true, force: true });
});

test("a list naming what is no file inside the checkout is refused, each by its own name", async () => {
  const dir = checkout();
  const outside = mkdtempSync(join(tmpdir(), "capture-web-outside."));
  writeFileSync(join(outside, "other.css"), "");
  const refused = (list, said) => assert.rejects(capture(withReads(dir, list), fakeBrowser(), FRAMES, { gitState: GIT }), said);
  await refused(["src/missing.tsx"], /src\/missing\.tsx, which is not a file/);
  await refused(["src"], /src, which is not a file/);
  await refused([join(outside, "other.css")], /outside the checkout/);
  rmSync(dir, { recursive: true, force: true });
  rmSync(outside, { recursive: true, force: true });
});

test("the adapter's own inputs are held to the same rule: a checks file git does not track is refused", async () => {
  const dir = checkout();
  writeFileSync(join(dir, "other.checks.js"), "window.DESIGN_CHECKS = [];");
  await assert.rejects(capture(withReads(dir, ["src/tokens.css"], { checks: join(dir, "other.checks.js") }), fakeBrowser(), FRAMES, { gitState: GIT }),
    /the checks file other\.checks\.js is not a file git tracks/);
  rmSync(dir, { recursive: true, force: true });
});

test("the package file, the lockfiles and the bundler's and styling's settings are listed without being asked for, where git tracks them", async () => {
  const dir = checkout({ "package.json": "{}", "package-lock.json": "{}", "vite.config.ts": "", "tailwind.config.js": "", "postcss.config.mjs": "", "tsconfig.json": "{}", "src/vite.config.ts": "" });
  writeFileSync(join(dir, "next.config.js"), "// never committed");
  const cap = await capture(withReads(dir, ["src/tokens.css", "src/[team]/page.tsx"]), fakeBrowser(), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.reads, ["package-lock.json", "package.json", "postcss.config.mjs", "settled.checks.js", "settled.html",
    "src/[team]/page.tsx", "src/tokens.css", "tailwind.config.js", "tsconfig.json", "vite.config.ts"]);
  rmSync(dir, { recursive: true, force: true });
});

test("the app folder's tracked index.html, which a Vite page is served from as /, is listed without being asked for", async () => {
  const dir = checkout({ "index.html": "<div id=root></div>", "web/index.html": "<div id=app></div>", "web/src/page.tsx": "", "other/index.html": "" });
  writeFileSync(join(dir, "web", "src", "index.html"), "<!-- never committed -->");
  const cap = await capture(withReads(dir, ["web/src/page.tsx"], { repo: join(dir, "web"), readsFrom: "cat ../reads.json" }), fakeBrowser(), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.reads, ["settled.checks.js", "settled.html", "web/index.html", "web/src/page.tsx"]);
  const untracked = checkout();
  writeFileSync(join(untracked, "index.html"), "<!-- never committed -->");
  const plain = await capture(withReads(untracked, ["src/tokens.css"]), fakeBrowser(), FRAMES, { gitState: GIT });
  assert.ok(!plain.reads.includes("index.html"), "an index.html git does not track is not listed");
  rmSync(dir, { recursive: true, force: true });
  rmSync(untracked, { recursive: true, force: true });
});

test("a lister that runs past its time is stopped with everything it started, never only its shell", async () => {
  const dir = mkdtempSync(join(tmpdir(), "capture-web-lister."));
  const pidFile = join(dir, "pid");
  assert.throws(() => runLister(`sleep 5 & echo $! > '${pidFile}'; wait`, dir, spawnSync, { timeoutMs: 1000 }),
    /did not list the files the preview reads/);
  const pid = Number(readFileSync(pidFile, "utf8").trim());
  const alive = () => { try { process.kill(pid, 0); return true; } catch { return false; } };
  for (let waited = 0; alive() && waited < 3000; waited += 50) await new Promise((r) => setTimeout(r, 50));
  const left = alive();
  if (left) process.kill(pid, "SIGKILL");
  assert.equal(left, false, "the lister's child was still running after the lister was stopped");
  rmSync(dir, { recursive: true, force: true });
});

test("an app in a folder of its repository lists its own settings and the lockfile at the root above it", async () => {
  const dir = checkout({ "pnpm-lock.yaml": "", "web/package.json": "{}", "web/next.config.mjs": "", "web/src/page.tsx": "", "other/package.json": "{}" });
  const cap = await capture(withReads(dir, ["web/src/page.tsx"], { repo: join(dir, "web"), readsFrom: "cat ../reads.json" }), fakeBrowser(), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.reads, ["pnpm-lock.yaml", "settled.checks.js", "settled.html", "web/next.config.mjs", "web/package.json", "web/src/page.tsx"]);
  rmSync(dir, { recursive: true, force: true });
});

// The lister is the app's own, so the capture checks it against what it saw: every file the built
// page asked its own server for that git tracks must be on the list.
test("a file the built page asked for that the list leaves off is refused, named, and no capture is written", async () => {
  const dir = checkout({ "public/fonts/Inter.woff2": "", "src/extra.ts": "", "src/deep/more.ts": "" });
  const asks = (requests) => capture(withReads(dir, ["src/tokens.css", "src/[team]/page.tsx"]), fakeBrowser({ requests }), FRAMES, { gitState: GIT });
  await assert.rejects(asks(["http://127.0.0.1:3000/fonts/Inter.woff2"]), /public\/fonts\/Inter\.woff2.*not on the list/s);
  assert.ok(!existsSync(join(dir, "cap", "capture.json")), "no capture is written");
  await assert.rejects(asks(["http://127.0.0.1:3000/src/extra.ts?t=1733760000"]), /src\/extra\.ts/);
  await assert.rejects(asks([`http://127.0.0.1:3000/@fs${realpathSync(dir)}/src/deep/more.ts`]), /src\/deep\/more\.ts/);
  rmSync(dir, { recursive: true, force: true });
});

test("requests for listed files, for files git does not track and to other sites refuse nothing", async () => {
  const dir = checkout({ "public/fonts/Inter.woff2": "", "src/extra.ts": "" });
  const requests = ["http://127.0.0.1:3000/src/tokens.css?import", "http://127.0.0.1:3000/src/%5Bteam%5D/page.tsx", "http://127.0.0.1:3000/fonts/Inter.woff2",
    "http://127.0.0.1:3000/_next/static/chunks/app.js", "http://127.0.0.1:3000/generated.css", "https://cdn.example.com/src/extra.ts", "http://127.0.0.1:3000/%E0%A4%A", "data:text/plain,x"];
  const cap = await capture(withReads(dir, ["src/tokens.css", "src/[team]/page.tsx", "public/fonts/Inter.woff2"]), fakeBrowser({ requests }), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.reads, ["public/fonts/Inter.woff2", ...BASE_READS]);
  rmSync(dir, { recursive: true, force: true });
});

test("an app in a folder of its repository has its page's requests read against that folder", async () => {
  const dir = checkout({ "web/public/logo.svg": "", "web/src/page.tsx": "", "public/logo.svg": "" });
  await assert.rejects(capture(withReads(dir, ["web/src/page.tsx"], { repo: join(dir, "web"), readsFrom: "cat ../reads.json" }),
    fakeBrowser({ requests: ["http://127.0.0.1:3000/logo.svg"] }), FRAMES, { gitState: GIT }), /web\/public\/logo\.svg.*not on the list/s);
  rmSync(dir, { recursive: true, force: true });
});

test("a tracked link is listed by its own path and by the file it points at, so pointing it elsewhere is seen", async () => {
  const dir = checkout();
  symlinkSync("tokens.css", join(dir, "src", "theme.css"));
  assert.equal(spawnSync("git", ["-C", dir, "add", "src/theme.css"]).status, 0);
  const cap = await capture(withReads(dir, ["src/theme.css", "src/[team]/page.tsx"]), fakeBrowser(), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.reads, ["settled.checks.js", "settled.html", "src/[team]/page.tsx", "src/theme.css", "src/tokens.css"]);
  rmSync(dir, { recursive: true, force: true });
});

test("a checks file that cannot be run is one result that threw, never an empty pass", async () => {
  const page = { evaluate: async () => { throw new Error("SyntaxError: Unexpected token"); } };
  const r = await runChecks(page, "window.DESIGN_CHECKS = [", "f1", null);
  assert.equal(r.length, 1);
  assert.equal(r[0].threw, true);
  assert.match(r[0].detail, /could not be run/);
});

test("the checks load on a page whose policy refuses inline scripts, never through a script tag (#1411)", async () => {
  const loaded = [];
  const page = {
    addScriptTag: async () => { throw new Error("Executing inline script violates the following Content Security Policy directive 'script-src 'self''"); },
    evaluate: async (fn, arg) => {
      if (typeof fn === "string") { loaded.push(fn); return undefined; }
      return [{ id: "D1", ok: true, detail: "", frame: arg.frame }];
    },
  };
  const r = await runChecks(page, "window.DESIGN_CHECKS = [] // a last line comment", "f1", null);
  assert.deepEqual(r, [{ id: "D1", ok: true, detail: "", frame: "f1" }]);
  assert.equal(loaded.length, 1);
  // Evaluated as the file's own source, so its last line comment cannot swallow anything added after it.
  assert.ok(loaded[0].startsWith("window.DESIGN_CHECKS = [] // a last line comment\n"));
});

// --- which Playwright draws the design (claude-config#1385) ------------------------------------------
// A stand in package is enough here: the lookup only finds a folder, it never launches anything.
function fakePlaywright(dir, version = "0.0.1-fake") {
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "package.json"), JSON.stringify({ name: "playwright", version, main: "index.js" }));
  writeFileSync(join(dir, "index.js"), "module.exports = { chromium: {} };\n");
  return dir;
}
function lookupWorld() {
  const dir = mkdtempSync(join(tmpdir(), "capture-web-pw."));
  const home = join(dir, "home");
  const app = join(dir, "app");
  mkdirSync(home, { recursive: true });
  mkdirSync(app, { recursive: true });
  writeFileSync(join(app, "package.json"), "{}");
  const shared = join(home, PIN.root, "node_modules", "playwright");
  return { dir, home, app, shared };
}

test("the shared install lives outside ~/.claude, so the sync never carries it", () => {
  assert.ok(!PIN.root.startsWith(".claude"), `the shared root is ${PIN.root}`);
  assert.match(PIN.version, /^\d+\.\d+\.\d+$/, "the version is pinned exactly");
});

test("the app's own Playwright comes first, ahead of DESIGN_SCORE_PLAYWRIGHT and the shared install", () => {
  const w = lookupWorld();
  fakePlaywright(join(w.app, "node_modules", "playwright"), "1.0.0-app");
  const named = fakePlaywright(join(w.dir, "named"));
  fakePlaywright(w.shared);
  const r = findPlaywright({ repo: w.app, env: { DESIGN_SCORE_PLAYWRIGHT: named }, home: w.home });
  assert.equal(r.from, "app");
  assert.equal(realpathSync(r.path), realpathSync(join(w.app, "node_modules", "playwright")));
  assert.equal(r.version, "1.0.0-app");
  assert.equal(r.browsersPath, null, "the app's own Playwright keeps its own browsers");
  rmSync(w.dir, { recursive: true, force: true });
});

test("with no app Playwright, DESIGN_SCORE_PLAYWRIGHT is used ahead of the shared install", () => {
  const w = lookupWorld();
  const named = fakePlaywright(join(w.dir, "named"));
  fakePlaywright(w.shared);
  const r = findPlaywright({ repo: w.app, env: { DESIGN_SCORE_PLAYWRIGHT: named }, home: w.home });
  assert.equal(r.from, "env");
  assert.equal(r.path, named);
  rmSync(w.dir, { recursive: true, force: true });
});

test("a DESIGN_SCORE_PLAYWRIGHT naming nothing is refused by name, never passed over for another", () => {
  const w = lookupWorld();
  fakePlaywright(w.shared);
  assert.throws(() => findPlaywright({ repo: w.app, env: { DESIGN_SCORE_PLAYWRIGHT: join(w.dir, "gone") }, home: w.home }),
    /DESIGN_SCORE_PLAYWRIGHT names .*gone/);
  rmSync(w.dir, { recursive: true, force: true });
});

test("with nothing named, the shared install is used, with the browsers installed beside it", () => {
  const w = lookupWorld();
  fakePlaywright(w.shared, PIN.version);
  const r = findPlaywright({ repo: w.app, env: {}, home: w.home });
  assert.equal(r.from, "shared");
  assert.equal(r.path, w.shared);
  assert.equal(r.version, PIN.version);
  assert.equal(r.browsersPath, join(w.home, PIN.root, "browsers"));
  // The path the installer prints to export names the same install, and keeps its browsers.
  const named = findPlaywright({ repo: w.app, env: { DESIGN_SCORE_PLAYWRIGHT: w.shared }, home: w.home });
  assert.equal(named.from, "env");
  assert.equal(named.browsersPath, join(w.home, PIN.root, "browsers"));
  rmSync(w.dir, { recursive: true, force: true });
});

test("with no Playwright anywhere it fails, naming the install command, never skipping the design side", () => {
  const w = lookupWorld();
  assert.throws(() => findPlaywright({ repo: w.app, env: {}, home: w.home }),
    (e) => /install-playwright\.sh/.test(e.message) && e.message.includes(w.shared));
  rmSync(w.dir, { recursive: true, force: true });
});

test("run with no Playwright anywhere, the adapter exits 2 (no score) and writes no capture", () => {
  const w = lookupWorld();
  writeFileSync(join(w.dir, "settled.html"), "<!doctype html><p>design</p>");
  const env = { ...process.env, HOME: w.home };
  delete env.DESIGN_SCORE_PLAYWRIGHT;
  const p = spawnSync(process.execPath, [join(SCORE_DIR, "capture-web.mjs"), "--design", join(w.dir, "settled.html"),
    "--out", join(w.dir, "cap"), "--design-only", "--repo", w.app], { env, encoding: "utf8" });
  assert.equal(p.status, 2, p.stdout + p.stderr);
  assert.match(p.stderr, /install-playwright\.sh/);
  assert.ok(!existsSync(join(w.dir, "cap", "capture.json")), "and no capture is written");
  rmSync(w.dir, { recursive: true, force: true });
});

test("run through a symlinked path, the adapter still runs, never exiting 0 having done nothing", () => {
  // Found 2026-10-20 (claude-config#1385): node gives the script's real path to import.meta.url but
  // the path as typed to argv[1], so on macOS (/var is /private/var) the main guard never matched and
  // the adapter exited 0 without drawing anything.
  const dir = mkdtempSync(join(tmpdir(), "capture-web-link."));
  symlinkSync(join(SCORE_DIR, "capture-web.mjs"), join(dir, "linked.mjs"));
  const p = spawnSync(process.execPath, [join(dir, "linked.mjs")], { encoding: "utf8" });
  assert.equal(p.status, 2, `exit ${p.status}: ${p.stdout}${p.stderr}`);
  assert.match(p.stderr, /usage/);
  rmSync(dir, { recursive: true, force: true });
});

test("the capture records which Playwright drew it", async () => {
  const dir = setup();
  const pw = { from: "shared", path: "/somewhere/node_modules/playwright", version: "1.2.3" };
  const cap = await capture({ design: join(dir, "settled.html"), out: join(dir, "cap"), designOnly: true, playwright: pw }, fakeBrowser(), FRAMES, { gitState: GIT });
  assert.deepEqual(cap.playwright, pw);
  assert.deepEqual(JSON.parse(readFileSync(join(dir, "cap", "capture.json"), "utf8")).playwright, pw);
  rmSync(dir, { recursive: true, force: true });
});

// Every Chrome the score draws in is started through headless-dom.sh in Chrome's place, so a killed
// run leaves no copy of Chrome behind (claude-config#1537); the real launch is in test-headless-chrome.sh.
test("Chrome is launched through headless-dom.sh in its place, with the copy switched off and the hidden Chrome named", () => {
  const seen = [];
  const find = (o) => { seen.push(o.env); return "/x/hidden-chrome"; };
  const o = chromeLaunchOptions("chrome", ["--disable-gpu"], { env: { KEEP: "1" }, find });
  assert.equal(realpathSync(o.executablePath), realpathSync(join(SCORE_DIR, "..", "headless-dom.sh")));
  assert.equal(o.channel, undefined);
  assert.deepEqual(o.args, ["--disable-gpu"]);
  assert.deepEqual(o.env, { KEEP: "1", HEADLESS_DOM_EXEC: "1", HEADLESS_DOM_CHROME: "/x/hidden-chrome" });
  assert.deepEqual(seen, [{ KEEP: "1" }], "the lookup is asked with the caller's environment, once");
});

// The Chrome drawn in is the separate build headless_chrome.py finds, never Dan's own (claude-config#2191).
test("with no hidden Chrome, the launch is refused with the lookup's own reason and the bundled channel, never made with another Chrome", () => {
  const run = () => ({ status: 2, stdout: "", stderr: "headless_chrome.py: there is no separate headless Chrome. Install the separate build with: bash install-playwright.sh\n" });
  assert.throws(() => chromeLaunchOptions("chrome", [], { env: {}, find: (o) => findHiddenChrome({ ...o, run }) }),
    (e) => /install-playwright\.sh/.test(e.message) && /--channel bundled/.test(e.message));
  assert.throws(() => findHiddenChrome({ run: () => ({ error: new Error("spawn python3 ENOENT") }) }), /python3 did not run/);
  assert.equal(findHiddenChrome({ run: () => ({ status: 0, stdout: "/x/shell\n", stderr: "" }) }), "/x/shell");
});

test("the real lookup, on a HOME holding no shared Playwright, refuses by name", () => {
  const home = mkdtempSync(join(tmpdir(), "no-shared-pw-"));
  assert.throws(() => findHiddenChrome({ env: { PATH: process.env.PATH, HOME: home } }), /install-playwright\.sh/);
  rmSync(home, { recursive: true, force: true });
});

test("Playwright's own Chromium, which makes no copy, is launched as it was", () => {
  assert.deepEqual(chromeLaunchOptions("bundled", ["--disable-gpu"]), { args: ["--disable-gpu"] });
});

test("with no headless-dom.sh to start Chrome through, the launch is refused by name, never made around it", () => {
  const dir = mkdtempSync(join(tmpdir(), "no-headless-dom-"));
  mkdirSync(join(dir, "score"));
  assert.throws(() => chromeLaunchOptions("chrome", [], { here: join(dir, "score"), find: () => "/x/hidden-chrome" }), /headless-dom\.sh is not beside/);
  rmSync(dir, { recursive: true, force: true });
});
