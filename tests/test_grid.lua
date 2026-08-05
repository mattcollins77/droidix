-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Host test for ui/grid.lua: the 10x6 layout grid engine (Task 2, grid-UI).
-- Pure module -- no ETHOS globals, no io.
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local G = require "grid"

-- Constants ------------------------------------------------------------
t.eq(G.COLS, 10, "10 columns")
t.eq(G.ROWS, 6, "6 rows")

-- G.cellRect -------------------------------------------------------------
-- 780x294 area, gap=8: cellW = floor((780 - 8*11)/10) = floor(692/10) = 69
--                      cellH = floor((294 - 8*7)/6)   = floor(238/6)  = 39
local area = { x = 0, y = 0, w = 780, h = 294 }

local r1 = G.cellRect(area, 1, 2, 1, 8)
t.eq(r1.x, 8, "at=1: x is left gap")
t.eq(r1.y, 8, "at=1: y is top gap")
t.eq(r1.w, 146, "at=1 w=2: pixel width is 2*cellW + 1 inner gap (2*69+8)")
t.eq(r1.h, 39, "at=1 h=1: pixel height is 1*cellH")

-- Corner case: bottom-right single cell (at=60 = col10,row6)
local r2 = G.cellRect(area, 60, 1, 1, 8)
t.eq(r2.x, 701, "at=60: x is 9 cells + 10 gaps in (8 + 9*(69+8))")
t.eq(r2.y, 243, "at=60: y is 5 cells + 6 gaps in (8 + 5*(39+8))")
t.eq(r2.w, 69, "at=60 w=1: pixel width is 1*cellW")
t.eq(r2.h, 39, "at=60 h=1: pixel height is 1*cellH")

-- Every single cell 1..60 must stay fully inside the area (no overflow from
-- rounding/gap math).
for at = 1, G.COLS * G.ROWS do
  local r = G.cellRect(area, at, 1, 1, 8)
  t.ok(r.x >= area.x and r.x + r.w <= area.x + area.w, "at=" .. at .. ": rect within horizontal bounds")
  t.ok(r.y >= area.y and r.y + r.h <= area.y + area.h, "at=" .. at .. ": rect within vertical bounds")
end

