# Themes (format 1)

A theme changes colours, sizes, corners, focus and shades. It is **data only**: one `theme.json`, no
program code (docs/DECISIONS.md "Custom themes"). Today the themes are built into the app
(`ui/skins/<id>/theme.json`: Default, Sand, Obsidian); a themes folder, USB import and the store come in
later steps (C, D, store) and use the same format and the same checker.

The UI reads a theme with `ThemeCheck` (`ui/src/design/ThemeCheck.cpp`, tests in `ui/tests/tst_themes.cpp`).

## theme.json

```json
{
  "format": 1,
  "id": "sand",
  "name": "Sand",
  "author": "Galiton",
  "version": "1.0.0",
  "licence": "CC-BY-4.0",
  "minUi": 104,
  "values": {
    "colors": { "accent": "#c9964f", "background": "#120e0a" }
  }
}
```

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | `1` (a number). Any other value: the theme is refused |
| `id` | yes | 1-40 lowercase letters, digits and `-` |
| `name` | yes | text, 1-60 characters (shown in Settings) |
| `author` | for shared themes | text, up to 80 characters |
| `version` | for shared themes | the theme's own version, text up to 20 characters |
| `licence` | for shared themes | text, up to 80 characters (artwork and colours you may share) |
| `minUi` | no | the oldest interface revision it needs (`104` = r104); the theme is refused on an older one. PC builds do not check it |
| `values` | yes | the values, in groups (below) |
| `choices` | no | the theme's own Theme style choices (below) |

Keys starting with `_` are comments (`"_readme"`), anywhere. Other parts this interface does not know are
ignored and logged, so a newer theme still loads on an older box. `layouts` is reserved (a later step:
layouts are data too, never code).

## Values

**Default's `theme.json` lists every value a theme can set**, with what it means. A theme lists only
what it changes; everything else comes from Default.

| Group | Values |
|---|---|
| `colors` | panel, text, accent and status colours; `sheen` (shine on tiles and artwork) and `track` (empty tracks, switches that are off, choices not picked) are see-through colours: each screen picks the opacity; `logoColors`: 1-16 colours for channels without a picon |
| `keys` | the dots of the four remote colour keys (`red`, `green`, `yellow`, `blue`): keep them close to the real key colours |
| `font` | `family` (only fonts built into the app: `Readex Pro`), weights 100-900 |
| `text` | text sizes, 16-120 px |
| `space` | spacing, 0-64 / 0-96 / 0-128 px |
| `radius` | corners, 0-999 px; `button`: buttons, tabs and chips (999 = round ends) |
| `focus` | `scale` 1.0-1.3, `lift` 0-24, `ringWidth` 0-12, `glow` 0-160 |
| `shade` | `liveDim` 0-1 (the dimmed layer over live TV); `strength` 0.5-2: every shade over live TV (light themes need more) |
| `motion` | `fast` 0-600 ms |
| `profile` | the profile icon colours |
| `cards` | Home's tiles: `homeLook` (`colour` or `backlit`) and their strengths |
| `<slot>.<style id>` | values for a style package, e.g. `"infobar.slate": { "accent": "#e0523c" }` (colours, numbers, true/false; at most 16 groups of 64 values; see `ui/styles/README.md`) |

Colours are `#RRGGBB` or `#AARRGGBB` (alpha first). Sizes are pixels on the 1920×1080 canvas.

## Theme style choices

Viewers can change a few things over any theme in Settings > Interface > Theme style (saved per profile):
accent colour, corners, text size, focus effect, animations, shade over live TV and panel see-through.
Each setting has fixed choices (`ui/src/design/ThemeStyle.cpp`); "Skin default" keeps the theme's own value.
The result goes through the same checker, so a choice that would make text hard to read is refused.

A theme may offer its own accent colours instead of the standard six (blue, teal, violet, rose, amber, green):

```json
"choices": {
  "accent": [
    { "id": "dune", "name": "Dune", "accent": "#a8721f", "accentHi": "#e8cfa4" }
  ]
}
```

Up to 6 entries, each with an `id` (lowercase letters, digits, `-`), two colours (`accent`: chosen items,
with white text on it; `accentHi`: lighter, used for text and focus glow) and a `name` (up to 30
characters, shown as it is). Only `accent` can be given by a theme.

## What the checker does

- Unknown groups and values: ignored, one log line each.
- A wrong value (wrong kind, out of range, not a colour, a font that is not built in): Default's value is
  used, one log line each. Whole-pixel values are rounded.
- **Refused** (the interface keeps the theme it had, the reason is logged and `Skin.problem(id)` returns
  it): wrong `format`, `id` or `name`, no `values`, `minUi` newer than the interface, `theme.json`
  larger than 64 KB or not valid JSON, or **text that is hard to read**: `textPrimary` and
  `textSecondary` need a contrast of at least 4.5:1 on `surface`, `surfaceSolid`, `surface2` and
  `background`, with the worst picture behind see-through panels (white behind a dark theme, black
  behind a light one).

## Rules for shared themes

Only colours and artwork you may share, with the licence named; no channel logos; no other projects'
names or branding (AGENTS.md "Legal rule").
