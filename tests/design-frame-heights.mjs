// For each frame of a settled design, the height it declares beside the height of its own document,
// drawn as capture-web.mjs draws it: the frame's document set into a page at the frame's width.
//
//   node tests/design-frame-heights.mjs <settled design.html>
//
// One line a frame: "<id> declared <n> document <n> same", or "differs", or "<id> declares no
// height". It writes no file. A frame drawn at a declared height is cut at it with no full page
// picture, so a height shorter than the document cuts the frame's foot off the picture and a taller
// one adds blank page under it, and neither shows anywhere else.
//
// The document's height is read twice: its scroll height in a window shorter than the page (the
// height of the full page picture a frame with no declared height gets), and the root's own height
// in a window of the declared height (the window the frame is drawn in). Both must be the declared
// height, so a page that follows its window's height is not read as agreeing with whatever is asked.
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { findPlaywright, loadPlaywright, launchChrome, LAUNCH_ARGS, designFrames, settle }
  from "../payload/skills/design-rounds/score/capture-web.mjs";

const SHORT = 50;

async function heightIn(browser, doc, width, height, read) {
  const page = await browser.newPage({ viewport: { width, height } });
  try {
    await page.setContent(doc, { waitUntil: "load" });
    await settle(page, width);
    return await page.evaluate(read);
  } finally {
    await page.close();
  }
}

async function main() {
  if (process.argv.length !== 3) { console.error("usage: node design-frame-heights.mjs <settled design.html>"); return 2; }
  const design = resolve(process.argv[2]);
  const frames = designFrames(design);
  const pw = loadPlaywright(findPlaywright({ repo: process.cwd() }));
  const browser = await launchChrome(pw, "chrome", LAUNCH_ARGS);
  try {
    const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    await source.goto(pathToFileURL(design).toString());
    for (const f of frames) {
      if (!f.height) { console.log(`${f.id} declares no height`); continue; }
      const doc = await source.evaluate((id) => window.designFrameDocument(id), f.id);
      const scroll = await heightIn(browser, doc, f.width, SHORT, () => document.documentElement.scrollHeight);
      const own = await heightIn(browser, doc, f.width, f.height, () => document.documentElement.offsetHeight);
      const same = scroll === f.height && own === f.height;
      console.log(`${f.id} declared ${f.height} document ${scroll === own ? scroll : `${scroll} in a short window and ${own} in its own`} ${same ? "same" : "differs"}`);
    }
  } finally {
    await browser.close();
  }
  return 0;
}

main().then((code) => process.exit(code), (e) => { console.error(`design-frame-heights: ${String(e)}`); process.exit(2); });
