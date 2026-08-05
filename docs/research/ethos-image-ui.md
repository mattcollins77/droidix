# Image-based UI on ETHOS 26.1.0 — research for Droidix's redesign

Researched 2026-08-04. Scope: replace Droidix's primitive-drawn (`lcd.drawFilledRectangle`
etc.) button/panel chrome with image assets, and fix navigation, for a planned **10×6-cell
configurable button grid** where a button can span an arbitrary rectangle of cells (so
on-screen pixel size varies per button, not just per page).

Primary sources, in priority order:
1. The real **26.1.0-RC6** LuaDoc — `docs/luadoc-26.1.0-rc6/*.html` (already vendored in the
   repo) **plus** `classBitmap.html` / `classLuaBitmapBase.html`, which were *not* in the
   vendored subset and were pulled fresh from the same release asset
   (`https://github.com/FrSkyRC/ETHOS-Feedback-Community/releases/download/26.1.0-RC6/lua-doc.zip`,
   468 KB, Doxygen 1.9.8) into a scratch dir for this task. All quotes below cite the vendored
   copy where present; the two extra class pages are cited by the GitHub release URL since
   they aren't yet checked into `docs/luadoc-26.1.0-rc6/`.
2. Real project source on GitHub, read directly (`gh api`, `gh search code`, repo clones) —
   not paraphrased from memory.
3. `FrSkyRC/ETHOS-Feedback-Community` GitHub issues, for facts the LuaDoc's terse one-line
   descriptions don't cover (this is where the single most load-bearing fact — whether
   `drawBitmap` scales — gets nailed down by a direct quote from a FrSky core dev).
4. The live `frsky-rc.com` LuaDoc was **not** used as authority (per task instructions and
   `docs/research/ethos-26-lua-changes.md` §1, it still serves stale 1.6.x content).
5. The RC6 X20RS wasm (`Ethos Simulator/26.1.0-RC6/X20RS-EU/X20RS_EU.wasm`) was strings-scanned
   as a secondary check; it confirmed the four draw/load call names exist as exported symbols
   but the software renderer gave no scaling-algorithm detail beyond the JS/C++ boundary, so it
   contributed corroboration rather than new facts (noted per-claim below).

No live simulator run was attempted (the bundled `X20RS_EU.js`/`.wasm` is an Emscripten module
with no standalone HTML harness in this repo — it's loaded by FrSky Suite's own Electron
shell — so driving it would have meant building a throwaway browser harness; out of scope for
this pass given the strength of the code+issue evidence below). That's the one method from the
task brief not used; see the verify list at the end.

---

## 1. Bitmap rendering

### 1.1 `lcd.drawBitmap` — signature and scaling semantics

**Signature** (`docs/luadoc-26.1.0-rc6/namespacelcd.html:276-302`, `Since 1.1.0`):

```
lcd.drawBitmap(x, y, bitmap, w, h)
  x        (number)
  y        (number)
  bitmap   (Bitmap)
  w        (number, default = 0)  -- "the width of the bitmap displayed"
  h        (number, default = 0)  -- "the height of the bitmap display"
```

**It scales — confirmed, with the exact algorithm, by a FrSky core developer.** The one-line
doc text is ambiguous (does non-zero w/h *stretch*, or just *describe* the native size?). This
was resolved definitively via `FrSkyRC/ETHOS-Feedback-Community` issue history:

