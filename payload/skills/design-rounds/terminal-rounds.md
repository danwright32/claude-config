# Design rounds: rounds about a Claude Code mod, the shared terminal

Part of [SKILL.md](SKILL.md), its section of the same name.

Every mod round on 2026-10-04 drew the same fake terminal by hand (title bar, transcript,
the band above the prompt, the prompt box, the gray status line), each with its own copy
of the helpers and stylesheet. Copies drift, and two rounds whose terminals differ have a
second variable nobody chose. So the terminal ships with the tool, dark only because Dan
never uses a light terminal. Ask for it in the spec and draw only what varies:

```json
{ "builder": "builder.js", "screen": "terminal", "variants": [ ... ] }
```

```js
function buildScreen(variant) {
  var T = Terminal;
  return T.screen({
    title: "claude-config",
    transcript: [T.user("keep going on the batch"), "Merging #653 once its checks pass."],
    band: [T.card(variant.card, [
      [T.amber("Work has more room"), "  ", T.button("Switch"), " ", T.button("Dismiss")],
      [T.dim("Use in claude.ai is not counted.")]
    ])]
  });
}
```

| Call | Draws |
| --- | --- |
| `T.screen({...})` | The window. Options: `title`, `transcript`, `band`, `prompt` (typed text, or `false` for none), `footer`, `status` (left out, the status line the status bar mod draws, as `docs/mods-design.md` records it; else text segments, divided by a bar, all in the line's one gray, since a colored segment throws; or `false`), `width` (820), `height` (330, a minimum, so a tall band grows the window rather than being cut off), `fontSize` (13) |
| A row | Text, a list of pieces, or anything below. `transcript`, `band` and a card each take a list of rows |
| `T.amber` `T.grey` `T.red` `T.violet` `T.bold` `T.dim` `T.white` | A run of text in that style; `T.run(text, "amber", "bold")` combines them |
| `T.button("Switch")` | `[ Switch ]`, bold white; `{disabled: true}` grays it |
| `T.user("words")` | A line of what the person typed, with its `>` |
| `T.card("box" or "rule" or "none", rows, {edge: "amber"})` | Rows boxed, ruled down the left edge, or grouped plain |
| `T.divider("violet")` | A rule across the band |
| `T.line(pieces, "dim")` | One line, optionally styled as a whole |

A misspelt style, card, edge or option throws, and the page's own strip quotes it. The
library owns one name, `Terminal`, and classes prefixed `term-`, so a builder's own `el`
and `.line` cannot collide with it; a round whose variable IS part of the terminal's look
overrides a `term-` rule in its own stylesheet, which comes after. The tool refuses a
screen it does not ship, a builder declaring `Terminal` itself, and a builder using
`Terminal` from a spec that did not ask for it. `example-terminal/` is a working round.
