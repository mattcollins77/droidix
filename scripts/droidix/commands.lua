-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix commands: band math + command table. Pure Lua, no ETHOS globals.
-- Min ETHOS: 26.1.0 (module itself is host-runnable).
local M = {}

M.SBUS_CENTER = 992
M.SBUS_PER_PERCENT = 8.195   -- nominal FrSky mapping; verify on channel monitor

-- ---------------------------------------------------------------------
-- Protocol v3 (2026-08-06): ladder + bank
-- ---------------------------------------------------------------------
-- Replaces the v2 64-slot band table. Two channels carry a button press:
--
--   LADDER (CH7 by default) -- one of 15 discrete values, or RELEASED
--   ALT    (CH16 by default) -- which bank of 15 those values refer to
--
-- 3 banks x 15 slots = 45 buttons. The receiving firmware matches the
-- ladder value against its own table and reads the bank off a couple of
-- thresholds, so the values below are NOT ours to nudge: they are the
-- robot's decode table, quoted exactly. Everything here is raw SBUS; the
-- radio's own code works in percentages, so percentFor() converts (exactly
-- -- every value below round-trips to itself through this mapping), and
-- main.lua rescales percent to raw ETHOS source units at the publish
-- boundary (sourceUnits() below).
M.SLOTS_PER_BANK = 15
M.BANKS = 3
M.MAX_SLOTS = M.SLOTS_PER_BANK * M.BANKS   -- 45 buttons, numbered 1..45

-- The ladder, slot 1..15. Note 6/7/8 sit only 50-52 counts apart, which is
-- why nothing may smooth, ramp or interpolate this channel.
M.LADDER_SBUS = { 288, 376, 478, 580, 682, 784, 834, 886,
                  1090, 1192, 1294, 1396, 1498, 1600, 1702 }
-- Nothing pressed. Deliberately at the bottom of the range, not the centre.
M.RELEASED_SBUS = 172
-- Bank 1/2/3. 1050 (not 992) for bank 2: the firmware's boundary is 900,
-- and centre clears it by only 92 counts, where 1050 sits mid-window with
-- ~150 counts either side.
M.ALT_SBUS = { 172, 1050, 1811 }

--- M.percentFor(sbus) -> the source value that lands on this raw SBUS word.
function M.percentFor(sbus)
  return (sbus - M.SBUS_CENTER) / M.SBUS_PER_PERCENT
end

-- ETHOS reads a registered source's raw value in -1024..1024 units, not
-- percent: publishing percent unscaled reaches the channel at 100/1024 of
-- the intended deflection (confirmed on a receiver SBUS log -- rung 13's
-- 61.74% arrived as SBUS 1041 where 1498 was intended). The radio then
-- builds the SBUS word as trunc(992 + units x 1639/2048): the +-1024 unit
-- span mapped linearly onto the 172..1811 word span, truncated. That exact
-- factor -- 0.800293, NOT 0.8 -- is pinned down by the receiver log
-- itself; every observation fits it and nothing else does (61.74 units ->
-- 1041; 632.268 -> 1497, a hair under 1498; -770 -> 375; 761 -> 1601 where
-- a plain 0.8 predicts 1600). Each target word therefore owns a
-- 2048/1639-unit-wide window of unit values, and unitsFor() picks the
-- integer nearest that window's CENTRE, keeping every protocol word at
-- least a tenth of a word clear of both boundaries (the committed test
-- block asserts that margin value by value). Everything else in this
-- module stays in percent; main.lua applies this one conversion at the
-- publish boundary.
M.SBUS_PER_UNIT = 1639 / 2048

--- M.unitsFor(sbus) -> the integer source value whose channel output is
--- exactly this raw SBUS word: the integer nearest the centre of the
--- word's unit window (aiming at word + 0.5, where truncation is safest).
function M.unitsFor(sbus)
  local u = math.floor((sbus - M.SBUS_CENTER + 0.5) / M.SBUS_PER_UNIT + 0.5)
  if u > 1024 then u = 1024 elseif u < -1024 then u = -1024 end
  return u
end

--- M.sourceUnits(percent) -> the raw value to hand source:value().
function M.sourceUnits(percent)
  return M.unitsFor(M.sbusValue(percent))
end

M.RELEASED_PERCENT = M.percentFor(M.RELEASED_SBUS)

--- M.bankFor(button) -> 1..3, which bank a 1..45 button lives in.
function M.bankFor(button)
  return (button - 1) // M.SLOTS_PER_BANK + 1
end

--- M.slotInBank(button) -> 1..15, its rung on the ladder.
function M.slotInBank(button)
  return (button - 1) % M.SLOTS_PER_BANK + 1
end

