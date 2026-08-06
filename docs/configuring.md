# Configuring Droidix

Reference for the config file and the console's behaviour. Most of this
is easier to do in the visual configurator (`tools/configurator.html`) —
these are the details behind what it writes, for hand-editing and for
understanding what the radio does with each setting.

## Per-model buttons

Every model gets its own, fully editable button/slider layout. It lives in a
plain Lua file at:

```
scripts/droidix/cfg_<modelkey>.lua
```

— inside the simulator's persist directory
(`<repo>/Ethos Simulator/<version>/persist/<radio>/scripts/droidix/`, see
the repo README's "Install" section) or, on a physical radio, at
`/scripts/droidix/cfg_<modelkey>.lua` on the SD card. `<modelkey>` is the
model's storage path (or its name, if no path is available) with anything
that isn't a letter/digit/underscore replaced by `_` — falls back to
`default` if the model API can't be read. This is a BYTE-level replacement
(Lua's `gsub("%W", "_")` matches bytes, not characters), so a non-ASCII
model name gets one `_` per UTF-8 byte, not per character — the
configurator's own model name sanitizes to `cfg_<model>.lua`
names with true byte-for-byte parity to this exact rule, not just a
same-looking approximation on plain ASCII input (see
`tools/configurator/lib/fileio.mjs`'s `sanitizeModelName`).

### How it gets there

You don't need to create this file by hand. The first time Droidix opens for
a model (including the first open after upgrading an older config file),
`cfg.commands` is empty, so it gets seeded from the built-in starter set (12
sounds + 8 moves + 4 moods + 2 sliders, 26 entries total) and written out on
the next debounced save (within 500 ms) — so the file is **self-documenting**:
open it and you're looking at your current button layout in exactly the
shape Droidix itself understands, ready to edit. The three canonical pages
are `page1` ("Sounds"), `page2` ("Moves"), and `page3` ("Extras" — moods
and sliders BOTH land here; "kinds mix freely on any page" is what makes a
combined page work, see "The `commands` schema" below). The seeded
**Sounds** page deliberately demonstrates the grid's own varied-size range
rather than a uniform button block: two 3×3 "hero" buttons (`Beep`, with its
speaker icon, and `Scream`) and two 2×3 standards (`Whistle`, `Chirp`)
across the top; five uniform 2×2 buttons (`Laugh`, `Grumble`, `Alarm`,
`Sad`, `Excited`) in the middle; and a row of compact controls at the
bottom — two 2×1 bars (`Chat 1`, `Chat 2`) plus one wide 4×1 bar (`Random`).
Moves stay a uniform 2×2 grid; the four seeded moods (state-kind, see below)
are also a uniform 2×2 block, sharing **Extras** with the two 5×1 sliders —
see "The layout grid" below for how `at`/`w`/`h` place any of this by hand.

### The layout grid

Every page — Sounds, Moves, Extras alike — lays its entries out on
the SAME fixed **10 columns × 6 rows = 60 cells**, numbered 1–60 in reading
order (left-to-right, top-to-bottom; cell 1 is the top-left, cell 60 the
bottom-right):

```
 1  2  3  4  5  6  7  8  9 10
11 12 13 14 15 16 17 18 19 20
21 22 23 24 25 26 27 28 29 30
31 32 33 34 35 36 37 38 39 40
41 42 43 44 45 46 47 48 49 50
51 52 53 54 55 56 57 58 59 60
```

Each command entry claims a rectangular block of cells with three fields:
`at` (the top-left cell it starts at), `w`, and `h` (its width/height in
cells). A `w=2, h=2` entry at `at=1` covers cells 1, 2, 11, 12 — a 2×2 block
in the top-left corner. The same 1–60 numbering is reused independently on
**every** page — one page's `at=41` and another page's `at=41` are different,
unrelated cells on two different screens, so nothing collides across pages.
The pixel size of one cell is derived from whatever window/zone Droidix is
actually drawn into at the time (the tool's own window, or a widget's zone),
so the same layout renders correctly at any size that clears the tile-mode
threshold (a zone too short for the grid falls back to a status tile) — you place buttons in
cells, never in pixels.

Proportional (slider) commands are placed on the grid exactly the same way —
a slider's `at`/`w`/`h` rect *is* its track, tick marks and all (there's no
separate slider-page kind any more — a proportional command renders as a
slider track wherever it's placed, on any page, mixed freely with
momentary/state buttons and label markers on that same page). The default
starter sliders are 5 cells wide × 1 cell tall, side by side on row 5 of
**Extras** (`page3`), alongside the four seeded mood buttons: `at=41, w=5,
h=1` and `at=46, w=5, h=1`.

If `at` is omitted, Droidix auto-places that entry for you: a default 2×2
block, filled in left-to-right/top-to-bottom into the first free cells on
that same page, skipping whatever other entries already have an explicit
placement. This auto-placement runs fresh every time the file loads and is
**never** written back to the file — an entry you add without a placement
keeps showing up in `cfg_<modelkey>.lua` with no `at`/`w`/`h` at all, forever,
even though it renders in a perfectly sensible spot every time Droidix opens.

Overlapping placements, a block that wraps past the right edge or overflows
the bottom edge, or a `w`/`h` less than 1, are all rejected — see "If your
edit is invalid" below.

### The `commands` schema

`cfg.commands` is a flat array; each entry is a table with:

| Key | Required for | Meaning |
|---|---|---|
| `id` | all | unique string identifier |
| `label` | all | button/slider/label text (also becomes the uppercased eyebrow label on sliders, and the marker text on a `label`-kind entry) |
| `kind` | all | `"momentary"`, `"state"`, `"proportional"`, or `"label"` — see "Command kinds" below |
| `slot` | momentary, state, proportional | button number, **1–45, unique across the whole file** — this is what gets encoded onto the wire: slots 1–15 are bank 1, 16–30 bank 2, 31–45 bank 3, each sending one of fifteen values on the command channel plus its bank on the bank channel (see `docs/protocol.md`); a `label` entry does NOT carry a slot (rejected if present — it has no wire representation at all) |
| `feedbackBit` | optional, state only | int **0–15, unique across the whole file** — which bit of the S.Port state-ack mask reports this button's current on/off; omit for a purely optimistic (never ack-confirmed) state button — see "State buttons (press-duration, ack-confirmed)" below |
| `page` | all | which page it appears on: `"page1"`, `"page2"`, or `"page3"` (`"settings"` is reserved — Settings is opened from the gear icon, not a page a command can target) |
| `at` | all (auto-placed if omitted) | top-left grid cell, 1–60, within the entry's own page — see "The layout grid" above |
| `w` | all (defaults to 2) | span width in cells |
| `h` | all (defaults to 2) | span height in cells |
| `icon` | optional, momentary/state/proportional | base icon name, no `-32`/`-48` suffix or extension — see "Icons" below; not valid on `label` |
| `image` | optional, momentary/state/proportional | a PNG filename (in `scripts/droidix/images/`) that REPLACES the whole bezel/face/gloss composition — see "Custom image buttons" below; not valid on `label` |
| `color` | optional, any kind | one of `"orange"`, `"green"`, `"blue"`, `"red"`, `"steel"` — the button's face color (or, on a `label` entry, its TEXT tint); defaults to a kind-based tone if omitted — see "Button color" below |

`mode`/`modeValue`/`toggleBit` **no longer exist** (protocol v1's latched/
mode-channel fields) — a hand-authored entry carrying any of them is
rejected with a message naming the retired field; see "Migrating from a
v1/pre-protocol-v2 setup" above for how an existing config's old `kind =
"latched"` entries convert automatically.

### Command kinds

- **`"momentary"`** — a fixed ~150 ms band pulse per tap; fires once, no
  persistent state.
- **`"state"`** — press-duration button: the band asserts continuously for
  as long as you hold it down, and the robot (not the radio) decides
  whether that was a tap (toggle) or a hold (active-while-held) — see
  "State buttons (press-duration, ack-confirmed)" below and
  [`docs/protocol.md`](docs/protocol.md) for the full wire semantics.
  Replaces protocol v1's `"latched"` kind and its `mode`/`modeValue` mode-
  channel fields entirely.
- **`"proportional"`** — a slider: `at`/`w`/`h` place its TRACK on the grid
  (tick marks and all), same as a button; a tap-drag sets its 0–100% value,
  sent as ARG alongside a ~150 ms band pulse. Renders as a slider track
  **wherever it's placed** — any page, mixed freely with buttons and
  labels; there is no separate "sliders page kind" any more (protocol v1
  had one).
- **`"label"`** — a purely visual, non-interactive marker: uppercased text
  with a subtle underline rule, no background panel (the hull shows
  through), no icon, no slot, no `feedbackBit`, no `image` — see "Label
  markers" below. Taps over a label's cells fall straight through as a
  no-op; it never occupies a hit region at all.

**Rendering now follows the *command's own* `kind`, not the page's.** Every
canonical page (`page1`/`page2`/`page3`) is the same kind internally — kinds
mix freely on any page, in any combination: a `"proportional"` command
renders as a slider track wherever you place it, a `"state"` command as a
button with seat-line/confirmed styling wherever you place it, and so on,
independent of which page it's on. (Protocol v1 dispatched on the *page's*
kind instead — a `"sliders"`-kind page rendered every entry as a track
regardless of that entry's own `kind`, and a `"proportional"` command placed
on a grid page rendered as an ordinary button. That page-kind dispatch is
gone; per-command dispatch replaced it entirely.)

### Button color

Every entry may carry an optional `color`: one of `"orange"`, `"green"`,
`"blue"`, `"red"`, or `"steel"` — the five arcade button faces
(`ui/theme.lua`'s `TH.palette().faces`, see "Astromech identity" above). On
a `label` entry, this same field tints the marker's TEXT instead of a face
background (labels have no face to fill). Leave it out and Droidix picks a
sensible default from the entry's own `kind`: `"steel"` for `"momentary"`,
`"blue"` for `"state"` and `"proportional"` (`main.lua`'s `faceNameFor`; a
`label` with no color defaults to `"steel"` text, `CP.drawLabelMarker`). An
invalid name (anything other than the five above) is rejected exactly like
an invalid `slot`/`page`/`feedbackBit` — see "If your edit is invalid"
below. The seeded starter set carries an explicit `color` on every entry,
mirroring the approved mockup's spirit rather than relying on the kind
fallback (`ui/pages.lua`'s own comment spells out the mapping): sounds are
`"orange"` except `"Random"` → `"red"`; moves are `"steel"` except
`"Dome L"`/`"Dome R"` → `"blue"`; moods and sliders are `"blue"` (also each
their own kind's default, spelled out explicitly rather than left
implicit). The color only visually applies to a button's face
(`CP.drawButton`'s fill/gloss/seat-line) — a slider's own track
(`CP.drawSliderTrack`) always renders its fixed blue fill/tick styling
regardless of `color`, so setting one on a proportional entry is accepted
but currently has no visible effect there.

A page only appears if some command references it, so deleting every
`page2` entry removes the Moves page entirely (Settings always stays,
reachable from the gear icon regardless). Every page shares the same 10×6
grid capacity described above — a page can hold as many entries as fit the
60-cell grid without overlapping, and Droidix validates every page's
placements against the grid at load (not just a raw entry count), so a
layout that doesn't fit falls back to the built-in defaults exactly like
any other invalid `cfg.commands` shape.

### Label markers

A `"label"`-kind entry is a pure layout element — section headers, group
dividers, anything you want to annotate a page with that isn't itself a
control. It claims grid cells exactly like a button (`at`/`w`/`h`, same
auto-place-if-omitted rule), but draws as uppercased text over a subtle
underline rule with NO background panel — the hull shows straight through
— and never enters `event()`'s hit-testing at all, so tapping its cells is
always a no-op, the same as tapping empty hull. It forbids `slot`,
`feedbackBit`, `icon`, and `image` (each rejected with its own clear
message) — a label has no wire representation, no ack bit, and no artwork
beyond its own text/color.

### Custom image buttons

Any momentary/state/proportional entry may set `image = "<file>.png"` —
a PNG under `scripts/droidix/images/` (deployed with the bundle, same as
`icons/` — see "Visual configurator" below for how the configurator uploads
and ships one). On the radio the image **replaces the whole bezel/face/
gloss composition** — `lcd.loadBitmap` (cached per filename, RAM-watched,
negative-cached on a failed/missing load) + `drawBitmap` fitted to the
button's rect. Platform scaling is **aspect-preserving letterbox** — the
image is never stretched/distorted to fill a non-matching aspect ratio; the
hull shows through any leftover gap. The usual interaction states still
overlay on top of the image, just composited differently since there's no
face body to lighten/dim: **pressed** draws a solid accent-colored border
ring around the image instead of a lightened face; **sending** (the small
accent square) and a state button's own **seat line** (confirmed/
unconfirmed) draw identically to the normal face path, since both already
work as pure overlays. A missing/unloadable image (wrong filename, corrupt
PNG, or a host surface without `lcd.loadBitmap` at all) falls back to the
normal bezel/face/gloss rendering — lenient, never a crash, never a
validation failure (`image` gets no structural validation at config-load
time at all, same leniency as `icon`).

**Size guidance:** for a crisp, no-scaling result, size your source image to
exactly the button's own interior — the configurator's upload flow (below)
shows this recommended exact pixel size for whatever grid span the button
currently has, and offers Stretch-to-fit or Keep-aspect resampling on
import so you don't have to compute it by hand. A mismatched size still
works (the radio always fits/letterboxes defensively), it just won't be a
1:1 pixel match.

### Worked example

A small, real excerpt — this matches `Config.serialize`'s actual output
format exactly (sorted keys, `[N] =` for array entries, `%q`-quoted strings)
— showing one **relabeled** button that also picked up an icon (`snd1`,
"Beep" → "Boop", `icon = "speaker"`, keeping its inherited `color =
"orange"`), one **untouched** button for context (`snd2`, also `"orange"` —
every seeded sound gets an explicit color, not just the customized one),
one **added** button with no placement AND no color at all (`snd13`, a new
sound on slot 13 — Droidix auto-places it every load, per "The layout grid"
above, AND falls back to its `"momentary"` kind's own default face,
`"steel"`, per "Button color" above), and the seeded `mood1` state button
with two **added customizations** on top of its seeded shape — a
**color override** (`color = "green"` overriding its `"state"` kind's own
default of `"blue"`) and an **added `feedbackBit = 0`** (not part of the
built-in seed — moods ship with no feedback bit by default; adding one
wires bit 0 of the S.Port state-ack mask to report this button's own
confirmed on/off, see "State buttons (press-duration, ack-confirmed)"
below):

```lua
["commands"] = {
  [1] = {
    ["at"] = 1,
    ["color"] = "orange",
    ["h"] = 3,
    ["icon"] = "speaker",
    ["id"] = "snd1",
    ["kind"] = "momentary",
    ["label"] = "Boop",
    ["page"] = "page1",
    ["slot"] = 1,
    ["w"] = 3,
  },
  [2] = {
    ["at"] = 4,
    ["color"] = "orange",
    ["h"] = 3,
    ["id"] = "snd2",
    ["kind"] = "momentary",
    ["label"] = "Whistle",
    ["page"] = "page1",
    ["slot"] = 2,
    ["w"] = 2,
  },
  [3] = {
    ["id"] = "snd13",
    ["kind"] = "momentary",
    ["label"] = "Womp",
    ["page"] = "page1",
    ["slot"] = 13,
  },
  [4] = {
    ["at"] = 1,
    ["color"] = "green",
    ["feedbackBit"] = 0,
    ["h"] = 2,
    ["icon"] = "face-happy",
    ["id"] = "mood1",
    ["kind"] = "state",
    ["label"] = "Happy",
    ["page"] = "page3",
    ["slot"] = 23,
    ["w"] = 2,
  },
},
```

This is a trimmed fragment for illustration — your actual seeded file has
all 26 default entries, each already carrying an explicit `at`/`w`/`h`/
`color` (and, sparingly, an `icon`) out of the box (none of them a `label`
— the starter set doesn't seed any; see "Label markers" above for that
kind's own shape, which simply adds `kind = "label"` with no `slot`/`icon`/
`image`/`feedbackBit` to the same `id`/`label`/`page`/`at`/`w`/`h`/`color`
fields every other entry already uses). `snd13` above is deliberately shown
WITHOUT any placement fields OR a `color`, exactly as if you'd hand-added it
and left Droidix to auto-place it AND fall back to its kind's default face.
Because the
serializer sorts array indices as **strings**, not numbers, their `[N] =`
keys appear in an order like `[1], [10], [11], ... [19], [2], [20], ...`
rather than strict numeric order once you're past single digits (not
visible in this short fragment, but true of the real 26-entry file). That's
expected and harmless — Lua table literals don't care about key order, only
that each index is unique.

### If your edit is invalid

If `cfg.commands` fails to load — a duplicate `id`, a duplicate/out-of-range
`slot` (valid range is now **1–45**), a duplicate/out-of-range `feedbackBit`
(valid range **0–15**, state-kind only — present on a momentary/proportional/
label entry, also rejected), an unknown `page`, an invalid `color` (anything
other than `orange`/`green`/`blue`/`red`/`steel`), an invalid grid placement
(two entries overlapping, a block that wraps past the right edge or off the
bottom, a `w`/`h` less than 1), a `label` entry carrying `slot`/`icon`/
`image`/`feedbackBit`, a stale `kind = "latched"` entry that was never
migrated (hand-authored, not loaded through `Config.load`'s own automatic
v5 migration — see "Migrating from a v1/pre-protocol-v2 setup" above), a
leftover `mode`/`modeValue`/`toggleBit` field on any entry, etc. — Droidix
falls back to the **built-in default command set, in memory only**, and
flags it on the boot screen's "config" check. **Your file is left
completely untouched on disk** so you can fix the mistake by hand; only a
file that fails to *parse at all* (broken Lua syntax) gets the existing
`.bad`-rename treatment from `Config.load`. Fix the file and re-open
Droidix — there's no separate "reload" step. (`image`/`icon` are both
lenient rather than validation failures — a missing/unloadable file just
falls back to the normal face rendering with a debug note, never trips this
fallback — see "Custom image buttons" above.)

## State buttons (press-duration, ack-confirmed)

Protocol v2's `"state"` kind replaces v1's `"latched"` kind (a separate mode
channel, held level) with a genuinely different wire model: **the radio
transmits actual press duration**, and the *robot* decides what a given
press meant. See [`docs/protocol.md`](docs/protocol.md) for the full wire
contract; this section covers what you see on the radio screen.

**Press/release:** `TOUCH_START` on a state button asserts its CMD band
continuously (via the command pipeline's dedicated "hold" state — a
momentary/proportional pulse already in flight always finishes first, and a
hold in progress makes any OTHER momentary/proportional press queue until
it releases; see `docs/protocol.md` §"Pulse/hold arbitration"); `TOUCH_END`
returns CMD to idle immediately, however long the press was. Only one state
hold can be in flight at a time — the touchscreen is single-touch, so this
never comes up in practice, but if it ever did the second press is rejected
outright with a distinct "reject" haptic and has no wire effect.

**Tap/hold threshold:** the robot's own firmware decides whether a given
press was a tap (toggle the button's on/off state) or a hold (hold it
active only while pressed), using a threshold it owns — **400 ms is the
recommended value**, and it's exactly what Droidix's own radio-side code
assumes for its local, purely cosmetic optimistic-display guess
(`HOLD_CLASSIFY_MS` in `main.lua`). If your firmware tunes its own
threshold away from 400 ms, update `HOLD_CLASSIFY_MS` to match, or the
radio's optimistic guess and the robot's real decision will occasionally
disagree for one press at a time (self-correcting the instant an ack mask
confirms the real state, for a `feedbackBit`-carrying button — see below).

**Confirmed vs. unconfirmed display:** a state button always shows engaged
with a seat-line accent when its underlying flag is on. Two rendering
styles:

- **Confirmed** (bright, full-length seat line) — only possible for a
  button with `feedbackBit` configured AND the "State feedback source"
  (Settings, above) resolving a live value: the seat line reflects that
  bit's OWN value in the S.Port ack mask, always authoritative once a mask
  reading is available (it overwrites any local optimistic guess, agreeing
  or not).
- **Unconfirmed** (dimmer, shorter seat line) — every OTHER case: no
  `feedbackBit` configured at all (permanently unconfirmed — there's simply
  no ack channel for it), or a `feedbackBit` IS configured but its mask
  hasn't (yet, or ever) reported a value. In both cases the seat line is
  purely a local, optimistic guess, flipped the instant a TAP-classified
  release happens (release before the ~400 ms threshold) — a HOLD-
  classified release never touches this guess at all, since the radio has
  no way to know what "held active" should display without an ack.

**Practical effect:** wire up `feedbackBit` (and the "State feedback
source" picker) for any state button you want trustworthy on-screen
confirmation for; leave it off for a state button whose robot-side effect
is purely transient/inconsequential to show confirmed (e.g. a mood face
change nobody needs to double-check from across the room).

## Error flags

The robot may publish a 16-bit error/fault bitfield over S.Port — see
[`docs/protocol.md`](docs/protocol.md) "S.Port telemetry suite" for the wire
format and appId guidance. Pick that sensor at Settings → "Error flags
source" (above); until you do, this feature is simply inactive (no badge,
no announce) rather than erroring.

Bit meanings are entirely firmware-defined — Droidix maps each bit (0–15)
to a human-readable label via the config key `errorLabels` (a sparse map,
`bit → string`, edited by hand in `cfg_<modelkey>.lua` or visually in the
configurator's "Error labels" editor, see "Visual configurator" below); a
bit with no configured label still works, just under a generic `"Error
<N>"` fallback.

- **Status-strip badge** — a small alert square appears next to the signal
  bars (see "Astromech identity" above) while ANY error bit is set, and
  clears the instant the mask returns to 0.
- **Announce** — a bit's rising 0→1 edge fires the announce bus
  (`"robotError"`, TTS + haptic) carrying that bit's resolved label. Falling
  edges are silent by design (a resolved fault doesn't interrupt the pilot
  a second time).
- **Active errors list** — every currently-set bit's resolved label is
  listed both in the Settings overlay (a read-only block, rebuilt each time
  you open it) and in the debug overlay (Settings → Debug overlay).

## Status readouts

`cfg.statusItems` (a config list, order = display order) lets you wire up
**any** telemetry sensor your robot publishes — standard FrSky or a custom
S.Port sensor, see [`docs/protocol.md`](docs/protocol.md) for naming
guidance — as a small labeled readout, independent of the ack-mask/
error-flags mechanisms above. Each entry:

```lua
{ source = "<sensor name>", label = "TEMP", format = "%.0f", header = true }
```

- `source` — the telemetry sensor's name, resolved the same lazy
  `system.getSource(name)` way as every other picker in this file. Acquired
  once it first resolves and never re-attempted needlessly; a robot that
  starts publishing this sensor only after Droidix opens still picks it up
  on a later tick.
- `label` — a short eyebrow caption (≤6 characters recommended — it's
  rendered in a small fixed-width cell), uppercased at render time.
- `format` — an optional Lua `string.format` pattern applied to the raw
  value (default `"%g"`); the formatted string is cached and only rebuilt
  when the underlying value actually changes. A pattern that doesn't match
  the value's shape (e.g. `"%d"` against a non-integer) falls back to a
  plain `tostring()` of the raw value rather than erroring.
- `header = true` promotes this entry into one of the status strip's own
  compact label+value cells, between the page name and the DRIVE/SAFE chip
  (see "Astromech identity" above) — **the first 3** `header = true`
  entries (in list order) fit; any beyond that are still tracked/available
  (e.g. to a future debug view) but simply aren't drawn in the strip. The
  page name's own slot never shrinks to make room — only the readout cells
  do, down to however many actually fit the available width.
- A `source` that never resolves (not yet discovered, wrong name, robot
  offline) shows a dimmed `"--"` for that cell rather than erroring or
  falling back the whole config — invalid/malformed `statusItems` entries
  (missing `source`/`label`) are skipped individually and leniently (a
  debug-noted `print()`, not a validation failure), never trip the
  boot-screen "config" check the way a bad `cfg.commands` entry does.

Configurator: a "Status readouts" editor (add/remove rows: source, label,
format, header toggle) with the same lenient validation — see "Visual
configurator" below.

## Icons

Droidix draws two kinds of image asset, matching ETHOS's own split between
the two primitives:

- **Icon masks** — small white-on-transparent glyphs (`lcd.loadMask`/
  `lcd.drawMask`) tinted to whatever color the button/gear would otherwise
  draw its label in. Masks never scale, so every icon ships as two separate
  PNGs per name, at its two supported native sizes: `<name>-32.png` and
  `<name>-48.png` (32px and 48px square). A command's `icon` field (see "The
  `commands` schema" above) names the **base name only** — e.g. `icon =
  "speaker"`, never `"speaker-32.png"` — and Droidix picks which size
  variant to load itself, **shrink-only**: the larger 48px variant only when
  a button's interior comfortably clears it (`main.lua`'s `iconSizeFor`),
  the 32px variant otherwise. A missing or unreadable icon file (wrong name,
  no `-32`/`-48` variant, corrupt PNG) never crashes anything — the button
  just draws as a plain text-only button — and that failed lookup is cached
  and never retried again until the tool/widget is closed and reopened (a
  fresh `create()`).
- **The boot emblem** — one full-color image (`droidix-emblem.png`, a ~200px
  source) drawn above the `DROIDIX` wordmark on the boot screen via
  `lcd.loadBitmap`/`lcd.drawBitmap`, which — unlike masks — DOES scale, so
  one source resolution is enough. Swap in your own branded artwork by
  replacing `scripts/droidix/icons/droidix-emblem.png` with a same-named PNG
  of your own; it's always drawn at a fixed on-screen size
  (`TH.BOOT_EMBLEM_SIZE`), regardless of its source resolution.

### Regenerating / adding icons

`tools/gen-icons.py` (Python 3 + Pillow, host-only — never imported by any
Lua runtime code) generates the whole starter set — gear, speaker, four
arrows, four mood faces, bolt, dome, plus the boot emblem — deterministically
from plain shape primitives:

```bash
python3 tools/gen-icons.py
```

It's safe to re-run any time (e.g. after tweaking a shape in the script
itself): every run regenerates every file from scratch and overwrites
`scripts/droidix/icons/` in place.

To add your own custom icon instead of (or alongside) the generated set,
drop in two PNGs by hand, following the same rules the generator itself
follows:

- White-on-transparent RGBA, at both `32×32` and `48×48` — content is
  tinted at draw time from whatever `lcd.color()` the caller set, so the
  stored pixel color of the opaque parts doesn't matter, but a
  non-transparent background will show up as an opaque box behind the tint.
- Filenames `<name>-32.png` / `<name>-48.png` in `scripts/droidix/icons/`,
  matching whatever base name you reference from a command's `icon` field in
  `cfg_<modelkey>.lua`.
- Ship both sizes even if you only expect the icon on small buttons —
  Droidix's shrink-only selection means a button roomy enough for the 48px
  variant silently stays icon-less if only the 32px file exists (masks are
  never scaled up to fill a bigger space).

## Settings

Tap the gear icon in the status strip's right corner to open **Settings** as
an overlay (see "Navigation" above) and configure Droidix, all of it saved
to the tool's own config file on the radio. The form's first row is a
full-width **Close** button:

- **CMD / ARG / Bank channel** — which mixer channel each source publishes
  to (matches the three mixes created in step 3 above). The bank channel
  (CH16 by default) carries which group of fifteen buttons the command
  channel's value refers to. Protocol v2 dropped the old Mode A/Mode B
  channel-number fields entirely — there's nothing left to configure for
  CH9/CH10, since nothing publishes to them any more.
- **Battery low / critical (V)** — thresholds driving the battery-state
  hysteresis on the status strip.
- **Debug overlay** / **Announce page changes** — on/off toggles.
- **Battery 1 source / Battery 2 source / RSSI source / Drive switch source /
  Page switch source / State feedback source / Error flags source** — seven
  `form.addSourceField` pickers listing the model's live telemetry/switch
  sources. Page switch drives direct-position page selection (see
  "Navigation" above; leave it unset to disable). **State feedback source**
  and **Error flags source** (protocol v2, new) pick the robot's own S.Port
  ack-mask and error-bitfield sensors — see "State buttons (press-duration,
  ack-confirmed)" and "Error flags" below; leave either unset and the
  corresponding feature just doesn't activate (state buttons render
  permanently "unconfirmed"; no error badge/announce ever fires) rather than
  erroring. Pick the real sensors/switch for your receiver setup here —
  there's nothing to match by name in the code, select from the list
  instead.
- **Active errors** — a read-only informational block that appears (only)
  while any error-flags bit is currently set, listing each active bit's
  resolved label (see "Error flags" below); not itself an editable field.

`errorLabels` (the bit → display-text map "Error flags" uses to resolve
those labels) and `statusItems` (the "Status readouts" list, below) are
**not** editable from this native form at all — both are edited by hand in
`cfg_<modelkey>.lua` (see "Per-model buttons" below) or visually in the
configurator's own "Error labels"/"Status readouts" editors (see "Visual
configurator" below).

Edits debounce to flash after 500 ms idle, and flush immediately when you
close the Settings overlay (its own Close button, the gear hotspot, or
EXIT/`EVT_CLOSE`), so a pending edit is never lost by closing the tool right
after editing.

## Navigation

**Protocol v2 removed the bottom tab rail entirely.** There is no strip
along the bottom of the window any more, and no "tap any page's own tab to
jump directly to it" gesture — the content area gained the rail's old
~32px in exchange (a zone too short for the grid falls back to a status tile;
lower widget-zone threshold). Droidix now has three ways to move around, all
touch- or switch-driven — there's no native ETHOS menu involved in any of
them:

- **Page-name tap-cycle (header).** The status strip's own header now shows
  the **current page's name**, uppercase, in a fixed slot between the signal
  bars and any status-readout cells (see "Astromech identity" above) —
  tapping it advances to the **next** page, wrapping back to the first after
  the last (a plain forward cycle, not a jump-to-any-page picker like the
  old tab rail's per-tab hotspots — with only 3 canonical pages, a full
  cycle is at most 2 taps away from anywhere). A no-op on a single-page
  command set. This is the fallback/manual navigation path — the switch
  below is the primary one when configured.
- **Switch-driven direct page selection.** Pick a switch source for
  **Settings → Page switch source** and Droidix selects a page from it
  directly, with no touch at all: `wakeup()` reads the source's raw
  `:value()` every tick, buckets it to **-1 / 0 / +1** around a small dead
  zone (`SWITCH_DEADZONE = 0.3`, `main.lua`), and maps that bucket **directly**
  to a page position — low → page 1, mid → page 2, high → page 3 (clamped to
  whatever pages actually exist; a command set that only uses 1 or 2 of the
  3 canonical pages just leaves the unused bucket(s) a no-op, rather than
  wrapping onto whatever page IS present). This is **direct position
  mapping, not cycling** — protocol v1's old "cycle forward/backward on each
  edge" switch behavior is gone; a 3-position switch now names exactly which
  page it wants, every time it moves, and a screen tap (above) still works
  independently in between switch moves — moving the switch always wins the
  instant it moves; taps win until the switch moves again. The default, an
  empty source name (`""`), disables this entirely, and the switch is
  ignored entirely while the Settings overlay is open (so a physical switch
  can't yank the page out from under a form you're actively editing).
  **The real-world magnitude of a switch's deflected `:value()` is
  unverified** — see the VERIFY checklist below — `SWITCH_DEADZONE` is
  chosen to clear any plausible scale, but confirm it against a real switch
  before relying on it.
- **Gear hotspot → Settings.** Tap the small gear icon in the status strip's
  right corner (top of the window) to open Settings as an overlay on top of
  whatever page you were on. Tap the gear again, tap the settings form's own
  **Close** button (its first row), or press EXIT/back (Droidix intercepts
  the `EVT_CLOSE` event category while Settings is open, the same pattern
  DSMTools uses) to close it and return to that page. Either close path
  flushes any pending debounced settings edit immediately — see "Settings"
  below.
