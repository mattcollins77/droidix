-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix theme: ALL layout numbers live here (spec: changeability requirement).
-- Palette is FIXED astromech-industrial identity, not theme-following --
-- TH.palette() below builds it from plain RGB literals, deliberately NOT
-- derived from lcd.themeColor/THEME_* roles. See "Astromech identity" in
-- README.md for why the earlier theme-following derivation was dropped.
-- Min ETHOS: 26.1.0
local TH = {}

TH.SCREEN_W = 800
TH.SCREEN_H = 480
TH.GRID = 8
-- TH.STRIP_H (v3, 2026-08-04-droidix-v3-header): CHANGED from 56 to 34 --
-- tools/mockup.py's draw_redesign sets `STRIP_H2 = 34` for the "shallow
-- header (v3): no title, one battery, signal, drive, gear" and renders it
-- via `draw_redesign(..., path)` (module-level `STRIP_H = STRIP_H2`
-- override). The user-facing driver was "header too deep" -- the v2 strip
-- carried two battery cells, a page title + position line, and an
-- RSSI/session line, none of which survive into CP.drawStatusStrip's v3
-- rewrite (components.lua). Every consumer below (CP.contentArea,
-- main.lua's own contentArea/gridGapFor/tileMode threshold/gearBoxRect) is
-- already expressed in terms of THIS constant, so the whole layout
-- arithmetic chain shrinks automatically -- see TH.MIN_CELL_H's own comment
-- just below for the recomputed tile-mode threshold number.
-- Raised 34 -> 40 (2026-08-05): at 34px the bar read as a thin sliver
-- along the bottom edge, and its two stacked rows (readout label above
-- value) had no breathing room. Every consumer derives from this constant,
-- so the content area, tile threshold and gear box all follow.
TH.STRIP_H = 40

-- TH.STRIP_AT_BOTTOM (2026-08-05): the status strip sits along the BOTTOM
-- edge of the window instead of the top. One flag drives every consumer --
-- main.lua's stripRect/contentArea/gearBoxRect and the page-name hotspot all
-- derive their y from it, so the strip, its gear slot, its baseline accent
-- and every hit region move together and can never disagree. Flip to false
-- for the original top-header layout; nothing else needs editing.
TH.STRIP_AT_BOTTOM = true
-- TH.TABBAR_H: LEGACY (Task 4). The OLD (pre-grid-UI) 64px tab-bar height.
-- Task 3 introduced TH.RAIL_H = 32 as the v2 thin-rail height
-- CP.drawTabRail actually draws at; Task 4 rewired every main.lua call site
-- that used to read TH.TABBAR_H (content-area height, the tile-mode
-- threshold, tab hit-region height) over to TH.RAIL_H instead, computed
-- locally in main.lua rather than through CP.contentArea (which still
-- subtracts TH.TABBAR_H internally — see its own comment — and is out of
-- Task 4's file scope). TH.TABBAR_H itself is kept defined, unchanged, and
-- still read by CP.contentArea/test_components.lua's own coverage of that
-- generic helper; nothing in main.lua reads it anymore. Do not read
-- TABBAR_H from new code — use RAIL_H.
TH.TABBAR_H = 64
TH.GUTTER = 16
-- Compact grid spacing for short windows (widget zones): ETHOS's own chrome
-- (title bar + page dots + bottom bar) leaves a full-screen WIDGET only
-- ~300px — under the 344px the 10x6 grid needs at the roomy 16px gutter.
-- Rather than collapsing to the status tile there (which made the widget
-- useless as a console — user-reported), the grid switches to this tighter
-- gutter whenever the normal one can't give every cell MIN_CELL_H, and only
-- tiles below the COMPACT minimum. main.lua's gridGapFor is the single
-- chooser; the tile threshold derives from THIS value.
TH.GUTTER_COMPACT = 6
TH.BTN_RADIUS = 8               -- Intended corner radius; NOT applied by the
                                 -- draw helpers — VERIFIED (Task 11, live
                                 -- LuaDoc namespacelcd.html): lcd.drawFilledRectangle
                                 -- is documented as (x, y, w, h) only, no radius
                                 -- param. Kept for if/when ETHOS exposes a
                                 -- rounded-rect primitive; buttons/sliders
                                 -- render sharp-cornered until then.
TH.MIN_TOUCH = 60
-- TH.MIN_CELL_H: fix-wave finding 1 (Important) -- smallest single grid-cell
-- height (ui/grid.lua's G.ROWS=6-row content grid) treated as "usable",
-- consumed ONLY by main.lua's tile-mode threshold (state.tileMode) -- never
-- fed into G.cellRect itself, which still divides whatever the REAL content
-- area is (can be far taller than this minimum). The PREVIOUS threshold
-- (STRIP_H + RAIL_H + MIN_TOUCH + 2*GUTTER = 180px) sized the content area
-- for one touch-sized row plus outer gutter, but every grid/sliders page
-- actually needs G.ROWS=6 rows worth of cells plus G.ROWS+1=7 gaps
-- (G.cellRect: a gap before row 1, between each pair of rows, and after row
-- 6) -- between 180px and ~206px (STRIP_H+RAIL_H+7*GUTTER+6*1), G.cellRect's
-- divided cellH went NEGATIVE, and even above that, 1px-clamped cells were
-- technically positive but far too small to be usable (icon masks drawing
-- mostly outside a sliver of a rect). 24 is chosen so a default 2x2 button
-- (2*MIN_CELL_H + 1*GUTTER = 64px tall in the stock theme) stays close to
-- TH.MIN_TOUCH (60px), the smallest size this UI otherwise tolerates for a
-- control someone has to actually tap.
--
-- Protocol v2 (Task 2b, spec §5b): the bottom tab rail (and TH.RAIL_H's
-- contribution to this threshold) is GONE -- content area is now the window
-- minus the header ONLY (main.lua's contentArea: `h - STRIP_H`, no more
-- `- RAIL_H`). Resulting tile-mode threshold in the stock theme, using the
-- COMPACT gutter (main.lua's gridGapFor derives the threshold from
-- GUTTER_COMPACT, not the roomy GUTTER -- see main.lua's own tileMode
-- comment): STRIP_H + 7*GUTTER_COMPACT + 6*MIN_CELL_H =
-- 34 + 42 + 144 = 220px (was 252px with the rail's 32px folded in, v3: was
-- 274px at the pre-v3 STRIP_H=56 before that -- main.lua's own comment
-- computes this same number). README's tile-threshold prose (still
-- documenting 252px and the deleted rail) is NOT updated by this task --
-- deferred to Task 4's docs pass, see this task's own report for the exact
-- stale-prose locations.
-- VERIFY this reads sensibly across a range of small widget-zone sizes in
-- the simulator.
TH.MIN_CELL_H = 24

TH.GRID_COLS = 4
TH.GRID_ROWS = 3
TH.SLIDER_H = 72

-- Draw helper layout constants (ALL magic numbers centralized here)
-- TH.LATCH_EDGE_H: legacy, unused since Task 1 (arcade visual system)
-- replaced the astromech redesign's full-width bottom-edge latched bar with
-- the arcade mockup's inset white "seat line" (TH.SEAT_LINE_H/INSET/BOTTOM
-- above). Kept, not deleted, same convention as TH.NOTCH above.
TH.LATCH_EDGE_H = 6              -- Height of latched indicator bar on buttons
-- BADGE_SIZE/BADGE_OFFSET/BADGE_Y: legacy, unused since the astromech
-- redesign replaced the small "sending" badge square with the corner-notch
-- glow (components.lua's CP.drawButton, th.NOTCH). Kept, not deleted, in
-- case a future redesign wants a discrete badge again.
TH.BADGE_SIZE = 6                -- Size of sending indicator badge (square)
TH.BADGE_OFFSET = 14             -- Distance from right edge to badge left edge
TH.BADGE_Y = 8                   -- Y-offset of sending badge from button top
TH.SLIDER_PAD = 12               -- Left/right text padding in sliders
TH.GAUGE_RADIUS = 4              -- Intended corner radius for gauge bars; NOT
                                  -- applied — same caveat as TH.BTN_RADIUS
                                  -- above. Also legacy/unused since the
                                  -- astromech redesign: CP.drawSegGauge
                                  -- draws sharp-cornered segments only, with
                                  -- no rounding call site.
-- TH.TAB_INDICATOR_H: LEGACY AGAIN (Task 2b, spec §5b) -- was CP.drawTabRail's
-- active-tab block height (Task 1, arcade visual system: CHANGED from 4 to
-- 3, tools/mockup.py: `d.rectangle([tx, ry, tx + tw, ry + 3],
-- fill=CAUTION)`); CP.drawTabRail itself is now DELETED (the tab rail is
-- gone entirely, replaced by the header's own page-name hotspot -- see
-- components.lua's own comment at the deletion site). Kept, not deleted,
-- same "legacy constant, retired draw call" convention as TH.NOTCH/
-- TH.BADGE_* elsewhere in this file.
TH.TAB_INDICATOR_H = 3           -- Height of active tab indicator bar (legacy)
TH.BATT_FULL_V = 12.6            -- Battery full-scale voltage (3S LiPo)
-- TH.BATT_EMPTY_V (fix-wave finding 2, Important): the approved mockup's
-- battery-gauge fill law maps the USEFUL LiPo range, not raw 0V-to-full --
-- tools/mockup.py's draw_redesign: `frac = (v - 10.5) / (12.6 - 10.5)`, so a
-- healthy-but-not-topped-off pack (12.4V) reads ~7/8 lit and a merely-okay
-- one (11.9V) reads ~5/8, instead of the old `value/BATT_FULL_V` law lighting
-- ~8/8 for nearly any healthy reading. 10.5V is the mockup's own literal
-- (a sane "empty" floor for a 3S pack well below its low/critical alarm
-- thresholds, which live in cfg.batt and are unrelated to this gauge-fill
-- law). See components.lua's CP.drawStatusStrip for the consuming formula.
TH.BATT_EMPTY_V = 10.5
TH.BOOT_TITLE_DY = -40           -- Boot screen: title y-offset from screen center

-- Tile mode's "why are there no buttons" hint (2026-08-05, hardware-
-- reported): only drawn when at least TILE_HINT_MIN_H px remain BELOW the
-- status strip, so a genuinely tiny tile still shows a clean status strip
-- and nothing else. Two FONT_XS lines, centered as a block on the leftover
-- area (DY lifts the pair so the second line isn't bottom-clipped).
TH.TILE_HINT_MIN_H = 28          -- Min leftover height below the strip before the hint draws
TH.TILE_HINT_DY = -9             -- Hint block: y offset from the leftover area's center
TH.TILE_HINT_LINE_H = 12         -- Baseline pitch between the hint's two lines
TH.BOOT_STATUS_DY = 20           -- Boot screen: status-line y-offset from screen center
TH.DEBUG_X = 8                   -- Debug overlay: left x offset
-- TH.DEBUG_DY: Protocol v2 (Task 2b, spec §5b) -- the tab rail this offset
-- used to be measured UP FROM (its own top edge) is gone; main.lua now
-- anchors the debug text directly off the window's own bottom edge
-- (`H + DEBUG_DY`) instead of `H - RAIL_H + DEBUG_DY`. Same -20 value still
-- reads as "20px clear of the very bottom edge", just a plainer anchor now
-- that there's no rail footprint to clear first.
TH.DEBUG_DY = -20                -- Debug overlay: y offset from the window's own bottom edge
-- TH.BOOT_EMBLEM_SIZE/DY (Task 5): the full-color boot-screen emblem
-- (tools/gen-icons.py's droidix-emblem.png, drawn via lcd.loadBitmap/
-- drawBitmap -- see main.lua's loadEmblem()) is drawn at this FIXED pixel
-- size, centered horizontally, sitting above the "DROIDIX" wordmark
-- (TH.BOOT_TITLE_DY above) with enough clearance to also stay clear of the
-- segmented progress bar below it (TH.BOOT_STATUS_DY) -- unlike
-- drawMask/icon masks, drawBitmap DOES scale (docs/research/
-- ethos-image-ui.md sec1.1), so one ~200px source asset comfortably covers
-- this. VERIFY the exact vertical rhythm against the real 26.1.0-RC6
-- simulator -- these two numbers are a reasoned guess (clear of both
-- neighbors at the stock 800x480 panel size), not a measurement.
TH.BOOT_EMBLEM_SIZE = 96
TH.BOOT_EMBLEM_DY = -170
-- TH.STRIP_GAUGE: legacy, REPLACED (Task 1, arcade visual system) by the
-- flat TH.STRIP_* constants below -- CP.drawStatusStrip's battery cells now
-- carry a "B1"/"B2" eyebrow label and a voltage readout beside the segment
-- strip (tools/mockup.py's draw_redesign), a layout the old single {x,w,h,
-- y1,y2} gauge-pair table can't express. Kept, not deleted, same convention
-- as TH.NOTCH/TH.TITLE_TICK_W above -- nothing reads this table any more.
TH.STRIP_GAUGE = {               -- Status strip battery gauge dimensions
  x = 8,                          -- Left edge offset
  w = 120,                        -- Width of gauge bar
  h = 16,                         -- Height of gauge bar
  y1 = 8,                         -- Top gauge y offset from strip top
  y2 = 32,                        -- Bottom gauge y offset from strip top
}

-- ===== Arcade visual system (Task 1, 2026-08-04-droidix-arcade) =====
-- Every dimension/factor below is read directly off tools/mockup.py's
-- arcade_button()/draw_redesign() -- the pixel spec this redesign
-- implements verbatim (see the plan's Global Constraints: "every shape it
-- draws is ETHOS-replicable by construction"). Comments cite the exact
-- mockup.py literal each constant replaces.

-- ---- CP.drawButton (mockup.py arcade_button) -------------------------
TH.BEZEL_RADIUS = 12       -- Outer bezel rounded-rect corner radius (`rrect(..., r=12)`)
TH.FACE_RADIUS = 9         -- Inner face rounded-rect corner radius (`rrect(..., r=9)`)
TH.BEZEL_INSET = 3         -- Face inset from the bezel's own edge on all sides (`fx,fy=x+3,y+3; fw,fh=w-6,h-6`)
TH.GLOSS_FRAC = 38         -- Gloss band height, integer percent of face height (`int(fh * 0.38)`)
-- TH.GLOSS_MAX_H (v3): caps the gloss band at a fixed pixel height on TALL
-- faces (hero 3x3/3x2 buttons, part of the varied-size default layout --
-- ui/pages.lua's sounds page) so it still reads as a thin sheen near the
-- top rather than growing to cover a third of a big button. mockup.py:
-- `gloss_h = min(int(fh * 0.38), 26)`.
TH.GLOSS_MAX_H = 26
TH.GLOSS_INSET = 4         -- Gloss band horizontal inset from the face, each side (`fw - 8` == `fw - 2*4`; paste x = `fx + 4`)
TH.GLOSS_TOP = 3           -- Gloss band vertical offset from the face's own top (paste y = `fy + 3`)
TH.FACE_PRESSED_F = 0.12   -- Pressed-face lighten factor (`lighten(face, 0.12)`)
TH.FACE_DIM_F = 0.45       -- Latched-off face darken factor (`darken(face, 0.45)`)
TH.GLOSS_BRIGHT_F = 0.14   -- Gloss lighten factor for "bright" faces (`0.14 if is_bright else 0.06`)
TH.GLOSS_DARK_F = 0.06     -- Gloss lighten factor for "dark" faces (a strong band on a dark
                            -- face reads as a border, not gloss -- mockup.py's own comment)
TH.FACE_BRIGHT_SUM = 340   -- sum(r,g,b) threshold distinguishing bright/dark faces for the
                            -- gloss factor above (`is_bright = sum(body) > 340`), computed
                            -- ONCE at palette build against each face's RAW rgb tuple (Global
                            -- Constraints: "color math computed ONCE ... never per paint") --
                            -- NOT re-derived per paint from the current pressed/dim body the
                            -- way mockup.py's own per-frame renderer does; see TH.palette.
                            -- fix-wave finding 1 (Important): a SECOND bucket check, also done
                            -- ONCE here (never per paint), re-derives this same threshold
                            -- against the DIMMED tuple specifically -- see pal.faces[*].glossDim
                            -- below, which mockup.py's `gloss = lighten(body, ...)` computes
                            -- live from the post-dim `body` every frame; TH.palette instead
                            -- precomputes that one extra dim-specific tone up front so
                            -- CP.drawButton can still pick a color, never compute one.
TH.SEAT_LINE_H = 2         -- Latched-on white "seat line" height (`fy+fh-4` to `fy+fh-2`)
TH.SEAT_LINE_INSET = 8     -- Seat line horizontal inset from the face, each side (`fx+8` to `fx+fw-8`)
TH.SEAT_LINE_BOTTOM = 4    -- Seat line's top edge, distance up from the face's own bottom (`fy+fh-4`)
TH.SEND_DOT = 8            -- Sending-indicator SQUARE side length (Task 1: replaces the old
                            -- circular TH.SEND_DOT_R -- the arcade mockup's whole aesthetic is
                            -- rounded-rect/square, no other free-floating circular accents)
-- TH.BTN_ICON_THIRD/BTN_ICON_Y_OFFSET/BTN_LABEL_BOTTOM: legacy, unused since
-- v3 (2026-08-04-droidix-v3-header) replaced the separate "icon at the
-- upper third, label near the bottom" anchors with a single CENTERED
-- icon+label GROUP (TH.BTN_GROUP_* below) -- mockup.py's arcade_button no
-- longer computes `fy + fh // 3 + 2` at all; both the icon and the label
-- are now positioned relative to one shared group box centered on the
-- face's own vertical middle. Kept, not deleted, same convention as
-- TH.NOTCH/TH.BADGE_* elsewhere in this file.
TH.BTN_ICON_THIRD = 3
TH.BTN_ICON_Y_OFFSET = 2
TH.BTN_LABEL_BOTTOM = 18
-- TH.BTN_GROUP_* (v3): icon-over-label as one centered group -- mockup.py's
-- arcade_button: `gh = isz + 10 + 18; icon(..., cy - gh // 2 + isz // 2,
-- ...); ctext(..., cy + gh // 2 - 9, label, ...)`, where `cy = fy + fh // 2`
-- is the face's own vertical center and `isz` is the drawn icon size
-- (48 or 32, TH.ICON_LARGE_MIN's rule below). The icon's own top edge lands
-- exactly at the group's top (`cy - gh // 2` -- the `+ isz // 2` icon
-- function does then cancels back out against the `- isz // 2` needed to
-- convert its own center back to a mask top-left, see components.lua's
-- CP.drawButton), and the label's vertical center sits BTN_GROUP_LABEL_CY
-- px up from the group's own bottom edge.
TH.BTN_GROUP_GAP = 10       -- Icon-to-label internal padding baked into the group height (`gh = isz + 10 + 18`)
TH.BTN_GROUP_LABEL_H = 18   -- Label row height reserved at the group's own bottom (`gh = isz + 10 + 18`)
TH.BTN_GROUP_LABEL_CY = 9   -- Label's vertical center, distance up from the group's own bottom (`cy + gh // 2 - 9`)

-- ---- CP.drawStatusStrip (mockup.py draw_redesign, v3 REWRITE) ----------
-- v3 (2026-08-04-droidix-v3-header): the strip drops its page title,
-- position line, second battery cell, and RSSI/session telemetry line
-- entirely (user-reported "header too deep") -- CP.drawStatusStrip now
-- draws exactly: one battery cell (8 segs + voltage, no eyebrow label), a
-- 4-bar signal indicator, the compact DRIVE/SAFE chip, and (drawn by the
-- caller, main.lua, same as before) the gear hotspot. Every STRIP_BATT_ROW*/
-- STRIP_TITLE_DY/STRIP_POS_DY/STRIP_TELEM_GAP constant this replaces is
-- marked legacy just below, same "kept, not deleted" convention as the rest
-- of this file.
TH.STRIP_BASELINE_H = 3     -- Bottom "identity line" accent band height (`STRIP_H - 3` to `STRIP_H - 1`)
TH.STRIP_BATT_X = 12        -- Left x of the single battery cell's segment strip (`segx = 12`)
TH.STRIP_SEG_W = 101        -- Segment strip total width -- 8 segs * 10px + 7 gaps * 3px (SEG_COUNT/SEG_GAP above)
-- TH.STRIP_SEG_H: CHANGED from 13 to 14 (v3) -- the single vertically-
-- centered cell draws taller than the old two-stacked-row layout did
-- (mockup.py: `d.rectangle([segx+sgi*13, cy-7, segx+sgi*13+10, cy+7], ...)`,
-- a 14px-tall box, cy-7..cy+7).
TH.STRIP_SEG_H = 14
TH.STRIP_VOLT_GAP = 8       -- Gap from the segment strip's nominal end (SEG_COUNT full pitches) to the
                             -- voltage-text x (`segx + 8 * 13 + 8`)
-- TH.STRIP_SIGNAL_X (v3): gap from the segment strip's OWN nominal end
-- (same anchor STRIP_VOLT_GAP is measured from) to the first signal bar's
-- left edge (mockup.py: `sx = segx + 8 * 13 + 70`, and `segx + 8*13` is
-- that same nominal end STRIP_VOLT_GAP is added to for the voltage text).
TH.STRIP_SIGNAL_X = 70
TH.SIGNAL_BARS = 4          -- Signal indicator bar count (mockup.py: `for bi in range(4)`)
TH.SIGNAL_BAR_W = 5         -- Each bar's width (`sx+bi*8` to `sx+bi*8+5`)
TH.SIGNAL_BAR_STEP = 8      -- Horizontal pitch between bars (`sx + bi * 8`)
TH.SIGNAL_BAR_MIN_H = 5     -- Shortest (first) bar's height (`bh = 5 + bi * 4`, bi=0)
TH.SIGNAL_BAR_GROWTH = 4    -- Height growth per bar index (`bh = 5 + bi * 4`)
TH.SIGNAL_BASELINE_DY = 8   -- Bars' shared bottom edge, offset down from the strip's content
                             -- vertical center (`cy + 8 - bh` to `cy + 8`)
-- TH.CHIP_W/CHIP_H (v3): the compact chip's dimensions live further down in
-- this file (near TH.GEAR_SIZE), alongside the rest of the astromech
-- shape/layout constants block -- see that definition's own comment for the
-- 74/24 -> 66/20 change.
TH.STRIP_CHIP_MARGIN = 10   -- DRIVE/SAFE chip's right margin from the strip's own right edge
                             -- (mockup.py: `chip_x = W - gear_w - chip_w - 10` -- the gear's own
                             -- width isn't part of this margin here because the CALLER already
                             -- narrows the rect it hands CP.drawStatusStrip by the gear's width,
                             -- same as the pre-Task-1 design -- see main.lua's own comment)
-- TH.GEAR_SLOT_W (v3): the gear hotspot's own box width at the strip's
-- right edge -- CHANGED from the old GEAR_SIZE+2*ICON_PAD=40px derivation
-- to a fixed mockup literal (`gear_w = 34`, tools/mockup.py's
-- draw_redesign) -- main.lua's gearBoxRect reads this directly now, GEAR_SIZE
-- (28) still centers within it (3px clearance each side) via CP.drawGear.
TH.GEAR_SLOT_W = 34
-- TH.STRIP_BATT_Y/STRIP_BATT_ROW_H/STRIP_BATT_ROW_CY/STRIP_TITLE_DY/
-- STRIP_POS_DY/STRIP_TELEM_GAP: legacy, unused since v3
-- (2026-08-04-droidix-v3-header) dropped the two-row labeled battery
-- cells, the page title + "n / m" position line, and the RSSI/session
-- telemetry line entirely -- CP.drawStatusStrip's v3 rewrite centers its
-- single battery cell and the chip directly on the strip's own content
-- vertical center instead (a plain `cy` computed from STRIP_H/
-- STRIP_BASELINE_H, not a constant). Kept, not deleted, same convention as
-- TH.NOTCH/TH.BADGE_* elsewhere in this file.
TH.STRIP_BATT_Y = 8
TH.STRIP_BATT_ROW_H = 22
TH.STRIP_BATT_ROW_CY = 7
TH.STRIP_TITLE_DY = -2
TH.STRIP_POS_DY = 14
TH.STRIP_TELEM_GAP = 8
-- TH.STRIP_SEG_X: legacy, unused since v3 dropped the "B1"/"B2" eyebrow
-- label the segment strip used to sit `24`px to the right of -- the single
-- v3 cell's segment strip starts directly at STRIP_BATT_X (`segx = 12`).
TH.STRIP_SEG_X = 24

-- ---- CP.drawTabRail (mockup.py draw_redesign) -- LEGACY (Task 2b, spec
-- §5b): CP.drawTabRail itself is DELETED (components.lua's own comment at
-- the deletion site) -- kept, not deleted, same convention as every other
-- legacy constant in this file (TH.NOTCH etc).
TH.RAIL_TEXT_DY = 1         -- Tab title y offset from the rail's own vertical center (`ry + RAIL_H // 2 + 1`) (legacy)
TH.RAIL_SEP_INSET = 8       -- Tab separator vertical inset from the rail's own top/bottom (`ry + 8` to `H - 8`) (legacy)

-- Astromech fixed palette (spec: widget-permodel-astromech §3 §5).
-- Theme-following deliberately dropped; this palette is immutable identity
-- across all radio hosts and ETHOS versions.
--
-- Task 1 (arcade visual system): additionally builds pal.faces -- a map of
-- the five per-button color names (config `color` field, Task 2) to
-- precomputed { face, text, gloss, glossDim, pressed, dim, dimText } tones
-- (glossDim: fix-wave finding 1, the latched-off-specific gloss tone -- see
-- its own comment below), plus two new fixed roles (pal.bezel, pal.rail)
-- CP.drawButton/CP.drawTabRail needed
-- that aren't expressible as a lighten/darken of an existing palette entry.
-- pal.rail is LEGACY now (Task 2b, spec §5b) -- CP.drawTabRail, its only
-- consumer, is deleted; kept defined (not deleted itself) same convention
-- as every other legacy tone/constant in this file.
-- ALL color math (lighten/darken) happens ONCE here, in plain Lua r,g,b
-- arithmetic, converted to the lcdLike color type only at the very end of
-- each computation -- never per paint (Global Constraints) -- mirroring
-- tools/mockup.py's lighten()/darken() helpers and FACES dict exactly
-- (including int-truncation, not rounding).
function TH.palette(lcdLike)
  local accent = lcdLike.RGB(0xE8, 0x84, 0x2A)
  local bg     = lcdLike.RGB(0x1A, 0x1D, 0x21)
  local text   = lcdLike.RGB(0xE8, 0xEC, 0xEF)
  local pal = {
    bg          = bg,
    card        = lcdLike.RGB(0x2A, 0x2F, 0x35),
    cardPressed = lcdLike.RGB(0x3D, 0x44, 0x4C),
    text        = text,
    textDim     = lcdLike.RGB(0x8E, 0x99, 0xA3),
    accent      = accent,
    warn        = accent,
    crit        = lcdLike.RGB(0xD9, 0x46, 0x3C),
    ok          = lcdLike.RGB(0x4C, 0xAF, 0x6E),
    blue        = lcdLike.RGB(0x2E, 0x67, 0xC8),
    accentText  = bg,
    -- New fixed tones (Task 1): BEZEL (drawButton's outer rounded-rect
    -- ring) and rail (drawTabRail's background) -- both distinct from every
    -- existing role (bg/hull, card/panel, cardPressed/panel-hi) -- see
    -- tools/mockup.py's BEZEL constant and draw_redesign's rail fill
    -- literal (0x20, 0x24, 0x29) respectively.
    bezel       = lcdLike.RGB(0x10, 0x13, 0x16),
    rail        = lcdLike.RGB(0x20, 0x24, 0x29),
  }

  local function lighten(r, g, b, f)
    return math.min(255, math.floor(r + (255 - r) * f)),
           math.min(255, math.floor(g + (255 - g) * f)),
           math.min(255, math.floor(b + (255 - b) * f))
  end
  local function darken(r, g, b, f)
    return math.floor(r * (1 - f)), math.floor(g * (1 - f)), math.floor(b * (1 - f))
  end

  -- name -> { r, g, b, textIsHull } -- raw face tuple + which text tone it
  -- takes, mirroring tools/mockup.py's FACES dict verbatim: bright faces
  -- (orange/green) get hull-dark text so it reads against the light face;
  -- blue/red/steel get white (Global Constraints).
  local dimText = lcdLike.RGB(0xC8, 0xCE, 0xD4)
  local FACE_DEFS = {
    orange = { 0xE8, 0x84, 0x2A, true },   -- CAUTION
    green  = { 0x4C, 0xAF, 0x6E, true },   -- OK
    blue   = { 0x2E, 0x67, 0xC8, false },  -- BLUE
    red    = { 0xD9, 0x46, 0x3C, false },  -- ALERT
    steel  = { 0x3D, 0x44, 0x4C, false },  -- PANEL_HI
  }

  pal.faces = {}
  for name, def in pairs(FACE_DEFS) do
    local r, g, b, textIsHull = def[1], def[2], def[3], def[4]
    local isBright = (r + g + b) > TH.FACE_BRIGHT_SUM
    local glossF = isBright and TH.GLOSS_BRIGHT_F or TH.GLOSS_DARK_F
    local gr, gg, gb = lighten(r, g, b, glossF)
    local pr, pg, pb = lighten(r, g, b, TH.FACE_PRESSED_F)
    local dr, dg, db = darken(r, g, b, TH.FACE_DIM_F)
    -- fix-wave finding 1 (Important): a latched-off (dim) button draws
    -- face.glossDim, not face.gloss (CP.drawButton) -- otherwise the gloss
    -- band reads full-brightness on a 45%-darkened face, contradicting the
    -- approved mockup (mockup.py computes its gloss band from the POST-dim
    -- `body`, not the base face color). Computed here, ONCE, same as every
    -- other face tone: re-derive the bright/dark bucket from the DIMMED
    -- rgb sum (mirroring mockup.py's live `is_bright = sum(body) > 340`
    -- exactly, just against the dim tuple instead of the base one), then
    -- lighten the DIM tuple (not the base tuple) by that bucket's factor.
    local isBrightDim = (dr + dg + db) > TH.FACE_BRIGHT_SUM
    local glossDimF = isBrightDim and TH.GLOSS_BRIGHT_F or TH.GLOSS_DARK_F
    local gdr, gdg, gdb = lighten(dr, dg, db, glossDimF)
    -- Machined-bevel tones (chamfer style): a lit edge and a shadowed edge
    -- per face, plus the dim variants a latched-off plate uses so its bevel
    -- reads at the same relative strength instead of glaring against the
    -- 45%-darkened body (same reasoning as glossDim above).
    local er, eg, eb = lighten(r, g, b, TH.EDGE_F)
    local sr, sg, sb = darken(r, g, b, TH.SHADOW_F)
    local edr, edg, edb = lighten(dr, dg, db, TH.EDGE_F)
    local sdr, sdg, sdb = darken(dr, dg, db, TH.SHADOW_F)
    pal.faces[name] = {
      face      = lcdLike.RGB(r, g, b),
      text      = textIsHull and bg or text,
      gloss     = lcdLike.RGB(gr, gg, gb),
      glossDim  = lcdLike.RGB(gdr, gdg, gdb),
      pressed   = lcdLike.RGB(pr, pg, pb),
      dim       = lcdLike.RGB(dr, dg, db),
      dimText   = dimText,
      edge      = lcdLike.RGB(er, eg, eb),
      shadow    = lcdLike.RGB(sr, sg, sb),
      edgeDim   = lcdLike.RGB(edr, edg, edb),
      shadowDim = lcdLike.RGB(sdr, sdg, sdb),
    }
  end

  return pal
end

-- Astromech shape and layout constants (spec: widget-permodel-astromech §4)
-- TH.NOTCH: legacy, unused since the grid-UI v2 redesign (Task 3, spec:
-- 2026-08-04-droidix-gridui-design.md §2 "notch dropped, it read as an
-- artifact") replaced the corner-notch glow with the TH.SEND_DOT_R sending
-- indicator dot (components.lua's CP.drawButton). Kept, not deleted, same
-- as TH.BADGE_SIZE/OFFSET/Y below it having been kept through the PRIOR
-- (astromech) redesign that replaced the badge with this notch — in case a
-- future pass wants a discrete notch again.
TH.NOTCH = 14                       -- Corner-notch square
-- TH.EDGE_BAR_W: legacy, unused since Task 1 (arcade visual system) dropped
-- the astromech redesign's left "kind bar" from CP.drawButton entirely (the
-- mockup identifies a control's kind via its face COLOR, not an edge bar).
-- Kept, not deleted, same convention as TH.NOTCH/TH.BADGE_* above.
TH.EDGE_BAR_W = 4                   -- Edge bar width
TH.EDGE_HILITE_H = 1                -- Edge highlight height
-- TH.SEG_COUNT/SEG_GAP (Task 1, arcade visual system): CHANGED from 10/2 to
-- 8/3 -- tools/mockup.py's battery cell draws 8 segments, 10px wide, 3px
-- apart (`d.rectangle([segx + sgi * 13, by, segx + sgi * 13 + 10, by + 13],
-- ...)` -- pitch 13 = width 10 + gap 3). With TH.STRIP_SEG_W=101 (below) as
-- the segment STRIP's total width, CP.drawSegGauge's own segW formula
-- ((rect.w - (count-1)*gap) // count) reproduces the mockup's 10px segments
-- exactly: (101 - 7*3) // 8 = 10.
TH.SEG_COUNT = 8                    -- Segment count
TH.SEG_GAP = 3                       -- Segment gap
TH.TICK_STEP_PCT = 10               -- Tick step percentage
TH.RIVET_R = 2                       -- Rivet radius (still used: CP.drawGear's
                                      -- primitive fallback tooth dots)
TH.TAB_BLOCK_W = 28                 -- Tab block width
-- TH.CHIP_W/CHIP_H: CHANGED from 88/22 (Task 1, arcade visual system: "74,
-- 24") to 66/20 (v3, 2026-08-04-droidix-v3-header) -- tools/mockup.py's
-- compact v3 DRIVE/SAFE chip: `chip_w, chip_h = 66, 20`, part of the shallow
-- header's overall size reduction alongside TH.STRIP_H/TH.GEAR_SLOT_W.
TH.CHIP_W = 66                       -- Chip width
TH.CHIP_H = 20                       -- Chip height
TH.BOOT_SEG_W = 40                  -- Boot segment width
TH.BOOT_SEG_H = 12                  -- Boot segment height
TH.BOOT_SEG_GAP = 6                 -- Boot segment gap
-- TH.TITLE_TICK_W: legacy, unused since Task 1 dropped the tick-flanked
-- spaced-title status-strip center treatment (CP.drawStatusStrip now draws
-- the plain page title + "n / m" position line, mockup.py's draw_redesign
-- center block -- no ticks). Kept, not deleted, same convention as above.
TH.TITLE_TICK_W = 18                -- Title tick width

-- ===== Visual system v2 (Task 3, grid-UI redesign) =====
-- Button "fake gradient": a 2-3px light bevel band along the top edge, an
-- inset body fill, and a 1px dark bevel band along the bottom edge (spec:
-- 2026-08-04-droidix-gridui-design.md §2). Reuses the existing palette
-- (pal.cardPressed for the light band, pal.card for the body, pal.bg for
-- the dark band) rather than adding new palette entries — three tones
-- already exist with the right relative brightness (bg darkest, card
-- mid, cardPressed lightest), so no new "body tone" palette constant is
-- needed; CP.drawButton documents which palette field plays which role.
-- TH.BEVEL_TOP_H/BEVEL_BOT_H: legacy, unused since Task 1 (arcade visual
-- system) replaced the flat top/bottom bevel bands with a genuinely rounded
-- bezel-ring + face composition (TH.BEZEL_RADIUS/FACE_RADIUS/BEZEL_INSET
-- above, CP.fillRoundedRect) plus a gloss band (TH.GLOSS_*) -- the mockup
-- has no flat-band "fake gradient" left at all. Kept, not deleted, same
-- convention as TH.NOTCH above.
TH.BEVEL_TOP_H = 2                  -- Light bevel band height (top edge)
TH.BEVEL_BOT_H = 1                  -- Dark bevel band height (bottom edge)
-- TH.RAIL_H: LEGACY (Task 2b, spec §5b) -- was the v2 thin tab-rail height
-- CP.drawTabRail drew at (itself replacing the old 64px TH.TABBAR_H
-- footprint, see that constant's own comment above). The bottom tab rail is
-- now GONE entirely (replaced by the header's own page-name hotspot) --
-- main.lua's contentArea/gridGapFor/tileMode threshold/gearBoxRect no longer
-- read this at all (do not read RAIL_H from new layout code -- same
-- "kept, not deleted, no longer wired up" status TH.TABBAR_H itself has had
-- since Task 4).
--
-- Task 4 (2026-08-04-droidix-protocol-v2 docs pass) final-cleanup check:
-- this constant was believed to still be load-bearing for
-- tools/gen-configurator-data.lua's curated gridConsts snapshot (the
-- comment this replaces claimed the JS preview "currently still draws a
-- rail"), but tools/configurator/lib/geometry.mjs's own gapFor() comment
-- (Task 3's preview-parity fix) records that its RAIL_H subtraction was
-- ALREADY removed there, and CP.drawTabRail's own retirement comment
-- (components.lua) confirms nothing in scripts/droidix/** calls it either --
-- so by the time this docs pass re-verified it, gridConsts.RAIL_H was being
-- generated into tools/configurator/data/generated.mjs/tools/configurator.html
-- but read by NOTHING downstream (confirmed: `grep -rn '\.RAIL_H'
-- tools/configurator/lib` matches zero live reads). gen-configurator-data.lua
-- was updated to stop exporting it (see that script's own comment) rather
-- than deleting TH.RAIL_H here -- this codebase's usual convention prefers
-- legacy-marking retired layout CONSTANTS over deleting them (TH.TABBAR_H
-- above, TH.RAIL_TEXT_DY/RAIL_SEP_INSET/TAB_INDICATOR_H below), and RAIL_H
-- now matches those exact siblings: defined, legacy, Lua-only, read by
-- nothing but test_components.lua's own regression pin.
TH.RAIL_H = 32
TH.GEAR_SIZE = 28                   -- Settings-gear icon nominal box (px)
-- TH.ICON_PAD: small inset/gap used throughout the v2 draw helpers —
-- button icon-to-label gap and icon/label edge margin, the tab rail's
-- left/right insets, and the sending-dot's corner inset. One constant
-- rather than several near-identical small-padding constants.
TH.ICON_PAD = 6
-- TH.SEND_DOT_R: legacy, unused since Task 1 (arcade visual system)
-- replaced the circular sending-indicator dot with an accent SQUARE
-- (TH.SEND_DOT above) drawn via drawFilledRectangle, matching the mockup's
-- all rounded-rect/square aesthetic. Kept, not deleted, same convention as
-- TH.NOTCH above.
TH.SEND_DOT_R = 4                   -- Sending-indicator dot radius (button)
-- TH.ICON_SIZE: nominal square footprint for an icon mask, used ONLY as
-- CP.drawButton's FALLBACK icon-layout size for a caller that doesn't pass
-- opts.iconSize; CP.drawGear (which has no label to offset, just a
-- centered icon) still reads it directly. NOT passed to lcd.drawMask,
-- which takes no size arguments — masks draw at native pixel size only
-- (VERIFIED: docs/luadoc-26.1.0-rc6/namespacelcd.html:457-481,
-- `drawMask(x, y, mask)`, no w/h; corroborated by docs/research/
-- ethos-image-ui.md §1.1/§1.4). The Mask handle itself exposes no
-- width()/height() query in the 26.1.0-RC6 LuaDoc (only the unrelated
-- Bitmap class has those — classBitmap.html), so there is no way to
-- measure an actual mask's native size from Lua after the fact — the real
-- size has to be threaded through from whoever picked the filename in the
-- first place.
--
-- Task 5 fix (review Critical, corrects an earlier version of this
-- comment): this constant is NOT "the common case" for button icons —
-- main.lua's shrink-only selection (iconFilenameFor/iconSizeFor) picks the
-- LARGER 48px variant whenever a button's rect is roomy enough, which is
-- true of essentially every default 2x2+ grid button in the shipped
-- starter set. CP.drawButton's icon layout math (label offsets, stacked
-- threshold interplay, icon-only centering) is therefore driven by
-- opts.iconSize — the size the caller actually loaded — not this nominal;
-- using this fixed 32px value for that math regardless of the real
-- (usually 48px) drawn size is exactly the bug that fix addressed (the
-- label visually overlapping a larger icon it wasn't laid out to make
-- room for).
TH.ICON_SIZE = 32                   -- "small" icon variant (`<name>-32.png`)
-- TH.ICON_SIZE_LARGE/TH.ICON_LARGE_MIN (v3): the shrink-only size-selection
-- RULE itself, now owned by theme.lua rather than duplicated with a
-- DIFFERENT threshold in main.lua's own iconSizeFor. mockup.py's
-- arcade_button: `isz = 48 if min(fw, fh) >= 110 else 32` -- fw/fh are the
-- FACE's own interior dimensions (button rect already narrowed by
-- BEZEL_INSET on each side), not the raw button rect. CP.components.lua's
-- CP.iconSizeFor(th, faceW, faceH) implements this one rule; both
-- CP.drawButton's own opts.iconSize fallback and main.lua's iconSizeFor
-- (which first subtracts 2*BEZEL_INSET from its rect to get faceW/faceH)
-- call through it, so there is exactly one place a future redesign edits
-- to move the large/small breakpoint.
TH.ICON_SIZE_LARGE = 48             -- "large" icon variant (`<name>-48.png`)
TH.ICON_LARGE_MIN = 110             -- min(faceW, faceH) breakpoint for the large variant
-- TH.ICON_STACK_MIN: legacy, unused since Task 1 (arcade visual system)
-- dropped the icon-left-of-label layout entirely -- mockup.py's
-- arcade_button only ever draws icon-over-label (icon at the upper third,
-- label near the bottom), regardless of rect.h. Kept, not deleted, same
-- convention as TH.NOTCH above.
TH.ICON_STACK_MIN = 96

-- Auto-fit fallback order for button labels (Task 1, grid-UI redesign):
-- name STRINGS (not the numeric constants directly), resolved via _G at
-- draw time by CP.fitText -- see components.lua's header comment for the
-- verified 26.1.0 FONT_* list these names are drawn from. Largest first.
TH.BTN_FONTS = { "FONT_L_BOLD", "FONT_M_BOLD", "FONT_S" }

-- ===== Protocol v2 (2026-08-04-droidix-protocol-v2, Task 2) =====

-- TH.SEAT_LINE_UNCONFIRMED_INSET: the "unconfirmed" (optimistic-only, no ack
-- mask backing it yet) variant of CP.drawButton's engaged seat line (Global
-- Constraints: "dimmer/shorter seat line variant"). "Dimmer" is a color
-- swap CP.drawButton makes directly (pal.textDim instead of pal.text, no
-- new constant needed); "shorter" is THIS constant -- a wider horizontal
-- inset than the confirmed line's TH.SEAT_LINE_INSET (8), so the bar reads
-- visibly shorter without a second height/thickness constant. Height
-- (TH.SEAT_LINE_H) and vertical position (TH.SEAT_LINE_BOTTOM) are shared
-- with the confirmed variant -- only the color and horizontal extent differ.
TH.SEAT_LINE_UNCONFIRMED_INSET = 16

-- TH.ERROR_BADGE_SIZE/GAP: the status-strip's error alert badge (spec §3:
-- "strip shows an alert badge while any bit is set ... theme'd, near the
-- signal bars"). A small filled square (pal.crit), same square-not-circle
-- convention as the button's own TH.SEND_DOT, sitting just to the LEFT of
-- the signal-bar cluster (CP.drawStatusStrip) -- GAP is the clearance
-- between the badge's own right edge and the first signal bar's left edge,
-- both measured within the existing TH.STRIP_SIGNAL_X gap after the
-- battery voltage text (comfortably clears a short "12.3V"/"--" reading at
-- FONT_S).
TH.ERROR_BADGE_SIZE = 8
TH.ERROR_BADGE_GAP = 8

-- TH.PAGE_NAME_GAP/W/FONTS (Task 2b, spec §5b): the header's current-page-
-- name slot -- REPLACES the retired bottom tab rail as the primary
-- "where am I" indicator, sitting between the signal-bar cluster and the
-- statusItems cells (CP.pageNameRect/CP.drawStatusStrip, components.lua).
-- GAP is the clearance from the last (tallest) signal bar's own right edge
-- to the slot's own left edge (same idiom TH.STATUS_START_GAP already used
-- for this same anchor before the page name was inserted ahead of the
-- cells -- see that constant's own updated comment below). W is a FIXED
-- slot width (spec: "page name wins" -- never shrinks to make room for
-- statusItems cells, only the cells themselves ever reduce, see
-- CP.drawStatusStrip's own comment) sized to comfortably fit the three
-- default titles (SOUNDS/MOVES/EXTRAS) and a reasonably long custom
-- pageTitles override at FONT_S. FONTS is the auto-fit fallback order
-- (CP.fitText, same "largest first" idiom as TH.BTN_FONTS) for a custom
-- title that still doesn't fit even at W.
TH.PAGE_NAME_GAP = 14
TH.PAGE_NAME_W = 110
TH.PAGE_NAME_FONTS = { "FONT_S", "FONT_XS" }

-- TH.STATUS_CELL_*/START_GAP (addendum, configurable status readouts, Task
-- 2): compact label+value cells the status strip renders for the first
-- three `header = true` cfg.statusItems entries (spec §3b), positioned
-- between the page-name slot (Task 2b, above) and the DRIVE/SAFE chip --
-- originally right after the signal bars directly, before Task 2b inserted
-- the page name ahead of them. Each cell stacks a small dim eyebrow label
-- above a value readout, both horizontally centered in TH.STATUS_CELL_W --
-- same "eyebrow above content" idiom CP.drawSliderTrack already uses, just
-- centered instead of left-anchored (no room for a left-margin caption at
-- this width). START_GAP is now the clearance from the page-name slot's OWN
-- right edge to the first cell's left edge (reused, symmetric, as the
-- trailing gap before the chip too -- see CP.drawStatusStrip's own
-- available-width/cap-at-2 comment); LABEL_DY/VALUE_DY position each line
-- relative to the strip's own content vertical center (`cy`,
-- CP.drawStatusStrip's existing anchor), mirroring how every other strip
-- element is already `cy`-relative.
-- STATUS_CELL_* (widened 2026-08-05): at 44px wide with a 6px gap, two
-- four-letter labels sat ~50px apart and read as ONE word ("BATTTEMP") on
-- the radio -- the cells were technically distinct and visually not. Wider
-- cells with a bigger gap separate them at a glance; the fit calculation in
-- CP.drawStatusStrip is width-based, so three still fit comfortably on a
-- full-width strip and a narrow one simply shows fewer.
TH.STATUS_CELL_W = 56
TH.STATUS_CELL_GAP = 14
TH.STATUS_START_GAP = 18
TH.STATUS_LABEL_DY = -7
TH.STATUS_VALUE_DY = 6

-- TH.LABEL_UNDERLINE_*/INSET (addendum 2, label marker elements): CP.
-- drawLabelMarker's "subtle underline rule" (spec §1b) -- a thin flat bar
-- near the marker cell's own bottom edge, inset horizontally, drawn in
-- pal.cardPressed (the same understated "panel-hi" tone TH.EDGE_HILITE_H
-- rules elsewhere in this file already use for a subtle, non-accent
-- divider) rather than a face color -- a label has no engaged/pressed
-- state, so nothing about this rule ever changes color.
TH.LABEL_UNDERLINE_H = 2
TH.LABEL_UNDERLINE_INSET = 6

-- TH.IMAGE_PRESSED_BORDER_W (addendum 3, custom image buttons): an image
-- face has no bezel/pressed-lighten body to darken/lighten on press (the
-- image REPLACES that whole composition, spec §1c) -- pressed state instead
-- overlays a solid accent-colored border ring this many px thick, drawn
-- flush against the image's own edges.
TH.IMAGE_PRESSED_BORDER_W = 3

-- ---------------------------------------------------------------------------
-- Button shape: chamfered hull plate (2026-08-05)
-- ---------------------------------------------------------------------------
-- The arcade-era buttons drew rounded corners as four filled circles, which
-- rasterise as visibly lumpy quarter-discs at these radii (and bulged 1px
-- past the rect on two sides -- CP.fillRoundedRect's own fix note). Cut
-- corners replace them: straight 45-degree chamfers, drawn from rectangles
-- and triangles only, so every edge stays crisp at ANY scale -- and the
-- angular, machined-plate silhouette is the actual visual language of Star
-- Wars hardware panels, where a rounded arcade button never was.
--
-- TH.BTN_STYLE selects the shape: "chamfer" (default) or "round" (the
-- previous look, corner bug fixed). CP.drawButton is the only reader.
-- "chamfer" (filled hull plate), "outline" (dark plate, coloured ring), or
-- "round" (the original arcade cap). Per-config: cfg.buttonStyle picks it
-- at load, so a user chooses their look in the configurator rather than by
-- editing the theme.
TH.BTN_STYLE = "chamfer"
TH.BTN_STYLES = { "chamfer", "outline", "round" }

-- Outline-style options (cfg.outlineWidth / cfg.outlineBg, 2026-08-05).
-- Width is a two-way choice rather than a free number: "thin" is the
-- hairline ring, "thick" simply doubles it -- two looks that both read
-- correctly at every scale, where an arbitrary 7px ring on a small radio
-- would swallow the button.
TH.OUTLINE_W = 2                    -- "thin" ring thickness (px)
TH.OUTLINE_W_THICK = 4              -- "thick" ring: double
TH.OUTLINE_WIDTHS = { "thin", "thick" }
TH.OUTLINE_WIDTH_NAME = "thin"      -- set from cfg.outlineWidth at paint time

-- Plate colour behind the ring. Named tones rather than raw RGB so the
-- value stays portable between the radio and the configurator (same
-- convention as a command's own `color`). "match" tints the plate with a
-- darkened version of the button's OWN colour, which keeps a page of mixed
-- colours legible while still reading as one panel.
TH.OUTLINE_BGS = { "hull", "panel", "card", "match" }
TH.OUTLINE_BG = "card"
TH.BEZEL_CHAMFER = 10               -- Corner cut on the outer bezel plate (px)
TH.FACE_CHAMFER = 8                 -- Corner cut on the inset face (px)

-- Machined bevel: a 1px lit edge along the top/left (and the two chamfers
-- that touch them) with a matching shadowed edge along the bottom/right --
-- the oldest trick for making a flat fill read as a physical plate, and far
-- more controlled than a big gloss band. Both are precomputed per face at
-- palette build (face.edge / face.shadow). PRESSED swaps them, so a press
-- reads as the plate sinking into the hull rather than merely changing
-- colour. Factors, not lengths -- floats are never touched by applyScale.
TH.EDGE_F = 0.34                    -- Lit edge: lighten factor over the face
TH.SHADOW_F = 0.40                  -- Shadowed edge: darken factor under the face
TH.KEYLINE_W = 1                    -- Bevel stroke width (px, hairline at every scale)

-- The sheen is now a narrow highlight sitting just under the lit top edge,
-- not the third-of-the-button gloss band the arcade look used.
TH.SHEEN_MAX_H = 10                 -- Cap on the sheen band's height (px)
TH.SHEEN_INSET = 2                  -- Horizontal inset from the face's own edges (px)

-- ---------------------------------------------------------------------------
-- Resolution scaling (2026-08-05, hardware: Twin X Lite S)
-- ---------------------------------------------------------------------------
-- Every pixel constant above is authored against the X20RS design surface
-- (SCREEN_W x SCREEN_H = 800x480). A smaller radio -- or a smaller widget
-- zone -- needs the same layout proportionally shrunk, not clipped: at
-- 800x480 constants the 10x6 grid simply cannot fit a half-height screen,
-- which is what made Droidix collapse to its status tile there.
--
-- TH.applyScale(w, h) rewrites the scalable constants from a pristine
-- snapshot of their authored values, so it is IDEMPOTENT and never
-- compounds: call it as often as you like, from any window size, and the
-- result depends only on the arguments. Scale is uniform (min of the two
-- axes) so nothing distorts, and it never scales UP past 1.0 -- the X20RS
-- keeps byte-identical geometry, so this change cannot regress it.
--
-- EXCLUDED below are the values that are not lengths: reference dimensions,
-- counts, divisors, percentages/fractions, and the icon-asset sizes (32/48
-- are real PNG files on disk -- lcd.loadMask never scales, so asking for a
-- 19px variant would just fail to load). ICON_LARGE_MIN/ICON_STACK_MIN are
-- thresholds compared against a CELL size: leaving them unscaled is what
-- makes a small screen naturally choose the 32px icons.
local SCALE_EXCLUDE = {
  SCREEN_W = true, SCREEN_H = true, GRID = true,
  GRID_COLS = true, GRID_ROWS = true,
  SIGNAL_BARS = true, SEG_COUNT = true,
  ICON_SIZE = true, ICON_SIZE_LARGE = true,
  ICON_LARGE_MIN = true, ICON_STACK_MIN = true,
  BTN_ICON_THIRD = true, GLOSS_FRAC = true, FACE_BRIGHT_SUM = true,
  -- The tile hint is TEXT, and ETHOS fonts come in discrete sizes that
  -- don't scale with the layout -- FONT_XS is the same height on every
  -- radio. Scaling its space budget down would let two unreadable,
  -- overlapping lines draw in a tile that genuinely has no room for them.
  TILE_HINT_MIN_H = true, TILE_HINT_LINE_H = true, TILE_HINT_DY = true,
}

-- Pristine copies of every scalable authored value, captured once at load.
local SCALE_BASE = {}
for k, v in pairs(TH) do
  if type(v) == "number" and math.type(v) == "integer" and not SCALE_EXCLUDE[k] then
    SCALE_BASE[k] = v
  end
end

TH.SCALE_MIN = 0.4   -- below this, text stops being legible before it stops fitting
TH.scale = 1.0       -- the APPLIED scale (clamped into [SCALE_MIN, 1])
-- The scale the surface actually asked for, capped at 1 but NOT floored at
-- SCALE_MIN. Below SCALE_MIN the layout would still "fit" arithmetically
-- while being far too small to read, so main.lua's tile-mode test uses
-- this raw value to refuse to draw a grid nobody could use, rather than
-- the clamped one (which, being floored, can't distinguish "just small"
-- from "hopeless").
TH.rawScale = 1.0

local function scaleValue(base, s)
  if base == 0 then return 0 end
  local v = base * s
  -- Round away from zero, then keep at least 1px of whatever the constant
  -- was: a 1px separator that scales to 0 disappears entirely, and a
  -- negative offset that scales to 0 silently re-anchors its element.
  if base > 0 then
    local r = math.floor(v + 0.5)
    return r < 1 and 1 or r
  end
  local r = math.ceil(v - 0.5)
  return r > -1 and -1 or r
end

--- TH.applyScale(w, h) -> scale
-- Rescales every scalable constant for a `w`x`h` drawing surface. Returns
-- the applied scale (1.0 for anything at or above the design surface).
function TH.applyScale(w, h)
  if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then return TH.scale end
  local s = math.min(w / TH.SCREEN_W, h / TH.SCREEN_H)
  if s > 1 then s = 1 end
  TH.rawScale = s
  if s < TH.SCALE_MIN then s = TH.SCALE_MIN end
  if s == TH.scale then return s end
  for k, base in pairs(SCALE_BASE) do
    TH[k] = scaleValue(base, s)
  end
  TH.scale = s
  return s
end

return TH