local function checkButton(button)
  if type(button) ~= "number" or button < 1 or button > M.MAX_SLOTS or button % 1 ~= 0 then
    error("slot out of range 1.." .. M.MAX_SLOTS .. ": " .. tostring(button))
  end
end

--- M.ladderPercent(button) -> the LADDER value for this button.
function M.ladderPercent(button)
  checkButton(button)
  return M.percentFor(M.LADDER_SBUS[M.slotInBank(button)])
end

--- M.altPercent(button) -> the ALT (bank) value for this button.
function M.altPercent(button)
  checkButton(button)
  return M.percentFor(M.ALT_SBUS[M.bankFor(button)])
end

-- Kept under its v2 name so every caller that just wants "the wire value
-- for this button" keeps working; the bank now travels alongside it.
M.bandPercent = M.ladderPercent

-- Protocol v2: "latched" is retired from the live kind set -- it survives
-- ONLY as a migration input (config.lua's v5 migration converts an old
-- kind="latched" entry to "state" before it ever reaches M.define; see that
-- file's own migrateLatchedCommands comment). M.define below rejects a
-- FRESH "latched" kind with a distinct migrate-hint message (not the plain
-- "unknown kind" error), and separately rejects the old mode/modeValue/
-- toggleBit fields on ANY entry (Global Constraints: "NO mode/modeValue/
-- toggleBit anywhere post-migration").
-- Addendum 2 (2026-08-04-droidix-protocol-v2, Task 2): LABEL is a fourth,
-- non-interactive kind -- a pure visual marker occupying grid cells (spec
-- §1b). It carries no slot (no CMD band), no feedbackBit, no icon, no
-- image -- M.define below rejects all four on a label entry with clear,
-- dedicated messages. Its `label` text IS the marker's content (already a
-- required generic field, see the `d.label` check below) and its optional
-- `color` field (also a generic, already-validated field) tints the marker's
-- TEXT rather than selecting a face background (main.lua's CP.drawLabelMarker
-- consumes it that way; commands.lua doesn't need to know the difference).
M.KIND = { MOMENTARY = "momentary", STATE = "state", PROPORTIONAL = "proportional", LABEL = "label" }

-- feedbackBit: optional int 0..15, unique across the whole command table,
-- STATE-kind only (spec §3/§4). Bit N of the S.Port state-ack mask reports
-- this command's current on/off -- Task 2 wires the actual mask read; this
-- module only owns the schema-level validation (range, uniqueness, kind
-- restriction).
M.FEEDBACK_BIT_MAX = 15

-- Task 2 (arcade visual system, 2026-08-04-droidix-arcade): the five face
-- names a command's optional `color` field may name -- ui/theme.lua's
-- TH.palette() builds a precomputed { face, text, gloss, pressed, dim,
-- dimText } tone for each of these SAME five names (its FACE_DEFS table),
-- but this module intentionally does NOT require ui/theme.lua to check
-- against it directly: theme.lua needs a real lcdLike to build a palette
-- (TH.palette(lcdLike)), while commands.lua stays pure Lua/host-runnable
-- with no ETHOS globals at all (this file's own header comment) -- so the
-- five names are duplicated here, same convention (and same reasoning) as
-- ui/pages.lua's own KIND duplication just above M.KIND's definition in
-- that file. test_components.lua cross-checks this table against
-- TH.palette()'s actual face keys to prevent drift.
M.COLOR_NAMES = { orange = true, green = true, blue = true, red = true, steel = true }

-- Addendum 3 (custom image buttons): `image` (a filename string, e.g.
-- "logo.png", resolved under scripts/droidix/images/ by main.lua) gets NO
-- structural validation here -- deliberately as lenient as `icon` (which
-- this module has never type-checked either): a bad/missing filename is a
-- RUNTIME concern (main.lua's pcall'd lcd.loadBitmap, falling back to the
-- normal face rendering with a debug note), not a config-load-time error.
-- The one thing THIS module does enforce is the LABEL-kind exclusion above
-- (a label has no face to put an image on).

function M.sbusValue(percent)
  return math.floor(M.SBUS_CENTER + percent * M.SBUS_PER_PERCENT + 0.5)
end

function M.define(defs)
  local byId, bySlot, byFeedbackBit, list = {}, {}, {}, {}
  for i, d in ipairs(defs) do
    if type(d.id) ~= "string" or d.id == "" then error("command " .. i .. ": missing id") end
    if byId[d.id] then error("duplicate command id: " .. d.id) end
    if type(d.label) ~= "string" then error(d.id .. ": missing label") end
    if type(d.page) ~= "string" then error(d.id .. ": missing page") end
    -- Task 2: `color` is optional (nil = caller resolves a kind-based
    -- default, main.lua's faceNameFor) but when PRESENT must be one of the
    -- five real face names -- validated here alongside every other
    -- structural check, same fallback path (main.lua's resolveCommands
    -- catches this M.define() error and falls back to the built-in default
    -- command set in memory only, exactly like a duplicate slot or a
    -- missing mode).
    if d.color ~= nil and not M.COLOR_NAMES[d.color] then
      error(d.id .. ": invalid color '" .. tostring(d.color) .. "'")
    end
    -- Protocol v2: "latched" gets its own distinct message (a migrate hint,
    -- not "unknown kind" -- config.lua's v5 migration is what should have
    -- converted this entry before it ever reached here; a hand-edited or
    -- pre-v5 file that still names it fresh is what this catches). Checked
    -- before the mode/modeValue/toggleBit sweep below so a legacy latched
    -- entry (which naturally still carries those fields) reports the more
    -- specific, more actionable message first.
    if d.kind == "latched" then
      error(d.id .. ": kind 'latched' is no longer supported -- migrate to kind 'state' " ..
        "(config v5 auto-migrates old files; a hand-authored entry must be updated by hand)")
    end
    -- mode/modeValue/toggleBit are retired fields (Global Constraints: "NO
    -- mode/modeValue/toggleBit anywhere post-migration") -- rejected on ANY
    -- kind, not just state, with a message distinct from every other
    -- structural check so a stale hand-edited entry is easy to diagnose.
    if d.mode ~= nil or d.modeValue ~= nil or d.toggleBit ~= nil then
      error(d.id .. ": mode/modeValue/toggleBit are no longer supported fields " ..
        "(removed in protocol v2 -- state-kind commands use a plain slot, optionally with feedbackBit)")
    end
    if d.kind == M.KIND.MOMENTARY or d.kind == M.KIND.STATE or d.kind == M.KIND.PROPORTIONAL then
      if not d.slot then error(d.id .. ": " .. d.kind .. " requires a slot") end
      M.bandPercent(d.slot)  -- range check
      if bySlot[d.slot] then error("duplicate slot " .. d.slot .. ": " .. d.id) end
      bySlot[d.slot] = d
    elseif d.kind == M.KIND.LABEL then
      -- Addendum 2: non-interactive marker -- no CMD band, no ack bit, no
      -- artwork fields. Each gets its own dedicated message (brief:
      -- "clear messages") rather than falling through to a generic check.
      if d.slot ~= nil then error(d.id .. ": label kind does not support 'slot'") end
      if d.icon ~= nil then error(d.id .. ": label kind does not support 'icon'") end
      if d.image ~= nil then error(d.id .. ": label kind does not support 'image'") end
      -- feedbackBit is checked generically below (kind ~= STATE), whose
      -- existing message ("feedbackBit is only valid on kind 'state'")
      -- already reads clearly for a label entry too.
    else
      error(d.id .. ": unknown kind " .. tostring(d.kind))
    end
    -- feedbackBit: optional int 0..15, unique, STATE-kind only (spec §4).
    -- Validated AFTER the kind dispatch above so the kind restriction can
    -- report a clear "not state" message even for a structurally-fine
    -- momentary/proportional entry that mistakenly carries one.
    if d.feedbackBit ~= nil then
      if d.kind ~= M.KIND.STATE then
        error(d.id .. ": feedbackBit is only valid on kind 'state'")
      end
      if type(d.feedbackBit) ~= "number" or d.feedbackBit % 1 ~= 0
        or d.feedbackBit < 0 or d.feedbackBit > M.FEEDBACK_BIT_MAX then
        error(d.id .. ": feedbackBit out of range 0.." .. M.FEEDBACK_BIT_MAX .. ": " .. tostring(d.feedbackBit))
      end
      if byFeedbackBit[d.feedbackBit] then
        error("duplicate feedbackBit " .. d.feedbackBit .. ": " .. d.id)
      end
      byFeedbackBit[d.feedbackBit] = d
    end
    -- Shallow-copy each def rather than storing `d` itself: callers mutate
    -- runtime command objects after define() returns (main.lua adds a
    -- UI-only `eyebrow` field to every entry — see Task 3's precompute
    -- loop). For Task 4's per-model command sets, the input array IS
    -- state.cfg.commands, the user-editable list persisted verbatim to the
    -- model's cfg file — aliasing it into byId/list would leak that
    -- mutation straight back into the caller's array and, from there, into
    -- the next debounced save. Breaking the alias here (once, at the
    -- source) protects every current and future caller, not just this one.
    local copy = {}
    for k, v in pairs(d) do copy[k] = v end
    byId[d.id] = copy
    list[i] = copy
  end
  return { byId = byId, list = list }
end

return M
