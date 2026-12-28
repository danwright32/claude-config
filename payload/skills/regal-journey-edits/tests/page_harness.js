"use strict";
const fs = require("fs");
const vm = require("vm");

const [treePath, scriptPath, pageUrl, tool] = process.argv.slice(2);
if (!treePath || !scriptPath) {
  console.error("usage: node page_harness.js <tree.json> <page script> [<page url> [tool]]");
  process.exit(2);
}

class FakeElement {
  constructor(node, parent) {
    this.tagName = String(node.tag || "").toUpperCase();
    this._attrs = node.attrs || {};
    this._parent = parent;
    this._children = (node.children || []).map((c) => (c.text !== undefined ? { text: c.text } : new FakeElement(c, this)));
    const handle = this._attrs["data-fake-fiber-handle"];
    if (handle !== undefined) {
      const label = this._attrs["aria-label"] || "";
      const m = /^Edge from (\S+) to (\S+)$/.exec(label) || [];
      this["__reactFiber$fixture"] = {
        memoizedProps: { className: this._attrs["class"] },
        return: {
          memoizedProps: { children: null },
          return: { memoizedProps: { id: "x", source: m[1], target: m[2], sourceHandle: handle === "null" ? null : handle } },
        },
      };
    }
  }
  getAttribute(name) {
    return Object.prototype.hasOwnProperty.call(this._attrs, name) ? this._attrs[name] : null;
  }
  get classTokens() {
    return String(this._attrs["class"] || "").split(/\s+/).filter(Boolean);
  }
  get textContent() {
    return this._children.map((c) => (c instanceof FakeElement ? c.textContent : c.text)).join("");
  }
  get parentElement() {
    return this._parent;
  }
  querySelectorAll(selector) {
    return queryAll(this, selector);
  }
  getBoundingClientRect() {
    const [left, top, width, height] = (this.getAttribute("data-fake-rect") || "0,0,0,0").split(",").map(Number);
    return { left, top, width, height, right: left + width, bottom: top + height };
  }
}

function queryAll(root, selector) {
  const m = /^\.([A-Za-z0-9_-]+)$/.exec(selector);
  if (!m) throw new Error(`fixture document: unsupported selector ${JSON.stringify(selector)} (only one class selector)`);
  const out = [];
  const walk = (el) => {
    for (const c of el._children) {
      if (!(c instanceof FakeElement)) continue;
      if (c.classTokens.includes(m[1])) out.push(c);
      walk(c);
    }
  };
  walk(root);
  return out;
}

const VIEWPORT = { width: 1000, height: 800 };

function elementFromPoint(root, x, y) {
  if (x < 0 || y < 0 || x >= VIEWPORT.width || y >= VIEWPORT.height) return null;
  let top = root;
  let topLayer = -1;
  const walk = (el, inherited) => {
    const layer = Number(el.getAttribute("data-fake-layer") || inherited);
    const r = el.getBoundingClientRect();
    if (x >= r.left && x < r.right && y >= r.top && y < r.bottom && layer >= topLayer) {
      top = el;
      topLayer = layer;
    }
    for (const c of el._children) if (c instanceof FakeElement) walk(c, layer);
  };
  walk(root, 0);
  return top;
}

const TOOL = { string: 1000, items: 100, depth: 5, whole: 51200 };
const SENSITIVE_KEY = /password|token|secret|api[_-]?key|auth|credential|private[_-]?key|access[_-]?key|bearer|session|cookie/i;

function cleanForTool(v, depth) {
  if (depth > TOOL.depth) return "[TRUNCATED: Max depth exceeded]";
  if (typeof v === "string") {
    if (v.includes("=") && /[;&]/.test(v)) return "[BLOCKED: Cookie/query string data]";
    if (/^[\w-]+\.[\w-]+\.[\w-]+$/.test(v)) return "[BLOCKED: JWT token]";
    if (/^[A-Za-z0-9+/]{20,}={0,2}$/.test(v)) return "[BLOCKED: Base64 encoded data]";
    if (/^[a-f0-9]{32,}$/i.test(v)) return "[BLOCKED: Hex credential]";
    return v.length > TOOL.string ? `${v.slice(0, TOOL.string)}[TRUNCATED: a string stops at 1,000 characters]` : v;
  }
  if (Array.isArray(v)) {
    const kept = v.slice(0, TOOL.items).map((x) => cleanForTool(x, depth + 1));
    if (v.length > TOOL.items) kept.push(`[TRUNCATED: ${v.length - TOOL.items} more items]`);
    return kept;
  }
  if (v && typeof v === "object") {
    return Object.fromEntries(
      Object.entries(v).map(([k, x]) => [k, SENSITIVE_KEY.test(k) ? "[BLOCKED: Sensitive key]" : cleanForTool(x, depth + 1)]),
    );
  }
  return v;
}

function toolText(value) {
  const cleaned = cleanForTool(value, 0);
  const text = typeof cleaned === "string" ? cleaned : JSON.stringify(cleaned, null, 2);
  return text.length > TOOL.whole ? `${text.slice(0, TOOL.whole)}\n[OUTPUT TRUNCATED: Exceeded 50KB limit]` : text;
}

const tree = JSON.parse(fs.readFileSync(treePath, "utf8"));
const body = new FakeElement({ tag: "body", attrs: {}, children: tree }, null);
const documentStub = {
  querySelectorAll: (s) => queryAll(body, s),
  elementFromPoint: (x, y) => elementFromPoint(body, x, y),
};
const context = { document: documentStub, innerWidth: VIEWPORT.width, innerHeight: VIEWPORT.height };
if (pageUrl) context.location = { href: pageUrl };
const result = vm.runInNewContext(fs.readFileSync(scriptPath, "utf8"), context, { filename: scriptPath });
if (tool === "tool") {
  process.stdout.write(toolText(result));
} else if (typeof result !== "string") {
  console.error(`the page script's last value was ${typeof result}, not the JSON text the browser tools hand back`);
  process.exitCode = 3;
} else {
  process.stdout.write(result);
}
