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
    { type: "header", text: { type: "plain_text", text: "Nightly export failed" } },
    { type: "section", text: { type: "mrkdwn", text: "*3 files* were not written to <https://example.com/bucket|the bucket>." } },
    { type: "section", fields: [
      { type: "mrkdwn", text: "*Run*\n41" }, { type: "mrkdwn", text: "*Started*\n2:10 AM ET" },
      { type: "mrkdwn", text: "*Step*\ncopy" }, { type: "plain_text", text: "Exit *2*" }] },
    { type: "divider" },
    { type: "rich_text", elements: [
      { type: "rich_text_section", elements: [
        { type: "text", text: "What to do, " }, { type: "text", text: "in order", style: { bold: true } },
        { type: "text", text: ": " }, { type: "link", url: "https://example.com/runbook", text: "the runbook" }] },
      { type: "rich_text_list", style: "bullet", elements: [
        { type: "rich_text_section", elements: [{ type: "text", text: "Free space on the volume" }] },
        { type: "rich_text_section", elements: [{ type: "text", text: "Run " }, { type: "text", text: "retry.sh", style: { code: true } }] }] },
      { type: "rich_text_list", style: "ordered", elements: [
        { type: "rich_text_section", elements: [{ type: "text", text: "Confirm the count" }] }] },
      { type: "rich_text_preformatted", elements: [{ type: "text", text: "df -h /data" }] },
      { type: "rich_text_quote", elements: [{ type: "text", text: "No space left on device" }] }] },
    { type: "table", column_settings: [{}, {}, { align: "right" }], rows: [
      [{ type: "raw_text", text: "File" }, { type: "raw_text", text: "State" }, { type: "raw_text", text: "Rows" }],
      [{ type: "raw_text", text: "orders.csv" }, { type: "raw_text", text: "missing" }, { type: "raw_text", text: "18,204" }],
      [{ type: "raw_text", text: "refunds.csv" }, { type: "rich_text", elements: [{ type: "rich_text_section", elements: [{ type: "text", text: "partial", style: { bold: true } }] }] }, { type: "raw_text", text: "311" }]] },
    { type: "actions", elements: [
      { type: "button", text: { type: "plain_text", text: "Retry the export" }, style: "primary", action_id: "retry" },
      { type: "button", text: { type: "plain_text", text: "Pause the queue" }, style: "danger", action_id: "pause" },
      { type: "button", text: { type: "plain_text", text: "Snooze" }, action_id: "snooze" },
      { type: "button", text: { type: "plain_text", text: "Open the run" }, url: "https://example.com/runs/41" }] },
    { type: "context", elements: [
      { type: "mrkdwn", text: "Posted by the *export watcher*" }, { type: "plain_text", text: "Checked every 5 minutes" }] }
  ];

  attempt("blocks", function () {
    var holder = draw({ messages: [{ text: "fallback only", blocks: BLOCKS }] });
    var light = holder.querySelector(".slack-light");
    var dark = holder.querySelector(".slack-dark");
    var body = light.querySelector(".slack-body");
    put("blocks.fallback.drawn", text(body).indexOf("fallback only") >= 0);
    put("blocks.header", text(light.querySelector(".slack-header")));
    var sectionText = light.querySelector(".slack-section .slack-section-text");
    put("blocks.section.bold", text(sectionText && sectionText.querySelector("b")));
    put("blocks.section.link", text(sectionText && sectionText.querySelector("a.slack-link")));
    put("blocks.header.larger", px(light.querySelector(".slack-header"), "fontSize") > px(sectionText, "fontSize"));
    put("blocks.header.weight", css(light.querySelector(".slack-header"), "fontWeight"));
    var fields = all(light, ".slack-fields .slack-field");
    put("blocks.fields", fields.length);
    if (fields.length === 4) {
      var box = fields.map(function (f) { return f.getBoundingClientRect(); });
      put("blocks.fields.twocolumns", Math.abs(box[0].top - box[1].top) < 1 && box[0].left < box[1].left &&
        box[2].top > box[0].top && Math.abs(box[2].left - box[0].left) < 1);
    }
    put("blocks.fields.plain", text(fields[3]) + "/" + (fields[3] ? fields[3].querySelectorAll("b").length : -1));
    put("blocks.divider", all(light, "hr.slack-divider").length);
    put("blocks.rich.bold", text(light.querySelector(".slack-rich b")));
    put("blocks.rich.link", text(light.querySelector(".slack-rich a.slack-link")));
    put("blocks.rich.bullets", all(light, ".slack-rich ul.slack-list > li").map(text).join("|"));
    put("blocks.rich.ordered", all(light, ".slack-rich ol.slack-list > li").map(text).join("|"));
    put("blocks.rich.code", text(light.querySelector(".slack-rich li code.slack-code")));
    put("blocks.rich.pre", text(light.querySelector(".slack-rich pre.slack-codeblock")));
    put("blocks.rich.quote", text(light.querySelector(".slack-rich blockquote.slack-quote")));
    var rows = all(light, "table.slack-table tr");
    put("blocks.table", rows.length + " rows, " + (rows[0] ? rows[0].children.length : 0) + " columns");
    put("blocks.table.head", rows[0] ? rows[0].children[0].tagName + ":" + css(rows[0].children[0], "fontWeight") : "NONE");
    put("blocks.table.align", rows[1] ? css(rows[1].children[2], "textAlign") : "NONE");
    put("blocks.table.rich", rows[2] ? text(rows[2].children[1].querySelector("b")) : "NONE");
    var buttons = all(light, ".slack-actions button.slack-button");
    put("blocks.buttons", buttons.map(text).join("|"));
    put("blocks.button.primary", css(buttons[0], "backgroundColor") + " " + css(buttons[0], "color"));
    put("blocks.button.danger", css(buttons[1], "color"));
    put("blocks.button.plain", css(buttons[2], "backgroundColor") + " " + css(buttons[2], "borderTopStyle"));
    put("blocks.button.dark", css(dark.querySelector(".slack-actions button.slack-button:nth-child(3)"), "backgroundColor"));
    put("blocks.button.native", css(buttons[2], "appearance") + " " + px(buttons[2], "borderTopLeftRadius") + " " + css(buttons[2], "fontWeight"));
    put("blocks.button.inert", buttons.every(function (b) { return b.getAttribute("type") === "button"; }));
    var context = light.querySelector(".slack-context");
    put("blocks.context", all(light, ".slack-context .slack-context-item").map(text).join("|"));
    put("blocks.context.smaller", px(context, "fontSize") < px(sectionText, "fontSize"));
    put("blocks.context.bold", text(context && context.querySelector("b")));
    put("blocks.order", all(body, ".slack-block").map(function (b) {
      return b.className.replace(/\bslack-block\b/, "").replace(/slack-/g, "").trim();
    }).join(","));
    put("blocks.notes", all(holder, ".slack-notes").length);
  });

  attempt("notdrawn", function () {
    var holder = draw({ messages: [{
      text: "fallback", username: "Other name", icon_emoji: ":ghost:", thread_ts: "1700000000.000100",
      attachments: [{ color: "#36a64f", text: "old style" }],
      blocks: [
        { type: "image", image_url: "https://example.com/chart.png", alt_text: "a chart" },
        { type: "section", text: { type: "mrkdwn", text: "Pick one" }, accessory: { type: "overflow", options: [] } },
        { type: "actions", elements: [
          { type: "static_select", options: [] },
          { type: "button", text: { type: "plain_text", text: "Delete the export" }, confirm: { title: { type: "plain_text", text: "Sure?" } } }] },
        { type: "input", label: { type: "plain_text", text: "Why" }, element: { type: "plain_text_input" } },
        { type: "context", elements: [{ type: "image", image_url: "https://example.com/dot.png", alt_text: "dot" }, { type: "mrkdwn", text: "kept" }] }
      ] }] });
    var notes = all(holder, ".slack-notes li").map(text);
    put("notdrawn.strips", all(holder, ".slack-notes").length);
    put("notdrawn.count", notes.length);
    ["image block", "accessory", "static_select", "confirmation", "input block", "attachments", "username", "icon_emoji", "thread", "image in a context"].forEach(function (word) {
      put("notdrawn.names." + word.replace(/ /g, "_"), notes.some(function (n) { return n.indexOf(word) >= 0; }));
    });
    var light = holder.querySelector(".slack-light");
    put("notdrawn.rest.drawn", text(light.querySelector(".slack-section-text")) + "|" + all(light, "button.slack-button").map(text).join("|") +
      "|" + all(light, ".slack-context-item").map(text).join("|"));
    put("notdrawn.sender", text(light.querySelector(".slack-sender")));
  });

  attempt("inline", function () {
    var holder = draw({ messages: [{ text: "<!here> <@U012AB3CD> <#C024BE91L|deploys> <!subteam^S01|@oncall> :warning: :not_a_real_one: at 10:30:45 <https://example.com/a>" }] });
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
   ["a block with no type", { messages: [{ blocks: [{ text: "x" }] }] }, "type"],
   ["a section with nothing in it", { messages: [{ blocks: [{ type: "section" }] }] }, "section"]
  ].forEach(function (c) {
    var said = "accepted";
    try { draw(c[1]); } catch (err) { said = String(err && err.message ? err.message : err); }
    put("refused." + c[0].replace(/ /g, "_"), (said.indexOf("SlackMock: ") === 0 && said.indexOf(c[2]) >= 0) ? "refused" : said);
  });

  put("globals", Object.keys(window).filter(function (k) { return /slack/i.test(k) && k !== "SLACK_PROBE_HIT"; }).join(","));
  var pre = document.createElement("pre");
  pre.id = "PROBE";
  pre.textContent = out.join("\n");
  document.body.append(pre);
})();
