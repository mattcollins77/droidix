-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local TH = require "theme"
local CP = require "components"
-- Task 2 (arcade visual system): read independently, same pattern as
-- TH/CP above, purely for the C.COLOR_NAMES <-> pal.faces drift-check below
-- (commands.lua deliberately duplicates the five face names rather than
-- requiring this ETHOS-lcdLike-dependent module -- see its own comment).
local C = require "commands"

-- FONT_* stubs as distinct sentinel strings (not real ETHOS constants) so the
-- draw-call smoke test below can tell FONT_M apart from an unset global. All
-- five names below are real 26.1.0-RC6 constants (see components.lua's
-- header comment, citing docs/luadoc-26.1.0-rc6/namespacebase.html:78-102).
FONT_S, FONT_M, FONT_L, FONT_L_BOLD, FONT_XS = "FONT_S", "FONT_M", "FONT_L", "FONT_L_BOLD", "FONT_XS"
-- Note: FONT_M_BOLD (Task 1: also drawn by CP.drawButton's TH.BTN_FONTS
-- middle entry and CP.drawStatusStrip's page-name/DRIVE-SAFE-chip text) is
-- DELIBERATELY left unassigned here, same as before Task 1 -- the CP.fitText
-- coverage far below relies on it being a real 26.1.0-RC6 font name that
-- nonetheless resolves to a natural nil global in THIS file, to exercise
-- fitText's "skip a missing global" path. Every draw helper reading it
-- tolerates a nil font() argument fine (the stub lcdLike.font() below never
-- validates its argument), so no test here depends on it having a value.

-- Theme constants sane
t.eq(TH.SCREEN_W, 800, "screen width")
t.eq(TH.SCREEN_H, 480, "screen height")
t.ok(TH.MIN_TOUCH >= 60, "touch minimum respected")
t.ok(type(TH.BOOT_TITLE_DY) == "number", "boot title offset present")
t.ok(type(TH.BOOT_STATUS_DY) == "number", "boot status offset present")
t.ok(type(TH.DEBUG_X) == "number" and type(TH.DEBUG_DY) == "number", "debug overlay offsets present")

-- Palette builds from a stub lcd
local stubLcd = {
  themeColor = function(_) return 111 end,
  RGB = function(r, g, b) return r * 65536 + g * 256 + b end,
}
local pal = TH.palette(stubLcd)
t.ok(pal.bg ~= nil and pal.text ~= nil and pal.accent ~= nil, "palette keys present")

-- Astromech fixed palette (spec: widget-permodel-astromech §3)
local pal2 = TH.palette({ RGB = function(r, g, b) return r * 65536 + g * 256 + b end })
t.eq(pal2.bg, 0x1A1D21, "hull")
t.eq(pal2.card, 0x2A2F35, "panel")
t.eq(pal2.cardPressed, 0x3D444C, "panelHi")
t.eq(pal2.text, 0xE8ECEF, "white")
t.eq(pal2.textDim, 0x8E99A3, "steel")
t.eq(pal2.accent, 0xE8842A, "caution")
t.eq(pal2.warn, pal2.accent, "warn is caution")
t.eq(pal2.crit, 0xD9463C, "alert")
t.eq(pal2.ok, 0x4CAF6E, "ok green")
t.eq(pal2.blue, 0x2E67C8, "astro blue")
t.eq(pal2.accentText, pal2.bg, "hull text on orange")
-- Task 1 (arcade visual system): two new fixed tones neither role-derived
-- (tools/mockup.py's BEZEL constant and draw_redesign's rail fill literal).
t.eq(pal2.bezel, 0x101316, "arcade bezel (drawButton's outer ring)")
t.eq(pal2.rail, 0x202429, "tab rail background")
for _, k in ipairs({ "EDGE_BAR_W", "SEG_COUNT", "RIVET_R", "TAB_BLOCK_W",
                     "CHIP_W", "CHIP_H", "BOOT_SEG_W", "TICK_STEP_PCT" }) do
  t.ok(type(TH[k]) == "number", "theme constant " .. k)
end
t.eq(TH.SEG_COUNT, 8, "battery segment count is 8 (Task 1: was 10)")

-- Task 1 (arcade visual system): arcade button/strip/rail dimension
-- constants all present and numeric. Superseded v2-era constants (
-- BEVEL_TOP_H/BOT_H, SEND_DOT_R, ICON_STACK_MIN, EDGE_BAR_W, LATCH_EDGE_H)
-- are deliberately NOT pinned here any more -- kept defined in theme.lua
-- (same "legacy, not deleted" convention as TH.NOTCH) but no longer
-- load-bearing for the current draw helpers, so no longer worth a
-- regression pin.
for _, k in ipairs({ "RAIL_H", "GEAR_SIZE", "ICON_PAD", "ICON_SIZE",
                     "BEZEL_RADIUS", "FACE_RADIUS", "BEZEL_INSET",
                     "GLOSS_FRAC", "GLOSS_INSET", "GLOSS_TOP",
                     "SEAT_LINE_H", "SEAT_LINE_INSET", "SEAT_LINE_BOTTOM",
                     "SEND_DOT", "BTN_ICON_Y_OFFSET", "BTN_LABEL_BOTTOM",
                     "STRIP_BASELINE_H", "STRIP_BATT_X", "STRIP_BATT_Y",
                     "STRIP_BATT_ROW_H", "STRIP_BATT_ROW_CY", "STRIP_SEG_X",
                     "STRIP_SEG_W", "STRIP_SEG_H", "STRIP_VOLT_GAP",
                     "STRIP_TITLE_DY", "STRIP_POS_DY", "STRIP_CHIP_MARGIN",
                     "STRIP_TELEM_GAP", "RAIL_TEXT_DY", "RAIL_SEP_INSET",
                     "TAB_INDICATOR_H", "BATT_EMPTY_V" }) do
  t.ok(type(TH[k]) == "number", "theme constant " .. k)
end

-- v3 (2026-08-04-droidix-v3-header): shallow-header dimension constants --
-- gloss cap, the shared icon-size rule, the 4-bar signal indicator, the
-- fixed-width gear slot, and the centered icon+label group -- all present
-- and numeric.
for _, k in ipairs({ "GLOSS_MAX_H", "ICON_LARGE_MIN", "ICON_SIZE_LARGE",
                     "SIGNAL_BARS", "SIGNAL_BAR_W", "SIGNAL_BAR_STEP",
                     "SIGNAL_BAR_MIN_H", "SIGNAL_BAR_GROWTH", "SIGNAL_BASELINE_DY",
                     "STRIP_SIGNAL_X", "GEAR_SLOT_W",
                     "BTN_GROUP_GAP", "BTN_GROUP_LABEL_H", "BTN_GROUP_LABEL_CY" }) do
  t.ok(type(TH[k]) == "number", "v3 theme constant " .. k)
end
-- The strip is deliberately shallow (it was 56px before v3), but not so
-- shallow it reads as a sliver -- raised to 40 in 2026-08-05's polish pass.
-- Asserted as a RANGE: the exact number is a design dial, while "clearly
-- shorter than the old header, tall enough for two stacked text rows" is
-- the property that must hold.
t.ok(TH.STRIP_H >= 34 and TH.STRIP_H <= 48,
  "status strip stays shallow but readable (got " .. TH.STRIP_H .. ")")
t.eq(TH.SIGNAL_BARS, 4, "v3 signal indicator: 4 bars")
t.eq(TH.CHIP_W, 66, "v3 compact chip width is 66 (was 74)")
t.eq(TH.CHIP_H, 20, "v3 compact chip height is 20 (was 24)")
t.ok(TH.RAIL_H < TH.TABBAR_H, "v2 rail is thinner than the old tab bar it replaces")
-- fix-wave finding 2 (Important): BATT_EMPTY_V must sit strictly below
-- BATT_FULL_V (the gauge-fill law below divides by their difference) and
-- match the approved mockup's own literal (tools/mockup.py: `(v - 10.5) /
-- (12.6 - 10.5)`).
t.eq(TH.BATT_EMPTY_V, 10.5, "BATT_EMPTY_V matches the approved mockup's LiPo-empty floor")
t.ok(TH.BATT_EMPTY_V < TH.BATT_FULL_V, "BATT_EMPTY_V sits below BATT_FULL_V")

-- Task 1: pal.faces -- five named color faces (config `color` field, Task
-- 2), each precomputed { face, text, gloss, pressed, dim, dimText }.
-- Cross-checked against an INDEPENDENT reference lighten/darken
-- implementation here (mirroring tools/mockup.py's own, and Global
-- Constraints' factors) rather than hardcoded pre-baked hex, so this
-- actually pins the FORMULA, not just today's output.
do
  local function refLighten(r, g, b, f)
    return math.min(255, math.floor(r + (255 - r) * f)),
           math.min(255, math.floor(g + (255 - g) * f)),
           math.min(255, math.floor(b + (255 - b) * f))
  end
  local function refDarken(r, g, b, f)
    return math.floor(r * (1 - f)), math.floor(g * (1 - f)), math.floor(b * (1 - f))
  end
  local function rgb(r, g, b) return r * 65536 + g * 256 + b end

  local defs = {
    orange = { 0xE8, 0x84, 0x2A, true },
    green  = { 0x4C, 0xAF, 0x6E, true },
    blue   = { 0x2E, 0x67, 0xC8, false },
    red    = { 0xD9, 0x46, 0x3C, false },
    steel  = { 0x3D, 0x44, 0x4C, false },
  }
  for name, def in pairs(defs) do
    local r, g, b, textIsHull = def[1], def[2], def[3], def[4]
    local face = pal2.faces[name]
    t.ok(face ~= nil, "pal.faces has an entry for '" .. name .. "'")
    t.eq(face.face, rgb(r, g, b), name .. " face color matches its raw rgb literal")
    t.eq(face.text, textIsHull and pal2.bg or pal2.text,
      name .. " text color: bright faces get hull-dark, blue/red/steel get white")
    t.eq(face.dimText, rgb(0xC8, 0xCE, 0xD4), name .. " dimText is the fixed #C8CED4")

    local isBright = (r + g + b) > TH.FACE_BRIGHT_SUM
    local glossF = isBright and TH.GLOSS_BRIGHT_F or TH.GLOSS_DARK_F
    local gr, gg, gb = refLighten(r, g, b, glossF)
    t.eq(face.gloss, rgb(gr, gg, gb), name .. " gloss tone matches lighten(face, bright?0.14:0.06)")

    local pr, pg, pb = refLighten(r, g, b, TH.FACE_PRESSED_F)
    t.eq(face.pressed, rgb(pr, pg, pb), name .. " pressed tone matches lighten(face, 0.12)")

    local dr, dg, db = refDarken(r, g, b, TH.FACE_DIM_F)
    t.eq(face.dim, rgb(dr, dg, db), name .. " dim tone matches darken(face, 0.45)")

    -- fix-wave finding 1 (Important): face.glossDim recomputes the
    -- bright/dark bucket from the DIMMED rgb sum (mirroring mockup.py's
    -- per-frame `is_bright = sum(body) > 340` against the post-dim body,
    -- not the base face) and lightens the DIMMED tuple by that bucket's
    -- factor -- pinned the same independently-reimplemented way as
    -- gloss/pressed/dim above, so this actually pins the FORMULA.
    local isBrightDim = (dr + dg + db) > TH.FACE_BRIGHT_SUM
    local glossDimF = isBrightDim and TH.GLOSS_BRIGHT_F or TH.GLOSS_DARK_F
    local gdr, gdg, gdb = refLighten(dr, dg, db, glossDimF)
    t.eq(face.glossDim, rgb(gdr, gdg, gdb),
      name .. " glossDim tone matches lighten(darken(face,0.45), dimBright?0.14:0.06)")
  end
  -- Sanity-pin the brightness split itself (Global Constraints: "sum(face)
  -- > 340 = bright"), so a future palette-literal edit that silently flips
  -- a face's bright/dark gloss bucket gets caught here, not just downstream.
  t.ok((0xE8 + 0x84 + 0x2A) > TH.FACE_BRIGHT_SUM, "orange sums bright")
  t.ok((0x4C + 0xAF + 0x6E) > TH.FACE_BRIGHT_SUM, "green sums bright")
  t.ok((0x2E + 0x67 + 0xC8) > TH.FACE_BRIGHT_SUM, "blue sums bright")
  t.ok((0xD9 + 0x46 + 0x3C) > TH.FACE_BRIGHT_SUM, "red sums bright")
  t.ok((0x3D + 0x44 + 0x4C) <= TH.FACE_BRIGHT_SUM, "steel sums dark")
end

-- Task 2 (arcade visual system): cross-check commands.lua's M.COLOR_NAMES
-- (the config `color` field's validation set) against TH.palette()'s
-- ACTUAL pal.faces keys, to prevent drift between the two independently
-- duplicated five-name lists (same "prevent drift" pattern test_pages.lua
-- uses for PG.KIND vs. C.KIND).
do
  local colorCount = 0
  for name in pairs(C.COLOR_NAMES) do
    colorCount = colorCount + 1
    t.ok(pal2.faces[name] ~= nil, "M.COLOR_NAMES entry '" .. name .. "' has a matching pal.faces entry")
  end
  local faceCount = 0
  for name in pairs(pal2.faces) do
    faceCount = faceCount + 1
    t.ok(C.COLOR_NAMES[name], "pal.faces entry '" .. name .. "' has a matching M.COLOR_NAMES entry")
  end
  t.eq(colorCount, 5, "M.COLOR_NAMES has exactly 5 entries")
  t.eq(faceCount, 5, "pal.faces has exactly 5 entries")
end

-- Grid layout: 3x4 in the content area, all cells >= MIN_TOUCH
local area = CP.contentArea(TH)
t.eq(area.y, TH.STRIP_H, "content starts under strip")
t.eq(area.h, TH.SCREEN_H - TH.STRIP_H - TH.TABBAR_H, "content height")

-- contentArea with a real (smaller) window: ETHOS system tools get less
-- than the physical panel (title bar); layout must follow getWindowSize.
local winArea = CP.contentArea(TH, 784, 426)
t.eq(winArea.w, 784, "content width from real window")
t.eq(winArea.h, 426 - TH.STRIP_H - TH.TABBAR_H, "content height from real window")
t.eq(winArea.y, TH.STRIP_H, "strip offset unchanged with window dims")
local rects = CP.layoutGrid(4, 3, area, TH.GUTTER)
t.eq(#rects, 12, "4x3 = 12 cells")
for i, r in ipairs(rects) do
  t.ok(r.w >= TH.MIN_TOUCH and r.h >= TH.MIN_TOUCH, "cell " .. i .. " touchable")
  t.ok(r.x >= area.x and r.x + r.w <= area.x + area.w + 1, "cell " .. i .. " inside area x")
  t.ok(r.y >= area.y and r.y + r.h <= area.y + area.h + 1, "cell " .. i .. " inside area y")
end
-- Row-major ordering: cell 5 is row 2 col 1
t.ok(rects[5].y > rects[4].y, "row-major wrap")
t.eq(rects[5].x, rects[1].x, "row 2 starts at col 1 x")

-- Hit-testing
local regions = { { x = 0, y = 0, w = 100, h = 50, id = "a" }, { x = 100, y = 0, w = 100, h = 50, id = "b" } }
t.eq(CP.hitTest(regions, 50, 25).id, "a", "hit inside first")
t.eq(CP.hitTest(regions, 150, 25).id, "b", "hit inside second")
t.eq(CP.hitTest(regions, 100, 25).id, "b", "boundary belongs to next (x >= r.x)")
t.ok(CP.hitTest(regions, 50, 90) == nil, "miss returns nil")

-- Draw-call regression guard (Task 11 findings, extended Task 2 for the
-- astromech redesign, extended Task 3 for visual v2, extended again Task 1
-- for the arcade visual system): none of the draw helpers below happen to
-- use FONT_M (they use FONT_L_BOLD/FONT_M_BOLD/FONT_S/FONT_XS — all
-- verified 26.1.0 names, see components.lua's header), so this pins that
-- choice rather than asserting FONT_M itself is invalid (it isn't, on 26.1
-- — Task 1). lcd.drawFilledRectangle's documented signature is (x, y, w, h)
-- — no 5th radius argument. drawFilledCircle is exercised via
-- CP.fillRoundedRect's corner composition (CP.drawButton's bezel/face —
-- Task 1). drawRectangle (hollow) is deliberately asserted UNUSED below —
-- the arcade redesign eliminated every hollow-rect draw call the
-- astromech/v2 redesigns used to make (drawSegGauge's missing-state outline
-- was already filled-only since Task 3; the status strip's SAFE chip is now
-- ALWAYS filled too, see the dedicated chip block below) -- a stronger,
-- more specific pin than the old ">0" check it replaces. Exercise every
-- draw helper against a recording lcdLike stub and assert neither
-- regresses.
local fontCalls, rectArgCounts, outlineCalls, circleCalls = {}, {}, {}, {}
local drawLcd = {
  color = function(_) end,
  font = function(f) fontCalls[#fontCalls + 1] = f end,
  drawFilledRectangle = function(...) rectArgCounts[#rectArgCounts + 1] = select("#", ...) end,
  drawRectangle = function(...) outlineCalls[#outlineCalls + 1] = select("#", ...) end,
  drawFilledCircle = function(...) circleCalls[#circleCalls + 1] = select("#", ...) end,
  -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
  -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
  -- wherever a block only cares about other calls.
  drawFilledTriangle = function(_, _, _, _, _, _) end,
  drawLine = function(_, _, _, _) end,
  drawCircle = function(...) end,
  drawMask = function(...) end,
  drawText = function(_, _, _, _) end,
  getTextSize = function(s) return #s * 6, 12 end,
}
CP.drawButton(drawLcd, TH, pal, { x = 0, y = 0, w = 100, h = 60 }, { label = "X", faceName = "blue", latched = true })
CP.drawSliderTrack(drawLcd, TH, pal, { x = 0, y = 0, w = 100, h = 60 }, { eyebrow = "Y", percent = 50 })
CP.drawSegGauge(drawLcd, TH, pal, { x = 0, y = 0, w = 100, h = 20 }, { fraction = 0.5, state = "ok" })
-- CP.drawTabRail call REMOVED (Task 2b, spec §5b): the function itself is
-- deleted -- see the dedicated "CP.drawTabRail retired" regression test
-- further down, which asserts it no longer exists at all.
-- batt1/batt2/batt1V/batt2V nil (missing): exercises drawSegGauge's missing
-- -> filled pal.card path plus the "--" fallback text, and drawStatusStrip's
-- own (always-filled) SAFE chip path (status.driveOn falsy/nil).
CP.drawStatusStrip(drawLcd, TH, pal, { x = 0, y = 0, w = 800, h = 56 }, {})

t.ok(#fontCalls > 0, "draw helpers made at least one font() call")
for _, f in ipairs(fontCalls) do
  t.ok(f ~= FONT_M, "no draw call uses FONT_M (valid on 26.1, just not chosen by these helpers)")
end
t.ok(#rectArgCounts > 0, "draw helpers made at least one drawFilledRectangle() call")
for _, n in ipairs(rectArgCounts) do
  t.eq(n, 4, "drawFilledRectangle called with the documented 4-arg signature (no radius)")
end
t.eq(#outlineCalls, 0, "the arcade redesign draws ZERO hollow-outline (drawRectangle) rects anywhere")
-- 2026-08-05 (chamfered buttons): buttons no longer round their corners
-- with filled circles -- the hull-plate shape is rectangles + triangles, so
-- these helpers legitimately make ZERO circle calls now. Circles remain in
-- the codebase for genuinely round chrome (page dots, rivets), which this
-- block doesn't exercise; CP.fillRoundedRect keeps its own direct coverage
-- below for the "round" style th.BTN_STYLE can still select.
t.eq(#circleCalls, 0,
  "chamfered buttons draw no filled circles (corners are triangles, not quarter-discs)")

-- Task 1 (arcade visual system): CP.fillRoundedRect's own compositing
-- contract (spec: "4 drawFilledCircle + 2 drawFilledRectangle composition;
-- clamps r to <= min(w,h)//2"), tested directly and in isolation from
-- CP.drawButton (which is the only current caller, but this helper is
-- itself the reusable unit).
do
  local function callsFor(x, y, w, h, r, color)
    local rects, circles, curColor = {}, {}, nil
    local stub = {
      color = function(c) curColor = c end,
      drawFilledRectangle = function(rx, ry, rw, rh) rects[#rects + 1] = { x = rx, y = ry, w = rw, h = rh, color = curColor } end,
      drawFilledCircle = function(cx, cy, cr) circles[#circles + 1] = { x = cx, y = cy, r = cr, color = curColor } end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
    }
    CP.fillRoundedRect(stub, x, y, w, h, r, color)
    return rects, circles
  end

  local rects, circles = callsFor(10, 20, 100, 60, 9, pal.accent)
  t.eq(#rects, 2, "fillRoundedRect draws exactly 2 filled rects")
  t.eq(#circles, 4, "fillRoundedRect draws exactly 4 filled circles")
  for _, r in ipairs(rects) do
    t.eq(r.color, pal.accent, "each rect draws in the requested color")
  end
  -- 2026-08-05 corner fix: drawFilledRectangle's w/h are EXCLUSIVE, so the
  -- right/bottom corner circles centre on the LAST covered pixel
  -- (x+w-1-r / y+h-1-r), not x+w-r / y+h-r. The old centres (101, 71) put
  -- two corners a pixel proud of the other two -- visible as lopsided
  -- corners on the radio, which is what prompted the button restyle.
  local cornersWant = { { 19, 29 }, { 100, 29 }, { 19, 70 }, { 100, 70 } }
  for _, want in ipairs(cornersWant) do
    local found = nil
    for _, c in ipairs(circles) do
      if c.x == want[1] and c.y == want[2] then found = c end
    end
    t.ok(found ~= nil, "fillRoundedRect draws a corner circle centered at (" .. want[1] .. "," .. want[2] .. ")")
    t.eq(found.r, 9, "corner circle uses the requested (unclamped) radius")
    t.eq(found.color, pal.accent, "corner circle draws in the requested color")
  end

  -- Radius clamp: a requested radius larger than min(w,h)//2 is clamped,
  -- but the SAME 2-rect/4-circle call sequence still fires (no special-case
  -- early return for a degenerate/clamped radius).
  local clampedRects, clampedCircles = callsFor(0, 0, 20, 10, 100, pal.accent)
  t.eq(#clampedRects, 2, "clamped radius: still exactly 2 rects")
  t.eq(#clampedCircles, 4, "clamped radius: still exactly 4 circles")
  for _, c in ipairs(clampedCircles) do
    t.eq(c.r, 5, "radius clamped to min(w,h)//2 (min(20,10)//2=5) when the requested radius (100) exceeds it")
  end
end

-- Task 1 (arcade visual system): CP.drawButton's face selection (spec:
-- "faceName->face color, pressed->pressedTone, latched-false->dim") and the
-- gloss band / seat line / sending-square geometry. Records every
-- drawFilledRectangle/drawFilledCircle/drawText call WITH the color()
-- active at the time (established idiom, this file), plus getTextSize so
-- fontName resolves and the label actually draws.
do
  local function drawCallsFor(rect, opts)
    local rects, circles, texts, curColor = {}, {}, {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor } end,
      drawFilledCircle = function(x, y, r) circles[#circles + 1] = { x = x, y = y, r = r, color = curColor } end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(x, y, s, flags) texts[#texts + 1] = { x = x, y = y, s = s, flags = flags, color = curColor } end,
      drawMask = function(_, _, _) end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawButton(stub, TH, pal, rect, opts)
    return rects, circles, texts
  end
  local function findRect(rects, w, h)
    for _, r in ipairs(rects) do
      if r.w == w and r.h == h then return r end
    end
    return nil
  end

  local RECT = { x = 0, y = 0, w = 100, h = 60 }
  local fw, fh = RECT.w - 2 * TH.BEZEL_INSET, RECT.h - 2 * TH.BEZEL_INSET
  -- The face's own fillRoundedRect draws a Rect2 spanning its FULL height
  -- (fh) -- unique among every rect drawButton draws (the bezel's own
  -- Rect2 spans the full BUTTON height, rect.h, which differs from fh
  -- whenever BEZEL_INSET > 0) -- so (fw - 2*FACE_RADIUS, fh) reliably
  -- identifies the face fill's color regardless of draw order.
  -- 2026-08-05 (chamfered buttons): the face fill is now three rects -- a
  -- full-width middle band plus a chamfer-inset band top and bottom. The
  -- middle band (fw wide, fh - 2*FACE_CHAMFER tall) is the unambiguous
  -- identifier, exactly as the rounded style's (fw - 2*FACE_RADIUS, fh)
  -- rect was. Style-aware so this helper keeps working if BTN_STYLE flips
  -- back to "round".
  local function faceFillColor(rects)
    local r
    if TH.BTN_STYLE == "chamfer" then
      r = findRect(rects, fw, fh - 2 * TH.FACE_CHAMFER)
    else
      r = findRect(rects, fw - 2 * TH.FACE_RADIUS, fh)
    end
    return r and r.color
  end

  -- faceName omitted: falls back to pal.faces.steel (CALLER, e.g. main.lua
  -- Task 2, is responsible for resolving a real kind default; this is just
  -- the safety net so the function never errors on a nil lookup).
  local defRects = select(1, drawCallsFor(RECT, { label = "X" }))
  t.eq(faceFillColor(defRects), pal.faces.steel.face, "opts.faceName omitted falls back to pal.faces.steel")

  -- Named face, plain (opts.latched nil: not a latched-kind control).
  local blueRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "blue" }))
  t.eq(faceFillColor(blueRects), pal.faces.blue.face, "faceName='blue' fills the face with pal.faces.blue.face")

  -- Pressed.
  local pressedRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "orange", pressed = true }))
  t.eq(faceFillColor(pressedRects), pal.faces.orange.pressed, "pressed=true fills the face with pal.faces[name].pressed")

  -- Latched-false: dim face + dimText label.
  local dimRects, _, dimTexts = drawCallsFor(RECT, { label = "X", faceName = "green", latched = false })
  t.eq(faceFillColor(dimRects), pal.faces.green.dim, "latched=false fills the face with pal.faces[name].dim")
  t.eq(dimTexts[1].color, pal.faces.green.dimText, "latched=false draws the label in pal.faces[name].dimText")

  -- Latched-false overrides pressed (mockup.py's own compositing order:
  -- dim is computed AFTER, and unconditionally overwrites, the pressed
  -- tone).
  local dimPressedRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "green", pressed = true, latched = false }))
  t.eq(faceFillColor(dimPressedRects), pal.faces.green.dim, "latched=false overrides pressed=true (dim wins)")

  -- Latched-true: plain (non-dim) face, PLUS a white seat line near the
  -- face's own bottom.
  local seatRects, _, seatTexts = drawCallsFor(RECT, { label = "X", faceName = "red", latched = true })
  t.eq(faceFillColor(seatRects), pal.faces.red.face, "latched=true does NOT dim the face (plain face color)")
  t.eq(seatTexts[1].color, pal.faces.red.text, "latched=true draws the label in the face's normal text color")
  local seatLine = findRect(seatRects, fw - 2 * TH.SEAT_LINE_INSET, TH.SEAT_LINE_H)
  t.ok(seatLine ~= nil, "latched=true draws a SEAT_LINE_H-tall seat line inset SEAT_LINE_INSET each side")
  t.eq(seatLine.color, pal.text, "seat line is drawn in pal.text (white)")

  -- Latched-nil (not a latched-kind control at all): no seat line drawn.
  local plainRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "red" }))
  t.ok(findRect(plainRects, fw - 2 * TH.SEAT_LINE_INSET, TH.SEAT_LINE_H) == nil,
    "latched=nil draws NO seat line")

  -- Gloss band: a single flat rect, present on both a "bright" face
  -- (orange, per TH.FACE_BRIGHT_SUM) and a "dark" one (steel) -- Global
  -- Constraints: "gloss ... only where it fits", present on both here since
  -- RECT is comfortably large.
  -- 2026-08-05 (chamfered buttons): the sheen tucks under the lit top edge
  -- and insets past the corner cuts, and is capped much shorter than the
  -- arcade gloss band -- computed here the same way CP.drawButton does, so
  -- these assertions follow the shipped geometry rather than restating a
  -- literal that has to be hand-updated with every style tweak.
  local sheenInset = TH.BTN_STYLE == "chamfer" and (TH.FACE_CHAMFER + TH.SHEEN_INSET) or TH.GLOSS_INSET
  local sheenCap = TH.BTN_STYLE == "chamfer" and TH.SHEEN_MAX_H or TH.GLOSS_MAX_H
  local glossW = fw - 2 * sheenInset
  local glossH = math.min((fh * TH.GLOSS_FRAC) // 100, sheenCap)
  local brightGlossRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "orange" }))
  local brightGloss = findRect(brightGlossRects, glossW, glossH)
  t.ok(brightGloss ~= nil, "gloss band present on a bright face (orange)")
  t.eq(brightGloss.color, pal.faces.orange.gloss, "bright-face gloss band uses pal.faces.orange.gloss")
  local darkGlossRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "steel" }))
  local darkGloss = findRect(darkGlossRects, glossW, glossH)
  t.ok(darkGloss ~= nil, "gloss band present on a dark face (steel)")
  t.eq(darkGloss.color, pal.faces.steel.gloss, "dark-face gloss band uses pal.faces.steel.gloss")
  t.ok(pal.faces.orange.gloss ~= pal.faces.steel.gloss,
    "bright/dark gloss tones are computed from independently different factors (0.14 vs 0.06)")

  -- fix-wave finding 1 (Important): a latched-off (dim) button must draw
  -- the DIM-bucket gloss tone (pal.faces[name].glossDim), not the base
  -- pal.faces[name].gloss -- otherwise the gloss band reads full-brightness
  -- on a 45%-darkened face, contradicting the approved mockup (which
  -- computes its gloss band from the POST-dim body, not the base face).
  -- Reuses `dimRects` from the latched=false block above (same RECT, same
  -- faceName="green" -> same glossW/glossH as every other gloss check here).
  local dimGloss = findRect(dimRects, glossW, glossH)
  t.ok(dimGloss ~= nil, "gloss band present on a latched-off (dim) face too")
  t.eq(dimGloss.color, pal.faces.green.glossDim,
    "latched=false draws the DIM-bucket gloss tone (pal.faces.green.glossDim), not pal.faces.green.gloss")
  t.ok(pal.faces.green.glossDim ~= pal.faces.green.gloss,
    "sanity: green's glossDim differs from its normal gloss (proves the fix actually changes the drawn color)")

  -- Gloss band skipped entirely on a face too small to fit one ("only
  -- where it fits") -- a rect whose face area collapses glossH to 0.
  local tinyRect = { x = 0, y = 0, w = 2 * TH.BEZEL_INSET + 2, h = 2 * TH.BEZEL_INSET + 2 }
  local tinyRects = select(1, drawCallsFor(tinyRect, { label = "", faceName = "orange" }))
  local tinyGlossW = (tinyRect.w - 2 * TH.BEZEL_INSET) - 2 * TH.GLOSS_INSET
  t.ok(tinyGlossW <= 0, "sanity: the tiny rect's face is too narrow for any gloss inset to fit")
  for _, r in ipairs(tinyRects) do
    t.ok(r.color ~= pal.faces.orange.gloss, "no gloss rect drawn when the face is too small to fit one")
  end

  -- Sending indicator: a filled SQUARE (Task 1: replaces the old circular
  -- dot), TH.SEND_DOT on a side, top-right corner of the FACE, drawn only
  -- while opts.sending is true.
  local idleRects, idleCircles = drawCallsFor(RECT, { label = "X", sending = false })
  t.ok(findRect(idleRects, TH.SEND_DOT, TH.SEND_DOT) == nil, "no sending square drawn when idle")
  local sendRects = select(1, drawCallsFor(RECT, { label = "X", sending = true }))
  local sendSquare = findRect(sendRects, TH.SEND_DOT, TH.SEND_DOT)
  t.ok(sendSquare ~= nil, "drawButton draws a TH.SEND_DOT x TH.SEND_DOT filled square while sending")
  t.eq(sendSquare.color, pal.accent, "sending square is accent-colored")
  t.ok(sendSquare.x > RECT.w / 2, "sending square sits in the right half of the button (top-right placement)")
  t.ok(sendSquare.y < RECT.h / 2, "sending square sits in the top half of the button (top-right placement)")
end

-- Protocol v2 (Task 2, Global Constraints): CP.drawButton's opts.confirmed --
-- the ack-mask-vs-optimistic seat-line variant. Only meaningful alongside
-- latched=true; confirmed omitted/true draws the normal full-length
-- pal.text line (backward-compatible default -- every EXISTING caller in
-- this file that never passes opts.confirmed at all, e.g. the seatRects
-- block above, keeps rendering unchanged), confirmed=false draws the
-- dimmer/shorter pal.textDim variant instead.
do
  local function drawCallsFor(rect, opts)
    local rects, curColor = {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor } end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(_, _, _, _) end,
      drawMask = function(_, _, _) end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawButton(stub, TH, pal, rect, opts)
    return rects
  end
  local function findRect(rects, w, h)
    for _, r in ipairs(rects) do
      if r.w == w and r.h == h then return r end
    end
    return nil
  end

  local RECT = { x = 0, y = 0, w = 100, h = 60 }
  local fw = RECT.w - 2 * TH.BEZEL_INSET

  local confirmedRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "red", latched = true, confirmed = true }))
  local confirmedLine = findRect(confirmedRects, fw - 2 * TH.SEAT_LINE_INSET, TH.SEAT_LINE_H)
  t.ok(confirmedLine ~= nil, "confirmed=true draws the normal full-length seat line")
  t.eq(confirmedLine.color, pal.text, "confirmed=true seat line is pal.text (not dimmed)")

  local omittedRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "red", latched = true }))
  local omittedLine = findRect(omittedRects, fw - 2 * TH.SEAT_LINE_INSET, TH.SEAT_LINE_H)
  t.ok(omittedLine ~= nil, "opts.confirmed omitted (nil) draws the SAME normal full-length seat line as confirmed=true")
  t.eq(omittedLine.color, pal.text, "opts.confirmed omitted is pal.text, same as confirmed=true (backward-compatible default)")

  local unconfirmedRects = select(1, drawCallsFor(RECT, { label = "X", faceName = "red", latched = true, confirmed = false }))
  local unconfirmedLine = findRect(unconfirmedRects, fw - 2 * TH.SEAT_LINE_UNCONFIRMED_INSET, TH.SEAT_LINE_H)
  t.ok(unconfirmedLine ~= nil,
    "confirmed=false draws the SHORTER seat line (wider TH.SEAT_LINE_UNCONFIRMED_INSET)")
  t.eq(unconfirmedLine.color, pal.textDim, "confirmed=false seat line is DIMMER (pal.textDim)")
  t.ok(findRect(unconfirmedRects, fw - 2 * TH.SEAT_LINE_INSET, TH.SEAT_LINE_H) == nil,
    "confirmed=false does NOT also draw the normal-width seat line")
end

-- Addendum 3 (custom image buttons, 2026-08-04-droidix-protocol-v2, Task 2):
-- opts.image REPLACES bezel/face/gloss/label/icon entirely -- fitted via
-- drawBitmap at the BEZEL_INSET-narrowed rect -- with pressed/sending/
-- seat-line overlays drawn ON TOP, same colors/geometry as the normal path.
do
  local RECT = { x = 10, y = 20, w = 100, h = 60 }
  local fx, fy = RECT.x + TH.BEZEL_INSET, RECT.y + TH.BEZEL_INSET
  local fw, fh = RECT.w - 2 * TH.BEZEL_INSET, RECT.h - 2 * TH.BEZEL_INSET
  local sentinelBitmap = { stub = "img" }

  local function drawCallsFor(opts)
    local rects, bitmaps, curColor = {}, {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor } end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(_, _, _, _) end,
      drawMask = function(_, _, _) end,
      drawBitmap = function(x, y, bmp, w, h) bitmaps[#bitmaps + 1] = { x = x, y = y, bmp = bmp, w = w, h = h } end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawButton(stub, TH, pal, RECT, opts)
    return rects, bitmaps
  end
  local function findRect(rects, w, h)
    for _, r in ipairs(rects) do
      if r.w == w and r.h == h then return r end
    end
    return nil
  end

  local plainRects, plainBitmaps = drawCallsFor({ label = "X", faceName = "blue", image = sentinelBitmap })
  t.eq(#plainBitmaps, 1, "opts.image draws exactly one drawBitmap call")
  t.eq(plainBitmaps[1].bmp, sentinelBitmap, "drawBitmap is called with the caller's image handle")
  t.eq(plainBitmaps[1].x, fx, "the image is fitted at the BEZEL_INSET-narrowed x")
  t.eq(plainBitmaps[1].y, fy, "the image is fitted at the BEZEL_INSET-narrowed y")
  t.eq(plainBitmaps[1].w, fw, "the image is fitted to the narrowed face width")
  t.eq(plainBitmaps[1].h, fh, "the image is fitted to the narrowed face height")
  t.eq(#plainRects, 0, "no bezel/face/gloss rects are drawn at all when opts.image is set")

  -- Pressed: solid accent BORDER ring (not a lightened face body -- there is
  -- no face body).
  local pressedRects = select(1, drawCallsFor({ label = "X", image = sentinelBitmap, pressed = true }))
  local topBorder = findRect(pressedRects, fw, TH.IMAGE_PRESSED_BORDER_W)
  t.ok(topBorder ~= nil, "pressed=true draws a top border strip TH.IMAGE_PRESSED_BORDER_W tall")
  t.eq(topBorder.color, pal.accent, "the pressed border is pal.accent")
  local leftBorder = findRect(pressedRects, TH.IMAGE_PRESSED_BORDER_W, fh)
  t.ok(leftBorder ~= nil, "pressed=true also draws a left border strip TH.IMAGE_PRESSED_BORDER_W wide")

  -- Sending + seat-line overlays draw identically to the normal face path.
  local sendingRects = select(1, drawCallsFor({ label = "X", image = sentinelBitmap, sending = true }))
  local sendSquare = findRect(sendingRects, TH.SEND_DOT, TH.SEND_DOT)
  t.ok(sendSquare ~= nil, "sending=true still draws the send-dot square over an image face")
  t.eq(sendSquare.color, pal.accent, "the send-dot square over an image face is pal.accent, same as the normal path")

  local confirmedRects = select(1, drawCallsFor({ label = "X", image = sentinelBitmap, latched = true, confirmed = true }))
  local seatLine = findRect(confirmedRects, fw - 2 * TH.SEAT_LINE_INSET, TH.SEAT_LINE_H)
  t.ok(seatLine ~= nil, "latched=true still draws the confirmed seat line over an image face")
  t.eq(seatLine.color, pal.text, "the confirmed seat line over an image face is pal.text")

  local unconfirmedRects = select(1, drawCallsFor({ label = "X", image = sentinelBitmap, latched = true, confirmed = false }))
  local unconfirmedLine = findRect(unconfirmedRects, fw - 2 * TH.SEAT_LINE_UNCONFIRMED_INSET, TH.SEAT_LINE_H)
  t.ok(unconfirmedLine ~= nil, "confirmed=false over an image face draws the shorter/dimmer variant too")
  t.eq(unconfirmedLine.color, pal.textDim, "the unconfirmed seat line over an image face is pal.textDim")

  -- No image: falls back to the normal face-drawing path entirely (sanity,
  -- regression guard against the opts.image branch ever being taken when
  -- opts.image is nil/false).
  local noImageRects, noImageBitmaps = drawCallsFor({ label = "X", faceName = "blue" })
  t.eq(#noImageBitmaps, 0, "no drawBitmap call at all when opts.image is nil")
  t.ok(#noImageRects > 0, "the normal bezel/face rects still draw when opts.image is nil")
end

-- Addendum 2 (label marker elements, 2026-08-04-droidix-protocol-v2, Task
-- 2): CP.drawLabelMarker -- no background panel, a subtle underline rule,
-- optional color-name TEXT tint (default steel).
do
  local RECT = { x = 5, y = 5, w = 120, h = 40 }

  local function drawCallsFor(opts)
    local rects, texts, curColor = {}, {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor } end,
      drawText = function(x, y, s, flags) texts[#texts + 1] = { x = x, y = y, s = s, flags = flags, color = curColor } end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawLabelMarker(stub, TH, pal, RECT, opts)
    return rects, texts
  end

  local rects, texts = drawCallsFor({ label = "SECTION" })
  t.eq(#texts, 1, "drawLabelMarker draws exactly one text call")
  t.eq(texts[1].s, "SECTION", "drawLabelMarker draws the caller-supplied label text verbatim (no per-paint transform)")
  t.eq(texts[1].color, pal.faces.steel.face, "default (no colorName) tints the text with pal.faces.steel.face")
  -- No background panel: the ONLY filled rect drawn is the underline rule
  -- itself (a single call), never a face/bezel fill.
  t.eq(#rects, 1, "drawLabelMarker draws exactly one filled rect (the underline rule, no background panel)")
  local underline = rects[1]
  t.eq(underline.h, TH.LABEL_UNDERLINE_H, "the underline rule is TH.LABEL_UNDERLINE_H tall")
  t.eq(underline.w, RECT.w - 2 * TH.LABEL_UNDERLINE_INSET, "the underline rule is inset TH.LABEL_UNDERLINE_INSET each side")
  t.eq(underline.color, pal.cardPressed, "the underline rule is pal.cardPressed (a subtle, non-accent tone)")

  local coloredTexts = select(2, drawCallsFor({ label = "GO", colorName = "green" }))
  t.eq(coloredTexts[1].color, pal.faces.green.face,
    "colorName tints the TEXT with that face's raw color (not a contrasting on-background text tone)")

  -- Empty label: the underline rule still draws (same "opts.label defaults
  -- to ''" convention CP.drawButton itself uses -- an empty string still
  -- resolves a font via CP.fitText and reaches drawText, same as
  -- CP.drawButton's own label path; the empty string is simply invisible).
  local emptyRects, emptyTexts = drawCallsFor({ label = "" })
  t.eq(#emptyTexts, 1, "an empty label still reaches drawText once (with an empty string), same as CP.drawButton's own convention")
  t.eq(#emptyRects, 1, "the underline rule still draws even with an empty label")
end

-- Task 1 (arcade visual system): CP.drawButton's icon-over-label layout --
-- the ONLY icon layout in the arcade redesign (mockup.py's arcade_button
-- has no icon-left variant, and never hides the label for an icon the way
-- the astromech/v2 redesigns' "icon-only" fallback used to).
do
  local function drawWithIcon(rect, opts)
    local maskCalls, textCalls, curColor = {}, {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, _, _) end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawMask = function(x, y, mask) maskCalls[#maskCalls + 1] = { x = x, y = y, mask = mask, color = curColor } end,
      drawText = function(x, y, s, flags) textCalls[#textCalls + 1] = { x = x, y = y, s = s, flags = flags, color = curColor } end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawButton(stub, TH, pal, rect, opts)
    return maskCalls, textCalls
  end

  local sentinelMask = { stub = "icon-mask" }
  local rect = { x = 0, y = 0, w = 120, h = 90 }

  -- No iconMask: no drawMask call, label-only.
  local noIconMasks, noIconTexts = drawWithIcon(rect, { label = "X", faceName = "blue" })
  t.eq(#noIconMasks, 0, "drawButton draws no mask when opts.iconMask is nil")
  t.eq(#noIconTexts, 1, "drawButton still draws the label with no icon")
  t.eq(noIconTexts[1].color, pal.faces.blue.text, "label color matches the resolved face's text tone")

  -- iconMask provided: drawMask fires exactly once with the caller's exact
  -- object, tinted the same color as the label; the label ALSO still draws
  -- (never hidden), and sits BELOW the icon. v3 (2026-08-04-droidix-v3-header):
  -- icon and label are now ONE CENTERED GROUP on the face's own vertical
  -- middle (mockup.py: `cy = fy + fh // 2; gh = isz + 10 + 18`), not the
  -- pre-v3 "icon at a fixed upper third, label a fixed distance off the
  -- bottom" anchors -- see the dedicated group-math pin further below for
  -- the exact formula.
  local iconMasks, iconTexts = drawWithIcon(rect, { label = "GO", faceName = "blue", iconMask = sentinelMask })
  t.eq(#iconMasks, 1, "drawButton draws the icon mask exactly once when opts.iconMask is set")
  t.ok(iconMasks[1].mask == sentinelMask, "drawMask is called with the caller's exact iconMask object")
  t.eq(iconMasks[1].color, pal.faces.blue.text, "icon mask is tinted the same color as the label")
  t.eq(#iconTexts, 1, "the label is STILL drawn alongside the icon (never hidden)")
  t.ok(iconMasks[1].y < iconTexts[1].y, "icon draws above the label (icon-over-label, the only layout)")

  -- An empty label alongside an icon draws the icon without erroring (no
  -- "icon-only" special case needed any more -- CP.fitText on "" simply
  -- resolves a font with a zero-width label, drawText still fires; the
  -- arcade design never suppresses either draw based on the other).
  local emptyMasks, emptyTexts = drawWithIcon(rect, { label = "", faceName = "blue", iconMask = sentinelMask })
  t.eq(#emptyMasks, 1, "empty label + icon: icon mask still drawn once")

  -- opts.iconSize threads through to the icon's layout (bigger icon ->
  -- bigger offset from center) without needing to reproduce the exact
  -- pixel math -- just prove a different iconSize moves the drawn x.
  local small = select(1, drawWithIcon(rect, { label = "GO", faceName = "blue", iconMask = sentinelMask, iconSize = 16 }))
  local big = select(1, drawWithIcon(rect, { label = "GO", faceName = "blue", iconMask = sentinelMask, iconSize = 48 }))
  t.ok(small[1].x ~= big[1].x or small[1].y ~= big[1].y,
    "opts.iconSize actually affects the icon's drawn top-left position")

  -- v3 (2026-08-04-droidix-v3-header): pin the exact centered-group formula
  -- (mockup.py: `cy = fy + fh // 2; gh = isz + 10 + 18; icon(...,
  -- cy - gh // 2 + isz // 2, ...); ctext(..., cy + gh // 2 - 9, label, ...)`)
  -- against an INDEPENDENTLY computed reference, the same way every other
  -- ported-y-value block in this file pins its own formula.
  local isz = 32
  local iconGroupRects, iconGroupTexts = drawWithIcon(rect,
    { label = "GO", faceName = "blue", iconMask = sentinelMask, iconSize = isz })
  local fx, fy = rect.x + TH.BEZEL_INSET, rect.y + TH.BEZEL_INSET
  local fw, fh = rect.w - 2 * TH.BEZEL_INSET, rect.h - 2 * TH.BEZEL_INSET
  local faceCy = fy + fh // 2
  local groupH = isz + TH.BTN_GROUP_GAP + TH.BTN_GROUP_LABEL_H
  local groupTop = faceCy - groupH // 2
  local labelCy = faceCy + groupH // 2 - TH.BTN_GROUP_LABEL_CY
  local labelW, labelH = #"GO" * 6, 12  -- matches this file's getTextSize stub
  t.eq(iconGroupRects[1].x, fx + fw // 2 - isz // 2, "group math: icon x is horizontally centered on the face")
  t.eq(iconGroupRects[1].y, groupTop, "group math: icon top-left y is the group's own top (faceCy - groupH // 2)")
  t.eq(iconGroupTexts[1].x, fx + fw // 2 - labelW // 2, "group math: label x is horizontally centered on the face")
  t.eq(iconGroupTexts[1].y, labelCy - labelH // 2,
    "group math: label y is (group bottom - BTN_GROUP_LABEL_CY) - labelH // 2")
end

-- Task 1 fix (review Important, restores fix-wave finding 1c's pre-Task-1
-- clamp -- an already-reachable regression, not a hypothetical): drawing
-- the icon unconditionally whenever opts.iconMask was set (no fits-check)
-- meant a small button + a normally-sized icon would draw the mask
-- overflowing the face. main.lua's icon selection
-- (iconFilenameFor/iconSizeFor) never itself refuses a small rect, and
-- ui/grid.lua's G.validate permits 1x1 buttons, so at compact-gutter
-- minimums (TH.MIN_CELL_H=24) a default 32px icon mask overflows the face
-- by ~8px top AND bottom -- reproduced directly below with exactly that
-- height. CP.drawButton must skip the icon draw (and its layout
-- reservation, falling back to the plain label-only layout) whenever the
-- FACE interior can't contain iconSize + 2*ICON_PAD in BOTH dimensions.
do
  local function drawTiny(rect, opts)
    local maskCalls, textCalls = {}, {}
    local stub = {
      color = function(_) end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, _, _) end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawMask = function(x, y, mask) maskCalls[#maskCalls + 1] = { x = x, y = y, mask = mask } end,
      drawText = function(x, y, s, flags) textCalls[#textCalls + 1] = { x = x, y = y, s = s, flags = flags } end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawButton(stub, TH, pal, rect, opts)
    return maskCalls, textCalls
  end

  -- Reviewer's exact repro: a compact-gutter-minimum-height button
  -- (TH.MIN_CELL_H = 24) with the default (unspecified) iconSize, which
  -- falls back to th.ICON_SIZE (32) -- comfortably wide, but far too short.
  local reproMasks, reproTexts = drawTiny({ x = 0, y = 0, w = 120, h = TH.MIN_CELL_H },
    { label = "GO", iconMask = { stub = "icon" } })
  t.eq(#reproMasks, 0, "reviewer repro: MIN_CELL_H-tall button draws NO icon mask (would overflow the face)")
  t.eq(#reproTexts, 1, "reviewer repro: the label still draws, using the full label-only layout")

  -- Width too small (height comfortably clears the clamp).
  local narrowMasks, narrowTexts = drawTiny(
    { x = 0, y = 0, w = TH.ICON_SIZE + 2 * TH.ICON_PAD - 1 + 2 * TH.BEZEL_INSET, h = 100 },
    { label = "GO", iconMask = { stub = "icon" } })
  t.eq(#narrowMasks, 0, "drawButton draws NO icon mask when the face width can't contain iconSize + 2*ICON_PAD")
  t.eq(#narrowTexts, 1, "narrow-face fallback still draws the label")

  -- Height too small (width comfortably clears the clamp) -- same shape as
  -- the reviewer repro above but pinned at the exact clamp boundary.
  local shortMasks, shortTexts = drawTiny(
    { x = 0, y = 0, w = 100, h = TH.ICON_SIZE + 2 * TH.ICON_PAD - 1 + 2 * TH.BEZEL_INSET },
    { label = "GO", iconMask = { stub = "icon" } })
  t.eq(#shortMasks, 0, "drawButton draws NO icon mask when the face height can't contain iconSize + 2*ICON_PAD")
  t.eq(#shortTexts, 1, "short-face fallback still draws the label")

  -- Exactly AT the clamp threshold (both face dimensions ==
  -- iconSize + 2*ICON_PAD): the icon fits and IS drawn -- pins the boundary
  -- as inclusive (>=), not exclusive.
  local exactSide = TH.ICON_SIZE + 2 * TH.ICON_PAD + 2 * TH.BEZEL_INSET
  local exactMasks, exactTexts = drawTiny({ x = 0, y = 0, w = exactSide, h = exactSide },
    { label = "GO", iconMask = { stub = "icon" } })
  t.eq(#exactMasks, 1, "drawButton draws the icon mask when the face exactly meets the iconSize + 2*ICON_PAD clamp")
  t.eq(#exactTexts, 1, "at the clamp boundary, the label also still draws (icon-over-label, both together)")

  -- opts.iconSize threads into the clamp too, not just th.ICON_SIZE: a
  -- caller-specified LARGER size can push an otherwise-fitting rect back
  -- over the clamp.
  local bigIconMasks = select(1, drawTiny({ x = 0, y = 0, w = exactSide, h = exactSide },
    { label = "GO", iconMask = { stub = "icon" }, iconSize = TH.ICON_SIZE + 16 }))
  t.eq(#bigIconMasks, 0, "a caller-specified iconSize larger than th.ICON_SIZE is honored by the clamp too")

  -- Roomy rect, for symmetry with all the "doesn't fit" cases above: a
  -- generously-sized button draws the icon mask present, unchanged from
  -- the icon-over-label block above.
  local roomyMasks = select(1, drawTiny({ x = 0, y = 0, w = 200, h = 150 },
    { label = "GO", iconMask = { stub = "icon" } }))
  t.eq(#roomyMasks, 1, "a roomy button draws the icon mask (fits-check does not over-trigger)")
end

-- Protocol v2 (Task 2b, spec §5b): CP.drawTabRail is RETIRED -- DELETED
-- entirely (components.lua's own comment at the deletion site), not
-- legacy-kept-uncalled, since nothing in scripts/droidix/** calls it any
-- more (main.lua's own paint() call site is removed in the same task).
-- Regression guard: the whole dedicated draw-call test this function used
-- to have (rail background/top rule/all-titles/active-block/separators) is
-- gone WITH it, replaced below by the page-name-hotspot + statusItems-cap
-- coverage that actually exercises the header's new "where am I" surface.
t.ok(CP.drawTabRail == nil, "CP.drawTabRail no longer exists (deleted, not legacy-kept)")

-- Visual system v2 (Task 3): CP.drawGear -- gear icon mask tinted
-- textDim/accent (idle/active), primitive circle+teeth-dots fallback when
-- no mask is supplied. Signature: CP.drawGear(lcdLike, th, pal, rect,
-- gearMask, active) -- `active` is an extra trailing flag (beyond the
-- plan block's 5-name signature list) so a caller can tint the gear accent
-- while settings are open, per the plan's own interface prose ("accent
-- when opts/flag active"); Task 4 will pass state.settingsOpen here.
do
  local function gearCalls(gearMask, active)
    local maskCalls, circleCalls, filledCircleCalls = {}, {}, {}
    local curColor = nil
    local gearLcd = {
      color = function(c) curColor = c end,
      drawMask = function(x, y, mask) maskCalls[#maskCalls + 1] = { x = x, y = y, mask = mask, color = curColor } end,
      drawCircle = function(x, y, r) circleCalls[#circleCalls + 1] = { x = x, y = y, r = r, color = curColor } end,
      drawFilledCircle = function(x, y, r) filledCircleCalls[#filledCircleCalls + 1] = { x = x, y = y, r = r, color = curColor } end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
    }
    CP.drawGear(gearLcd, TH, pal, { x = 0, y = 0, w = TH.GEAR_SIZE + 8, h = TH.GEAR_SIZE + 8 }, gearMask, active)
    return maskCalls, circleCalls, filledCircleCalls
  end

  local sentinelGear = { stub = "gear-mask" }
  local maskCalls = gearCalls(sentinelGear, false)
  t.eq(#maskCalls, 1, "drawGear draws the gear mask exactly once when a mask is supplied")
  t.ok(maskCalls[1].mask == sentinelGear, "drawGear draws the caller's exact gearMask object")
  t.eq(maskCalls[1].color, pal.textDim, "idle (active=false/nil) gear mask is tinted pal.textDim")

  local activeMaskCalls = gearCalls(sentinelGear, true)
  t.eq(activeMaskCalls[1].color, pal.accent, "active=true gear mask is tinted pal.accent")

  local noMaskCalls, fallbackCircles, fallbackFilled = gearCalls(nil, false)
  t.eq(#noMaskCalls, 0, "drawGear draws no mask when gearMask is nil")
  t.ok(#fallbackCircles > 0, "drawGear falls back to a primitive hollow body circle when no mask is given")
  t.ok(#fallbackFilled > 0, "drawGear's primitive fallback includes filled tooth dots")
  t.eq(fallbackCircles[1].color, pal.textDim, "idle primitive fallback body circle is pal.textDim")
end

-- Astromech redesign (Task 2): drawSegGauge block count/color, and (Task 3,
-- visual v2, spec: "missing telemetry = dimmed track ... no hollow segment
-- outlines") the missing -> dim FILLED pal.card block path, which REPLACES
-- Task 2's original hollow-outline missing treatment.
do
  local function segGauge(opts)
    local filled, outline = {}, {}
    local curColor = nil
    local segLcd = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, w, h) filled[#filled + 1] = { w = w, h = h, color = curColor } end,
      drawRectangle = function(_, _, w, h) outline[#outline + 1] = { w = w, h = h, color = curColor } end,
      drawText = function(_, _, _, _) end,
    }
    -- TH.STRIP_SEG_W/STRIP_SEG_H (Task 1): the arcade status strip's real
    -- segment-strip geometry (101x13 -- see theme.lua's comment). The
    -- legacy TH.STRIP_GAUGE table is kept defined but unused by any current
    -- draw call (theme.lua's own comment), so exercising drawSegGauge here
    -- with the REAL production dimensions is what actually pins current
    -- behavior.
    CP.drawSegGauge(segLcd, TH, pal, { x = 0, y = 0, w = TH.STRIP_SEG_W, h = TH.STRIP_SEG_H }, opts)
    return filled, outline
  end

  local filled, outline = segGauge({ fraction = 0.5, state = "ok" })
  t.eq(#filled, TH.SEG_COUNT, "drawSegGauge draws exactly SEG_COUNT block rects")
  t.eq(#outline, 0, "no outline calls when not missing")
  local litOk = 0
  for _, r in ipairs(filled) do
    if r.color == pal.ok then litOk = litOk + 1 end
  end
  t.eq(litOk, math.floor(0.5 * TH.SEG_COUNT + 0.5), "fraction 0.5 lights round(0.5*SEG_COUNT) segments in pal.ok")

  local critFilled = segGauge({ fraction = 1.0, state = "critical" })
  local litCrit = 0
  for _, r in ipairs(critFilled) do
    if r.color == pal.crit then litCrit = litCrit + 1 end
  end
  t.eq(litCrit, TH.SEG_COUNT, "state=critical at full fraction lights all segments in pal.crit")

  -- Task 3: missing telemetry is a row of dim FILLED pal.card blocks, not
  -- hollow outlines -- state ("ok" here) is irrelevant once missing=true,
  -- since there's no real reading to color-code.
  local missFilled, missOutline = segGauge({ fraction = 0.5, state = "ok", missing = true })
  t.eq(#missFilled, TH.SEG_COUNT, "missing=true still draws SEG_COUNT FILLED block rects (dim, not hollow)")
  t.eq(#missOutline, 0, "missing=true draws ZERO outline/hollow rects (Task 3 removes the old hollow treatment)")
  for _, r in ipairs(missFilled) do
    t.eq(r.color, pal.card, "missing block fill is pal.card (dim, matching an unlit/empty segment)")
  end
end

-- Task 1 (arcade visual system): drawStatusStrip's DRIVE/SAFE chip is now
-- ALWAYS a FILLED rect in both states (mockup.py: `chip_col = CAUTION if
-- drive else PANEL_HI`, both filled) -- REPLACES the astromech/v2
-- redesigns' hollow-outline SAFE state (chip fill states, per the Task 1
-- test spec).
do
  local function stripChip(status)
    local filled, outline, texts = {}, {}, {}
    local curColor = nil
    local stripLcd = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, w, h) filled[#filled + 1] = { w = w, h = h, color = curColor } end,
      drawRectangle = function(_, _, w, h) outline[#outline + 1] = { w = w, h = h, color = curColor } end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(x, y, s, _) texts[#texts + 1] = { x = x, y = y, s = s, color = curColor } end,
      -- fix-wave finding 3 (Important): fixed 12px text height so the
      -- ctextV-corrected y below is an exact, easy-to-verify number.
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawStatusStrip(stripLcd, TH, pal, { x = 0, y = 0, w = 800, h = TH.STRIP_H }, status)
    return filled, outline, texts
  end
  local function findWH(list, w, h)
    for _, r in ipairs(list) do
      if r.w == w and r.h == h then return r end
    end
    return nil
  end
  local function findText(texts, s)
    for _, c in ipairs(texts) do
      if c.s == s then return c end
    end
    return nil
  end

  local onFilled, onOutline, onTexts = stripChip({ driveOn = true })
  local chipFillOn = findWH(onFilled, TH.CHIP_W, TH.CHIP_H)
  t.ok(chipFillOn ~= nil, "driveOn=true draws a CHIP_W x CHIP_H filled chip")
  t.eq(chipFillOn.color, pal.accent, "driveOn=true chip fill is pal.accent")
  t.eq(#onOutline, 0, "driveOn=true draws zero outline/hollow rects")
  local driveText = findText(onTexts, "DRIVE")
  t.ok(driveText ~= nil, "driveOn=true draws 'DRIVE' text")
  t.eq(driveText.color, pal.accentText, "'DRIVE' text draws in pal.accentText")
  -- v3 (2026-08-04-droidix-v3-header): the chip label's y is the STRIP's own
  -- content vertical center `cy` (mockup.py: `cy = (STRIP_H - 3) // 2`, then
  -- the chip label draws AT `cy` directly, no separate per-chip offset any
  -- more), ctextV-corrected by textH // 2 (12, from this stub's getTextSize
  -- above).
  -- 2026-08-05: a bottom strip puts the accent line along its TOP edge, so
  -- the content row centers over the panel BELOW that line (+BASELINE_H).
  local cy = (TH.STRIP_H - TH.STRIP_BASELINE_H) // 2
    + (TH.STRIP_AT_BOTTOM and TH.STRIP_BASELINE_H or 0)
  t.eq(driveText.y, cy - 12 // 2,
    "chip label y is ctextV-corrected: (strip content vertical center) - textH // 2")

  local offFilled, offOutline, offTexts = stripChip({ driveOn = false })
  local chipFillOff = findWH(offFilled, TH.CHIP_W, TH.CHIP_H)
  t.ok(chipFillOff ~= nil, "driveOn=false ALSO draws a CHIP_W x CHIP_H FILLED chip (not hollow any more)")
  t.eq(chipFillOff.color, pal.cardPressed, "driveOn=false chip fill is pal.cardPressed (PANEL_HI)")
  t.eq(#offOutline, 0, "driveOn=false draws zero outline/hollow rects")
  local safeText = findText(offTexts, "SAFE")
  t.ok(safeText ~= nil, "driveOn=false draws 'SAFE' text")
  t.eq(safeText.color, pal.textDim, "'SAFE' text draws in pal.textDim")
end

-- v3 (2026-08-04-droidix-v3-header): drawStatusStrip's ONLY remaining
-- MIDDLE-anchored ctextV text is the single battery cell's voltage readout
-- -- the page title, "n / m" position line, battCell eyebrow ("B1"/"B2"),
-- and RSSI/session telemetry line this used to also pin are all GONE (no
-- longer drawn at all -- pinned as explicit absences below, "equal-or-
-- stronger" than the old positive-only pin). The DRIVE/SAFE chip label's
-- own ctextV pin lives in the dedicated chip block above.
do
  local TEXT_H = 12
  local function centeredTexts(status)
    local texts = {}
    local curColor = nil
    local stripLcd = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, _, _) end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(x, y, s, flags) texts[#texts + 1] = { x = x, y = y, s = s, flags = flags, color = curColor } end,
      getTextSize = function(s) return #s * 6, TEXT_H end,
    }
    CP.drawStatusStrip(stripLcd, TH, pal, { x = 0, y = 0, w = 800, h = TH.STRIP_H }, status)
    return texts
  end
  local function findText(texts, s)
    for _, c in ipairs(texts) do
      if c.s == s then return c end
    end
    return nil
  end

  local texts = centeredTexts({
    batt1 = 12.4, batt1V = 12.4, batt1State = "ok",
    driveOn = true, signalLevel = 3,
  })
  -- 2026-08-05: a bottom strip puts the accent line along its TOP edge, so
  -- the content row centers over the panel BELOW that line (+BASELINE_H).
  local cy = (TH.STRIP_H - TH.STRIP_BASELINE_H) // 2
    + (TH.STRIP_AT_BOTTOM and TH.STRIP_BASELINE_H or 0)

  local voltText = findText(texts, "12.4V")
  t.ok(voltText ~= nil, "ctextV pin: battery voltage text drawn")
  t.eq(voltText.y, cy - TEXT_H // 2,
    "ctextV pin: battery voltage y is (strip content vertical center) - textH // 2")

  -- No page title, no "n / m" position line, no per-battery eyebrow label,
  -- and no RSSI/session telemetry line -- v3 drops all four (a slim strip
  -- with NO page title was one of the explicit user-reported requirements).
  t.ok(findText(texts, "SOUNDS") == nil, "v3 strip draws no page title")
  t.ok(findText(texts, "1 / 4") == nil, "v3 strip draws no 'n / m' position line")
  t.ok(findText(texts, "B1") == nil, "v3 strip draws no per-battery eyebrow label")
  for _, tx in ipairs(texts) do
    t.ok(not tx.s:find("RSSI"), "v3 strip draws no RSSI/session telemetry text")
  end
end

-- v3 (2026-08-04-droidix-v3-header): the 4-bar ascending signal indicator --
-- lit count from status.signalLevel (0..SIGNAL_BARS), unlit bars draw
-- pal.cardPressed (PANEL_HI, matching mockup.py's own unlit tone), lit bars
-- draw pal.ok. Bar geometry (width/step/min-height/growth) pinned against
-- an independently computed reference formula, same convention as every
-- other geometry pin in this file.
do
  local function signalBars(signalLevel)
    local rects = {}
    local curColor = nil
    local sigLcd = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor } end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(_, _, _, _) end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawStatusStrip(sigLcd, TH, pal, { x = 0, y = 0, w = 800, h = TH.STRIP_H }, { signalLevel = signalLevel })
    return rects
  end

  local function barRectsOf(rects)
    local bars = {}
    for _, r in ipairs(rects) do
      if r.w == TH.SIGNAL_BAR_W then bars[#bars + 1] = r end
    end
    table.sort(bars, function(a, b) return a.x < b.x end)
    return bars
  end

  -- nil signalLevel (no source acquired/configured): every bar unlit --
  -- nil-safety, "all fields absent -> sane render".
  local nilBars = barRectsOf(signalBars(nil))
  t.eq(#nilBars, TH.SIGNAL_BARS, "signal indicator always draws SIGNAL_BARS bars, even with no signalLevel")
  for _, b in ipairs(nilBars) do
    t.eq(b.color, pal.cardPressed, "nil signalLevel: every bar unlit (pal.cardPressed)")
  end

  local threeBars = barRectsOf(signalBars(3))
  t.eq(#threeBars, TH.SIGNAL_BARS, "signalLevel=3 still draws SIGNAL_BARS bars total")
  for i, b in ipairs(threeBars) do
    local expectLit = i <= 3
    t.eq(b.color, expectLit and pal.ok or pal.cardPressed,
      "signalLevel=3: bar " .. i .. " is " .. (expectLit and "lit (pal.ok)" or "unlit (pal.cardPressed)"))
    local expectH = TH.SIGNAL_BAR_MIN_H + (i - 1) * TH.SIGNAL_BAR_GROWTH
    t.eq(b.h, expectH, "signal bar " .. i .. " height matches MIN_H + (i-1)*GROWTH")
    if i > 1 then
      t.eq(b.x - threeBars[i - 1].x, TH.SIGNAL_BAR_STEP, "signal bars " .. (i - 1) .. "/" .. i .. " are SIGNAL_BAR_STEP apart")
    end
  end

  -- Out-of-range signalLevel is clamped, not left to draw garbage (nil-safe
  -- "sane render" extends to a caller-supplied out-of-band value too).
  local overBars = barRectsOf(signalBars(99))
  for _, b in ipairs(overBars) do
    t.eq(b.color, pal.ok, "signalLevel above SIGNAL_BARS clamps to fully lit, not an error")
  end
end

-- Protocol v2 (Task 2, spec §3): drawStatusStrip's error alert badge --
-- status.errorActive true/false/nil/absent, "near the signal bars".
do
  local function badgeCallsFor(status)
    local rects, curColor = {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor } end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(_, _, _, _) end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawStatusStrip(stub, TH, pal, { x = 0, y = 0, w = 800, h = TH.STRIP_H }, status)
    return rects
  end
  local function findRect(rects, w, h)
    for _, r in ipairs(rects) do
      if r.w == w and r.h == h then return r end
    end
    return nil
  end

  local idleBadge = findRect(badgeCallsFor({}), TH.ERROR_BADGE_SIZE, TH.ERROR_BADGE_SIZE)
  t.ok(idleBadge == nil, "no error badge drawn when status.errorActive is absent (nil-safe default)")

  local falseBadge = findRect(badgeCallsFor({ errorActive = false }), TH.ERROR_BADGE_SIZE, TH.ERROR_BADGE_SIZE)
  t.ok(falseBadge == nil, "no error badge drawn when status.errorActive is explicitly false")

  local activeRects = badgeCallsFor({ errorActive = true })
  local activeBadge = findRect(activeRects, TH.ERROR_BADGE_SIZE, TH.ERROR_BADGE_SIZE)
  t.ok(activeBadge ~= nil, "an ERROR_BADGE_SIZE square is drawn when status.errorActive is true")
  t.eq(activeBadge.color, pal.crit, "the error badge is pal.crit (alert red)")

  -- Fix-wave finding 9 (Trivial): status.errorDropout dims the badge
  -- (pal.cardPressed, the same steel "unlit" tone the signal bars use)
  -- instead of hiding it -- last-known errorActive keeps showing, just
  -- de-emphasized while the errorFlags source itself is nil/unresolving.
  local dropoutBadge = findRect(badgeCallsFor({ errorActive = true, errorDropout = true }),
    TH.ERROR_BADGE_SIZE, TH.ERROR_BADGE_SIZE)
  t.ok(dropoutBadge ~= nil, "the error badge still draws (not hidden) while errorDropout is true")
  t.eq(dropoutBadge.color, pal.cardPressed, "the error badge dims to pal.cardPressed while errorDropout is true")

  local confirmedBadge = findRect(badgeCallsFor({ errorActive = true, errorDropout = false }),
    TH.ERROR_BADGE_SIZE, TH.ERROR_BADGE_SIZE)
  t.eq(confirmedBadge.color, pal.crit, "the error badge is the full pal.crit alert color when errorDropout is explicitly false")

  -- "near the signal bars": sits strictly to the LEFT of the first signal
  -- bar (found by its own known width, same idiom the signal-bar block
  -- above uses).
  local firstBar = nil
  for _, r in ipairs(activeRects) do
    if r.w == TH.SIGNAL_BAR_W then
      if not firstBar or r.x < firstBar.x then firstBar = r end
    end
  end
  t.ok(firstBar ~= nil, "sanity: signal bars still draw alongside the badge")
  t.ok(activeBadge.x + activeBadge.w <= firstBar.x, "the error badge sits to the LEFT of the signal-bar cluster")
end

-- Protocol v2 (Task 2b, spec §5b): CP.pageNameRect -- the shared page-name
-- hotspot/draw geometry main.lua's rebuildHitRegions reuses verbatim so a
-- tap always lands exactly where the name is actually drawn.
do
  local rect = { x = 0, y = 0, w = 800, h = TH.STRIP_H }
  local r = CP.pageNameRect(TH, rect)
  t.eq(r.w, TH.PAGE_NAME_W, "pageNameRect width is the fixed TH.PAGE_NAME_W slot")
  t.eq(r.y, rect.y, "pageNameRect y matches the strip rect's own y")
  t.eq(r.h, rect.h, "pageNameRect h matches the strip rect's own h")
  t.ok(r.x > 0, "pageNameRect sits to the right of the battery/signal cluster, not at x=0")

  -- Offsetting the whole strip rect (e.g. a gear-narrowed header starting
  -- at a non-zero x) shifts the page-name slot by the same amount -- proves
  -- it's rect-relative, not a hardcoded absolute x.
  local shifted = CP.pageNameRect(TH, { x = 50, y = 0, w = 700, h = TH.STRIP_H })
  t.eq(shifted.x, r.x + 50, "pageNameRect is rect.x-relative")
end

-- Protocol v2 (Task 2b, spec §5b): drawStatusStrip actually draws the
-- current page name, at exactly the geometry CP.pageNameRect reports, and
-- caps statusItems cells to whatever width remains once the page name has
-- taken its own fixed slot ("page name wins").
do
  local function drawCallsFor(rect, status)
    local texts, curColor = {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, _, _) end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(x, y, s, flags) texts[#texts + 1] = { x = x, y = y, s = s, flags = flags, color = curColor } end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawStatusStrip(stub, TH, pal, rect, status)
    return texts
  end
  local function findText(texts, s)
    for _, tx in ipairs(texts) do
      if tx.s == s then return tx end
    end
    return nil
  end

  local stockRect = { x = 0, y = 0, w = 800, h = TH.STRIP_H }
  local pnRect = CP.pageNameRect(TH, stockRect)

  -- No page name configured (nil-safe): draws nothing extra.
  t.ok(findText(drawCallsFor(stockRect, {}), "EXTRAS") == nil,
    "no status.pageName at all draws no page-name text")

  local texts = drawCallsFor(stockRect, { pageName = "EXTRAS" })
  local nameCall = findText(texts, "EXTRAS")
  t.ok(nameCall ~= nil, "status.pageName draws its (already-uppercased) text verbatim")
  t.eq(nameCall.color, pal.text, "the page name draws in pal.text (full brightness, primary nav indicator)")
  t.eq(nameCall.x, pnRect.x + pnRect.w // 2, "the page name is horizontally centered in CP.pageNameRect's own slot")

  -- "Page name wins": even at a width where statusItems cells must cap down
  -- to 2, the page name itself is UNCHANGED -- still its full fixed slot,
  -- never shrunk or dropped.
  local threeItems = {
    { label = "TEMP", cachedText = "42", missing = false },
    { label = "HUM", cachedText = "55", missing = false },
    { label = "ALT", cachedText = "1200", missing = false },
  }
  -- Stock width (800, matches this file's own established statusItems test
  -- fixture width): all 3 configured cells still fit comfortably alongside
  -- the page name.
  local stockTexts = drawCallsFor(stockRect, { pageName = "EXTRAS", items = threeItems })
  t.ok(findText(stockTexts, "EXTRAS") ~= nil, "stock width: page name still draws")
  t.ok(findText(stockTexts, "TEMP") and findText(stockTexts, "HUM") and findText(stockTexts, "ALT"),
    "stock width (800): all 3 configured statusItems cells still fit alongside the page name")

  -- Narrow width: 3 configured cells no longer all fit -- caps down to 2
  -- (spec §5b: "page name wins and cells cap at 2"). The width is DERIVED
  -- from the same constants CP.drawStatusStrip lays out with, rather than
  -- hardcoded: the cell geometry has been retuned before (2026-08-05, when
  -- 44px cells made two labels read as one word) and a literal here goes
  -- stale silently, asserting the old layout instead of the rule.
  local function widthFittingCells(n)
    local probe = { x = 0, y = 0, w = 0, h = TH.STRIP_H }
    local pn = CP.pageNameRect(TH, probe)
    local itemsX = pn.x + pn.w + TH.STATUS_START_GAP
    local cellsW = n * TH.STATUS_CELL_W + (n - 1) * TH.STATUS_CELL_GAP
    return itemsX + cellsW + TH.STATUS_START_GAP + TH.CHIP_W + TH.STRIP_CHIP_MARGIN
  end
  local narrowRect = { x = 0, y = 0, w = widthFittingCells(2), h = TH.STRIP_H }
  local narrowTexts = drawCallsFor(narrowRect, { pageName = "EXTRAS", items = threeItems })
  t.ok(findText(narrowTexts, "EXTRAS") ~= nil, "narrow width: page name STILL draws in full (never dropped/shrunk)")
  t.ok(findText(narrowTexts, "TEMP") ~= nil, "narrow width: 1st statusItems cell still fits")
  t.ok(findText(narrowTexts, "HUM") ~= nil, "narrow width: 2nd statusItems cell still fits")
  t.ok(findText(narrowTexts, "ALT") == nil, "narrow width: 3rd statusItems cell is DROPPED (caps at 2, not overlapping the chip)")

  -- Very narrow width: even 0 cells fit, but the page name is still
  -- unaffected -- proves the cap floors at 0, never goes negative/errors.
  local tinyRect = { x = 0, y = 0, w = 400, h = TH.STRIP_H }
  local ok = pcall(drawCallsFor, tinyRect, { pageName = "EXTRAS", items = threeItems })
  t.ok(ok, "an extremely narrow width never crashes (cap clamps to 0, not negative)")
  local tinyTexts = drawCallsFor(tinyRect, { pageName = "EXTRAS", items = threeItems })
  t.ok(findText(tinyTexts, "EXTRAS") ~= nil, "extremely narrow width: page name still draws")
  t.ok(findText(tinyTexts, "TEMP") == nil, "extremely narrow width: no statusItems cells fit at all")
end

-- Addendum (configurable status readouts, Task 2, spec §3b): drawStatusStrip
-- renders up to status.items' label+value cells between the page-name slot
-- and the DRIVE/SAFE chip (Task 2b, spec §5b: the page name now sits ahead
-- of them -- see the dedicated page-name/cap-at-2 block above for that
-- interaction; this block's own coverage is unaffected by the reshuffle,
-- all at the same stock 800px width every case here already used).
do
  local function itemCallsFor(status)
    local texts, curColor = {}, nil
    local stub = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, _, _) end,
      drawFilledCircle = function(_, _, _) end,
      -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
      -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
      -- wherever a block only cares about other calls.
      drawFilledTriangle = function(_, _, _, _, _, _) end,
      drawLine = function(_, _, _, _) end,
      drawText = function(x, y, s, flags) texts[#texts + 1] = { x = x, y = y, s = s, flags = flags, color = curColor } end,
      getTextSize = function(s) return #s * 6, 12 end,
    }
    CP.drawStatusStrip(stub, TH, pal, { x = 0, y = 0, w = 800, h = TH.STRIP_H }, status)
    return texts
  end

  local noItemTexts = itemCallsFor({})
  local function hasText(texts, s)
    for _, t2 in ipairs(texts) do
      if t2.s == s then return true end
    end
    return false
  end
  t.ok(not hasText(noItemTexts, "TEMP"), "no status.items at all draws no item cells (nil-safe)")

  local oneItem = { { label = "TEMP", cachedText = "42C", missing = false } }
  local oneTexts = itemCallsFor({ items = oneItem })
  t.ok(hasText(oneTexts, "TEMP"), "a single status item draws its label")
  t.ok(hasText(oneTexts, "42C"), "a single status item draws its cached value text")

  -- Missing sensor: "--" value, dimmed (spec §3b).
  local missingItem = { { label = "TEMP", cachedText = "--", missing = true } }
  local missingTexts = itemCallsFor({ items = missingItem })
  local valueCall = nil
  for _, t2 in ipairs(missingTexts) do
    if t2.s == "--" then valueCall = t2 end
  end
  t.ok(valueCall ~= nil, "a missing-sensor item draws '--' as its value")
  t.eq(valueCall.color, pal.textDim, "a missing-sensor item's value is dimmed (pal.textDim)")

  -- A value with no `text` field at all falls back to "--" too (defensive,
  -- same nil-safe convention as every other status.* field).
  local noTextItem = { { label = "TEMP", missing = true } }  -- no cachedText field at all
  t.ok(hasText(itemCallsFor({ items = noTextItem }), "--"), "an item with no .cachedText at all still renders '--'")

  -- Three items: all three draw, distinct x positions (packed left-to-right).
  local threeItems = {
    { label = "TEMP", cachedText = "42", missing = false },
    { label = "HUM", cachedText = "55", missing = false },
    { label = "ALT", cachedText = "1200", missing = false },
  }
  local threeTexts = itemCallsFor({ items = threeItems })
  t.ok(hasText(threeTexts, "TEMP") and hasText(threeTexts, "HUM") and hasText(threeTexts, "ALT"),
    "three status items all draw their own label")
  t.ok(hasText(threeTexts, "42") and hasText(threeTexts, "55") and hasText(threeTexts, "1200"),
    "three status items all draw their own value")
end

-- Reused-rect regression guard (fix-wave finding 2c, still honored in v3):
-- drawStatusStrip must reuse its battery-gauge rect/opts tables across
-- calls instead of allocating fresh ones every paint. Temporarily wrap
-- CP.drawSegGauge (the astromech redesign's drawGauge replacement, Task 2)
-- to record the table identities (and values) it's called with, across two
-- separate drawStatusStrip calls. v3 (2026-08-04-droidix-v3-header): only
-- ONE battery gauge per call now (the strip's second battery cell is gone),
-- so each call captures exactly one rect/opts pair, not two.
do
  local capturedRects, capturedOpts = {}, {}
  local realDrawSegGauge = CP.drawSegGauge
  CP.drawSegGauge = function(_, _, _, rect, opts)
    capturedRects[#capturedRects + 1] = rect
    capturedOpts[#capturedOpts + 1] = opts
  end
  CP.drawStatusStrip(drawLcd, TH, pal, { x = 0, y = 0, w = 800, h = 56 },
    { batt1 = 11.0, batt1State = "ok" })
  -- 11.55V is deliberately the exact midpoint of the useful LiPo range
  -- (TH.BATT_EMPTY_V=10.5 .. TH.BATT_FULL_V=12.6), so the corrected
  -- fraction below (fix-wave finding 2) lands on an exact, easy-to-verify
  -- 0.5 -- the OLD `value/BATT_FULL_V` law would have given ~0.917 instead,
  -- so this also regression-guards against reverting to that law.
  CP.drawStatusStrip(drawLcd, TH, pal, { x = 0, y = 0, w = 800, h = 56 },
    { batt1 = 11.55, batt1State = "low" })
  CP.drawSegGauge = realDrawSegGauge

  t.eq(#capturedRects, 2, "two drawStatusStrip calls each draw exactly 1 battery gauge (v3: single battery)")
  t.ok(capturedRects[1] == capturedRects[2], "battery gauge rect table reused across paints (no reallocation)")
  t.ok(capturedOpts[1] == capturedOpts[2], "battery gauge opts table reused across paints (no reallocation)")
  t.near(capturedOpts[2].fraction, 0.5, 0.0001,
    "reused opts table reflects the latest call's values, via the corrected (v-EMPTY)/(FULL-EMPTY) gauge-fill law")
  t.eq(capturedOpts[2].state, "low", "reused opts table's state updated for the latest call, not stale")
end

-- fix-wave finding 2 (Important): the approved mockup's own two exemplar
-- values, end-to-end through CP.drawStatusStrip -- 12.4V
-- lights ~7/8 segments, 11.9V ~5/8 (tools/mockup.py's draw_redesign: `frac =
-- (v - 10.5) / (12.6 - 10.5)`; `lit = round(frac * 8)`), NOT ~8/8 for both,
-- which is what the old `value/BATT_FULL_V` law would have given.
do
  local function litCountFor(batt1V)
    local filled = {}
    local curColor = nil
    local segLcd = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, w, h) filled[#filled + 1] = { w = w, h = h, color = curColor } end,
      drawRectangle = function(_, _, _, _) end,
      drawText = function(_, _, _, _) end,
    }
    CP.drawStatusStrip(segLcd, TH, pal, { x = 0, y = 0, w = 800, h = TH.STRIP_H },
      { batt1 = batt1V, batt1State = "ok" })
    local lit = 0
    for _, r in ipairs(filled) do
      if r.h == TH.STRIP_SEG_H and r.color ~= pal.card then lit = lit + 1 end
    end
    return lit
  end

  t.eq(litCountFor(12.4), 7, "12.4V lights 7/8 segments (mockup exemplar), not ~8/8")
  t.eq(litCountFor(11.9), 5, "11.9V lights 5/8 segments (mockup exemplar), not ~8/8")
end

-- Astromech redesign (Task 2): eyebrow caption and value chip replace the
-- pre-redesign single inline label drawn on top of the fill (which is why
-- the old "accentText wiring" test above this comment used to live here —
-- the fill is no longer the surface text sits on, so that contrast concern
-- no longer applies; replaced per the plan's "update/replace any old ...
-- label assertions" instruction). The eyebrow text is passed
-- pre-uppercased by the caller (no per-paint string transform here); the
-- value chip's percent text is computed from opts.percent.
-- Visual system v2 (Task 3): CP.drawSlider is RENAMED to
-- CP.drawSliderTrack (spec: "slider rendered inside its grid rect ...
-- eyebrow + chip kept, geometry from rect") -- same behavior, exercised
-- here under its new name; CP.drawSlider used to be kept as a deprecated
-- alias purely because main.lua called it by the old name pre-Task-4. Task
-- 4 repointed main.lua at CP.drawSliderTrack directly and removed the
-- alias (components.lua no longer defines CP.drawSlider at all).
do
  local function calls_for(fn)
    local calls = {}
    local curColor = nil
    local slLcd = {
      color = function(c) curColor = c end,
      font = function(_) end,
      drawFilledRectangle = function(_, _, _, _) end,
      drawText = function(_, _, s, _) calls[#calls + 1] = { s = s, color = curColor } end,
    }
    fn(slLcd, TH, pal, { x = 0, y = 0, w = 100, h = 60 }, { eyebrow = "SPEED", percent = 40 })
    return calls
  end
  local function findText(calls, s)
    for _, c in ipairs(calls) do
      if c.s == s then return c end
    end
    return nil
  end

  local calls = calls_for(CP.drawSliderTrack)
  local eyebrow = findText(calls, "SPEED")
  t.ok(eyebrow ~= nil, "drawSliderTrack draws the caller-supplied eyebrow text verbatim (no per-paint case transform)")
  t.eq(eyebrow.color, pal.textDim, "eyebrow draws in pal.textDim")

  local value = findText(calls, "40%")
  t.ok(value ~= nil, "drawSliderTrack draws the value chip text")
  t.eq(value.color, pal.text, "value chip text draws in pal.text")
end

-- Missing battery telemetry renders "--" like the old RSSI text used to,
-- not an empty (0-fraction) gauge (fix-wave finding 8, spec: missing
-- telemetry -> "--"). The gauge itself still renders too, as SEG_COUNT dim
-- FILLED (drawFilledRectangle) blocks -- no hollow-outline treatment
-- anywhere, end-to-end through drawStatusStrip, not just at the
-- drawSegGauge unit level tested above. v3 (2026-08-04-droidix-v3-header):
-- only ONE battery cell renders now (batt1), so exactly one "--" and one
-- SEG_COUNT-block gauge, not two of each. Also proves status.batt1V being
-- ABSENT (main.lua threads it in wakeup(); this module must tolerate its
-- absence nil-safely) renders that text as "--".
do
  local textCalls, outlineCount, missFilledCount = {}, 0, 0
  local curColor = nil
  local textLcd = {
    color = function(c) curColor = c end,
    font = function(_) end,
    -- Filter to gauge-segment-height rects specifically (h ==
    -- STRIP_SEG_H, the real production segment-strip height) so this
    -- doesn't also count the strip's own background fill, the signal bars,
    -- or the DRIVE/SAFE chip, all of which legitimately color() to/through
    -- pal.card-adjacent tones at other heights.
    drawFilledRectangle = function(_, _, _, h)
      if h == TH.STRIP_SEG_H and curColor == pal.card then
        missFilledCount = missFilledCount + 1
      end
    end,
    drawRectangle = function(_, _, _, _) outlineCount = outlineCount + 1 end,
    drawText = function(_, _, s, _) textCalls[#textCalls + 1] = s end,
    getTextSize = function(s) return #s * 6, 12 end,
  }
  -- driveOn=true keeps the (unrelated) DRIVE/SAFE chip on its own filled
  -- path too (it's ALWAYS filled now, Task 1), so outlineCount below being
  -- zero is attributable purely to the gauge never drawing a hollow block.
  CP.drawStatusStrip(textLcd, TH, pal, { x = 0, y = 0, w = 800, h = 56 }, { driveOn = true })
  local dashCount = 0
  for _, s in ipairs(textCalls) do
    if s == "--" then dashCount = dashCount + 1 end
  end
  t.eq(dashCount, 1, "v3: the single missing battery renders its voltage-text slot as '--'")
  t.eq(outlineCount, 0, "the missing gauge renders with ZERO hollow-outline (drawRectangle) calls")
  t.eq(missFilledCount, TH.SEG_COUNT, "the missing gauge colors() to pal.card SEG_COUNT times (dim filled blocks)")
end

-- CP.fitText (Task 1: 26.1 font truth + text auto-fit helper). Walks an
-- ordered list of font NAME STRINGS, resolving each via _G at call time
-- (skip nil globals), setting lcdLike.font(_G[name]) as it goes, and
-- returning the first name whose lcdLike.getTextSize(text) width fits
-- maxW -- else the last available name -- nil only if none of the names
-- resolve to a real global at all.
do
  -- FONT_L_BOLD and FONT_S are already real sentinel globals (set at the
  -- top of this file); FONT_M_BOLD is deliberately never assigned anywhere
  -- in this test file, so it's a naturally-unset global -- exactly the
  -- "skip missing" case the plan calls for, with no extra setup needed.
  local widthPerChar = { [FONT_L_BOLD] = 10, [FONT_S] = 4 }
  local currentWidthPerChar = 1
  local fontCallLog = {}
  local fitLcd = {
    font = function(f)
      fontCallLog[#fontCallLog + 1] = f
      currentWidthPerChar = widthPerChar[f] or 1
    end,
    getTextSize = function(s) return #s * currentWidthPerChar, 16 end,
  }

  -- First font in the list already fits: FONT_L_BOLD, "AB" -> 2*10=20 <= 60.
  fontCallLog = {}
  local picked = CP.fitText(fitLcd, { "FONT_L_BOLD", "FONT_M_BOLD", "FONT_S" }, "AB", 60)
  t.eq(picked, "FONT_L_BOLD", "fitText picks the first font that already fits")

  -- Neither FONT_L_BOLD (100) nor the missing FONT_M_BOLD fits a 10-char
  -- string at maxW=70; FONT_S (40) does. Also proves the missing middle
  -- entry is silently skipped rather than erroring.
  fontCallLog = {}
  picked = CP.fitText(fitLcd, { "FONT_L_BOLD", "FONT_M_BOLD", "FONT_S" }, "ABCDEFGHIJ", 70)
  t.eq(picked, "FONT_S", "fitText falls through a too-wide font and a missing font to one that fits")
  for _, f in ipairs(fontCallLog) do
    t.ok(f ~= nil, "fitText never calls lcdLike.font(nil) for a missing global (FONT_M_BOLD skipped)")
  end

  -- Nothing fits (maxW=1): fitText still returns the last resolved name
  -- rather than nil, and the unset FONT_M_BOLD is still skipped cleanly.
  picked = CP.fitText(fitLcd, { "FONT_M_BOLD", "FONT_S" }, "ABCDEFGHIJKLMNOPQRST", 1)
  t.eq(picked, "FONT_S", "fitText returns the last available name when none fit (skip-missing still applies)")

  -- All-nil font environment: every name in the list resolves to a nil
  -- global -> fitText returns nil without erroring (no font()/getTextSize()
  -- calls made at all, since nothing ever resolves).
  local ok, nilPick = pcall(CP.fitText, fitLcd, { "FONT_DOES_NOT_EXIST_A", "FONT_DOES_NOT_EXIST_B" }, "X", 100)
  t.ok(ok, "fitText does not error in an all-missing font environment")
  t.ok(nilPick == nil, "fitText returns nil when no font name in the list resolves to a real global")

  -- getTextSize nil-guard: an lcdLike without getTextSize (old/stub host)
  -- must not be measured against -- fitText returns the FIRST available
  -- name immediately, having called font() exactly once.
  local noMeasureCalls = {}
  local noMeasureLcd = { font = function(f) noMeasureCalls[#noMeasureCalls + 1] = f end }
  picked = CP.fitText(noMeasureLcd, { "FONT_L_BOLD", "FONT_S" }, "whatever", 999)
  t.eq(picked, "FONT_L_BOLD", "fitText without getTextSize returns the first available name unmeasured")
  t.eq(#noMeasureCalls, 1, "fitText without getTextSize calls font() exactly once, for the first available name")
end

-- TH.BTN_FONTS: auto-fit fallback order for button labels (name strings,
-- resolved via _G at draw time, largest-to-smallest).
t.eq(#TH.BTN_FONTS, 3, "TH.BTN_FONTS has 3 fallback font names")
t.eq(TH.BTN_FONTS[1], "FONT_L_BOLD", "TH.BTN_FONTS starts with the largest font")
t.eq(TH.BTN_FONTS[3], "FONT_S", "TH.BTN_FONTS ends with the smallest fallback")

-- ---- Resolution scaling (2026-08-05, hardware: Twin X Lite S) -------------
-- Every pixel constant is authored for 800x480; a smaller radio or widget
-- zone gets the same layout proportionally shrunk rather than clipped.
do
  local base = { STRIP_H = TH.STRIP_H, GUTTER = TH.GUTTER, MIN_CELL_H = TH.MIN_CELL_H,
                 GEAR_SLOT_W = TH.GEAR_SLOT_W, STRIP_BASELINE_H = TH.STRIP_BASELINE_H }

  -- Design surface (and anything larger): untouched, so the X20RS cannot
  -- regress.
  t.eq(TH.applyScale(TH.SCREEN_W, TH.SCREEN_H), 1.0, "scale at the design surface is exactly 1.0")
  t.eq(TH.STRIP_H, base.STRIP_H, "design surface leaves STRIP_H byte-identical")
  TH.applyScale(1280, 720)
  t.eq(TH.scale, 1.0, "a LARGER surface never scales up past 1.0")
  t.eq(TH.GUTTER, base.GUTTER, "a larger surface leaves constants untouched")

  -- Half-size surface: uniform shrink on the limiting axis.
  TH.applyScale(400, 240)
  t.eq(TH.scale, 0.5, "400x240 -> scale 0.5")
  t.eq(TH.STRIP_H, math.floor(base.STRIP_H * 0.5 + 0.5), "STRIP_H scales with the surface")
  t.eq(TH.GUTTER, math.floor(base.GUTTER * 0.5 + 0.5), "GUTTER scales with the surface")
  t.eq(TH.MIN_CELL_H, math.floor(base.MIN_CELL_H * 0.5 + 0.5), "MIN_CELL_H scales with the surface")

  -- Uniform: a wide-but-short surface scales by the limiting axis, so
  -- nothing distorts.
  TH.applyScale(800, 240)
  t.eq(TH.scale, 0.5, "scale uses the MIN of both axes (no distortion)")

  -- Idempotent: repeated calls never compound.
  TH.applyScale(400, 240)
  local once = TH.STRIP_H
  TH.applyScale(400, 240)
  TH.applyScale(400, 240)
  t.eq(TH.STRIP_H, once, "applyScale is idempotent -- repeated calls never compound")

  -- Returning to full size restores the authored values exactly.
  TH.applyScale(TH.SCREEN_W, TH.SCREEN_H)
  t.eq(TH.STRIP_H, base.STRIP_H, "returning to the design surface restores authored values")
  t.eq(TH.GEAR_SLOT_W, base.GEAR_SLOT_W, "...for every scaled constant, exactly")

  -- Floors: a 1px constant never scales to 0 (a separator that vanishes),
  -- and the applied scale never drops below SCALE_MIN even though rawScale
  -- records the true ratio (main.lua uses that to pick tile mode).
  TH.applyScale(80, 48)
  t.eq(TH.scale, TH.SCALE_MIN, "applied scale is floored at SCALE_MIN")
  t.ok(TH.rawScale < TH.SCALE_MIN, "rawScale still reports the true (below-floor) ratio")
  t.ok(TH.STRIP_BASELINE_H >= 1, "a thin constant never scales to 0 (separator can't vanish)")

  -- Non-length values are never touched.
  TH.applyScale(400, 240)
  t.eq(TH.SCREEN_W, 800, "SCREEN_W is a reference dimension, never scaled")
  t.eq(TH.GRID_COLS, 4, "counts are never scaled")
  t.eq(TH.SIGNAL_BARS, 4, "bar counts are never scaled")
  t.eq(TH.ICON_SIZE, 32, "icon asset sizes are never scaled (real PNG files on disk)")
  t.eq(TH.ICON_SIZE_LARGE, 48, "...both variants")
  t.eq(TH.BATT_FULL_V, 12.6, "voltages are not lengths")
  t.eq(TH.TILE_HINT_MIN_H, 28, "text-space budgets are not scaled (ETHOS fonts are fixed sizes)")

  TH.applyScale(TH.SCREEN_W, TH.SCREEN_H)  -- leave the module at design scale
end

t.done()
