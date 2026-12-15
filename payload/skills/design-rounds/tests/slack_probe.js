/* What screens/slack.js draws, measured in a browser for test-slack-round.sh.

   The suite puts slack.css, slack.js and this file on one page, and reads the lines this leaves in
   the element with the id PROBE, one "name=value" per measurement. Every message here is invented. A case that
   throws is recorded as that case's own line, so one fault never hides the rest. */
(function () {
  "use strict";
  var out = [];
  function put(name, value) { out.push(name + "=" + String(value).replace(/\n/g, "\\n")); }
  function attempt(name, fn) {
    try { fn(); } catch (err) { put(name + ".threw", err && err.message ? err.message : err); }
  }
  function draw(options) {
    var base = { channel: "ops-alerts", messages: [] };
    Object.keys(options).forEach(function (k) { base[k] = options[k]; });
    /* The drawing draws only a text the round tool judged, so each case here hands over its own. */
    SlackMock.checked = (Array.isArray(base.messages) ? base.messages : [])
      .map(function (m) { return m && m.text; }).filter(function (t) { return typeof t === "string"; });
    var holder = document.createElement("div");
    holder.style.width = "1000px";
    holder.append(SlackMock.channel(base));
    document.body.append(holder);
    return holder;
  }
  function text(node) { return node ? node.textContent : "NONE"; }
  function all(node, selector) { return Array.prototype.slice.call(node.querySelectorAll(selector)); }
  function css(node, property) { return node ? getComputedStyle(node)[property] : "NONE"; }
  function px(node, property) { return node ? Math.round(parseFloat(getComputedStyle(node)[property])) : -1; }

  var TEXT = "*Nightly export failed* for <https://example.com/runs/41|run 41>\n" +
    "• 3 files were not written\n• the queue is paused\n" +
    "```\nexit 2: disk full\n  at step copy\n```\n" +
    "See `retry.sh` &amp; the _runbook_ ~soon~ &lt;b&gt;";

  attempt("text", function () {
    var holder = draw({ messages: [{ text: TEXT }] });
    var light = holder.querySelector(".slack-pane.slack-light");
    var dark = holder.querySelector(".slack-pane.slack-dark");
    put("text.panes", all(holder, ".slack-pane").length);
    put("text.light.background", css(light, "backgroundColor"));
    put("text.dark.background", css(dark, "backgroundColor"));
    put("text.light.color", css(light && light.querySelector(".slack-body"), "color"));
    put("text.dark.color", css(dark && dark.querySelector(".slack-body"), "color"));
    put("text.light.before.dark", light && dark && light.getBoundingClientRect().bottom <= dark.getBoundingClientRect().top + 1);
    put("text.channel", text(light.querySelector(".slack-channel-name")));
    put("text.hash", text(light.querySelector(".slack-hash")));
    put("text.sender", text(light.querySelector(".slack-sender")));
    put("text.badge", text(light.querySelector(".slack-app-badge")));
    put("text.time", text(light.querySelector(".slack-time")));
    put("text.standin", all(light, ".slack-avatar-standin").length);
    put("text.bold", all(light, ".slack-body b").map(text).join("|"));
    var link = light.querySelector(".slack-body a.slack-link");
    put("text.link", text(link) + " -> " + (link ? link.getAttribute("href") : "NONE"));
    put("text.codeblock", text(light.querySelector(".slack-body pre.slack-codeblock")));
    put("text.code", text(light.querySelector(".slack-body code.slack-code")));
    put("text.italic", text(light.querySelector(".slack-body i")));
    put("text.strike", text(light.querySelector(".slack-body s")));
    var body = text(light.querySelector(".slack-body"));
    put("text.list.lines", body.indexOf("• 3 files were not written") >= 0 && body.indexOf("• the queue is paused") >= 0);
    var first = light.querySelector(".slack-body");
    put("text.list.onownlines", first.getBoundingClientRect().height > 5 * px(first, "lineHeight"));
    put("text.entities", body.indexOf("& the") >= 0 && body.indexOf("<b>") >= 0);
    put("text.same.in.dark", text(dark.querySelector(".slack-body")) === body);
    put("text.notes", all(holder, ".slack-notes").length);
    put("text.font", px(first, "fontSize") + "/" + px(first, "lineHeight"));
  });

  attempt("app", function () {
    SlackMock.app = { name: "Harbor Alerts", picture: "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciLz4=" };
    var holder = draw({ time: "4:05 PM", messages: [{ text: "one" }, { text: "two" }] });
    var light = holder.querySelector(".slack-light");
    put("app.sender", all(light, ".slack-sender").map(text).join("|"));
    var picture = light.querySelector("img.slack-avatar");
    put("app.picture", picture ? picture.getAttribute("src").slice(0, 26) : "NONE");
    put("app.picture.size", picture ? picture.getBoundingClientRect().width + "x" + picture.getBoundingClientRect().height : "NONE");
    put("app.standin", all(light, ".slack-avatar-standin").length);
    put("app.time", all(light, ".slack-time").map(text).join("|"));
    put("app.messages", all(light, ".slack-message").length);
    SlackMock.app = null;
  });

  var BLOCKS = [
    { type: "header", text: { type: "plain_text", text: "Header words" } },
    { type: "section", text: { type: "mrkdwn", text: "*Section words* in a block." } },
    { type: "section", fields: [{ type: "mrkdwn", text: "*Run*\n41" }, { type: "mrkdwn", text: "*Step*\ncopy" }] },
    { type: "actions", elements: [
      { type: "button", text: { type: "plain_text", text: "Retry the export" }, style: "primary", action_id: "retry" }] }
  ];
  function own(node) { return css(node, "color") + " on " + css(node, "backgroundColor"); }

  attempt("blocks", function () {
    var holder = draw({ messages: [{ text: "*Nightly export failed* at the copy step.", blocks: BLOCKS }] });
    var light = holder.querySelector(".slack-light");
    var dark = holder.querySelector(".slack-dark");
    var body = light.querySelector(".slack-body");
    put("blocks.drawn", all(holder, "button, table, hr, .slack-block").length + "/" +
      (text(body).indexOf("Header words") >= 0 || text(body).indexOf("Section words") >= 0 || text(body).indexOf("Retry the export") >= 0));
    put("blocks.text", text(body.querySelector("b")));
    var line = light.querySelector(".slack-body .slack-undrawn");
    put("blocks.line", all(holder, ".slack-undrawn").map(text).join("|"));
    put("blocks.line.under.text", !!line && line.getBoundingClientRect().top >= body.querySelector("b").getBoundingClientRect().bottom - 1);
    put("blocks.line.own", !!line && own(line) === own(dark.querySelector(".slack-undrawn")) && css(line, "backgroundColor") !== css(light, "backgroundColor") &&
      css(line, "backgroundColor") !== css(dark, "backgroundColor"));
    put("blocks.line.dashed", css(line, "borderTopStyle"));
    put("blocks.notes", all(holder, ".slack-notes li").map(text).join("|"));
  });

  attempt("blocksonly", function () {
    var holder = draw({ messages: [{ text: "one" }, { blocks: [{ type: "section", text: { type: "mrkdwn", text: "Section words" } }] }] });
    var bodies = all(holder.querySelector(".slack-light"), ".slack-body");
    put("blocksonly.first", all(bodies[0], ".slack-undrawn").length + "/" + text(bodies[0]));
    put("blocksonly.line", text(bodies[1]));
    put("blocksonly.notes", all(holder, ".slack-notes li").map(text).join("|"));
  });

  attempt("notdrawn", function () {
    var holder = draw({ messages: [{
      text: "kept", username: "Other name", icon_emoji: ":ghost:", thread_ts: "1700000000.000100",
      attachments: [{ color: "#36a64f", text: "old style" }] }] });
    var notes = all(holder, ".slack-notes li").map(text);
    put("notdrawn.strips", all(holder, ".slack-notes").length);
    put("notdrawn.count", notes.length);
    ["attachments", "username", "icon_emoji", "thread"].forEach(function (word) {
      put("notdrawn.names." + word, notes.some(function (n) { return n.indexOf(word) >= 0; }));
    });
    var light = holder.querySelector(".slack-light");
    put("notdrawn.rest.drawn", text(light.querySelector(".slack-body")));
    put("notdrawn.sender", text(light.querySelector(".slack-sender")));
  });

  attempt("inline", function () {
    var holder = draw({ messages: [{ text: "<!here> <@U012AB3CD> <#C024BE91L|deploys> <!subteam^S01|@oncall> :warning: :+1: :not_a_real_one: at 10:30:45 <https://example.com/a>" }] });
    var light = holder.querySelector(".slack-light");
    put("inline.mentions", all(light, ".slack-mention").map(text).join("|"));
    put("inline.emoji", all(light, ".slack-emoji").length);
    put("inline.unknown.kept", text(light.querySelector(".slack-body")).indexOf(":not_a_real_one:") >= 0);
    put("inline.time.kept", text(light.querySelector(".slack-body")).indexOf("10:30:45") >= 0);
    put("inline.barelink", text(light.querySelector("a.slack-link")));
    var notes = all(holder, ".slack-notes li").map(text);
    put("inline.notes", notes.length);
    put("inline.notes.name", notes.some(function (n) { return n.indexOf(":not_a_real_one:") >= 0; }) + "/" +
      notes.some(function (n) { return n.indexOf("U012AB3CD") >= 0; }) + "/" + notes.some(function (n) { return n.indexOf(":30:") >= 0; }));
  });

  attempt("markup", function () {
    var holder = draw({ messages: [{ text: "a <img src=x onerror=window.SLACK_PROBE_HIT=1> b *not closed and 2 * 3 * 4 and snake_case_name stay", mrkdwn: true }, { text: "*plain*", mrkdwn: false }] });
    var light = holder.querySelector(".slack-light");
    put("markup.injected", all(holder, "img:not(.slack-avatar)").length + "/" + (window.SLACK_PROBE_HIT ? "ran" : "inert"));
    put("markup.stray", all(light, ".slack-message:first-child .slack-body b").length + "/" + all(light, ".slack-message:first-child .slack-body i").length);
    put("markup.plain", text(light.querySelectorAll(".slack-body")[1]) + "/" + light.querySelectorAll(".slack-body")[1].querySelectorAll("b").length);
  });

  attempt("long", function () {
    var long = "", i;
    for (i = 0; i < 40; i++) long += "Line " + (i + 1) + " of a long report about the nightly export, which goes on for some time.\n";
    long += "https://example.com/" + new Array(400).join("a");
    var holder = draw({ messages: [{ text: long + "\n```\n" + new Array(300).join("b") + "\n```" }] });
    var light = holder.querySelector(".slack-light");
    put("long.fits", light.scrollWidth <= light.clientWidth && holder.scrollWidth <= 1000);
    put("long.whole", text(light.querySelector(".slack-body")).indexOf("Line 40 of") >= 0);
    put("long.unclipped", light.scrollHeight <= light.clientHeight + 1);
  });

  [["no messages", { messages: [] }, "messages"],
   ["no channel", { channel: "", messages: [{ text: "x" }] }, "channel"],
   ["an unknown option", { messages: [{ text: "x" }], theme: "dark" }, "theme"],
   ["an empty message", { messages: [{}] }, "text"],
   ["blocks that are no list", { messages: [{ blocks: { type: "section" } }] }, "blocks"],
   ["a block with no type", { messages: [{ blocks: [{ text: "x" }] }] }, "type"]
  ].forEach(function (c) {
    var said = "accepted";
    try { draw(c[1]); } catch (err) { said = String(err && err.message ? err.message : err); }
    put("refused." + c[0].replace(/ /g, "_"), (said.indexOf("SlackMock: ") === 0 && said.indexOf(c[2]) >= 0) ? "refused" : said);
  });

  /* A text the round tool never handed over was not judged by the slack-alerts checker, and is not
     drawn (claude-config#5091). */
  (function () {
    var JUDGED = "*The nightly export stopped at the copy step*\n<https://example.com/runs/41|View run 41>";
    function tried(name, checked, messages) {
      if (checked === undefined) delete SlackMock.checked; else SlackMock.checked = checked;
      var said = "drawn";
      try { SlackMock.channel({ channel: "ops-alerts", messages: messages }); } catch (err) { said = String(err && err.message ? err.message : err); }
      put("checked." + name, said);
    }
    tried("judged", [JUDGED], [{ text: JUDGED }]);
    tried("reply", [JUDGED], [{ text: JUDGED }, { text: "A reply nobody judged" }]);
    tried("changed", [JUDGED], [{ text: JUDGED + " now" }]);
    tried("emptylist", [], [{ text: JUDGED }]);
    tried("nolist", undefined, [{ text: JUDGED }]);
    tried("nulllist", null, [{ text: JUDGED }]);
    /* A text would answer indexOf for any part of itself, so the list has to be a list. */
    tried("textforlist", JUDGED, [{ text: "nightly export" }]);
    tried("blocksalone", [JUDGED], [{ blocks: [{ type: "section", text: { type: "mrkdwn", text: "Section words" } }] }]);
  })();

  put("globals", Object.keys(window).filter(function (k) { return /slack/i.test(k) && k !== "SLACK_PROBE_HIT"; }).join(","));
  var pre = document.createElement("pre");
  pre.id = "PROBE";
  pre.textContent = out.join("\n");
  document.body.append(pre);
})();
