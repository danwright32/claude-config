/* A Slack message as Slack shows it, on its light and dark themes, for design rounds about what
   code posts to Slack (claude-config#3971, #4343).

   A spec asks for it with "screen": "slack", and make-switcher.py puts this file and slack.css in
   each option's document ahead of the round's own builder. The builder hands over what the code
   sends, as it sends it, and states nothing about how Slack looks:

     function buildScreen(variant) {
       return SlackMock.channel({ channel: "ops-alerts", messages: [variant.message] });
     }

   A message is the payload the code hands Slack, by its API or a webhook: "text" in Slack's own markup
   (*bold*, _italic_, ~struck~, `code`, a fenced code block, <https://address|label>, a line
   starting with >, <!here>, <@U123>, <#C123|name>, :emoji_code:), or "blocks", which Slack shows
   in place of the text. Blocks drawn: header, section (text and fields), context, actions with
   buttons (plain, primary, danger, and one that opens a link), divider, rich_text (sections,
   lists, code blocks, quotes) and table. Anything else is left out of the drawing and named in a
   strip under it, once for the option, so nothing missing passes for something Slack would not show.

   The sender is SlackMock.app, { name, picture }, which the tool sets from the project's own
   CLAUDE.md; with none it is a stand in. Options: channel (its name, no hash), messages (a list,
   each drawn whole, oldest first) and time (the time shown on each, "9:41 AM" when left out, so a
   round never depends on the clock).

   Everything lives under the one name SlackMock and classes prefixed slack-, so a builder's own
   names cannot collide with it. A mistake THROWS, naming what was wrong, and the switcher shows a
   throwing builder's words on the page, so a typo is a sentence on screen and never a blank pane. */
