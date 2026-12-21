# Style packages

A style package changes how one screen part looks. Phase 1: **infobar styles only**, made by us,
signed and shipped through our feed (docs/DECISIONS.md "Styles shipped separately in the store").
Slate (`infobar/slate`) was the first one; Cinematic (`infobar/cinematic`) left the image on 4 Dec and is one too. Channel list and Home layouts stay built in for now; the slot
names `channelList` and `home` are reserved for later phases.

## Where packages live

| | Folder |
|---|---|
| Box | `/usr/share/nonameos/styles/<slot>/<id>/`, installed by opkg (bridge `store.py`) |
| PC | `NONAMEOS_STYLES`, else `styles/` next to the program |
| Source | `ui/styles/<slot>/<id>/` (one recipe per package: `meta-nonameos/recipes-nonameos/nonameos-styles/`) |

The UI reads them with `Styles` (`ui/src/design/Styles.cpp`, SECURITY-CRITICAL). A package that fails a
check is skipped and the log says why; a profile that chose it sees Minimal until it is fixed.

## manifest.json (format 1)

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | `1` |
| `id` | yes | lowercase letters, digits and `-`, max 32, the same as the folder; the package is `nonameos-<slot>-<id>` |
| `slot` | yes | `infobar` |
| `contract` | yes | the data contract it needs (below); `1` today |
| `minUi` | yes | the oldest UI revision it works with (`102` = r102); PC builds do not check it |
| `version` | yes | the style's own version |
| `name` | yes | `{ "en", "fr", "ar" }`, English required |
| `description` | no | one or two lines, same language format; shown in Settings and Apps |
| `author`, `licence` | yes for shared styles | who made it, under which licence |
| `credit` | when the licence asks | shown in About → Licenses while the style is installed |
| `entry` | yes | the QML file drawn as the bar (plain file name, no folders) |
| `top` | no | a QML file drawn at the top of the screen while the bar shows |
| `frame` | no | `{ "x", "bottom" }`: where Watch places the bar (else the safe area) |
| `needs` | no | `"video"`, `"tracks"`: the bar asks the box for the picture size and the audio/subtitle tracks while it shows |
| `preview` | no | a PNG (480×270) of the bar (kept for the store's details page, not shown on the tile) |
| `tile` | no | `{ "background", "accent" }` (#RRGGBB): the Apps tile is drawn in these colours with the style's name and an "Infobar" badge, like an app tile. Missing: a colour picked from the name |
| `banner` | yes for our styles | how Apps > Infobars draws the style (below); copied into the store catalog so the banner looks right before a download |

### banner

The banner in Apps > Infobars and the details page are **drawn by the UI** (never a picture, never the
style's own code): a small drawing of the bar in the style's shape and colours, and the "What it shows" chips.

| Field | Meaning |
|---|---|
| `layout` | `"cards"` (a framed bar of four cards, like Slate) or `"fade"` (a black fade with thin dividers, like Cinematic) |
| `colours` | all eight, each `#rrggbb` (lower case in our files): `background` (the banner), `accent` (badge, chips, glow behind the TV preview), `frame` (the bar's frame or fade), `hotFrom` / `hotTo` (the warm cards' gradient), `cold` (the other cards), `soft` (a second highlight), `mark` (the picon's place) |
| `shows` | the "What it shows" chips: `{ "en": [...], "fr": [...], "ar": [...] }`, English required, 1-8 chips of 1-40 characters each, the same number in every language, plain text |

Checks (the same on the PC tool, the bridge and the UI): a wrong layout or colour leaves the whole banner
out (the banner then uses the theme's colours); a wrong chip list leaves that language out (English is used).

Checks: every file in the folder is a real file (no links), root's own and not writable by others on the
box; at most 64 files and 8 MB; manifest at most 64 KB; `entry`, `top` and `preview` must exist.

## Contract 1: what the infobar gives a style

The style's root item gets `required property var infobar` and reads only from it (never `Backend`):

| Property / function | Meaning |
|---|---|
| `channel` | `{ name, number, ref, picon, hd, encrypted, ... }` (IPTV: the IPTV channel) |
| `programme`, `nextOnes` | now `{ title, start, end, description }` and the next ones (array) |
| `iptv`, `iptvChannel`, `streamState` | IPTV channel or not; its state (`playing`, `stopped`, and from UI r178 `starting` / `reconnecting` until the picture is there; `streamWaiting` is true for those two) |
| `info`, `tuner` | service info and the tuner's signal sample (source, snr, strength, slot, orbpos, frequency ...) |
| `video` | picture size and shape (with `needs: ["video"]`) |
| `subtitleTracks`, `hasDolby` | from the audio/subtitle tracks (with `needs: ["tracks"]`) |
| `now` | the clock, seconds |
| `time(s)`, `ltr(text)`, `valid(v)`, `tunerName()`, `tunerDetail()`, `orbital(v)`, `fade(color, a)` | helpers |

Colours come from the skin: `Tokens.styleColor("infobar.<id>", key, fallback)` lets a skin's `theme.json`
change them under the group `"infobar.<id>"` inside `values` (colours, numbers or true/false; `ui/skins/README.md`). Text uses `qsTr`; our own styles use the app's translation
files (add the files to `qt_add_translations` in `ui/CMakeLists.txt`). Layouts mirror for Arabic.


## Adding a style of ours

1. Folder `ui/styles/infobar/<id>/` with `manifest.json`, the QML files, images, licence files.
2. Recipe `nonameos-infobar-<id>.bb` (copy Slate's) and add the package to `ALL` in `build/tools/boxes.py`.
3. Tour: it shows in Apps > Infobars (fake store on the PC uses `ui/styles` as the feed).

## Store catalog (format 1)

What the store shows before a download (docs/DECISIONS.md "Store catalog for infobar styles, Part 2").
Served next to the feed folders at `<feed base>/<machine>/store/`:

| File | What |
|---|---|
| `catalog.json` | every item: `kind`, `id`, `package` (`nonameos-<slot>-<id>`), `version` and `size` (from the feed), `minUi`, `contract`, `name` / `description` (`en`, `fr`, `ar`), `author`, `licence`, `languages`, `banner` (as in the manifest, above), `tile` and `preview` (`file`, `sha256`, `bytes`); plus `format` (1) and `generated` (Unix time) |
| `catalog.json.sig` | detached GPG signature with the feed key |
| `<id>-tile.png` | 480×300, made on the PC (style colours and name); only older UIs (before r108) show it, newer ones draw the banner |
| `<id>-preview.png` | at most 1280×720, the style drawn with sample data, cropped exactly to the bar (the details page shows it inside a drawn TV) |

How to make them:
1. Build the PC app, then `python build/tools/store_art.py` (pictures into `build/store-art/<id>/`).
2. `python build/tools/r2_upload.py --box <machine>` adds the catalog (`store_catalog.py`, signed on this PC)
   and uploads `store/` after the packages: pictures, then `catalog.json`, its signature last.

The box's bridge (`store_catalog.py`) checks the signature with opkg's own key store, the SHA-256 and size
of every picture and the banner's rules, keeps the last good catalog for when the store cannot be reached, and refuses an older one.
