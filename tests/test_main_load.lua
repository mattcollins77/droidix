-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Host loadability smoke test for scripts/droidix/main.lua.
-- Not a simulator: stubs only the ETHOS globals main.lua touches at
-- load/create/wakeup/paint/event time, then exercises init() -> create() ->
-- wakeup() -> paint() -> event() and confirms a button press drives the
-- registered DroidixCmd source non-zero and back to zero through the
-- real pipeline.lua state machine (no per-tick allocations added, no
-- shared-module edits — main.lua wiring only).
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
-- Task 3: loaded independently (not via main.lua's dofile) purely to read
-- theme/app constants (TH.BOOT_SEG_W, App.BOOT_STATES) for assertions below —
-- same pattern test_components.lua/test_app.lua use.
local Theme = require "theme"
local App = require "app"
-- Task 4: read independently (same pattern as Theme/App above) purely to
-- compute the built-in default command count for fallback assertions below.
local Pages = require "pages"
-- fix-wave finding 1: read independently (same pattern as above) purely to
-- call Comp.hitTest directly in the slider-overflow assertions below.
local Comp = require "components"
-- Task 4 (grid-UI): read independently (same pattern as above) purely to
-- spot-check rebuildHitRegions' G.cellRect-derived rects against an
-- independently computed expectation in the grid-driven-regions assertions
-- below.
local Grid = require "grid"

-- ---- Minimal ETHOS global stubs -------------------------------------------

FONT_S, FONT_M, FONT_L, FONT_XL, FONT_XXL = "FONT_S", "FONT_M", "FONT_L", "FONT_XL", "FONT_XXL"
CENTERED, RIGHT = "CENTERED", "RIGHT"
EVT_TOUCH = "EVT_TOUCH"
TOUCH_START, TOUCH_END = "TOUCH_START", "TOUCH_END"
-- Task 4: Close Event Category (DSMTools EVT_CLOSE-interception pattern —
-- docs/research/ethos-image-ui.md §3.3), VERIFIED real via
-- docs/luadoc-26.1.0-rc6/namespacebase.html ("Close Event Category").
EVT_CLOSE = "EVT_CLOSE"

model = { path = function() return "/models/TestDroid.yml" end }

local toolDef = nil
local widgetDef = nil  -- Task 5: captured by the system.registerWidget stub below
local sourceDefs = {}  -- name -> registered source def

-- Task 3: config-driven source resolution. Records every name main.lua ever
-- asks system.getSource() for, so tests can prove acquireSources() resolves
-- names from state.cfg.sources rather than hardcoded literals.
local requestedSources = {}  -- source name -> true

-- Task 3: registered `done` teardown handlers, captured separately from
-- sourceDefs under `.doneFn` (NOT `.done`) to avoid confusing the
-- registration table's `done` field with helper.lua's unrelated t.done()
-- end-of-file summary function elsewhere in this test.
local registeredSources = {}  -- key -> { doneFn = ... }

system = {
  getSource = function(name)
    requestedSources[name] = true
    return nil  -- unenrolled telemetry: nil-checked forever
  end,
  playHaptic = function(_) end,
  playTone = function(_, _, _) end,
  registerSystemTool = function(def) toolDef = def end,
  -- Task 5: model-screen widget container.
  registerWidget = function(def) widgetDef = def end,
  registerSource = function(def)
    sourceDefs[def.name] = def
    registeredSources[def.key] = { doneFn = def.done }
  end,
}

-- Task 3: os.clock feature-detect. fakeClock stays nil for the whole file
-- except inside the dedicated clock-scenario block below, which proves the
-- OTHER half of the feature (real, advancing deltas get trusted) and then
-- restores/clears this stub. Every timing-sensitive assertion elsewhere in
-- this file runs with fakeClock == nil, i.e. os.clock() returns nil, i.e.
-- tickClock() must fall back to the plain TICK_MS accumulator exactly as
-- before Task 3 — those existing assertions passing unmodified IS the
-- regression proof for the "os.clock absent/not advancing" path.
local fakeClock = nil
os.clock = function() return fakeClock end

-- ETHOS gives a system tool LESS than the physical 800x480 (its own title
-- bar sits on top). Stub a reduced window like the real RC6 sim reports so
-- the layout tests prove everything derives from getWindowSize, not the
-- theme constants.
-- Protocol v3 (2026-08-06): the LADDER channel idles at RELEASED (bottom of
-- the range), not centre -- taken from the encoder itself so these tests
-- can never assert a value the wire no longer uses. What a source PUBLISHES
-- is that percent converted to ETHOS's raw -1024..1024 source units (see
-- commands.sourceUnits' test) -- these tests assert the published units, so
-- they'd have caught percent going out unscaled.
local RELEASED_IDLE = require("commands").sourceUnits(require("commands").RELEASED_PERCENT)

local simWinW, simWinH = 784, 426

-- Resolution scaling (2026-08-05): paint() rescales the theme to the real
-- drawing surface, but main.lua dofile()s its OWN copy of ui/theme.lua --
-- a different table from the `Theme` required above. Put this file's copy
-- at the same scale as the simulated window so expectations computed here
-- (grid rects, strip geometry, boot-bar widths) match the pixels main.lua
-- actually draws. Tests that deliberately paint at other sizes assert
-- BEHAVIOUR (tile mode on/off), not pixel values, so they're unaffected.
Theme.applyScale(simWinW, simWinH)
lcd = {
  color = function(_) end,
  font = function(_) end,
  drawFilledRectangle = function(_, _, _, _, _) end,
  -- Astromech redesign (Task 2): drawRectangle (hollow segments/chips) and
  -- drawFilledCircle (tab-bar rivets) are new primitives the redesigned
  -- draw helpers call from paint() — VERIFIED present in
  -- docs/luadoc-26.1.0-rc6/namespacelcd.html.
  drawRectangle = function(_, _, _, _, _) end,
  drawFilledCircle = function(_, _, _) end,
  -- 2026-08-05 (chamfered buttons): the shape/bevel drawing uses these two
  -- real ETHOS primitives (verified in the 26.1 LuaDoc); stubbed as no-ops
  -- wherever a block only cares about other calls.
  drawFilledTriangle = function(_, _, _, _, _, _) end,
  drawLine = function(_, _, _, _) end,
  -- Visual system v2 (Task 3): drawCircle (CP.drawTabRail's hollow inactive
  -- position dots) and drawMask (CP.drawButton/CP.drawGear's optional icon
  -- masks — not yet wired through main.lua's own call sites, but stubbed
  -- defensively) — VERIFIED present in docs/luadoc-26.1.0-rc6/namespacelcd.html.
  drawCircle = function(_, _, _) end,
  drawMask = function(_, _, _) end,
  drawText = function(_, _, _, _) end,
  invalidate = function(_, _, _, _) end,
  RGB = function(r, g, b) return (r or 0) * 65536 + (g or 0) * 256 + (b or 0) end,
  loadMask = function(_) return { stub = "mask" } end,
  getWindowSize = function() return simWinW, simWinH end,
}

-- Task 5: minimal form.* stub for registerWidget's configure() handler --
-- only addLine/addStaticText are exercised (configure() is spec'd as a
-- single static-text note; it never touches the number/boolean/source
-- fields buildSettingsForm() uses, which test_settings_load.lua covers
-- separately). Records every call so the configure() test below can assert
-- shape/content.
local formCalls = { lines = {}, statics = {} }
form = {
  addLine = function(label, panel, separator)
    local line = { label = label, panel = panel, separator = separator }
    formCalls.lines[#formCalls.lines + 1] = line
    return line
  end,
  addStaticText = function(line, rect, text)
    formCalls.statics[#formCalls.statics + 1] = { line = line, rect = rect, text = text }
  end,
}

-- Capture writes performed through the real `io` global, the same way
-- tests/test_settings_load.lua does: main.lua builds its ioAdapter directly
-- from the io/os libraries (not an injected fake), so intercepting io.open
-- itself is how a host test observes Config.save without touching the real
-- filesystem. Read-mode opens return nil so Config.load falls back to
-- defaults deterministically instead of hitting the real filesystem at the
-- absolute path "/scripts/droidix/cfg_*.lua". Used by the close()-handler
-- test below (fix-wave finding 1) to confirm a pending dirty config really
-- gets saved, not just that the dirty flag was cleared.
local savedWrites = {}
local realIoOpen = io.open
io.open = function(path, mode)
  if mode == "w" then
    local buf = {}
    return {
      write = function(_, s) buf[#buf + 1] = s end,
      close = function(_) savedWrites[#savedWrites + 1] = { path = path, content = table.concat(buf) } end,
    }
  end
  return nil
end
-- C.save is atomic since the 0-byte-cfg field fix (2026-08-05): it writes
-- `<path>.tmp` then renames over the live path via the adapter's os.rename.
-- Give this fake filesystem a matching rename (retitles recorded writes)
-- and a no-op remove, so save's recorded write lands at the LIVE path,
-- keeping every existing savedWrites assertion meaningful.
local realOsRename, realOsRemove = os.rename, os.remove
os.rename = function(from, to)
  local hit = false
  for _, w in ipairs(savedWrites) do
    if w.path == from then w.path = to; hit = true end
  end
  if hit then return true end
  return nil, "no such recorded file: " .. tostring(from)
end
os.remove = function() return true end

-- Loaded directly (not via main.lua's dofile) so the close()-handler test
-- below can deserialize a saved config's content and check specific fields.
local Config = dofile("scripts/droidix/config.lua")

-- Task 2 (arcade visual system): recorded CP.drawButton opts, keyed by
-- opts.label (the pre-uppercased text main.lua actually draws with, e.g.
-- "BEEP" -- NOT the raw mixed-case cmd.label "Beep"). main.lua dofile's its
-- OWN independent copy of ui/components.lua (below) -- a completely
-- separate module table from the `Comp = require "components"` at the top
-- of this file (require caches by path, dofile never does), so the only way
-- to observe what main.lua's internal Comp.drawButton is actually CALLED
-- WITH is to wrap it at the exact moment the dofile override (just below)
-- hands that fresh module back to main.lua, before main.lua ever sees it.
local recordedButtonOpts = {}

-- Remap main.lua's absolute radio paths (/scripts/droidix/...) onto this repo's
-- scripts/droidix/ directory so dofile() resolves on host.
local realDofile = dofile
dofile = function(path)
  local rel = path:gsub("^/scripts/droidix/", "scripts/droidix/")
  local mod = realDofile(rel)
  if rel:match("ui/components%.lua$") then
    local realDrawButton = mod.drawButton
    mod.drawButton = function(lcdLike, th, pal, rect, opts)
      recordedButtonOpts[opts.label] = opts
      return realDrawButton(lcdLike, th, pal, rect, opts)
    end
  end
  return mod
end

-- ---- Load main.lua and register --------------------------------------------

local Main = dofile("scripts/droidix/main.lua")
t.ok(type(Main) == "table" and type(Main.init) == "function", "main.lua returns {init=...}")

Main.init()
t.ok(toolDef ~= nil, "registerSystemTool called")
t.eq(toolDef.name, "Droidix", "tool name")
t.ok(toolDef.icon ~= nil, "icon field populated (VERIFIED required by 1.6.6 LuaDoc/firmware)")
t.ok(type(toolDef.create) == "function", "create registered")
t.ok(type(toolDef.wakeup) == "function", "wakeup registered")
t.ok(type(toolDef.paint) == "function", "paint registered")
t.ok(type(toolDef.event) == "function", "event registered")

-- Protocol v2 (spec §2, Task 2): DroidixModeA/DroidixModeB are REMOVED --
-- CH9/CH10 freed. Protocol v3 adds DroidixAlt (the bank channel), so the
-- console now publishes three sources: ladder, argument, bank.
for _, name in ipairs({ "DroidixCmd", "DroidixArg", "DroidixAlt" }) do
  t.ok(sourceDefs[name] ~= nil, name .. " registered as a source")
  t.ok(#sourceDefs[name].key <= 7, name .. " key within 7-char LuaDoc limit")
end
t.ok(sourceDefs.DroidixModeA == nil, "DroidixModeA is no longer registered")
t.ok(sourceDefs.DroidixModeB == nil, "DroidixModeB is no longer registered")

-- ---- Protocol v3: a press in another bank names the bank FIRST ------------
-- The whole point of the settle window is that the robot never reads a
-- ladder rung against a bank that is still moving. This checks the actual
-- published source values in order, not just the pipeline's internal state.
do
  local Commands = require "commands"
  local bState = toolDef.create()
  bState.boot.state = "done"

  local cmdSrc, altSrc = { lastValue = nil }, { lastValue = nil }
  function cmdSrc:value(x) self.lastValue = x end
  function altSrc:value(x) self.lastValue = x end
  local function readWire()
    sourceDefs.DroidixCmd.wakeup(cmdSrc)
    sourceDefs.DroidixAlt.wakeup(altSrc)
    return cmdSrc.lastValue, altSrc.lastValue
  end

  local bank1 = Commands.sourceUnits(Commands.percentFor(Commands.ALT_SBUS[1]))
  local bank2 = Commands.sourceUnits(Commands.percentFor(Commands.ALT_SBUS[2]))
  local ladder, alt = readWire()
  t.eq(ladder, RELEASED_IDLE, "bank test: an untouched console holds the ladder RELEASED")
  t.eq(alt, bank1, "bank test: ...and parks the bank channel on bank 1")

  -- Slot 16 is the first slot of bank 2, so this press must cross banks.
  local target = nil
  for _, c in ipairs(bState.commandTable.list) do
    if c.slot and Commands.bankFor(c.slot) == 2 and c.kind ~= "proportional" then
      target = c
      break
    end
  end
  t.ok(target ~= nil, "bank test: the default console has a command in bank 2 to press")

  bState.pipe:press(Commands.ladderPercent(target.slot), 0, Commands.altPercent(target.slot))

  -- First tick after the request: the bank has moved, the ladder has not.
  toolDef.wakeup(bState)
  ladder, alt = readWire()
  t.eq(alt, bank2, "bank test: the bank channel moves to bank 2 on the first tick")
  t.eq(ladder, RELEASED_IDLE,
    "bank test: the ladder is STILL released while the bank settles (the robot never sees a rung against a moving bank)")

  -- After the settle window the rung appears, with the bank already stable.
  local asserted = false
  for _ = 1, 10 do
    toolDef.wakeup(bState)
    ladder, alt = readWire()
    if ladder ~= RELEASED_IDLE then asserted = true; break end
  end
  t.ok(asserted, "bank test: the rung asserts once the bank has settled")
  t.near(ladder, Commands.sourceUnits(Commands.ladderPercent(target.slot)), 0.001,
    "bank test: the asserted rung is this command's own ladder value, in source units")
  t.eq(alt, bank2, "bank test: the bank is still bank 2 when the rung goes out")
end

-- ---- Task 5: model-screen widget registration ------------------------------
-- Params VERIFIED against docs/luadoc-26.1.0-rc6/namespacesystem.html's
-- registerWidget() section: key (string, <=7 chars), name (string or
-- function), create/wakeup/event/paint (function), configure/destroy
-- (function, optional), title (boolean, optional, "title forced ON / OFF").
-- Unlike registerSystemTool, there is no `icon` field (not required) and no
-- `close` field -- widgets get `destroy` instead (fired on widget deletion
-- from the layout / a model switch), which main.lua wires to the SAME
-- close() handler the tool uses (review Critical: a full-mode widget
-- presses commands through the identical shared pipeline/out table, so
-- deleting it mid-pulse has the exact same live-band-frozen failure mode a
-- missing tool close() had).
t.ok(widgetDef ~= nil, "registerWidget called")
t.eq(widgetDef.key, "droidix", "widget key")
t.ok(#widgetDef.key <= 7, "widget key within 7-char LuaDoc limit")
t.eq(widgetDef.name, "Droidix", "widget name")
t.eq(widgetDef.title, false, "widget title forced off (the status strip IS the title)")
t.ok(type(widgetDef.create) == "function", "widget create registered")
t.ok(type(widgetDef.wakeup) == "function", "widget wakeup registered")
t.ok(type(widgetDef.paint) == "function", "widget paint registered")
t.ok(type(widgetDef.event) == "function", "widget event registered")
t.ok(type(widgetDef.configure) == "function", "widget configure registered")
t.ok(type(widgetDef.destroy) == "function", "widget destroy registered")

-- Same lifecycle functions as the tool, literally (not just same shape):
-- module-level `out` is shared BY DESIGN between the tool and widget
-- containers (main.lua's header comment), which only works because both
-- registrations point at the exact same create/wakeup/paint/event closures
-- publishing through the same `out` table -- each container still gets its
-- OWN independent state because ETHOS calls each registration's own
-- create() separately (proven below).
t.eq(widgetDef.create, toolDef.create, "widget shares the tool's create function")
t.eq(widgetDef.wakeup, toolDef.wakeup, "widget shares the tool's wakeup function")
t.eq(widgetDef.paint, toolDef.paint, "widget shares the tool's paint function")
t.eq(widgetDef.event, toolDef.event, "widget shares the tool's event function")
t.eq(widgetDef.destroy, toolDef.close, "widget destroy IS the tool's close function (one handler, both registrations)")

do
  local wStateA = widgetDef.create()
  local wStateB = toolDef.create()
  t.ok(wStateA ~= wStateB, "each create() call returns its own independent state table")
end

-- configure(): a single static-text note pointing at Droidix's own Settings
-- tab (VERIFIED form.addStaticText(line, rect, text) signature via
-- docs/luadoc-26.1.0-rc6/namespaceform.html) -- harmless on ETHOS's own
-- per-widget-instance config page, since there's nothing else on it to get
-- out of sync with state.cfg.
do
  formCalls.lines, formCalls.statics = {}, {}
  widgetDef.configure({})
  t.eq(#formCalls.lines, 1, "configure() adds exactly one form line")
  t.eq(#formCalls.statics, 1, "configure() adds exactly one static-text note")
  t.ok(formCalls.statics[1].text:find("Settings") ~= nil,
    "configure()'s note points at the Settings tab")
end

-- ---- Task 5: small-zone tile mode ------------------------------------------
-- Below TH.STRIP_H + 7*TH.GUTTER_COMPACT + 6*TH.MIN_CELL_H (Task 2b, spec
-- §5b: the bottom tab rail -- and its RAIL_H contribution to this threshold
-- -- is gone; v3: 34+42+144 = 220px here -- was 252px with RAIL_H folded in,
-- 274px pre-v3 (STRIP_H=56) before that; widget-zone fix: compact-gutter
-- derivation; was 344 before THAT fix -- see below), the grid's real
-- minimum content height (Grid.ROWS=6 rows + 7 gaps), in place of the
-- earlier TH.STRIP_H+TH.RAIL_H+TH.MIN_TOUCH+2*TH.GUTTER=180px formula,
-- which sized the content area for one touch-sized row instead of the full
-- 6-row grid every page actually needs -- see theme.lua's TH.MIN_CELL_H
-- comment and main.lua's own tileMode comment for the full writeup),
-- paint() must draw ONLY the status strip (scaled to the whole window) and
-- skip the grid/header hotspots entirely; event() must refuse ALL touches
-- (return false, UNCONSUMED) so ETHOS's own Home-screen gestures on the
-- small widget zone keep working instead of vanishing into a hit-test that
-- could never match anything at this size anyway.
do
  local wState = widgetDef.create()

  -- Boot-skip at the default full-size stubbed window (784x426).
  widgetDef.event(wState, EVT_TOUCH, TOUCH_START, 5, 5)
  t.eq(wState.boot.state, "done", "widget boot skipped via tap")

  -- Protocol v2 (Task 2b): the tab rail's own hit regions are gone -- the
  -- header's page-name hotspot is the analogous "always-present chrome
  -- region" this test now checks for instead.
  widgetDef.paint(wState)  -- full-size window: must still produce the page-name hit region
  local wPageNameRegion = nil
  for _, r in ipairs(wState.hitRegions) do
    if r.pageName then wPageNameRegion = r; break end
  end
  t.ok(wPageNameRegion ~= nil, "widget paint at full window size still produces the page-name hit region")
  t.ok(not wState.tileMode, "full window size is not tile mode")

  -- Double-tap mitigation (no change needed here, per the brief): a handled
  -- touch in full mode must still return true (consumed), same as the
  -- tool's pre-existing behavior exercised further down for `state`.
  local wTouchReturn = widgetDef.event(wState, EVT_TOUCH, TOUCH_START,
    wPageNameRegion.x + wPageNameRegion.w // 2, wPageNameRegion.y + wPageNameRegion.h // 2)
  t.ok(wTouchReturn, "event() in full mode still returns true (consumed) for a handled touch")

  -- Shrink to a small zone (388x132, well below the 220px v3 threshold) and repaint.
  local savedGetWindowSize = lcd.getWindowSize
  lcd.getWindowSize = function() return 388, 132 end
  widgetDef.paint(wState)  -- must not error
  lcd.getWindowSize = savedGetWindowSize

  t.ok(wState.tileMode, "small zone (388x132) triggers tile mode")
  t.eq(#wState.hitRegions, 0, "tile-mode paint produces no hit regions (no header hotspots, no grid)")

  local tileTouch = widgetDef.event(wState, EVT_TOUCH, TOUCH_START, 10, 10)
  t.ok(not tileTouch, "event() in tile mode returns false (does not consume touches)")

  -- Grow back to full size: hit regions/page-name hotspot must return,
  -- proving the tile-mode clear was defensive cleanup, not a permanent
  -- lockout.
  widgetDef.paint(wState)  -- default stub already back to 784x426
  local wPageNameRegionAgain = nil
  for _, r in ipairs(wState.hitRegions) do
    if r.pageName then wPageNameRegionAgain = r; break end
  end
  t.ok(wPageNameRegionAgain ~= nil, "growing back to full size restores the page-name hit region")
  t.ok(not wState.tileMode, "growing back to full size exits tile mode")
end

-- ---- fix-wave finding 1b/1a: a window just above the new tile-mode
-- threshold produces an all-positive-dimension grid, not degenerate/
-- negative cell rects. Before this fix, any window between the OLD 180px
-- threshold and roughly 206px would leave tile mode (paint() would go on to
-- draw the grid) while G.cellRect's cellH still computed negative -- this
-- proves the new threshold (theme.lua's TH.MIN_CELL_H) keeps every button/
-- slider cell rect strictly positive from the moment tile mode disengages,
-- and that the boundary itself (state.tileMode = H < threshold) behaves as
-- documented on both sides.
do
  -- Widget-zone fix: threshold now derives from the COMPACT gutter (see
  -- main.lua's gridGapFor) so ~300px full-screen widget zones get the full
  -- console with tight spacing instead of collapsing to the status tile.
  -- Protocol v2 (Task 2b, spec §5b): no more Theme.RAIL_H term -- the tab
  -- rail is gone, content area is the window minus the header only.
  -- Resolution scaling (2026-08-05) MOVED this boundary: the theme now
  -- shrinks with the surface, so a short window no longer fails the
  -- fixed-pixel grid test -- it renders the same layout smaller. What
  -- stops it is the LEGIBILITY floor: below Theme.SCALE_MIN of the design
  -- surface the grid would still fit arithmetically at a size nobody could
  -- read, so tile mode takes over there instead. With simWinW (784) the
  -- height is the limiting axis, so the boundary sits at
  -- SCALE_MIN * SCREEN_H.
  local floorH = math.ceil(Theme.SCALE_MIN * Theme.SCREEN_H)
  local gState = widgetDef.create()
  widgetDef.event(gState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(gState.boot.state, "done", "threshold test: boot skipped")

  local savedGetWindowSize = lcd.getWindowSize

  -- One px BELOW the legibility floor: tile mode.
  lcd.getWindowSize = function() return simWinW, floorH - 1 end
  widgetDef.paint(gState)
  t.ok(gState.tileMode,
    "one px below the legibility floor (" .. (floorH - 1) .. "px) is tile mode")

  -- Exactly AT the floor: NOT tile mode -- the scaled grid renders, and
  -- every cell it produces must be a real, positive-area rect.
  lcd.getWindowSize = function() return simWinW, floorH end
  widgetDef.paint(gState)
  lcd.getWindowSize = savedGetWindowSize

  t.ok(not gState.tileMode, "exactly at the legibility floor (" .. floorH .. "px) is NOT tile mode")
  t.ok(#gState.hitRegions > 0, "at-threshold window produces real hit regions (grid/tabs/gear)")

  local sawCmdOrSlider = false
  for _, r in ipairs(gState.hitRegions) do
    if r.cmd or r.slider then
      sawCmdOrSlider = true
      local label = r.cmd and r.cmd.id or r.slider.id
      t.ok(r.w >= 1, "at-threshold region '" .. label .. "': rect.w positive (got " .. r.w .. ")")
      t.ok(r.h >= 1, "at-threshold region '" .. label .. "': rect.h positive (got " .. r.h .. ")")
    end
  end
  t.ok(sawCmdOrSlider, "at-threshold window produced at least one button/slider region to check")
end

-- ---- Widget-zone regression (user-reported): a realistic full-screen
-- widget window (~300px after ETHOS's title bar + page dots + bottom bar)
-- must render the FULL console, not the status tile. The 344px roomy-gutter
-- threshold wrongly tiled every such zone; the compact-gutter threshold
-- (252px stock, v3 -- was 274px pre-v3) must not.
do
  local wzState = widgetDef.create()
  widgetDef.event(wzState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  local savedGetWindowSize = lcd.getWindowSize
  lcd.getWindowSize = function() return 784, 300 end
  widgetDef.paint(wzState)
  lcd.getWindowSize = savedGetWindowSize

  t.ok(not wzState.tileMode, "realistic widget zone (784x300) is NOT tile mode")
  local sawButton = false
  for _, r in ipairs(wzState.hitRegions) do
    if r.cmd then
      sawButton = true
      t.ok(r.h >= 2 * Theme.MIN_CELL_H, "300px-zone 2x2 button usable height (got " .. r.h .. ")")
      break
    end
  end
  t.ok(sawButton, "300px widget zone renders grid buttons")
end

-- ---- Task 5 fix (review Important 1): tile mode must be live DURING boot,
-- not just once boot finishes. Before the fix, state.tileMode was only
-- computed in paint()'s post-boot branch, so it stayed nil (falsy) for the
-- whole ~1.6s boot dwell regardless of window size -- a tile-sized widget
-- would happily consume (and act on) the boot-skip touch during that
-- window, exactly the interactive behavior tile mode is supposed to
-- prevent. Shrink the window BEFORE the very first paint/touch (still
-- booting) and confirm the touch is refused and boot is NOT skipped.
do
  local wState = widgetDef.create()
  t.eq(wState.boot.state, "config", "fresh widget state starts booting, not done")

  local savedGetWindowSize = lcd.getWindowSize
  lcd.getWindowSize = function() return 388, 132 end
  widgetDef.paint(wState)  -- first-ever paint, still booting, at tile size: must not error
  lcd.getWindowSize = savedGetWindowSize

  t.ok(wState.tileMode, "tile mode is computed correctly even during boot")

  local consumed = widgetDef.event(wState, EVT_TOUCH, TOUCH_START, 10, 10)
  t.ok(not consumed, "a tile-sized widget refuses (does not consume) a touch during boot")
  t.ok(wState.boot.state ~= "done", "boot is NOT skipped by a touch on a tile-sized widget")
end

-- ---- Task 5 fix (review Critical): registerWidget's `destroy` handler ------
-- Mirrors the close()-handler test further down almost exactly: destroy()
-- must reset the shared pipeline (zeroing published cmd/arg even though a
-- band was live) and flush any settings edit still sitting inside the
-- debounce window -- destroy is main.lua's `close` function reused
-- verbatim (asserted above via function identity), so this proves it
-- actually behaves that way when ETHOS invokes it as `destroy`, not just
-- that the two names happen to point at the same object.
do
  local dState = widgetDef.create()
  widgetDef.event(dState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(dState.boot.state, "done", "destroy test: boot skipped")
  widgetDef.paint(dState)  -- builds hitRegions for the default 'sounds' page

  local dRegion = nil
  for _, r in ipairs(dState.hitRegions) do
    if r.cmd then dRegion = r; break end
  end
  t.ok(dRegion ~= nil, "destroy test: at least one button hit-region present")
  local dcx, dcy = dRegion.x + dRegion.w // 2, dRegion.y + dRegion.h // 2
  widgetDef.event(dState, EVT_TOUCH, TOUCH_START, dcx, dcy)
  widgetDef.event(dState, EVT_TOUCH, TOUCH_END, dcx, dcy)
  widgetDef.wakeup(dState)  -- pipeline dequeues and asserts the band

  local dCmdSrc = { lastValue = nil }
  function dCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(dCmdSrc)
  t.ok(dCmdSrc.lastValue ~= 0, "destroy test: CMD source asserts a live band before destroy()")

  -- Simulate a settings edit still sitting inside the debounce window,
  -- exactly like the close()-handler test does below.
  dState.cfg.debugOverlay = not dState.cfg.debugOverlay
  dState.cfgDirty = true
  dState.cfgLastEdit = 0
  local writesBeforeDestroy = #savedWrites

  widgetDef.destroy(dState)

  sourceDefs.DroidixCmd.wakeup(dCmdSrc)
  t.eq(dCmdSrc.lastValue, RELEASED_IDLE, "destroy() returns the ladder to RELEASED even though a pulse was live")
  t.ok(not dState.pipe:busy(), "destroy() leaves the pipeline idle")
  t.eq(dState.pipe:pending(), 0, "destroy() discards anything queued/in-flight")
  t.eq(dState.cfgDirty, false, "destroy() flushed the pending dirty config")
  t.eq(#savedWrites, writesBeforeDestroy + 1, "destroy() actually wrote the pending config, not just cleared the flag")
  local savedOnDestroy = Config.deserialize(savedWrites[#savedWrites].content)
  t.eq(savedOnDestroy.debugOverlay, dState.cfg.debugOverlay,
    "the saved content reflects the edit that was pending at destroy() time")
end

-- ---- Protocol v2 (Task 2 review fix, Critical): tile-mode transition
-- mid-hold force-releases the wire, not left stranded until close() --------
-- event() refuses ALL events while state.tileMode (its own comment), so a
-- TOUCH_END arriving after the widget's zone shrinks into tile mode would
-- never reach endStateHold -- and wakeup() keeps ticking the pipeline
-- regardless, so the band would otherwise stay asserted indefinitely (only
-- close()/destroy() would ever clear it). paint()'s tile-entry branch (the
-- same place that already clears pressedId/hitRegions on a shrink) must
-- force-release any live hold the MOMENT tile mode engages.
do
  local tileHoldCommands = {
    { id = "th1", label = "Th1", kind = "state", slot = 33, page = "page1", at = 1, w = 2, h = 2 },
  }
  local seededContent = Config.serialize({ commands = tileHoldCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local thState = widgetDef.create()
  io.open = prevIoOpen

  widgetDef.event(thState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  widgetDef.paint(thState)  -- full-size window: builds hitRegions for page1

  local th1Region = nil
  for _, r in ipairs(thState.hitRegions) do
    if r.cmd and r.cmd.id == "th1" then th1Region = r end
  end
  t.ok(th1Region ~= nil, "tile-hold test: th1 hit-region present at full size")

  local tcx, tcy = th1Region.x + th1Region.w // 2, th1Region.y + th1Region.h // 2
  widgetDef.event(thState, EVT_TOUCH, TOUCH_START, tcx, tcy)  -- start the hold, no release yet

  local thCmdSrc = { lastValue = nil }
  function thCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(thCmdSrc)
  t.ok(thCmdSrc.lastValue ~= 0, "tile-hold test: band is live before the shrink")
  t.eq(thState.stateHoldId, "th1", "tile-hold test: stateHoldId names the live hold before the shrink")

  -- Shrink the window below the tile-mode threshold and repaint -- the same
  -- transition a live ETHOS screen-editor resize would trigger.
  local savedGetWindowSize = lcd.getWindowSize
  lcd.getWindowSize = function() return 388, 132 end
  widgetDef.paint(thState)
  lcd.getWindowSize = savedGetWindowSize

  t.ok(thState.tileMode, "tile-hold test: shrinking below the threshold engages tile mode")
  sourceDefs.DroidixCmd.wakeup(thCmdSrc)
  t.eq(thCmdSrc.lastValue, RELEASED_IDLE,
    "tile-hold test: paint()'s tile-entry branch force-released the hold -- CMD published back at idle")
  t.ok(thState.stateHoldId == nil, "tile-hold test: state.stateHoldId cleared by the forced release")
  t.ok(not thState.pipe:busy(), "tile-hold test: pipeline idle after the forced release")
  t.ok(thState.stateEngaged["th1"] == nil,
    "tile-hold test: the forced release does NOT flip the optimistic engaged flag (classified as a hold, not a tap)")

  -- A TOUCH_END that arrives AFTER the forced release (e.g. the user's
  -- finger finally lifts) must not crash and must leave everything exactly
  -- as idle as it already was -- tileMode still refuses it (nothing left to
  -- release), same "no interactive regions" contract as every other touch
  -- in tile mode.
  local consumed = widgetDef.event(thState, EVT_TOUCH, TOUCH_END, tcx, tcy)
  t.ok(not consumed, "tile-hold test: a trailing TOUCH_END in tile mode with no active hold is unconsumed")
  sourceDefs.DroidixCmd.wakeup(thCmdSrc)
  t.eq(thCmdSrc.lastValue, RELEASED_IDLE, "tile-hold test: still released after the trailing TOUCH_END")
  t.ok(not thState.pipe:busy(), "tile-hold test: pipeline still idle after the trailing TOUCH_END")

  widgetDef.destroy(thState)
end

-- Belt-and-braces companion: event()'s OWN defensive TOUCH_END-with-active-
-- hold exemption from the tile gate, exercised directly (paint() normally
-- already force-releases the hold the moment tileMode engages -- this
-- proves the second, independent guard also works on its own, for the edge
-- case where a TOUCH_END arrives before paint() has run again since the
-- shrink).
do
  local behCommands = {
    { id = "beh1", label = "Beh1", kind = "state", slot = 34, page = "page1", at = 1, w = 2, h = 2 },
  }
  local seededContent = Config.serialize({ commands = behCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local behState = widgetDef.create()
  io.open = prevIoOpen

  widgetDef.event(behState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  widgetDef.paint(behState)  -- full-size window: not tile mode yet

  local beh1Region = nil
  for _, r in ipairs(behState.hitRegions) do
    if r.cmd and r.cmd.id == "beh1" then beh1Region = r end
  end
  t.ok(beh1Region ~= nil, "belt-and-braces test: beh1 hit-region present at full size")
  local bcx, bcy = beh1Region.x + beh1Region.w // 2, beh1Region.y + beh1Region.h // 2
  widgetDef.event(behState, EVT_TOUCH, TOUCH_START, bcx, bcy)  -- start the hold

  local behCmdSrc = { lastValue = nil }
  function behCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(behCmdSrc)
  t.ok(behCmdSrc.lastValue ~= 0, "belt-and-braces test: band is live before the (simulated) shrink")

  -- Simulate "shrunk but paint() hasn't run again yet" directly -- tileMode
  -- flips true with stateHoldId still set, bypassing paint()'s own
  -- force-release entirely, so ONLY event()'s independent guard can save it.
  behState.tileMode = true

  local consumed = widgetDef.event(behState, EVT_TOUCH, TOUCH_END, bcx, bcy)
  t.ok(consumed, "belt-and-braces test: a TOUCH_END for a still-live hold IS consumed even while tileMode is true")
  sourceDefs.DroidixCmd.wakeup(behCmdSrc)
  t.eq(behCmdSrc.lastValue, RELEASED_IDLE, "belt-and-braces test: event()'s own guard released the rung")
  t.ok(behState.stateHoldId == nil, "belt-and-braces test: event()'s own guard cleared state.stateHoldId")
  t.ok(not behState.pipe:busy(), "belt-and-braces test: pipeline idle after event()'s own guard")

  -- A tap-classified release (elapsed 0ms -- no wakeup() tick ran between
  -- START and END) goes through the REAL endStateHold classification, so it
  -- DOES flip the optimistic engaged flag here -- unlike paint()'s forced
  -- hold-classified release above, this is a genuine touch-driven release.
  t.eq(behState.stateEngaged["beh1"], true,
    "belt-and-braces test: unlike the forced paint()-time release, a real TOUCH_END still tap-classifies normally")

  widgetDef.destroy(behState)
end

-- ---- create() / wakeup() / paint() / event() -------------------------------

-- Protocol v2 (Task 2b, spec §5b): the retired tab rail used to let a test
-- jump DIRECTLY to any page by tapping its own tab region; the header's
-- page-name hotspot instead only cycles FORWARD one page per tap
-- (cyclePageNameTap's own comment, main.lua). Shared helper for the many
-- scenarios below that need to land on a SPECIFIC page -- repeatedly taps
-- the hotspot (with a paint() between each tap, mirroring real usage) until
-- the router reaches `targetKey`, bounded by the page count so a bug can
-- never spin this into an infinite loop. Works with either the toolDef or
-- widgetDef registration (both share the exact same create/paint/event
-- functions, main.lua's own header comment).
local function navigateToPage(def, s, targetKey)
  def.paint(s)
  for _ = 1, #s.pages + 1 do
    if s.router.activeKey == targetKey then return end
    local region = nil
    for _, r in ipairs(s.hitRegions) do
      if r.pageName then region = r; break end
    end
    if not region then error("navigateToPage: no page-name hit-region present") end
    local cx, cy = region.x + region.w // 2, region.y + region.h // 2
    def.event(s, EVT_TOUCH, TOUCH_START, cx, cy)
    def.event(s, EVT_TOUCH, TOUCH_END, cx, cy)
    def.paint(s)
  end
  if s.router.activeKey ~= targetKey then
    error("navigateToPage: could not reach '" .. targetKey .. "', stuck on '" .. s.router.activeKey .. "'")
  end
end

local state = toolDef.create()
t.ok(state ~= nil, "create() returns state")
t.eq(state.boot.state, "config", "boot starts at config")

local bootDoneCount = 0
state.bus:on("bootDone", function() bootDoneCount = bootDoneCount + 1 end)

toolDef.wakeup(state)  -- one tick while still booting; must not error

-- ---- Boot sequence bar (Task 3) --------------------------------------------
-- While booting (state.boot.state ~= "done"), paint() must draw a segmented
-- progress bar: one block per App.BOOT_STATES entry EXCEPT "done" (4 of the
-- 5 states), each TH.BOOT_SEG_W wide. TICK_MS=20ms against a 400ms boot dwell
-- means the single wakeup() above hasn't advanced state.boot past "config"
-- yet, so this still exercises the boot-painting branch. A temporary
-- recording wrapper around lcd.drawFilledRectangle proves the blocks are
-- actually drawn, not just that paint() doesn't error.
do
  t.ok(state.boot.state ~= "done", "boot bar test: still booting at this point")
  local drawnWidths = {}
  local realDFR = lcd.drawFilledRectangle
  lcd.drawFilledRectangle = function(x, y, w, h)
    drawnWidths[#drawnWidths + 1] = w
    return realDFR(x, y, w, h)
  end
  toolDef.paint(state)
  lcd.drawFilledRectangle = realDFR

  local segCount = 0
  for _, w in ipairs(drawnWidths) do
    if w == Theme.BOOT_SEG_W then segCount = segCount + 1 end
  end
  t.ok(segCount >= #App.BOOT_STATES - 1,
    "boot paint draws >= " .. (#App.BOOT_STATES - 1) ..
    " segmented boot-bar blocks of BOOT_SEG_W width (got " .. segCount .. ")")
end

-- ---- Config-driven source resolution (Task 3) ------------------------------
-- acquireSources() runs unconditionally at the top of every wakeup(), even
-- during boot (see main.lua), so the single wakeup() above already exercised
-- it. Proves the configured (here: still-default) names are what actually
-- reach system.getSource() — the sharper proof that resolution reads
-- state.cfg.sources rather than a hardcoded literal comes later (the
-- pre-seeded-config scenario near the end of this file, which uses a name
-- that could only appear here via config).
t.ok(requestedSources["Voltage"], "batt1 acquired by configured name")
t.ok(requestedSources["SB"], "drive acquired by configured name")

-- Only EVT_TOUCH/TOUCH_START should skip the boot animation (fix-wave
-- finding 5). Before the fix, event() consumed EVERY category during boot
-- (returning true unconditionally), which would also swallow a non-touch
-- category — e.g. a hardware EXIT key — during the boot dwell, silently
-- preventing the tool from being closed while it's still booting.
local touchEndDuringBoot = toolDef.event(state, EVT_TOUCH, TOUCH_END, 5, 5)
t.ok(not touchEndDuringBoot, "TOUCH_END during boot is not consumed as a skip")
t.ok(state.boot.state ~= "done", "boot not skipped by TOUCH_END")

local nonTouchDuringBoot = toolDef.event(state, "EVT_KEY", "EXIT", 0, 0)
t.ok(not nonTouchDuringBoot,
  "a non-touch event category during boot is not consumed (e.g. a hardware EXIT key can still close the tool)")
t.ok(state.boot.state ~= "done", "boot not skipped by a non-touch-start event")

-- Any touch-down during boot skips the animation straight to "done" (brief's design)
-- and must announce "bootDone" the same as natural completion would.
local consumed = toolDef.event(state, EVT_TOUCH, TOUCH_START, 5, 5)
t.ok(consumed, "boot-skip tap consumed")
t.eq(state.boot.state, "done", "boot skipped to done")
t.eq(bootDoneCount, 1, "bootDone announced on tap-skip, same as natural completion")

toolDef.paint(state)  -- builds state.hitRegions for the active ("page1") page

local buttonRegion = nil
for _, r in ipairs(state.hitRegions) do
  if r.cmd then buttonRegion = r; break end
end
t.ok(buttonRegion ~= nil, "at least one button hit-region present after paint")

-- ---- Task 2 (arcade visual system): faceName threading + uppercase labels --
-- Every "page1"-page button was just painted for real (recordedButtonOpts,
-- populated by the dofile-time CP.drawButton wrapper above) -- prove BOTH
-- that main.lua resolves the seeded color mapping (ui/pages.lua's own
-- comment: sounds -> "orange", except "Random" -> "red") into
-- region.faceName/opts.faceName, and that every label CP.drawButton
-- actually receives is pre-uppercased (cmd.eyebrow), never the raw
-- mixed-case cmd.label.
do
  local beepRegion, randomRegion = nil, nil
  for _, r in ipairs(state.hitRegions) do
    if r.cmd and r.cmd.label == "Beep" then beepRegion = r end
    if r.cmd and r.cmd.label == "Random" then randomRegion = r end
  end
  t.ok(beepRegion ~= nil, "seeded 'Beep' sound region present")
  t.ok(randomRegion ~= nil, "seeded 'Random' sound region present")
  t.eq(beepRegion.faceName, "orange", "seeded 'Beep' sound resolves faceName 'orange' (sounds-page default)")
  t.eq(randomRegion.faceName, "red", "seeded 'Random' sound overrides the sounds-page default to 'red'")

  t.ok(recordedButtonOpts["BEEP"] ~= nil,
    "CP.drawButton recorded a call keyed by the uppercased 'BEEP' label (Task 2: labels pre-uppercased)")
  t.ok(recordedButtonOpts["Beep"] == nil,
    "no CP.drawButton call was recorded under the raw mixed-case 'Beep' label")
  t.eq(recordedButtonOpts["BEEP"].label, "BEEP", "CP.drawButton receives the pre-uppercased label verbatim")
  t.eq(recordedButtonOpts["BEEP"].faceName, "orange", "CP.drawButton actually receives faceName 'orange' for Beep")
  t.ok(recordedButtonOpts["BEEP"].latched == nil,
    "a momentary command's opts.latched is nil (not latched-kind), not a boolean that would render it dim")
  t.eq(recordedButtonOpts["RANDOM"].faceName, "red", "CP.drawButton actually receives faceName 'red' for Random")

  -- Broader sweep: every "page1"-page button's recorded draw call used its
  -- own cmd.label:upper() as opts.label, not just the two spot-checked above.
  local sweepCount = 0
  for _, r in ipairs(state.hitRegions) do
    if r.cmd then
      local upper = r.cmd.label:upper()
      t.ok(recordedButtonOpts[upper] ~= nil, "recorded a drawButton call for '" .. upper .. "'")
      t.eq(recordedButtonOpts[upper].label, upper, "'" .. upper .. "' drawButton call used the pre-uppercased label")
      sweepCount = sweepCount + 1
    end
  end
  t.ok(sweepCount > 0, "the uppercase-label sweep actually checked at least one button")
end

-- ---- Task 4 (grid-UI), RED group (a): grid-driven regions ------------------
-- Spot-check 2 of the seeded default "page1" buttons' hit-region rects
-- against an INDEPENDENTLY computed G.cellRect expectation, over the exact
-- same content area main.lua's own contentArea()/rebuildHitRegions build
-- (STRIP_H down to the bottom of the real stubbed window, simWinW x
-- simWinH -- Task 2b: no more tab rail eating the bottom RAIL_H px) --
-- proves rebuildHitRegions is actually grid-driven
-- (G.cellRect per cmd.at/w/h), not the old fixed 4x3 Comp.layoutGrid it
-- replaces.
do
  -- 2026-08-05: with Theme.STRIP_AT_BOTTOM the content area starts at y=0
  -- and the strip eats the LAST STRIP_H px instead of the first. Derived
  -- from the same flag main.lua's contentArea() reads, so this stays an
  -- independent recomputation rather than a copy of the shipped layout.
  local area = { x = 0, y = Theme.STRIP_AT_BOTTOM and 0 or Theme.STRIP_H,
                 w = simWinW, h = simWinH - Theme.STRIP_H }  -- Task 2b: no more RAIL_H term
  local defaults = Pages.defaultCommands()
  -- v3 (2026-08-04-droidix-v3-header): "Beep" (at=1, 3x3 hero) and
  -- "Whistle" (at=4, 2x3 standard) -- the varied-size default layout, not a
  -- uniform 2x2 -- both computed dynamically below via G.cellRect, so this
  -- spot-check doesn't itself hardcode either size.
  local snd1, snd2 = defaults[1], defaults[2]
  local expect1 = Grid.cellRect(area, snd1.at, snd1.w, snd1.h, Theme.GUTTER)
  local expect2 = Grid.cellRect(area, snd2.at, snd2.w, snd2.h, Theme.GUTTER)

  local region1, region2 = nil, nil
  for _, r in ipairs(state.hitRegions) do
    if r.cmd and r.cmd.id == snd1.id then region1 = r end
    if r.cmd and r.cmd.id == snd2.id then region2 = r end
  end
  t.ok(region1 ~= nil, "grid-driven regions: default 'Beep' button hit-region present")
  t.ok(region2 ~= nil, "grid-driven regions: default 'Whistle' button hit-region present")
  t.eq(region1.x, expect1.x, "grid-driven regions: Beep rect.x matches G.cellRect(at=1)")
  t.eq(region1.y, expect1.y, "grid-driven regions: Beep rect.y matches G.cellRect(at=1)")
  t.eq(region1.w, expect1.w, "grid-driven regions: Beep rect.w matches G.cellRect(at=1)")
  t.eq(region1.h, expect1.h, "grid-driven regions: Beep rect.h matches G.cellRect(at=1)")
  t.eq(region2.x, expect2.x, "grid-driven regions: Whistle rect.x matches G.cellRect(at=3)")
  t.eq(region2.y, expect2.y, "grid-driven regions: Whistle rect.y matches G.cellRect(at=3)")
  t.ok(region2.x > region1.x, "grid-driven regions: second band-1 button sits to the right of the first")
end

-- ---- Protocol v2 (Task 2b, spec §5b): grid gets the freed 32px ------------
-- The retired tab rail used to eat Theme.RAIL_H(32) px off the bottom of
-- the content area (contentArea/gridGapFor's OLD formula, `h - STRIP_H -
-- RAIL_H`); with it gone, content area is `h - STRIP_H` only -- a real,
-- measurable growth, not just "the test's own copy of the formula changed
-- to match". Proven two ways: (1) the content area's own height grows by
-- EXACTLY Theme.RAIL_H (the legacy constant itself, still defined -- theme
-- lua's own comment on why), independent of main.lua's internals; (2) a
-- REAL 2x2 button's hit-region height, read off the live state.hitRegions,
-- is taller than what the OLD (rail-subtracting) formula would have
-- produced for the exact same window.
do
  local oldEraHeight = simWinH - Theme.STRIP_H - Theme.RAIL_H  -- the retired formula, expressed via the legacy constant
  local newEraHeight = simWinH - Theme.STRIP_H                 -- Task 2b's own contentArea formula
  t.eq(newEraHeight - oldEraHeight, Theme.RAIL_H,
    "grid growth: content area height grew by EXACTLY the retired rail's own Theme.RAIL_H (32px)")

  local oldEraArea = { x = 0, y = Theme.STRIP_H, w = simWinW, h = oldEraHeight }
  local newEraArea = { x = 0, y = Theme.STRIP_H, w = simWinW, h = newEraHeight }
  local defaults = Pages.defaultCommands()
  -- A default 2x2 mood button (page3, moods) -- any 2x2 default would do;
  -- picked for a plain, unambiguous w=2 h=2 span (unlike page1's varied-size
  -- hero layout).
  local mood1 = nil
  for _, d in ipairs(defaults) do
    if d.id == "mood1" then mood1 = d end
  end
  t.ok(mood1 ~= nil, "grid growth: sanity, default 'mood1' command found")
  local oldEraRect = Grid.cellRect(oldEraArea, mood1.at, mood1.w, mood1.h, Theme.GUTTER)
  local newEraRect = Grid.cellRect(newEraArea, mood1.at, mood1.w, mood1.h, Theme.GUTTER)
  t.ok(newEraRect.h > oldEraRect.h,
    "grid growth: a 2x2 button's cell height increases now that the rail's 32px is freed " ..
    "(old=" .. oldEraRect.h .. " new=" .. newEraRect.h .. ")")

  -- Cross-check against the REAL live hit-region (state, the file-wide
  -- shared state, is already on page1 -- use any of its own 2x2 default
  -- buttons instead, same comparison).
  local snd6 = nil
  for _, d in ipairs(defaults) do
    if d.id == "snd6" then snd6 = d end  -- "Grumble", a plain 2x2 default sound button
  end
  t.ok(snd6 ~= nil and snd6.w == 2 and snd6.h == 2, "grid growth: sanity, default 'snd6' is a plain 2x2 button")
  local liveRegion = nil
  for _, r in ipairs(state.hitRegions) do
    if r.cmd and r.cmd.id == "snd6" then liveRegion = r end
  end
  t.ok(liveRegion ~= nil, "grid growth: live 'snd6' hit-region present")
  local oldEraSnd6Rect = Grid.cellRect(oldEraArea, snd6.at, snd6.w, snd6.h, Theme.GUTTER)
  t.eq(liveRegion.h, Grid.cellRect(newEraArea, snd6.at, snd6.w, snd6.h, Theme.GUTTER).h,
    "grid growth: the REAL live hit-region height matches the new (rail-free) formula")
  t.ok(liveRegion.h > oldEraSnd6Rect.h,
    "grid growth: the REAL live hit-region is taller than what the OLD (rail-subtracting) formula " ..
    "would have produced for the same window (old=" .. oldEraSnd6Rect.h .. " live=" .. liveRegion.h .. ")")
end

-- ---- Task 5: icon mask pipeline --------------------------------------------
-- state.iconCache is keyed by filename and shared by BOTH call sites that
-- ever load an icon: per-page button icons (rebuildHitRegions, which only
-- runs on a page change -- see the "Hit-region caching" test further down)
-- and the gear hotspot (paint(), called on EVERY frame regardless of
-- whether hitRegions rebuilt). The gear is the sharper proof of the cache
-- itself, since its call site is NOT gated by a page-change precondition --
-- if the cache didn't work, repeated paints alone would reveal it.
do
  local iState = widgetDef.create()
  widgetDef.event(iState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(iState.boot.state, "done", "icon test: boot skipped")

  local loadCalls = {}  -- filename -> invocation count
  local realLoadMask = lcd.loadMask
  lcd.loadMask = function(path)
    local filename = path:match("([^/]+)$")
    loadCalls[filename] = (loadCalls[filename] or 0) + 1
    return realLoadMask(path)
  end

  widgetDef.paint(iState)
  widgetDef.paint(iState)
  widgetDef.paint(iState)
  lcd.loadMask = realLoadMask

  t.eq(loadCalls["gear-32.png"], 1,
    "icon cache: gear-32.png loadMask'd exactly once across 3 repeated paints (per-paint call site, not gated by a hitRegions rebuild)")

  -- Shrink-only size selection, spot-checked against the default 'sounds'
  -- page's "Beep" button (icon="speaker") at the test's stubbed 784x426
  -- window -- independently computed via the same G.cellRect math the
  -- "grid-driven regions" block above already trusts, rather than reaching
  -- into main.lua's own (unexported) size-selection helper.
  --
  -- v3 (2026-08-04-droidix-v3-header): the size RULE itself changed --
  -- main.lua's iconSizeFor now shares CP.iconSizeFor(th, faceW, faceH)
  -- (theme.lua's TH.ICON_LARGE_MIN/ICON_SIZE_LARGE) with CP.drawButton's own
  -- fallback, rather than a separately-derived ICON_PAD-based interior
  -- margin -- faceW/faceH are the button rect narrowed by BEZEL_INSET on
  -- each side (CP.drawButton's own fx/fy/fw/fh), mirrored here.
  -- 2026-08-05: with Theme.STRIP_AT_BOTTOM the content area starts at y=0
  -- and the strip eats the LAST STRIP_H px instead of the first. Derived
  -- from the same flag main.lua's contentArea() reads, so this stays an
  -- independent recomputation rather than a copy of the shipped layout.
  local area = { x = 0, y = Theme.STRIP_AT_BOTTOM and 0 or Theme.STRIP_H,
                 w = simWinW, h = simWinH - Theme.STRIP_H }  -- Task 2b: no more RAIL_H term
  local beepDef = Pages.defaultCommands()[1]
  t.eq(beepDef.icon, "speaker", "icon test: default 'Beep' command carries icon='speaker'")
  local beepRect = Grid.cellRect(area, beepDef.at, beepDef.w, beepDef.h, Theme.GUTTER)
  local faceW = beepRect.w - 2 * Theme.BEZEL_INSET
  local faceH = beepRect.h - 2 * Theme.BEZEL_INSET
  local expectSize = Comp.iconSizeFor(Theme, faceW, faceH)
  local expectFilename = "speaker-" .. expectSize .. ".png"
  t.eq(loadCalls[expectFilename], 1,
    "icon cache: Beep's icon resolves to the shrink-only-selected size (" .. expectFilename .. "), loaded exactly once")

  local beepRegion = nil
  for _, r in ipairs(iState.hitRegions) do
    if r.cmd and r.cmd.id == beepDef.id then beepRegion = r end
  end
  t.ok(beepRegion ~= nil, "icon test: Beep hit-region present")
  t.ok(beepRegion.iconMask ~= nil, "icon test: Beep's hit-region carries a loaded iconMask")
end

-- A universally-failing loadMask must never crash paint(), and a filename
-- that already failed once must never be re-attempted on a later paint --
-- pcall-guarded; `false` cached distinctly from `nil` ("never attempted").
do
  local fState = widgetDef.create()
  widgetDef.event(fState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip

  local failCalls = 0
  local realLoadMask = lcd.loadMask
  lcd.loadMask = function(_) failCalls = failCalls + 1; return nil end

  local ok1 = pcall(widgetDef.paint, fState)
  local ok2 = pcall(widgetDef.paint, fState)
  local ok3 = pcall(widgetDef.paint, fState)
  lcd.loadMask = realLoadMask

  t.ok(ok1 and ok2 and ok3, "icon test: a universally-failing loadMask never crashes paint()")
  t.eq(failCalls, 2,
    "icon test: exactly 2 distinct icon filenames attempted (gear-32.png once + Beep's speaker size once), never retried across 3 paints")

  local beepRegion = nil
  for _, r in ipairs(fState.hitRegions) do
    if r.cmd and r.cmd.id == "snd1" then beepRegion = r end
  end
  t.ok(beepRegion ~= nil, "icon test: hit-regions still built even when every icon load fails")
  t.eq(beepRegion.iconMask, nil,
    "icon test: a failed icon load leaves iconMask nil (button still renders, icon-less/label-only)")
end

-- Boot-screen emblem: guarded lcd.loadBitmap/lcd.drawBitmap (the shared
-- lcd stub deliberately omits both, matching a plausible minimal host
-- surface -- every OTHER boot-paint call in this file already proves that
-- absence doesn't crash paint()). This block proves the other half: when
-- they ARE available, main.lua actually uses them -- one loadBitmap call
-- cached across repeated boot paints, one drawBitmap call per paint at a
-- FIXED theme-driven size (the emblem is not scaled to window size, unlike
-- the wordmark/segment bar).
do
  local eState = widgetDef.create()
  t.eq(eState.boot.state, "config", "emblem test: fresh widget still booting")

  local bitmapCalls = {}
  local drawCalls = {}
  local sentinelBitmap = { stub = "emblem-bitmap" }
  lcd.loadBitmap = function(path)
    bitmapCalls[#bitmapCalls + 1] = path
    return sentinelBitmap
  end
  lcd.drawBitmap = function(x, y, bmp, w, h)
    drawCalls[#drawCalls + 1] = { x = x, y = y, bmp = bmp, w = w, h = h }
  end

  widgetDef.paint(eState)  -- still booting, non-tile window (784x426)
  widgetDef.paint(eState)
  widgetDef.paint(eState)

  lcd.loadBitmap = nil
  lcd.drawBitmap = nil

  t.eq(#bitmapCalls, 1, "emblem: loadBitmap called exactly once across 3 boot paints (cached, not per-paint)")
  t.ok(bitmapCalls[1]:find("droidix%-emblem%.png") ~= nil, "emblem: loads droidix-emblem.png")
  t.eq(#drawCalls, 3, "emblem: drawBitmap called once per boot paint once loaded (the DRAW isn't cached, only the load)")
  t.eq(drawCalls[1].bmp, sentinelBitmap, "emblem: draws the cached bitmap handle")
  t.eq(drawCalls[1].w, Theme.BOOT_EMBLEM_SIZE, "emblem: fixed width from theme constant")
  t.eq(drawCalls[1].h, Theme.BOOT_EMBLEM_SIZE, "emblem: fixed height from theme constant")
end

-- A fake Source object standing in for the radio's DroidixCmd source, so we can
-- read the published value the same way the real mixer/channel monitor would.
local cmdSrc = { lastValue = nil }
function cmdSrc:value(x) self.lastValue = x end

sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.eq(cmdSrc.lastValue, RELEASED_IDLE, "ladder sits at RELEASED before any press")

local cx = buttonRegion.x + buttonRegion.w // 2
local cy = buttonRegion.y + buttonRegion.h // 2
local pressed = toolDef.event(state, EVT_TOUCH, TOUCH_START, cx, cy)
t.ok(pressed, "button tap consumed")
t.eq(state.pressedId, buttonRegion.cmd.id, "pressedId set to tapped command")

toolDef.event(state, EVT_TOUCH, TOUCH_END, cx, cy)
t.ok(state.pressedId == nil, "pressedId cleared on TOUCH_END")

toolDef.wakeup(state)  -- pipeline dequeues the press and asserts the band value
sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.ok(cmdSrc.lastValue ~= 0, "CMD source asserts a non-zero band mid-pulse")

-- v3 (2026-08-04-droidix-v3-header): status.pageCount/pageIdx/posText
-- (the strip's old "n / m" position line) are REMOVED -- they existed only
-- to feed status-strip content CP.drawStatusStrip no longer draws. No
-- source ever acquired (system.getSource is nil-stubbed for the whole file
-- up to this point) means status.signalLevel lands on 0 (nil-safe "no
-- signal" default, signalLevelFor's own nil guard).
t.eq(state.status.signalLevel, 0, "status.signalLevel is 0 with no RSSI source acquired")

-- batt2 must be wired symmetrically with batt1 (both sources nil-stubbed here,
-- so both classifiers should land on "ok" via telem.lua's nil-guard) — this
-- fails before the fix because wakeup() never populated st.batt2State at all.
t.eq(state.status.batt1State, "ok", "batt1 classified with no source acquired")
t.eq(state.status.batt2State, "ok", "batt2 classified with no source acquired (was dead code)")

-- Task 3: status-strip wiring. batt1/batt2Missing must be true when no
-- source was ever acquired (system.getSource is nil-stubbed for the whole
-- file up to this point).
t.eq(state.status.batt1Missing, true, "batt1Missing true with no source acquired")
t.eq(state.status.batt2Missing, true, "batt2Missing true with no source acquired")

for _ = 1, 20 do toolDef.wakeup(state) end  -- clear PULSE_MS(150) + IDLE_GAP_MS(100) at TICK_MS=20
sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.eq(cmdSrc.lastValue, RELEASED_IDLE, "ladder returns to RELEASED after the pulse completes")
t.ok(not state.pipe:busy(), "pipeline idle again")

toolDef.paint(state)  -- final repaint must not error either

-- v3 (2026-08-04-droidix-v3-header): status.stripText (the strip's old
-- "RSSI xx   m:ss" line) is REMOVED entirely -- status.signalLevel (the
-- signal-bar bucket that replaces it) is still 0 here, unchanged by the
-- command pulse activity above (no RSSI source acquired throughout this
-- fixture).
t.eq(state.status.signalLevel, 0, "status.signalLevel still 0 post-pulse (no RSSI source acquired)")

-- ---- fix-wave finding 6 (trivial): CAUTION baseline runs full width ------
-- The approved mockup draws the identity-line baseline across the ENTIRE
-- status-strip width, INCLUDING under the gear slot (tools/mockup.py's
-- draw_redesign draws the baseline full-W BEFORE the gear column is erased
-- to hull, and that erasure stops short of the baseline's own rows) --
-- Comp.drawStatusStrip only ever sees the NARROWED rect (W - gearRect.w), so
-- paint() must fill in the missing baseline segment over the gear box
-- itself.
do
  local rects = {}
  local curColor = nil
  local realColor = lcd.color
  local realDFR = lcd.drawFilledRectangle
  lcd.color = function(c) curColor = c; realColor(c) end
  lcd.drawFilledRectangle = function(x, y, w, h)
    rects[#rects + 1] = { x = x, y = y, w = w, h = h, color = curColor }
    return realDFR(x, y, w, h)
  end
  toolDef.paint(state)
  lcd.color = realColor
  lcd.drawFilledRectangle = realDFR

  -- v3 (2026-08-04-droidix-v3-header): gearBoxRect's own width CHANGED from
  -- the derived GEAR_SIZE+2*ICON_PAD to the fixed TH.GEAR_SLOT_W mockup
  -- literal -- see gearBoxRect's own comment in main.lua.
  local gearW = Theme.GEAR_SLOT_W
  local gearX = simWinW - gearW
  -- 2026-08-05: the identity line hugs the edge facing the CONTENT -- the
  -- strip's top when the strip sits at the bottom of the window, its own
  -- bottom when it's a top header (same rule components.lua's own half of
  -- this line follows).
  local expectBaselineY = Theme.STRIP_AT_BOTTOM
    and (simWinH - Theme.STRIP_H)
    or (Theme.STRIP_H - Theme.STRIP_BASELINE_H)
  local found = nil
  for _, r in ipairs(rects) do
    if r.x == gearX and r.w == gearW and r.h == Theme.STRIP_BASELINE_H
      and r.y == expectBaselineY then
      found = r
    end
  end
  t.ok(found ~= nil, "paint() fills the CAUTION baseline under the gear slot too (full-width identity line)")
  t.eq(found.color, state.palette.accent, "the gear-slot baseline segment is pal.accent (CAUTION), matching the strip's own")
end

-- ---- Hit-region caching (fix-wave finding 2b) ------------------------------
-- A repaint of the SAME active page must reuse the existing per-region
-- tables, not reallocate them — rebuild only happens when router.activeKey
-- changes. Before the fix, every paint() call replaced state.hitRegions[1]
-- (and every other region) with a brand-new table literal.
local cachedRegion = state.hitRegions[1]
toolDef.paint(state)
t.ok(state.hitRegions[1] == cachedRegion,
  "hit-region table reused across same-page repaints (no per-paint reallocation)")

-- ---- close(): registered handler must reset outputs and flush cfg --------
-- (Fix-wave finding 1, CRITICAL: registerSystemTool's close is a documented
-- optional field — docs/luadoc/namespacesystem.html — and had no handler at
-- all. Closing the tool mid-pulse would leave out.cmd frozen at a live band
-- value forever, and any settings edit still inside the 500ms debounce
-- window would be lost.)
t.ok(type(toolDef.close) == "function", "close handler registered")

-- Navigate to page3 (sliders live there in the default set) and tap
-- partway along a slider: a PROPORTIONAL command publishes a non-zero ARG
-- (unlike the MOMENTARY sounds button pressed earlier, whose arg is always
-- 0), so this exercises close() resetting BOTH out.cmd and out.arg from
-- genuinely live values. Protocol v2 (Task 2b, spec §5b): navigated via the
-- page-name hotspot's forward cycle now (navigateToPage), not a direct tab
-- tap -- the tab rail itself is retired.
navigateToPage(toolDef, state, "page3")
t.eq(state.router.activeKey, "page3", "navigated to page3 via the page-name hotspot")
do
  -- Window-size regression (RC6 sim finding, historical): the OLD tab rail
  -- had to sit at the bottom of the ACTUAL window (getWindowSize), not the
  -- physical panel height -- hardcoding Theme.SCREEN_H painted it off-screen
  -- under ETHOS's title bar. That rail is gone (Task 2b) -- the equivalent
  -- guard now is the page-name hotspot itself sitting fully inside the
  -- drawable window's HEADER (not the physical panel's).
  local pageNameRegion = nil
  for _, r in ipairs(state.hitRegions) do
    if r.pageName then pageNameRegion = r; break end
  end
  t.ok(pageNameRegion ~= nil, "page-name hit-region present")
  t.ok(pageNameRegion.y >= 0 and pageNameRegion.y + pageNameRegion.h <= simWinH,
    "page-name hotspot fully inside the real drawable window (426), not the physical panel (480)")
end

local sliderRegion = nil
for _, r in ipairs(state.hitRegions) do
  if r.slider then sliderRegion = r; break end
end
t.ok(sliderRegion ~= nil, "at least one slider hit-region present")
-- Tap 3/4 of the way along the track for a healthy non-zero percent.
local scx = sliderRegion.x + (sliderRegion.w * 3) // 4
local scy = sliderRegion.y + sliderRegion.h // 2
toolDef.event(state, EVT_TOUCH, TOUCH_START, scx, scy)
toolDef.event(state, EVT_TOUCH, TOUCH_END, scx, scy)
-- Protocol v3: this slider sits in bank 2, so the press first parks the
-- bank and waits out BANK_SETTLE_MS with the ladder RELEASED; the rung
-- asserts a few ticks later. Tick past that before asserting anything.
for _ = 1, 6 do toolDef.wakeup(state) end   -- 6 * 20ms = 120ms > BANK_SETTLE_MS
sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.ok(cmdSrc.lastValue ~= 0 and cmdSrc.lastValue ~= RELEASED_IDLE,
  "CMD source asserts a live rung again before close() (not idle, not RELEASED)")

-- v3 (2026-08-04-droidix-v3-header): status.pageIdx/pageCount/posText are
-- REMOVED (see this file's earlier v3 comment) -- state.router.activeKey
-- (navigated to "page3" just above, via navigateToPage) is the primary
-- page-position tracking; the header's page-name slot reads it indirectly
-- through status.pageName (Task 2b's own wakeup()-cached "posText pattern"
-- revival), independent of the rest of this per-tick bookkeeping.

local argSrc = { lastValue = nil }
function argSrc:value(x) self.lastValue = x end
sourceDefs.DroidixArg.wakeup(argSrc)
t.ok(argSrc.lastValue ~= 0, "ARG source asserts a live value again before close()")

-- Simulate a settings edit still sitting inside the debounce window. close()
-- must flush it unconditionally (it doesn't check cfgLastEdit/debounce
-- timing at all — only wakeup()'s periodic check does), so the exact
-- cfgLastEdit value here doesn't matter; only cfgDirty does.
state.cfg.debugOverlay = not state.cfg.debugOverlay
state.cfgDirty = true
state.cfgLastEdit = 0
-- Task 5 fix: no longer literally the first save in the file (the new
-- destroy()-handler test above, on its own independent widget state,
-- already produced one) — compare against a "before" snapshot like the
-- scenario blocks further down do, instead of an absolute index.
local writesBeforeClose = #savedWrites

toolDef.close(state)

sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.eq(cmdSrc.lastValue, RELEASED_IDLE, "close() returns the ladder to RELEASED even though a pulse was live")
sourceDefs.DroidixArg.wakeup(argSrc)
t.eq(argSrc.lastValue, require("commands").sourceUnits(0),
  "close() resets ARG to idle (0%, published in source units) even though a pulse was live")
t.ok(not state.pipe:busy(), "close() leaves the pipeline idle")
t.eq(state.pipe:pending(), 0, "close() discards anything queued/in-flight")

t.eq(state.cfgDirty, false, "close() flushed the pending dirty config")
t.eq(#savedWrites, writesBeforeClose + 1, "close() actually wrote the pending config, not just cleared the flag")
local savedOnClose = Config.deserialize(savedWrites[#savedWrites].content)
t.eq(savedOnClose.debugOverlay, state.cfg.debugOverlay,
  "the saved content reflects the edit that was pending at close() time")

-- ---- Protocol v2 (Task 2 review fix, Minor): close() mid-STATE-HOLD -------
-- Mirrors the momentary/proportional close() test just above, but for a
-- state-kind command whose hold is still asserting (TOUCH_START, no
-- TOUCH_END) when close() runs -- pipe:reset() (pipeline.lua's own
-- contract, already unit-tested there for exactly this case) clears an
-- asserting hold same as any other in-flight command, and close() itself
-- additionally clears state.stateHoldId (its own hygiene-clear comment).
-- Isolated state (own create()), not the file-wide `state` -- this leaves
-- its hold live right up to close(), and the file-wide `state` is still
-- needed intact by the sections below.
do
  local chCommands = {
    { id = "ch1", label = "Ch1", kind = "state", slot = 33, page = "page1", at = 1, w = 2, h = 2 },
  }
  local seededContent = Config.serialize({ commands = chCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local chState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(chState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(chState)

  local ch1Region = nil
  for _, r in ipairs(chState.hitRegions) do
    if r.cmd and r.cmd.id == "ch1" then ch1Region = r end
  end
  t.ok(ch1Region ~= nil, "close-mid-hold test: ch1 hit-region present")

  local ccx, ccy = ch1Region.x + ch1Region.w // 2, ch1Region.y + ch1Region.h // 2
  toolDef.event(chState, EVT_TOUCH, TOUCH_START, ccx, ccy)  -- start the hold; deliberately no TOUCH_END

  local chCmdSrc = { lastValue = nil }
  function chCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(chCmdSrc)
  t.ok(chCmdSrc.lastValue ~= 0, "close-mid-hold test: band is live before close()")
  t.ok(chState.pipe:busy(), "close-mid-hold test: pipeline busy (holding) before close()")
  t.eq(chState.stateHoldId, "ch1", "close-mid-hold test: stateHoldId names the live hold before close()")

  toolDef.close(chState)

  sourceDefs.DroidixCmd.wakeup(chCmdSrc)
  t.eq(chCmdSrc.lastValue, RELEASED_IDLE, "close-mid-hold test: close() resets ladder to RELEASED even though a state hold was live")
  local chArgSrc = { lastValue = nil }
  function chArgSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixArg.wakeup(chArgSrc)
  t.eq(chArgSrc.lastValue, require("commands").sourceUnits(0),
    "close-mid-hold test: close() resets ARG to idle (0%, in source units) too")
  t.ok(not chState.pipe:busy(), "close-mid-hold test: close() leaves the pipeline idle")
  t.eq(chState.pipe:pending(), 0, "close-mid-hold test: close() discards the in-flight hold")
  t.ok(chState.stateHoldId == nil, "close-mid-hold test: close() clears state.stateHoldId")
end

-- ---- Protocol v2 (Task 2, spec §1, Global Constraints): state buttons are
-- real press-duration holds ------------------------------------------------
-- Supersedes Task 1's "tap=pulse, simple local toggle" placeholder: every
-- "page3" button is kind=state (ui/pages.lua) and now asserts its CMD band
-- CONTINUOUSLY from TOUCH_START, via the pipeline's hold state machine
-- (pipeline.lua, fully unit-tested there -- this proves main.lua's own
-- wiring onto it), until TOUCH_END. No mode channel exists any more at all
-- (out.modeA/out.modeB and DroidixModeA/DroidixModeB are gone entirely --
-- see the registration test near the top of this file).
-- Protocol v2 (Task 2b, spec §5b): navigated via the page-name hotspot's
-- forward cycle now (navigateToPage), not a direct tab tap.
navigateToPage(toolDef, state, "page3")
t.eq(state.router.activeKey, "page3", "switched to the page3 (Extras) page")

local moodRegions = {}
for _, r in ipairs(state.hitRegions) do
  -- page3 mixes moods (state) and sliders (proportional) -- filter to the
  -- state-kind ones specifically.
  if r.cmd and r.cmd.kind == "state" then moodRegions[#moodRegions + 1] = r end
end
t.ok(#moodRegions >= 2, "at least two state-kind mood button hit-regions present")
local regionA, regionB = moodRegions[1], moodRegions[2]

local function centerOf(region)
  return region.x + region.w // 2, region.y + region.h // 2
end

-- A fresh, single-touch tap: release immediately (no wakeup() tick in
-- between -- elapsed press duration is exactly 0ms), well under
-- HOLD_CLASSIFY_MS(400) -- so this classifies as a TAP every time.
local function tap(region)
  local cx, cy = centerOf(region)
  toolDef.event(state, EVT_TOUCH, TOUCH_START, cx, cy)
  toolDef.event(state, EVT_TOUCH, TOUCH_END, cx, cy)
end

t.ok(state.stateEngaged[regionA.cmd.id] == nil, "mood button A starts un-engaged")

-- TOUCH_START alone (no release yet) must assert the band IMMEDIATELY --
-- pipe:holdStart() asserts synchronously when the pipeline is already idle
-- (pipeline.lua's own contract), no wakeup() tick required, unlike the old
-- queued-pulse press path.
local acx, acy = centerOf(regionA)
toolDef.event(state, EVT_TOUCH, TOUCH_START, acx, acy)
sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.ok(cmdSrc.lastValue ~= 0, "TOUCH_START on a state button asserts its CMD band immediately (hold, not a queued pulse)")
t.ok(state.pipe:busy(), "the pipeline is busy (holding) while the state button is held down")

-- Holds have no fixed duration -- many ticks pass with no wakeup()-driven
-- change, unlike a momentary's fixed PULSE_MS pulse.
for _ = 1, 10 do toolDef.wakeup(state) end
sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.ok(cmdSrc.lastValue ~= 0, "the band stays asserted across many ticks while still held (no fixed pulse duration)")

-- TOUCH_END within HOLD_CLASSIFY_MS (elapsed 0ms here, no wakeup() ticks
-- advanced the clock between START and END) classifies as a TAP: the band
-- deasserts immediately AND the local optimistic engaged flag flips on.
toolDef.event(state, EVT_TOUCH, TOUCH_END, acx, acy)
sourceDefs.DroidixCmd.wakeup(cmdSrc)
t.eq(cmdSrc.lastValue, RELEASED_IDLE, "TOUCH_END deasserts the band immediately (holdEnd, not a lingering pulse)")
t.eq(state.stateEngaged[regionA.cmd.id], true, "a tap-classified release toggles the local engaged flag on")
t.eq(state.stateUnconfirmed[regionA.cmd.id], true,
  "a tap-classified toggle is marked unconfirmed (no feedbackBit configured on the default moods)")

-- Independence (kept from Task 1's own proof): engaging button B must NOT
-- disengage button A -- every state button toggles independently, there is
-- no mode-A/mode-B-style exclusivity.
tap(regionB)
t.eq(state.stateEngaged[regionB.cmd.id], true, "tapping a second mood button engages it too")
t.eq(state.stateEngaged[regionA.cmd.id], true,
  "engaging a second state button does NOT disengage the first (independent, not exclusive)")

-- A second tap on the SAME button toggles it back off.
tap(regionA)
t.eq(state.stateEngaged[regionA.cmd.id], false, "a second tap on the same state button toggles it back off")

-- ---- A genuine HOLD (>= HOLD_CLASSIFY_MS) does NOT flip the local
-- optimistic flag -- Global Constraints scopes the optimistic flip to a
-- TAP-classified release only. ---------------------------------------------
do
  t.eq(state.stateEngaged[regionA.cmd.id], false, "hold test: regionA starts un-engaged (from the tap-off above)")
  toolDef.event(state, EVT_TOUCH, TOUCH_START, acx, acy)
  -- Advance the clock well past HOLD_CLASSIFY_MS(400) while still held --
  -- 25 ticks at TICK_MS(20ms fallback) = 500ms.
  for _ = 1, 25 do toolDef.wakeup(state) end
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  t.ok(cmdSrc.lastValue ~= 0, "hold test: band still asserted after 500ms of holding")
  toolDef.event(state, EVT_TOUCH, TOUCH_END, acx, acy)
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  t.eq(cmdSrc.lastValue, RELEASED_IDLE, "hold test: band deasserts on release regardless of classification")
  t.eq(state.stateEngaged[regionA.cmd.id], false,
    "hold test: a hold-classified (>= 400ms) release does NOT flip the local optimistic engaged flag")
end

-- ---- A rejected second holdStart (another state hold already in flight)
-- gives the distinct reject haptic and never disturbs the first hold's own
-- band -- pipeline.lua's own contract ("holds never queue behind each
-- other"), exercised here through main.lua's REAL event()/startStateHold
-- wiring rather than calling pipe:holdStart() directly. ---------------------
do
  local hapticCalls = {}
  local realHaptic = system.playHaptic
  system.playHaptic = function(pattern) hapticCalls[#hapticCalls + 1] = pattern end

  local bcx, bcy = centerOf(regionB)
  toolDef.event(state, EVT_TOUCH, TOUCH_START, acx, acy)  -- regionA holds
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  local bandA = cmdSrc.lastValue
  t.ok(bandA ~= 0, "reject test: regionA's hold asserts its band")

  toolDef.event(state, EVT_TOUCH, TOUCH_START, bcx, bcy)  -- regionB while A is still held: rejected
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  t.eq(cmdSrc.lastValue, bandA, "reject test: a second concurrent state hold never disturbs the first hold's own band")
  t.eq(state.stateHoldId, regionA.cmd.id, "reject test: state.stateHoldId still names the FIRST (accepted) hold")

  local sawReject = false
  for _, p in ipairs(hapticCalls) do
    if p == "- . -" then sawReject = true end
  end
  t.ok(sawReject, "reject test: the distinct reject haptic pattern fired for the rejected second hold")

  toolDef.event(state, EVT_TOUCH, TOUCH_END, acx, acy)  -- release regionA cleanly
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  t.eq(cmdSrc.lastValue, RELEASED_IDLE, "reject test: releasing the first (accepted) hold still deasserts cleanly")
  t.ok(not state.pipe:busy(), "reject test: pipeline idle again after the accepted hold's own release")

  system.playHaptic = realHaptic
end

-- Reopening the tool starts every state button un-engaged again -- no
-- cross-reopen persistence.
local reopened = toolDef.create()
t.ok(next(reopened.stateEngaged) == nil, "reopening the tool starts with no state button engaged (session-local only)")
toolDef.close(reopened)

-- ---- Fix-wave finding 1 (Important): a state tap that lands WHILE a
-- momentary pulse is still in flight must still reach the wire, in order,
-- once pipeline.lua's holdEnd() converts a cancelled-PENDING hold into a
-- queued pulse instead of silently dropping it -- main.lua's own
-- endStateHold flips the optimistic display for a tap-classified release
-- regardless of pipeline state, so before this fix the screen could show
-- "engaged" while nothing was ever actually sent. Needs a page mixing a
-- momentary AND a state command -- the default starter set never does
-- (sounds/moves are momentary-only, extras is moods(state)+
-- sliders(proportional), never mixed with a momentary) -- so this uses a
-- small custom cfg.commands, incidentally also proving the "kinds mix
-- freely on any page" spec claim. ------------------------------------------
do
  local mixedContent = Config.serialize({
    commands = {
      { id = "mtap1", kind = "momentary", label = "MTAP1", page = "page1", slot = 1 },
      { id = "stap1", kind = "state", label = "STAP1", page = "page1", slot = 2 },
    },
  })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return mixedContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local mxState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(mxState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(mxState.boot.state, "done", "mixed-page test: boot skipped")
  toolDef.paint(mxState)

  local momRegion, stRegion = nil, nil
  for _, r in ipairs(mxState.hitRegions) do
    if r.cmd and r.cmd.id == "mtap1" then momRegion = r end
    if r.cmd and r.cmd.id == "stap1" then stRegion = r end
  end
  t.ok(momRegion ~= nil, "mixed-page test: momentary hit-region present")
  t.ok(stRegion ~= nil, "mixed-page test: state hit-region present")

  local mxCmdSrc = { lastValue = nil }
  function mxCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(mxCmdSrc)

  local mcx, mcy = momRegion.x + momRegion.w // 2, momRegion.y + momRegion.h // 2
  local scx, scy = stRegion.x + stRegion.w // 2, stRegion.y + stRegion.h // 2

  -- Momentary tap: queues a pulse (TOUCH_START only -- see event()'s own
  -- dispatch, pressCommand fires immediately, TOUCH_END just clears
  -- pressedId), then one wakeup() dequeues and asserts it.
  toolDef.event(mxState, EVT_TOUCH, TOUCH_START, mcx, mcy)
  toolDef.event(mxState, EVT_TOUCH, TOUCH_END, mcx, mcy)
  toolDef.wakeup(mxState)
  sourceDefs.DroidixCmd.wakeup(mxCmdSrc)
  local momentaryBand = mxCmdSrc.lastValue
  t.ok(momentaryBand ~= 0, "mixed-page test: momentary pulse asserted first")
  t.eq(mxState.pipe.state, "assert", "mixed-page test: pipeline mid-ASSERT of the momentary pulse")

  -- The state-tap arrives WHILE the momentary pulse is still asserting --
  -- holdStart() goes PENDING (not immediate), and the immediate TOUCH_END
  -- (0ms elapsed, well under HOLD_CLASSIFY_MS) must convert that pending
  -- hold into a queued pulse rather than dropping it.
  toolDef.event(mxState, EVT_TOUCH, TOUCH_START, scx, scy)
  t.eq(mxState.stateHoldId, "stap1", "mixed-page test: state hold accepted (pending behind the in-flight momentary pulse)")
  sourceDefs.DroidixCmd.wakeup(mxCmdSrc)
  t.eq(mxCmdSrc.lastValue, momentaryBand, "mixed-page test: the pending state hold does not disturb the in-flight momentary band")

  toolDef.event(mxState, EVT_TOUCH, TOUCH_END, scx, scy)
  t.eq(mxState.stateEngaged["stap1"], true, "mixed-page test: the state tap's optimistic flip fires immediately")
  t.eq(mxState.stateHoldId, nil, "mixed-page test: stateHoldId cleared by the release")

  -- Drain the momentary pulse's own ASSERT+GAP; the converted state pulse
  -- must follow it onto the wire -- BOTH reach the published CMD source, in
  -- order.
  local sawIdleBetween, sawStateBand, stateBand = false, false, nil
  -- Protocol v3: "idle between presses" is the ladder at RELEASED, and the
  -- two commands may sit in different banks, so allow for the settle by
  -- ticking longer.
  for _ = 1, 60 do
    toolDef.wakeup(mxState)
    sourceDefs.DroidixCmd.wakeup(mxCmdSrc)
    if mxCmdSrc.lastValue == RELEASED_IDLE then
      sawIdleBetween = true
    elseif sawIdleBetween and mxCmdSrc.lastValue ~= momentaryBand then
      sawStateBand = true
      stateBand = mxCmdSrc.lastValue
      break
    end
  end
  t.ok(sawStateBand, "mixed-page test: the converted state tap's pulse DID reach the published CMD source, after the momentary one")
  t.ok(stateBand ~= nil and stateBand ~= momentaryBand,
    "mixed-page test: the state tap asserted its OWN band, distinct from the momentary one")

  for _ = 1, 20 do toolDef.wakeup(mxState) end
  sourceDefs.DroidixCmd.wakeup(mxCmdSrc)
  t.eq(mxCmdSrc.lastValue, RELEASED_IDLE, "mixed-page test: pipeline settles back to idle once both pulses complete")
  t.ok(not mxState.pipe:busy(), "mixed-page test: pipeline idle, nothing stuck")
  t.eq(mxState.stateEngaged["stap1"], true, "mixed-page test: state renders engaged after both reach the wire")

  toolDef.close(mxState)
end

-- ---- bandOverrides: per-command band percent override (fix-wave finding 7)
-- cfg.bandOverrides[cmd.id] lets a field recalibration override the
-- computed slot band without touching commands.lua's slot table.
local overrideState = toolDef.create()
toolDef.event(overrideState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
t.eq(overrideState.boot.state, "done", "bandOverrides test: boot skipped")
toolDef.paint(overrideState)
local overrideRegion = nil
for _, r in ipairs(overrideState.hitRegions) do
  if r.cmd then overrideRegion = r; break end
end
t.ok(overrideRegion ~= nil, "bandOverrides test: at least one button region present")
overrideState.cfg.bandOverrides[overrideRegion.cmd.id] = -33.5
local ocx = overrideRegion.x + overrideRegion.w // 2
local ocy = overrideRegion.y + overrideRegion.h // 2
toolDef.event(overrideState, EVT_TOUCH, TOUCH_START, ocx, ocy)
toolDef.event(overrideState, EVT_TOUCH, TOUCH_END, ocx, ocy)
toolDef.wakeup(overrideState)  -- pipeline dequeues and asserts the band
local overrideCmdSrc = { lastValue = nil }
function overrideCmdSrc:value(x) self.lastValue = x end
sourceDefs.DroidixCmd.wakeup(overrideCmdSrc)
t.eq(overrideCmdSrc.lastValue, require("commands").sourceUnits(-33.5),
  "bandOverrides[cmd.id] overrides the computed slot band percent (published in source units)")
toolDef.close(overrideState)  -- tidy up: return the shared `out` table to idle for any later assertions

-- ---- Config-driven source resolution, part 2: proves config not constants
-- (Task 3) --------------------------------------------------------------
-- A fresh create() with a config file pre-seeded so cfg.sources.batt1 =
-- "Cels" (a name that cannot appear anywhere else in this test file) must
-- still reach system.getSource("Cels") once acquireSources() runs — the
-- only way that happens is if acquireSources() actually reads
-- state.cfg.sources at call time instead of a hardcoded "Voltage" literal.
do
  local seededContent = Config.serialize({ sources = { batt1 = "Cels" } })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local seededState = toolDef.create()
  io.open = prevIoOpen  -- restore immediately; only create()'s config load needed the seed

  t.eq(seededState.cfg.sources.batt1, "Cels", "pre-seeded config: batt1 source name loaded from disk")
  toolDef.wakeup(seededState)  -- acquireSources() must resolve the CONFIGURED name
  t.ok(requestedSources["Cels"],
    "batt1 acquired by configured name (proves resolution reads config, not constants)")
end

-- ---- os.clock feature-detect (Task 3) --------------------------------------
-- With fakeClock == nil (the default set up at the top of this file),
-- os.clock() returns nil and every timing assertion elsewhere in this file
-- already proves tickClock() falls back to the plain TICK_MS accumulator
-- unchanged. This block proves the other half: once os.clock() starts
-- returning real, advancing numbers, tickClock() switches to trusting the
-- deltas, so a press -> band -> idle pulse (PULSE_MS=150 + IDLE_GAP_MS=100)
-- completes in a handful of wakeups at 50ms/tick instead of the ~13 ticks
-- the 20ms TICK_MS fallback would need for the same 250ms.
do
  fakeClock = 1.0
  local clkState = toolDef.create()
  toolDef.event(clkState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(clkState.boot.state, "done", "clock test: boot skipped")
  toolDef.paint(clkState)

  local clkRegion = nil
  for _, r in ipairs(clkState.hitRegions) do
    if r.cmd then clkRegion = r; break end
  end
  t.ok(clkRegion ~= nil, "clock test: at least one button hit-region present")
  local kcx = clkRegion.x + clkRegion.w // 2
  local kcy = clkRegion.y + clkRegion.h // 2
  toolDef.event(clkState, EVT_TOUCH, TOUCH_START, kcx, kcy)
  toolDef.event(clkState, EVT_TOUCH, TOUCH_END, kcx, kcy)

  local clkCmdSrc = { lastValue = nil }
  function clkCmdSrc:value(x) self.lastValue = x end

  -- First clock-driven tick: os.clock() has no prior reading to diff
  -- against yet, so this tick still falls back to TICK_MS — it's the
  -- dequeue/assert tick regardless.
  toolDef.wakeup(clkState)
  sourceDefs.DroidixCmd.wakeup(clkCmdSrc)
  t.ok(clkCmdSrc.lastValue ~= 0, "clock test: band asserted on the dequeue tick")

  local ticks = 0
  local sawIdle = false
  for _ = 1, 10 do
    fakeClock = fakeClock + 0.05
    toolDef.wakeup(clkState)
    ticks = ticks + 1
    if not clkState.pipe:busy() then sawIdle = true; break end
  end
  t.ok(sawIdle, "clock test: pipeline reaches idle again")
  t.ok(ticks <= 8,
    "clock test: 50ms-per-tick os.clock deltas clear PULSE_MS+IDLE_GAP_MS(250ms) in a handful of " ..
    "wakeups, not the ~13 the plain TICK_MS(20ms) accumulator would need")
  sourceDefs.DroidixCmd.wakeup(clkCmdSrc)
  t.eq(clkCmdSrc.lastValue, RELEASED_IDLE, "clock test: CMD source idle again once the clock-driven pulse completes")

  -- Restore/clear per the brief: os.clock = nil (stub function gone
  -- entirely) so later sections aren't polluted by a lingering fakeClock.
  fakeClock = nil
  os.clock = nil
end

-- ---- os.clock hybrid: coarse-clock double-count guard (fix-wave finding 1) -
-- A clock with coarser-than-tick granularity (e.g. 100ms resolution against
-- a 20ms wakeup cadence) only reports a NEW value every few wakeups; the
-- ticks in between must still fall back to TICK_MS (so nowMs() never
-- freezes), but the belated jump once os.clock() finally moves must NOT
-- ALSO add its full delta on top of the fallback ms already credited for
-- that same wall period — or clockMs runs up to ~2x real elapsed time,
-- shrinking PULSE_MS/debounce/boot-dwell in effect. Simulate that here:
-- fakeClock steps by 0.1s (100ms) only on every 5th wakeup, holding its
-- prior value the other 4 ticks — deliberately the same cadence TICK_MS
-- assumes (20ms/wakeup), so 5 wakeups is 100ms of both "wall time" (5 *
-- TICK_MS) and os.clock() advance, and the two must agree over the run.
do
  fakeClock = 9.0  -- fresh baseline, independent of the fine-grained block above
  os.clock = function() return fakeClock end
  local coState = toolDef.create()

  -- Prime: the first tick after (re)installing os.clock diffs `fakeClock`
  -- against whatever `lastOsClock` was left over from the fine-grained
  -- block above (a real os.clock hybrid would never see os.clock() vanish
  -- and reappear mid-session like this harness does across test sections),
  -- which can itself look like one large trusted jump. Absorb that
  -- one-off into the baseline sample rather than the measured window below.
  toolDef.wakeup(coState)
  local startMs = coState.pipe.now()

  for i = 1, 20 do
    if i % 5 == 0 then fakeClock = fakeClock + 0.1 end
    toolDef.wakeup(coState)
  end
  local elapsedMs = coState.pipe.now() - startMs

  -- Wall-time proxy: 20 wakeups at the assumed TICK_MS=20ms cadence — which
  -- is exactly what the 4 coarse 100ms os.clock() steps (one per 5 wakeups)
  -- represent too, by construction above.
  local wallMs = 20 * 20  -- 400ms
  local slackMs = 20 + 100  -- one TICK_MS + one coarse step
  t.ok(elapsedMs >= wallMs - slackMs and elapsedMs <= wallMs + slackMs,
    "clock test: coarse os.clock (100ms step every 5th wakeup) tracks wall time " ..
    "(~" .. wallMs .. "ms +/- " .. slackMs .. "ms), not ~2x it (got " .. elapsedMs .. "ms)")

  fakeClock = nil
  os.clock = nil
end

-- ---- Registered source `done` handlers (Task 3) ----------------------------
-- Each output source's teardown hook is defense-in-depth alongside the
-- tool-level close() handler already exercised above: if ETHOS ever tears a
-- source down independently of the owning system tool, `done` must still
-- zero that source's published field.
do
  local doneState = toolDef.create()
  toolDef.event(doneState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(doneState)

  local doneRegion = nil
  for _, r in ipairs(doneState.hitRegions) do
    if r.cmd then doneRegion = r; break end
  end
  t.ok(doneRegion ~= nil, "done-handler test: at least one button hit-region present")
  local dcx = doneRegion.x + doneRegion.w // 2
  local dcy = doneRegion.y + doneRegion.h // 2
  toolDef.event(doneState, EVT_TOUCH, TOUCH_START, dcx, dcy)
  toolDef.event(doneState, EVT_TOUCH, TOUCH_END, dcx, dcy)
  toolDef.wakeup(doneState)  -- pipeline dequeues + asserts the band

  local doneCmdSrc = { lastValue = nil }
  function doneCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(doneCmdSrc)
  t.ok(doneCmdSrc.lastValue ~= 0, "done-handler test: band asserted mid-pulse via the source wakeup callback")

  t.ok(registeredSources["drxcmd"] ~= nil, "drxcmd captured in registeredSources")
  t.ok(type(registeredSources["drxcmd"].doneFn) == "function", "drxcmd registered a done handler")
  registeredSources["drxcmd"].doneFn(doneCmdSrc)  -- simulate ETHOS tearing the source down

  sourceDefs.DroidixCmd.wakeup(doneCmdSrc)
  t.eq(doneCmdSrc.lastValue, RELEASED_IDLE, "done handler zeroed the published cmd value")

  toolDef.close(doneState)  -- tidy up: return the shared `out` table to idle for any later assertions
end

-- ---- Battery quantization avoids per-tick invalidate() jitter (fix-wave
-- finding 2a) --------------------------------------------------------------
-- A fresh state/session keeps `sess` pinned at 0 for the handful of ticks
-- this block runs (well under the 1000ms/TICK_MS=50-tick boundary), so any
-- invalidate() calls below are attributable only to the battery sample,
-- isolating the quantization behavior from the session-seconds counter.
local qState = toolDef.create()
toolDef.event(qState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
t.eq(qState.boot.state, "done", "quantization test: boot skipped")

local battValue = 11.20
local fakeBattSource = { value = function(_) return battValue end }
local realGetSource = system.getSource
system.getSource = function(name)
  if name == "Voltage" then return fakeBattSource end
  return nil
end

local invalidateCount = 0
local realInvalidate = lcd.invalidate
lcd.invalidate = function(...) invalidateCount = invalidateCount + 1 end

toolDef.wakeup(qState)  -- acquires the fake source and takes the first sample
local afterFirst = invalidateCount
t.ok(afterFirst > 0, "first live battery sample invalidates (instrumentation sanity check)")

-- Task 2 (arcade visual system): status.batt1V/batt1VText -- the raw
-- (already-quantized) voltage number and its cached "%.1fV" display string,
-- both threaded through wakeup() for CP.drawStatusStrip's battery cell.
t.eq(qState.status.batt1V, qState.status.batt1,
  "status.batt1V mirrors the same already-quantized number as status.batt1 (no separate raw pipeline)")
t.eq(qState.status.batt1VText, "11.2V", "status.batt1VText caches the '%.1fV' formatting of the quantized value")
-- v3 (2026-08-04-droidix-v3-header): status.batt2V/batt2VText are REMOVED
-- entirely (not just left nil) -- they existed only to feed the status
-- strip's now-dropped SECOND battery cell. batt2/batt2State/batt2Missing
-- (unaffected by this removal) stay available for telemetry/settings/debug.
t.ok(qState.status.batt2V == nil and qState.status.batt2VText == nil,
  "status.batt2V/batt2VText are never set at all any more (strip draws batt1 only)")

-- Same 0.05V quantum (BATT_QUANT_V): the EMA-smoothed value still drifts by
-- a tiny float amount every tick, but the quantized compare must not re-fire.
battValue = 11.21
toolDef.wakeup(qState)
t.eq(invalidateCount, afterFirst, "battery sample within the same quantum does not re-invalidate")
t.eq(qState.status.batt1VText, "11.2V",
  "batt1VText stays cached (unchanged) while the quantized value doesn't cross a quantum boundary")

battValue = 11.22
toolDef.wakeup(qState)
t.eq(invalidateCount, afterFirst, "a second sample within the same quantum still does not re-invalidate")

-- A large enough jump crosses a quantum boundary and DOES invalidate. Note:
-- state.smooth.batt1 is an EMA smoother (alpha 0.3, telem.lua), so ONE tick
-- at battValue=12.00 doesn't jump the smoothed/quantized reading straight to
-- 12.0 -- it only converges partway there; the assertions below check
-- self-consistency (batt1VText matches a fresh format of the CURRENT
-- status.batt1) rather than a hardcoded EMA-math-dependent literal.
battValue = 12.00
toolDef.wakeup(qState)
t.ok(invalidateCount > afterFirst, "battery sample crossing a quantum boundary invalidates")
t.ok(qState.status.batt1VText ~= "11.2V", "batt1VText is rebuilt once the quantized value actually crosses a quantum")
t.eq(qState.status.batt1VText, string.format("%.1fV", qState.status.batt1),
  "batt1VText matches the '%.1fV' formatting of the CURRENT (updated) status.batt1, not a stale cached string")
t.eq(qState.status.batt1V, qState.status.batt1, "status.batt1V tracks the updated quantized value too")

system.getSource = realGetSource
lcd.invalidate = realInvalidate

-- ---- Task 4: config v3 per-model command sets -----------------------------

-- Scenario A: fresh create (no seeded cfg file, the default io.open stub at
-- the top of this file returns nil for reads) seeds cfg.commands from the
-- built-in defaults (discoverability: the editable list gets written into
-- the model's own cfg file on first save instead of staying implicit).
do
  local aState = toolDef.create()
  t.ok(#aState.cfg.commands > 0, "scenario A: fresh create seeds cfg.commands non-empty")
  t.ok(aState.cfgDirty, "scenario A: seeding marks cfg dirty so the first save persists it")
  t.ok(not aState.commandsBad, "scenario A: freshly seeded defaults are not commandsBad")

  toolDef.event(aState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(aState.boot.state, "done", "scenario A: boot skipped")

  local writesBefore = #savedWrites
  for _ = 1, 30 do toolDef.wakeup(aState) end  -- clear CFG_SAVE_DEBOUNCE_MS(500) at TICK_MS(20) fallback
  t.ok(#savedWrites > writesBefore, "scenario A: debounced save wrote the seeded config to disk")

  local savedCfg = Config.deserialize(savedWrites[#savedWrites].content)
  t.ok(savedCfg ~= nil and type(savedCfg.commands) == "table" and #savedCfg.commands > 0,
    "scenario A: saved file content contains the seeded, editable commands list")
end

-- Scenario B (Task 4 RED group (a): "v3-style config (no at) auto-places
-- without commandsBad"): pre-seed the cfg file with a small custom command
-- set (one page "page1", two buttons with custom labels, NEITHER carrying
-- at/w/h). After create()+paint(), hit regions must contain a button
-- labeled with the custom label, rendered at the grid rect G.autoPlace
-- assigned it (spot-checked via an independently computed G.cellRect, same
-- pattern as the seeded-defaults check above), and the tab rail must lack
-- "Moves" (no command references that page) and must NEVER include
-- "settings" (Task 4: opened from the gear hotspot, not a router page).
do
  local customCommands = {
    { id = "cust1", label = "Zap",  kind = "momentary", slot = 1, page = "page1" },
    { id = "cust2", label = "Boop", kind = "momentary", slot = 2, page = "page1" },
  }
  local seededContent = Config.serialize({ commands = customCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local bState = toolDef.create()
  io.open = prevIoOpen

  t.ok(not bState.commandsBad, "scenario B: valid v3-style (no at/w/h) custom command set auto-places without commandsBad")
  t.eq(#bState.pages, 1, "scenario B: only 'sounds' page present (settings is never a router page)")
  t.eq(bState.pages[1].key, "page1", "scenario B: sounds page present")

  toolDef.event(bState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(bState)  -- builds hitRegions for the (only) 'sounds' page

  -- 2026-08-05: with Theme.STRIP_AT_BOTTOM the content area starts at y=0
  -- and the strip eats the LAST STRIP_H px instead of the first. Derived
  -- from the same flag main.lua's contentArea() reads, so this stays an
  -- independent recomputation rather than a copy of the shipped layout.
  local area = { x = 0, y = Theme.STRIP_AT_BOTTOM and 0 or Theme.STRIP_H,
                 w = simWinW, h = simWinH - Theme.STRIP_H }  -- Task 2b: no more RAIL_H term
  local zapRegion, boopRegion = nil, nil
  for _, r in ipairs(bState.hitRegions) do
    if r.cmd and r.cmd.label == "Zap" then zapRegion = r end
    if r.cmd and r.cmd.label == "Boop" then boopRegion = r end
  end
  t.ok(zapRegion ~= nil, "scenario B: hit regions contain a button labeled with the custom label")
  t.ok(boopRegion ~= nil, "scenario B: second custom button present too")
  local expectZap = Grid.cellRect(area, 1, 2, 2, Theme.GUTTER)
  t.eq(zapRegion.x, expectZap.x, "scenario B: auto-placed 'Zap' rect.x matches G.cellRect(at=1)")
  t.eq(zapRegion.w, expectZap.w, "scenario B: auto-placed 'Zap' rect.w matches G.cellRect(at=1)")
  local expectBoop = Grid.cellRect(area, 3, 2, 2, Theme.GUTTER)
  t.eq(boopRegion.x, expectBoop.x, "scenario B: auto-placed 'Boop' rect.x matches G.cellRect(at=3, next free cell)")

  -- Protocol v2 (Task 2b, spec §5b): the retired tab rail used to expose
  -- this as "no per-page tab region for an unreferenced page" -- there is
  -- no such per-page region concept any more (only ONE page-name hotspot,
  -- showing the CURRENT page). Equal-or-stronger replacement: the header
  -- actually draws "SOUNDS" (page1's built-in title, uppercased) and never
  -- "MOVES" (unreferenced, not even in bState.pages -- already asserted
  -- above), and a tap on the single-page config's page-name hotspot is a
  -- genuine no-op (cyclePageNameTap's own single-page guarantee).
  local drawnTexts = {}
  local realDrawText = lcd.drawText
  lcd.drawText = function(x, y, s, flags) drawnTexts[#drawnTexts + 1] = s; return realDrawText(x, y, s, flags) end
  toolDef.wakeup(bState)  -- caches status.pageName from the (only) active page
  toolDef.paint(bState)
  lcd.drawText = realDrawText
  local sawSounds, sawMoves = false, false
  for _, s in ipairs(drawnTexts) do
    if s == "SOUNDS" then sawSounds = true end
    if s == "MOVES" then sawMoves = true end
  end
  t.ok(sawSounds, "scenario B: header page-name draws 'SOUNDS' (the only page)")
  t.ok(not sawMoves, "scenario B: header never draws 'MOVES' (page not referenced by any command)")

  local pnRegion = nil
  for _, r in ipairs(bState.hitRegions) do
    if r.pageName then pnRegion = r end
  end
  t.ok(pnRegion ~= nil, "scenario B: page-name hotspot present even for a single-page config")
  local pcx, pcy = pnRegion.x + pnRegion.w // 2, pnRegion.y + pnRegion.h // 2
  toolDef.event(bState, EVT_TOUCH, TOUCH_START, pcx, pcy)
  toolDef.event(bState, EVT_TOUCH, TOUCH_END, pcx, pcy)
  t.eq(bState.router.activeKey, "page1", "scenario B: tapping the page-name hotspot on a single-page config is a no-op")
end

-- Scenario B2 (Task 4 RED group (a): "custom config with at/w/h renders
-- custom geometry"): a custom command WITH explicit at/w/h renders EXACTLY
-- that geometry, not wherever auto-placement (Scenario B, above) would have
-- put it -- w=3 h=2 at at=47 is deliberately NOT the 2x2 default span.
do
  local customCommands = {
    { id = "cgeo", label = "Geo", kind = "momentary", slot = 1, page = "page1", at = 47, w = 3, h = 2 },
  }
  local seededContent = Config.serialize({ commands = customCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local b2State = toolDef.create()
  io.open = prevIoOpen

  t.ok(not b2State.commandsBad, "scenario B2: explicit at/w/h custom command is not commandsBad")
  toolDef.event(b2State, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(b2State)

  local geoRegion = nil
  for _, r in ipairs(b2State.hitRegions) do
    if r.cmd and r.cmd.id == "cgeo" then geoRegion = r end
  end
  t.ok(geoRegion ~= nil, "scenario B2: explicitly-placed custom button hit-region present")
  -- 2026-08-05: with Theme.STRIP_AT_BOTTOM the content area starts at y=0
  -- and the strip eats the LAST STRIP_H px instead of the first. Derived
  -- from the same flag main.lua's contentArea() reads, so this stays an
  -- independent recomputation rather than a copy of the shipped layout.
  local area = { x = 0, y = Theme.STRIP_AT_BOTTOM and 0 or Theme.STRIP_H,
                 w = simWinW, h = simWinH - Theme.STRIP_H }  -- Task 2b: no more RAIL_H term
  local expectGeo = Grid.cellRect(area, 47, 3, 2, Theme.GUTTER)
  t.eq(geoRegion.x, expectGeo.x, "scenario B2: explicit at=47 honored verbatim (rect.x)")
  t.eq(geoRegion.y, expectGeo.y, "scenario B2: explicit at=47 honored verbatim (rect.y)")
  t.eq(geoRegion.w, expectGeo.w, "scenario B2: explicit w=3 honored verbatim (rect.w, wider than the 2x2 auto-place default)")
  t.eq(geoRegion.h, expectGeo.h, "scenario B2: explicit h=2 honored verbatim (rect.h)")
end

-- Scenario B3 (Task 2, arcade visual system; kind updated for protocol v2,
-- Task 1): a command with NO explicit `color` resolves to its own KIND's
-- default face (main.lua's faceNameFor/FACE_KIND_DEFAULT: momentary ->
-- "steel", state -> "blue") -- proven both via the region's own
-- precomputed faceName (rebuildHitRegions) and via the actual recorded
-- CP.drawButton call (paint(), the SAME recordedButtonOpts wrapper the
-- earlier Beep/Random assertions used).
do
  local kindDefaultCommands = {
    { id = "kd1", label = "Kd1", kind = "momentary", slot = 1, page = "page1" },  -- no color
    { id = "kd2", label = "Kd2", kind = "state", slot = 33, page = "page3" },  -- no color
  }
  local seededContent = Config.serialize({ commands = kindDefaultCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local b3State = toolDef.create()
  io.open = prevIoOpen
  t.ok(not b3State.commandsBad, "scenario B3: valid command set (no explicit color) is not commandsBad")

  toolDef.event(b3State, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(b3State)  -- builds hitRegions for the default ("page1") page

  local kd1Region = nil
  for _, r in ipairs(b3State.hitRegions) do
    if r.cmd and r.cmd.id == "kd1" then kd1Region = r end
  end
  t.ok(kd1Region ~= nil, "scenario B3: momentary 'kd1' hit-region present")
  t.eq(kd1Region.faceName, "steel", "scenario B3: a momentary command with no color defaults to faceName 'steel'")
  t.ok(recordedButtonOpts["KD1"] ~= nil, "scenario B3: CP.drawButton recorded a call for 'KD1'")
  t.eq(recordedButtonOpts["KD1"].faceName, "steel",
    "scenario B3: CP.drawButton actually receives faceName 'steel' for the kind-defaulted momentary button")

  -- Protocol v2 (Task 2b, spec §5b): navigated via the page-name hotspot's
  -- forward cycle now (navigateToPage), not a direct tab tap. This config
  -- references page1 and page3 only (2 pages), so a single tap-cycle
  -- already lands on page3.
  navigateToPage(toolDef, b3State, "page3")
  t.eq(b3State.router.activeKey, "page3", "scenario B3: switched to the moods page")

  local kd2Region = nil
  for _, r in ipairs(b3State.hitRegions) do
    if r.cmd and r.cmd.id == "kd2" then kd2Region = r end
  end
  t.ok(kd2Region ~= nil, "scenario B3: state-kind 'kd2' hit-region present")
  t.eq(kd2Region.faceName, "blue", "scenario B3: a state-kind command with no color defaults to faceName 'blue'")
  t.ok(recordedButtonOpts["KD2"] ~= nil, "scenario B3: CP.drawButton recorded a call for 'KD2'")
  t.eq(recordedButtonOpts["KD2"].faceName, "blue",
    "scenario B3: CP.drawButton actually receives faceName 'blue' for the kind-defaulted state button")
  t.eq(recordedButtonOpts["KD2"].latched, false,
    "scenario B3: an un-engaged state command's opts.latched is boolean false (off), not nil")
end

-- Scenario C: pre-seed with an INVALID set (duplicate slot, structurally
-- caught by commands.define itself) -> state.commandsBad true, default
-- buttons render, cfg file content unchanged on disk (no rewrite, no .bad
-- rename -- this differs deliberately from Config.load's corrupt-parse
-- path), boot 'config' check false.
do
  local dupSlotCommands = {
    { id = "dup1", label = "Dup1", kind = "momentary", slot = 1, page = "page1" },
    { id = "dup2", label = "Dup2", kind = "momentary", slot = 1, page = "page1" },  -- duplicate slot
  }
  local seededContent = Config.serialize({ commands = dupSlotCommands })
  local prevIoOpen = io.open
  local readCount = 0
  io.open = function(path, mode)
    if mode == "r" then
      readCount = readCount + 1
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end

  local writesBefore = #savedWrites
  local cState = toolDef.create()
  io.open = prevIoOpen

  t.ok(readCount >= 1, "scenario C: cfg file was actually read (sanity check the seed took effect)")
  t.ok(cState.commandsBad, "scenario C: duplicate slot marks commandsBad")
  t.eq(#cState.commandTable.list, #Pages.defaultCommands(),
    "scenario C: falls back to the default command table")

  toolDef.event(cState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(cState)
  local foundDefaultLabel = false
  for _, r in ipairs(cState.hitRegions) do
    if r.cmd and r.cmd.label == "Beep" then foundDefaultLabel = true end  -- first built-in sound
  end
  t.ok(foundDefaultLabel, "scenario C: default buttons render despite the invalid custom set")

  t.eq(#savedWrites, writesBefore, "scenario C: cfg file was never rewritten (fallback leaves it intact)")
  t.ok(not cState.boot.checks.config(), "scenario C: boot 'config' check is false with commandsBad")
end

-- Scenario D (added variant, per brief: a bogus page key must ALSO trip the
-- fallback): a command referencing a page key unknown to pages.lua is
-- structurally valid to commands.define (which knows nothing about pages)
-- but must be caught by PG.pagesFor's own unknown-page guard inside
-- resolveCommands.
do
  local bogusPageCommands = {
    { id = "bog1", label = "Bog1", kind = "momentary", slot = 1, page = "nowhere" },
  }
  local seededContent = Config.serialize({ commands = bogusPageCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local writesBefore = #savedWrites
  local dState = toolDef.create()
  io.open = prevIoOpen

  t.ok(dState.commandsBad,
    "scenario D: a command referencing an unknown page key trips commandsBad (pagesFor's own guard)")
  t.eq(#dState.commandTable.list, #Pages.defaultCommands(),
    "scenario D: falls back to the default command table")
  t.eq(#savedWrites, writesBefore, "scenario D: cfg file was never rewritten")
  t.ok(not dState.boot.checks.config(), "scenario D: boot 'config' check is false")
end

-- Scenario D2 (Task 2, arcade visual system): an invalid `color` (not one
-- of the five face names) is structurally valid to every OTHER check
-- (commands.define's id/label/page/kind checks, PG.pagesFor, G.autoPlace/
-- G.validate) but must be caught by commands.define's own color-name check
-- -- same fallback path as every other validation failure above.
do
  local badColorCommands = {
    { id = "bc1", label = "Bc1", kind = "momentary", slot = 1, page = "page1", color = "purple" },
  }
  local seededContent = Config.serialize({ commands = badColorCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local writesBefore = #savedWrites
  local d2State = toolDef.create()
  io.open = prevIoOpen

  t.ok(d2State.commandsBad,
    "scenario D2: an invalid color (not one of the five face names) trips commandsBad")
  t.eq(#d2State.commandTable.list, #Pages.defaultCommands(),
    "scenario D2: falls back to the default command table")
  t.eq(#savedWrites, writesBefore, "scenario D2: cfg file was never rewritten")
  t.ok(not d2State.boot.checks.config(), "scenario D2: boot 'config' check is false")
end

-- Scenario E (Task 4: re-derived for the 10x6 grid -- was GRID_CAPACITY=12
-- under the old fixed 4x3 layout/legacy PG.validate; the new grid holds up
-- to 15 bare 2x2 blocks, 60 cells / 4 each, so this now needs 16 to
-- overflow): a structurally valid, known-page command set that overflows
-- one grid page's capacity (16 bare-2x2 buttons on "page1", unique slots,
-- no duplicate ids, no explicit at) passes commands.define AND
-- Pages.pagesFor, but G.autoPlace runs out of room -- caught by
-- resolveCommands's pcall'd chain, same as every other validation failure
-- here (G.autoPlace joining that chain -- see resolveCommands' own comment).
do
  local overfullCommands = {}
  for i = 1, 16 do
    overfullCommands[i] = { id = "of" .. i, label = "OF" .. i, kind = "momentary", slot = i, page = "page1" }
  end
  local seededContent = Config.serialize({ commands = overfullCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local writesBefore = #savedWrites
  local eState = toolDef.create()
  io.open = prevIoOpen

  t.ok(eState.commandsBad,
    "scenario E: a grid page over the 60-cell/15-block capacity trips commandsBad (G.autoPlace's 'no room' error, inside resolveCommands)")
  t.eq(#eState.commandTable.list, #Pages.defaultCommands(),
    "scenario E: falls back to the default command table")
  t.eq(#savedWrites, writesBefore, "scenario E: cfg file was never rewritten")
  t.ok(not eState.boot.checks.config(), "scenario E: boot 'config' check is false")
end

-- Scenario E2 (Task 4 addition): a DIFFERENT overflow shape from Scenario
-- E's auto-place exhaustion above -- two commands with explicit, OVERLAPPING
-- `at` placements on the same page. Both carry an explicit `at`, so
-- G.autoPlace never runs its own placement logic for either one (it only
-- ever touches entries missing `at`) -- this exercises G.validate's overlap
-- rejection specifically, the other half of "G.validate joins the pcall'd
-- chain" (resolveCommands' interface note).
do
  local overlapCommands = {
    { id = "ov1", label = "OV1", kind = "momentary", slot = 1, page = "page1", at = 1, w = 2, h = 2 },
    { id = "ov2", label = "OV2", kind = "momentary", slot = 2, page = "page1", at = 2, w = 2, h = 2 },
  }
  local seededContent = Config.serialize({ commands = overlapCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local writesBefore = #savedWrites
  local e2State = toolDef.create()
  io.open = prevIoOpen

  t.ok(e2State.commandsBad,
    "scenario E2: two explicit, overlapping at/w/h placements trip commandsBad (G.validate's own overlap check)")
  t.eq(#savedWrites, writesBefore, "scenario E2: cfg file was never rewritten")
end

-- Scenario F (regression, post-review finding): commands.define(defs)
-- used to return list/byId ALIASING the caller's def tables directly, so
-- resolveCommands's commandTable.list WAS state.cfg.commands (same table
-- objects), and Task 3's `cmd.eyebrow = cmd.label:upper()` precompute loop
-- mutated those aliased tables -- silently writing UI-only `eyebrow` junk
-- into the model's persisted cfg file (including a user's hand-authored
-- custom command list) on every debounced save. Fixed at the source in
-- commands.lua (define() now shallow-copies each def). This proves it via
-- the REAL create()->save path, not just a commands.lua unit test.
do
  -- Task 2 (grid-UI): at/w/h are now first-class schema fields (grid
  -- placement, see ui/grid.lua + ui/pages.lua's defaultCommands()), not
  -- UI-only junk -- added here alongside the pre-existing schema keys.
  -- Task 5 (grid-UI): `icon` (the config-facing BASE icon name, e.g.
  -- "speaker" -- main.lua appends "-32"/"-48" itself) joins the same list
  -- for the same reason -- it's a real per-command schema field a user can
  -- hand-edit, not UI-only junk like `eyebrow`.
  -- Task 2 (arcade visual system): `color` joins the same list for the same
  -- reason again -- ui/pages.lua's seeded starter set carries an explicit
  -- one on every entry (see its own comment for the mapping), and it's a
  -- real, user-editable field (commands.lua's M.define() validates it),
  -- not UI-only.
  -- Protocol v2 (Task 1): mode/modeValue are REMOVED from the schema
  -- entirely (commands.lua's M.define now rejects them outright -- see its
  -- own comment); feedbackBit joins the list instead (optional, state-kind
  -- only) -- post-migration saved files must not contain mode/modeValue,
  -- since those fields no longer exist anywhere in the live schema.
  -- Addendum 3 (custom image buttons, Task 2): `image` joins the same list
  -- for the same reason `icon` did (Task 5) -- a real, user-editable,
  -- lenient-validated schema field, not UI-only junk.
  local SCHEMA_KEYS = { id = true, label = true, kind = true, slot = true,
                        page = true, feedbackBit = true,
                        at = true, w = true, h = true, icon = true, color = true, image = true }

  local fState = toolDef.create()  -- fresh create seeds cfg.commands (same path as scenario A)
  t.ok(#fState.cfg.commands > 0, "scenario F: fresh create seeds cfg.commands")

  toolDef.event(fState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(fState)  -- exercises hitRegions too, not just the seed

  local writesBefore = #savedWrites
  for _ = 1, 30 do toolDef.wakeup(fState) end  -- clear CFG_SAVE_DEBOUNCE_MS(500) at TICK_MS(20) fallback
  t.ok(#savedWrites > writesBefore, "scenario F: debounced save fired")

  local savedCfg = Config.deserialize(savedWrites[#savedWrites].content)
  t.ok(savedCfg ~= nil and type(savedCfg.commands) == "table" and #savedCfg.commands > 0,
    "scenario F: saved commands list is non-empty")
  local sawIcon = false
  for _, cmd in ipairs(savedCfg.commands) do
    if cmd.icon ~= nil then sawIcon = true end
    for k in pairs(cmd) do
      t.ok(SCHEMA_KEYS[k], "scenario F: saved command '" .. tostring(cmd.id) ..
        "' has no non-schema key on disk (found '" .. tostring(k) .. "')")
    end
  end
  t.ok(sawIcon,
    "scenario F: at least one default command's icon field reaches disk (a real schema field, not UI-only junk)")
end

-- Scenario G (regression companion, per review): the fix must not regress
-- Task 3's UI eyebrow precompute -- a Scenario-B-style custom set must
-- still render buttons with `eyebrow` set on the RUNTIME command table
-- (the copy define() returns), even though that field must NOT reach
-- state.cfg.commands (the array actually persisted to disk).
do
  local customCommands = {
    { id = "eb1", label = "Zap", kind = "momentary", slot = 1, page = "page1" },
  }
  local seededContent = Config.serialize({ commands = customCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local gState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(gState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(gState)

  local ebRegion = nil
  for _, r in ipairs(gState.hitRegions) do
    if r.cmd and r.cmd.id == "eb1" then ebRegion = r; break end
  end
  t.ok(ebRegion ~= nil, "scenario G: custom command hit-region present")
  t.eq(ebRegion.cmd.eyebrow, "ZAP",
    "scenario G: precompute still reaches the runtime table the UI renders from")
  t.eq(gState.cfg.commands[1].eyebrow, nil,
    "scenario G: cfg.commands itself carries no eyebrow field, even after the precompute + a paint")
end

-- Scenario H (CRITICAL FIX regression, post-Task-1 review; extended Task 2
-- for the v5 page-key remap): a REAL v4-style saved file -- exactly what
-- every real pre-v5 install has on disk, since the seeded starter set
-- persists 4 latched moods on the OLD "sounds"/"moods" page keys -- must
-- survive the full Config.load -> C.migrate -> resolveCommands chain end to
-- end: every entry present, converted latched entries carrying a unique
-- valid slot AND remapped page keys (sounds->page1, moods->page3),
-- commandsBad false, hit regions rendering, and the eventual debounced save
-- passing the SCHEMA_KEYS check (Scenario F's own list, reused here) --
-- i.e. no mode/modeValue/toggleBit reaching disk. Before the fix, ONE
-- unmigratable (slot-less) latched entry inside commands.define()'s single
-- pcall discarded this ENTIRE array, silently falling back to the built-in
-- defaults with commandsBad left false (a structurally-valid-looking but
-- WRONG fallback -- the user's real buttons were just gone). Deliberately
-- uses the RAW pre-v5 page key literals ("sounds"/"moods"), not page1/page3
-- -- this is the one place in this file that must NOT have been swept by
-- the page1/2/3 rename, since it's specifically proving the MIGRATION step
-- that performs that rename end to end.
do
  local v4Commands = {
    { id = "snd1",  label = "Beep",  kind = "momentary", slot = 1, page = "sounds", at = 1, w = 2, h = 2 },
    { id = "snd2",  label = "Boop",  kind = "momentary", slot = 2, page = "sounds", at = 3, w = 2, h = 2 },
    { id = "mood1", label = "Happy", kind = "latched", mode = "A", modeValue = -75, page = "moods",
      at = 1, w = 2, h = 2, color = "blue" },
    { id = "mood2", label = "Sassy", kind = "latched", mode = "A", modeValue = -25, page = "moods",
      at = 3, w = 2, h = 2, color = "blue" },
  }
  local seededContent = Config.serialize({ version = 4, commands = v4Commands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local writesBefore = #savedWrites
  local hState = toolDef.create()
  io.open = prevIoOpen

  t.ok(not hState.commandsBad,
    "scenario H: a real v4-style file with latched moods (no slot) is NOT commandsBad after migration")
  t.eq(#hState.commandTable.list, 4,
    "scenario H: all 4 entries survive migration -- none silently discarded")

  local moodIds = { mood1 = false, mood2 = false }
  local seenSlots = {}
  for _, cmd in ipairs(hState.commandTable.list) do
    if cmd.id == "mood1" or cmd.id == "mood2" then
      moodIds[cmd.id] = true
      t.eq(cmd.kind, "state", "scenario H: " .. cmd.id .. " migrated to kind='state'")
      t.ok(cmd.mode == nil, "scenario H: " .. cmd.id .. " carries no 'mode' field post-migration")
      t.ok(cmd.modeValue == nil, "scenario H: " .. cmd.id .. " carries no 'modeValue' field post-migration")
      t.ok(math.tointeger(cmd.slot) ~= nil, "scenario H: " .. cmd.id .. " was assigned a real integer slot")
      t.ok(cmd.slot >= 1 and cmd.slot <= 64, "scenario H: " .. cmd.id .. "'s assigned slot is in range 1..64")
      t.ok(not seenSlots[cmd.slot], "scenario H: " .. cmd.id .. "'s assigned slot does not collide with another entry's")
      seenSlots[cmd.slot] = true
      -- Protocol v2 (Task 2, spec §5): the v5 page-key remap runs in the
      -- SAME migration chain -- old 'moods' -> canonical 'page3'.
      t.eq(cmd.page, "page3", "scenario H: " .. cmd.id .. "'s page migrated from 'moods' to 'page3'")
    else
      seenSlots[cmd.slot] = true
      t.eq(cmd.page, "page1", "scenario H: " .. cmd.id .. "'s page migrated from 'sounds' to 'page1'")
    end
  end
  t.ok(moodIds.mood1 and moodIds.mood2, "scenario H: both mood1 and mood2 survived (found by id)")

  toolDef.event(hState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(hState)  -- builds hitRegions for the default ('page1') page

  local snd1Region = nil
  for _, r in ipairs(hState.hitRegions) do
    if r.cmd and r.cmd.id == "snd1" then snd1Region = r end
  end
  t.ok(snd1Region ~= nil, "scenario H: the user's real custom 'snd1' button renders (not a fallback default)")

  -- Protocol v2 (Task 2b, spec §5b): navigated via the page-name hotspot's
  -- forward cycle now (navigateToPage), not a direct tab tap. This migrated
  -- config only references page1 and page3, so one tap-cycle lands on page3.
  t.eq(#hState.pages, 2, "scenario H: only page1/page3 are referenced (moves unreferenced)")
  navigateToPage(toolDef, hState, "page3")
  t.eq(hState.router.activeKey, "page3", "scenario H: navigated to the migrated 'page3' page")
  local mood1Region = nil
  for _, r in ipairs(hState.hitRegions) do
    if r.cmd and r.cmd.id == "mood1" then mood1Region = r end
  end
  t.ok(mood1Region ~= nil, "scenario H: the migrated 'mood1' state button renders on the moods page")

  -- "Saved output passes SCHEMA_KEYS" (reviewer's required test): C.migrate()
  -- runs inside Config.load(), BEFORE resolveCommands ever sees
  -- state.cfg.commands -- so the migrated (schema-clean) shape is already
  -- what state.cfg.commands IS, whether or not anything later triggers an
  -- actual debounced disk write (nothing does here: migration alone isn't a
  -- markCfgDirty trigger, same as every other pre-existing migration step
  -- in this file -- fillMissing doesn't dirty either; that's an orthogonal,
  -- pre-existing convention this fix doesn't change). Checking
  -- state.cfg.commands directly is therefore an equally valid (and
  -- simpler) proof that the corrected shape is schema-clean, without
  -- depending on a save actually firing.
  local SCHEMA_KEYS_H = { id = true, label = true, kind = true, slot = true,
                          page = true, feedbackBit = true,
                          at = true, w = true, h = true, icon = true, color = true, image = true }
  t.eq(#hState.cfg.commands, 4, "scenario H: state.cfg.commands (the migrated shape) still holds all 4 commands")
  for _, cmd in ipairs(hState.cfg.commands) do
    for k in pairs(cmd) do
      t.ok(SCHEMA_KEYS_H[k], "scenario H: migrated command '" .. tostring(cmd.id) ..
        "' has no non-schema key (found '" .. tostring(k) .. "')")
    end
    t.ok(cmd.mode == nil and cmd.modeValue == nil and cmd.toggleBit == nil,
      "scenario H: migrated command '" .. tostring(cmd.id) .. "' carries no retired mode/modeValue/toggleBit field")
  end

  -- Also exercise the debounced save path with a real (unrelated) edit, the
  -- same way every other settings-driven save in this file does, and prove
  -- the ACTUAL bytes written to disk are equally schema-clean -- not just
  -- the in-memory shape.
  hState.cfg.debugOverlay = not hState.cfg.debugOverlay
  hState.cfgDirty = true
  hState.cfgLastEdit = 0
  for _ = 1, 30 do toolDef.wakeup(hState) end  -- clear CFG_SAVE_DEBOUNCE_MS(500) at TICK_MS(20) fallback
  t.ok(#savedWrites > writesBefore, "scenario H: a later edit debounce-saves the migrated config to disk")
  local savedCfg = Config.deserialize(savedWrites[#savedWrites].content)
  t.ok(savedCfg ~= nil and type(savedCfg.commands) == "table" and #savedCfg.commands == 4,
    "scenario H: the saved file on disk contains all 4 migrated commands")
  for _, cmd in ipairs(savedCfg.commands) do
    for k in pairs(cmd) do
      t.ok(SCHEMA_KEYS_H[k], "scenario H: saved command '" .. tostring(cmd.id) ..
        "' has no non-schema key on disk (found '" .. tostring(k) .. "')")
    end
  end

  toolDef.close(hState)  -- tidy up: return the shared `out` table to idle for any later assertions
end

-- ---- fix-wave finding 2 (Important): resolveCommands guards against
-- malformed cfg.commands ----------------------------------------------------
-- Before the fix, `#state.cfg.commands` ran with no type guard at all -- a
-- non-table cfg.commands (e.g. a hand-edited "commands = 5") crashed create()
-- outright (`#` on a number raises a Lua error). Separately, a MAP-shaped
-- cfg.commands (e.g. `{ snd1 = {...} }` -- valid Lua, just not an array)
-- also has `#== 0`, indistinguishable from "genuinely empty" -- it got
-- silently reseeded with the built-in defaults and markCfgDirty() set, so
-- the NEXT debounced save overwrote the user's map-shaped file with the
-- seeded array, contradicting the "your file is left completely untouched
-- on disk" promise (README, "If your edit is invalid").

-- Scenario: non-table cfg.commands must not crash create() at all.
do
  local seededContent = Config.serialize({ commands = 5 })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local ok, ntState = pcall(toolDef.create)
  io.open = prevIoOpen

  t.ok(ok, "non-table cfg.commands: create() does not crash (was: unguarded '#' on a number)")
  t.ok(ntState ~= nil and ntState.commandsBad,
    "non-table cfg.commands: commandsBad true, defaults used")
  t.ok(not ntState.cfgDirty,
    "non-table cfg.commands: no seed attempted, cfg not marked dirty")

  toolDef.event(ntState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(ntState)
  local foundDefaultLabel = false
  for _, r in ipairs(ntState.hitRegions) do
    if r.cmd and r.cmd.label == "Beep" then foundDefaultLabel = true end  -- first built-in sound
  end
  t.ok(foundDefaultLabel, "non-table cfg.commands: default buttons render")
end

-- Scenario: map-shaped (non-array) cfg.commands must NOT be silently
-- reseeded and must NOT get overwritten on the next debounced save.
do
  local mapShaped = { snd1 = { id = "snd1", label = "Beep", kind = "momentary", slot = 1, page = "page1" } }
  local seededContent = Config.serialize({ commands = mapShaped })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local writesBefore = #savedWrites
  local msState = toolDef.create()
  io.open = prevIoOpen

  t.ok(msState.commandsBad, "map-shaped cfg.commands: commandsBad true (not silently reseeded)")
  t.ok(not msState.cfgDirty, "map-shaped cfg.commands: cfg not marked dirty (no reseed queued)")
  t.eq(#savedWrites, writesBefore,
    "map-shaped cfg.commands: create() itself performed no disk write")

  toolDef.event(msState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  for _ = 1, 30 do toolDef.wakeup(msState) end  -- clear CFG_SAVE_DEBOUNCE_MS(500) at TICK_MS(20) fallback
  t.eq(#savedWrites, writesBefore,
    "map-shaped cfg.commands: no debounced save fired either -- the user's file " ..
    "stays completely untouched on disk, not silently reseeded and overwritten")
end

-- ---- Task 4 (grid-UI), Task 2b (spec §5b): header hotspots stay reachable
-- despite many content regions on one page -----------------------------------
-- HISTORICAL CONTEXT (fix-wave finding 1, CRITICAL, pre-grid-UI): a slider
-- used to be a FIXED Theme.SLIDER_H(72) + Theme.GUTTER(16) = 88px-tall
-- region, stacked unconditionally regardless of how many the active page
-- listed -- with enough of them, the overflowing region(s) hit-tested PAST
-- the content area and into the (then bottom) tab bar's own pixel footprint
-- (Comp.hitTest is first-match and slider regions were appended BEFORE tab
-- regions, so a tap that visually landed on a tab actually hit the
-- invisible overflowing slider first: tabs became unreachable except right
-- at their edges).
--
-- That specific failure mode is now STRUCTURALLY IMPOSSIBLE: every
-- button/slider gets its rect from G.cellRect(cmd.at/w/h), which is bounded
-- by construction to the content area it's handed (area.y = Theme.STRIP_H,
-- see rebuildHitRegions' own comment) -- content can never reach back UP
-- into the header (where the gear/page-name hotspots now live, Task 2b) any
-- more than it used to be able to reach DOWN into the old rail, and
-- G.validate rejects any placement that doesn't fit the logical 10x6 grid
-- before it ever reaches paint()/rebuildHitRegions at all. This block keeps
-- the REGRESSION property that actually mattered (chrome hotspots stay
-- reachable, never shadowed by a content region, even with a page densely
-- packed with commands) re-derived for the header: 5 auto-placed 2x2
-- sliders, all 5 of which fit easily in 60 cells.
do
  -- One "page1" command (so there's a second page to navigate back to in
  -- part (b) below) plus 5 "page3" commands, all auto-placed (no explicit
  -- at/w/h).
  local mixedCommands = {
    { id = "snd_ovf", label = "Snd", kind = "momentary", slot = 6, page = "page1" },
  }
  for i = 1, 5 do
    mixedCommands[#mixedCommands + 1] =
      { id = "sl" .. i, label = "Slider " .. i, kind = "proportional", slot = i, page = "page3" }
  end
  local seededContent = Config.serialize({ commands = mixedCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local sState = toolDef.create()
  io.open = prevIoOpen

  t.ok(not sState.commandsBad, "header-reachable test: mixed sounds+sliders custom set is valid")
  t.eq(#sState.pages, 2, "header-reachable test: sounds + sliders pages (settings is never a router page)")
  t.eq(sState.pages[1].key, "page1", "header-reachable test: starts on the 'sounds' page (canonical order)")

  toolDef.event(sState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip

  -- Navigate to page3 (the densely-packed slider page) via the page-name
  -- hotspot, the ordinary way a user would reach it now (Task 2b) -- this
  -- also proves the hotspot is itself reachable from the initial page,
  -- replacing the old "tab region reachable" check.
  navigateToPage(toolDef, sState, "page3")
  t.eq(sState.router.activeKey, "page3", "header-reachable test: switched to the 'sliders' page")

  local sliderRegions = {}
  local pnRegion, gearRegion = nil, nil
  for _, r in ipairs(sState.hitRegions) do
    if r.slider then sliderRegions[#sliderRegions + 1] = r
    elseif r.pageName then pnRegion = r
    elseif r.gear then gearRegion = r end
  end
  t.eq(#sliderRegions, 5,
    "header-reachable test: all 5 configured sliders get a hit region -- grid bounds everything, " ..
    "no overflow clamp needed unlike the old fixed-height stack (got " .. #sliderRegions .. ")")
  -- The real invariant (2026-08-05, layout-agnostic): no button region may
  -- overlap the status strip's own band, wherever that band sits, and none
  -- may leave the window. Stated as a band test rather than "y >= STRIP_H"
  -- so it holds for the bottom strip AND the original top header.
  local stripTop = Theme.STRIP_AT_BOTTOM and (simWinH - Theme.STRIP_H) or 0
  local stripBottom = stripTop + Theme.STRIP_H
  for _, r in ipairs(sliderRegions) do
    t.ok(r.y + r.h <= stripTop or r.y >= stripBottom,
      "strip-overlap test: slider region never overlaps the status strip band " ..
      "(y=" .. r.y .. " h=" .. r.h .. " strip=" .. stripTop .. ".." .. stripBottom .. ")")
    t.ok(r.y >= 0 and r.y + r.h <= simWinH,
      "strip-overlap test: slider region stays inside the window " ..
      "(y=" .. r.y .. " h=" .. r.h .. " simWinH=" .. simWinH .. ")")
  end

  t.ok(pnRegion ~= nil, "header-reachable test: page-name hotspot present alongside 5 slider regions")
  t.ok(gearRegion ~= nil, "header-reachable test: gear hotspot present alongside 5 slider regions")
  for _, r in ipairs({ pnRegion, gearRegion }) do
    local hit = Comp.hitTest(sState.hitRegions, r.x + r.w // 2, r.y + r.h // 2)
    t.ok(hit == r, "header-reachable test: header hotspot is reachable via hitTest at its own center, " ..
      "not shadowed by any of the 5 densely-packed slider regions")
  end

  -- (b) tapping the page-name hotspot must switch pages and must NOT
  -- enqueue a pipeline command or touch a slider value -- the historical
  -- failure mode this regression guards against (a chrome tap silently
  -- landing inside an invisible overflowing content region instead).
  local pcx, pcy = pnRegion.x + pnRegion.w // 2, pnRegion.y + pnRegion.h // 2
  local pendingBefore = sState.pipe:pending()
  local sliderValueBefore = sState["slider_sl1"]
  toolDef.event(sState, EVT_TOUCH, TOUCH_START, pcx, pcy)
  t.eq(sState.router.activeKey, "page1",
    "header-reachable test: tap on the page-name hotspot switched pages (not swallowed by a slider)")
  t.eq(sState.pipe:pending(), pendingBefore,
    "header-reachable test: the page-name tap did NOT enqueue a pipeline command")
  t.eq(sState["slider_sl1"], sliderValueBefore,
    "header-reachable test: the page-name tap did NOT set a slider value as a side effect")
  toolDef.event(sState, EVT_TOUCH, TOUCH_END, pcx, pcy)
end

-- ---- Protocol v2 (Task 2, spec §5): switch-driven page selection is DIRECT
-- position mapping -------------------------------------------------------
-- cfg.sources.pageSwitch names an optional switch Source ("" = disabled,
-- config.lua's default). wakeup() edge-detects its sign bucket (-1/0/+1,
-- dead-zoned around 0 -- main.lua's SWITCH_DEADZONE comment) and, on each
-- CHANGE, selects page1/page2/page3 DIRECTLY (low/mid/high -- REPLACES the
-- old Task 4 relative next/prev cycling entirely, per spec §5: "a 3-position
-- switch: value buckets low/mid/high -> page1/2/3 ... moving the switch wins
-- at the moment it moves").
do
  local switchValue = 0
  local fakeSwitch = { value = function(_) return switchValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    requestedSources[name] = true
    if name == "SwitchPage" then return fakeSwitch end
    return nil
  end

  local seededContent = Config.serialize({ sources = { pageSwitch = "SwitchPage" } })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local swState = toolDef.create()
  io.open = prevIoOpen

  t.eq(swState.cfg.sources.pageSwitch, "SwitchPage", "switch test: pageSwitch source name loaded from config")

  toolDef.event(swState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(swState)  -- acquireSources() resolves the fake switch source; value()==0 -> no edge yet (starts at bucket 0)
  t.ok(swState.sources.pageSwitch ~= nil, "switch test: pageSwitch source acquired once configured")
  t.eq(swState.router.activeKey, "page1", "switch test: starts on page1 (default), unaffected by an already-centered switch at boot")

  switchValue = 1  -- bucket 0->+1 edge: DIRECTLY selects page3 (high)
  toolDef.wakeup(swState)
  t.eq(swState.router.activeKey, "page3", "switch test: +1 bucket directly selects page3 (high position)")

  toolDef.wakeup(swState)  -- +1 held (still +1): no repeat, no-op re-selection
  t.eq(swState.router.activeKey, "page3", "switch test: holding +1 does not re-trigger anything")

  switchValue = -1  -- bucket +1->-1 edge: DIRECTLY selects page1 (low)
  toolDef.wakeup(swState)
  t.eq(swState.router.activeKey, "page1", "switch test: -1 bucket directly selects page1 (low position)")

  switchValue = 0  -- bucket -1->0 edge: DIRECTLY selects page2 (mid) -- proves the switch NAMES a page
  toolDef.wakeup(swState)  -- rather than merely "not low/not high"
  t.eq(swState.router.activeKey, "page2", "switch test: 0 bucket directly selects page2 (mid position)")

  toolDef.wakeup(swState)  -- 0 held: no repeat
  t.eq(swState.router.activeKey, "page2", "switch test: holding 0 does not re-trigger anything")

  -- Screen taps still work at any time, independent of the switch's last
  -- position (spec §5: "screen taps still work"; "taps win until the switch
  -- next moves"). Protocol v2 (Task 2b, spec §5b): "a tap" is now the
  -- page-name hotspot's forward cycle (navigateToPage), not a direct jump --
  -- currently on page2 (the switch's last selection), cycling to page1
  -- still proves a manual tap overrides wherever the switch last left it.
  t.eq(swState.router.activeKey, "page2", "switch test: still on page2 (the switch's last selection) before the manual tap")
  navigateToPage(toolDef, swState, "page1")
  t.eq(swState.router.activeKey, "page1", "switch test: a manual tap overrides wherever the switch last left it")

  -- Moving the switch again wins over the manual tap above.
  switchValue = 1
  toolDef.wakeup(swState)
  t.eq(swState.router.activeKey, "page3", "switch test: moving the switch again wins over the earlier manual tap")

  toolDef.close(swState)
  system.getSource = realGetSource
end

-- Clamped to existing: a command set that only references page1/page2 (no
-- page3 at all) must no-op, not error, when the switch selects the ABSENT
-- high position.
do
  local switchValue = 0
  local fakeSwitch = { value = function(_) return switchValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "SwitchPage2" then return fakeSwitch end
    return nil
  end
  local twoPageCommands = {
    { id = "cp1", label = "Cp1", kind = "momentary", slot = 1, page = "page1" },
    { id = "cp2", label = "Cp2", kind = "momentary", slot = 2, page = "page2" },
  }
  local seededContent = Config.serialize({ sources = { pageSwitch = "SwitchPage2" }, commands = twoPageCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local clampState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(clampState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(clampState)  -- acquires the fake source; value()==0 -> no edge yet
  t.eq(#clampState.pages, 2, "clamp test: only page1/page2 exist (page3 unreferenced)")
  t.eq(clampState.router.activeKey, "page1", "clamp test: starts on page1")

  switchValue = 1  -- bucket 0->+1: would select page3 (index 3), which does not exist
  local clampOk = pcall(toolDef.wakeup, clampState)
  t.ok(clampOk, "clamp test: selecting an absent page index does not error")
  t.eq(clampState.router.activeKey, "page1", "clamp test: router stays put when the target page index is absent (no-op, not a crash)")

  switchValue = -1  -- bucket +1->-1: selects page1 (index 1), which DOES exist
  toolDef.wakeup(clampState)
  t.eq(clampState.router.activeKey, "page1", "clamp test: low position still selects the page that DOES exist")

  toolDef.close(clampState)
  system.getSource = realGetSource
end

-- ---- Fix-wave finding 4 (Trivial, fixed): switch buckets map to CANONICAL
-- page identity (page1/page2/page3), not a raw index into state.pages'
-- filtered list -- exposed only when an EARLIER canonical page is absent,
-- shifting a LATER page into an earlier filtered index. page1 is absent
-- here (only page2/page3 referenced): the old index-based mapping would
-- have mislabeled every switch position (low->page2, mid->page3,
-- high->no-op); the fix must select page2 for MID, page3 for HIGH, and
-- no-op (clamped) for LOW, since page1 genuinely doesn't exist. -----------
do
  local switchValue = 0
  local fakeSwitch = { value = function(_) return switchValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "SwitchPage2b" then return fakeSwitch end
    return nil
  end
  local noPage1Commands = {
    { id = "np1", label = "Np1", kind = "momentary", slot = 1, page = "page2" },
    { id = "np2", label = "Np2", kind = "momentary", slot = 2, page = "page3" },
  }
  local seededContent = Config.serialize({ sources = { pageSwitch = "SwitchPage2b" }, commands = noPage1Commands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return seededContent end, close = function(_) end }
    end
    return prevIoOpen(path, mode)
  end
  local idState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(idState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(idState)  -- acquires the fake source; value()==0 -> no edge yet
  t.eq(#idState.pages, 2, "identity test: only page2/page3 exist (page1 unreferenced)")
  t.eq(idState.router.activeKey, "page2", "identity test: starts on page2 (the first CANONICAL page actually present)")

  switchValue = -1  -- LOW: canonically page1, which does not exist here
  toolDef.wakeup(idState)
  t.eq(idState.router.activeKey, "page2",
    "identity test: LOW means page1 specifically -- absent, so no-op, NOT a fallback onto page2 (the old index-1 bug)")

  switchValue = 0  -- MID: canonically page2, which DOES exist
  toolDef.wakeup(idState)
  t.eq(idState.router.activeKey, "page2", "identity test: MID selects page2, its real canonical identity")

  switchValue = 1  -- HIGH: canonically page3, which DOES exist
  toolDef.wakeup(idState)
  t.eq(idState.router.activeKey, "page3",
    "identity test: HIGH selects page3 (the old index-3-into-a-2-entry-list bug would have no-opped here instead)")

  toolDef.close(idState)
  system.getSource = realGetSource
end

-- ---- Protocol v2 (Task 2b review fix, Minor): switch-driven page change
-- while a state hold is live -----------------------------------------------
-- The hold is a completely independent system from page selection --
-- selectPageForSwitch only ever calls state.router:setPage(), it never
-- touches state.pipe/state.stateHoldId at all -- so a switch move mid-hold
-- must leave the hold running COMPLETELY unaffected (band still asserting,
-- the page changes underneath it), and TOUCH_END afterwards must still
-- release it cleanly.
do
  local switchValue = 0
  local fakeSwitch = { value = function(_) return switchValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "SwitchPage3" then return fakeSwitch end
    return nil
  end
  -- page2/page3 need at least one command each too -- state.pages only
  -- ever lists REFERENCED pages (ui/pages.lua's PG.pagesFor), and the
  -- switch's bucket=+1 below targets page INDEX 3 -- with only sh1 (page1)
  -- configured, state.pages would have a single entry and the switch would
  -- (correctly) no-op per the "clamped to existing" rule, never actually
  -- exercising the switch-vs-hold interaction this test is for.
  local holdCommands = {
    { id = "sh1", label = "Sh1", kind = "state", slot = 33, page = "page1", at = 1, w = 2, h = 2 },
    { id = "sh2", label = "Sh2", kind = "momentary", slot = 1, page = "page2" },
    { id = "sh3", label = "Sh3", kind = "momentary", slot = 2, page = "page3" },
  }
  local seededContent = Config.serialize({ sources = { pageSwitch = "SwitchPage3" }, commands = holdCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local shState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(shState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(shState)  -- acquires the fake switch source; value()==0 -> no edge yet
  toolDef.paint(shState)

  local sh1Region = nil
  for _, r in ipairs(shState.hitRegions) do
    if r.cmd and r.cmd.id == "sh1" then sh1Region = r end
  end
  t.ok(sh1Region ~= nil, "switch-vs-hold test: sh1 hit-region present")
  local scx, scy = sh1Region.x + sh1Region.w // 2, sh1Region.y + sh1Region.h // 2
  toolDef.event(shState, EVT_TOUCH, TOUCH_START, scx, scy)  -- start the hold, no release yet

  local shCmdSrc = { lastValue = nil }
  function shCmdSrc:value(x) self.lastValue = x end
  sourceDefs.DroidixCmd.wakeup(shCmdSrc)
  t.ok(shCmdSrc.lastValue ~= 0, "switch-vs-hold test: band is live before the switch moves")
  t.eq(shState.stateHoldId, "sh1", "switch-vs-hold test: stateHoldId names the live hold")

  -- Move the switch: page selection runs, the hold is untouched.
  switchValue = 1  -- bucket 0->+1: selects page3
  toolDef.wakeup(shState)
  t.eq(shState.router.activeKey, "page3", "switch-vs-hold test: the switch still selects a page while a hold is live")
  sourceDefs.DroidixCmd.wakeup(shCmdSrc)
  t.ok(shCmdSrc.lastValue ~= 0, "switch-vs-hold test: the band is STILL asserting after the switch-driven page change")
  t.eq(shState.stateHoldId, "sh1", "switch-vs-hold test: stateHoldId is unaffected by the switch-driven page change")
  t.ok(shState.pipe:busy(), "switch-vs-hold test: the pipeline is still busy (holding) after the page change")

  -- TOUCH_END afterwards still releases cleanly (event()'s TOUCH_END path
  -- never re-hit-tests by coordinate, so the now-different active page has
  -- no bearing on this).
  toolDef.event(shState, EVT_TOUCH, TOUCH_END, scx, scy)
  sourceDefs.DroidixCmd.wakeup(shCmdSrc)
  t.eq(shCmdSrc.lastValue, RELEASED_IDLE, "switch-vs-hold test: TOUCH_END after the page change still deasserts the band")
  t.ok(shState.stateHoldId == nil, "switch-vs-hold test: TOUCH_END after the page change clears stateHoldId")
  t.ok(not shState.pipe:busy(), "switch-vs-hold test: pipeline idle after the trailing TOUCH_END")

  toolDef.close(shState)
  system.getSource = realGetSource
end

-- Disabled when unset: the default cfg.sources.pageSwitch is "" (config.lua)
-- -- acquireSources() must never resolve a Source for it, and the router
-- must never change pages on its own across many wakeup() ticks.
do
  local dsState = toolDef.create()
  t.eq(dsState.cfg.sources.pageSwitch, "", "disabled test: default pageSwitch is the empty-string sentinel")
  toolDef.event(dsState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  local startKey = dsState.router.activeKey
  for _ = 1, 10 do toolDef.wakeup(dsState) end
  t.ok(dsState.sources.pageSwitch == nil, "disabled test: pageSwitch source never acquired when unset")
  t.eq(dsState.router.activeKey, startKey, "disabled test: page never changes on its own when pageSwitch is unset")
  t.ok(not requestedSources[""], "disabled test: system.getSource(\"\") is never called for the disabled sentinel")
  toolDef.close(dsState)
end

-- ---- Task 5: debug overlay bitmap RAM readout (guarded) --------------------
-- system.getMemoryUsage() is Since 1.1.0 per the LuaDoc, but this file's own
-- `system` stub never defines it -- every debugOverlay-enabled paint() call
-- above already proves the guarded-absent path doesn't crash. This proves
-- the other half: when it IS available, the overlay actually reads and
-- displays luaBitmapsRamAvailable specifically (docs/research/
-- ethos-image-ui.md sec1.5's cited field), not just react to
-- system.getMemoryUsage's mere existence.
do
  local dbgState = toolDef.create()
  dbgState.cfg.debugOverlay = true
  toolDef.event(dbgState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(dbgState)  -- must not error: debugOverlay on, getMemoryUsage absent

  local drawnTexts = {}
  local realDrawText = lcd.drawText
  lcd.drawText = function(x, y, text, flag)
    drawnTexts[#drawnTexts + 1] = text
    return realDrawText(x, y, text, flag)
  end

  system.getMemoryUsage = function() return { luaBitmapsRamAvailable = 123456 } end
  toolDef.paint(dbgState)
  system.getMemoryUsage = nil
  lcd.drawText = realDrawText

  local sawBmp = false
  for _, txt in ipairs(drawnTexts) do
    if txt:find("BMP") and txt:find("120") then sawBmp = true end  -- 123456 // 1024 = 120
  end
  t.ok(sawBmp,
    "debug overlay includes a BMP KB readout from system.getMemoryUsage().luaBitmapsRamAvailable when available")
end

-- ---- Task 2 (2026-08-04-droidix-configurator): editable tab names --------
-- End-to-end proof that cfg.pageTitles actually reaches the real tab-rail
-- draw call, not just ui/pages.lua's own unit-level PG.pagesFor tests
-- (test_pages.lua): a custom title, loaded from a (faked) on-disk config,
-- must render UPPERCASE in the same drawText calls CP.drawTabRail makes
-- for every other tab, and a page with no override must still show its
-- built-in uppercase title alongside it.
do
  local customCfg = Config.defaults()
  customCfg.pageTitles = { sounds = "Show Time" }
  local customContent = Config.serialize(customCfg)

  -- Scoped io.open override (same save/restore convention as the
  -- lcd.drawText wrap below): serves `customContent` for THIS create()'s
  -- Config.load() read, restored immediately after -- every other
  -- create() in this file keeps going through the test-wide io.open
  -- (read-mode -> nil -> Config.load falls back to plain defaults).
  local savedIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then
      return { read = function(_, _) return customContent end, close = function() end }
    end
    return savedIoOpen(path, mode)
  end
  local titledState = toolDef.create()
  io.open = savedIoOpen

  toolDef.event(titledState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip

  -- Protocol v2 (Task 2b, spec §5b): the retired tab rail used to draw
  -- EVERY page's title in one paint() call; the header's page-name slot
  -- only ever shows the CURRENT page's title now (status.pageName,
  -- wakeup()'s own cache). Check page1 (the override) and page2 (no
  -- override) in two SEPARATE paints, navigating between them.
  local function drawnTextsFor(fn)
    local drawnTexts = {}
    local realDrawText = lcd.drawText
    lcd.drawText = function(x, y, text, flag)
      drawnTexts[#drawnTexts + 1] = text
      return realDrawText(x, y, text, flag)
    end
    fn()
    lcd.drawText = realDrawText
    return drawnTexts
  end
  local function sawText(texts, target)
    for _, txt in ipairs(texts) do
      if txt == target then return true end
    end
    return false
  end

  toolDef.wakeup(titledState)  -- caches status.pageName for the initial (page1) page
  local page1Texts = drawnTextsFor(function() toolDef.paint(titledState) end)
  t.ok(sawText(page1Texts, "SHOW TIME"),
    "cfg.pageTitles override ('Show Time') renders UPPERCASE in the header's own page-name drawText calls")
  t.ok(not sawText(page1Texts, "SOUNDS"), "the overridden page's built-in title ('SOUNDS') is not ALSO drawn")

  navigateToPage(toolDef, titledState, "page2")
  toolDef.wakeup(titledState)  -- caches status.pageName for the newly-active page2
  local page2Texts = drawnTextsFor(function() toolDef.paint(titledState) end)
  t.ok(sawText(page2Texts, "MOVES"), "a page with no override still renders its built-in uppercase title ('MOVES')")
end

-- ---- Protocol v2 (Task 2, spec §3, Global Constraints): mask-driven
-- confirmed/unconfirmed render (fake stateFeedback source) -----------------
-- A feedbackBit-carrying state command renders CONFIRMED from the live ack
-- mask when a source is configured/resolving; an optimistic local flip made
-- BEFORE the mask catches up renders the dimmer/shorter UNCONFIRMED variant
-- instead, and reverts to confirmed the instant a later mask read agrees.
do
  local maskValue = 0
  local fakeMask = { value = function(_) return maskValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "AckMask" then return fakeMask end
    return nil
  end

  local fbCommands = {
    { id = "fb1", label = "Fb1", kind = "state", slot = 33, page = "page1", feedbackBit = 0 },
  }
  local seededContent = Config.serialize({ sources = { stateFeedback = "AckMask" }, commands = fbCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local mState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(mState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(mState)  -- acquires the fake mask source; mask=0 -> bit0 off
  toolDef.paint(mState)

  local fb1Region = nil
  for _, r in ipairs(mState.hitRegions) do
    if r.cmd and r.cmd.id == "fb1" then fb1Region = r end
  end
  t.ok(fb1Region ~= nil, "mask test: fb1 hit-region present")
  t.eq(mState.status.stateFeedbackMask, 0, "mask test: the live mask (0) is threaded onto state.status")
  t.eq(recordedButtonOpts["FB1"].latched, false, "mask test: bit0 off -> fb1 renders un-engaged")

  -- A local optimistic TAP (no wakeup() in between -- the mask sync hasn't
  -- re-run yet) flips it on, but the mask itself still says off: renders
  -- ENGAGED but UNCONFIRMED.
  do
    local cx, cy = fb1Region.x + fb1Region.w // 2, fb1Region.y + fb1Region.h // 2
    toolDef.event(mState, EVT_TOUCH, TOUCH_START, cx, cy)
    toolDef.event(mState, EVT_TOUCH, TOUCH_END, cx, cy)
  end
  t.eq(mState.stateEngaged["fb1"], true, "mask test: the optimistic tap flips stateEngaged on locally")
  t.eq(mState.stateUnconfirmed["fb1"], true, "mask test: the optimistic flip is marked unconfirmed")
  toolDef.paint(mState)  -- no wakeup() call -- the mask sync has not run since the tap
  t.eq(recordedButtonOpts["FB1"].latched, true, "mask test: renders engaged after the optimistic tap")
  t.eq(recordedButtonOpts["FB1"].confirmed, false,
    "mask test: renders UNCONFIRMED (dimmer/shorter seat line) while the ack mask hasn't caught up yet")

  -- Fix-wave finding 2 (Important, stale-mask race): the mask sample itself
  -- has NOT changed (still 0, still disagreeing) -- several MORE wakeup()
  -- ticks must NOT revert the optimistic flip. Pre-fix, wakeup()'s mask-sync
  -- block re-derived from this same stale sample every tick and stomped the
  -- optimistic guess back to "off" within one tick of the tap (long before
  -- STATE_ACK_TIMEOUT_MS, and long before the robot could plausibly have
  -- acked anything) -- this is the direct regression proof that it no
  -- longer does.
  for _ = 1, 10 do toolDef.wakeup(mState) end
  t.eq(mState.stateEngaged["fb1"], true,
    "mask test (fix-wave 2): several ticks against an UNCHANGED stale mask sample do not revert the optimistic flip")
  t.eq(mState.stateUnconfirmed["fb1"], true,
    "mask test (fix-wave 2): stays unconfirmed (still waiting), not reverted, while the mask sample is unchanged")
  toolDef.paint(mState)
  t.eq(recordedButtonOpts["FB1"].latched, true, "mask test (fix-wave 2): still renders engaged after the stale-mask ticks")
  t.eq(recordedButtonOpts["FB1"].confirmed, false, "mask test (fix-wave 2): still renders unconfirmed, not flipped back")

  -- The mask now agrees (robot acked the toggle): the NEXT wakeup() syncs
  -- it, clearing the unconfirmed flag and rendering the normal confirmed
  -- seat line.
  maskValue = 1  -- bit0 on
  toolDef.wakeup(mState)
  t.eq(mState.stateUnconfirmed["fb1"], nil, "mask test: a later matching mask read clears the unconfirmed flag")
  toolDef.paint(mState)
  t.eq(recordedButtonOpts["FB1"].latched, true, "mask test: still engaged once the mask agrees")
  t.eq(recordedButtonOpts["FB1"].confirmed, true, "mask test: renders CONFIRMED once the ack mask catches up")

  -- The mask is authoritative: it can flip the local flag even with no tap
  -- at all (e.g. the robot toggled it via some other trigger).
  maskValue = 0
  toolDef.wakeup(mState)
  t.eq(mState.stateEngaged["fb1"], false, "mask test: the mask can flip the render with no local tap at all")

  toolDef.close(mState)
  system.getSource = realGetSource
end

-- ---- Fix-wave finding 2 (Important): STATE_ACK_TIMEOUT_MS give-up path --
-- an optimistic flip that NEVER gets confirmed (mask sample never changes
-- at all -- a miswired/unimplemented feedbackBit) must not wait forever:
-- past STATE_ACK_TIMEOUT_MS it silently reverts to the mask's own current
-- truth and clears unconfirmed, with no bus announce (main.lua has no
-- announce event tied to state-engaged/unconfirmed changes at all -- this
-- is purely a display correction). -----------------------------------------
do
  local maskValue = 0  -- bit0 off, and stays off for this whole test -- never acks
  local fakeMask = { value = function(_) return maskValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "AckTimeout" then return fakeMask end
    return nil
  end

  local toCommands = {
    { id = "to1", label = "To1", kind = "state", slot = 33, page = "page1", feedbackBit = 0 },
  }
  local seededContent = Config.serialize({ sources = { stateFeedback = "AckTimeout" }, commands = toCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local toState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(toState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(toState)  -- acquires the fake mask source; mask=0 -> bit0 off
  toolDef.paint(toState)

  local to1Region = nil
  for _, r in ipairs(toState.hitRegions) do
    if r.cmd and r.cmd.id == "to1" then to1Region = r end
  end
  t.ok(to1Region ~= nil, "timeout test: to1 hit-region present")

  local tcx, tcy = to1Region.x + to1Region.w // 2, to1Region.y + to1Region.h // 2
  toolDef.event(toState, EVT_TOUCH, TOUCH_START, tcx, tcy)
  toolDef.event(toState, EVT_TOUCH, TOUCH_END, tcx, tcy)
  t.eq(toState.stateEngaged["to1"], true, "timeout test: the optimistic tap flips stateEngaged on locally")
  t.eq(toState.stateUnconfirmed["to1"], true, "timeout test: the optimistic flip is marked unconfirmed")

  -- Well under STATE_ACK_TIMEOUT_MS(3000ms) -- at TICK_MS(20ms) fallback,
  -- 50 ticks is 1000ms. The mask sample never changes (still 0), so per
  -- fix-wave finding 2's own stale-mask fix this must NOT have reverted yet.
  for _ = 1, 50 do toolDef.wakeup(toState) end
  t.eq(toState.stateEngaged["to1"], true, "timeout test: still engaged well before STATE_ACK_TIMEOUT_MS elapses")
  t.eq(toState.stateUnconfirmed["to1"], true, "timeout test: still unconfirmed well before STATE_ACK_TIMEOUT_MS elapses")

  -- Cross STATE_ACK_TIMEOUT_MS(3000ms) total elapsed since the tap -- 200
  -- more ticks at 20ms is another 4000ms, comfortably past it. The mask
  -- STILL never confirmed (maskValue stays 0 throughout) -- the give-up
  -- path must now have silently reverted to the mask's own truth (off) and
  -- cleared unconfirmed.
  for _ = 1, 200 do toolDef.wakeup(toState) end
  t.eq(toState.stateUnconfirmed["to1"], nil,
    "timeout test: STATE_ACK_TIMEOUT_MS elapsed with no ack -- unconfirmed silently cleared")
  t.eq(toState.stateEngaged["to1"], false,
    "timeout test: reverted to the mask's own (never-confirmed) truth once the timeout gave up waiting")
  toolDef.paint(toState)
  t.eq(recordedButtonOpts["TO1"].latched, false, "timeout test: renders un-engaged after the timeout reverts it")

  toolDef.close(toState)
  system.getSource = realGetSource
end

-- A state command with NO feedbackBit is ALWAYS rendered unconfirmed when
-- engaged, even with a live stateFeedback mask configured and resolving --
-- Global Constraints: "buttons without feedbackBit are always
-- optimistic-unconfirmed style when toggled."
do
  local fakeMask = { value = function(_) return 0 end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "AckMask2" then return fakeMask end
    return nil
  end
  local noFbCommands = {
    { id = "nfb1", label = "Nfb1", kind = "state", slot = 33, page = "page1" },  -- no feedbackBit
  }
  local seededContent = Config.serialize({ sources = { stateFeedback = "AckMask2" }, commands = noFbCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local nState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(nState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(nState)
  toolDef.paint(nState)
  local nfbRegion = nil
  for _, r in ipairs(nState.hitRegions) do
    if r.cmd and r.cmd.id == "nfb1" then nfbRegion = r end
  end
  local ncx, ncy = nfbRegion.x + nfbRegion.w // 2, nfbRegion.y + nfbRegion.h // 2
  toolDef.event(nState, EVT_TOUCH, TOUCH_START, ncx, ncy)
  toolDef.event(nState, EVT_TOUCH, TOUCH_END, ncx, ncy)
  toolDef.wakeup(nState)  -- even with a live (resolving) mask, a no-feedbackBit command ignores it
  toolDef.paint(nState)
  t.eq(recordedButtonOpts["NFB1"].latched, true, "no-feedbackBit test: tapping still engages it")
  t.eq(recordedButtonOpts["NFB1"].confirmed, false,
    "no-feedbackBit test: ALWAYS renders unconfirmed, even with a live mask configured/resolving")

  toolDef.close(nState)
  system.getSource = realGetSource
end

-- ---- Protocol v2 (Task 2, spec §3/§4): error flags -- rising-edge announce
-- + status-strip alert badge ------------------------------------------------
do
  local errValue = 0
  local fakeErr = { value = function(_) return errValue end }
  local realGetSource = system.getSource
  system.getSource = function(name)
    if name == "ErrFlags" then return fakeErr end
    return nil
  end

  local seededContent = Config.serialize({
    sources = { errorFlags = "ErrFlags" },
    errorLabels = { [2] = "Motor Stall" },
  })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local eState = toolDef.create()
  io.open = prevIoOpen

  local announced = {}
  eState.bus:on("robotError", function(label) announced[#announced + 1] = label end)

  toolDef.event(eState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(eState)  -- acquires the fake source; errValue=0 -> no announce, no badge
  t.eq(#announced, 0, "error test: no announce with mask 0")
  t.ok(not eState.status.errorActive, "error test: status.errorActive false with mask 0")

  errValue = (1 << 2)  -- bit 2 rises: configured label
  toolDef.wakeup(eState)
  t.eq(#announced, 1, "error test: a rising bit announces exactly once")
  t.eq(announced[1], "Motor Stall", "error test: the announce carries the CONFIGURED label (errorLabels[2])")
  t.ok(eState.status.errorActive, "error test: status.errorActive true once a bit is set")

  toolDef.wakeup(eState)  -- held, not rising again
  t.eq(#announced, 1, "error test: holding the same mask does not re-announce")

  -- A second bit, with NO configured label, falls back to 'Error N'.
  errValue = (1 << 2) | (1 << 5)
  toolDef.wakeup(eState)
  t.eq(#announced, 2, "error test: a second rising bit announces again")
  t.eq(announced[2], "Error 5", "error test: an unconfigured bit falls back to the generic 'Error N' label")

  errValue = 0  -- falling edge: no announce, badge clears
  toolDef.wakeup(eState)
  t.eq(#announced, 2, "error test: a falling edge never announces")
  t.ok(not eState.status.errorActive, "error test: status.errorActive clears once the mask returns to 0")

  -- End-to-end badge draw: re-raise and paint for real, proving main.lua
  -- actually threads status.errorActive into the SAME CP.drawStatusStrip
  -- call the component-level test exercises directly.
  errValue = (1 << 2)
  toolDef.wakeup(eState)
  local badgeRects = {}
  local curColor = nil
  local realColor, realDFR = lcd.color, lcd.drawFilledRectangle
  lcd.color = function(c) curColor = c; realColor(c) end
  lcd.drawFilledRectangle = function(x, y, w, h)
    badgeRects[#badgeRects + 1] = { x = x, y = y, w = w, h = h, color = curColor }
    return realDFR(x, y, w, h)
  end
  toolDef.paint(eState)
  lcd.color, lcd.drawFilledRectangle = realColor, realDFR
  local sawBadge = false
  for _, r in ipairs(badgeRects) do
    if r.w == Theme.ERROR_BADGE_SIZE and r.h == Theme.ERROR_BADGE_SIZE and r.color == eState.palette.crit then
      sawBadge = true
    end
  end
  t.ok(sawBadge, "error test: paint() actually draws the pal.crit alert badge while a bit is set")

  -- ---- Fix-wave finding 9 (Trivial): sensor DROPOUT (nil/unresolving)
  -- must be distinct from the robot confirming mask 0 -- dim badge, keep
  -- last labels, no spurious re-announce on recovery unless bits actually
  -- changed vs the last KNOWN mask. ----------------------------------------
  errValue = (1 << 2)
  toolDef.wakeup(eState)  -- re-baseline: bit2 (Motor Stall) active, source resolving normally
  t.ok(eState.status.errorActive, "dropout test: baseline -- badge active from bit2 before the dropout")
  t.ok(not eState.status.errorDropout, "dropout test: not in dropout while the source is resolving")
  local lastKnownMask = eState.status.errorMask
  local announcedBeforeDropout = #announced

  -- Simulate a telemetry dropout: the Source OBJECT persists (acquireSources
  -- only ever acquires once, lazily-forever), but its :value() now returns
  -- nil -- exactly what a momentary S.Port link loss would look like.
  errValue = nil
  toolDef.wakeup(eState)
  t.ok(eState.status.errorDropout, "dropout test: errorDropout set once the source stops resolving")
  t.eq(eState.status.errorMask, lastKnownMask, "dropout test: last KNOWN mask is preserved through the dropout, not reset to 0")
  t.ok(eState.status.errorActive, "dropout test: errorActive (badge) stays on -- last known state keeps showing, not cleared")
  t.eq(#announced, announcedBeforeDropout, "dropout test: losing the source alone never announces (not a bit transition)")

  -- Recovery to the EXACT SAME bits as before the dropout must NOT
  -- re-announce -- the bug this fix closes: collapsing dropout to mask 0
  -- would have made every still-set bit look like a fresh 0->1 transition.
  errValue = (1 << 2)
  toolDef.wakeup(eState)
  t.ok(not eState.status.errorDropout, "dropout test: errorDropout clears once the source resolves again")
  t.eq(#announced, announcedBeforeDropout, "dropout test: recovering to the SAME mask does not re-announce")
  t.eq(eState.status.errorMask, lastKnownMask, "dropout test: recovered mask matches the preserved last-known value")

  -- A bit that actually changed WHILE the link was down still announces
  -- correctly on recovery -- only what's actually different vs last known.
  errValue = nil
  toolDef.wakeup(eState)
  errValue = (1 << 2) | (1 << 7)  -- bit 7 newly set during the dropout, no configured label
  toolDef.wakeup(eState)
  t.eq(#announced, announcedBeforeDropout + 1, "dropout test: a bit that actually changed during the dropout announces, exactly once, on recovery")
  t.eq(announced[#announced], "Error 7", "dropout test: the newly-set bit (7) announces with its fallback label")

  -- Badge dims (not clears, not hides) while in dropout.
  errValue = nil
  toolDef.wakeup(eState)
  local dimBadgeRects = {}
  local curColor2 = nil
  local realColor2, realDFR2 = lcd.color, lcd.drawFilledRectangle
  lcd.color = function(c) curColor2 = c; realColor2(c) end
  lcd.drawFilledRectangle = function(x, y, w, h)
    dimBadgeRects[#dimBadgeRects + 1] = { x = x, y = y, w = w, h = h, color = curColor2 }
    return realDFR2(x, y, w, h)
  end
  toolDef.paint(eState)
  lcd.color, lcd.drawFilledRectangle = realColor2, realDFR2
  local sawDimBadge, sawCritBadge = false, false
  for _, r in ipairs(dimBadgeRects) do
    if r.w == Theme.ERROR_BADGE_SIZE and r.h == Theme.ERROR_BADGE_SIZE then
      if r.color == eState.palette.cardPressed then sawDimBadge = true end
      if r.color == eState.palette.crit then sawCritBadge = true end
    end
  end
  t.ok(sawDimBadge, "dropout test: badge draws DIMMED (pal.cardPressed) while in dropout, not hidden")
  t.ok(not sawCritBadge, "dropout test: badge does NOT draw the full alert color while in dropout")

  toolDef.close(eState)
  system.getSource = realGetSource
end

-- ---- Addendum (configurable status readouts, Task 2, spec §3b): statusItems
-- render, missing sensor, format cache --------------------------------------
do
  local function makeSource(initial)
    local v = initial
    return { value = function(_) return v end }, function(nv) v = nv end
  end

  local s1, setS1 = makeSource(21.5)
  local s2, setS2 = makeSource(50)
  local s3, setS3 = makeSource(1013)
  local s4 = { value = function(_) return 7 end }
  local s5 = { value = function(_) return 8 end }
  local realGetSource = system.getSource
  local sourceMap = { TEMP = s1, HUM = s2, ALT = s3, X4 = s4, X5 = s5 }
  system.getSource = function(name) return sourceMap[name] end

  -- 5 valid header items -- only the first 3 ever render (brief: "the first
  -- 3 header items shown"), but all 5 are still kept as statusItemDefs.
  local items5 = {
    { source = "TEMP", label = "temp", format = "%.1f", header = true },
    { source = "HUM",  label = "hum",  header = true },  -- default format "%g"
    { source = "ALT",  label = "alt",  header = true },
    { source = "X4",   label = "x4",   header = true },
    { source = "X5",   label = "x5",   header = true },
    { source = "",     label = "bad" },  -- invalid: empty source, skipped leniently
    { label = "also bad" },              -- invalid: missing source entirely, skipped
  }
  local seededContent = Config.serialize({ statusItems = items5 })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local siState = toolDef.create()
  io.open = prevIoOpen

  t.eq(#siState.statusItemDefs, 5, "statusItems test: 2 invalid entries are skipped leniently, 5 valid ones kept")
  t.eq(#siState.headerStatusItems, 3, "statusItems test: only the first 3 header items are ever rendered")
  t.eq(siState.headerStatusItems[1].label, "TEMP", "statusItems test: header items keep cfg order, uppercased")

  toolDef.event(siState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(siState)  -- acquires sources + first format pass

  t.eq(siState.headerStatusItems[1].cachedText, "21.5", "statusItems test: custom format '%.1f' applied")
  t.eq(siState.headerStatusItems[2].cachedText, "50", "statusItems test: default format '%g' applied")
  t.ok(not siState.headerStatusItems[1].missing, "statusItems test: a resolving source is not 'missing'")

  -- Format cache: the SAME raw value must not be reformatted on a later
  -- tick (a changed lastValue would be the only reason to rebuild).
  local cachedTextRef = siState.headerStatusItems[1].cachedText
  toolDef.wakeup(siState)
  t.eq(siState.headerStatusItems[1].cachedText, cachedTextRef, "statusItems test: unchanged value keeps the cached text (no rebuild)")

  -- A real value CHANGE rebuilds the cached text.
  setS1(22.7)
  toolDef.wakeup(siState)
  t.eq(siState.headerStatusItems[1].cachedText, "22.7", "statusItems test: a changed value rebuilds the cached text")

  -- Draw through the real strip: labels + values actually reach drawText.
  local drawnTexts = {}
  local realDrawText = lcd.drawText
  lcd.drawText = function(x, y, s, flags) drawnTexts[#drawnTexts + 1] = s; return realDrawText(x, y, s, flags) end
  toolDef.paint(siState)
  lcd.drawText = realDrawText
  local function saw(text)
    for _, s in ipairs(drawnTexts) do if s == text then return true end end
    return false
  end
  t.ok(saw("TEMP") and saw("HUM") and saw("ALT"), "statusItems test: the first 3 header labels actually draw")
  t.ok(saw("22.7"), "statusItems test: the updated formatted value actually draws")
  t.ok(not saw("X4") and not saw("X5"), "statusItems test: the 4th/5th header items never draw (capped at 3)")

  toolDef.close(siState)
  system.getSource = realGetSource
end

-- Missing sensor: a header item whose source never resolves renders "--",
-- flagged missing.
do
  local realGetSource = system.getSource
  system.getSource = function(_) return nil end
  local seededContent = Config.serialize({ statusItems = { { source = "Nope", label = "gone", header = true } } })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local missState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(missState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.wakeup(missState)
  t.eq(missState.headerStatusItems[1].cachedText, "--", "missing-sensor test: an unresolved source renders '--'")
  t.ok(missState.headerStatusItems[1].missing, "missing-sensor test: flagged missing")
  toolDef.close(missState)
  system.getSource = realGetSource
end

-- Format cache pcall fallback: a malformed format string never crashes,
-- falls back to a plain tostring() of the raw value.
do
  local fakeSrc = { value = function(_) return 42 end }
  local realGetSource = system.getSource
  system.getSource = function(name) if name == "Bad" then return fakeSrc end return nil end
  local seededContent = Config.serialize({ statusItems = { { source = "Bad", label = "bad", format = "%zzz", header = true } } })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local fmtState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(fmtState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  local ok = pcall(toolDef.wakeup, fmtState)
  t.ok(ok, "format-fallback test: a malformed format string never crashes wakeup()")
  t.eq(fmtState.headerStatusItems[1].cachedText, "42", "format-fallback test: falls back to tostring(raw) on a format error")
  toolDef.close(fmtState)
  system.getSource = realGetSource
end

-- 0 and 1 header items: no crash, exactly what's configured renders.
do
  t.eq(#state.headerStatusItems, 0, "0-items test: the file-wide default `state` has no statusItems configured")
  local ok = pcall(toolDef.paint, state)
  t.ok(ok, "0-items test: painting with zero statusItems never crashes")
end
do
  local fakeSrc = { value = function(_) return 5 end }
  local realGetSource = system.getSource
  system.getSource = function(name) if name == "One" then return fakeSrc end return nil end
  local seededContent = Config.serialize({ statusItems = { { source = "One", label = "one", header = true } } })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local oneState = toolDef.create()
  io.open = prevIoOpen
  t.eq(#oneState.headerStatusItems, 1, "1-item test: exactly one header item resolved")
  toolDef.event(oneState, EVT_TOUCH, TOUCH_START, 5, 5)
  local ok = pcall(function() toolDef.wakeup(oneState); toolDef.paint(oneState) end)
  t.ok(ok, "1-item test: a single statusItems entry paints without error")
  toolDef.close(oneState)
  system.getSource = realGetSource
end

-- ---- Addendum 2 (label marker elements, Task 2): no hit region + drawn ----
do
  local labelCommands = {
    { id = "hdr1", label = "Section", kind = "label", page = "page1", at = 1, w = 4, h = 1, color = "green" },
    { id = "btn1", label = "Go", kind = "momentary", slot = 1, page = "page1", at = 21, w = 2, h = 2 },
  }
  local seededContent = Config.serialize({ commands = labelCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local lState = toolDef.create()
  io.open = prevIoOpen
  t.ok(not lState.commandsBad, "label test: a page mixing a label and a button is not commandsBad")

  toolDef.event(lState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(lState)

  t.eq(#lState.labelRegions, 1, "label test: exactly one label region built")
  local labelRegion = lState.labelRegions[1]
  t.eq(labelRegion.cmd.id, "hdr1", "label test: the label region carries the label command")

  -- "No hit region": the label never appears in state.hitRegions at all --
  -- CP.hitTest can never match it.
  for _, r in ipairs(lState.hitRegions) do
    t.ok(r.cmd ~= labelRegion.cmd, "label test: the label command never appears in state.hitRegions")
  end
  local hit = Comp.hitTest(lState.hitRegions, labelRegion.rect.x + 2, labelRegion.rect.y + 2)
  t.ok(hit == nil, "label test: a coordinate over the label area hits NOTHING (falls through as a no-op)")

  -- A tap directly over the label's own area is unconsumed (falls through
  -- to `return false`) -- and must not press anything or invalidate.
  local pressedBefore = lState.pressedId
  local consumed = toolDef.event(lState, EVT_TOUCH, TOUCH_START,
    labelRegion.rect.x + 2, labelRegion.rect.y + 2)
  t.ok(not consumed, "label test: a tap over the label area is unconsumed (returns false)")
  t.eq(lState.pressedId, pressedBefore, "label test: tapping a label never sets pressedId")

  -- Drawn: CP.drawLabelMarker actually reaches drawText with the label's
  -- own (pre-uppercased) text.
  local drawnTexts = {}
  local realDrawText = lcd.drawText
  lcd.drawText = function(x, y, s, flags) drawnTexts[#drawnTexts + 1] = s; return realDrawText(x, y, s, flags) end
  toolDef.paint(lState)
  lcd.drawText = realDrawText
  local sawLabel = false
  for _, s in ipairs(drawnTexts) do
    if s == "SECTION" then sawLabel = true end
  end
  t.ok(sawLabel, "label test: paint() actually draws the label's uppercased text via CP.drawLabelMarker")

  -- The ordinary button on the same page still works normally alongside the
  -- non-interactive label.
  local btnRegion = nil
  for _, r in ipairs(lState.hitRegions) do
    if r.cmd and r.cmd.id == "btn1" then btnRegion = r end
  end
  t.ok(btnRegion ~= nil, "label test: the ordinary button on the same page still gets a real hit region")

  toolDef.close(lState)
end

-- ---- Addendum 3 (custom image buttons, Task 2): fallback + cache + overlays
do
  local loadCalls = {}
  local realLoadBitmap = lcd.loadBitmap
  lcd.loadBitmap = function(path)
    loadCalls[#loadCalls + 1] = path
    if path:find("good%.png") then return { stub = "good-bitmap" } end
    return nil  -- "missing.png": simulates a failed/unloadable load
  end
  -- CP.drawButton's opts.image branch calls lcdLike.drawBitmap -- stub it
  -- too (the file-wide `lcd` table doesn't define it by default; other
  -- blocks in this file that need it, e.g. the boot-emblem test, stub and
  -- restore it locally the same way).
  local realDrawBitmap = lcd.drawBitmap
  lcd.drawBitmap = function(_, _, _, _, _) end

  local imgCommands = {
    { id = "img1", label = "Img1", kind = "momentary", slot = 1, page = "page1", at = 1, w = 2, h = 2, image = "good.png" },
    { id = "img2", label = "Img2", kind = "momentary", slot = 2, page = "page1", at = 3, w = 2, h = 2, image = "missing.png" },
    { id = "img3", label = "Img3", kind = "momentary", slot = 3, page = "page1", at = 5, w = 2, h = 2 },  -- no image at all
  }
  local seededContent = Config.serialize({ commands = imgCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local iState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(iState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(iState)
  toolDef.paint(iState)
  toolDef.paint(iState)  -- repeated paints: same page, no rebuild, but prove the cache anyway

  local img1Region, img2Region, img3Region = nil, nil, nil
  for _, r in ipairs(iState.hitRegions) do
    if r.cmd and r.cmd.id == "img1" then img1Region = r end
    if r.cmd and r.cmd.id == "img2" then img2Region = r end
    if r.cmd and r.cmd.id == "img3" then img3Region = r end
  end
  t.ok(img1Region ~= nil and img2Region ~= nil and img3Region ~= nil, "image test: all three regions present")
  t.ok(img1Region.image ~= nil, "image test: a loadable image resolves to a real bitmap handle on the region")
  t.ok(img2Region.image == nil, "image test: an unloadable image falls back to nil (normal face rendering)")
  t.ok(img3Region.image == nil, "image test: no image field at all is nil too")

  t.eq(recordedButtonOpts["IMG1"].image, img1Region.image, "image test: CP.drawButton actually receives opts.image for img1")
  t.ok(recordedButtonOpts["IMG2"].image == nil, "image test: CP.drawButton receives opts.image == nil for the fallback case (img2)")

  -- Cache: state.hitRegions only rebuilds on a page change (paint()'s own
  -- hitRegionsKey guard), so 3 same-page paints above must not re-attempt
  -- either filename more than once each.
  local goodCalls, missingCalls = 0, 0
  for _, p in ipairs(loadCalls) do
    if p:find("good%.png") then goodCalls = goodCalls + 1 end
    if p:find("missing%.png") then missingCalls = missingCalls + 1 end
  end
  t.eq(goodCalls, 1, "image test: good.png loaded exactly once (cached), not re-attempted across repeated paints")
  t.eq(missingCalls, 1, "image test: missing.png attempted exactly once (negative-cached), never retried")

  -- Overlays: pressed state still threads through for an image button.
  local icx, icy = img1Region.x + img1Region.w // 2, img1Region.y + img1Region.h // 2
  toolDef.event(iState, EVT_TOUCH, TOUCH_START, icx, icy)
  toolDef.paint(iState)
  t.eq(recordedButtonOpts["IMG1"].pressed, true, "image test: pressed state still threads through for an image button")
  toolDef.event(iState, EVT_TOUCH, TOUCH_END, icx, icy)

  lcd.loadBitmap = realLoadBitmap
  lcd.drawBitmap = realDrawBitmap
  toolDef.close(iState)
end

-- ---- Protocol v2 (Task 2, spec §5): mixed-kind page -- a slider renders as
-- a track on the SAME page as buttons ("kinds mix freely on any page") ------
do
  toolDef.event(state, EVT_TOUCH, TOUCH_START, 5, 5)  -- no-op if already booted; harmless if not
  -- Protocol v2 (Task 2b, spec §5b): navigated via the page-name hotspot's
  -- forward cycle now (navigateToPage), not a direct tab tap.
  navigateToPage(toolDef, state, "page3")
  t.eq(state.router.activeKey, "page3", "mixed-page test: navigated to page3")

  local sawSlider, sawStateButton = false, false
  for _, r in ipairs(state.hitRegions) do
    if r.slider then sawSlider = true end
    if r.cmd and r.cmd.kind == "state" then sawStateButton = true end
  end
  t.ok(sawSlider, "mixed-page test: page3 renders at least one slider region")
  t.ok(sawStateButton, "mixed-page test: page3 ALSO renders at least one state-kind button region, on the SAME page")
end

-- ---- Protocol v2 (Task 2b, spec §5b): page-name hotspot -- explicit wrap +
-- no-op-on-single-page coverage ---------------------------------------------
-- (cyclePageNameTap's own contract, exercised directly and unambiguously --
-- navigateToPage already exercises this incidentally throughout the file
-- above, but this block pins the exact wrap/no-op behavior on its own.)
do
  -- Single page: a tap is a genuine no-op (no pageChanged, no error) -- same
  -- coverage as scenario B's own single-page check above, restated here
  -- directly against cyclePageNameTap's own documented guarantee.
  local onePageCommands = {
    { id = "op1", label = "Op1", kind = "momentary", slot = 1, page = "page1" },
  }
  local seededContent = Config.serialize({ commands = onePageCommands })
  local prevIoOpen = io.open
  io.open = function(path, mode)
    if mode == "r" then return { read = function(_, _) return seededContent end, close = function(_) end } end
    return prevIoOpen(path, mode)
  end
  local opState = toolDef.create()
  io.open = prevIoOpen

  toolDef.event(opState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(opState)
  local pageChangedCount = 0
  opState.bus:on("pageChanged", function() pageChangedCount = pageChangedCount + 1 end)
  local pnRegion = nil
  for _, r in ipairs(opState.hitRegions) do
    if r.pageName then pnRegion = r end
  end
  t.ok(pnRegion ~= nil, "wrap test: page-name hotspot present even for a single-page config")
  local pcx, pcy = pnRegion.x + pnRegion.w // 2, pnRegion.y + pnRegion.h // 2
  toolDef.event(opState, EVT_TOUCH, TOUCH_START, pcx, pcy)
  toolDef.event(opState, EVT_TOUCH, TOUCH_END, pcx, pcy)
  t.eq(opState.router.activeKey, "page1", "wrap test: single-page tap is a no-op (still page1)")
  t.eq(pageChangedCount, 0, "wrap test: single-page tap never emits pageChanged")
  toolDef.close(opState)

  -- Full 3-page default set: page1 -> page2 -> page3 -> WRAPS back to page1.
  local wrapState = toolDef.create()
  toolDef.event(wrapState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(wrapState)
  t.eq(wrapState.router.activeKey, "page1", "wrap test: 3-page default set starts on page1")

  local function tapPageNameOn(s)
    local region = nil
    for _, r in ipairs(s.hitRegions) do
      if r.pageName then region = r end
    end
    local cx, cy = region.x + region.w // 2, region.y + region.h // 2
    toolDef.event(s, EVT_TOUCH, TOUCH_START, cx, cy)
    toolDef.event(s, EVT_TOUCH, TOUCH_END, cx, cy)
    toolDef.paint(s)
  end

  tapPageNameOn(wrapState)
  t.eq(wrapState.router.activeKey, "page2", "wrap test: tap 1 cycles page1 -> page2")
  tapPageNameOn(wrapState)
  t.eq(wrapState.router.activeKey, "page3", "wrap test: tap 2 cycles page2 -> page3")
  tapPageNameOn(wrapState)
  t.eq(wrapState.router.activeKey, "page1", "wrap test: tap 3 WRAPS page3 -> page1 (not stuck, not an error)")
  toolDef.close(wrapState)
end

-- ---- Protocol v2 (Task 2b review fix, Important 1): no stale header title
-- after a page-name tap, with NO intervening wakeup() -----------------------
-- Reviewer-reproduced bug: a wakeup()-only cache for status.pageName went
-- stale for exactly one repaint on this exact path -- cyclePageNameTap
-- (event(), synchronous) changes state.router.activeKey and invalidates,
-- but the cache only ever refreshed inside wakeup(), which hadn't run yet.
-- The fix reads state.router:activePage().title directly in paint() every
-- time (no cache at all) -- this test drives EXACTLY the buggy sequence
-- (tap, then paint with NO wakeup() in between) and asserts the header
-- already shows the NEW page's title, not the old one.
do
  local pnState = toolDef.create()
  toolDef.event(pnState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  toolDef.paint(pnState)  -- initial paint: page1 active

  local function pageNameRegionOf(s)
    for _, r in ipairs(s.hitRegions) do
      if r.pageName then return r end
    end
  end
  local pnRegion = pageNameRegionOf(pnState)
  t.ok(pnRegion ~= nil, "staleness test: page-name hotspot present")
  local pcx, pcy = pnRegion.x + pnRegion.w // 2, pnRegion.y + pnRegion.h // 2

  -- Tap the hotspot: page1 -> page2. Deliberately NO toolDef.wakeup() call
  -- anywhere in this test -- the old cache would only ever have refreshed
  -- there.
  toolDef.event(pnState, EVT_TOUCH, TOUCH_START, pcx, pcy)
  toolDef.event(pnState, EVT_TOUCH, TOUCH_END, pcx, pcy)
  t.eq(pnState.router.activeKey, "page2", "staleness test: the tap already switched router.activeKey to page2")

  local drawnTexts = {}
  local realDrawText = lcd.drawText
  lcd.drawText = function(x, y, s, flags) drawnTexts[#drawnTexts + 1] = s; return realDrawText(x, y, s, flags) end
  toolDef.paint(pnState)  -- repaint immediately, still no wakeup() anywhere
  lcd.drawText = realDrawText

  local function saw(target)
    for _, s in ipairs(drawnTexts) do
      if s == target then return true end
    end
    return false
  end
  t.ok(saw("MOVES"), "staleness test: the very next paint() (no wakeup in between) already draws the NEW page's title")
  t.ok(not saw("SOUNDS"), "staleness test: the OLD page's title is not drawn (no one-paint-stale header)")

  toolDef.close(pnState)
end

io.open = realIoOpen

-- ---- Tile mode explains itself (hardware report, 2026-08-05) -------------
-- A widget dropped into a zone shorter than the grid needs used to render
-- ONLY a status strip stretched over the whole zone -- indistinguishable
-- from a broken widget ("banner, no buttons"). It must now draw the strip
-- at its natural height and, when there's room, say why and name the
-- measured zone.
do
  local tState = toolDef.create()
  tState.boot.state = "done"
  local prevGetWin = lcd.getWindowSize
  lcd.getWindowSize = function() return 784, 120 end  -- short zone -> tile mode

  local texts = {}
  local prevDrawText = lcd.drawText
  lcd.drawText = function(x, y, s, ...) texts[#texts + 1] = { x = x, y = y, s = tostring(s) } end
  local rects = {}
  local prevDFR = lcd.drawFilledRectangle
  lcd.drawFilledRectangle = function(x, y, w, h) rects[#rects + 1] = { x = x, y = y, w = w, h = h } end

  widgetDef.paint(tState)

  lcd.drawText = prevDrawText
  lcd.drawFilledRectangle = prevDFR
  lcd.getWindowSize = prevGetWin

  -- Match this file's theme copy to the scale main.lua just painted at, so
  -- the geometry below compares against the same STRIP_H it actually drew
  -- (restored to the simulated-window scale at the end of the block).
  Theme.applyScale(784, 120)

  t.ok(tState.tileMode, "tile-mode hint: a 784x120 zone does engage tile mode")

  -- The strip's own card fill must be STRIP_H tall, not the whole zone.
  -- (A full-zone rect still legitimately appears here -- that's the
  -- background fill every paint starts with -- so this looks for the
  -- strip's own natural-height rect instead of the absence of a big one.)
  local naturalStrip = false
  for _, r in ipairs(rects) do
    if r.x == 0 and r.y == 0 and r.w == 784 and r.h == Theme.STRIP_H then naturalStrip = true end
  end
  t.ok(naturalStrip,
    "tile-mode hint: the strip draws at its natural STRIP_H height, not stretched over the zone")

  local hintWhy, hintSize = nil, nil
  for _, tx in ipairs(texts) do
    if tx.s:find("Zone too short") then hintWhy = tx end
    if tx.s:find("784x120") then hintSize = tx end
  end
  t.ok(hintWhy ~= nil, "tile-mode hint: says WHY there are no buttons")
  t.ok(hintSize ~= nil, "tile-mode hint: names the measured zone (784x120) so the fix is obvious")
  local need = Theme.STRIP_H + (Grid.ROWS + 1) * Theme.GUTTER_COMPACT + Grid.ROWS * Theme.MIN_CELL_H
  t.ok(hintSize ~= nil and hintSize.s:find(tostring(need)) ~= nil,
    "tile-mode hint: also names the height the grid needs (" .. need .. ")")

  -- A genuinely tiny tile (shorter than the strip itself) draws no hint at
  -- all rather than clipped text.
  local texts2 = {}
  lcd.getWindowSize = function() return 160, 30 end
  lcd.drawText = function(x, y, s, ...) texts2[#texts2 + 1] = tostring(s) end
  widgetDef.paint(tState)
  lcd.drawText = prevDrawText
  lcd.getWindowSize = prevGetWin
  local anyHint = false
  for _, s in ipairs(texts2) do if s:find("Zone too short") then anyHint = true end end
  t.ok(not anyHint, "tile-mode hint: a tile too small for the text draws no hint (no clipped copy)")

  Theme.applyScale(simWinW, simWinH)  -- restore this file's copy for later blocks
end

-- ---- Debug overlay clears the status strip (2026-08-05) -----------------
-- The overlay is the one on-screen tool for watching live CMD/ARG values
-- while pressing buttons, and it used to draw straight over the status
-- strip once the strip moved to the bottom of the window.
do
  local oState = widgetDef.create()
  oState.boot.state = "done"
  oState.cfg.debugOverlay = true

  local texts = {}
  local prevDrawText = lcd.drawText
  lcd.drawText = function(x, y, s, ...)
    texts[#texts + 1] = { x = x, y = y, s = tostring(s) }
    return prevDrawText(x, y, s, ...)
  end
  widgetDef.paint(oState)
  lcd.drawText = prevDrawText

  local dbg = nil
  for _, t2 in ipairs(texts) do
    -- Protocol v3: the overlay reports the raw SBUS on the ladder channel,
    -- the bank channel and the slider, so a robot-side capture can be read
    -- straight off the screen.
    if t2.s:find("LAD ", 1, true) and t2.s:find("ALT ", 1, true)
      and t2.s:find("ARG ", 1, true) then dbg = t2 end
  end
  t.ok(dbg ~= nil, "debug overlay: the LAD/ALT/ARG line is drawn when debugOverlay is on")

  local stripTop = Theme.STRIP_AT_BOTTOM and (simWinH - Theme.STRIP_H) or 0
  local stripBottom = stripTop + Theme.STRIP_H
  t.ok(dbg.y < stripTop or dbg.y >= stripBottom,
    "debug overlay: its text sits clear of the status strip band " ..
    "(y=" .. tostring(dbg.y) .. " strip=" .. stripTop .. ".." .. stripBottom .. ")")
  t.ok(dbg.y >= 0 and dbg.y < simWinH, "debug overlay: stays inside the window")
end

-- ---- A hold whose release is never reported (field bug, 2026-08-05) -----
-- Traced on the real ETHOS event stream: a SHORT press gets
-- TOUCH_START -> TOUCH_END, but once a press becomes a long gesture ETHOS
-- emits TOUCH_LONG and then stops reporting that touch entirely -- no
-- TOUCH_END, ever. The state hold therefore stayed asserted on the wire
-- after the user let go, so the robot kept seeing the command. A watchdog
-- on touch ACTIVITY releases it; these tests pin both halves.
do
  local hState = widgetDef.create()
  hState.boot.state = "done"
  navigateToPage(widgetDef, hState, "page3")  -- state-kind commands live here

  local stateRegion = nil
  for _, r in ipairs(hState.hitRegions) do
    if r.cmd and r.cmd.kind == "state" then stateRegion = r end
  end
  t.ok(stateRegion ~= nil, "stuck-hold test: found a state button to press")

  local cx = stateRegion.x + stateRegion.w // 2
  local cy2 = stateRegion.y + stateRegion.h // 2
  local cmdSrc = { lastValue = nil }
  function cmdSrc:value(v) self.lastValue = v end

  -- Press, then let ETHOS go silent exactly as it does after TOUCH_LONG:
  -- no further events at all, just wakeup ticks.
  widgetDef.event(hState, EVT_TOUCH, TOUCH_START, cx, cy2)
  widgetDef.wakeup(hState)
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  t.ok(cmdSrc.lastValue ~= 0, "stuck-hold test: the band is asserted while held")
  t.ok(hState.stateHoldId ~= nil, "stuck-hold test: a hold is in flight")

  -- Tick past the silence window with no touch events (finger already lifted,
  -- ETHOS just never said so).
  for _ = 1, 90 do widgetDef.wakeup(hState) end   -- 90 * 20ms = 1800ms > the 1500ms window

  t.ok(hState.stateHoldId == nil, "stuck-hold test: the watchdog ended the abandoned hold")
  sourceDefs.DroidixCmd.wakeup(cmdSrc)
  t.eq(cmdSrc.lastValue, RELEASED_IDLE, "stuck-hold test: the wire returns to idle -- the robot stops seeing the command")
  t.ok(hState.pressedId == nil, "stuck-hold test: the button stops looking pressed")
  t.ok(hState.stateEngaged[stateRegion.cmd.id] ~= true,
    "stuck-hold test: an abandoned hold does NOT optimistically flip the state (that is tap-only)")
end
do
  -- The watchdog must NOT cut a hold that is still being touched: any touch
  -- event (a resting finger's TOUCH_MOVE) refreshes its clock.
  local hState = widgetDef.create()
  hState.boot.state = "done"
  navigateToPage(widgetDef, hState, "page3")
  local stateRegion = nil
  for _, r in ipairs(hState.hitRegions) do
    if r.cmd and r.cmd.kind == "state" then stateRegion = r end
  end
  local cx = stateRegion.x + stateRegion.w // 2
  local cy2 = stateRegion.y + stateRegion.h // 2
  widgetDef.event(hState, EVT_TOUCH, TOUCH_START, cx, cy2)
  -- 1.2s of holding, with the odd touch event as a real finger produces.
  for round = 1, 6 do
    for _ = 1, 50 do widgetDef.wakeup(hState) end   -- 1000ms, inside the window
    widgetDef.event(hState, EVT_TOUCH, TOUCH_START, cx, cy2)  -- stands in for TOUCH_MOVE
  end
  t.ok(hState.stateHoldId ~= nil,
    "held-and-still-touching: the watchdog leaves a live hold alone while touch events keep arriving")
end

t.done()
