-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Host test for main.lua's native-form settings page (Task 11).
-- Not a simulator: stubs the ETHOS globals main.lua touches, PLUS a `form`
-- stub that records every form.clear()/addLine()/addNumberField()/
-- addBooleanField() call (mirroring the real 1.6.6 signatures VERIFIED via
-- live LuaDoc + firmware strings — see main.lua's buildSettingsForm comment)
-- so we can assert the settings form's shape and exercise its getter/setter
-- closures exactly like the ETHOS form renderer would.
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"

-- ---- Minimal ETHOS global stubs -------------------------------------------

FONT_S, FONT_M, FONT_L, FONT_XL, FONT_XXL = "FONT_S", "FONT_M", "FONT_L", "FONT_XL", "FONT_XXL"
CENTERED, RIGHT = "CENTERED", "RIGHT"
EVT_TOUCH = "EVT_TOUCH"
TOUCH_START, TOUCH_END = "TOUCH_START", "TOUCH_END"
-- Task 4: Close Event Category (DSMTools EVT_CLOSE-interception pattern --
-- docs/research/ethos-image-ui.md §3.3), VERIFIED real via
-- docs/luadoc-26.1.0-rc6/namespacebase.html ("Close Event Category").
EVT_CLOSE = "EVT_CLOSE"

model = { path = function() return "/models/SettingsTest.yml" end }

local toolDef = nil
local sourceDefs = {}

-- Task 4: records every name main.lua ever asks system.getSource() for, so
-- the source-picker scenario below can prove acquireSources() re-resolves
-- the NEW name once a picker's setter clears state.sources.<key> (same
-- pattern test_main_load.lua uses for Task 3's requestedSources).
local requestedSources = {}  -- source name -> true

system = {
  getSource = function(name)
    requestedSources[name] = true
    return nil
  end,
  playHaptic = function(_) end,
  playTone = function(_, _, _) end,
  registerSystemTool = function(def) toolDef = def end,
  -- Task 5: main.lua's init() also registers a model-screen widget
  -- container sharing the same lifecycle functions; this file only
  -- exercises the settings-form path through toolDef, so the widget
  -- registration itself just needs a harmless stub to keep init() from
  -- erroring (see tests/test_main_load.lua for the dedicated widget/tile
  -- mode coverage).
  registerWidget = function(_) end,
  registerSource = function(def) sourceDefs[def.name] = def end,
}

-- Task 3: main.lua's clock (tickClock()) now feature-detects a real,
-- advancing os.clock() and trusts its deltas over the fixed TICK_MS
-- accumulator once it sees one. Left unstubbed, this host test would pick
-- up the REAL Lua interpreter's os.clock() (present on this host, unlike
-- the ETHOS target this suite otherwise stubs), whose sub-millisecond
-- deltas across near-instant wakeup() calls below would starve the
-- CFG_SAVE_DEBOUNCE_MS-elapsed tick-count assumptions this file relies on
-- (e.g. "30 ticks = 600ms" below). Nil it out so tickClock() falls back to
-- the plain TICK_MS accumulator, exactly as it did before Task 3.
os.clock = nil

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
}

-- Capture writes performed through the real `io` global: main.lua builds its
-- ioAdapter directly from the io/os libraries (not an injected fake), so to
-- "stub the io adapter to capture the write" we intercept io.open itself,
-- before create() runs, rather than touching main.lua's internals. Read-mode
-- opens return nil (pretend no config file exists yet), so Config.load falls
-- back to defaults deterministically instead of hitting the real filesystem
-- at the absolute path "/scripts/droidix/cfg_*.lua".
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

