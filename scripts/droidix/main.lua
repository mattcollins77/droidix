-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix — droid performance console for FrSky X20RS.
-- Minimum ETHOS: 26.1.0. Key: droidix.
-- Sources feed native mixes ONLY; drive/e-stop stay on physical switches.

local BASE = "/scripts/droidix/"

-- io.* path base, resolved by PROBE (field bug 2026-08-05, found by
-- driving the simulator under a debugger and reading its own boot log).
-- ETHOS resolves BASE ("/scripts/droidix/") fine for dofile/lcd.loadMask —
-- those go through the script loader — but io.open uses the raw
-- filesystem, where the simulator's scripts actually live under
-- /persist/<board>/scripts/. So every io.open(BASE.."cfg_*.lua") returned
-- nil in the sim: configs never loaded (defaults were silently shown
-- instead, which look almost identical to a real config) and saves went
-- nowhere. Probe candidates by opening a file we KNOW ships in this
-- folder, and use the first base that actually opens — self-configuring
-- across radio and simulator instead of assuming either one's layout.
local IO_BASE
local function ioBase()
  if IO_BASE then return IO_BASE end
  local cands = { BASE, "SCRIPTS:/droidix/", "scripts/droidix/", "./" }
  local okv, ver = pcall(function() return system.getVersion() end)
  if okv and type(ver) == "table" and type(ver.board) == "string" then
    cands[#cands + 1] = "/persist/" .. ver.board .. "/scripts/droidix/"
  end
  for _, b in ipairs(cands) do
    local ok, f = pcall(function() return io.open(b .. "commands.lua", "r") end)
    if ok and f then
      pcall(function() f:close() end)
      IO_BASE = b
      print("Droidix: io base resolved to " .. b)
      return IO_BASE
    end
  end
  IO_BASE = BASE
  print("Droidix: io base probe FAILED, falling back to " .. BASE)
  return IO_BASE
end

local commands = dofile(BASE .. "commands.lua")
local Pipeline = dofile(BASE .. "pipeline.lua")
local Announce = dofile(BASE .. "announce.lua")
local Config   = dofile(BASE .. "config.lua")
local Telem    = dofile(BASE .. "telem.lua")
local Theme    = dofile(BASE .. "ui/theme.lua")
local Comp     = dofile(BASE .. "ui/components.lua")
local Pages    = dofile(BASE .. "ui/pages.lua")
local Grid     = dofile(BASE .. "ui/grid.lua")
local App      = dofile(BASE .. "app.lua")

-- Published source values (percent); sources read these in their wakeup.
-- Task 5: module-level (not inside `state`) BY DESIGN -- both the
-- registerSystemTool container AND the registerWidget container (init(),
-- bottom of this file) point at the exact same create/wakeup/paint/event
-- functions but each gets its OWN independent `state` from its own create()
-- call; `out` is the one thing the two containers deliberately share, since
-- whichever one is actually visible/open is the one driving the robot and
-- both must publish through the same registered sources.
-- Protocol v2 (spec §2, Task 2): out.modeA/out.modeB are REMOVED, not just
-- zeroed -- CH9/CH10 are freed (commands.lua's own geometry-v2 comment); the
-- DroidixModeA/DroidixModeB sources are no longer registered at all (init(),
-- bottom of this file). Two published fields now, cmd/arg only.
-- Protocol v3 (2026-08-06): `cmd` is the LADDER channel and idles at
-- RELEASED (bottom of the range), not centre; `alt` is the bank channel,
-- parked at bank 1 until a press moves it.
local out = { cmd = commands.RELEASED_PERCENT, arg = 0, alt = commands.percentFor(commands.ALT_SBUS[1]) }

-- Verified against the bundled ETHOS 1.6.6 LuaDoc/firmware AND the vendored
-- 26.1.0-RC6 LuaDoc (docs/luadoc-26.1.0-rc6/): there is still no monotonic
-- clock exposed to Lua by the documented API in either line. `os` remains a
-- restricted library (os.stat/remove/rename/rmtree/mkdir/copy — file ops
-- only; namespaceos.html's function list is identical 1.6.x -> 26.1.0),
-- `system` has no getTime/getTimer, and the only Timer class
-- (model.getTimer(index)) is tied to a user-configured model timer slot (a
-- pilot flight timer) — unsuitable to commandeer for internal pulse timing.
-- Fallback: accumulate elapsed ms from the wakeup() tick cadence itself. This
-- can never crash (no API dependency) and stays monotonic as long as
-- wakeup() keeps firing, but the cadence is a guess.
--
-- However, docs/research/ethos-26-lua-changes.md §6 documents multiple
-- independent community reports (2021 through 2025, including an FrSky dev
-- reply) of os.clock() actually working on-target and returning a
-- startup-relative elapsed time, despite being completely undocumented and
-- absent from the firmware's string table. tickClock() below is a hybrid:
-- it reads os.clock() defensively (pcall-guarded — a nil/absent function is
-- the expected, silent case on hosts where it truly doesn't exist) and only
-- trusts it once it demonstrably ADVANCES between two consecutive readings;
-- the first reading has nothing to diff against, so that tick still falls
-- back to TICK_MS. If os.clock() is absent or never advances, every tick
-- falls back to TICK_MS — i.e. exactly the old fixed-cadence accumulator,
-- unchanged. VERIFY both the real wakeup() cadence and os.clock()
-- availability in the 26.1.0-RC6 simulator before flashing.
local TICK_MS = 20  -- VERIFY: assumed wakeup() cadence; fallback when os.clock() is absent/not advancing
local clockMs = 0
local lastOsClock = nil  -- last raw os.clock() reading that looked usable; nil until one is seen

-- Fallback ms already folded into clockMs since lastOsClock's last sample,
-- i.e. while waiting for a coarser-than-tick os.clock() to report a new
-- value. Without this, a clock with e.g. 100ms granularity at a 20ms wakeup
-- cadence would get TICK_MS credited on every one of the ~5 ticks it sits
-- still, and THEN the full 100ms delta credited again once it finally moves
-- — double-counting the same wall period and running clockMs up to ~2x real
-- elapsed time. Subtracting what's already been credited out of the next
-- trusted delta (and resetting the credit) fixes that while staying
-- monotone and never freezing. Only accrues once a baseline reading exists
-- (lastOsClock ~= nil) — the very first os.clock() sample has nothing to
-- credit against yet and is itself a plain TICK_MS fallback tick, same as
-- when os.clock() is absent entirely.
local creditedMs = 0

-- No per-tick allocation: `os and os.clock` is a plain table index (never
-- constructs anything), and pcall() is handed the existing os.clock
-- function value directly rather than a fresh wrapper closure.
local function tickClock()
  local clockFn = os and os.clock
  if clockFn then
    local ok, c = pcall(clockFn)
    if ok and type(c) == "number" then
      if lastOsClock ~= nil and c > lastOsClock then
        local deltaMs = math.floor((c - lastOsClock) * 1000 + 0.5)
        clockMs = clockMs + math.max(0, deltaMs - creditedMs)
        creditedMs = 0
        lastOsClock = c
        return
      end
      if lastOsClock ~= nil then creditedMs = creditedMs + TICK_MS end
      lastOsClock = c
    end
  end
  clockMs = clockMs + TICK_MS
end

-- Timing constant (not a layout number, so it lives here rather than Theme):
-- how long a settings-form edit must sit idle before wakeup() actually writes
-- it to flash. Debounces Config.save against press-and-hold auto-repeat on
-- number fields (which would otherwise serialize+write on every repeat tick).
local CFG_SAVE_DEBOUNCE_MS = 500

-- Protocol v2 (2026-08-04-droidix-protocol-v2, Task 2, spec §1/Global
-- Constraints): the LOCAL tap-vs-hold classification threshold used ONLY
-- for the radio's own optimistic display flip (endStateHold, below) -- this
-- mirrors the robot's OWN documented tap/hold threshold ("recommended
-- 400ms, robot-owned, documented") purely so the radio's optimistic guess
-- tends to agree with what the robot will actually decide, but the two are
-- independently owned: the robot is the one actually deciding toggle-vs-
-- hold from the wire's real assertion duration (TOUCH_START/TOUCH_END
-- always assert/deassert the CMD band immediately regardless of how long
-- the press turns out to be -- this constant never gates the wire itself,
-- only when the SCREEN flips its own local optimistic seat line). VERIFY
-- against the real robot firmware's threshold once it exists (docs/
-- protocol.md, Task 4) -- if the robot's own threshold is ever tuned away
-- from 400ms, this constant should follow it to keep the radio's optimistic
-- guess accurate; a brief mismatch is purely cosmetic (corrected the moment
-- an ack mask confirms the real state, when a feedback source is
-- configured -- see stateRenderFor below).
local HOLD_CLASSIFY_MS = 400

-- Stuck-hold watchdog (field bug, 2026-08-05, traced in the simulator with
-- an event log): ETHOS delivers TOUCH_START -> TOUCH_END for a short tap,
-- but once it classifies a press as a LONG gesture it emits TOUCH_LONG and
-- then stops reporting that touch altogether -- the release NEVER arrives.
-- A state hold waiting for TOUCH_END therefore stayed asserted on the wire
-- indefinitely after the user let go: the button stayed lit and, far worse,
-- the robot kept seeing the command. Since no ETHOS API exposes "is a finger
-- still down", the only sound answer is a watchdog on touch ACTIVITY: any
-- touch event refreshes the clock, and a hold whose touch has gone quiet for
-- longer than this is released. A resting finger still jitters (TOUCH_MOVE),
-- so a genuine hold keeps refreshing; a lifted finger goes silent and the
-- band clears within this window.
-- Must be LONGER than ETHOS's own long-press threshold (~1s, measured):
-- between TOUCH_START and TOUCH_LONG a perfectly still finger generates no
-- events at all, so a shorter window would cut a genuine press before the
-- platform had even finished classifying it. Measured against that, 1.5s is
-- the smallest safe value; it also bounds how long a released-but-unreported
-- hold can linger on the wire.
local HOLD_TOUCH_SILENCE_MS = 1500
-- Absolute backstop, independent of events entirely: no single press may
-- hold a command longer than this. Covers any other way the release could
-- go missing (a crash mid-gesture, a firmware quirk this trace didn't
-- reach). Deliberately generous -- it is a safety net, not the mechanism.
local MAX_HOLD_MS = 8000

-- Fix-wave finding 2 (Important): how long an optimistic state-engaged flip
-- (endStateHold, above) is allowed to sit UNCONFIRMED (state.stateUnconfirmed
-- true, feedbackBit configured, mask available but its bit still disagrees)
-- before wakeup()'s own mask-sync block (below) gives up waiting and reverts
-- the display to the mask's own current truth -- silently, no announce (a
-- display correction, not an event). Guards against a permanently-stuck
-- "unconfirmed" seat line if the robot never acks at all (miswired
-- feedbackBit, a firmware that doesn't implement this bit, ...). VERIFY
-- against the real robot firmware's own ack latency once it exists (docs/
-- protocol.md, Task 4) -- 3s is a generous guess, comfortably above any
-- plausible S.Port telemetry round-trip, not a measured number.
local STATE_ACK_TIMEOUT_MS = 3000

-- Distinct haptic pattern for a rejected state-hold request (pipeline.lua's
-- own header comment: "the caller (main.lua) gives reject haptic on a false
-- return"). VERIFIED syntax (docs/luadoc-26.1.0-rc6/namespacesystem.html's
-- one worked example: `system.playHaptic("- . -") -- Bzzz Bz Bzzz`) -- reuses
-- that exact documented pattern DSL with a denser rhythm than the plain
-- single-buzz ". " haptic every accepted press already uses, so a reject
-- reads distinctly different, not just "the same buzz, again".
local HAPTIC_REJECT = "- . -"

local function nowMs()
  return clockMs
end

-- Quantization step applied to battery telemetry before the dirty-compare
-- in wakeup() (a timing/precision constant, not a layout number, so it
-- lives here rather than Theme). Battery voltage is EMA-smoothed (telem.lua)
-- and drifts by a tiny floating-point amount almost every live sample,
-- which — compared raw — invalidated the screen (and therefore re-ran
-- rebuildHitRegions/drawStatusStrip) nearly every tick. Quantizing the
-- *stored/compared* value collapses sub-quantum jitter to "no change" while
-- still updating promptly once a real, perceptible change occurs.
--
-- v3 (2026-08-04-droidix-v3-header): the old RSSI_QUANT (whole-unit
-- quantization of a raw RSSI number the status strip used to print
-- verbatim, "RSSI 87") is REMOVED, not repurposed -- the strip no longer
-- shows a raw RSSI number at all, only a coarse 0-4 signal-bar bucket
-- (signalLevelFor below), which is already far coarser than any quantizing
-- step could usefully add to.
local BATT_QUANT_V = 0.05  -- battery voltage quantization step (volts)

local function quant(v, step)
  if v == nil then return nil end
  return math.floor(v / step + 0.5) * step
end

-- TH.SIGNAL_BARS-bucket (0-4) mapping from a raw RSSI reading to
-- CP.drawStatusStrip's signal-bar indicator (status.signalLevel, threaded
-- in wakeup() below). VERIFY: the on-target RSSI *scale* is UNCONFIRMED
-- against a real X20RS + receiver pairing -- this assumes the common ETHOS
-- convention of a 0-100 link-quality-style RSSI source (rather than raw
-- negative dBm, which would need a completely different threshold table)
-- and buckets it into ~25-point bands. Re-verify against a live telemetry
-- link before shipping. A nil reading (no source acquired/configured) maps
-- to level 0 (no bars lit), same "missing telemetry reads as the emptiest
-- state" convention as the battery gauge's own isMissing handling.
local RSSI_SIGNAL_THRESHOLDS = { 1, 25, 50, 75 }  -- rssi >= threshold[i] -> level i

local function signalLevelFor(rssi)
  if rssi == nil then return 0 end
  local level = 0
  for i = 1, #RSSI_SIGNAL_THRESHOLDS do
    if rssi >= RSSI_SIGNAL_THRESHOLDS[i] then level = i end
  end
  return level
end

-- telem.lua's battClassifier closes over low/critical/hyst BY VALUE at
-- construction time (they're plain function parameters, not a live reference
-- into state.cfg.batt) — so editing thresholds via the settings form has NO
-- effect on the already-built classifiers unless we rebuild them. Called once
-- from create() and again from the settings form's batt-threshold setters.
--
-- Rebuilding resets each classifier's internal hysteresis state to "ok",
-- which would otherwise show a stale/reset state in state.status until the
-- next wakeup() telemetry sample arrives (a momentary, unbounded-looking
-- flicker on a threshold edit). Fixed by resyncing immediately: re-feed the
-- last known smoothed voltage (queried via state.smooth.battN(nil), which
-- telem.lua's smoother documents as a read — nil sample returns the current
-- value without mutating it) through the freshly rebuilt classifier right
-- here, and update state.status.battNState from that result. If either
-- state actually changed, invalidate so the status-strip gauge repaints
-- this same tick instead of waiting for the next telemetry-driven wakeup().
local function rebuildBattClassifiers(state)
  local b = state.cfg.batt
  state.classify.batt1 = Telem.battClassifier(b.low, b.critical, b.hyst)
  state.classify.batt2 = Telem.battClassifier(b.low, b.critical, b.hyst)

  local st = state.status
  local changed = false
  local v1 = state.smooth.batt1(nil)
  if v1 ~= nil then
    local s1 = state.classify.batt1(v1)
    if s1 ~= st.batt1State then changed = true end
    st.batt1State = s1
  end
  local v2 = state.smooth.batt2(nil)
  if v2 ~= nil then
    local s2 = state.classify.batt2(v2)
    if s2 ~= st.batt2State then changed = true end
    st.batt2State = s2
  end
  if changed then lcd.invalidate() end
end