var SlackMock = (function () {
  "use strict";

  var OPTIONS = ["channel", "messages", "time"];
  var STAND_IN = { name: "Slack app", picture: null };
  /* The emoji codes alerts use most, by Slack's own names, each as the code points Slack's rich
     text gives for it. Any other code is shown as typed and named in the strip, since Slack would
     draw a picture this file does not hold. */
  var EMOJI = {
    warning: "26a0-fe0f", white_check_mark: "2705", heavy_check_mark: "2714-fe0f", x: "274c",
    rotating_light: "1f6a8", red_circle: "1f534", large_yellow_circle: "1f7e1",
    large_green_circle: "1f7e2", no_entry: "26d4", octagonal_sign: "1f6d1", construction: "1f6a7",
    fire: "1f525", bell: "1f514", eyes: "1f440", hourglass: "231b", information_source: "2139-fe0f",
    calendar: "1f4c5", memo: "1f4dd", link: "1f517", email: "2709-fe0f", mag: "1f50d", bulb: "1f4a1",
    rocket: "1f680", tada: "1f389", wave: "1f44b", thumbsup: "1f44d", "+1": "1f44d",
    moneybag: "1f4b0", chart_with_upwards_trend: "1f4c8", chart_with_downwards_trend: "1f4c9",
    robot_face: "1f916"
  };
  var CODE_POINTS = /^[0-9a-f]+(-[0-9a-f]+)*$/i;

  function refuse(message) { throw new Error("SlackMock: " + message); }

  function node(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function isObject(value) { return !!value && typeof value === "object" && !Array.isArray(value); }

  /* Slack receives &, < and > as these three escapes and shows the characters. */
  function decode(text) {
    return text.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
  }

  function emojiPicture(points, name) {
    var characters = String.fromCodePoint.apply(String, points.split("-").map(function (hex) { return parseInt(hex, 16); }));
    var e = node("span", "slack-emoji", characters);
    e.setAttribute("role", "img");
    e.setAttribute("aria-label", name.replace(/_/g, " "));
    return e;
  }

  function emoji(name, notes) {
    if (Object.prototype.hasOwnProperty.call(EMOJI, name)) return emojiPicture(EMOJI[name], name);
    notes.add("The emoji code :" + name + ": is shown as typed. Slack draws its picture when it knows the code.");
    return document.createTextNode(":" + name + ":");
  }

  function mention(text) { return node("span", "slack-mention", text); }

  function link(address, label) {
    var a = node("a", "slack-link", label);
    a.setAttribute("href", address);
    return a;
  }

  /* What sits between < and > in Slack's markup: a link, a person, a channel, or a broadcast. */
  function angle(inside, notes) {
    var bar = inside.indexOf("|");
    var target = bar < 0 ? inside : inside.slice(0, bar);
    var label = bar < 0 ? "" : decode(inside.slice(bar + 1));
    if (/^(https?:\/\/|mailto:|tel:)/.test(target)) {
      return link(decode(target), label || decode(target).replace(/^(mailto|tel):/, ""));
    }
    if (target.charAt(0) === "@") {
      if (!label) notes.add("The person " + target.slice(1) + " is shown by their id. Slack shows their name.");
      return mention("@" + (label || target.slice(1)));
    }
    if (target.charAt(0) === "#") {
      if (!label) notes.add("The channel " + target.slice(1) + " is shown by its id. Slack shows its name.");
      return mention("#" + (label || target.slice(1)));
    }
    if (target === "!here" || target === "!channel" || target === "!everyone") return mention("@" + target.slice(1));
    if (/^!subteam\^/.test(target)) {
      if (!label) notes.add("The group " + target.slice(9) + " is shown by its id. Slack shows its handle.");
      return mention(label ? (label.charAt(0) === "@" ? label : "@" + label) : "@" + target.slice(9));
    }
    if (/^!date\^/.test(target)) {
      notes.add("A date is shown as its fallback text. Slack shows it in the reader's own time zone.");
      return document.createTextNode(label || target);
    }
    return document.createTextNode("<" + decode(inside) + ">");
  }

  var EMOJI_CODE = ":([a-z0-9_+'-]*[a-z_][a-z0-9_+'-]*):";
  var ATOM = new RegExp("`([^`\\n]+)`|<([^<>\\n]+)>|(https?:\\/\\/[^\\s<>]*[^\\s<>.,;:!?'\")\\]])|" + EMOJI_CODE, "g");
  /* Two characters from the private use area, which no message holds, mark where a piece was set aside. */
  var HOLD_OPEN = String.fromCharCode(0xE000);
  var HOLD_CLOSE = String.fromCharCode(0xE001);
  var HELD = new RegExp(HOLD_OPEN + "(\\d+)" + HOLD_CLOSE);
  var EMPHASIS = /(^|[^\w])([*_~])(?=\S)([^\n]*?\S)\2(?![\w])/;
  var EMPHASIS_TAG = { "*": "b", "_": "i", "~": "s" };

  /* A colon right after a letter or digit is a time of day or a label, never an emoji code. */
  function insideWord(text, at) { return at > 0 && /[A-Za-z0-9]/.test(text.charAt(at - 1)); }

  /* One line of Slack's markup, as a fragment. Code, links and emoji codes are set aside first, so
     emphasis is read around them and never inside an address or a code span. */
  function inline(text, notes) {
    var atoms = [];
    var held = text.replace(ATOM, function (whole, code, inside, bare, name, at) {
      var made;
      if (code !== undefined) made = node("code", "slack-code", decode(code));
      else if (inside !== undefined) made = angle(inside, notes);
      else if (bare !== undefined) made = link(decode(bare), decode(bare));
      else if (insideWord(text, at)) return whole;
      else made = emoji(name, notes);
      atoms.push(made);
      return HOLD_OPEN + (atoms.length - 1) + HOLD_CLOSE;
    });

    function plain(run, into) {
      var parts = run.split(HELD), i;
      for (i = 0; i < parts.length; i++) {
        if (i % 2) into.append(atoms[Number(parts[i])]);
        else if (parts[i]) into.append(document.createTextNode(decode(parts[i])));
      }
    }
    function emphasis(run, into) {
      var m;
      while ((m = EMPHASIS.exec(run))) {
        plain(run.slice(0, m.index) + m[1], into);
        var e = node(EMPHASIS_TAG[m[2]]);
        emphasis(m[3], e);
        into.append(e);
        run = run.slice(m.index + m[0].length);
      }
      plain(run, into);
    }
    var out = document.createDocumentFragment();
    emphasis(held, out);
    return out;
  }

  /* Text sent with Slack's markup off, or a plain_text object: shown as typed, emoji codes aside. */
  function plainText(text, notes) {
    var out = document.createDocumentFragment();
    var last = 0;
    text.replace(new RegExp(EMOJI_CODE, "g"), function (whole, name, at) {
      if (insideWord(text, at)) return whole;
      out.append(document.createTextNode(text.slice(last, at)));
      out.append(emoji(name, notes));
      last = at + whole.length;
      return whole;
    });
    out.append(document.createTextNode(text.slice(last)));
    return out;
  }

  /* A whole text in Slack's markup: fenced code blocks, quoted lines, and every other line as sent. */
  function markup(text, notes) {
    var out = document.createDocumentFragment();
    var QUOTED = /^(&gt;|>) ?/;
    var pieces = text.split(/```([\s\S]*?)```/);
    pieces.forEach(function (piece, at) {
      if (at % 2) {
        out.append(node("pre", "slack-codeblock", decode(piece.replace(/^\n/, "").replace(/\n$/, ""))));
        return;
      }
      /* The line break beside a code block is the block's own edge, not an empty line. */
      if (at > 0) piece = piece.replace(/^\n/, "");
      if (at < pieces.length - 1) piece = piece.replace(/\n$/, "");
      if (!piece) return;
      var lines = piece.split("\n");
      var quote = null;
      lines.forEach(function (line, n) {
        var quoted = QUOTED.exec(line);
        if (quoted) {
          if (!quote) { quote = node("blockquote", "slack-quote"); out.append(quote); }
          else quote.append(document.createTextNode("\n"));
          quote.append(inline(line.slice(quoted[0].length), notes));
          return;
        }
        quote = null;
        out.append(inline(line, notes));
        if (n < lines.length - 1 && !QUOTED.test(lines[n + 1])) out.append(document.createTextNode("\n"));
      });
    });
    return out;
  }

  /* A Block Kit text object, { type: "mrkdwn" or "plain_text", text }. */
  function textObject(object, where, notes) {
    if (!isObject(object) || typeof object.text !== "string" ||
        (object.type !== "mrkdwn" && object.type !== "plain_text")) {
      refuse(where + ' takes a text object, { "type": "mrkdwn" or "plain_text", "text": "..." }, and was given ' +
             JSON.stringify(object) + ".");
    }
    return object.type === "mrkdwn" ? markup(object.text, notes) : plainText(object.text, notes);
  }

  function list(value, where) {
    if (!Array.isArray(value)) refuse(where + " is a list, and was given " + JSON.stringify(value) + ".");
    return value;
  }

  /* One inline piece of a rich_text block. */
  function richInline(piece, notes) {
    if (!isObject(piece) || typeof piece.type !== "string") {
      refuse('every piece of a rich text block has a "type", and one was ' + JSON.stringify(piece) + ".");
    }
    var made;
    if (piece.type === "text") made = document.createTextNode(String(piece.text === undefined ? "" : piece.text));
    else if (piece.type === "link") made = link(String(piece.url || ""), String(piece.text || piece.url || ""));
    else if (piece.type === "emoji") {
      made = typeof piece.unicode === "string" && CODE_POINTS.test(piece.unicode)
        ? emojiPicture(piece.unicode, String(piece.name || "emoji"))
        : emoji(String(piece.name || ""), notes);
    } else if (piece.type === "broadcast") made = mention("@" + String(piece.range || "here"));
    else if (piece.type === "user") {
      notes.add("The person " + piece.user_id + " is shown by their id. Slack shows their name.");
      made = mention("@" + piece.user_id);
    } else if (piece.type === "channel") {
      notes.add("The channel " + piece.channel_id + " is shown by its id. Slack shows its name.");
      made = mention("#" + piece.channel_id);
    } else if (piece.type === "usergroup") {
      notes.add("The group " + piece.usergroup_id + " is shown by its id. Slack shows its handle.");
      made = mention("@" + piece.usergroup_id);
    } else {
      notes.add("The " + piece.type + " piece of a rich text block is not drawn.");
      return document.createTextNode("");
    }
    var style = isObject(piece.style) ? piece.style : {};
    [["code", "code", "slack-code"], ["strike", "s"], ["italic", "i"], ["bold", "b"]].forEach(function (s) {
      if (style[s[0]]) { var wrap = node(s[1], s[2]); wrap.append(made); made = wrap; }
    });
    return made;
  }

  function richLine(element, into, notes) {
    list(element && element.elements, 'the "elements" of a rich text section').forEach(function (piece) {
      into.append(richInline(piece, notes));
    });
    return into;
  }

  /* One element of a rich_text block: a section, a list, a code block or a quote. */
  function richElement(element, notes) {
    if (!isObject(element) || typeof element.type !== "string") {
      refuse('every element of a rich text block has a "type", and one was ' + JSON.stringify(element) + ".");
    }
    if (element.type === "rich_text_section") return richLine(element, node("div", "slack-rich-section"), notes);
    if (element.type === "rich_text_preformatted") return richLine(element, node("pre", "slack-codeblock"), notes);
    if (element.type === "rich_text_quote") return richLine(element, node("blockquote", "slack-quote"), notes);
    if (element.type === "rich_text_list") {
      var made = node(element.style === "ordered" ? "ol" : "ul", "slack-list");
      var indent = Number(element.indent) || 0;
      if (indent > 0) made.style.marginLeft = (indent * 28) + "px";
      list(element.elements, 'the "elements" of a rich text list').forEach(function (item) {
        made.append(richLine(item, node("li"), notes));
      });
      return made;
    }
    notes.add("The " + element.type + " part of a rich text block is not drawn.");
    return document.createDocumentFragment();
  }

  function button(element, notes) {
    var label = textObject(element.text, "a button's text", notes);
    if (element.style !== undefined && element.style !== "primary" && element.style !== "danger") {
      refuse('a button\'s "style" is "primary" or "danger", or left out, and one was ' + JSON.stringify(element.style) + ".");
    }
    var made = node("button", "slack-button" + (element.style ? " slack-" + element.style : ""));
    made.setAttribute("type", "button");
    made.append(label);
    if (element.confirm !== undefined) {
      notes.add('The confirmation dialog of the button "' + made.textContent + '" is not drawn.');
    }
    return made;
  }

  function table(block, notes) {
    var made = node("table", "slack-block slack-table");
    var settings = Array.isArray(block.column_settings) ? block.column_settings : [];
    list(block.rows, 'the "rows" of a table block').forEach(function (row, r) {
      var line = node("tr");
      list(row, "a row of a table block").forEach(function (cell, c) {
        /* Slack reads a table's first row as its column headings. */
        var box = node(r === 0 ? "th" : "td");
        var align = isObject(settings[c]) ? settings[c].align : undefined;
        if (align === "center" || align === "right") box.style.textAlign = align;
        if (isObject(cell) && cell.type === "rich_text") {
          list(cell.elements, 'the "elements" of a rich text cell').forEach(function (e) { box.append(richElement(e, notes)); });
        } else if (isObject(cell) && cell.type === "raw_text" && typeof cell.text === "string") {
          box.textContent = cell.text;
        } else {
          refuse('a table cell is { "type": "raw_text", "text": "..." } or a rich_text object, and one was ' + JSON.stringify(cell) + ".");
        }
        line.append(box);
      });
      made.append(line);
    });
    return made;
  }

  /* One block, or nothing where the block is not drawn, which the strip then says. */
  function blockOf(block, notes) {
    if (!isObject(block) || typeof block.type !== "string" || !block.type) {
      refuse('every block has a "type", and one was ' + JSON.stringify(block) + ".");
    }
    var made;
    if (block.type === "header") {
      made = node("div", "slack-block slack-header");
      made.append(textObject(block.text, "a header block's text", notes));
      return made;
    }
    if (block.type === "section") {
      if (block.text === undefined && block.fields === undefined) {
        refuse('a section block has "text", "fields" or both, and one had neither.');
      }
      made = node("div", "slack-block slack-section");
      if (block.text !== undefined) {
        var words = node("div", "slack-section-text");
        words.append(textObject(block.text, "a section block's text", notes));
        made.append(words);
      }
      if (block.fields !== undefined) {
        var fields = node("div", "slack-fields");
        list(block.fields, 'the "fields" of a section block').forEach(function (field) {
          var box = node("div", "slack-field");
          box.append(textObject(field, "a field of a section block", notes));
          fields.append(box);
        });
        made.append(fields);
      }
      if (block.accessory !== undefined) {
        notes.add("The accessory of a section (" + (isObject(block.accessory) ? block.accessory.type : "unnamed") + ") is not drawn.");
      }
      return made;
    }
    if (block.type === "context") {
      made = node("div", "slack-block slack-context");
      list(block.elements, 'the "elements" of a context block').forEach(function (element) {
        if (isObject(element) && element.type === "image") {
          notes.add("An image in a context line is not drawn.");
          return;
        }
        var item = node("span", "slack-context-item");
        item.append(textObject(element, "an element of a context block", notes));
        made.append(item);
      });
      return made;
    }
    if (block.type === "actions") {
      made = node("div", "slack-block slack-actions");
      list(block.elements, 'the "elements" of an actions block').forEach(function (element) {
        if (isObject(element) && element.type === "button") made.append(button(element, notes));
        else notes.add("The " + (isObject(element) ? element.type : "unnamed") + " element of an actions block is not drawn.");
      });
      return made;
    }
    if (block.type === "divider") return node("hr", "slack-block slack-divider");
    if (block.type === "rich_text") {
      made = node("div", "slack-block slack-rich");
      list(block.elements, 'the "elements" of a rich text block').forEach(function (element) {
        made.append(richElement(element, notes));
      });
      return made;
    }
    if (block.type === "table") return table(block, notes);
    notes.add("The " + block.type + " block is not drawn.");
    return null;
  }

  function avatar(app) {
    if (app.picture) {
      var picture = node("img", "slack-avatar");
      picture.setAttribute("src", app.picture);
      picture.setAttribute("alt", "");
      picture.setAttribute("width", "36");
      picture.setAttribute("height", "36");
      return picture;
    }
    return node("span", "slack-avatar slack-avatar-standin", app.name.charAt(0).toUpperCase());
  }

  function messageOf(message, at, app, time, notes) {
    var where = "message " + (at + 1);
    if (!isObject(message)) refuse(where + " is the payload the code sends, an object, and was " + JSON.stringify(message) + ".");
    var body = node("div", "slack-body");
    if (message.blocks !== undefined) {
      list(message.blocks, 'the "blocks" of ' + where).forEach(function (block) {
        var made = blockOf(block, notes);
        if (made) body.append(made);
      });
      body.classList.add("slack-body-blocks");
    } else if (typeof message.text === "string" && message.text) {
      body.append(message.mrkdwn === false ? plainText(message.text, notes) : markup(message.text, notes));
    } else {
      refuse(where + ' has neither "text" nor "blocks", so there is nothing to draw for it.');
    }
    if (message.attachments !== undefined) notes.add("The message's attachments (the older layout with a colored bar) are not drawn.");
    if (message.username !== undefined) notes.add("The message's own username is not drawn: the sender shown is the app.");
    ["icon_emoji", "icon_url"].forEach(function (key) {
      if (message[key] !== undefined) notes.add("The message's own " + key + " is not drawn: the picture shown is the app's.");
    });
    if (message.thread_ts !== undefined) notes.add("A reply in a thread is drawn as a message in the channel.");

    var head = node("div", "slack-message-head");
    head.append(node("span", "slack-sender", app.name), node("span", "slack-app-badge", "APP"), node("span", "slack-time", time));
    var main = node("div", "slack-message-main");
    main.append(head, body);
    var made = node("div", "slack-message");
    made.append(avatar(app), main);
    return made;
  }

  function pane(theme, options, app, notes) {
    var bar = node("div", "slack-channel-bar");
    bar.append(node("span", "slack-hash", "#"), node("span", "slack-channel-name", options.channel));
    var messages = node("div", "slack-messages");
    options.messages.forEach(function (message, at) {
      messages.append(messageOf(message, at, app, options.time, notes));
    });
    var made = node("div", "slack-pane slack-" + theme);
    made.append(bar, messages);
    return made;
  }

  /* channel({ channel, messages, time }): the channel's pane with the messages in it, light above
     dark, and under them the strip naming whatever was not drawn. */
  function channel(given) {
    if (!isObject(given)) refuse("channel() takes one object of options: " + OPTIONS.join(", ") + ".");
    Object.keys(given).forEach(function (key) {
      if (OPTIONS.indexOf(key) < 0) refuse('unknown option "' + key + '". The options are ' + OPTIONS.join(", ") + ".");
    });
    var name = typeof given.channel === "string" ? given.channel.replace(/^#/, "").trim() : "";
    if (!name) refuse('"channel" is the channel\'s name, the one the code posts to, and was ' + JSON.stringify(given.channel) + ".");
    if (!Array.isArray(given.messages) || !given.messages.length) {
      refuse('"messages" is a list of at least one message, each the payload the code sends, and was ' + JSON.stringify(given.messages) + ".");
    }
    if (given.time !== undefined && (typeof given.time !== "string" || !given.time.trim())) {
      refuse('"time" is the time shown on each message, as text, and was ' + JSON.stringify(given.time) + ".");
    }
    var app = api.app || STAND_IN;
    if (!isObject(app) || typeof app.name !== "string" || !app.name) {
      refuse("SlackMock.app is { name, picture }, and was " + JSON.stringify(app) + ".");
    }
    var options = { channel: name, messages: given.messages, time: given.time || "9:41 AM" };
    /* Both themes draw the same payload, so a thing left out is said once. */
    var said = [];
    var notes = { add: function (note) { if (said.indexOf(note) < 0) said.push(note); } };
    var round = node("div", "slack-round");
    round.append(pane("light", options, app, notes), pane("dark", options, app, notes));
    if (said.length) {
      var strip = node("div", "slack-notes");
      strip.append(node("p", "slack-notes-title", "Not drawn as Slack shows it"));
      var lines = node("ul");
      said.forEach(function (note) { lines.append(node("li", "", note)); });
      strip.append(lines);
      round.append(strip);
    }
    /* The drawing is looked at, never used: a link in it goes nowhere. */
    round.addEventListener("click", function (event) {
      if (event.target && event.target.closest && event.target.closest("a.slack-link")) event.preventDefault();
    });
    return round;
  }

  var api = { app: null, channel: channel };
  return api;
})();