-- fix-wave finding 1a (Important): cellW/cellH must never go negative, even
-- for a pathologically small `area` (e.g. a short non-tile window below the
-- grid's real minimum content height -- see main.lua's tile-mode threshold
-- and theme.lua's TH.MIN_CELL_H comments for the full story). With gap=8
-- (this file's convention), cellH's pre-clamp divisor floor((area.h -
-- 8*7)/6) goes negative once area.h < 56 -- before this fix, area.h=40
-- computed cellH = floor((40-56)/6) = -3, an undocumented negative height
-- handed straight to lcd.drawFilledRectangle/lcd.drawMask on-target.
-- Exercise several shrinking heights/widths, including ones that go
-- negative pre-clamp and ones that land exactly at the zero boundary, and
-- confirm every returned rect has w >= 1 and h >= 1 for every cell.
for _, dims in ipairs({
  { w = 780, h = 40 },   -- h pre-clamp: floor((40-56)/6) = -3 (negative)
  { w = 780, h = 56 },   -- h pre-clamp: floor((56-56)/6) = 0 (right at the edge)
  { w = 88,  h = 294 },  -- w pre-clamp: floor((88-88)/10) = 0 (right at the edge)
  { w = 50,  h = 40 },   -- both pre-clamp negative: w floor((50-88)/10)=-4, h floor((40-56)/6)=-3
  { w = 0,   h = 0 },    -- degenerate zero area: w floor((0-88)/10)=-9, h floor((0-56)/6)=-10
}) do
  local pathArea = { x = 0, y = 0, w = dims.w, h = dims.h }
  for at = 1, G.COLS * G.ROWS do
    local r = G.cellRect(pathArea, at, 1, 1, 8)
    t.ok(r.w >= 1, "pathological area " .. dims.w .. "x" .. dims.h .. " at=" .. at .. ": cellRect w never negative/zero (got " .. r.w .. ")")
    t.ok(r.h >= 1, "pathological area " .. dims.w .. "x" .. dims.h .. " at=" .. at .. ": cellRect h never negative/zero (got " .. r.h .. ")")
  end
end
-- Same guarantee for a multi-cell span (w/h > 1), not just single cells.
do
  local r = G.cellRect({ x = 0, y = 0, w = 50, h = 50 }, 1, 3, 2, 8)
  t.ok(r.w >= 1, "pathological area, multi-cell span: w never negative/zero")
  t.ok(r.h >= 1, "pathological area, multi-cell span: h never negative/zero")
end

-- Non-origin area: x/y offsets carry through.
local area2 = { x = 20, y = 56, w = 780, h = 294 }
local r3 = G.cellRect(area2, 1, 1, 1, 8)
t.eq(r3.x, 28, "offset area: x includes area.x")
t.eq(r3.y, 64, "offset area: y includes area.y")

-- G.validate --------------------------------------------------------------

-- Valid mixed layout accepted.
local valid = {
  { id = "a", at = 1,  w = 2, h = 2 },
  { id = "b", at = 3,  w = 2, h = 1 },
  { id = "c", at = 51, w = 1, h = 1 },
}
t.eq(G.validate(valid), true, "valid mixed layout accepted")

-- Row wrap rejected: at=10 (col0=9), w=2 -> 9+2=11 > 10.
local wrapOk, wrapErr = pcall(G.validate, { { id = "w1", at = 10, w = 2, h = 1 } })
t.ok(not wrapOk, "row wrap rejected")
t.ok(tostring(wrapErr):find("w1", 1, true) ~= nil, "wrap error names offending id")

-- Bottom overflow rejected: at=51 (row0=5), h=2 -> 5+2=7 > 6.
local overOk, overErr = pcall(G.validate, { { id = "o1", at = 51, w = 1, h = 2 } })
t.ok(not overOk, "bottom overflow rejected")
t.ok(tostring(overErr):find("o1", 1, true) ~= nil, "overflow error names offending id")

-- Overlap rejected: entry A covers cells 11,12; entry B covers cell 12.
local olOk, olErr = pcall(G.validate, {
  { id = "A", at = 11, w = 2, h = 1 },
  { id = "B", at = 12, w = 1, h = 1 },
})
t.ok(not olOk, "overlap rejected")
local olMsg = tostring(olErr)
t.ok(olMsg:find("A", 1, true) ~= nil and olMsg:find("B", 1, true) ~= nil,
  "overlap error names both offending ids")

-- Missing / non-integer / sub-1 span rejected.
t.ok(not pcall(G.validate, { { id = "m1", w = 1, h = 1 } }), "missing at rejected")
t.ok(not pcall(G.validate, { { id = "m2", at = 1.5, w = 1, h = 1 } }), "non-integer at rejected")
t.ok(not pcall(G.validate, { { id = "m3", at = 1, w = 0, h = 1 } }), "w < 1 rejected")
t.ok(not pcall(G.validate, { { id = "m4", at = 1, w = 1, h = 0 } }), "h < 1 rejected")

-- G.autoPlace ---------------------------------------------------------------

-- Fills bare entries left-to-right, top-to-bottom with default 2x2 spans.
local auto1 = G.autoPlace({ { id = "p1" }, { id = "p2" } })
t.eq(auto1[1].at, 1, "first auto-placed entry lands at cell 1")
t.eq(auto1[1].w, 2, "default width 2")
t.eq(auto1[1].h, 2, "default height 2")
t.eq(auto1[2].at, 3, "second auto-placed entry lands at next free cell (3)")
t.eq(G.validate(auto1), true, "auto-placed entries validate cleanly")

-- Regression: an entry with an explicit `at` but no w/h must default to
-- the same 2x2 span as a fully-bare entry (not 1x1), AND that default must
-- actually land on the returned entry -- not just get used internally to
-- reserve occupancy while leaving the output entry's w/h nil.
local auto1b = G.autoPlace({ { id = "half", at = 15 } })
t.eq(auto1b[1].at, 15, "explicit at is preserved")
t.eq(auto1b[1].w, 2, "explicit-at-only entry defaults w to 2 (not 1)")
t.eq(auto1b[1].h, 2, "explicit-at-only entry defaults h to 2 (not 1)")
t.eq(G.validate(auto1b), true, "explicit-at-only entry's defaulted span validates")

-- Fills around explicit placements, skipping claimed cells.
local auto2 = G.autoPlace({
  { id = "fixed", at = 1, w = 2, h = 2 },
  { id = "auto" },
})
t.eq(auto2[1].at, 1, "explicit entry keeps its placement")
t.eq(auto2[2].at, 3, "auto entry skips the cells claimed by the explicit entry")
t.eq(G.validate(auto2), true, "mixed explicit+auto layout validates")

-- autoPlace does not mutate the caller's input tables.
local original = { { id = "orig" } }
local placed = G.autoPlace(original)
t.ok(original[1].at == nil, "autoPlace does not mutate its input entries")
t.eq(placed[1].at, 1, "returned copy carries the placement")

-- Errors when it runs out of room: 15 bare 2x2 blocks exactly tile the
-- 60-cell grid (15*4=60); a 16th has nowhere left to go.
local full = {}
for i = 1, 15 do full[i] = { id = "f" .. i } end
local okFull, filled = pcall(G.autoPlace, full)
t.ok(okFull, "15 bare 2x2 blocks exactly fill the 60-cell grid: " .. tostring(filled))
t.eq(G.validate(filled), true, "the exact-fill layout validates")

local overflowEntries = {}
for i = 1, 16 do overflowEntries[i] = { id = "g" .. i } end
local fullOk, fullErr = pcall(G.autoPlace, overflowEntries)
t.ok(not fullOk, "16th 2x2 block errors: out of room")
t.ok(tostring(fullErr):find("g16", 1, true) ~= nil, "out-of-room error names the entry that couldn't be placed")

t.done()