- Issue [#1222](https://github.com/FrSkyRC/ETHOS-Feedback-Community/issues/1222) "LUA: draw
  Bitmap() aspect ratio issue" (opened 2021-12-17): a user calls
  `lcd.drawBitmap(0, 0, bitmap, w2, h2)` expecting the image to stretch to fill an `w2×h2`
  widget pane and instead gets it letterboxed (grey bars on the sides). **`bsongis-frsky`**
  (FrSky, the same commenter identified as FrSky-affiliated in
  `docs/research/ethos-26-lua-changes.md` §2.1) replies with a working repro using
  `lcd.drawBitmap(0, 0, bitmap, 0, h2)` — passing `0` for the unconstrained axis.
- Issue [#2739](https://github.com/FrSkyRC/ETHOS-Feedback-Community/issues/2739) "extend
  lcd.drawBitmap with 'fit to..' parameters" (opened 2023-07-10, **still open**) states the
  exact rule directly: *"Currently, when a bitmap is loaded and drawn into a 'frame', the size
  follows a 'fit to frame' rule so that the bitmap is fully placed/scaled in the drawing area
  keeping its x/y ratio... placed centered in the area... So the area (or bitmap 'frame') will
  be completely filled only if the bitmap x/y ratio matches the 'frame' x/y ratio."* The
  requested feature (explicit "fit to width"/"fit to height"/corner-anchor modes, or a
  fill-whole-area override) is **not implemented as of 26.1.0-RC6** — `bsongis-frsky` replied
  *"It should be possible to add a parameter to force the bitmap to fill the whole area, like
  it is done when displaying the Model Bitmap on Home Screen"* but no such parameter exists in
  the 26.1.0-RC6 doc (only `x,y,bitmap,w,h`, no mode/anchor argument).
- Issue [#2284](https://github.com/FrSkyRC/ETHOS-Feedback-Community/issues/2284) "LUA / drawing
  masks with scaling" (opened 2023-01-04) is a *separate, still-unresolved* feature request to
  give `lcd.drawMask` the same scaling `drawBitmap` already has — confirming by omission (and
  by `bsongis-frsky`'s own framing, "Ethos already has this feature implemented for
  `lcd.drawBitmap`") that **`drawMask` does not scale**, matching `namespacelcd.html:457-481`
  (`drawMask(x, y, mask)` — no w/h parameters at all, unchanged since 1.1.0, unchanged in
  26.1.0-RC6). In the same thread the reporter (`azaz44`) adds a critical rendering-quality
  data point: *"I tested bitmap scaling, and it doesn't do any interpolation, so they do look
  ugly when small."* — **`drawBitmap`'s scaling is nearest-neighbor, no anti-aliasing.**

**Corroborated by real, unrelated production code** (found independently by me and by a
background research pass over rfsuite/yaapu/iNavFlight/vprheli — both converge on the same
conclusion):
- Official FrSky example, `lua/frsky/StabilizerConfig/cali/cali.lua` (shipped in
  `FrSkyRC/ETHOS-Feedback-Community`, the gyro-calibration tool bundled with the radio):
  measures native `bitmap:width()/height()` to center at native size in one branch, and calls
  `lcd.drawBitmap(x, y, bitmap, 210, 150)` with a **hardcoded fixed target size** in another —
  i.e. the same source image is drawn once at native size and once forced to a fixed
  210×150 box. https://github.com/FrSkyRC/ETHOS-Feedback-Community/blob/e98dcccdad9d6fb54440ca14a745fcedab0f9ec9/lua/frsky/StabilizerConfig/cali/cali.lua#L171-L185
- `strgaltdel/Ethos-lua-tutorial-en`, `examples/Chapt.2 my 1st lua/tut 2.3/main.lua` (a
  from-scratch tutorial, not a library): loads two bitmaps **once** in `create()`
  (`bmp1 = lcd.loadBitmap(...)`) then in `paint()` draws each at a size computed per
  radio-family layout table (`bmpSize = layout.hLine * 0.9`) — `lcd.drawBitmap(0, bmpY, bmp1,
  bmpSize, bmpSize)` — the same loaded bitmap rendered at X20 size, X18 size, or Horus size
  depending on `layout`, fetched full file at
  `gh api repos/strgaltdel/Ethos-lua-tutorial-en/contents/examples/Chapt.2 my 1st lua/tut 2.3/main.lua`.
- `rotorflight/rotorflight-lua-ethos-suite`, `src/rfsuite/widgets/dashboard/objects/dial/image.lua:92-100`:
  computes `scale = math.max(w / iw, h / ih) * scalefactor` from the image's *native*
  `img:width()/img:height()` before calling `lcd.drawBitmap(drawX, drawY, c.panelimg, drawW,
  drawH)` at line 219 — one dial-panel PNG rendered at whatever size the dashboard layout
  engine computes. Same pattern again in `lib/loaders.lua:506-512` for logo images.
  https://github.com/rotorflight/rotorflight-lua-ethos-suite/blob/4a6472535d72e3e9ffd83f24067fc285a4758055/src/rfsuite/widgets/dashboard/objects/dial/image.lua#L92-L100
- `iNavFlight/ETHOS-Telemetry-Dashboard`, `scripts/inav-dashboard/render/gps_lock.lua:64`:
  `if not pcall(lcd.drawBitmap, x, y, bmp, w, h) then lcd.drawBitmap(x, y, bmp) end` — `w,h`
  here are the *caller's layout box*, not the bitmap's native size; the `pcall` guard suggests
  the author wasn't fully certain the 4-arg form was safe on every target version.
- `vprheli/ETHOS-Lua`, `scripts/h4lgpsmap/main.lua:1050`: explicitly passes `0, 0` (the
  documented default) to mean "native size, no scaling" — the mirror-image confirmation that
  non-zero values *do* something different.

**Verdict (high confidence): `lcd.drawBitmap(x, y, bitmap, w, h)` scales the source bitmap to
fit inside a `w×h` box, preserving aspect ratio ("contain"/letterbox, not "cover"/crop),
centered in that box, using nearest-neighbor sampling (no AA). It cannot stretch
non-uniformly and cannot crop-to-fill a box whose aspect ratio doesn't match the source
image's.** `w=0` or `h=0` (the default) means "don't constrain that axis" — in practice, when
both are 0/omitted, native pixel size.

### 1.2 `loadBitmap` vs `loadMask`

Both from `docs/luadoc-26.1.0-rc6/namespacelcd.html`:

| | `lcd.loadBitmap(path, lazy=true)` (`:923-948`) | `lcd.loadMask(path, lazy=true)` (`:977-1003`) |
|---|---|---|
| Formats | BMP / JPG / PNG | BMP / JPG / PNG, "8-bit/color, RGB" |
| Color | Full color | Monochrome stencil — the *shape*, drawn in whatever color `lcd.color()` is set to at draw time (this is the well-known "ETHOS icon" look) |
| Transparency | **"Transparency is supported, but it will use more resources"** (doc's own words — full-color bitmaps can carry alpha, at a stated memory/perf cost) | Not documented as alpha; the mask's own pixel values *are* the stencil shape |
| Draw call | `lcd.drawBitmap` — **scales** (see 1.1) | `lcd.drawMask` — **native size only**, confirmed unscalable per §1.1's issue #2284 |
| Return type | `bitmapHandle (userdata)` → really a `Bitmap` object (`classBitmap.html`) | `maskHandle (userdata)` |
| Typical use in the wild | Full-color art: logos, dial-panel backgrounds, telemetry map tiles, calibration diagrams | Theme-following icon glyphs, tinted per state |

Real usage confirms the mask-for-icons / bitmap-for-art split cleanly: rfsuite's
`toolbar.lua:330-343` tints one mask icon per toolbar-item state (`lcd.color(isSelected and
themeDefaultBg or themeDefault); lcd.drawMask(iconX, iconY, mask)`); the official FrSky
`Wizard` example (`lua/examples/wizard/main.lua`) loads `armBitmap = lcd.loadMask("arm.png")`
for a small on-page glyph and draws it with plain `lcd.drawMask(100, 100, armBitmap)`; the
DSMTools main menu (`frankiearzu/DSMTools`, `main.lua`) builds `form.addButton` icons with
`icon = lcd.loadMask(config.imagePath..buttonMask)`.

### 1.3 The `Bitmap` class

Fetched from the 26.1.0-RC6 `lua-doc.zip` release asset (not in the previously-vendored
subset — the earlier vendoring pass captured `namespacelcd.html`'s reference to
`classBitmap.html` but not the page itself; now pulled and worth adding to
`docs/luadoc-26.1.0-rc6/` alongside this report):

```
Bitmap:width()          -- integer, Since 1.1.0
Bitmap:height()         -- integer, Since 1.1.0
Bitmap:rotate(angle)    -- returns a NEW rotated Bitmap, Since 1.5.9, angle in degrees
```

**No `resize()`, no crop, no color/tint method on the class itself.** The only way to change a
bitmap's displayed size is the scale-to-fit behavior of `lcd.drawBitmap`'s `w,h` args (§1.1);
the only way to change its *stored* form is `rotate()`. `LuaBitmapBase` (also fetched fresh,
`classLuaBitmapBase.html`) is an internal abstract base with no documented public API — not
directly usable from script Lua.

### 1.4 Color depth / transparency — practical implication

`loadMask`'s doc text ("8-bit/color, RGB") plus the complete absence of any documented alpha
handling on masks means: **masks are binary-ish stencils, not alpha-blended overlays** — don't
expect soft/anti-aliased mask edges to blend into an arbitrary background color; a mask's edge
quality is fixed at export time. Full-color bitmaps *do* support real transparency
("Transparency is supported, but it will use more resources" — `namespacelcd.html:937`), so
alpha-edged art (soft shadows, rounded-corner panels meant to sit over varying backgrounds)
should be shipped as `loadBitmap` PNGs, accepting the stated extra resource cost, not as masks.

### 1.5 Memory / caching guidance

The platform exposes a **dedicated, separately-tracked bitmap memory budget**, distinct from
general Lua RAM — this is itself evidence FrSky expects bitmap memory to be a real constraint
scripts must manage:

```
system.getMemoryUsage()   -- namespacesystem.html:343-373, Since 1.1.0
  mainStackAvailable        (integer, bytes)
  ramAvailable               (integer, bytes)  -- whole-system
  luaRamAvailable            (integer, bytes)  -- Lua script execution
  luaBitmapsRamAvailable     (integer, bytes)  -- *specifically* bitmap loading
```

`gh search code "luaBitmapsRamAvailable"` turns up this field read in production diagnostics
across **six independent projects** (`FrSkyRC/ETHOS-Feedback-Community`'s own `memstatus`
example, `yaapu/FrskyTelemetryScript`, `rotorflight/rotorflight-lua-ethos-suite`,
`WingFlight/wingflight-lua-ethos-suite`, `offer-shmuely/frsky-accst-uni-rx-scripts`,
`strgaltdel/Ethos-ModelFinder`) — a strong signal this is a genuinely scarce, commonly-watched
resource on X20-class hardware, not a theoretical concern.

**What real projects actually do about it** (rotorflight's `rfsuite`, the most mature ETHOS
Lua codebase surveyed — its own 2.3.0 release notes,
[`Releases.md` line 19](https://github.com/rotorflight/rotorflight-lua-ethos-suite/blob/4a6472535d72e3e9ffd83f24067fc285a4758055/Releases.md#L19),
say: *"Reduced radio load throughout the app... by reducing allocations, lazy loading more
code, clearing caches, and fixing memory leaks."*):

- **Path-keyed lazy-load cache with a hard cap and LRU-ish eviction**, `src/rfsuite/app/lib/ui.lua:63-98`:
  `local MASK_CACHE_MAX = 16  -- a small cache for recently used masks; evict old entries to
  avoid unbounded memory growth.` — an insertion-order list (`ui._maskCacheOrder`) evicts the
  oldest entry once the cap is hit; both hits *and* misses are cached (a `false` sentinel means
  "confirmed missing," so a bad path isn't re-stat'd every frame).
- **Visibility-swept cache**, `src/rfsuite/widgets/dashboard/lib/toolbar.lua:24-25,~350`: a
  `toolbarMaskCache` keyed by path, lazily populated with `lcd.loadMask(path, true)` (note the
  explicit `lazy=true`), swept every render — `for path in pairs(toolbarMaskCache) do if not
  visibleIcons[path] then toolbarMaskCache[path] = nil end end` — entries not currently on
  screen are dropped rather than kept forever.
- **Simple unbounded path→handle cache with a manual clear function**,
  `src/rfsuite/lib/utils.lua:561-599` (`utils._imagePathCache`, `utils._imageBitmapCache`,
  `utils.clearImageCaches()`, `utils.getCacheStats()` for introspection) — the same exact
  shape reused verbatim in the sibling fork `robthomson/dashx-ethos`
  (`src/dashx/lib/utils.lua`).
- **Explicit `collectgarbage("collect")` calls** at ~13 call sites across `app/lib/ui.lua`,
  `app/app.lua`, and the telemetry task scheduler — not relied on implicitly.
- `yaapu/FrskyTelemetryScript`'s map-tile loader (`ETHOS/c800x480/SD/scripts/yaaputelemetry/lib/maplib.lua:195-212`)
  uses the simplest possible version of the same idiom — `mapBitmapByPath[tilePath] =
  lcd.loadBitmap(fullPath)` — an unbounded path-keyed cache with no eviction (acceptable there
  because the visible tile set is small and bounded by the viewport; **not** a pattern to copy
  for an open-ended icon set).
- **DSMTools** (`frankiearzu/DSMTools/.../main.lua`) goes further and treats whole *pages* as
  loadable/unloadable Lua modules, not just images: `loadScript()`/`unloadScript()` wrap
  `loadfile()` per app-page and null out `context.paint/event/wakeup/create` on unload, with
  `gc()` (`collectgarbage("collect"); return system.getMemoryUsage().luaRamAvailable/1024`)
  logged before/after both — page-level lazy loading, not just asset-level.

---

## 2. State of the art in real ETHOS Lua projects

### 2.1 `rotorflight/rotorflight-lua-ethos-suite` (the `rfsuite` package)

Org `rotorflight`, single repo (not a separate `rfsuite` repo — that name is the internal Lua
package path, `src/rfsuite/`). This is the most instructive reference: a large, actively
maintained, dashboard-driven production suite.

- **No 9-slice / 3-slice compositing anywhere** (`grep -rin slice` across the tree returns
  nothing UI-related). Every variable-size surface is either an ETHOS-native `form.addButton`/
  `form.addLine` widget (letting ETHOS's own C++ renderer handle the box), or a hand-drawn
  primitive rectangle (`lcd.drawRectangle`/`drawFilledRectangle`) — never assembled from
  separate corner+edge+fill image pieces. Given §1.1's aspect-preserving "fit to frame" rule,
  this makes sense: `drawBitmap` can't do the independent-axis, non-uniform stretch a classic
  9-slice middle-strip needs, so the whole technique is a poor fit for this API and nobody
  attempts it.
- **Mask + `lcd.color()` tinting is the state-change idiom**, not shipping multiple color
  variants of an icon: `src/rfsuite/widgets/dashboard/lib/toolbar.lua:330-343` tints one mask
  per selection/enabled state at draw time.
- **Variable-size button grid = fixed-size icon, clamp-down-only, primitive background** —
  directly the shape of Droidix's planned 10×6 grid problem. `toolbar.lua` gives each item a
  declared *desired* pixel `iconSize` (comment at line 9: `-- iconSize (number): desired mask
  size in pixels`), then at render time computes the actual available box and **only shrinks,
  never grows**: `if sz > maxIconW then sz = maxIconW end`. The background is a plain
  `lcd.drawRectangle(bx, by, bw, bh, 2)` (arbitrary size, trivial), the icon on top is an
  **unscaled** `lcd.drawMask(iconX, iconY, mask)`, centered.
  https://github.com/rotorflight/rotorflight-lua-ethos-suite/blob/4a6472535d72e3e9ffd83f24067fc285a4758055/src/rfsuite/widgets/dashboard/lib/toolbar.lua#L300-L343
- **The main app menu doesn't hand-draw buttons at all** — `src/rfsuite/app/lib/ui.lua:1560-1650`
  picks one of exactly **3 discrete size presets** from user config (`iconsize == 0/1/2`, each
  with its own `buttonWidth`/`buttonHeight`/`buttonsPerRow` constants) and hands the box plus a
  mask handle straight to native `form.addButton(nil, {x=bx,y=y,w=buttonW,h=buttonH}, {icon =
  maskHandle, text = ..., ...})` — ETHOS itself positions the icon inside. No Lua-level scaling
  math at all for the common case; variable sizing is handled by *choosing among a small
  discrete set*, not by continuous scaling.
- **Full-color bitmap scaling (§1.1's `drawBitmap` behavior) is reserved for art that's
  genuinely meant to scale** — dial-gauge panel backgrounds and logos
  (`widgets/dashboard/objects/dial/image.lua`, `widgets/dashboard/lib/loaders.lua`) — where the
  aspect-ratio-preserving "fit to frame" behavior is exactly what's wanted (a square dial panel
  fit inside a square-ish region), not icon/button chrome.
- Asset layout: many small `gfx/` folders co-located with each feature module (`app/gfx/`,
  `app/modules/<module>/gfx/`, `widgets/dashboard/gfx/`, `widgets/toolbox/gfx/`, even
  per-vendor `app/modules/esc_tools/tools/escmfg/<vendor>/gfx/`) — one PNG per icon, **no size
  suffix in filenames** (unlike vprheli below) because the same source file is reused across
  size presets via the scale-or-clamp logic above, not by shipping N pre-sized copies.

### 2.2 `yaapu/FrskyTelemetryScript`

Confirmed: the **same repo and branch** contains both a legacy OpenTX/EdgeTX tree
(`OTX_ETX/c*/SD/WIDGETS/yaapu/...`, old 3-arg `lcd.drawBitmap(bitmap, x, y)` signature — do not
copy this call shape, it's pre-ETHOS) and a native-ETHOS tree at `ETHOS/c*/SD/scripts/
yaaputelemetry/...` — no separate branch needed, they coexist as parallel folders.

- Mostly hand-drawn primitives for the HUD/gauge chrome (attitude tape, gimbal lines), plus
  small pre-rendered PNGs for fixed iconography, drawn at **native size, no w/h args** —
  filenames themselves encode pixel size (`hud_92x70`, `hud_48x48a`, `graph_bg_120x48`) rather
  than relying on runtime scaling. This is the same "pre-size the asset, don't scale it"
  philosophy as vprheli below, applied to a telemetry HUD instead of a button grid.
- Mask usage confirmed for small glyphs: `lib/layout_plot.lua`: `lcd.loadMask(...
  "system/mask_usb.png")` → `lcd.drawMask(0, 37, mask)`.
- Its map-tile loader (`lib/maplib.lua`) is the unbounded-cache example already cited in §1.5.

### 2.3 Other real-world data points

- **`vprheli/ETHOS-Lua`** (a large collection of individually clean widgets — already flagged
  as a good reference in `x20rs-ethos-lua-development.md` §6): explicitly ships **one PNG per
  exact pixel size** rather than scaling — `digLib.loadDigits`:
  `string.format("/%s/%d-%d.png", color, size, i)` (e.g. `red/64-3.png`); `batLib.SetZoneParam`
  picks `empty800480.png` vs `empty480320.png` by `widget.zoneID` (screen-resolution-specific
  pre-baked art, chosen at load time, never scaled at draw time).
- **FrSky's own core dev's advice**, directly from issue #2284: *"why don't you provide one
  icon pack per screen size?"* — followed by *"The problem will remain with small icons /
  bitmaps, the scaling won't work very well... it's the reason for .ico files which include
  many bitmaps inside one file, i.e. 16x16 32x32 64x64 128x128."* This is FrSky's own official
  guidance, not just a community convention: **prefer multiple pre-sized assets over runtime
  scaling when icon quality matters**, precisely because of the no-AA nearest-neighbor scaling
  confirmed in §1.1.
- **`FrSkyRC/ETHOS-Feedback-Community`'s own `StabilizerConfig`/`crossfire`/`elrs` tools**
  (official, shipped-with-the-radio config apps) are **pure `form.*` pages** — no custom
  `paint()` at all in `lua/modules/crossfire/main.lua` — confirming that for a
  config/settings-style page, going 100% native forms (no hand-drawn chrome) is the officially
  blessed pattern, not a corner case.
- **`iNavFlight/ETHOS-Telemetry-Dashboard`**: uses a `pcall`-guarded `lcd.drawBitmap(x, y, bmp,
  w, h)` fallback to the 3-arg native-size form — worth copying defensively if Droidix ever
  needs to run gracefully on an ETHOS version where the scaling behavior might differ.
- **No project surveyed** (rfsuite, yaapu, iNavFlight, vprheli, FrSky's own examples, DSMTools)
  implements true corner+edge+fill slice-compositing for a resizable panel, and none scales an
  icon mask *up* to fill a larger-than-native cell — the consistent real-world answer to "how
  do you handle a variably-sized touch target" is **primitive-drawn (or native `form`) box +
  fixed/near-native-size icon, centered, shrunk only if it doesn't fit.** (Not exhaustively
  checked: `robthomson/dashx-ethos`, `robthomson/RF2ETHOS`, `robthomson/omp-ofs3-dashboard` —
  found via search but not fully read; plausible candidates if this needs re-verifying later,
  though `dashx-ethos`'s `lib/utils.lua` cache code is a byte-for-byte copy of rfsuite's, so it
  likely shares the same UI philosophy rather than adding a new one.)

---

## 3. Form / touch navigation facts

### 3.1 `form.addButton` / `form.addTextButton` — exact signatures

`docs/luadoc-26.1.0-rc6/namespaceform.html:243-277` (`addButton`, `Since 1.5.10`):

```
form.addButton(line, rect, params) -> the new button
  line    (FormLine)
  rect    (Rect)
  params  table:
    text     (string)  -- button label
    icon     (Mask)    -- button bitmap — a loadMask() handle, NOT a full loadBitmap()
    press    (function) -- called on press
    options  (number)  -- text flags, e.g. TEXT_LEFT / TEXT_CENTERED
```

`addTextButton` (`:814-844`, `Since 1.1.0`) is explicitly marked **"(deprecated)"** in the doc
— `form.addTextButton(line, rect, text, press)` still works but `addButton` (with the richer
`params` table, including `icon`) is the current API and what to write new code against.
Real usage: `frankiearzu/DSMTools`'s system-tool main menu builds its whole navigation grid
from `form.addButton(nil, coords, {text=buttonText, icon=(buttonMask and
lcd.loadMask(config.imagePath..buttonMask)) or nil, press=function() ... end})` — a direct,
production-code confirmation this is a real touch "go to page" control, and that its `icon`
really is a mask (theme-tinted at draw time by ETHOS itself, not by the script).

### 3.2 `form.clear()` — semantics and the standard page-rebuild pattern

`docs/luadoc-26.1.0-rc6/namespaceform.html:944-961` (`Since 1.1.0`): *"Clear the current
form."* No return value, no parameters. This is confirmed as the universal multi-page-app
idiom by `gh search code "form.clear()" language:Lua`, which surfaces it inside `event()`
handlers across FrSky's own shipped tools (`lua/modules/crossfire/main.lua`,
`lua/modules/elrs/main.lua`, `lua/frsky/StabilizerConfig/main.lua`, `lua/frsky/RB25_S/*`,
`lua/frsky/RB35_S/*`), `olliw42/mLRS`'s ETHOS Lua tool, and `frankiearzu/DSMTools`: every page
switch calls `form.clear()` then rebuilds the new page's fields from scratch (`create()`/
`page.init()` style functions). There is no partial-update API — a page change is always
"blow away the whole form, add lines again."

### 3.3 Forms and custom `paint()` can coexist — and both a "back" idiom and a "one page = one
mode" idiom are attested in real apps

Two different real coexistence patterns were found, both directly relevant:

1. **Same page, both at once** — the official `registerWizardPage` example
   (`lua/examples/wizard/main.lua`) has a `pageBuild()` that adds a native form field
   (`form.addSwitchField(...)`) *and* a `pagePaint()` that hand-draws lines and a mask
   (`lcd.drawMask(100, 100, armBitmap)`) **on the same page** — so a form does **not**
   necessarily monopolize the whole window; custom `paint()` drawing and form fields can be
   layered together (form fields presumably compositing over/around whatever `paint()`
   rendered as background chrome).
2. **Per-page choice, delegated through one dispatcher** — `frankiearzu/DSMTools`'s
   `registerSystemTool` main script (`main.lua`) is the clearest real example of exactly
   Droidix's target shape (a system tool with a hand-drawn dashboard-style home area plus
   native-form sub-pages):
   - `MainScreen.create()` calls `form.clear()` then builds the menu entirely from
     `form.addButton` calls (§3.1) — a pure-forms page.
   - Each menu item loads a separate app module (`loadfile(config.appsPath..fileName)`) which
     supplies its own `create/close/paint/event/wakeup`; the top-level `paint(widget)` /
     `event(widget, ...)` / `wakeup(widget)` functions **just delegate** to
     `Proc.paint(Proc.widget)` / `Proc.event(...)` / `Proc.wakeup(...)` for whichever
     `menu.proc` is currently active — so a sub-page is free to be pure-forms (calls
     `form.clear()` in its own `create()`, leaves `paint()` a no-op) **or** pure hand-drawn
     (defines a real `paint()`, never touches `form.*`) — the two styles are mixed per-page
     within one tool, chosen by what that page's module does, not fixed by the registration
     type.
   - **Back/EXIT handling**, directly answering "can a script dismiss/clear a form and return
     to custom drawing": `event(widget, category, value, x, y)` intercepts `EVT_CLOSE`
     (confirmed real constant, `namespacebase.html:1128-1140`, unchanged in 26.1.0) — `elseif
     (category == EVT_CLOSE and m.ItemSelected > 1) or value == 35 then ... return true end` —
     consuming the short-EXIT-press close event (returning `true` per
     `registerSystemTool`'s documented event contract, `namespacesystem.html:1010`: *"event
     not passed to the parent window if the handler returns True"*) when not already on the
     main menu, instead of letting it close the whole tool. `config.exit()` (bound as the
     mechanism sub-pages call to return home — not shown in the file grep, presumably wired
     from each `app-*.lua`'s own back button, matching the `formHeader()` helper seen in
     `app-telemetry.lua:330-334`: `form.addTextButton(line, {x=w-80,y=5,...}, "Back",
     function() DefaultProcessor.close() end)`) resets `ItemSelected = 1` and calls
     `MainScreen.create()` again — i.e. **"go back to custom drawing" is just "call
     `form.clear()` + rebuild (or stop calling form.* and start drawing again) from your own
     page-switch code — there's no special `form.close()`/`form.hide()` call, `form.clear()`
     plus not adding new fields is the exit-forms idiom.**
   - This file also confirms `system.registerSystemTool{..., close=close, ...}`'s `close`
     field fires on tool close (matches `namespacesystem.html:1012`: `close (function,
     optional): handler called on page closed`) and is where DSMTools calls the active
     sub-page's own cleanup plus `system.exit()`.

### 3.4 Touch-scroll of forms

**Not directly documented** (`namespaceform.html` has no `scroll`/`isScrolling` mentions at
all, and `form.height()` — `:1015-1035`, `Since 1.5.7`, returns the current form's total
content height with no scroll-position or scroll-control counterpart). Inferred, medium
confidence: ETHOS's native settings/config pages (System menu, Model menu, any stock `form.*`
UI) are well known to scroll on touch-drag when content exceeds the window, and this is handled
entirely by the native ETHOS UI engine outside Lua — consistent with there being no Lua-level
scroll API to call. Circumstantial support: none of the several real form-heavy tools read for
this report (`crossfire`, `elrs`, `StabilizerConfig`, DSMTools's several settings sub-pages)
implement any manual pagination/scroll workaround for forms with more fields than fit one
screen — if scrolling weren't automatic, a multi-field settings tool would need to do
*something* about overflow, and none of them do. Treat as **needs a 30-second on-radio/simulator
check**, not settled fact (see verify list).

### 3.5 Known widget-vs-tool issue (already documented in this repo, re-confirmed relevant)

`x20rs-ethos-lua-development.md` §11.3 already flags: full-screen **widgets** suffer from
ETHOS reserving double-tap to open widget configuration (an open community pain point), and
recommends `registerSystemTool` instead for exactly this reason — nothing in this pass
contradicts that; DSMTools, StabilizerConfig, crossfire, and elrs are all `registerSystemTool`
apps, reinforcing it's the standard container for a full navigable touch app (which is also
what Droidix already uses).

---

## 4. Switch-driven UI

**`Source:value()` is the right read, not `:stringValue()`, for driving UI logic** — confirmed
by two independent, unrelated real projects using the identical idiom:

- `strgaltdel/Ethos-lua-tutorial-en`, tutorial 2.3: `srcSwitch = system.getSource({category=
  CATEGORY_SWITCH, name="SA"})`, then in `wakeup()`:
  ```lua
  local stateValue = srcSwitch:value()
  if stateValue == 0 then swHandler = VALUE_LIVE
  elseif stateValue > 0 then swHandler = VALUE_MIN
  else swHandler = VALUE_MAX end
  ```
  — a 3-position switch drives three distinct UI modes purely off the sign of `:value()`.
- `vprheli/ETHOS-Lua`, `scripts/showall/main.lua`, `drawSwitchSymbol(x, y, val)`:
  ```lua
  if val == 0 then lcd.drawText(x, y, "-")
  elseif val > 0 then lcd.drawText(x, y, "↓")
  else lcd.drawText(x, y, "↑") end
  ```
  fed by `arrSwitches[i]:value()` where `arrSwitches` is populated via
  `system.getSource({category=CATEGORY_SWITCH, member=i})`.

Both independently converge on: **center is exactly `0`, and the two outer positions are a
consistent, opposite-signed nonzero value** — i.e. `:value()` is **stable across the two real
UI-relevant checks (`== 0` and sign)**, which is all a page-cycling implementation actually
needs. **The exact numeric magnitude was not pinned down** — no doc page or piece of read code
states whether a full-deflection switch reads `±1024`, `±100`, or something else (ETHOS's
`Channel` class, `classChannel.html`, documents `min()/max()/center()` methods for *output
channels* but I didn't find the matching numeric contract for a raw *switch* `Source`); the
sign/zero-crossing behavior is what's evidenced, not the magnitude. `Source:rawValue()`
(`classSource.html:579-599`, `Since 1.1.0`) exists as a documented alternative if raw range
ever matters, undocumented range there too.

The official `lua/examples/wizard/main.lua` (§1.2) uses a different, complementary read —
`armSwtch:category() ~= CATEGORY_NONE` — for "is a switch assigned at all," not for reading its
live position; not directly useful for page-cycling but confirms `category()` as the
"is this source configured" check, separate from `value()` as the "what's it doing right now"
check.

**Precedent for switch-driven page/mode cycling specifically**: tutorial 2.3 above *is* exactly
this pattern (switch position selects which of 3 display modes is shown) — the same mechanism
Droidix would use for "3-position switch cycles tabs," just applied to live-vs-min-vs-max
display instead of tab index. No project was found doing switch-driven *tab-bar* cycling
specifically, but the underlying primitive (`:value()`, sign/zero comparison, in `wakeup()`,
triggering `lcd.invalidate()` on change) is identical to what a tab cycler needs and is
attested twice.

`CATEGORY_SWITCH` vs `CATEGORY_SWITCH_POSITION` (both real constants,
`namespacebase.html:184-190`) — the official Wizard example uses `CATEGORY_SWITCH_POSITION`
for arm-switch selection while both community examples above use plain `CATEGORY_SWITCH`;
worth a deliberate choice/test rather than assuming they're interchangeable (not resolved by
this pass — see verify list).

---

## 5. Fonts and text measurement

**Full `FONT_*` list in 26.1.0-RC6** (`docs/luadoc-26.1.0-rc6/namespacebase.html`, "Fonts"
group header, lines 79-101; confirmed 12 total, no `Since` tags on individual font constants so
vintage can't be dated per-symbol):

```
FONT_XXS
FONT_XS         FONT_XS_BOLD
FONT_S          FONT_S_BOLD
FONT_M          FONT_M_BOLD      FONT_M_ITALIC
FONT_L          FONT_L_BOLD
FONT_XL
FONT_XXL
```

**This is a real, previously-uncaught discrepancy in Droidix's own codebase comments.** The
1.6.x-era vendored doc (`docs/luadoc/namespacebase.html`) has a **different** set:
`FONT_STD, FONT_BOLD, FONT_ITALIC` (generic, size-less) plus `FONT_XXS/XS/XS_BOLD/S/S_BOLD/L/
L_BOLD/XL/XXL` — **no `FONT_M` family at all**. `scripts/droidix/ui/components.lua:4-7`'s
header comment currently states (citing the *old* live LuaDoc): *"the font constants that
exist are FONT_STD/BOLD/ITALIC/XS/XS_BOLD/S/L/L_BOLD/XL/XXL (no FONT_M)"* — **this is stale
against 26.1.0-RC6**: `FONT_STD`/`FONT_BOLD`/`FONT_ITALIC` are absent from the 26.1.0-RC6 doc
and `FONT_M`/`FONT_M_BOLD`/`FONT_M_ITALIC` are present. Whether `FONT_STD` etc. still work as
undocumented legacy aliases on 26.1.0 firmware, or were actually removed, wasn't tested live —
flagged in the verify list — but either way `FONT_M` is a genuinely new size tier available for
the redesign that the current codebase comment says doesn't exist.

**Text measurement API**: `lcd.getTextSize(text) -> width, height` (both integers,
`namespacelcd.html:723-751`, `Since 1.1.0`) — takes only the string; width/height are computed
against whatever font is currently set via `lcd.font(...)` (no explicit font parameter, so call
it after `lcd.font()`, before drawing). This is exactly the primitive needed for precise
icon/label centering inside variable-size button cells. Real usage:
`vprheli/ETHOS-Lua/scripts/showall/main.lua`: `text_w, text_h = lcd.getTextSize("SA")` used to
lay out a switch-status grid before drawing it.

---

## Recommended asset strategy for Droidix

Context: the planned grid is **10 columns × 6 rows of cells**, with each button spanning an
**arbitrary rectangle of cells** (1×1 up to some multi-cell span) — so exact on-screen pixel
size varies per button, but critically, **the set of possible sizes is not actually
continuous**: with a fixed screen (800×480), fixed cell pitch, and fixed gutter (Droidix
already has `TH.GRID = 8`, `TH.GUTTER = 16` in `ui/theme.lua`), every button's pixel rect is
`cellRect(cols, rows, gap)` for some small integer `(colspan, rowspan)` pair — there are at
most 60 distinct span shapes, and in practice a given config only uses a handful of them
(1×1, 2×1, 1×2, 2×2, etc.).

Given §1's hard platform constraints — `drawBitmap` only does aspect-preserving
letterbox/pillarbox scaling with **no anti-aliasing** (ugly when downscaled), `drawMask`
**cannot scale at all**, there is **no crop-to-fill and no 9-slice primitive**, and bitmap
memory is a separately-tracked, explicitly scarce resource — and given that **every real
production project surveyed converged on the same answer independently** (rfsuite, DSMTools,
the official FrSky Wizard/StabilizerConfig examples), the recommendation is:

### Primary recommendation: primitive-drawn (or `form.addButton`) variable-size panel + fixed/near-native-size icon mask, centered, shrink-only

1. **Keep the button *background* primitive-drawn** (`lcd.drawFilledRectangle` /
   `lcd.drawRectangle`, exactly what `ui/components.lua`'s `CP.drawButton` already does). This
   trivially and perfectly handles *any* `w×h` with no scaling artifacts, no aspect-ratio
   fighting, no extra bitmap-RAM cost, and it's the mechanism every real project uses for
   variable-size chrome (§2.1's rfsuite toolbar, §2.3's official form-only tools). Rectangles
   don't need "state of the art" replacement — they're already the right primitive for
   arbitrary rectangles; the redesign's real payoff is in the icon/identity layer on top.
2. **Put the "image" identity on a fixed/near-native-size icon or wordmark, centered in the
   cell, drawn via `lcd.drawMask`** (theme-tinted per state — pressed/latched/disabled — using
   `lcd.color()` before the draw call, exactly like rfsuite's `toolbar.lua:330-343`). Since
   masks can't scale, pick one export size that matches Droidix's *smallest* common cell span
   (e.g. a 1×1 cell) and let larger buttons show the icon at that same fixed size, off-center
   or with more surrounding padding — never try to grow it. This sidesteps both the "no AA"
   ugliness (§1.1) and the "no scale" hard limit (§1.4/§2.1) entirely.
3. **If a specific button variant genuinely needs full-color art** (e.g. a hero button, a
   scene/sequence thumbnail, a mood-selector portrait), use `lcd.loadBitmap` +
   `lcd.drawBitmap(x, y, bmp, w, h)` deliberately **for the small number of discrete span
   shapes that button actually uses**, accepting the letterbox/pillarbox behavior (§1.1) by
   either (a) authoring the source art at the same aspect ratio as that span shape so
   letterboxing never triggers, or (b) explicitly designing around visible letterbox bars as
   part of the aesthetic. Do **not** attempt to make one generic art asset look correct across
   many different aspect ratios by relying on `drawBitmap`'s scaling — issue #2739 confirms
   FrSky itself doesn't consider today's `drawBitmap` capable of "fill the whole area"
   regardless of aspect ratio.

### Why not slice-composition (9-slice / 3-slice)

Actively counter-indicated on this platform, not just "not seen in the wild": a classic 9-slice
needs independent-axis, non-uniform stretching of edge/middle pieces (e.g. a 1px-tall strip
stretched to an arbitrary width while its height stays fixed) — but `drawBitmap`'s "fit to
frame" rule (§1.1) computes **one** scale factor from `min(w/iw, h/ih)` and applies it
uniformly to both axes, so passing a thin strip's native `(1, H)` size against a `(targetW, H)`
box does not produce a stretched strip — it (over)scales by height and leaves most of the
target width unfilled. Confirmed no surveyed project (including rfsuite, the most
dashboard-heavy one) attempts it (§2.4).

### Why not pre-rendering one PNG per exact pixel size

Technically what vprheli's project does (§2.3) and it's a legitimate pattern *when the design
has few discrete states* (e.g. per-radio-resolution art) — but for a *configurable* grid where
users can reshape button spans, the combinatorics get worse than the fixed cases those projects
solve (screen resolution is fixed per install; button span is user-configurable per button).
Reserve this for a small, curated set of "hero" shapes if step 3 above is used at all — don't
try to pre-render a background panel for every theoretical span.

### Caching / memory guidance to adopt

Follow rfsuite's shape (§1.5), scaled to Droidix's actual asset count (a handful of icon masks,
not a large icon library, so the cap can be small):
- A path-keyed lazy-load table cache for any bitmap/mask loaded more than once (icons reused
  across pages), with `lazy=true` passed through to `loadBitmap`/`loadMask` explicitly.
- A small hard cap with simple insertion-order eviction (rfsuite's `MASK_CACHE_MAX = 16`
  pattern) — Droidix's whole icon set is small enough this may never actually evict, but the
  guard costs nothing and matches the platform's own explicit `luaBitmapsRamAvailable` signal
  (§1.5) that this is a budget worth respecting, not just Lua-table RAM.
- Load icons once at page-build time (or lazily on first paint of a page), not per-`paint()`
  call — `ui/components.lua`'s existing "reused module-local tables, no per-paint allocation"
  discipline (already documented in the file for rects/opts tables) should extend to bitmap
  handles too.
- Skip DSMTools's page-module-unload pattern (`loadfile`/nil-out per page) unless Droidix's
  page count grows much larger — it solves a different problem (code-size RAM, not bitmap RAM)
  that a small, fixed page set (sounds/moves/moods/sliders/settings, per `ui/pages.lua`)
  doesn't currently have.

---

## Confidence / verify list

**High confidence (primary-sourced, cross-corroborated by ≥2 independent real projects and/or
a direct FrSky-dev quote):**
- `lcd.drawBitmap(x,y,bitmap,w,h)` scales, aspect-ratio-preserving "fit to frame," centered,
  no anti-aliasing (§1.1) — LuaDoc + 2 GitHub issues with FrSky-dev replies + 5 independent
  real-code sites.
- `lcd.drawMask` cannot scale, ever (§1.1/§1.4) — LuaDoc (no w/h params, unchanged 1.1.0→26.1.0)
  + an explicit, still-open, 3-year-old feature request confirming it.
- `Bitmap` class has only `width()/height()/rotate()`, no resize (§1.3) — direct read of the
  freshly-fetched `classBitmap.html` from the real 26.1.0-RC6 doc zip.
- `Source:value()` (not `stringValue()`) with `== 0` / sign checks is the switch-position read
  idiom (§4) — 2 independent unrelated projects, identical pattern.
- `form.clear()` + rebuild is the universal page-switch idiom; `form.addButton`'s icon param
  is a Mask (§3.1/§3.2) — LuaDoc + 6+ real shipped tools including FrSky's own.
- `system.getMemoryUsage().luaBitmapsRamAvailable` is a real, separately-tracked, widely-
  watched budget (§1.5) — LuaDoc + 6 independent projects reading it.
- `FONT_M`/`FONT_M_BOLD`/`FONT_M_ITALIC` exist in 26.1.0-RC6 and `FONT_STD`/`BOLD`/`ITALIC` do
  not appear in that same doc (§5) — direct diff of the two vendored doc sets; this contradicts
  Droidix's own `components.lua` header comment, which should be corrected regardless of what
  this redesign does with fonts.

**Medium confidence (documented or strongly inferred, but not independently cross-checked
against a live radio/simulator):**
- Forms and custom `paint()` can coexist on one page (§3.3) — attested once (official Wizard
  example) in a `registerWizardPage` context, which is a different registration type than
  `registerSystemTool`; plausible it generalizes (DSMTools's dispatcher pattern is consistent
  with it) but not directly demonstrated inside a `registerSystemTool`/`registerWidget` page in
  the code actually read.
- Forms scroll natively on touch when content overflows (§3.4) — no scroll API exists to call,
  and no real project works around overflow manually, but no explicit "yes, native scroll"
  documentation or demo was found either.
- `CATEGORY_SWITCH` vs `CATEGORY_SWITCH_POSITION` — both real, both used for switch-adjacent
  reads in different official/community examples, but which is "correct" for a plain 3-position
  physical-switch page-cycler wasn't resolved (§4).

**Open / not resolved by this pass — recommend a direct check before shipping:**
- **Exact numeric magnitude of a 3-position switch's `:value()`** (±1024? ±100? something
  else?) — only the sign/zero-crossing behavior is evidenced (§4). A 30-second
  `print(sw:value())` in the simulator with a real switch flipped through all 3 positions would
  settle this outright.
- **No live simulator/radio verification of any claim in this report** — everything above is
  doc-text + real shipped code, not observed firsthand on the RC6 X20RS target. The task brief
  suggested strings-scanning the RC6 wasm for corroboration; that scan (`strings` over
  `Ethos Simulator/26.1.0-RC6/X20RS-EU/X20RS_EU.wasm`) confirmed `drawBitmap`/`drawMask`/
  `loadBitmap`/`loadMask` exist as symbol names but gave no scaling-algorithm detail (the
  renderer is presumably implemented in the wasm's compiled C++, not exposed as readable
  strings) — it neither strengthens nor weakens anything above beyond "these functions are
  really compiled into this exact firmware build." A real simulator pass (draw one bitmap at
  several explicit w/h and screenshot/eyeball the letterboxing + aliasing) is the single highest-
  value follow-up if any doubt remains before committing to the asset pipeline in §
  "Recommended asset strategy."
- **Whether `FONT_STD`/`FONT_BOLD`/`FONT_ITALIC` still work as undocumented aliases on
  26.1.0-RC6 firmware** (§5) — doc omission doesn't prove removal; Droidix doesn't currently
  call them so this is low-urgency, but worth a footnote fix in `components.lua`'s comment
  regardless.
- `classBitmap.html`/`classBitmap-members.html`/`classLuaBitmapBase.html`/
  `classLuaBitmapBase-members.html` were fetched fresh from the GitHub release zip for this
  report and have now been copied into `docs/luadoc-26.1.0-rc6/` alongside the rest of the
  vendored set, so future sessions don't need to re-fetch them.