-- Debounced config persistence: setters call markCfgDirty() instead of
-- saving straight away; wakeup() flushes once the edit has sat idle for
-- CFG_SAVE_DEBOUNCE_MS, and event() flushes immediately on leaving the
-- settings page so a pending edit is never lost by closing the tool right
-- after leaving settings (see the tab-switch branch in event()).
--
-- KNOWN LIMITATION (Task 5 review, Important 2 — cite in Task 6's README):
-- the system tool and a full-mode widget (Task 5) can both be open at once,
-- each holding its OWN state.cfg loaded once at its own create() and its
-- own independent debounce timer writing to the SAME cfgPath. Whichever one
-- flushes last silently overwrites whatever the other saved in between —
-- last-writer-wins, with no merge and no user-visible warning. A "reload
-- state.cfg from disk on entering the settings page" mitigation was
-- evaluated for this task and deliberately NOT implemented: it only helps
-- when the container re-reading is itself NOT mid-edit, and gating it on
-- `not state.cfgDirty` to avoid clobbering an in-flight local edit still
-- leaves the exact same race whenever BOTH containers have unsaved edits
-- in flight together (the scenario that actually matters most in
-- practice); on top of that, an unconditional reload risks discarding a
-- just-seeded-but-not-yet-flushed cfg.commands (resolveCommands()'s
-- discoverability seed — see its own comment) if the settings tab is
-- opened within the first CFG_SAVE_DEBOUNCE_MS of a fresh model load,
-- trading a rare cross-container race for a common single-container
-- data-loss footgun. Fixing this properly needs a real design pass (e.g. a
-- shared/merged on-disk representation, or a single owning container with
-- the other reading read-only), not a bolt-on reload — out of scope here.
-- Until then: don't run the tool and a full-mode widget open at the same
-- time while editing settings in either one.
local function flushCfg(state)
  Config.save(state.cfgPath, state.cfg, state.ioAdapter)
  state.cfgDirty = false
end

local function markCfgDirty(state)
  state.cfgDirty = true
  state.cfgLastEdit = nowMs()
end

-- Task 4: per-model command sets (config schema v3). cfg.commands is the
-- editable, per-model command list; empty (the default from a fresh
-- Config.defaults()/migrate()) means "use the built-in starter set", which
-- is seeded back into state.cfg.commands here so the FIRST debounced save
-- writes the full, editable list into the model's own cfg file
-- (discoverability: the user can find and edit it there instead of needing
-- to know the built-in shape by heart).
--
-- Any failure to define() the command table, or to build/validate its page
-- list (unknown page key, duplicate id/slot, overfull grid, ...), sets
-- state.commandsBad (surfaced through the "config" boot check alongside
-- state.cfgWasBad) and falls back to the built-in default command set IN
-- MEMORY ONLY -- the cfg file itself is left untouched on disk (unlike
-- Config.load's corrupt-file .bad rename), so the user's bad edit is still
-- there to fix by hand instead of being silently destroyed.
--
-- Both validation pcalls are wrapped in closures (not passed as pre-computed
-- pcall arguments) deliberately: `pcall(f, g(x))` evaluates g(x) BEFORE
-- pcall is even entered, so an error raised while building the argument
-- would escape uncaught. Wrapping the whole computation in an anonymous
-- function keeps every failure inside pcall's protection.
--
-- fix-wave finding 2 (Important): three distinct shapes of a bad
-- cfg.commands need three distinct outcomes, checked in this order:
--   1. Not a table at all (e.g. a hand-edited "commands = 5") -- `#` on a
--      non-table value raises a Lua error, so this used to crash create()
--      outright, unguarded by any pcall. Falls back to defaults in memory
--      only; nothing sane to seed or write back over a value that isn't
--      even a commands list.
--   2. Genuinely empty (`next() == nil` -- true whether it's `{}` the
--      array-style default from Config.defaults() or an empty map; the two
--      are indistinguishable and don't need to be told apart) -- means "use
--      the built-in starter set", seeded back into state.cfg.commands so
--      the FIRST debounced save writes the full, editable list into the
--      model's own cfg file (discoverability: the user can find and edit it
--      there instead of needing to know the built-in shape by heart).
--   3. Non-empty but NOT array-shaped (`next() ~= nil` yet `#== 0`, e.g. a
--      hand-edited MAP-shaped `{ snd1 = {...} }`) -- this used to be
--      indistinguishable from case 2 above (both have `#== 0`), so it was
--      silently reseeded with the built-in defaults and markCfgDirty() set,
--      meaning the NEXT debounced save overwrote the user's map-shaped file
--      with the seeded array -- contradicting the "your file is left
--      completely untouched on disk" promise for an invalid cfg.commands
--      (README, "If your edit is invalid"). Treated as invalid instead,
--      exactly like case 1: fallback in memory only, file untouched.
-- Only case 2 ever seeds or marks the config dirty; cases 1 and 3 both go
-- straight to the same commandsBad fallback used for a structurally invalid
-- (but array-shaped) commands.define()/Pages.pagesFor()/G.autoPlace()/
-- G.validate() failure below (Task 4: the grid placement/validation step
-- joined this same pcall'd chain -- see resolveCommands' own comment).
--
-- Runs once per create() only -- no per-tick cost.
local function fallbackToDefaults(state)
  state.commandsBad = true
  state.commandTable = commands.define(Pages.defaultCommands())
  -- state.cfg.pageTitles still threads through here even though
  -- cfg.commands itself is bad -- a broken command list and a custom tab
  -- name are independent concerns (Task 2, 2026-08-04-droidix-
  -- configurator); the user's renamed tabs should still show up on the
  -- built-in fallback command set.
  state.pages = Pages.pagesFor(state.commandTable, state.cfg.pageTitles)
end

-- Task 4 (grid-UI): groups a flat command list by `.page` (grid placement
-- ("at") is only meaningful WITHIN one page's own 10x6 grid -- see
-- ui/grid.lua's header comment; e.g. "sounds" and "sliders" can both
-- legitimately use at=41 without colliding) and runs G.autoPlace on each
-- page's group independently, so a v3-style entry with no `at` (or no w/h)
-- gets a default 2x2 span placed around whatever explicit placements its
-- own page already has. Per-page relative order is preserved (G.autoPlace
-- itself preserves input order 1:1), so Pages.buttonsFor's per-page
-- filtering downstream sees the same relative ordering it would have
-- before this grouping/flattening -- only the FLAT list's overall order
-- (interleaved across pages) can change, which nothing depends on
-- (Pages.pagesFor derives page order from its own canonical table, not
-- from commandTable.list order -- see test_pages.lua's "reversedInput"
-- case). Raises (via G.autoPlace) if a page's auto-placed entries can't
-- fit -- left to the caller's pcall, same as every other resolveCommands
-- failure mode.
local function autoPlaceByPage(list)
  local byPage, order = {}, {}
  for _, d in ipairs(list) do
    local group = byPage[d.page]
    if not group then
      group = {}
      byPage[d.page] = group
      order[#order + 1] = d.page
    end
    group[#group + 1] = d
  end
  local out = {}
  for _, pageKey in ipairs(order) do
    for _, d in ipairs(Grid.autoPlace(byPage[pageKey])) do
      out[#out + 1] = d
    end
  end
  return out
end

local function resolveCommands(state)
  local cmds = state.cfg.commands
  if type(cmds) ~= "table" then
    fallbackToDefaults(state)
    return
  end

  if next(cmds) == nil then
    state.cfg.commands = Pages.defaultCommands()
    markCfgDirty(state)
  elseif #cmds == 0 then
    fallbackToDefaults(state)
    return
  end

  local ok, tbl = pcall(commands.define, state.cfg.commands)
  local pages
  if ok then
    -- Task 4: G.autoPlace joins commands.define() inside the SAME pcall'd
    -- chain, followed by G.validate per referenced page. autoPlaceByPage
    -- returns brand-new entry copies (G.autoPlace's own contract -- it
    -- never mutates its input), built from `tbl.list`, which is ITSELF
    -- already a set of copies commands.define() made (never the caller's
    -- state.cfg.commands objects -- see commands.lua's define() comment on
    -- why that aliasing was fixed). So this placement step can freely
    -- reassign `tbl.list`/`tbl.byId` for the runtime commandTable/UI
    -- without ever touching -- or dirtying -- state.cfg.commands, the
    -- array that actually gets serialized to disk: a v3-style file with
    -- commands but no `at/w/h` gets in-memory placements EVERY load, not a
    -- one-time seed+save like the empty-cfg.commands branch above (that
    -- one seeds full at/w/h-carrying defaults via Pages.defaultCommands()
    -- and DOES persist, so first-save discoverability still works there).
    ok, pages = pcall(function()
      tbl.list = autoPlaceByPage(tbl.list)
      tbl.byId = {}
      for _, d in ipairs(tbl.list) do tbl.byId[d.id] = d end
      local p = Pages.pagesFor(tbl, state.cfg.pageTitles)
      for _, pg in ipairs(p) do
        Grid.validate(Pages.buttonsFor(pg.key, tbl))
      end
      return p
    end)
  end

  if ok then
    state.commandTable = tbl
    state.pages = pages
  else
    fallbackToDefaults(state)
  end
end

-- Native settings form: built once when the gear hotspot opens the overlay
-- (state.settingsOpen -- see openSettings()/event() below, NOT per paint())
-- and torn down with form.clear() when leaving it. VERIFIED against the
-- live LuaDoc (frsky-rc.com/.../LuaDoc/namespaceform.html, functions marked
-- "Since 1.1.0") and the shipped 1.6.6 firmware's FormLib Lua bindings
-- (strings-scanned: Lua::Form::addLine/addNumberField/addBooleanField/clear
-- all present as real bound methods) that `form.*` is real, not a stub, and
-- its documented signatures match this code exactly:
--   form.addLine(label, panel, separator)               -> FormLine
--   form.addNumberField(line, rect, min, max, get, set)  -> field
--   form.addBooleanField(line, rect, get, set)           -> field
--   form.addSourceField(line, rect, get, set)            -> field  (Since 1.1.0)
--   form.addButton(line, rect, {text, icon, press, options})  -> field  (Since 1.5.10)
-- `panel`/`rect` are both documented optional (nil-safe) — this code passes
-- nil for both throughout, matching the docs. addButton's params table
-- shape (text/icon/press/options) is VERIFIED the same way, matching
-- docs/research/ethos-image-ui.md §3.1's independent read of the same
-- section (and its real-world DSMTools usage citation).
--
-- Task 4 (grid-UI): settings is no longer a router page/tab at all -- it's
-- an overlay opened from the status-strip gear hotspot (rebuildHitRegions'
-- `gear` region below) and closed via the form's own "Close" button (first
-- row, buildSettingsForm() below) or an EVT_CLOSE event (event(), DSMTools
-- pattern -- docs/research/ethos-image-ui.md §3.3). NOT wired through
-- state.bus's "pageChanged" event, unlike the brief's original suggested
-- wiring (this predates the gear/overlay redesign but the reasoning still
-- applies): announce.lua's setEnabled/isEnabled is a GLOBAL gate (A:emit
-- early-returns for a disabled event for ALL subscribers, not just one) —
-- piggybacking the form's build/teardown on that event would silently stop
-- rebuilding/tearing down the settings form the instant a user unchecks
-- "Announce page changes" below. Wired directly at the gear/close call
-- sites (event()) instead.
--
-- VERIFY in the simulator (Step 2, deferred to the human): whether the
-- native form composites cleanly under this tool's own status-strip/tab-rail
-- chrome (paint() keeps drawing both regardless of state.settingsOpen — see
-- the comment there), and whether taps on the tab rail/gear still reach our
-- own event() while a form is showing, or get captured by the form instead
-- (event()'s own EVT_TOUCH handling below deliberately ignores every region
-- except the gear while settingsOpen, precisely because this is unverified).
--
-- Task 4 picker mechanism — addSourceField vs. addChoiceField+getSources:
-- docs/luadoc-26.1.0-rc6/namespaceform.html's addSourceField() section gives
-- exactly one worked example:
--   form.addSourceField(line, nil, function() return source end, function(newValue) source = newValue end)
-- Both closures round-trip through the SAME variable, "source" — the same
-- convention addColorField() uses one section above it for a native Color
-- value (get/set both trade in "color", never a raw number), not the
-- addChoiceField() convention immediately below it where get/set trade in
-- "value" plucked from an explicit `values` table. That makes addSourceField
-- a Source-typed picker: getValue must return a Source (or nil), setValue
-- receives a real Source object to call methods on — not a plain string or
-- table index. system.getSource()'s own docs (namespacesystem.html)
-- corroborate the nil half of that: `system.getSource(nil)` is listed as a
-- legal call alongside `system.getSource("RSSI")`, so a getter of
-- `system.getSource(cfg.sources[key])` is safe to hand back nil when no
-- source has been picked/resolved yet (exercised by test_settings_load.lua,
-- where the host stub's system.getSource always answers nil). Given the
-- picker round-trips cleanly by name (getValue re-resolves the stored name
-- via system.getSource; setValue reads the picked Source's own :name() back
-- out), the addChoiceField+system.getSources(CATEGORY_TELEMETRY_SENSOR)
-- fallback the brief allowed for was NOT needed — that path exists for a
-- world where addSourceField's get/set operate on something that can't be
-- turned back into a stable, storable name, which the evidence above rules
-- out here. (system.getSources() is itself Since 26.1.0 per the same LuaDoc,
-- confirming it's available if ever needed, but addSourceField is the
-- native, purpose-built picker and is used throughout.)
local function addSourcePicker(state, title, key)
  local line = form.addLine(title)
  form.addSourceField(line, nil,
    function() return system.getSource(state.cfg.sources[key]) end,
    function(src)
      local ok, n = pcall(function() return src:name() end)
      if ok and type(n) == "string" and n ~= "" then
        state.cfg.sources[key] = n
        state.sources[key] = nil  -- force re-acquisition under the new name (see acquireSources())
        markCfgDirty(state)
      end
    end)
end

-- Task 4: shared close routine -- called from BOTH the form's own "Close"
-- button (buildSettingsForm(), below) and an EVT_CLOSE event (event()).
-- Flushing any pending dirty edit here is the direct rewire of what used to
-- be main.lua's "leaving the settings TAB flushes immediately" branch (see
-- the fix-round comment history in git blame / test_settings_load.lua)
-- back when settings was a router page rather than a gear-opened overlay --
-- same guarantee (closing the tool right after leaving settings must not
-- lose an in-flight debounced edit), just triggered by this overlay's own
-- two exit paths instead of a tab switch.
local function closeSettings(state)
  form.clear()
  state.settingsOpen = false
  if state.cfgDirty then flushCfg(state) end
  lcd.invalidate()
end

local function buildSettingsForm(state)
  form.clear()

  -- Close button FIRST (brief-mandated row order): form.addButton's params
  -- table VERIFIED above. An empty line label lets the button read as a
  -- full-width control rather than duplicating "Close" as both a line
  -- caption and the button's own text.
  local closeLine = form.addLine("")
  form.addButton(closeLine, nil, { text = "Close", press = function() closeSettings(state) end })

  local line = form.addLine("CMD channel")
  form.addNumberField(line, nil, 1, 24,
    function() return state.cfg.channels.cmd end,
    function(v)
      state.cfg.channels.cmd = v
      markCfgDirty(state)
    end)
  line = form.addLine("ARG channel")
  form.addNumberField(line, nil, 1, 24,
    function() return state.cfg.channels.arg end,
    function(v)
      state.cfg.channels.arg = v
      markCfgDirty(state)
    end)
  line = form.addLine("Bank channel")
  form.addNumberField(line, nil, 1, 24,
    function() return state.cfg.channels.alt end,
    function(v)
      state.cfg.channels.alt = v
      markCfgDirty(state)
    end)
  line = form.addLine("Battery low (V)")
  form.addNumberField(line, nil, 60, 260,   -- tenths of a volt: 6.0-26.0
    function() return math.floor(state.cfg.batt.low * 10) end,
    function(v)
      state.cfg.batt.low = v / 10
      rebuildBattClassifiers(state)
      markCfgDirty(state)
    end)
  line = form.addLine("Battery critical (V)")
  form.addNumberField(line, nil, 60, 260,
    function() return math.floor(state.cfg.batt.critical * 10) end,
    function(v)
      state.cfg.batt.critical = v / 10
      rebuildBattClassifiers(state)
      markCfgDirty(state)
    end)
  line = form.addLine("Debug overlay")
  form.addBooleanField(line, nil,
    function() return state.cfg.debugOverlay end,
    function(v)
      state.cfg.debugOverlay = v
      markCfgDirty(state)
    end)
  line = form.addLine("Announce page changes")
  form.addBooleanField(line, nil,
    function() return state.bus:isEnabled("pageChanged") end,
    function(v)
      state.bus:setEnabled("pageChanged", v)
      state.cfg.announce.pageChanged = v
      markCfgDirty(state)
    end)

  addSourcePicker(state, "Battery 1 source", "batt1")
  addSourcePicker(state, "Battery 2 source", "batt2")
  addSourcePicker(state, "RSSI source", "rssi")
  addSourcePicker(state, "Drive switch source", "drive")
  -- Task 4: switch page-cycling source picker (see cyclePage/switchBucket
  -- below). Reuses addSourcePicker verbatim -- cfg.sources.pageSwitch reads
  -- back through the same system.getSource(name)/Source:name() round trip
  -- as every other picker; "" (the disabled default, config.lua) resolves
  -- to nil here exactly like every other never-configured source name
  -- would (addSourcePicker's own comment covers why nil is a documented-
  -- safe getValue result).
  addSourcePicker(state, "Page switch source", "pageSwitch")
  -- Protocol v2 (Task 2, spec §3): "Settings gains State feedback and Error
  -- flags source pickers." Reuses addSourcePicker verbatim, same as every
  -- picker above.
  addSourcePicker(state, "State feedback source", "stateFeedback")
  addSourcePicker(state, "Error flags source", "errorFlags")

  -- Protocol v2 (Task 2, spec §3/§4): active error labels are also "visible
  -- in Settings (static text rows rebuilt on entry)" (brief) -- built here,
  -- inside buildSettingsForm(), so they're naturally rebuilt every time the
  -- overlay (re)opens (openSettings() only ever calls this on entry, per its
  -- own comment), from whatever state.status.errorMask wakeup() most
  -- recently computed. Plain caption rows (form.addLine(label), no field) --
  -- nothing to get/set, same "informational row" shape the Close button's
  -- own empty-label line demonstrates is a legal form.addLine call. Zero
  -- extra rows while no error bit is set (the common case), so this never
  -- perturbs the line COUNT test fixtures rely on when errorMask is 0.
  if state.status.errorMask and state.status.errorMask ~= 0 then
    form.addLine("Active errors")
    for bit = 0, 15 do
      if (state.status.errorMask >> bit) & 1 == 1 then
        form.addLine(state.errorBitLabels[bit])
      end
    end
  end
end

-- Task 4: opens the settings overlay (gear hotspot -- rebuildHitRegions'
-- `gear` region, event() below). Idempotent-by-guard at the call site
-- (event() only calls this when state.settingsOpen is already false) so a
-- second gear tap while open never rebuilds the form out from under a
-- field the user might be mid-edit on.
--
-- fix-wave finding 2 (Important): pcall-guarded. buildSettingsForm() is
-- entirely unverified inside a full-mode WIDGET specifically (as opposed to
-- the system tool) -- whether form.* even works there at all is an open
-- question, now tracked as its own README VERIFY item -- so a form.* API
-- error here is a real possibility, not just defensive paranoia, and on a
-- resource-constrained radio target it must never crash the whole script.
-- On failure: state.settingsOpen stays false (never left true with a
-- half-built/errored form nobody can interact with or close), the error is
-- logged via print() (the only diagnostic surface available with no
-- io/telemetry channel wired for this), and the gear hotspot is left
-- exactly as usable as before the failed tap -- openSettings() is exactly
-- what event() calls on every gear tap while settingsOpen is false, so a
-- later tap gets a fresh, independent attempt with no separate retry path
-- needed.
local function openSettings(state)
  local ok, err = pcall(buildSettingsForm, state)
  if ok then
    state.settingsOpen = true
  else
    state.settingsOpen = false
    print("Droidix: settings form failed to build: " .. tostring(err))
  end
end

-- Protocol v2 (Task 2): precomputes state.feedbackCommands (see create()'s
-- own comment) -- called once, right after resolveCommands() has resolved
-- state.commandTable.
local function computeFeedbackCommands(state)
  local out = {}
  for _, cmd in ipairs(state.commandTable.list) do
    if cmd.kind == commands.KIND.STATE and cmd.feedbackBit ~= nil then
      out[#out + 1] = { id = cmd.id, bit = cmd.feedbackBit }
    end
  end
  state.feedbackCommands = out
end

-- Protocol v2 (Task 2, spec §3/§4): precomputes state.errorBitLabels[0..15]
-- from cfg.errorLabels (map bit->string, optional/sparse) -- a bit with no
-- configured label falls back to a generic "Error N" string, computed once
-- here rather than per-announce/per-render ("precomputed strings, no
-- per-tick churn", brief). Lenient: a non-string/empty value at
-- cfg.errorLabels[N] (a hand-edited config) is ignored, same fallback as an
-- absent one.
local function computeErrorBitLabels(state)
  local labels = state.cfg.errorLabels or {}
  local out = {}
  for bit = 0, 15 do
    local custom = labels[bit]
    out[bit] = (type(custom) == "string" and custom ~= "") and custom or ("Error " .. bit)
  end
  state.errorBitLabels = out
end

-- Addendum (configurable status readouts, Task 2, spec §3b): lenient
-- validation of cfg.statusItems -- a malformed entry is skipped silently
-- (debug-noted via print(), the only diagnostic surface this codebase has
-- outside telemetry -- same convention as openSettings()'s own pcall-guard
-- print()), never falls back the WHOLE config the way commandsBad does for
-- cfg.commands (brief: "statusItems problems are lenient"). A valid entry
-- needs non-empty string `source` and `label`; `format` is an optional
-- string (default "%g", applied via string.format at render time -- see
-- wakeup()'s own refresh loop); `header` is read as a plain truthy boolean,
-- same lenient convention as every other cfg.* boolean field in this file.
-- Only the first 3 header=true entries are ever RENDERED
-- (state.headerStatusItems, below) -- every valid entry is still kept in
-- state.statusItemDefs, matched 1:1 against cfg.statusItems' own order.
local function resolveStatusItems(state)
  local items = state.cfg.statusItems
  local defs = {}
  if type(items) == "table" then
    for i, item in ipairs(items) do
      if type(item) == "table" and type(item.source) == "string" and item.source ~= ""
        and type(item.label) == "string" and item.label ~= "" then
        local fmt = (type(item.format) == "string" and item.format ~= "") and item.format or "%g"
        defs[#defs + 1] = {
          source = item.source, label = item.label:upper(), format = fmt,
          header = item.header and true or false,
          sourceObj = nil, lastValue = nil, cachedText = "--", missing = true,
        }
      else
        print("Droidix: statusItems[" .. tostring(i) .. "] is invalid, skipped")
      end
    end
  end
  state.statusItemDefs = defs

  local header = {}
  for _, def in ipairs(defs) do
    if def.header and #header < 3 then header[#header + 1] = def end
  end
  state.headerStatusItems = header
end

local function create()
  local state = {
    cfg = nil,
    cfgPath = nil,
    -- Resolved after config load by resolveCommands() below (Task 4: the
    -- per-model command/page set depends on state.cfg, which doesn't exist
    -- yet at this point in create()).
    commandTable = nil,
    pages = nil,
    commandsBad = false,    -- set true by resolveCommands() on any command/page validation failure
    bus = Announce.new(),
    pipe = nil,
    router = nil,
    boot = nil,
    theme = Theme,
    palette = nil,          -- built lazily on first paint (needs lcd)
    sources = {},           -- telemetry Source objects, acquired lazily
    smooth = { batt1 = Telem.smoother(0.3), batt2 = Telem.smoother(0.3) },
    classify = nil,         -- built after config load
    status = {},            -- reused every tick (no per-tick allocation)
    hitRegions = {},        -- reused
    -- Actual drawable window. ETHOS draws its own title bar above a system
    -- tool, so the window is SMALLER than the 800x480 panel — hardcoding
    -- Theme.SCREEN_* painted the tab bar off-screen (found in the RC6 sim).
    -- Refreshed from lcd.getWindowSize() each paint; theme values are only
    -- the pre-first-paint fallback.
    win = { w = Theme.SCREEN_W, h = Theme.SCREEN_H },
    hitRegionsKey = nil,    -- router.activeKey hitRegions was last built for;
                            -- rebuilt only when this differs (see paint())
    tileMode = nil,         -- Task 5: set on every non-boot paint() from the
                            -- window size; nil (falsy, same as false) until
                            -- the first one runs. Consulted by event() to
                            -- refuse all touches in a small widget zone.
    pressedId = nil,
    lastTouchMs = 0,   -- clock of the most recent touch event (hold watchdog)
    cfgDirty = false,       -- settings-form edit pending a debounced save
    cfgLastEdit = 0,        -- nowMs() at the last edit; see CFG_SAVE_DEBOUNCE_MS
    -- v3 (2026-08-04-droidix-v3-header): sessionStart/state.status.sessionSec
    -- REMOVED -- both existed only to feed the status strip's now-dropped
    -- RSSI/session telemetry line (CP.drawStatusStrip's old stripText); no
    -- other code ever read the session clock.
    -- Protocol v2 (Task 2): per-command-id engaged flag for kind=state
    -- buttons. Now the OPTIMISTIC/fallback store specifically (Global
    -- Constraints): a feedbackBit-carrying command has this value kept in
    -- sync with the live S.Port ack mask every wakeup() tick (whenever that
    -- mask is available -- see stateRenderFor/the wakeup() mask-sync block
    -- below); a command with no feedbackBit (or while no mask is available)
    -- relies on this being the ONLY record of its engaged state, flipped
    -- purely locally by a tap-classified release (endStateHold). Still NOT
    -- persisted or resynced across a close/reopen -- reopening always
    -- starts every state button un-engaged.
    stateEngaged = {},
    -- Protocol v2 (Task 2): true while a given command id's engaged flag
    -- reflects an OPTIMISTIC local flip not yet confirmed by the ack mask
    -- (only ever meaningful for a feedbackBit-carrying command -- a
    -- no-feedbackBit command is always rendered unconfirmed regardless of
    -- this table, see stateRenderFor).
    --
    -- Fix-wave finding 2 (Important): cleared either (a) the next tick the
    -- mask's raw VALUE actually changes (not merely "disagrees with the
    -- optimistic guess" -- a stale-but-unchanged mask sample must not keep
    -- reverting a fresh optimistic flip before the robot has any real
    -- chance to ack it; see wakeup()'s own mask-sync block for the full
    -- rationale), or (b) STATE_ACK_TIMEOUT_MS after the flip if the mask
    -- never moves at all (state.stateUnconfirmedSince, below).
    stateUnconfirmed = {},
    -- Fix-wave finding 2 (Important): id -> nowMs() at the moment
    -- state.stateUnconfirmed[id] was last set true (endStateHold) -- lets
    -- wakeup()'s mask-sync block measure how long an optimistic flip has
    -- been waiting for confirmation, for the STATE_ACK_TIMEOUT_MS give-up
    -- path. Only ever meaningful while the matching stateUnconfirmed[id] is
    -- true; not cleared eagerly on confirmation (harmless stale timestamp,
    -- never read unless stateUnconfirmed[id] is true again first).
    stateUnconfirmedSince = {},
    -- Protocol v2 (Task 2): the id of the state-kind command currently
    -- asserting (or pending-to-assert) a hold via state.pipe:holdStart --
    -- nil when no hold is in flight. Set by startStateHold (TOUCH_START),
    -- read/cleared by endStateHold (TOUCH_END). Distinct from
    -- state.pressedId (the generic "this id is visually pressed" flag every
    -- kind uses) -- pressedId happens to track the exact same TOUCH_START..
    -- TOUCH_END span for a state button under this protocol, but the two
    -- are read for different reasons and momentary/proportional presses
    -- only ever touch pressedId, never this field.
    stateHoldId = nil,
    stateHoldStartMs = 0,   -- nowMs() at the TOUCH_START that began stateHoldId's hold
    settingsOpen = false,   -- Task 4: gear-opened overlay state; settings is not a router page
    -- Task 4: last -1/0/+1 sign bucket read from cfg.sources.pageSwitch.
    -- Fix-wave finding 5 (Trivial, intent note): starting this at 0 (center)
    -- rather than nil/"unknown" means a switch that's ALREADY deflected
    -- (-1/+1) the very first time wakeup() reads it counts as an edge on
    -- that first tick, and immediately selects the corresponding page --
    -- there's no prior real position to compare against yet, so "already
    -- off-center at boot" is treated the same as "just moved off-center",
    -- not held back until the user jiggles it back through center first.
    -- This is DELIBERATE: a physical switch mid-flight-session (tool
    -- reopened, widget re-added, radio power-cycled) should make the screen
    -- match its current physical position immediately, same as it would for
    -- any other already-set physical control this file reads on first
    -- acquire (see wakeup()'s own switch-selection comment below).
    switchBucket = 0,
    iconCache = {},         -- Task 5: filename -> lcd.loadMask() result, or `false` for a
                            -- confirmed-failed load; see loadIcon()'s own comment
    imageCache = {},        -- Protocol v2 (Task 2, addendum 3): filename -> lcd.loadBitmap()
                            -- result, or `false` for a confirmed-failed/missing load; see
                            -- loadImage()'s own comment. Separate table from iconCache -- a
                            -- Bitmap (loadBitmap) and a Mask (loadMask) are different handle
                            -- types drawn through different primitives, same reasoning as
                            -- state.emblemBitmap being its own field below.
    emblemBitmap = nil,     -- Task 5: lazily loaded boot-emblem lcd.loadBitmap() result;
                            -- nil = not yet attempted, false = attempted/failed/unavailable
    labelRegions = {},      -- Protocol v2 (Task 2, addendum 2): draw-only rects for kind=label
                            -- entries, rebuilt alongside state.hitRegions but NEVER hit-tested
                            -- (see rebuildHitRegions' own comment -- "no hit region" is literal)
    feedbackCommands = {},  -- Protocol v2 (Task 2): precomputed at create() -- {id, bit} for
                            -- every kind=state command carrying a feedbackBit; wakeup()'s ack
                            -- mask sync loop walks this instead of rescanning the whole command
                            -- table every tick.
    errorBitLabels = {},    -- Protocol v2 (Task 2, spec §3/§4): precomputed at create() --
                            -- bit (0..15) -> display string (cfg.errorLabels[bit] or a
                            -- generic "Error N" fallback), "precomputed strings, no per-tick
                            -- churn" (brief).
    statusItemDefs = {},    -- Addendum (Task 2, spec §3b): lenient-validated cfg.statusItems
                            -- entries (bad ones skipped, never fall back the whole config);
                            -- each gains a lazily-acquired sourceObj + a cached formatted
                            -- display string, refreshed only when the raw value changes.
    headerStatusItems = {}, -- Addendum (Task 2): the first 3 of statusItemDefs with
                            -- header=true, in order -- precomputed once (the SUBSET never
                            -- changes at runtime, only each entry's own cached text does) and
                            -- threaded straight into state.status.items every wakeup(), no
                            -- per-tick table rebuild.
  }

  state.pipe = Pipeline.new{
    now = nowMs,
    setCmd = function(p) out.cmd = p end,
    setArg = function(p) out.arg = p end,
    setAlt = function(p) out.alt = p end,
    idleCmd = commands.RELEASED_PERCENT,
    alt0 = commands.percentFor(commands.ALT_SBUS[1]),  -- matches out.alt's own boot value
  }

  -- Config: keyed by model path (guarded — model API verified at runtime)
  local keyOk, keyResult = pcall(Config.modelKey, model)
  local key = keyOk and keyResult or "default"
  state.cfgPath = ioBase() .. "cfg_" .. key .. ".lua"
  -- config.lua's C.load/C.save expect one table with BOTH .open and .rename.
  -- Verified (LuaDoc index.html): ETHOS splits these across two real globals —
  -- io.open (io library) vs os.rename (os library; os.rename IS present,
  -- confirmed alongside os.stat/remove/rmtree/mkdir/copy). Passing the raw
  -- `io` global straight through (as the original draft did) would leave
  -- io_.rename nil and silently disable the .bad corruption-preservation path
  -- (nil-guarded in config.lua, so it wouldn't crash — it would just quietly
  -- stop working). Adapt the two real globals into the shape config.lua wants.
  -- .remove too (os.remove, same confirmed os-library list): C.save's
  -- atomic tmp+rename path (field fix 2026-08-05, the 0-byte-cfg
  -- destroyer) uses it to clear a stale live file before rename and to
  -- clean up its tmp file after a failed write.
  -- read/write/close as FUNCTIONS too: ETHOS's io handles carry no
  -- methods at all (field-confirmed 2026-08-05 via the simulator's own
  -- console) -- `io.read(file, count)` / `io.write(file, data)` /
  -- `io.close(file)` are the real API. config.lua tries the standard
  -- method style first and falls back to these; without them every
  -- on-sim read/write silently no-ops and the UI shows built-in defaults
  -- that look exactly like a real config.
  local ioAdapter = {
    open = io and io.open, read = io and io.read, write = io and io.write, close = io and io.close,
    rename = os and os.rename, remove = os and os.remove,
  }
  state.ioAdapter = ioAdapter  -- reused by the settings form's setters (Config.save)
  -- A fallback load is the failure that cost a day: retry once with io
  -- diagnostics ON so the console says exactly which call failed and why,
  -- instead of silently rendering built-in defaults that look real.
  local cfg, wasBad = Config.load(state.cfgPath, ioAdapter)
  if wasBad then
    Config.DIAG = true
    cfg, wasBad = Config.load(state.cfgPath, ioAdapter)
    Config.DIAG = false
  end
  state.cfg = cfg
  state.cfgWasBad = wasBad
  -- One line per config load, naming the exact path and outcome. A config
  -- that silently falls back to defaults is indistinguishable on screen
  -- from a real one (both render a full button layout) -- that ambiguity
  -- cost a full day of "my changes aren't showing" (2026-08-05). The
  -- simulator's console makes this line readable; on the radio it is
  -- harmless.
  print(string.format("Droidix: cfg %s -> %s commands%s", tostring(state.cfgPath),
    (type(cfg.commands) == "table" and tostring(#cfg.commands) or type(cfg.commands)),
    wasBad and " (FALLBACK/defaults)" or ""))
  state.classify = {}
  rebuildBattClassifiers(state)
  for event, enabled in pairs(cfg.announce) do
    state.bus:setEnabled(event, enabled)
  end

  -- Task 4: resolve the per-model command/page set now that cfg is loaded.
  -- Everything below that touches state.pages/state.commandTable must run
  -- AFTER this — including the Task 3 precompute loops (custom labels get
  -- eyebrows too) and router construction.
  resolveCommands(state)

  -- Task 2 (arcade visual system): cmd.eyebrow now does DOUBLE duty —
  -- originally just the slider caption (CP.drawSliderTrack's opts.eyebrow),
  -- it's ALSO the pre-uppercased text paint() hands CP.drawButton as
  -- opts.label for every grid button (the exact same transform either way,
  -- so one precomputed field serves both call sites rather than adding a
  -- second, redundant one). CP.drawButton never uppercases per paint (its
  -- own comment) — this precompute loop is the one and only place the
  -- transform happens.
  for _, cmd in ipairs(state.commandTable.list) do
    cmd.eyebrow = cmd.label:upper()
  end

  -- Protocol v2 (Task 2): precompute passes that depend on the resolved
  -- command table / loaded cfg, same "compute once at create(), never
  -- per-tick" discipline as the eyebrow loop just above.
  computeFeedbackCommands(state)
  computeErrorBitLabels(state)
  resolveStatusItems(state)

  state.router = App.newRouter(state.pages, state.bus)

  -- Protocol v2 (Task 1): the old "latched UI state resync on reopen" block
  -- (fix-wave finding 6, pre-v2) is REMOVED, not repurposed -- it existed
  -- only to resync state.latched.A/B against out.modeA/out.modeB (both of
  -- which persisted across close/reopen at the module level). This task's
  -- state buttons are simple per-session local toggles (state.stateEngaged,
  -- above) with no mode channel and no cross-reopen persistence at all --
  -- reopening the tool always starts every state button un-engaged, by
  -- design, until Task 2's real ack-driven rendering replaces this local
  -- flag entirely.

  -- Announcement subscribers (TTS + haptic); all system.* guarded
  state.bus:on("pageChanged", function(k)
    pcall(system.playHaptic, ". ")
  end)
  -- Audio: playTone is the always-available default. The X20RS has TTS/WAV —
  -- once the LuaDoc-verified voice call (or user-supplied WAVs in audio/) is
  -- confirmed against the 26.1.0-RC6 docs/simulator, swap these one-liners;
  -- the bus makes that a local edit.
  state.bus:on("battLow",      function() pcall(system.playTone, 800, 300, 0) end)
  state.bus:on("battCritical", function() pcall(system.playTone, 500, 600, 0) end)
  state.bus:on("bootDone",     function() pcall(system.playTone, 1200, 200, 0) end)
  -- Protocol v2 (Task 2, spec §3): a rising error-flag bit emits this event
  -- with its resolved label (wakeup()'s error-mask sync, below). Spec calls
  -- for "TTS speaks the configured label" -- same placeholder-until-verified
  -- situation as every other announce sound in this file (this file's own
  -- header comment on playTone-as-the-always-available-default): no
  -- LuaDoc-verified speech call exists yet to swap in, so this pairs a
  -- distinct alert tone with haptic, exactly the battLow/battCritical
  -- pattern above, rather than inventing an unverified system.playText/
  -- similar call. `label` (the event payload) is accepted but unused here
  -- deliberately -- once a verified TTS call exists, this is the one call
  -- site that needs it.
  state.bus:on("robotError", function(label)
    pcall(system.playTone, 400, 400, 0)
    pcall(system.playHaptic, "- . -")
  end)

  state.boot = App.newBoot({
    -- Task 4: a bad cfg file (corrupt parse) and a bad command/page set
    -- (structurally valid Lua, invalid content) are distinct failure modes
    -- with distinct handling (see Config.load vs resolveCommands above), but
    -- either one should surface identically as a failed boot "config" check.
    config = function() return not state.cfgWasBad and not state.commandsBad end,
    sources = function() return true end,  -- sources publish from `out`; nothing to acquire
    telem = function() return state.sources.batt1 ~= nil end,
  }, nowMs)

  return state
end

-- Task 4: switch-driven page cycling. cfg.sources.pageSwitch names an
-- optional switch/momentary Source; "" (the schema default -- see
-- config.lua's C.defaults() comment) means "disabled".
--
-- VERIFY: the raw magnitude of Source:value() for a real switch position is
-- NOT pinned down by the vendored LuaDoc or any surveyed community project
-- (docs/research/ethos-image-ui.md §4) -- the only confirmed facts are that
-- a switch's center position reads exactly 0 and its two deflected
-- positions are consistent, opposite-signed nonzero values, at some unknown
-- scale (±1, ±100, ±1024 are all equally plausible; no source cited a
-- number). SWITCH_DEADZONE is a small absolute constant chosen so that ANY
-- real deflection at any of those plausible scales still clears it (a
-- deflected reading many times smaller than the deadzone would be a bizarre
-- switch), while still swallowing exact-zero-centered noise if a given
-- source ever has any (the cited community examples show clean exact-0
-- centers, so this is conservative headroom, not a documented requirement).
-- Confirm the actual on-target magnitude in the simulator/radio before
-- relying on this for a switch whose deflected reading might plausibly be
-- smaller than 0.3 in real units.
local SWITCH_DEADZONE = 0.3

-- -1/0/+1 sign bucket for a raw source value, dead-zoned around 0 (see
-- SWITCH_DEADZONE's comment above). A nil/non-number value (source not yet
-- acquired, or simply absent) reads as the neutral bucket.
local function switchBucket(v)
  if type(v) ~= "number" then return 0 end
  if v > SWITCH_DEADZONE then return 1 end
  if v < -SWITCH_DEADZONE then return -1 end
  return 0
end

-- Protocol v2 (Task 2, spec §5): direct -1/0/+1 switch-bucket -> page
-- IDENTITY mapping (page1/page2/page3, the fixed canonical keys --
-- ui/pages.lua's CANONICAL_ORDER). REPLACES the old relative next/prev
-- cycling entirely -- a state-selection switch names exactly which page it
-- wants, it never "steps" from wherever the router already happens to be.
-- No-ops while the settings overlay is open (state.settingsOpen) -- a
-- physical switch shouldn't silently change pages underneath a form the
-- user is actively editing -- and no-ops (clamped) if the target page isn't
-- referenced by any command at all (a command set that only uses 1 or 2 of
-- the 3 canonical pages) rather than erroring or wrapping onto whatever
-- page IS present.
--
-- Fix-wave finding 4 (Trivial, fixed): bucket maps to a canonical page KEY
-- string, not a raw 1/2/3 INDEX into state.pages -- state.pages is
-- Pages.pagesFor's own FILTERED, canonical-order list (only pages actually
-- referenced by commandTable, ui/pages.lua's own comment), so its indices
-- shift whenever an EARLIER canonical page is unreferenced. A command set
-- using only page2/page3 (page1 absent) would leave state.pages =
-- {page2, page3} -- the old index mapping (bucket -1 -> index 1) would then
-- select page2 for the LOW switch position, page3 for MID, and no-op for
-- HIGH -- silently mislabeling every position instead of the intended
-- "low means page1, and page1 doesn't exist here, so no-op". Matching by
-- KEY instead makes each switch position mean the SAME canonical page
-- regardless of which other pages happen to be present.
local SWITCH_BUCKET_PAGE_KEY = { [-1] = "page1", [0] = "page2", [1] = "page3" }

local function selectPageForSwitch(state, bucket)
  if state.settingsOpen then return end
  local wantKey = SWITCH_BUCKET_PAGE_KEY[bucket]
  if not wantKey then return end
  for _, p in ipairs(state.pages) do
    if p.key == wantKey then
      state.router:setPage(p.key)
      return
    end
  end
  -- else: that canonical page isn't referenced by any command -- clamp
  -- (no-op), same as an out-of-range index used to.
end

-- Protocol v2 (Task 2b, spec §5b): page-name tap-cycle -- the fallback
-- navigation path now that the retired tab rail (which let you jump
-- directly to ANY page by tapping its own tab) is gone; tapping the
-- header's page-name hotspot (event(), rebuildHitRegions) advances to the
-- NEXT page, wrapping around. A plain forward cycle, not a direct
-- selection -- the physical switch (selectPageForSwitch, above) remains the
-- primary/direct control surface; this is a distinct, independent one.
-- No-ops on a single-page config (fix-wave finding 6's own reasoning,
-- reused here: `((idx-1+1) % 1) + 1` is always the same index already
-- active, and app.lua's Router:setPage already no-ops on `key ==
-- activeKey`, so this can never emit a spurious pageChanged on what is,
-- from the user's perspective, a no-op tap) and no-ops while the settings
-- overlay is open, same guard selectPageForSwitch itself uses (belt and
-- braces -- event()'s own dispatch order already keeps this branch
-- unreached while settingsOpen, see its own comment).
local function cyclePageNameTap(state)
  if state.settingsOpen then return end
  local pages = state.pages
  local n = #pages
  if n == 0 then return end
  local idx = 1
  for i, p in ipairs(pages) do
    if p.key == state.router.activeKey then idx = i; break end
  end
  local newIdx = (idx % n) + 1
  state.router:setPage(pages[newIdx].key)
end

local function acquireSources(state)
  -- Lazy + nil-checked forever (spec §5). Names come from state.cfg.sources
  -- (config schema v2 — config.lua's C.defaults()/C.migrate()): the
  -- defaults there are placeholders; the user picks their actual telemetry
  -- sensor names in Settings (Task 4's source pickers). When a picker later
  -- changes a name, its setter MUST clear the corresponding
  -- state.sources.<key> (set it nil) so the `if not state.sources.<key>`
  -- guards below re-acquire under the new name on the next wakeup — this
  -- function only ever fills in whatever is currently nil.
  local names = state.cfg.sources
  if not state.sources.batt1 then state.sources.batt1 = system.getSource(names.batt1) end
  if not state.sources.batt2 then state.sources.batt2 = system.getSource(names.batt2) end
  if not state.sources.rssi  then state.sources.rssi  = system.getSource(names.rssi) end
  if not state.sources.drive then state.sources.drive = system.getSource(names.drive) end
  -- Task 4: unlike batt1/batt2/rssi/drive above, pageSwitch has no sensible
  -- non-empty built-in placeholder name to attempt -- "" (config.lua's
  -- default) means "never configured," guarded here so a disabled switch
  -- neither calls system.getSource("") every wakeup (undocumented behavior
  -- for an empty name) nor ever resolves to a spurious Source.
  if not state.sources.pageSwitch and names.pageSwitch and names.pageSwitch ~= "" then
    state.sources.pageSwitch = system.getSource(names.pageSwitch)
  end
  -- Protocol v2 (Task 2, spec §3): stateFeedback (ack mask) / errorFlags,
  -- same "" = disabled sentinel + lazy-forever convention as pageSwitch.
  if not state.sources.stateFeedback and names.stateFeedback and names.stateFeedback ~= "" then
    state.sources.stateFeedback = system.getSource(names.stateFeedback)
  end
  if not state.sources.errorFlags and names.errorFlags and names.errorFlags ~= "" then
    state.sources.errorFlags = system.getSource(names.errorFlags)
  end
  -- Addendum (configurable status readouts, Task 2): each valid statusItems
  -- entry names an arbitrary telemetry sensor -- acquired lazily/nil-safe
  -- forever, same pattern as every other named source above (a robot
  -- publishing this sensor only AFTER the tool opens still resolves on a
  -- later wakeup(), since this only ever fills in what's currently nil).
  for _, def in ipairs(state.statusItemDefs) do
    if not def.sourceObj then def.sourceObj = system.getSource(def.source) end
  end
end

-- Forward declaration: wakeup()'s hold watchdog (below) has to call this,
-- and the touch-handling helpers it belongs with are defined much further
-- down, after the layout and render code they depend on.
local releaseStuckHold

local function wakeup(state)
  tickClock()  -- advance the clock once per tick: real os.clock() deltas once trusted, TICK_MS fallback otherwise (see above)

  acquireSources(state)
  state.pipe:tick()

  -- Stuck-hold watchdog (see HOLD_TOUCH_SILENCE_MS). ETHOS stops reporting a
  -- touch once it becomes a long press, so a state hold can otherwise stay
  -- asserted on the wire long after the user let go -- the robot would keep
  -- acting on a command nobody is pressing.
  if state.stateHoldId then
    local now = nowMs()
    local quietFor = now - (state.lastTouchMs or 0)
    local heldFor = now - (state.stateHoldStartMs or now)
    -- cfg.holdTimeoutMs lets the user pick their own trade-off between
    -- "a released command stops sooner" and "longer holds work"; an absent
    -- or out-of-range value falls back to the built-in default.
    local silence = state.cfg and state.cfg.holdTimeoutMs
    if type(silence) ~= "number" or silence < 500 or silence > 15000 then
      silence = HOLD_TOUCH_SILENCE_MS
    end
    if quietFor > silence or heldFor > MAX_HOLD_MS then
      releaseStuckHold(state)
    end
  end

  if state.boot.state ~= "done" then
    local prev = state.boot.state
    state.boot:tick()
    if state.boot.state ~= prev then
      if state.boot.state == "done" then state.bus:emit("bootDone") end
      lcd.invalidate()
    end
    return
  end

  if state.cfgDirty and (nowMs() - state.cfgLastEdit) >= CFG_SAVE_DEBOUNCE_MS then
    flushCfg(state)
  end

  local dirty = false
  local st = state.status

  -- Classification uses the raw EMA-smoothed voltage (full hysteresis
  -- precision); only the stored/displayed/dirty-compared value is
  -- quantized (BATT_QUANT_V — see declaration above) so sub-quantum jitter
  -- doesn't invalidate() every tick.
  local b1raw = state.sources.batt1 and state.smooth.batt1(state.sources.batt1:value()) or nil
  local b1s = state.classify.batt1(b1raw)
  if b1s ~= st.batt1State then
    if b1s == "low" then state.bus:emit("battLow", 1)
    elseif b1s == "critical" then state.bus:emit("battCritical", 1) end
    dirty = true
  end
  local b1 = quant(b1raw, BATT_QUANT_V)
  local b1Changed = b1 ~= st.batt1
  if b1Changed then dirty = true end
  st.batt1, st.batt1State = b1, b1s
  st.batt1Missing = (b1 == nil)
  -- Task 2 (arcade visual system): status.batt1V feeds CP.drawStatusStrip's
  -- separate "voltage" reading -- the SAME already-quantized number as
  -- st.batt1 above (components.lua's own comment: voltage/value are
  -- distinct FIELDS, not necessarily distinct numbers -- no separate raw
  -- pipeline is needed, the quantized reading IS a good display voltage).
  -- status.batt1VText caches its "%.1fV" formatting, rebuilt only when the
  -- quantized value actually changes -- avoiding a string.format allocation
  -- on every tick a battery reading merely holds steady (same "rebuild only
  -- on change" discipline as every other cached display string below).
  st.batt1V = b1
  if b1Changed or st.batt1VText == nil then
    st.batt1VText = b1 and string.format("%.1fV", b1) or nil
  end

  local b2raw = state.sources.batt2 and state.smooth.batt2(state.sources.batt2:value()) or nil
  local b2s = state.classify.batt2(b2raw)
  if b2s ~= st.batt2State then
    if b2s == "low" then state.bus:emit("battLow", 2)
    elseif b2s == "critical" then state.bus:emit("battCritical", 2) end
    dirty = true
  end
  local b2 = quant(b2raw, BATT_QUANT_V)
  local b2Changed = b2 ~= st.batt2
  if b2Changed then dirty = true end
  st.batt2, st.batt2State = b2, b2s
  st.batt2Missing = (b2 == nil)
  -- v3 (2026-08-04-droidix-v3-header): status.batt2V/batt2VText REMOVED --
  -- they existed only to feed the status strip's now-dropped SECOND battery
  -- cell (CP.drawStatusStrip draws batt1 only). batt2/batt2State/
  -- batt2Missing above are UNCHANGED -- battery 2 stays fully classified and
  -- available to telemetry/settings/debug, just not drawn in the strip.

  -- Signal-bar bucket (0-4, signalLevelFor above) driving
  -- CP.drawStatusStrip's 4-bar indicator -- recomputed here like every other
  -- cached status field, dirty-compared on the BUCKET (not the raw rssi
  -- value, which the strip no longer displays at all).
  local rssiRaw = state.sources.rssi and state.sources.rssi:value() or nil
  local signalLevel = signalLevelFor(rssiRaw)
  if signalLevel ~= st.signalLevel then st.signalLevel = signalLevel; dirty = true end

  local driveVal = state.sources.drive and state.sources.drive:value() or nil
  local driveOn = driveVal ~= nil and driveVal > 0
  if driveOn ~= st.driveOn then
    st.driveOn = driveOn
    state.bus:emit(driveOn and "driveEnabled" or "driveDisabled")
    dirty = true
  end

  -- Protocol v2 (Task 2, spec §3, Global Constraints): state ack mask sync.
  -- Read once per tick (bit-extraction is cheap; no per-command allocation),
  -- and only when sources.stateFeedback is BOTH configured AND actually
  -- resolving a numeric value ("ack-driven ... AND its source resolves") --
  -- otherwise every feedbackBit command simply falls back to its own local
  -- state.stateEngaged/stateUnconfirmed, untouched by this block (see
  -- stateRenderFor). Authoritative once available: for every precomputed
  -- feedbackCommands entry, the mask's own bit value OVERWRITES
  -- state.stateEngaged and clears state.stateUnconfirmed -- a confirmed
  -- mask reading always wins.
  --
  -- Fix-wave finding 2 (Important -- stale-mask race): "a confirmed mask
  -- reading always wins" does NOT mean "re-derive from the mask every
  -- single tick regardless of whether it changed" -- that was the bug. The
  -- mask is one telemetry SAMPLE that typically holds perfectly steady
  -- between robot-side acks; re-applying that same stale sample's bit value
  -- on every tick it merely disagreed with a fresh optimistic guess (the
  -- pre-fix `state.stateEngaged[fb.id] ~= bitOn` condition, with no check
  -- that the mask itself had moved at all) reverted the optimistic flip
  -- within ~20ms of the tap that made it -- flicker, not confirmation; the
  -- robot never gets a chance to actually ack before the screen already
  -- gave up on it. Fixed by gating the per-command overwrite on
  -- feedbackMaskChanged (captured BELOW, before st.stateFeedbackMask is
  -- updated to this tick's value): only a tick where the raw mask VALUE
  -- actually changed counts as new information, and on that tick EVERY
  -- feedback command is still resynced unconditionally, matching or not --
  -- a robot-initiated change to some bit OTHER than the one just tapped is
  -- still a real change and must still propagate ("mask-initiated changes
  -- still propagate -- that's a change"). On every OTHER tick (mask sample
  -- unchanged), an unconfirmed optimistic guess simply keeps waiting --
  -- until STATE_ACK_TIMEOUT_MS (above) elapses with still no ack, at which
  -- point it silently reverts to the mask's own (still-current, just
  -- unconfirmed-for-this-command) truth and clears unconfirmed, no
  -- announce -- a display correction for a bit that's plausibly miswired or
  -- unimplemented, not a real state-change event.
  local feedbackRaw = state.sources.stateFeedback and state.sources.stateFeedback:value() or nil
  local feedbackMask = (type(feedbackRaw) == "number") and (math.floor(feedbackRaw) & 0xFFFF) or nil
  local feedbackMaskChanged = feedbackMask ~= st.stateFeedbackMask
  if feedbackMaskChanged then dirty = true end
  st.stateFeedbackMask = feedbackMask
  if feedbackMask ~= nil then
    for _, fb in ipairs(state.feedbackCommands) do
      local bitOn = (feedbackMask >> fb.bit) & 1 == 1
      if feedbackMaskChanged then
        if state.stateEngaged[fb.id] ~= bitOn or state.stateUnconfirmed[fb.id] then
          state.stateEngaged[fb.id] = bitOn
          state.stateUnconfirmed[fb.id] = nil
          state.stateUnconfirmedSince[fb.id] = nil
          dirty = true
        end
      elseif state.stateUnconfirmed[fb.id]
        and (nowMs() - (state.stateUnconfirmedSince[fb.id] or 0)) >= STATE_ACK_TIMEOUT_MS then
        state.stateEngaged[fb.id] = bitOn
        state.stateUnconfirmed[fb.id] = nil
        state.stateUnconfirmedSince[fb.id] = nil
        dirty = true
      end
    end
  end

  -- Protocol v2 (Task 2, spec §3/§4): error flags -- rising-edge-per-bit
  -- announce + status-strip alert badge.
  --
  -- Fix-wave finding 9 (Trivial, fixed): a nil/unresolving errorFlags
  -- source (never configured, or a momentary S.Port telemetry dropout) is
  -- now DISTINCT from the robot genuinely publishing mask 0 (all clear) --
  -- collapsing both to 0 (the old behavior) meant a dropout looked
  -- identical to "every error just cleared" (badge off, last-known labels
  -- lost), and worse, RECOVERY from a dropout would look like every
  -- still-set bit freshly transitioning 0->1 and re-announce it, even
  -- though nothing on the robot itself changed -- only the LINK. Fixed by
  -- leaving st.errorMask/st.errorActive completely UNTOUCHED whenever the
  -- source reads nil -- the LAST KNOWN mask and its labels simply keep
  -- showing (debug overlay/Settings listing below, and the status-strip
  -- badge, both hold their last real reading) -- and tracking the dropout
  -- itself separately in st.errorDropout, which CP.drawStatusStrip dims the
  -- badge for instead of hiding it (same "missing telemetry reads
  -- differently from confirmed-empty telemetry" distinction this file's
  -- batt1Missing/batt2Missing already makes for battery telemetry).
  -- Recovery (source resolves again) simply resumes the normal rising-edge
  -- compare against the PRESERVED last-known mask, so a bit that was
  -- already set before the dropout does not re-announce -- only an ACTUAL
  -- 0->1 change (whether the robot changed it before the dropout or while
  -- the link was down) ever does.
  local errorRaw = state.sources.errorFlags and state.sources.errorFlags:value() or nil
  local errorDropout = errorRaw == nil
  if errorDropout ~= st.errorDropout then st.errorDropout = errorDropout; dirty = true end
  if not errorDropout then
    local errorMask = (type(errorRaw) == "number") and (math.floor(errorRaw) & 0xFFFF) or 0
    local prevErrorMask = st.errorMask or 0
    if errorMask ~= prevErrorMask then
      for bit = 0, 15 do
        local wasSet = (prevErrorMask >> bit) & 1 == 1
        local isSet = (errorMask >> bit) & 1 == 1
        if isSet and not wasSet then
          state.bus:emit("robotError", state.errorBitLabels[bit])
        end
      end
      st.errorMask = errorMask
      dirty = true
    end
    local errorActive = errorMask ~= 0
    if errorActive ~= st.errorActive then st.errorActive = errorActive; dirty = true end
  end

  -- Addendum (configurable status readouts, Task 2, spec §3b): refresh each
  -- valid statusItems entry's cached display string ONLY when its raw
  -- telemetry value actually changes ("cached, rebuilt only on value
  -- change, established stripText pattern" -- brief), same discipline as
  -- status.batt1VText above. string.format is pcall'd (a user-authored
  -- format string can be malformed, or simply the wrong shape for the raw
  -- value -- e.g. "%d" against a non-integer) -- falls back to a plain
  -- tostring() of the raw value on failure, never crashes, never skips the
  -- item entirely.
  for _, def in ipairs(state.statusItemDefs) do
    local raw = def.sourceObj and def.sourceObj:value() or nil
    if raw ~= def.lastValue then
      def.lastValue = raw
      if raw == nil then
        def.cachedText, def.missing = "--", true
      else
        local ok, text = pcall(string.format, def.format, raw)
        def.cachedText = ok and text or tostring(raw)
        def.missing = false
      end
      dirty = true
    end
  end
  st.items = state.headerStatusItems

  -- Protocol v2 (Task 2, spec §5): switch-driven page selection is now
  -- DIRECT position mapping, not relative cycling -- value buckets low/mid/
  -- high select page1/page2/page3 directly, clamped to whatever pages
  -- actually exist (a no-op if that page index is absent). Still
  -- edge-detected against the LAST bucket (switchBucket's own dead-zone
  -- rule, above) so a deflected reading merely HELD doesn't re-select every
  -- tick -- "position change selects that page" (spec), not "holding a
  -- position pins the page" (though re-selecting the already-active page
  -- would be a harmless no-op either way, app.lua's Router:setPage already
  -- guards same-key). Screen taps still work independently (event()'s own
  -- region.pageName handling, Task 2b, untouched here) -- "moving the switch
  -- wins at the moment it moves, taps win until the switch next moves"
  -- (spec) falls out naturally from this only ever running on an edge,
  -- never continuously.
  local switchVal = state.sources.pageSwitch and state.sources.pageSwitch:value() or nil
  local bucket = switchBucket(switchVal)
  if bucket ~= state.switchBucket then
    selectPageForSwitch(state, bucket)
    state.switchBucket = bucket
    dirty = true
  end

  -- Protocol v2 (Task 2b review fix, Important 1): status.pageName is NOT
  -- cached/dirty-compared here at all -- a wakeup()-only cache went stale
  -- for exactly ONE tick on the page-name TAP path specifically (reviewer-
  -- reproduced): cyclePageNameTap changes state.router.activeKey and
  -- invalidates from inside event(), which runs BEFORE the next wakeup()
  -- ever gets a chance to notice the change -- the resulting repaint drew
  -- the OLD cached title while the grid underneath had already switched to
  -- the NEW page's buttons. (The switch-driven path never showed this bug:
  -- selectPageForSwitch and the old cache-refresh both ran inside the SAME
  -- wakeup() tick, in order.) Fixed at the root instead of patched for this
  -- one call site: paint() itself now sets state.status.pageName directly,
  -- every paint, from state.router:activePage().title -- see paint()'s own
  -- comment for why this is still a plain field read, not per-paint string
  -- work, and why it kills this whole STALENESS CLASS (not just the tap
  -- path) for any future page-change trigger too.

  -- v3 (2026-08-04-droidix-v3-header): session-clock tracking
  -- (state.sessionStart/status.sessionSec), status.stripText (the strip's
  -- old "RSSI xx   m:ss" line), and status.pageIdx/pageCount/posText (the
  -- strip's old "n / m" position line) are all REMOVED -- every one of them
  -- existed ONLY to feed status-strip content CP.drawStatusStrip's v3
  -- rewrite no longer draws (no position line, no RSSI/session line --
  -- "header too deep" was the user-reported driver). status.pageName itself
  -- is back (Task 2b, spec §5b -- set by paint(), not wakeup(), see above)
  -- -- REPLACES the retired tab rail (which used to show every page's title
  -- on its own, CP.drawTabRail, now deleted) as the "where am I" indicator.

  if state.pipe:busy() ~= st.sending then st.sending = state.pipe:busy(); dirty = true end

  if dirty then lcd.invalidate() end
end

-- Task 4 (grid-UI): content area under the status strip.
-- Protocol v2 (Task 2b, spec §5b): the bottom tab rail is GONE -- content
-- area is now the window minus the header ONLY (`- Theme.RAIL_H` dropped;
-- see theme.lua's own RAIL_H comment for why that constant stays defined,
-- legacy, rather than deleted). Deliberately NOT Comp.contentArea
-- (components.lua), which still subtracts the legacy Theme.TABBAR_H (see
-- that shared helper's own comment, and theme.lua's TABBAR_H comment) --
-- components.lua is out of this task's file scope for THAT generic helper,
-- so main.lua computes its own area locally instead of repointing it.
-- The status strip's own y within a window of height `h`: bottom edge when
-- Theme.STRIP_AT_BOTTOM (2026-08-05), otherwise the original top header.
-- Every other piece of strip geometry below derives from this one function,
-- so drawing and hit-testing can never disagree about where the strip is.
local function stripY(h)
  if Theme.STRIP_AT_BOTTOM then return h - Theme.STRIP_H end
  return 0
end

local function contentArea(w, h)
  local y = Theme.STRIP_AT_BOTTOM and 0 or Theme.STRIP_H
  return { x = 0, y = y, w = w, h = h - Theme.STRIP_H }
end

-- Adaptive grid spacing (widget-zone fix): a full-screen widget only gets
-- ~300px of window under ETHOS's chrome, which the 10x6 grid can't fit at
-- the roomy 16px GUTTER (needs 344px) — that made every widget collapse to
-- the status tile (user-reported). Chooser: keep the roomy gutter when it
-- yields at least MIN_CELL_H per row; otherwise drop to GUTTER_COMPACT.
-- Pure arithmetic, called from rebuildHitRegions (page-change-gated) and
-- the tileMode computation — never allocates.
-- Protocol v2 (Task 2b): content height drops the retired rail's RAIL_H
-- term too, same as contentArea above.
local function gridGapFor(h)
  local content = h - Theme.STRIP_H
  local cellH = (content - (Grid.ROWS + 1) * Theme.GUTTER) // Grid.ROWS
  if cellH >= Theme.MIN_CELL_H then return Theme.GUTTER end
  return Theme.GUTTER_COMPACT
end

-- fix-wave finding 3 (trivial): module-local reused rect table (the same
-- pattern components.lua's battGaugeRect already uses), mutated in place
-- rather than allocated fresh. gearBoxRect runs on EVERY paint() (unlike
-- rebuildHitRegions' own call site, which only runs on a page change), so a
-- fresh table literal here was a per-paint allocation. Safe because both
-- call sites (paint(), rebuildHitRegions) only read the returned rect's
-- fields synchronously before the next call could mutate it -- paint()
-- passes it straight into Comp.drawStatusStrip/Comp.drawGear (which read
-- x/y/w/h and return, never retaining the table), and rebuildHitRegions
-- copies gr.x/y/w/h into a brand-new per-region table immediately.
local gearBoxRectShared = { x = 0, y = 0, w = 0, h = 0 }

-- Task 4: the gear hotspot's box, flush to the status strip's right edge,
-- spanning the strip's full height. Shared by paint() (drawing) and
-- rebuildHitRegions (hit-testing) so the two always agree exactly -- same
-- "undrawn must never be tappable" discipline the old sliderFits() (removed
-- -- see below) used to enforce by hand; here it falls out of both call
-- sites sharing this one function.
-- v3 (2026-08-04-droidix-v3-header): box width CHANGED from the derived
-- GEAR_SIZE+2*ICON_PAD (40px) to the fixed TH.GEAR_SLOT_W mockup literal
-- (34px, tools/mockup.py's `gear_w = 34`) -- GEAR_SIZE (28) still centers
-- within it via CP.drawGear, just with 3px clearance each side instead of
-- ICON_PAD's 6px.
-- `h` (2026-08-05): the strip may sit at the bottom, so the gear box needs
-- the window height to place itself; callers that legitimately have no
-- height (none today) still get the top-edge box.
local function gearBoxRect(w, h)
  local box = Theme.GEAR_SLOT_W
  local r = gearBoxRectShared
  r.x, r.y, r.w, r.h = w - box, stripY(h or Theme.STRIP_H), box, Theme.STRIP_H
  return r
end

-- Task 5: icon mask pipeline. Icons are pre-generated white-on-transparent
-- RGBA PNGs (tools/gen-icons.py) at two native pixel sizes per name
-- (`<name>-32.png`/`<name>-48.png`) -- lcd.loadMask() never scales its
-- argument (components.lua's own header comment, VERIFIED against
-- docs/luadoc-26.1.0-rc6/namespacelcd.html), so the RIGHT pre-rendered size
-- variant has to be picked at load time (iconSizeFor/iconFilenameFor,
-- below) rather than loading one and stretching it.
--
-- state.iconCache is keyed by the exact filename (e.g. "speaker-32.png"),
-- not the base icon name -- the two sizes cache independently. A
-- pcall-guarded lcd.loadMask() failure (file missing, corrupt PNG, a host
-- surface that doesn't even define lcd.loadMask) caches `false`, distinct
-- from `nil` ("never attempted"), so a broken/missing icon is looked up
-- exactly once per filename for the life of this `state` table and never
-- retried on a later paint -- every caller that needs an icon goes through
-- this function rather than calling lcd.loadMask directly, so that
-- guarantee holds regardless of how many places end up drawing icons. This
-- is a deliberately PERMANENT cache (never cleared, including across page
-- changes): the two real call sites are the gear hotspot (paint(), every
-- frame -- pays only a table lookup after the first call) and per-button
-- icons (rebuildHitRegions, which itself only runs on a page change -- see
-- that function's own comment), so an icon that's never been needed yet
-- (a page not yet visited) is naturally deferred to whenever its page
-- first becomes active, without every icon in the whole command table
-- being attempted up front at create() time.
local function loadIcon(state, filename)
  local cached = state.iconCache[filename]
  if cached ~= nil then
    if cached == false then return nil end
    return cached
  end
  -- Emoji icons (2026-08-05) ship as full-COLOUR PNGs and load through
  -- lcd.loadBitmap; every other icon is a white-on-transparent mask tinted
  -- at draw time. The name prefix is the whole discriminator -- no second
  -- config field, and a cfg naming an emoji this build doesn't have simply
  -- fails the load and falls back to label-only, same as any missing mask.
  local loader = filename:sub(1, 6) == "emoji-" and lcd.loadBitmap or lcd.loadMask
  local ok, img = pcall(loader, BASE .. "icons/" .. filename)
  if ok and img then
    state.iconCache[filename] = img
    return img
  end
  state.iconCache[filename] = false
  return nil
end

-- True for an icon name whose asset is a colour bitmap rather than a mask
-- (see loadIcon above) -- the two take different CP.drawButton opts.
local function isEmojiIcon(name)
  return type(name) == "string" and name:sub(1, 6) == "emoji-"
end

-- Task 5: shrink-only icon size selection. Masks never scale (loadIcon's
-- comment above), so this picks WHICH pre-rendered size variant to load for
-- a given button rect rather than loading one size and stretching/shrinking
-- it (not possible for a mask anyway).
--
-- v3 (2026-08-04-droidix-v3-header): REWIRED onto the SAME rule
-- CP.drawButton itself now uses as its own opts.iconSize fallback
-- (components.lua's CP.iconSizeFor, theme.lua's TH.ICON_LARGE_MIN/
-- ICON_SIZE_LARGE) -- previously this computed a DIFFERENT threshold from
-- CP.drawButton's own (an ICON_PAD-derived interior margin, ~72px min
-- dimension) that happened to produce similar but not identical results.
-- `rect` here is the raw BUTTON rect (before CP.drawButton's own
-- BEZEL_INSET narrowing to the face), so it's converted to the same faceW/
-- faceH CP.drawButton itself passes before calling the shared rule --
-- otherwise this function and CP.drawButton's fallback could pick different
-- sizes for the same button, which is exactly the drift this rewiring
-- removes. (opts.iconSize passed in from rebuildHitRegions below still
-- ALWAYS wins inside CP.drawButton over its own fallback -- this function
-- only decides what value gets passed in the first place.)
--
-- Task 5 fix (review Critical): split out of what used to be a single
-- iconFilenameFor(base, rect) so the ACTUAL selected size is available to
-- the caller as a plain number, not just baked into the returned filename
-- string. rebuildHitRegions (below) stores it on the region as
-- `iconSize`, and paint() threads it through to CP.drawButton as
-- `opts.iconSize` -- components.lua's icon layout math (label offsets,
-- group-centering interplay, icon-only centering) now depends on knowing
-- the REAL drawn size, since it's usually 48px (this threshold is cleared
-- by essentially every default 2x2+ button), not th.ICON_SIZE's 32px
-- nominal; a bare filename string alone couldn't carry that back out
-- without CP.drawButton re-parsing it.
local function iconSizeFor(rect)
  local faceW = rect.w - 2 * Theme.BEZEL_INSET
  local faceH = rect.h - 2 * Theme.BEZEL_INSET
  return Comp.iconSizeFor(Theme, faceW, faceH)
end

local function iconFilenameFor(base, size)
  return base .. "-" .. size .. ".png"
end

-- Addendum 3 (custom image buttons, 2026-08-04-droidix-protocol-v2, Task 2):
-- state.imageCache keyed by filename (NOT by size variant, unlike
-- state.iconCache/loadIcon above) -- spec §1c: "drawBitmap fitted to the
-- button rect (platform scaling is aspect-preserving letterbox)", so ONE
-- loaded Bitmap serves every button that references the same filename
-- regardless of that button's own rect size, same pattern loadEmblem()
-- already uses for the fixed-size boot emblem. pcall'd (a real but failing
-- load -- missing file, corrupt PNG -- or a host surface that doesn't even
-- define lcd.loadBitmap) and negative-cached (`false`, distinct from `nil`
-- "never attempted") so a broken/missing image is looked up exactly once
-- per filename for the life of this `state` table -- CP.drawButton's own
-- caller (rebuildHitRegions, below) treats a nil result as "no image", which
-- falls back to the normal face rendering (lenient, per spec).
local function loadImage(state, filename)
  local cached = state.imageCache[filename]
  if cached ~= nil then
    if cached == false then return nil end
    return cached
  end
  if not lcd.loadBitmap then
    state.imageCache[filename] = false
    return nil
  end
  local ok, bmp = pcall(lcd.loadBitmap, BASE .. "images/" .. filename)
  if ok and bmp then
    state.imageCache[filename] = bmp
    return bmp
  end
  state.imageCache[filename] = false
  return nil
end

-- Task 5: boot-screen emblem (droidix-emblem.png, tools/gen-icons.py) --
-- full-color, so loaded via lcd.loadBitmap (which DOES scale, unlike
-- lcd.loadMask -- docs/research/ethos-image-ui.md sec1.1/1.2) rather than
-- through loadIcon/lcd.loadMask above. Guarded on lcd.loadBitmap existing
-- at all (not every host surface defines it -- e.g. this file's own host
-- test stub deliberately doesn't) as well as pcall-wrapped against a real
-- but failing load (missing file, bad PNG). Cached exactly like
-- state.iconCache's masks -- nil untried, false confirmed-unavailable/
-- failed (never retried on a later boot paint), else the loaded Bitmap
-- handle -- but kept as its own state field rather than folded into
-- state.iconCache since a Bitmap (loadBitmap) and a Mask (loadMask) are
-- different handle types drawn through different primitives (drawBitmap
-- vs drawMask); mixing them into one cache table would make "what kind of
-- handle is this" implicit in which function populated it.
local function loadEmblem(state)
  local cached = state.emblemBitmap
  if cached ~= nil then
    if cached == false then return nil end
    return cached
  end
  if not lcd.loadBitmap then
    state.emblemBitmap = false
    return nil
  end
  local ok, bmp = pcall(lcd.loadBitmap, BASE .. "icons/droidix-emblem.png")
  if ok and bmp then
    state.emblemBitmap = bmp
    return bmp
  end
  state.emblemBitmap = false
  return nil
end

-- fix-wave finding 1 (CRITICAL, HISTORICAL): a slider used to be a fixed
-- Theme.SLIDER_H + Theme.GUTTER tall, stacked unconditionally regardless of
-- how many the active page listed, and could overflow the content area's
-- actual height and hit-test PAST it into the tab bar's own footprint (see
-- git history / the plan's Task 4 block for the original writeup). Task 4
-- (grid-UI) removes that clamp instead of porting it: every button AND
-- every slider now gets its pixel rect from G.cellRect(cmd.at/w/h), which
-- is bounded by construction to the `area` it's handed (cellRect divides
-- `area.w`/`area.h` by the grid's fixed column/row count, so a cell can
-- never fall outside `area` no matter the window size), and G.validate
-- (resolveCommands, above) rejects any placement that doesn't fit the
-- logical 10x6 grid in the first place. There is no longer a run-time
-- "does this fit the pixels" check to keep in sync between rebuildHitRegions
-- and paint() -- both simply read the SAME region.rect this function builds.
-- Task 2 (arcade visual system): per-button face color. cmd.color (if
-- present -- ui/pages.lua's seeded starter set, or a user's hand-edited
-- cfg.commands) wins; commands.lua's M.define() already rejects anything
-- that isn't one of the five real face names, so by the time a command
-- reaches state.commandTable.list its .color is either nil or a valid
-- lookup key. An entry with no explicit color falls back to a fixed
-- per-KIND default. Resolved ONCE per region build (rebuildHitRegions,
-- below -- itself only runs on a page change, per its own comment), never
-- in paint()'s per-button draw loop.
local FACE_KIND_DEFAULT = {
  [commands.KIND.MOMENTARY]    = "steel",
  [commands.KIND.STATE]        = "blue",
  [commands.KIND.PROPORTIONAL] = "blue",
}
local function faceNameFor(cmd)
  return cmd.color or FACE_KIND_DEFAULT[cmd.kind] or "steel"
end

-- Protocol v2 (Task 2, Global Constraints): resolves CP.drawButton's
-- tri-state opts.latched AND its new opts.confirmed, together, for a given
-- command -- nil,false for a non-state-kind command (momentary/
-- proportional: always a plain, never-dimmed face, opts.confirmed unread in
-- that branch anyway). For a state-kind command:
--   - engaged (opts.latched) is simply state.stateEngaged[cmd.id] == true --
--     wakeup()'s ack-mask sync block already keeps this authoritative for
--     every feedbackBit-carrying command whenever a mask is available (see
--     that block's own comment); for every other command it's the pure
--     local optimistic flag endStateHold flips. This function is a PURE
--     read -- no mutation happens at paint time, only in wakeup().
--   - confirmed (opts.confirmed) is true unless this command BOTH carries a
--     feedbackBit AND a live mask is available AND its optimistic flip is
--     still awaiting that mask's confirmation (state.stateUnconfirmed) --
--     i.e. "buttons without feedbackBit are ALWAYS optimistic-unconfirmed
--     style when toggled ... feedbackBit buttons render confirmed style
--     from mask (and unconfirmed-optimistic while awaiting mask change)"
--     (Global Constraints, verbatim). Meaningless when not engaged (the
--     dim-face branch in CP.drawButton never reads opts.confirmed at all),
--     so this function still returns a real boolean rather than nil in that
--     case -- simpler for callers than a third nil/true/false axis.
local function stateRenderFor(state, cmd)
  if cmd.kind ~= commands.KIND.STATE then return nil, false end
  local engaged = state.stateEngaged[cmd.id] == true
  if not engaged then return false, false end
  local confirmed = cmd.feedbackBit ~= nil and state.status.stateFeedbackMask ~= nil
    and not state.stateUnconfirmed[cmd.id]
  return true, confirmed
end

local function rebuildHitRegions(state)
  local n = 0
  local regions = state.hitRegions
  for i = #regions, 1, -1 do regions[i] = nil end
  local m = 0
  local labelRegions = state.labelRegions
  for i = #labelRegions, 1, -1 do labelRegions[i] = nil end
  local page = state.router:activePage()
  -- Protocol v2 (Task 2, spec §5): the dedicated "sliders" page kind is
  -- retired -- every canonical page is plain "grid" now, and per-COMMAND
  -- kind (not per-page kind) decides how each entry renders/hit-tests
  -- (momentary/state -> a button region; proportional -> a slider region;
  -- label -> NO region at all, drawn separately -- see below).
  if page.kind == "grid" then
    local area = contentArea(state.win.w, state.win.h)
    for _, cmd in ipairs(Pages.buttonsFor(page.key, state.commandTable)) do
      local r = Grid.cellRect(area, cmd.at, cmd.w, cmd.h, gridGapFor(state.win.h))
      if cmd.kind == commands.KIND.LABEL then
        -- Addendum 2 (label marker elements): "no hit region (taps fall
        -- through as no-ops)" is IMPLEMENTED literally here -- a label
        -- never enters state.hitRegions (the array both paint()'s grid loop
        -- and event()'s Comp.hitTest walk) at all, only this separate
        -- draw-only list. Comp.hitTest can never match a rect it was never
        -- handed, so a tap over a label area returns false/unconsumed from
        -- event() (falls through every hitRegions branch, same as tapping
        -- empty hull) -- exactly "no hit region", not merely "a hit region
        -- that happens to do nothing."
        m = m + 1
        labelRegions[m] = { rect = r, cmd = cmd }
      else
        n = n + 1
        -- Task 5: icon lookup lives HERE, not in paint()'s per-button draw
        -- loop -- rebuildHitRegions only runs on a page change (paint()'s own
        -- hitRegionsKey guard), so an icon reference is computed (and, on a
        -- cache miss, loaded) at most once per page visit, never per paint.
        -- Task 5 fix (review Critical): iconSize is computed and stored
        -- ALONGSIDE iconMask (not just baked into the filename passed to
        -- loadIcon) so paint() can thread the REAL selected size through to
        -- CP.drawButton's opts.iconSize -- see iconSizeFor's own comment for
        -- why the layout math needs this as a plain number.
        local iconMask, iconBitmap, iconSize = nil, nil, nil
        if cmd.icon then
          iconSize = iconSizeFor(r)
          local img = loadIcon(state, iconFilenameFor(cmd.icon, iconSize))
          -- Same pre-load-once discipline either way; only which opt it
          -- travels in differs (colour bitmap vs tinted mask).
          if isEmojiIcon(cmd.icon) then iconBitmap = img else iconMask = img end
        end
        -- Addendum 3 (custom image buttons): same "resolved once per page
        -- visit" discipline as the icon lookup just above -- a
        -- non-string/missing cmd.image is simply "no image" (lenient,
        -- commands.lua never type-checks this field -- see its own
        -- comment), never a crash.
        local image = nil
        if type(cmd.image) == "string" and cmd.image ~= "" then
          image = loadImage(state, cmd.image)
        end
        local key = (cmd.kind == commands.KIND.PROPORTIONAL) and "slider" or "cmd"
        regions[n] = { x = r.x, y = r.y, w = r.w, h = r.h, rect = r, [key] = cmd,
                       iconMask = iconMask, iconBitmap = iconBitmap, iconSize = iconSize, image = image,
                       -- Task 2: resolved ONCE here, at region-build time --
                       -- see faceNameFor's own comment above. Computed for
                       -- slider entries too (harmless, cheap lookup) even
                       -- though CP.drawSliderTrack doesn't currently consume
                       -- it, for one uniform region shape rather than a
                       -- page-kind branch here.
                       faceName = faceNameFor(cmd) }
      end
    end
  end
  -- gear hotspot (status-strip right corner -- Task 4)
  local gr = gearBoxRect(state.win.w, state.win.h)
  n = n + 1
  regions[n] = { x = gr.x, y = gr.y, w = gr.w, h = gr.h, gear = true }

  -- Protocol v2 (Task 2b, spec §5b): page-name hotspot -- REPLACES the
  -- retired tab rail's per-tab hotspots entirely (there is no more "tap any
  -- tab to jump directly to it" -- tapping the header's page-name slot
  -- cycles forward instead, wrapping; see cyclePageNameTap's own comment).
  -- Computed via the SAME shared CP.pageNameRect geometry CP.drawStatusStrip
  -- itself uses to draw the name, against the SAME gear-narrowed header rect
  -- paint() hands CP.drawStatusStrip -- same "undrawn must never be
  -- tappable" discipline the gear hotspot above already follows (gearBoxRect
  -- itself is main.lua's own established example of this pattern).
  local headerRect = { x = 0, y = gr.y, w = state.win.w - gr.w, h = Theme.STRIP_H }
  local pnRect = Comp.pageNameRect(Theme, headerRect)
  n = n + 1
  regions[n] = { x = pnRect.x, y = pnRect.y, w = pnRect.w, h = pnRect.h, pageName = true }
end

local function paint(state)
  if not state.palette then state.palette = Theme.palette(lcd) end
  local pal = state.palette

  -- Track the real drawable window (see state.win comment). A size change
  -- invalidates the hit-region cache so touch targets follow the layout.
  if lcd.getWindowSize then
    local ww, wh = lcd.getWindowSize()
    if ww and wh and (ww ~= state.win.w or wh ~= state.win.h) then
      state.win.w, state.win.h = ww, wh
      state.hitRegionsKey = nil
    end
  end
  local W, H = state.win.w, state.win.h

  -- Resolution scaling (2026-08-05, hardware: Twin X Lite S): the theme's
  -- pixel constants are authored for the X20RS's 800x480; a smaller radio
  -- (or a smaller widget zone) gets the SAME layout proportionally
  -- shrunk. Applied here, at the top of every paint, because this is the
  -- one place that knows the real drawing surface -- and everything below
  -- (contentArea, gridGapFor, the tile threshold, rebuildHitRegions,
  -- components' own geometry) reads Theme constants AFTER this call, so
  -- drawing and hit-testing always agree on one scale. Theme.applyScale is
  -- idempotent and returns early when the scale hasn't changed, so a
  -- steady window costs one comparison per paint, and two instances at
  -- different sizes (a tile widget and the full-screen tool) each re-apply
  -- their own scale before drawing rather than inheriting the other's.
  Theme.applyScale(W, H)

  -- Button look from the config (2026-08-05). Validated against the theme's
  -- own list rather than trusted: an unknown/typo'd value leaves the
  -- theme's default in place instead of drawing nothing recognisable.
  -- Applied per paint alongside the scale for the same reason -- two
  -- instances (tool + widget) can hold different configs.
  local cfg = state.cfg
  local function pickEnum(value, allowed, apply)
    if type(value) ~= "string" then return end
    for _, name in ipairs(allowed) do
      if name == value then apply(value) return end
    end
  end
  if cfg then
    pickEnum(cfg.buttonStyle, Theme.BTN_STYLES, function(v) Theme.BTN_STYLE = v end)
    pickEnum(cfg.outlineWidth, Theme.OUTLINE_WIDTHS, function(v) Theme.OUTLINE_WIDTH_NAME = v end)
    pickEnum(cfg.outlineBg, Theme.OUTLINE_BGS, function(v) Theme.OUTLINE_BG = v end)
  end

  -- Task 5 fix (review Important 1): computed BEFORE the boot early-return
  -- below, not only in the post-boot branch. state.tileMode gates ALL of
  -- event()'s touch handling, including the boot-skip tap — computing it
  -- only after boot finished left it nil (falsy) for the entire ~1.6s boot
  -- dwell regardless of window size, so a tile-sized widget would happily
  -- consume (and act on) the boot-skip touch during that window, exactly
  -- the "no interactive regions" behavior tile mode is supposed to prevent.
  -- Threshold: Theme's own layout constants, not a hardcoded pixel count.
  -- fix-wave finding 1b (Important): re-derived from the grid's REAL
  -- minimum content height, not just RAIL_H/MIN_TOUCH. The prior formula
  -- (STRIP_H + RAIL_H + MIN_TOUCH + 2*GUTTER = 180px in the stock theme)
  -- sized the content area for a single touch-sized row plus outer gutter,
  -- but every grid/sliders page actually needs Grid.ROWS=6 rows worth of
  -- cells plus Grid.ROWS+1=7 gaps (ui/grid.lua's G.cellRect: a gap before
  -- row 1, between each pair of rows, and after row 6) -- between 180px and
  -- ~206px, G.cellRect's divided cellH went NEGATIVE (now clamped to >= 1,
  -- see grid.lua's own fix), and up to a taller-still window, cells were
  -- technically positive but far too small to be usable (icon masks drawing
  -- mostly outside a sliver of a rect). Theme.MIN_CELL_H (theme.lua, see its
  -- own comment for the "24" rationale) is the smallest per-cell height
  -- treated as usable. Widget-zone fix: the threshold derives from the
  -- COMPACT gutter (gridGapFor drops to it exactly when the roomy gutter
  -- can't deliver MIN_CELL_H), so tile mode engages only when even compact
  -- spacing can't fit the grid.
  -- Protocol v2 (Task 2b, spec §5b): the bottom tab rail (and its RAIL_H
  -- contribution to this threshold) is GONE -- content area is the window
  -- minus the header ONLY now (contentArea/gridGapFor above, both already
  -- updated). Stock theme: 34 + 7*6 + 6*24 = 220px (was 252px with RAIL_H
  -- folded in; 344px pre-adaptive-gutter; 274px pre-v3-header before that --
  -- README's tile-threshold prose (still documenting 252px and the deleted
  -- rail) is NOT updated by this task -- deferred to Task 4's docs pass,
  -- see this task's own report for the exact stale-prose locations).
  -- Two independent reasons to fall back to the status tile (2026-08-05,
  -- resolution scaling): the surface is too small for the UI to stay
  -- LEGIBLE (raw scale under Theme.SCALE_MIN -- below that the grid still
  -- fits arithmetically, at a font size nobody can read), or, even at the
  -- scale actually applied, the six grid rows plus compact gutters don't
  -- fit the height.
  state.tileMode = Theme.rawScale < Theme.SCALE_MIN
    or H < (Theme.STRIP_H
      + (Grid.ROWS + 1) * Theme.GUTTER_COMPACT + Grid.ROWS * Theme.MIN_CELL_H)

  if state.boot.state ~= "done" then
    lcd.color(pal.bg)
    lcd.drawFilledRectangle(0, 0, W, H)
    if state.tileMode then
      -- Minor: no room to read the wordmark or a segmented progress bar at
      -- tile size — the bg fill alone is enough to show the widget is
      -- alive; avoids the boot bar clipping/overlapping itself in a few
      -- tens of pixels.
      return
    end
    -- Task 5: full-color emblem above the wordmark, drawn via
    -- lcd.loadBitmap/drawBitmap (loadEmblem's own comment) at a FIXED
    -- theme-driven size -- unlike the wordmark/segment bar below (both
    -- already window-relative via W/H), the emblem asset is meant to read
    -- at one consistent physical size regardless of window, matching how a
    -- real brand mark would be treated. Both the bitmap-class existence
    -- check (lcd.loadBitmap/drawBitmap) and the load itself are guarded --
    -- see loadEmblem's comment for why a host surface (or a real but
    -- failing load) must never crash the boot screen.
    local emblem = loadEmblem(state)
    if emblem and lcd.drawBitmap then
      pcall(lcd.drawBitmap,
        W // 2 - Theme.BOOT_EMBLEM_SIZE // 2, H // 2 + Theme.BOOT_EMBLEM_DY,
        emblem, Theme.BOOT_EMBLEM_SIZE, Theme.BOOT_EMBLEM_SIZE)
    end

    lcd.color(pal.blue)
    lcd.font(FONT_XXL)
    lcd.drawText(W // 2, H // 2 + Theme.BOOT_TITLE_DY, "DROIDIX", CENTERED)

    -- Segmented boot progress bar: one block per App.BOOT_STATES entry
    -- EXCEPT "done" (its last entry). completed=pal.accent (boot.results[s]
    -- == true, already recorded), current=pal.cardPressed (s == the active
    -- boot.state, not yet resolved either way), failed=pal.crit
    -- (boot.results[s] == false, recorded), not-yet-reached=pal.card (unlit,
    -- same convention as an unlit CP.drawSegGauge segment). No table
    -- allocation: segX is a running number, not a fresh rect table per block.
    local results = state.boot.results
    local curState = state.boot.state
    local segCount = #App.BOOT_STATES - 1
    local totalW = segCount * Theme.BOOT_SEG_W + (segCount - 1) * Theme.BOOT_SEG_GAP
    local segX = W // 2 - totalW // 2
    local segY = H // 2 + Theme.BOOT_STATUS_DY
    for i = 1, segCount do
      local s = App.BOOT_STATES[i]
      local color = pal.card
      if results[s] == false then color = pal.crit
      elseif s == curState then color = pal.cardPressed
      elseif results[s] == true then color = pal.accent
      end
      lcd.color(color)
      lcd.drawFilledRectangle(segX, segY, Theme.BOOT_SEG_W, Theme.BOOT_SEG_H)
      segX = segX + Theme.BOOT_SEG_W + Theme.BOOT_SEG_GAP
    end
    return
  end

  lcd.color(pal.bg)
  lcd.drawFilledRectangle(0, 0, W, H)

  -- Protocol v2 (Task 2b review fix, Important 1): status.pageName is set
  -- HERE, every paint, directly from state.router:activePage().title --
  -- NOT cached/dirty-compared in wakeup() any more (that cache went stale
  -- for one tick on the page-name tap path specifically: event()'s
  -- cyclePageNameTap changes state.router.activeKey and invalidates
  -- synchronously, so the very next paint() ran BEFORE wakeup() ever got a
  -- chance to notice and refresh the cached title -- the grid already
  -- showed the new page's buttons while the header still read the old
  -- one). This is still a plain field read, not per-paint STRING work --
  -- `.title` is the ALREADY-uppercased effective title, precomputed once
  -- per page at resolve time (ui/pages.lua's PG.pagesFor/effectiveTitle,
  -- including any pageTitles override), so `state.router:activePage()`
  -- (itself just a hash lookup, app.lua's Router:activePage) plus a `.title`
  -- field access allocates nothing and does no string transform -- same
  -- "compute once, never per paint" discipline as every other cached
  -- display string in this file, just computed at a DIFFERENT time (page
  -- resolve, not per-tick) so there is no cache here left to go stale at
  -- all, on this path or any future page-change trigger.
  state.status.pageName = state.router:activePage().title

  -- Task 5: small-zone tile mode (state.tileMode computed above, BEFORE the
  -- boot branch — see that comment). Below this height there isn't room for
  -- a full strip + grid/sliders + a MIN_TOUCH-tall tab rail with GUTTER
  -- breathing room top and bottom -- draw ONLY the status strip, scaled to
  -- the whole window, and skip grid/tabs entirely. state.tileMode is
  -- consulted by event() above to refuse ALL touches while in this mode.
  if state.tileMode then
    -- Defensive: a widget's zone can be resized live in ETHOS's screen
    -- editor, so clear any hit regions/pressed state left over from a
    -- larger size. hitRegionsKey = nil forces a full rebuild on the next
    -- paint() that's NOT in tile mode, rather than trusting a stale "same
    -- page, no rebuild needed" cache match once the zone grows back.
    for i = #state.hitRegions, 1, -1 do state.hitRegions[i] = nil end
    state.hitRegionsKey = nil
    state.pressedId = nil
    -- Protocol v2 (Task 2 review fix, Critical): a state-kind hold in
    -- flight when tile mode ENGAGES must be force-released here, not left
    -- for a TOUCH_END that may never arrive -- event() refuses ALL events
    -- while state.tileMode (its own comment, below), so a shrink mid-hold
    -- would otherwise strand the band asserted on the wire indefinitely
    -- (wakeup() keeps ticking the pipeline regardless; only close()/
    -- destroy() would ever clear it). Classified as a HOLD release (no
    -- optimistic toggle) -- this is a forced cleanup triggered by the
    -- window shrinking, not a real tap, so it must not flip
    -- state.stateEngaged the way a genuine tap-classified TOUCH_END would
    -- (endStateHold's own comment: the optimistic flip is scoped to a tap
    -- release only).
    if state.stateHoldId then
      state.pipe:holdEnd()
      state.stateHoldId = nil
    end
    -- Tile mode used to stretch the strip over the whole zone and stop,
    -- which reads as "the widget is broken -- a banner and no buttons"
    -- (user-reported on hardware, 2026-08-05). Draw the strip at its own
    -- natural height and, when there's room beneath it, say WHY there are
    -- no buttons and name the measured zone -- a zone too short for the
    -- grid is a layout choice, not a fault, and the number is the one fact
    -- needed to fix it (or to report back if it looks wrong).
    local tileStripH = H < Theme.STRIP_H and H or Theme.STRIP_H
    Comp.drawStatusStrip(lcd, Theme, pal, { x = 0, y = 0, w = W, h = tileStripH }, state.status)
    local need = Theme.STRIP_H + (Grid.ROWS + 1) * Theme.GUTTER_COMPACT + Grid.ROWS * Theme.MIN_CELL_H
    if H >= tileStripH + Theme.TILE_HINT_MIN_H then
      lcd.color(pal.textDim)
      lcd.font(FONT_XS)
      local cy = tileStripH + (H - tileStripH) // 2
      lcd.drawText(W // 2, cy + Theme.TILE_HINT_DY, "Zone too short for buttons", CENTERED)
      lcd.drawText(W // 2, cy + Theme.TILE_HINT_DY + Theme.TILE_HINT_LINE_H,
        string.format("%dx%d - needs %d high", W, H, need), CENTERED)
    end
    return
  end

  -- Task 4: the gear hotspot reserves its own box (gearBoxRect) at the
  -- strip's right edge; the strip itself draws into the NARROWER remaining
  -- width so its own right-aligned content (DRIVE/SAFE chip, RSSI/session
  -- text -- Comp.drawStatusStrip, components.lua) shifts left to make room
  -- instead of overlapping the gear -- no components.lua edit needed since
  -- that helper already lays everything out relative to whatever `rect.w`
  -- it's handed.
  local gearRect = gearBoxRect(W, H)
  Comp.drawStatusStrip(lcd, Theme, pal,
    { x = 0, y = gearRect.y, w = W - gearRect.w, h = Theme.STRIP_H }, state.status)
  -- Task 5: gear hotspot icon, loaded/cached via loadIcon on EVERY paint
  -- (the gear draws every frame, unlike button icons which are only
  -- looked up on a page change -- see loadIcon's own comment on why that's
  -- still just a table lookup after the first call). A nil result (no
  -- gear-32.png, or a failed load) falls through to CP.drawGear's own
  -- primitive circle+teeth-dots fallback.
  --
  -- Task 5 fix (review Critical, deliberately NOT threading a real size
  -- through here): the always-32px gear mask against th.GEAR_SIZE=28's
  -- centering nominal is a fixed, KNOWN, small (4px) mismatch, unlike the
  -- button-icon bug this fix round addresses (which was a variable,
  -- unbounded label/icon OVERLAP that grew with icon size). Reviewer-
  -- confirmed as harmless "contained slack" -- CP.drawGear has no label to
  -- offset, only a self-centered icon, so the mismatch is a few px of
  -- off-center padding, never content colliding with other content.
  -- Threading a real size through would mean adding a new parameter to
  -- CP.drawGear's signature (components.lua + every caller, including
  -- test_components.lua's direct 5/6-arg calls) for a cosmetic-only fix --
  -- not a one-liner -- so left as-is per the reviewer's own stated
  -- allowance.
  local gearMask = loadIcon(state, "gear-32.png")
  Comp.drawGear(lcd, Theme, pal, gearRect, gearMask, state.settingsOpen)

  -- fix-wave finding 6 (trivial): the CAUTION "identity line" baseline must
  -- run the FULL status-strip width, including under the gear slot (the
  -- approved mockup, tools/mockup.py's draw_redesign, draws the baseline
  -- across the whole window width before the gear column gets erased to
  -- hull -- and that erasure stops short of the baseline's own bottom rows).
  -- Comp.drawStatusStrip above only ever sees the NARROWED rect (W minus the
  -- gear box), so its own baseline stops short of the gear column -- fill in
  -- that last segment here, geometry entirely theme-constant-driven
  -- (Theme.STRIP_BASELINE_H) against the already-computed, reused gearRect
  -- (gearBoxRect's own module-local, no new per-paint allocation).
  -- Same content-facing edge rule CP.drawStatusStrip uses for its own half
  -- of this line (see there): strip top when the strip is at the bottom.
  lcd.color(pal.accent)
  local baselineY = Theme.STRIP_AT_BOTTOM and gearRect.y
    or (Theme.STRIP_H - Theme.STRIP_BASELINE_H)
  lcd.drawFilledRectangle(gearRect.x, baselineY, gearRect.w, Theme.STRIP_BASELINE_H)

  -- Hit regions depend only on the active page (fix-wave finding 2b): they
  -- were being fully reallocated (~19 region tables) on EVERY paint(), which
  -- combined with the near-every-tick invalidate() this fix-wave also
  -- addresses, made rebuildHitRegions a hot-path allocator. Rebuild only
  -- when the active page actually changed (hitRegionsKey starts nil, so the
  -- first post-boot paint still counts as a change and rebuilds once). The
  -- gear/tab-rail regions rebuildHitRegions also produces don't themselves
  -- depend on the active page, but rebuilding them every page change (same
  -- as before Task 4) is harmless and keeps this a single cache key.
  if state.hitRegionsKey ~= state.router.activeKey then
    rebuildHitRegions(state)
    state.hitRegionsKey = state.router.activeKey
  end

  -- Task 4: the settings overlay owns the content area while open (form.*
  -- draws its own rows there -- see buildSettingsForm's comment) -- skip
  -- drawing the underlying router page's own grid/slider content so it
  -- doesn't show through/behind the native form. Status strip, gear, and
  -- tab rail chrome (below) keep drawing regardless.
  if not state.settingsOpen then
    local page = state.router:activePage()
    if page.kind == "grid" then
      -- Protocol v2 (Task 2, spec §5): per-COMMAND kind dispatch, not
      -- per-page -- a single page's region list can freely mix button and
      -- slider regions now ("kinds mix freely on any page"). Labels are
      -- drawn in their own separate pass below (state.labelRegions, never
      -- part of state.hitRegions at all -- see rebuildHitRegions).
      for _, region in ipairs(state.hitRegions) do
        if region.cmd then
          local engaged, confirmed = stateRenderFor(state, region.cmd)
          Comp.drawButton(lcd, Theme, pal, region.rect, {
            -- Task 2 (arcade visual system): label is pre-uppercased
            -- (region.cmd.eyebrow, create()'s precompute loop) and faceName
            -- is pre-resolved (region.faceName, rebuildHitRegions) --
            -- neither does any per-paint string/lookup work. latched is
            -- TRI-STATE (stateRenderFor above): nil for a non-state-kind
            -- command, not a boolean that would always dim it.
            label = region.cmd.eyebrow,
            faceName = region.faceName,
            pressed = state.pressedId == region.cmd.id,
            latched = engaged,
            -- Protocol v2 (Task 2): ack-vs-optimistic seat-line variant
            -- (Global Constraints) -- only meaningful when engaged==true,
            -- see stateRenderFor's own comment.
            confirmed = confirmed,
            sending = state.pressedId == region.cmd.id and state.pipe:busy(),
            iconMask = region.iconMask,  -- Task 5: pre-loaded by rebuildHitRegions, or nil
            iconBitmap = region.iconBitmap,  -- 2026-08-05: colour emoji bitmap, or nil
            iconSize = region.iconSize,  -- Task 5 fix (review Critical): the REAL selected size (32/48) or nil
            image = region.image,        -- Addendum 3: pre-loaded Bitmap or nil (rebuildHitRegions)
          })
        elseif region.slider then
          Comp.drawSliderTrack(lcd, Theme, pal, region.rect,
            { eyebrow = region.slider.eyebrow, percent = state["slider_" .. region.slider.id] or 0 })
        end
      end
      -- Addendum 2 (label marker elements): a separate pass, never mixed
      -- into the hitRegions loop above (labels are draw-only, see
      -- rebuildHitRegions' own comment).
      for _, lr in ipairs(state.labelRegions) do
        Comp.drawLabelMarker(lcd, Theme, pal, lr.rect,
          { label = lr.cmd.eyebrow, colorName = lr.cmd.color })
      end
    end
  end

  -- Protocol v2 (Task 2b, spec §5b): the bottom tab rail is RETIRED --
  -- Comp.drawTabRail no longer exists at all (components.lua's own comment
  -- at the deletion site) -- the header's own page-name slot
  -- (CP.drawStatusStrip, drawn above as part of the status strip itself)
  -- replaces it as the "where am I" indicator.

  if state.cfg.debugOverlay then
    lcd.color(pal.warn)
    lcd.font(FONT_S)
    -- Protocol v2 (Task 2): out.modeA/out.modeB are gone (CH9/CH10 freed --
    -- see this file's header comment) -- CMD/ARG only now.
    local dbgText = string.format("LAD %d  ALT %d  ARG %.0f%%",
      commands.sbusValue(out.cmd), commands.sbusValue(out.alt), out.arg)
    -- Protocol v2 (Task 2, spec §3/§4): active error labels also surface in
    -- the debug overlay (brief), same precomputed state.errorBitLabels
    -- lookup the "robotError" announce and the settings-overlay rows both
    -- use -- built here, not cached, since it only runs while debugOverlay
    -- is on (an already string.format-per-frame branch, same cost
    -- convention as the CMD/ARG line above it).
    if state.status.errorMask and state.status.errorMask ~= 0 then
      local names = {}
      for bit = 0, 15 do
        if (state.status.errorMask >> bit) & 1 == 1 then
          names[#names + 1] = state.errorBitLabels[bit]
        end
      end
      dbgText = dbgText .. "  ERR: " .. table.concat(names, ",")
    end
    -- Task 5: bitmap RAM readout, guarded on system.getMemoryUsage existing
    -- at all (Since 1.1.0 per the LuaDoc, but this file's own host test
    -- stub doesn't define it) and pcall-wrapped against any further runtime
    -- surprise. docs/research/ethos-image-ui.md sec1.5: a budget SEPARATE
    -- from general Lua RAM, watched by several surveyed real-world ETHOS
    -- Lua projects specifically because an icon/bitmap-heavy UI can exhaust
    -- it independently of the Lua heap.
    if system and system.getMemoryUsage then
      local ok, mem = pcall(system.getMemoryUsage)
      if ok and mem and mem.luaBitmapsRamAvailable then
        dbgText = dbgText .. string.format("  BMP %dKB", mem.luaBitmapsRamAvailable // 1024)
      end
    end
    -- Anchored off the window's bottom edge, but ABOVE the status strip
    -- when the strip lives down there (2026-08-05): before this the
    -- overlay drew straight over the page name and readouts, which made
    -- the one tool for watching live CMD/ARG values the hardest thing on
    -- screen to read.
    local dbgY = H + Theme.DEBUG_DY
    if Theme.STRIP_AT_BOTTOM then dbgY = dbgY - Theme.STRIP_H end
    lcd.drawText(Theme.DEBUG_X, dbgY, dbgText)
  end
end

-- cfg.bandOverrides[cmd.id], if present, overrides the band percent that
-- commands.bandPercent(cmd.slot) would otherwise compute — a field
-- recalibration escape hatch (config.lua's schema comment) with no consumer
-- until now. nil (the common case: no override configured) falls through to
-- the normal slot-computed band, unchanged from before.
local function bandFor(state, cmd)
  local override = state.cfg.bandOverrides[cmd.id]
  if override ~= nil then return override end
  return commands.bandPercent(cmd.slot)
end

-- Protocol v3: which bank this command's button lives in, as the ALT
-- channel value. Derived from the slot alone (1-15 -> bank 1, 16-30 -> 2,
-- 31-45 -> 3), so placing a button on any page/screen never changes what
-- the robot decodes -- exactly the point of banking the ladder.
local function altFor(state, cmd)
  return commands.altPercent(cmd.slot)
end

-- Protocol v2 (Task 2): handles MOMENTARY (fixed pulse) and PROPORTIONAL
-- (pulse carrying the slider's current ARG value) presses -- both fire
-- immediately and completely on a single TOUCH_START, unaffected by however
-- long the finger stays down. STATE-kind commands no longer go through this
-- function at all: their press path is the real press-duration hold
-- (startStateHold/endStateHold below, driven directly from event()'s
-- TOUCH_START/TOUCH_END), not a pipeline `press()` pulse.
local function pressCommand(state, cmd)
  if cmd.kind == commands.KIND.MOMENTARY then
    state.pipe:press(bandFor(state, cmd), 0, altFor(state, cmd))
  elseif cmd.kind == commands.KIND.PROPORTIONAL then
    state.pipe:press(bandFor(state, cmd), state["slider_" .. cmd.id] or 0, altFor(state, cmd))
  end
  pcall(system.playHaptic, ". ")
end

-- Protocol v2 (Task 2, spec §1, Global Constraints): TOUCH_START for a
-- state-kind command -- asserts its band continuously via the pipeline's
-- hold state machine (pipeline.lua, Task 1) rather than a fixed pulse. A
-- rejected holdStart (pipeline.lua's own contract: only when a hold is
-- ALREADY asserting or pending -- practically unreachable under this file's
-- single-touch event model, since a new TOUCH_START only ever fires after
-- the previous one's TOUCH_END has already called endStateHold, but the
-- pipeline's own contract allows for it and the caller must honor it) gives
-- the caller-owned reject haptic (pipeline.lua: "the caller gives reject
-- haptic on a false return") and starts no hold at all -- state.stateHoldId
-- stays nil, so the eventual TOUCH_END's endStateHold is a harmless no-op
-- for this press.
local function startStateHold(state, cmd)
  local accepted = state.pipe:holdStart(bandFor(state, cmd), altFor(state, cmd))
  if accepted then
    state.stateHoldId = cmd.id
    state.stateHoldStartMs = nowMs()
  else
    pcall(system.playHaptic, HAPTIC_REJECT)
  end
end

-- Protocol v2 (Task 2, spec §1, Global Constraints): TOUCH_END for whatever
-- state-kind command is currently holding (if any -- state.stateHoldId is
-- nil, a harmless no-op, whenever the matching TOUCH_START's holdStart was
-- itself rejected, or no state hold is in flight at all). Always ends the
-- WIRE assertion first (pipe:holdEnd()), THEN classifies the just-ended
-- press purely for the RADIO's own optimistic display (Global Constraints:
-- "local flip on tap-classified press: release before HOLD_CLASSIFY_MS"). A
-- hold-classified release (>= HOLD_CLASSIFY_MS) deliberately does NOT touch
-- state.stateEngaged/stateUnconfirmed at all -- the optimistic flip is
-- scoped to a TAP release only (Global Constraints' own exact wording); the
-- robot's own "held active until release" semantics for a real hold aren't
-- separately modeled in local display, since the radio has no way to know
-- when the robot's OWN threshold fires without an ack (a feedbackBit
-- command's seat line simply catches up once its mask changes; a
-- no-feedbackBit command has no substitute signal at all for a hold, so it
-- intentionally shows nothing changing until/unless a later TAP flips it).
--
-- Fix-wave finding 1 (Important): pipe:holdEnd() no longer just deasserts a
-- LIVE hold -- if the hold was still merely PENDING (a prior pulse hadn't
-- finished when TOUCH_END arrived), it now enqueues a normal short pulse of
-- that band instead of silently dropping the request (pipeline.lua's own
-- comment: PULSE_MS is comfortably sub-threshold, so the robot classifies it
-- as a tap same as a live hold released quickly). This is exactly the
-- heldMs < HOLD_CLASSIFY_MS case below by construction -- a hold can only
-- still be PENDING at TOUCH_END if the blocking pulse ahead of it hasn't
-- finished (at most PULSE_MS + IDLE_GAP_MS, well under HOLD_CLASSIFY_MS) --
-- so the optimistic flip below was already firing for this case before this
-- fix; what changed is that it's now TRUTHFUL, because the wire assertion
-- pipe:holdEnd() just queued will actually reach the robot.
local function endStateHold(state)
  local id = state.stateHoldId
  if not id then return end
  state.pipe:holdEnd()
  local heldMs = nowMs() - state.stateHoldStartMs
  state.stateHoldId = nil
  if heldMs < HOLD_CLASSIFY_MS then
    state.stateEngaged[id] = not (state.stateEngaged[id] == true)
    state.stateUnconfirmed[id] = true
    state.stateUnconfirmedSince[id] = nowMs()  -- fix-wave finding 2: starts the STATE_ACK_TIMEOUT_MS clock
  end
end

-- releaseStuckHold(state) -- ends a state hold the platform never told us
-- about. Classified as a HOLD, never a tap: it does NOT flip
-- state.stateEngaged, because the user's intent (how long they actually
-- held) is exactly what went missing. Clearing the wire is the part that
-- matters; the display follows the robot's ack, as it does for any hold.
function releaseStuckHold(state)
  if not state.stateHoldId then return end
  state.pipe:holdEnd()
  state.stateHoldId = nil
  if state.pressedId then state.pressedId = nil end
  lcd.invalidate()
end

local function event(state, category, value, x, y)
  -- Any touch activity at all refreshes the hold watchdog's clock (see
  -- HOLD_TOUCH_SILENCE_MS): TOUCH_MOVE from a resting finger is what keeps a
  -- genuine hold alive once TOUCH_LONG has fired and ETHOS has otherwise
  -- gone quiet about this touch.
  if category == EVT_TOUCH then state.lastTouchMs = nowMs() end
  -- Task 5: small-zone tile mode (see paint()) has NO interactive regions at
  -- all -- paint() draws only the status strip and never rebuilds
  -- hitRegions while in this mode. Return false, UNCONSUMED, so ETHOS's own
  -- Home-screen handling for the widget's zone (drag/resize, opening the
  -- widget's own config page, etc. -- see registerWidget's configure() at
  -- the bottom of this file) keeps working instead of every touch silently
  -- vanishing into a hit-test that could never match anything at this size
  -- anyway. state.tileMode is set on every paint() and is nil (falsy) until
  -- the first one runs, which always happens before any touch is possible.
  --
  -- Protocol v2 (Task 2 review fix, Critical, belt-and-braces): paint()'s
  -- own tile-entry branch already force-releases any state-kind hold the
  -- MOMENT tile mode engages (its own comment) -- state.stateHoldId should
  -- therefore already be nil by the time any TOUCH_END reaches here. This
  -- is a second, independent guard against the same stuck-band failure
  -- (either one alone already closes it) in case a TOUCH_END ever arrives
  -- before paint() has run again since the shrink: a live hold's own
  -- release is honored even while tileMode otherwise refuses everything
  -- else, using the real endStateHold (defined below) so this is exactly
  -- the same tap/hold classification a normal release would get.
  if state.tileMode then
    if category == EVT_TOUCH and value == TOUCH_END and state.stateHoldId then
      state.pressedId = nil
      endStateHold(state)
      lcd.invalidate()
      return true
    end
    return false
  end

  -- Task 4: EVT_CLOSE interception while the settings overlay is open (the
  -- DSMTools pattern -- docs/research/ethos-image-ui.md §3.3, category
  -- VERIFIED real via docs/luadoc-26.1.0-rc6/namespacebase.html: "Close
  -- Event Category"). Consuming it here (return true) is what stops a
  -- short EXIT-key press from closing the WHOLE tool while the user only
  -- meant to back out of the settings overlay -- same close routine as the
  -- form's own "Close" button (buildSettingsForm). Guarded on
  -- state.settingsOpen so a plain EXIT elsewhere in the tool is left
  -- unconsumed (falls through, `return false` at the bottom) exactly as
  -- before this task.
  if state.settingsOpen and category == EVT_CLOSE then
    closeSettings(state)
    return true
  end

  -- Touch constants VERIFIED against the shipped 1.6.6 X20RS-EU simulator
  -- firmware's string table and the official LuaDoc: EVT_TOUCH, TOUCH_START,
  -- TOUCH_END (and TOUCH_MOVE, unused here) all exist exactly as named below.
  if state.boot.state ~= "done" then
    -- Only a touch-down should skip the boot animation (fix-wave finding 5).
    -- The previous version consumed EVERY event category during boot
    -- (returning true unconditionally), which would also swallow a
    -- non-touch category — e.g. a hardware EXIT key — during the boot
    -- dwell, silently preventing the tool from being closed while it's
    -- still booting. Any other category/value now falls through to `return
    -- false`, un-consumed, exactly as it would post-boot.
    if category == EVT_TOUCH and value == TOUCH_START then
      state.boot:skip()
      state.bus:emit("bootDone")  -- tap-skip must announce the same as natural completion (main.lua wakeup())
      lcd.invalidate()
      return true
    end
    return false
  end
  if category == EVT_TOUCH and value == TOUCH_START then
    local region = Comp.hitTest(state.hitRegions, x, y)
    if region then
      if region.gear then
        -- Task 4: gear hotspot toggles the settings overlay -- open when
        -- closed, close when already open (a second tap is a natural,
        -- if unrequired-by-spec, way back out alongside the form's own
        -- Close button and EVT_CLOSE above).
        if state.settingsOpen then closeSettings(state) else openSettings(state) end
      elseif state.settingsOpen then
        -- Task 4: the native form owns the screen while settings is open
        -- (paint() skips drawing the underlying page's own content) --
        -- ignore taps on any OTHER region (pageName/cmd/slider) until the
        -- user explicitly closes it (gear again, the form's Close button, or
        -- EVT_CLOSE above). See buildSettingsForm's own comment for the
        -- still-open VERIFY on whether these coordinates would even reach
        -- us at all once a real native form is compositing on top.
      elseif region.pageName then
        -- Protocol v2 (Task 2b, spec §5b): REPLACES the retired tab rail's
        -- region.tab handling (direct-jump-to-any-page) -- tapping the
        -- header's page-name slot instead cycles forward to the next page
        -- (cyclePageNameTap's own comment covers the wrap/no-op-on-
        -- single-page semantics). pressedId is deliberately left untouched
        -- here (this hotspot has no "pressed" visual of its own to clear,
        -- unlike the old per-tab regions which could sit where a button's
        -- pressedId might otherwise linger).
        cyclePageNameTap(state)
      elseif region.cmd then
        state.pressedId = region.cmd.id
        -- Protocol v2 (Task 2, spec §1): a state-kind command's press is
        -- the real press-duration hold (TOUCH_START asserts continuously
        -- until this same touch's TOUCH_END, below) -- everything else
        -- (momentary/proportional) still fires immediately and completely
        -- on this single TOUCH_START via the plain pipeline pulse path.
        if region.cmd.kind == commands.KIND.STATE then
          startStateHold(state, region.cmd)
        else
          pressCommand(state, region.cmd)
        end
      elseif region.slider then
        -- Tap position sets the value (0–100% across the track) and sends
        -- the proportional command with that value as ARG.
        local pct = math.floor((x - region.x) * 100 / region.w + 0.5)
        pct = math.max(0, math.min(100, pct))
        state["slider_" .. region.slider.id] = pct
        pressCommand(state, region.slider)
      end
      lcd.invalidate()
      return true
    end
  elseif category == EVT_TOUCH and value == TOUCH_END then
    if state.pressedId then state.pressedId = nil; lcd.invalidate() end
    -- Protocol v2 (Task 2): ends whatever state-kind hold is currently in
    -- flight (a harmless no-op, per its own comment, if none is -- e.g. this
    -- TOUCH_END belongs to a momentary/proportional/slider press, or a
    -- state hold whose own TOUCH_START was rejected). Not gated on
    -- state.pressedId above -- the two are independently tracked (see
    -- state.stateHoldId's own create() comment) -- always attempted so a
    -- live hold can never survive past its own release.
    endStateHold(state)
    return true
  end
  return false
end

-- registerSystemTool's `close` (fix-wave finding 1 — CRITICAL): documented
-- optional field (docs/luadoc-26.1.0-rc6/namespacesystem.html: "handler
-- called on page closed"), previously unimplemented. Without it, closing the
-- tool mid-pulse left out.cmd/out.arg frozen at whatever band was last
-- asserted — since a killed/closed Lua source is exactly what the mixer
-- treats as "hold last value" until a fresh wakeup() runs, a robot rebooting
-- into that band would read it as an indefinitely-asserted command. Reset
-- the pipeline to idle
-- (which itself publishes cmd=0/arg=0 through the same setCmd/setArg the
-- tool's outputs are fed through — see pipeline.lua's P:reset()), and flush
-- any settings edit still sitting inside the 500ms debounce window so it
-- isn't lost. Takes `state` — the table create() returned — matching how
-- ETHOS passes it to wakeup()/paint()/event().
--
-- Task 5 fix (review Critical): also registered VERBATIM as registerWidget's
-- `destroy` handler below (widget deletion — and expected on model switch —
-- VERIFY; not just the tool's page-closed) — same failure mode, same fix. A
-- full-mode widget (large enough to escape tile mode) presses commands
-- through the exact same shared `out` table and pipeline as the tool, so
-- deleting it (and expected on model switch — VERIFY) mid-pulse would
-- freeze a live band exactly like an un-close()'d tool used to.
-- registerWidget has no `close` field of its own — `destroy` ("handler
-- called on widget deletion", VERIFIED
-- docs/luadoc-26.1.0-rc6/namespacesystem.html) is the nearest equivalent
-- ETHOS offers, and this function's behavior (idle the pipeline, flush any
-- pending debounced edit) is exactly what's wanted there too, so one
-- function serves both registrations rather than two copies to keep in
-- sync.
local function close(state)
  state.pipe:reset()
  -- Protocol v2 (Task 2): hygiene clear -- pipe:reset() already clears any
  -- in-flight/pending hold on the PIPELINE side (pipeline.lua's own
  -- comment), this just keeps state.stateHoldId from lingering non-nil on a
  -- `state` table that (in practice) is about to be discarded anyway.
  state.stateHoldId = nil
  if state.cfgDirty then flushCfg(state) end
end

-- Task 5: registerWidget's configure() runs when the user opens THIS
-- widget's own per-instance configuration page from ETHOS's screen editor
-- -- a completely different, ETHOS-owned form/page from Droidix's in-app
-- settings overlay (buildSettingsForm() above), which only exists inside the
-- tool/widget's own paint()/event() UI once it's open and large enough to
-- show it (never true here: configure() runs on ETHOS's own page, not
-- through this file's paint()/event() at all). Kept to a single static
-- note -- VERIFIED form.addStaticText(line, rect, text) signature via
-- docs/luadoc-26.1.0-rc6/namespaceform.html's worked example
-- (form.addStaticText(line, nil, "Static Text")) -- so ETHOS's widget
-- config page stays harmless: no real fields on it to fall out of sync
-- with state.cfg, no read/write handlers to maintain, just a pointer to
-- where the actual settings live. Takes the widget's own `state` (unused)
-- for signature symmetry with the other lifecycle functions ETHOS calls the
-- same way -- see registerWidget's params comment on the registration call
-- below.
local function configure(state)
  local line = form.addLine("Droidix")
  form.addStaticText(line, nil,
    -- Task 4: settings is no longer a "tab" -- it's opened from the gear
    -- icon in the status strip.
    "Configure Droidix from its own Settings (open the Droidix tool or widget and tap the gear icon).")
end

local function registerOutputSource(name, key, field)
  system.registerSource({
    key = key,
    name = name,
    wakeup = function(source)
      -- `out` is percent; source:value() wants raw -1024..1024 units,
      -- chosen so the radio's own units->SBUS truncation lands exactly on
      -- the protocol word (see commands.sourceUnits/unitsFor). The debug
      -- overlay and every other consumer keep reading `out` in percent --
      -- this boundary is the only place the conversion happens.
      source:value(commands.sourceUnits(out[field]))
    end,
    -- Defense-in-depth alongside the tool-level close() handler above: if
    -- ETHOS ever tears this source down independently of the owning system
    -- tool (an ordering we haven't observed but haven't ruled out either),
    -- `done` still zeroes its published field so a torn-down source can't
    -- be left holding a stale live band forever. Field name/shape verified
    -- against docs/luadoc-26.1.0-rc6/namespacesystem.html's registerSource
    -- params: "done (function, optional): handler called on source stop".
    done = function(source)
      -- Protocol v3: the LADDER's safe value is RELEASED, not 0 -- centre
      -- sits between rungs 8 and 9 and means nothing to the robot, but
      -- RELEASED says "nothing pressed" explicitly.
      out[field] = (field == "cmd") and commands.RELEASED_PERCENT or out[field]
      if field == "arg" then out[field] = 0 end
    end,
  })
end

local function init()
  system.registerSystemTool({
    name = "Droidix",
    -- VERIFIED (LuaDoc namespacesystem.html + 1.6.6 firmware error strings:
    -- "Lua::registerSystemTool(): missing icon"): icon is a REQUIRED field,
    -- unlike registerWidget/registerSource/registerTask. Loaded here from a
    -- placeholder mask (scripts/droidix/icons/droidix.png) since Phase 1 has
    -- no real branded artwork yet — replace with final art in a later task.
    icon = lcd.loadMask(BASE .. "icons/droidix.png"),
    create = create,
    wakeup = wakeup,
    paint = paint,
    event = event,
    close = close,
  })
  -- Protocol v2 (spec §2, Task 2): DroidixModeA/DroidixModeB are REMOVED --
  -- CH9/CH10 are freed (commands.lua's own geometry-v2 comment); only
  -- CMD/ARG remain (2 registered sources total, per the brief). README
  -- migration note (delete the two mixes/sources on an existing install) is
  -- Task 4's job.
  registerOutputSource("DroidixCmd",   "drxcmd", "cmd")
  registerOutputSource("DroidixArg",   "drxarg", "arg")
  registerOutputSource("DroidixAlt",   "drxalt", "alt")

  -- Task 5: model-screen widget container. Shares create/wakeup/paint/event
  -- with the system tool VERBATIM -- module-level `out` is intentionally
  -- shared between the two containers (see this file's header comment)
  -- while each still gets its own independent `state`, since ETHOS calls
  -- each registration's own create() separately. VERIFIED against
  -- docs/luadoc-26.1.0-rc6/namespacesystem.html's registerWidget params:
  -- key (string, 7 chars max -- "droidix" is exactly 7), name (string or
  -- function), create/destroy/configure/build/wakeup/event/paint/menu/
  -- read/write (all function, optional except paint), persistent (boolean,
  -- optional), title (boolean, optional, "title forced ON / OFF"). No
  -- `icon` field exists here (unlike registerSystemTool, where it's
  -- required) and no `close` field either -- widgets get `destroy` instead
  -- (documented, VERIFIED docs/luadoc-26.1.0-rc6/namespacesystem.html: only
  -- "handler called on widget deletion" -- and expected on model switch
  -- too, VERIFY, since that specific case isn't itself in the LuaDoc text).
  -- A materially rarer and different event than a tool page closing, but the
  -- same safety concern applies -- see close()'s comment above (review
  -- Critical): `destroy = close` reuses that exact handler so a full-mode
  -- widget can't leave out.cmd/out.arg frozen at a live band if it's
  -- deleted (or, expectedly, on a model switch -- VERIFY) mid-pulse).
  -- title=false suppresses ETHOS's own title bar since
  -- the status strip drawn by paint() already serves as the title.
  system.registerWidget({
    key = "droidix",
    name = "Droidix",
    create = create,
    wakeup = wakeup,
    paint = paint,
    event = event,
    configure = configure,
    destroy = close,
    title = false,
  })
end

return { init = init }
