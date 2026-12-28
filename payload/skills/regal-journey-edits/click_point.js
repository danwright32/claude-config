(function (nodeId) {
  "use strict";
  var MARGIN = 4;
  var STEPS = [0.5, 0.35, 0.65, 0.2, 0.8, 0.1, 0.9];

  if (typeof nodeId !== "string" || !nodeId) return { error: "name the node: the script's last line takes the node's id in quotes" };

  function hasClass(el, name) {
    return (" " + (el.getAttribute("class") || "") + " ").indexOf(" " + name + " ") >= 0;
  }
  function mayBeBlanked(text) {
    return /=|^[\w-]+\.[\w-]+\.[\w-]+$|^[A-Za-z0-9+/]{20,}$/.test(text);
  }
  function cut(text) {
    return text.slice(0, 80).replace(/[\ud800-\udbff]$/, "");
  }
  function describe(el) {
    if (!el) return "nothing (off the screen)";
    var label = el.getAttribute("aria-label") || el.getAttribute("class") || "";
    return "<" + String(el.tagName).toLowerCase() + ">" + (label && !mayBeBlanked(label) && !mayBeBlanked(cut(label)) ? " " + cut(label) : "");
  }
  function landsOnNode(hit) {
    for (var el = hit; el; el = el.parentElement) {
      if (el === node) return true;
      if (/^(BUTTON|A|INPUT|TEXTAREA|SELECT)$/i.test(el.tagName)) return false;
      if (el.getAttribute("role") === "button" || hasClass(el, "react-flow__handle")) return false;
    }
    return false;
  }

  var node = null;
  var nodes = document.querySelectorAll(".react-flow__node");
  for (var i = 0; i < nodes.length && !node; i++) if (nodes[i].getAttribute("data-id") === nodeId) node = nodes[i];
  if (!node) return { error: "no node with this id is drawn on the canvas" };

  var box = node.getBoundingClientRect();
  var text = String(node.textContent || "").replace(/\s+/g, " ").trim();
  var label = mayBeBlanked(text) || mayBeBlanked(cut(text)) ? "(left out: the browser tool may blank it)" : cut(text);
  if (box.right <= 0 || box.bottom <= 0 || box.left >= innerWidth || box.top >= innerHeight) {
    return { label: label, error: "this node is off the screen; move the canvas until it shows, then run this again" };
  }
  var blockers = [];
  for (var r = 0; r < STEPS.length; r++) {
    for (var c = 0; c < STEPS.length; c++) {
      var x = Math.round(box.left + box.width * STEPS[c]);
      var y = Math.round(box.top + box.height * STEPS[r]);
      var around = [[x, y], [x - MARGIN, y], [x + MARGIN, y], [x, y - MARGIN], [x, y + MARGIN],
        [x - MARGIN, y - MARGIN], [x + MARGIN, y - MARGIN], [x - MARGIN, y + MARGIN], [x + MARGIN, y + MARGIN]];
      var blocked = null;
      for (var a = 0; a < around.length && !blocked; a++) {
        var hit = document.elementFromPoint(around[a][0], around[a][1]);
        if (!landsOnNode(hit)) blocked = describe(hit);
      }
      if (!blocked) return { label: label, x: x, y: y, viewportWidth: innerWidth, viewportHeight: innerHeight };
      if (blockers.indexOf(blocked) < 0) blockers.push(blocked);
    }
  }
  return { label: label, error: "no clear point on this node, so do not click it here; zoom in or move the canvas and run this again. In the way: " + blockers.slice(0, 4).join("; ") };
})();
