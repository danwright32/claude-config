(function (options) {
  "use strict";
  var EDGE_LABEL = /^Edge from (\S+) to (\S+)$/;
  var ROWS_TEXT_MAX = 900;
  var ROWS_TEXTS_PER_PART = 20;
  var CHECK_MODULUS = 4294967291;
  var out = {
    source: "react-flow canvas",
    page: typeof location !== "undefined" && location ? String(location.href) : null,
    lines: [],
    nodes: [],
    unreadable: [],
    handles: "none",
  };

  function edgeId(el) {
    var id = el.getAttribute("data-id");
    if (id) return id;
    var testid = el.getAttribute("data-testid") || "";
    return testid.indexOf("rf__edge-") === 0 ? testid.slice("rf__edge-".length) : null;
  }

  function handleOf(el, from, to) {
    var keys = Object.keys(el);
    for (var k = 0; k < keys.length; k++) {
      if (keys[k].indexOf("__reactFiber$") !== 0 && keys[k].indexOf("__reactInternalInstance$") !== 0) continue;
      var fiber = el[keys[k]];
      for (var depth = 0; fiber && depth < 20; depth++, fiber = fiber["return"]) {
        var p = fiber.memoizedProps;
        if (p && typeof p === "object" && Object.prototype.hasOwnProperty.call(p, "sourceHandle") &&
            p.source === from && p.target === to) {
          return { found: true, value: p.sourceHandle === undefined ? null : p.sourceHandle };
        }
      }
    }
    return { found: false };
  }

  function compact(part) {
    function refuse(why) {
      return { source: out.source, format: "compact 1", error: why };
    }
    if (typeof part !== "number" || part < 1 || part % 1 !== 0) {
      return refuse("run the compact read as {part: 1}, then {part: 2} and so on when it says there are more parts");
    }
    if (out.error) return refuse(out.error);

    var number = Object.create(null);
    var count = 0;
    var rows = [];
    var checked = [];
    function add(sure, label) {
      checked.push(sure);
      rows.push(label === undefined ? sure : sure + "|" + label);
    }
    function safeLabel(text) {
      return text.slice(0, 60).replace(/[\ud800-\udbff]$/, "").replace(/[%=|\u0000-\u001f]/g, function (c) {
        return "%" + ("0" + c.charCodeAt(0).toString(16)).slice(-2);
      });
    }
    function edgeWithoutEnds(line) {
      return line.edge.split(line.from).map(function (piece) {
        return piece.split(line.to).map(encodeURIComponent).join(">");
      }).join("<");
    }
    function exitOf(line) {
      if (!("handle" in line)) return "?" + (line.edge ? edgeWithoutEnds(line) : "");
      return line.handle === null ? "-" : ":" + encodeURIComponent(String(line.handle));
    }

    out.nodes.forEach(function (node) {
      if (number[node.id]) return;
      number[node.id] = ++count;
      add("n|" + count + "|" + encodeURIComponent(node.id), safeLabel(node.label));
    });
    out.lines.forEach(function (line) {
      [line.from, line.to].forEach(function (id) {
        if (number[id]) return;
        number[id] = ++count;
        add("e|" + count + "|" + encodeURIComponent(id));
      });
      add("l|" + number[line.from] + "|" + number[line.to] + "|" + exitOf(line));
    });
    out.unreadable.forEach(function (item) {
      add("u|" + encodeURIComponent(JSON.stringify(item).slice(0, 200)));
    });

    var check = 0;
    var all = checked.join("\n");
    for (var c = 0; c < all.length; c++) check = (check * 31 + all.charCodeAt(c)) % CHECK_MODULUS;

    var texts = [];
    for (var r = 0; r < rows.length; r++) {
      if (rows[r].length > ROWS_TEXT_MAX) return refuse("an id or an exit on this canvas is too long for the compact read: " + rows[r].slice(0, 200));
      var last = texts.length - 1;
      if (last >= 0 && texts[last].length + 1 + rows[r].length <= ROWS_TEXT_MAX) texts[last] += "\n" + rows[r];
      else texts.push(rows[r]);
    }
    var parts = Math.ceil(texts.length / ROWS_TEXTS_PER_PART);
    if (part > parts) return refuse("there is no part " + part + ": this read has " + parts);
    return {
      source: out.source,
      format: "compact 1",
      page: out.page === null ? null : out.page.split(/[?#]/)[0],
      part: part,
      parts: parts,
      check: check,
      nodeCount: out.nodes.length,
      lineCount: out.lines.length,
      rows: texts.slice((part - 1) * ROWS_TEXTS_PER_PART, part * ROWS_TEXTS_PER_PART),
    };
  }

  var seen = {};
  var edges = document.querySelectorAll(".react-flow__edge");
  var withHandle = 0;
  for (var i = 0; i < edges.length; i++) {
    var el = edges[i];
    var id = edgeId(el);
    if (id && seen[id]) continue;
    if (id) seen[id] = true;
    var label = el.getAttribute("aria-label");
    var m = label ? EDGE_LABEL.exec(label.trim()) : null;
    if (!m) {
      out.unreadable.push({ edge: id, label: label });
      continue;
    }
    var line = { edge: id, from: m[1], to: m[2] };
    var h = handleOf(el, m[1], m[2]);
    if (h.found) {
      line.handle = h.value;
      withHandle++;
    }
    out.lines.push(line);
  }
  out.handles = withHandle === 0 ? "none" : withHandle === out.lines.length ? "read" : "some";

  var nodes = document.querySelectorAll(".react-flow__node");
  for (var n = 0; n < nodes.length; n++) {
    var nid = nodes[n].getAttribute("data-id");
    var text = String(nodes[n].textContent || "").replace(/\s+/g, " ").trim();
    if (!nid) {
      out.unreadable.push({ node: text.slice(0, 80) });
      continue;
    }
    out.nodes.push({ id: nid, label: text.slice(0, 80) });
  }

  if (out.lines.length === 0 && out.nodes.length === 0 && out.unreadable.length === 0) {
    out.error = "no React Flow canvas on this page (no .react-flow__edge or .react-flow__node elements); open the journey in the editor and wait for it to draw";
  }
  return options === undefined ? JSON.stringify(out) : compact(options && options.part);
})();