-- Native form.* stubs: record every line/field built.
local formLines, formClearCount = {}, 0
form = {
  clear = function()
    formLines = {}
    formClearCount = formClearCount + 1
  end,
  addLine = function(label, panel, separator)
    local line = { label = label, panel = panel, separator = separator, fields = {} }
    formLines[#formLines + 1] = line
    return line
  end,
  addNumberField = function(line, rect, min, max, getValue, setValue)
    local f = { kind = "number", rect = rect, min = min, max = max, getValue = getValue, setValue = setValue }
    line.fields[#line.fields + 1] = f
    return f
  end,
  addBooleanField = function(line, rect, getValue, setValue)
    local f = { kind = "boolean", rect = rect, getValue = getValue, setValue = setValue }
    line.fields[#line.fields + 1] = f
    return f
  end,
  -- Task 4: mirrors the live LuaDoc (docs/luadoc-26.1.0-rc6/namespaceform.html
  -- addSourceField() section) — get/set trade in Source objects (or nil),
  -- not raw strings; see main.lua's buildSettingsForm comment for the full
  -- addSourceField-vs-addChoiceField decision writeup.
  addSourceField = function(line, rect, getValue, setValue)
    local f = { kind = "source", rect = rect, getValue = getValue, setValue = setValue }
    line.fields[#line.fields + 1] = f
    return f
  end,
  -- Task 4: mirrors the live LuaDoc (docs/luadoc-26.1.0-rc6/namespaceform.html
  -- addButton() section: `form.addButton(line, rect, {text=..., icon=...,
  -- press=...})`) -- see main.lua's buildSettingsForm comment for the
  -- verification writeup. Records the params table's `press` closure so
  -- tests can invoke it exactly like a real button press would.
  addButton = function(line, rect, params)
    local f = { kind = "button", rect = rect, text = params.text, icon = params.icon, press = params.press }
    line.fields[#line.fields + 1] = f
    return f
  end,
}

-- Loaded directly (not via main.lua's dofile) so the fix-round test below can
-- deserialize a saved config's content and check specific fields, which is a
-- more robust assertion than substring-searching the serialized text.
local Config = dofile("scripts/droidix/config.lua")

-- Remap main.lua's absolute radio paths onto this repo's scripts/droidix/.
local realDofile = dofile
dofile = function(path)
  local rel = path:gsub("^/scripts/droidix/", "scripts/droidix/")
  return realDofile(rel)
end

-- ---- Load main.lua and register --------------------------------------------

local Main = dofile("scripts/droidix/main.lua")
Main.init()
t.ok(toolDef ~= nil, "registerSystemTool called")

local state = toolDef.create()
t.ok(state ~= nil, "create() returns state")
t.ok(state.ioAdapter ~= nil, "state.ioAdapter stored for reuse by the settings form")

-- Skip boot (tap-to-skip, same mechanism test_main_load.lua exercises) so the
-- router/event() paths are live.
toolDef.event(state, EVT_TOUCH, TOUCH_START, 5, 5)
t.eq(state.boot.state, "done", "boot skipped to done")

toolDef.paint(state)  -- populates state.hitRegions, including the tab-bar
                      -- hotspots that exist regardless of the active page

-- Task 4 (grid-UI): settings is no longer a router page/tab -- it's an
-- overlay opened from the status-strip gear hotspot and built/torn down
-- from the gear-tap/close-button/EVT_CLOSE call sites inside event() (see
-- main.lua's buildSettingsForm comment for why it's not wired through the
-- announce bus). Drive it the same way a real touch would, rather than
-- calling openSettings()/closeSettings() directly, so this test exercises
-- the actual wiring instead of bypassing it.
-- fix-wave finding 2: takes an optional state (defaults to the shared
-- `state` this file otherwise exercises throughout) so the pcall-guard
-- scenario below can drive its own throwaway state without disturbing the
-- shared one's cfgDirty/savedWrites bookkeeping the rest of this file
-- depends on.
local function tapGear(s)
  s = s or state
  local region = nil
  for _, r in ipairs(s.hitRegions) do
    if r.gear then region = r; break end
  end
  t.ok(region ~= nil, "gear hit-region present")
  local cx, cy = region.x + region.w // 2, region.y + region.h // 2
  toolDef.event(s, EVT_TOUCH, TOUCH_START, cx, cy)
  toolDef.event(s, EVT_TOUCH, TOUCH_END, cx, cy)
end

-- Still used by the "page-name hotspot still cycles pages" check near the
-- end of this file (RED group (c)) -- ordinary page navigation, unrelated
-- to the settings overlay. Protocol v2 (Task 2b, spec §5b): the tab rail's
-- per-tab regions are gone -- the header's page-name hotspot cycles FORWARD
-- one page per tap (no direct-jump-to-any-page any more), so this taps by
-- region.pageName, not by a target key.
local function tapPageName()
  local region = nil
  for _, r in ipairs(state.hitRegions) do
    if r.pageName then region = r; break end
  end
  t.ok(region ~= nil, "page-name hit-region present")
  local cx, cy = region.x + region.w // 2, region.y + region.h // 2
  toolDef.event(state, EVT_TOUCH, TOUCH_START, cx, cy)
  toolDef.event(state, EVT_TOUCH, TOUCH_END, cx, cy)
end

t.eq(#formLines, 0, "no form built before opening settings")
t.eq(state.router.activeKey, "page1", "starts on the page1 page")
t.ok(not state.settingsOpen, "settingsOpen starts false")

-- ---- fix-wave finding 2 (Important): a form.* API error while building the
-- settings form must not crash the script. openSettings() pcall-guards
-- buildSettingsForm(); on failure state.settingsOpen must stay false (never
-- left true with a half-built/errored form nobody can interact with or
-- close) and the error is only print()'d -- and a LATER gear tap, once
-- form.* is healthy again, must still work normally rather than being
-- permanently wedged by the earlier failure. Runs against its own
-- throwaway state (never wakeup()'d/closed) so it can't perturb the shared
-- `state`'s cfgDirty/savedWrites bookkeeping the rest of this file relies
-- on. ------------------------------------------------------------------
do
  local gState = toolDef.create()
  toolDef.event(gState, EVT_TOUCH, TOUCH_START, 5, 5)  -- boot-skip
  t.eq(gState.boot.state, "done", "pcall-guard test: boot skipped")
  toolDef.paint(gState)  -- populates gState.hitRegions, including the gear hotspot
  t.ok(not gState.settingsOpen, "pcall-guard test: settingsOpen starts false")

  local realAddLine = form.addLine
  form.addLine = function(...)
    error("simulated form.addLine failure")
  end

  local tapOk = pcall(tapGear, gState)
  t.ok(tapOk, "a form.addLine error during openSettings does not escape event()/tapGear as a crash")
  t.ok(not gState.settingsOpen, "settingsOpen stays false after a failed form build")
  t.eq(#formLines, 0, "no partially-built form lines survive a failed form build (form.clear() ran, addLine never completed)")

  form.addLine = realAddLine

  -- A later gear tap, once form.* works again, must succeed normally --
  -- not permanently wedged by the earlier failure.
  tapGear(gState)
  t.ok(gState.settingsOpen, "a later gear tap succeeds normally after an earlier failed attempt")
  t.eq(#formLines, 15, "the successfully-rebuilt form has its normal 15 lines")

  -- formClearCount is a file-wide shared counter (the `form` stub's single
  -- surface, standing in for ETHOS's one native form) that the "Close
  -- button" scenario further down asserts an absolute value for (2: one on
  -- entry, one on close). This throwaway gState scenario's own two
  -- buildSettingsForm() calls (failed + successful) each ran form.clear()
  -- first, same as any other build -- reset the shared counter back to 0 so
  -- that later, unrelated assertion isn't coupled to how many attempts this
  -- block happened to make.
  formClearCount = 0
end

-- ---- Tapping the gear opens the settings overlay (RED group (c)) ----------

tapGear()
t.ok(state.settingsOpen, "gear tap opens the settings overlay (state.settingsOpen)")
t.eq(state.router.activeKey, "page1",
  "opening settings does NOT change the router's active page -- it's an overlay, not a page")
t.eq(#formLines, 15, "settings form has exactly 15 lines (Close button + 7 settings + 7 source pickers)")

local expectedLabels = {
  "",  -- Close button row (brief-mandated: FIRST)
  -- Protocol v3: the bank channel sits with the other two channel numbers.
  "CMD channel", "ARG channel", "Bank channel",
  "Battery low (V)", "Battery critical (V)",
  "Debug overlay", "Announce page changes",
  "Battery 1 source", "Battery 2 source", "RSSI source", "Drive switch source",
  "Page switch source",
  -- Protocol v2 (Task 2, spec §3): two new source pickers, appended last.
  "State feedback source", "Error flags source",
}
for i, label in ipairs(expectedLabels) do
  t.eq(formLines[i].label, label, "line " .. i .. " label")
end

-- Close button: FIRST row (brief-mandated order), verified against the live
-- LuaDoc's form.addButton params table (main.lua's buildSettingsForm
-- comment: text/icon/press/options).
local closeField = formLines[1].fields[1]
t.eq(closeField.kind, "button", "line 1 is the Close button")
t.eq(closeField.text, "Close", "Close button text")
t.ok(type(closeField.press) == "function", "Close button has a press handler")

local cmdField = formLines[2].fields[1]
t.eq(cmdField.kind, "number", "CMD field is a number field")
t.eq(cmdField.min, 1, "CMD field min")
t.eq(cmdField.max, 24, "CMD field max")
t.eq(cmdField.getValue(), state.cfg.channels.cmd, "CMD getter reads state.cfg.channels.cmd")

local argField = formLines[3].fields[1]
t.eq(argField.getValue(), state.cfg.channels.arg, "ARG getter reads state.cfg.channels.arg")

local bankField = formLines[4].fields[1]
t.eq(bankField.kind, "number", "bank field is a number field")
t.eq(bankField.min, 1, "bank field min")
t.eq(bankField.max, 24, "bank field max")
t.eq(bankField.getValue(), state.cfg.channels.alt, "bank getter reads state.cfg.channels.alt")

local battLowField = formLines[5].fields[1]
t.eq(battLowField.kind, "number", "batt low field is a number field")
t.eq(battLowField.min, 60, "batt low field min (6.0V)")
t.eq(battLowField.max, 260, "batt low field max (26.0V)")
t.eq(battLowField.getValue(), math.floor(state.cfg.batt.low * 10), "batt low getter (tenths of a volt)")

local battCritField = formLines[6].fields[1]
t.eq(battCritField.getValue(), math.floor(state.cfg.batt.critical * 10), "batt critical getter")

local debugField = formLines[7].fields[1]
t.eq(debugField.kind, "boolean", "debug overlay field is a boolean field")
t.eq(debugField.getValue(), state.cfg.debugOverlay, "debug overlay getter reads state.cfg.debugOverlay")

local announceField = formLines[8].fields[1]
t.eq(announceField.kind, "boolean", "announce field is a boolean field")
t.eq(announceField.getValue(), state.bus:isEnabled("pageChanged"), "announce getter reads bus state")

-- ---- Source pickers (Task 4): five addSourceField rows, one per
-- cfg.sources.<key> (batt1/batt2/rssi/drive, same as before, PLUS the new
-- pageSwitch picker). Getter is system.getSource(cfg.sources.<key>), which
-- this stub always answers with nil (no telemetry present in a host test) —
-- exercising that path proves the field tolerates an unresolved source
-- rather than erroring (see addSourcePicker's LuaDoc-evidence comment in
-- main.lua for why nil is a documented-safe value here).
local batt1Picker = formLines[9].fields[1]
t.eq(batt1Picker.kind, "source", "batt1 picker is a source field")
t.eq(batt1Picker.getValue(), nil, "batt1 picker getter tolerates an unresolved source")

local batt2Picker = formLines[10].fields[1]
t.eq(batt2Picker.kind, "source", "batt2 picker is a source field")

local rssiPicker = formLines[11].fields[1]
t.eq(rssiPicker.kind, "source", "rssi picker is a source field")

local drivePicker = formLines[12].fields[1]
t.eq(drivePicker.kind, "source", "drive picker is a source field")

-- Task 4: switch page-cycling source picker.
local pageSwitchPicker = formLines[13].fields[1]
t.eq(pageSwitchPicker.kind, "source", "pageSwitch picker is a source field")
t.eq(pageSwitchPicker.getValue(), nil, "pageSwitch picker getter tolerates an unresolved/disabled source")

-- Protocol v2 (Task 2, spec §3): stateFeedback/errorFlags pickers -- LAST
-- two rows, appended after pageSwitch (buildSettingsForm).
local stateFeedbackPicker = formLines[14].fields[1]
t.eq(stateFeedbackPicker.kind, "source", "stateFeedback picker is a source field")
t.eq(stateFeedbackPicker.getValue(), nil, "stateFeedback picker getter tolerates an unresolved/disabled source")

local errorFlagsPicker = formLines[15].fields[1]
t.eq(errorFlagsPicker.kind, "source", "errorFlags picker is a source field")
t.eq(errorFlagsPicker.getValue(), nil, "errorFlags picker getter tolerates an unresolved/disabled source")

-- ---- Setters mutate state.cfg immediately; Config.save is DEBOUNCED -------
-- (Fix-round finding 1: per-edit saves would hammer flash serialize+write on
-- every tick of press-and-hold auto-repeat on a number field. Setters now
-- just mutate cfg and mark it dirty; wakeup() flushes once the edit has sat
-- idle for CFG_SAVE_DEBOUNCE_MS, and leaving the settings page flushes
-- immediately regardless, so a pending edit is never lost by closing the
-- tool right after leaving settings.)

t.eq(#savedWrites, 0, "no save yet before any setter runs")
-- Task 4: this test's fresh state has an empty cfg.commands (its io.open
-- stub always returns nil for reads, so Config.load returns fresh
-- defaults), so create()'s resolveCommands() already seeded
-- state.cfg.commands from the built-ins and marked cfg dirty -- that's the
-- deliberate discoverability behavior (first save writes the editable list
-- into the model's cfg file), not a leftover edit. No wakeup() tick has run
-- yet, so the debounce window hasn't elapsed and nothing has been saved.
t.ok(state.cfgDirty, "create() already marks cfg dirty (Task 4 command-seeding discoverability)")

cmdField.setValue(12)
t.eq(state.cfg.channels.cmd, 12, "CMD setter mutates state.cfg.channels.cmd immediately")
t.eq(state.cfgDirty, true, "CMD setter marks cfg dirty")
t.eq(#savedWrites, 0, "CMD setter alone: zero saves before the debounce window elapses")

-- A second rapid edit, still within the debounce window (no wakeup() ticks
-- between the two setValue calls) — must still produce zero saves.
argField.setValue(15)
t.eq(state.cfg.channels.arg, 15, "ARG setter mutates state.cfg.channels.arg immediately")
t.eq(#savedWrites, 0, "two rapid setter calls in a row: still zero saves before debounce elapses")

-- Tick past CFG_SAVE_DEBOUNCE_MS (500ms; TICK_MS is 20ms, so 30 ticks = 600ms)
-- without any further edit in between: exactly one coalesced save fires.
for _ = 1, 30 do toolDef.wakeup(state) end
t.eq(#savedWrites, 1, "exactly one save fires once the debounce window elapses")
t.eq(state.cfgDirty, false, "cfgDirty cleared after the debounced flush")
t.eq(savedWrites[1].path, state.cfgPath, "save wrote to state.cfgPath")
local saved1 = Config.deserialize(savedWrites[1].content)
t.eq(saved1.channels.cmd, 12, "coalesced save's content reflects both rapid edits (cmd)")
t.eq(saved1.channels.arg, 15, "coalesced save's content reflects both rapid edits (arg)")

-- ---- Battery threshold setters: resync state.status immediately ----------
-- (Fix-round finding 2: rebuildBattClassifiers() resets each classifier's
-- hysteresis state to "ok", which would show a stale/reset state.status
-- until the next telemetry sample. Fixed by resyncing with the last known
-- smoothed voltage inside rebuildBattClassifiers() itself. This host test has
-- no live telemetry source (system.getSource stub always returns nil, so
-- wakeup() never feeds a real sample) — seed state.smooth.battN directly to
-- simulate "a real sample arrived a moment ago", the same way wakeup() would
-- have left it.)
--
-- cfg.batt.low/critical/hyst are a SINGLE shared threshold pair used to
-- build BOTH batt1's and batt2's classifiers (see config.lua's schema) — not
-- independent per-battery thresholds. Editing either one rebuilds (and
-- resyncs) both classifiers.

state.smooth.batt1(11.0)                              -- seed batt1's "last known" smoothed voltage
state.status.batt1State = state.classify.batt1(11.0)  -- classify under the current (default 11.1V) low threshold
t.eq(state.status.batt1State, "low", "batt1 primed to 'low' under the default 11.1V low threshold")

battLowField.setValue(109)  -- lower the low threshold to 10.9V — below the 11.0V sample
t.near(state.cfg.batt.low, 10.9, 0.001, "batt low setter converts tenths back to volts")
t.eq(state.status.batt1State, "ok",
  "batt1State resynced to 'ok' immediately inside the setter, without waiting for a new telemetry sample")
t.eq(state.cfgDirty, true, "batt low setter marks cfg dirty (debounced, not saved yet)")
t.eq(#savedWrites, 1, "still just the one earlier save — batt low edit hasn't been flushed yet")

state.smooth.batt2(10.8)                              -- seed batt2's "last known" smoothed voltage
state.status.batt2State = state.classify.batt2(10.8)  -- classify under the current (10.9V, just-edited) low threshold
t.eq(state.status.batt2State, "low", "batt2 primed to 'low' (10.8V is below the now-10.9V low threshold)")

battCritField.setValue(109)  -- raise the critical threshold to 10.9V — above the 10.8V sample
t.near(state.cfg.batt.critical, 10.9, 0.001, "batt critical setter converts tenths back to volts")
t.eq(state.status.batt2State, "critical",
  "batt2State resynced to 'critical' immediately inside the setter, without waiting for a new telemetry sample")

debugField.setValue(true)
t.eq(state.cfg.debugOverlay, true, "debug overlay setter mutates state.cfg.debugOverlay")

announceField.setValue(false)
t.eq(state.bus:isEnabled("pageChanged"), false, "announce setter disables the pageChanged bus event")
t.eq(state.cfg.announce.pageChanged, false, "announce setter mutates state.cfg.announce.pageChanged")

t.eq(#savedWrites, 1, "batt/debug/announce edits are all still pending — no new save yet")
t.eq(state.cfgDirty, true, "cfg is dirty going into the page-leave flush test below")

-- ---- Closing settings flushes a pending dirty edit immediately (RED group
-- (c): "close button press closes") --------------------------------------
-- (Fix-round finding 1, part (b), rewired for the gear/overlay design:
-- closing the tool right after leaving settings must not lose an edit that
-- hasn't hit the debounce window yet. Also a regression guard: wiring the
-- form's teardown through the "pageChanged" bus event, as the task-11
-- brief's original reference code suggested, would silently break here
-- since the announce toggle we just flipped off gates ALL subscribers to
-- that event, not just the haptic one — main.lua wires the form lifecycle
-- directly at the gear/close call sites instead, so this flush and the
-- form teardown both still fire.)
closeField.press()
t.ok(not state.settingsOpen, "Close button press closes the settings overlay (settingsOpen false)")
t.eq(state.router.activeKey, "page1", "closing settings leaves the router wherever it already was")
t.eq(#formLines, 0, "form cleared on close (form.clear() called, even with announce disabled)")
t.eq(formClearCount, 2, "form.clear() called once on entry (inside buildSettingsForm) and once on close")
t.eq(#savedWrites, 2, "closing settings with a pending dirty edit flushed it immediately")
t.eq(state.cfgDirty, false, "cfgDirty cleared by the close-button flush")

local saved2 = Config.deserialize(savedWrites[2].content)
t.near(saved2.batt.low, 10.9, 0.001, "final save reflects the batt low edit")
t.near(saved2.batt.critical, 10.9, 0.001, "final save reflects the batt critical edit")
t.eq(saved2.debugOverlay, true, "final save reflects the debug overlay edit")
t.eq(saved2.announce.pageChanged, false, "final save reflects the announce toggle edit")

-- Re-opening settings rebuilds it fresh.
tapGear()
t.eq(#formLines, 15, "re-opening settings rebuilds the form")
t.eq(formLines[2].fields[1].getValue(), 12, "rebuilt form's CMD getter reflects the earlier edit")

-- ---- Source picker setter: persists the picked source's name, clears the
-- cached Source object to force re-acquisition, and follows the same
-- debounced-save path as every other setter (Task 4). --------------------
-- Seed a cached Source object first (as if acquireSources() had already
-- resolved one on an earlier tick) so "picker clears the cache" is a
-- meaningful assertion rather than trivially true (the getSource stub
-- always returns nil, so state.sources.batt1 would already be nil anyway).
state.sources.batt1 = { name = function() return "OldCached" end }

local batt1PickerRebuilt = formLines[9].fields[1]
local savedBeforePicker = #savedWrites
t.eq(state.cfgDirty, false, "not dirty before the picker edit")

local fakeSrc = { name = function() return "Cels" end }
batt1PickerRebuilt.setValue(fakeSrc)
t.eq(state.cfg.sources.batt1, "Cels", "picker setter persists the picked source's name into cfg.sources.batt1")
t.ok(state.sources.batt1 == nil, "picker setter clears the cached Source object to force re-acquisition")
t.eq(state.cfgDirty, true, "picker setter marks cfg dirty")
t.eq(#savedWrites, savedBeforePicker, "no immediate save from the picker setter (debounced like every other setter)")

for _ = 1, 30 do toolDef.wakeup(state) end
t.eq(#savedWrites, savedBeforePicker + 1, "debounced save fires once CFG_SAVE_DEBOUNCE_MS elapses")
t.eq(state.cfgDirty, false, "cfgDirty cleared by the picker's debounced flush")
local savedPicker = Config.deserialize(savedWrites[#savedWrites].content)
t.eq(savedPicker.sources.batt1, "Cels", "saved config reflects the picked source name")
t.ok(requestedSources["Cels"],
  "acquireSources() re-requested system.getSource(\"Cels\") once the picker cleared state.sources.batt1")

toolDef.paint(state)  -- must not error with state.settingsOpen still true

-- ---- EVT_CLOSE interception (RED group (c): "EXIT-equivalent event
-- closes") ------------------------------------------------------------
-- DSMTools pattern (docs/research/ethos-image-ui.md §3.3): a short EXIT-key
-- press arrives as category==EVT_CLOSE; while settingsOpen, main.lua must
-- consume it (return true) and run the SAME close routine as the button,
-- rather than letting it propagate and close the whole tool.
t.ok(state.settingsOpen, "settings still open going into the EVT_CLOSE check")
local writesBeforeExit = #savedWrites
state.cfg.debugOverlay = not state.cfg.debugOverlay
state.cfgDirty = true
state.cfgLastEdit = 0
local closeConsumed = toolDef.event(state, EVT_CLOSE, nil, 0, 0)
t.ok(closeConsumed, "EVT_CLOSE is consumed (returns true) while settings is open")
t.ok(not state.settingsOpen, "EVT_CLOSE closes the settings overlay (settingsOpen false)")
t.eq(#formLines, 0, "EVT_CLOSE clears the form too")
t.eq(state.cfgDirty, false, "EVT_CLOSE flushes a pending dirty edit, same as the Close button")
t.eq(#savedWrites, writesBeforeExit + 1, "EVT_CLOSE's flush actually wrote to disk")

-- A stray EVT_CLOSE while settings is NOT open must be left unconsumed (it's
-- not this overlay's concern -- some other handler, or nothing, deals with
-- it) and must not error.
local strayClose = toolDef.event(state, EVT_CLOSE, nil, 0, 0)
t.ok(not strayClose, "EVT_CLOSE while settings is already closed is not consumed by the settings-close path")

-- ---- Page-name hotspot still cycles pages (RED group (c), Task 2b) --------
-- Ordinary page navigation is unaffected by any of the settings-overlay
-- rewiring above -- tapping the header's page-name slot still advances
-- state.router.activeKey. Two taps: page1 -> page2 -> page3 (a plain
-- forward cycle now, not a direct jump -- see tapPageName's own comment).
toolDef.paint(state)  -- rebuild hitRegions for the "page1" page (still active) before tapping
tapPageName()
t.eq(state.router.activeKey, "page2", "page-name tap #1 cycles page1 -> page2 after the settings rewiring")
toolDef.paint(state)  -- rebuild hitRegions/page-name hotspot for the new active page
tapPageName()
t.eq(state.router.activeKey, "page3", "page-name tap #2 cycles page2 -> page3")

-- ---- Protocol v2 (Task 2, spec §3/§4): active error labels rebuilt on
-- settings entry -------------------------------------------------------
-- state.status.errorMask is normally computed by wakeup() from the
-- errorFlags telemetry source (this file's system.getSource stub always
-- answers nil, so no wakeup() tick here ever sets it for real) -- seeded
-- directly to prove buildSettingsForm() reads it and rebuilds these rows
-- fresh EVERY time the overlay opens, per the brief ("rebuilt on entry").
do
  t.ok(not state.settingsOpen, "error-labels test: settings starts closed")
  state.status.errorMask = (1 << 0) | (1 << 3)  -- bits 0 and 3 set
  tapGear()  -- opens settings, rebuilding the form fresh
  t.ok(state.settingsOpen, "error-labels test: settings open")
  t.eq(#formLines, 18, "settings form gains 3 extra rows while 2 error bits are active (15 base + 'Active errors' header + 2 labels)")
  t.eq(formLines[16].label, "Active errors", "row 16 is the 'Active errors' section header")
  t.eq(formLines[17].label, state.errorBitLabels[0], "row 17 is bit 0's resolved label")
  t.eq(formLines[18].label, state.errorBitLabels[3], "row 18 is bit 3's resolved label")

  tapGear()  -- close
  state.status.errorMask = 0
  tapGear()  -- re-open with no active errors
  t.eq(#formLines, 15, "no extra rows once errorMask is back to 0 (rebuilt fresh on entry, not stuck from the prior open)")
  tapGear()  -- close, tidy up
end

io.open = realIoOpen
t.done()
