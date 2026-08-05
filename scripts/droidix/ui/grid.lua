-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix layout grid engine (Task 2, grid-UI redesign).
-- Pure Lua: cell/pixel math, placement validation, and auto-placement for
-- the 10x6 configurable layout grid. No ETHOS globals, no io -- callers
-- (main.lua) supply pixel areas and command-derived entry lists.
-- Min ETHOS: 26.1.0
local G = {}

G.COLS = 10
G.ROWS = 6

-- Cell numbering ("at") is 1-based, reading order (left-to-right, top-to-
-- bottom): row0 = ((at-1)//COLS), col0 = ((at-1)%COLS), both 0-indexed.
-- Every page (sounds/moves/moods/sliders/...) lays its buttons out on its
-- OWN independent COLSxROWS grid -- "at" numbers are only meaningful within
-- a single page's entry list, not across pages.

--- G.cellRect(area, at, w, h, gap) -> {x, y, w, h}
--- Pixel rect for a w x h cell span anchored at cell `at`, inside `area`
--- ({x, y, w, h} pixels), with `gap` px between cells (and around the
--- outer edge). Cell size is floor((area.w - gap*(COLS+1))/COLS) x
--- floor((area.h - gap*(ROWS+1))/ROWS); a w x h span's pixel size includes
--- the (w-1)/(h-1) inner gaps between the cells it covers, so multi-cell
--- buttons look like one contiguous block, not w*h separate tiles.
---
--- fix-wave finding 1a (Important): cellW/cellH are clamped to >= 1. A
--- caller-supplied `area` too small for this grid (e.g. main.lua handing
--- through a window shorter than intended, or a pathological/misconfigured
--- caller) would otherwise divide out to a NEGATIVE cellW/cellH, and an
--- undocumented negative w/h is exactly what lcd.drawFilledRectangle/
--- lcd.drawMask receive on-target in that case -- never verified, never
--- intentionally exercised. The resulting rect can still be visually
--- degenerate (a 1px sliver) when `area` is genuinely too small for this
--- grid, but it is never negative -- main.lua's tile-mode threshold
--- (Theme.MIN_CELL_H) is what actually keeps `area` from getting that small
--- in normal operation; this clamp is the last-resort backstop for whatever
--- that threshold doesn't catch (a caller that bypasses it, or a threshold
--- that's wrong on some untested window size).
function G.cellRect(area, at, w, h, gap)
  local cellW = math.floor((area.w - gap * (G.COLS + 1)) / G.COLS)
  if cellW < 1 then cellW = 1 end
  local cellH = math.floor((area.h - gap * (G.ROWS + 1)) / G.ROWS)
  if cellH < 1 then cellH = 1 end
  local col0 = (at - 1) % G.COLS
  local row0 = (at - 1) // G.COLS
  return {
    x = area.x + gap + col0 * (cellW + gap),
    y = area.y + gap + row0 * (cellH + gap),
    w = w * cellW + (w - 1) * gap,
    h = h * cellH + (h - 1) * gap,
  }
end

-- Resolves an entry's identifying label for error messages: prefers its
-- `id` field, falls back to its position in the list ("#3") when absent.
local function entryLabel(e, i)
  if e.id ~= nil then return tostring(e.id) end
  return "#" .. i
end

--- G.validate(entries) -> true | error(msg)
--- entries: list of {at, w, h, id, ...}. Raises a Lua error (does not
--- return false) naming the offending entry id(s) on the first problem
--- found, in this order: missing/non-integer at/w/h -> w or h < 1 -> at
--- out of the 1..COLS*ROWS range -> row wrap (span crosses past the right
--- edge) -> bottom overflow (span crosses past the bottom edge) -> overlap
--- with an earlier entry in the list (via an occupancy map keyed by cell
--- number). Returns true only if every entry clears every check.
function G.validate(entries)
  local occupied = {}
  for i, e in ipairs(entries) do
    local label = entryLabel(e, i)
    local at = math.tointeger(e.at)
    local w = math.tointeger(e.w)
    local h = math.tointeger(e.h)
    if not at or not w or not h then
      error("entry '" .. label .. "': at/w/h must all be present integers")
    end
    if w < 1 or h < 1 then
      error("entry '" .. label .. "': w and h must be >= 1")
    end
    if at < 1 or at > G.COLS * G.ROWS then
      error("entry '" .. label .. "': at " .. at .. " is out of range 1.." .. (G.COLS * G.ROWS))
    end
    local col0 = (at - 1) % G.COLS
    local row0 = (at - 1) // G.COLS
    if col0 + w > G.COLS then
      error("entry '" .. label .. "': wraps past the right edge (col " .. col0 .. " + w " .. w .. " > " .. G.COLS .. ")")
    end
    if row0 + h > G.ROWS then
      error("entry '" .. label .. "': overflows the bottom edge (row " .. row0 .. " + h " .. h .. " > " .. G.ROWS .. ")")
    end
    for r = 0, h - 1 do
      for c = 0, w - 1 do
        local cell = (row0 + r) * G.COLS + (col0 + c) + 1
        local prev = occupied[cell]
        if prev then
          error("entries '" .. prev .. "' and '" .. label .. "' overlap at cell " .. cell)
        end
        occupied[cell] = label
      end
    end
  end
  return true
end

-- Returns true if a w x h span anchored at `at` fits on the grid (no wrap,
-- no bottom overflow) and every cell it covers is free per `occupied`.
local function fits(at, w, h, occupied)
  local col0 = (at - 1) % G.COLS
  local row0 = (at - 1) // G.COLS
  if col0 + w > G.COLS or row0 + h > G.ROWS then return false end
  for r = 0, h - 1 do
    for c = 0, w - 1 do
      local cell = (row0 + r) * G.COLS + (col0 + c) + 1
      if occupied[cell] then return false end
    end
  end
  return true
end

local function claim(at, w, h, occupied)
  local col0 = (at - 1) % G.COLS
  local row0 = (at - 1) // G.COLS
  for r = 0, h - 1 do
    for c = 0, w - 1 do
      occupied[(row0 + r) * G.COLS + (col0 + c) + 1] = true
    end
  end
end

--- G.autoPlace(entries) -> entries
--- Returns a NEW list (input entries are not mutated) where every entry
--- missing `at` gets a default 2x2 span placed left-to-right, top-to-
--- bottom into the first free cells, skipping cells already claimed by
--- entries that arrived with an explicit `at`. An entry that has `at` but
--- is missing w/h keeps its `at` exactly as given and also defaults to a
--- 2x2 span (same default as a fully-bare entry) -- autoPlace does not
--- otherwise validate explicit placements; pair with G.validate for that.
--- Errors if an entry needing placement finds no room left.
function G.autoPlace(entries)
  local occupied = {}
  local out = {}
  local pending = {}

  for i, e in ipairs(entries) do
    local copy = {}
    for k, v in pairs(e) do copy[k] = v end
    out[i] = copy
    if e.at ~= nil then
      -- An explicit `at` with a missing w/h still gets the same 2x2
      -- default span as a fully-bare entry (not 1x1) -- and that default
      -- must land on the OUTPUT entry, not just get used to reserve
      -- occupancy internally while leaving copy.w/copy.h nil.
      local at = math.tointeger(e.at) or e.at
      local w = math.tointeger(e.w) or e.w or 2
      local h = math.tointeger(e.h) or e.h or 2
      copy.at, copy.w, copy.h = at, w, h
      claim(at, w, h, occupied)
    else
      pending[#pending + 1] = i
    end
  end

  for _, idx in ipairs(pending) do
    local e = out[idx]
    local w = math.tointeger(e.w) or 2
    local h = math.tointeger(e.h) or 2
    local placedAt = nil
    for at = 1, G.COLS * G.ROWS do
      if fits(at, w, h, occupied) then
        placedAt = at
        break
      end
    end
    if not placedAt then
      error("autoPlace: no room left for entry '" .. entryLabel(e, idx) .. "' (" .. w .. "x" .. h .. ")")
    end
    e.at, e.w, e.h = placedAt, w, h
    claim(placedAt, w, h, occupied)
  end

  return out
end

return G
