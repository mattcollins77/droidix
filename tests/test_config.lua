-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Task 2 (protocol v2): scripts/droidix/ui/?.lua joins the path -- the
-- page-key-remap collision tests below `require "grid"` to cross-check
-- config.lua's own self-contained pageCollides scan against the real
-- ui/grid.lua engine (same pattern test_pages.lua/test_main_load.lua use).
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local C = require "config"
-- Read independently (same pattern test_main_load.lua/test_pages.lua use)
-- purely to prove the v5 migration's OUTPUT actually satisfies the REAL
-- commands.lua M.define() -- not just that this file's own migration logic
-- looks right in isolation (post-Task-1 review Critical: it didn't).
local Commands = require "commands"

-- Defaults shape
local d = C.defaults()
t.eq(d.version, C.VERSION, "version stamped")
t.eq(d.channels.cmd, 7, "default CMD channel")
t.eq(d.channels.arg, 8, "default ARG channel")
-- Protocol v2 (spec §2, Task 2): CH9/CH10 (modeA/modeB) are freed -- no
-- longer part of the default channels schema at all.
t.ok(d.channels.modeA == nil, "channels.modeA no longer exists (CH9 freed)")
t.ok(d.channels.modeB == nil, "channels.modeB no longer exists (CH10 freed)")
t.near(d.batt.low, 11.1, 0.001, "default low threshold")
t.ok(type(d.stats) == "table" and next(d.stats) == nil, "stats reserved empty")
t.ok(type(d.scenes) == "table" and next(d.scenes) == nil, "scenes reserved empty")
-- Task 2 (2026-08-04-droidix-configurator): editable tab names.
t.ok(type(d.pageTitles) == "table" and next(d.pageTitles) == nil, "pageTitles empty by default (every page uses its built-in title)")

-- Task 4: config schema v3 — per-model command sets
-- Task 2 (grid-UI): bumped again to v4 -- grid placements (at/w/h) live on
-- command defs (ui/pages.lua), not in config.lua's own shape, so this is a
-- straight version-number bump like v1->v2 and v2->v3 before it.
-- Protocol v2 (2026-08-04-droidix-protocol-v2, Task 1): bumped again to v5
-- -- kind="latched" command entries migrate to "state" (mode/modeValue/
-- toggleBit dropped), a real value rewrite fillMissing() can't do alone.
t.eq(C.VERSION, 6, "config version bumped to 6 (protocol v3: ladder + bank, 45-slot ceiling)")
t.ok(type(d.commands) == "table" and next(d.commands) == nil,
  "commands empty by default (empty = 'use built-ins', seeded by main.resolveCommands)")

-- Round-trip serialization
local s = C.serialize(d)
t.ok(type(s) == "string" and #s > 0, "serializes to string")
local back, err = C.deserialize(s)
t.ok(back ~= nil, "deserializes: " .. tostring(err))
t.eq(back.channels.arg, 8, "nested value survives round-trip")
t.eq(back.debugOverlay, false, "boolean survives round-trip")

-- Deserialize rejects garbage and code
t.ok(C.deserialize("this is not lua ((") == nil, "garbage rejected")
t.ok(C.deserialize("os.exit()") == nil, "non-table rejected")
local evil = C.deserialize('{ x = (function() return 1 end)() }')
t.ok(evil == nil or type(evil) == "table", "sandboxed load never errors out")

-- Migration fills gaps, preserves user values
local old = { version = 0, channels = { cmd = 12 } }
local m = C.migrate(old)
t.eq(m.version, C.VERSION, "version bumped")
t.eq(m.channels.cmd, 12, "user value preserved")
t.eq(m.channels.arg, 8, "missing key filled from defaults")
t.eq(C.migrate(nil).channels.cmd, 7, "nil input returns defaults")

-- Safe IO with fake io
local files = {}
local fakeIo = {
  open = function(path, fmode)
    if fmode == "r" then
      if not files[path] then return nil, "not found" end
      local content = files[path]
      return { read = function(_, _) return content end, close = function() end }
    end
    return {
      buf = {},
      write = function(self, s) self.buf[#self.buf + 1] = s; files[path] = table.concat(self.buf) return self end,
      close = function() end,
    }
  end,
  rename = function(from, to) files[to] = files[from]; files[from] = nil; return true end,
}

local ok = C.save("/cfg/test.lua", d, fakeIo)
t.ok(ok, "save succeeds")
local loaded, wasBad = C.load("/cfg/test.lua", fakeIo)
t.eq(loaded.channels.cmd, 7, "load round-trips")
t.ok(not wasBad, "clean file not flagged")

files["/cfg/bad.lua"] = "{{{{ corrupt"
local fallback, bad = C.load("/cfg/bad.lua", fakeIo)
t.eq(fallback.channels.cmd, 7, "corrupt file falls back to defaults")
t.ok(bad, "corrupt file flagged")
t.ok(files["/cfg/bad.lua.bad"] ~= nil, "corrupt file preserved as .bad")
t.ok(files["/cfg/bad.lua"] == nil, "corrupt original renamed, not overwritten")

local missing, missingBad = C.load("/cfg/none.lua", fakeIo)
t.eq(missing.channels.cmd, 7, "missing file gives defaults")
t.ok(not missingBad, "missing file is not 'bad'")

-- Model key
t.eq(C.modelKey({ path = function() return "/models/My Droid.yml" end }),
     "_models_My_Droid_yml", "path-based key sanitized")
t.eq(C.modelKey({ name = function() return "R2 unit" end }),
     "R2_unit", "falls back to name")

-- Finding 1: .bad file preservation on repeated corruption
files["/cfg/repeat.lua"] = "bad1"
local f1, bad1 = C.load("/cfg/repeat.lua", fakeIo)
t.ok(bad1, "first corruption flagged")
t.ok(files["/cfg/repeat.lua.bad"] ~= nil and files["/cfg/repeat.lua.bad"] == "bad1", "first .bad preserved")
t.ok(files["/cfg/repeat.lua"] == nil, "first bad file renamed away")

-- Corrupt again (different content)
files["/cfg/repeat.lua"] = "bad2"
local f2, bad2 = C.load("/cfg/repeat.lua", fakeIo)
t.ok(bad2, "second corruption flagged")
t.ok(files["/cfg/repeat.lua.bad"] == "bad1", "original .bad NOT overwritten (evidence preserved)")
t.ok(files["/cfg/repeat.lua"] == "bad2", "second corruption not renamed (first .bad exists)")

-- Finding 2: Pathological config guards
t.ok(C.deserialize(string.rep("{", 1000)) == nil, "oversized config rejected")
t.ok(C.deserialize('{ f = function() end }') == nil, "function keyword rejected")
t.ok(C.deserialize('{ x = (function() while true do end end)() }') == nil, "infinite loop code rejected")

-- sources table (schema shape, version-agnostic — see C.VERSION assertion above)
local d2 = C.defaults()
t.eq(d2.version, C.VERSION, "defaults stamped with current version")
t.eq(d2.sources.batt1, "Voltage", "default batt1 source name")
t.eq(d2.sources.batt2, "Voltage2", "default batt2 source name")
t.eq(d2.sources.rssi, "RSSI", "default rssi source name")
t.eq(d2.sources.drive, "SB", "default drive source name")
-- Task 4 (grid-UI): switch-driven page cycling. "" (not nil) is the
-- explicit disabled sentinel -- see C.defaults()'s own comment for why nil
-- can't be used here (a nil-valued key is never stored in a Lua table, so
-- it would never survive fillMissing's pairs() walk onto an old file).
t.eq(d2.sources.pageSwitch, "", "default pageSwitch source name is the empty-string disabled sentinel")

-- Protocol v2 (spec §3/§3b, Task 2): stateFeedback/errorFlags source
-- pickers (same "" disabled sentinel), errorLabels map, statusItems list.
t.eq(d2.sources.stateFeedback, "", "default stateFeedback source name is the empty-string disabled sentinel")
t.eq(d2.sources.errorFlags, "", "default errorFlags source name is the empty-string disabled sentinel")
t.ok(type(d2.errorLabels) == "table" and next(d2.errorLabels) == nil, "errorLabels empty by default")
t.ok(type(d2.statusItems) == "table" and next(d2.statusItems) == nil, "statusItems empty by default")

-- v1 -> current: migration fills sources, preserves user values
-- (C.migrate() is a one-shot fill-to-current, not stepped, so a v1 table
-- lands on C.VERSION directly, same as v2 below.)
local v1 = { version = 1, channels = { cmd = 12 }, batt = { low = 11.4 } }
local m2 = C.migrate(v1)
t.eq(m2.version, C.VERSION, "migrated to current version")
t.eq(m2.sources.batt1, "Voltage", "migration fills sources")
t.eq(m2.channels.cmd, 12, "v1 user channel preserved")
t.near(m2.batt.low, 11.4, 0.001, "v1 user threshold preserved")

-- Task 4: v2 -> v3 migration: gains empty commands, keeps sources
local v2 = { version = 2, channels = { cmd = 15 }, sources = { batt1 = "Custom" } }
local m3 = C.migrate(v2)
t.eq(m3.version, C.VERSION, "v2 table migrated to current version")
t.ok(type(m3.commands) == "table" and next(m3.commands) == nil,
  "v2->v3 migration adds empty commands table")
t.eq(m3.sources.batt1, "Custom", "v2 user source preserved")
t.eq(m3.channels.cmd, 15, "v2 user channel preserved")
t.eq(m3.sources.pageSwitch, "", "v2->v4 migration fills pageSwitch with the disabled sentinel")

-- Task 2 (2026-08-04-droidix-configurator): pageTitles migration + round-trip.
-- An old on-disk file with no pageTitles key at all gets one filled in
-- (empty), same fillMissing() path as every other new key above -- no
-- version bump needed (C.defaults()'s own comment on why).
t.ok(type(m3.pageTitles) == "table" and next(m3.pageTitles) == nil,
  "v2->v4 migration fills pageTitles with an empty table")

-- A config that already carries a custom title survives migration/
-- round-trip (Task 2: also remapped onto the new page1/2/3 keys -- see the
-- dedicated pageTitles-remap block further down for that migration step's
-- own coverage; this block only proves the VALUE itself isn't lost/
-- overwritten by the older fillMissing-only-fills-missing-keys guarantee).
local withTitles = { version = 3, pageTitles = { sounds = "Show", moves = "GoGo" } }
local m4 = C.migrate(withTitles)
t.eq(m4.pageTitles.page1, "Show", "migration preserves an existing custom page title (remapped sounds -> page1)")
t.eq(m4.pageTitles.page2, "GoGo", "migration preserves a second existing custom page title (remapped moves -> page2)")
local s4 = C.serialize(m4)
local back4 = C.deserialize(s4)
t.eq(back4.pageTitles.page1, "Show", "custom page title survives serialize/deserialize round-trip")

-- ---- v5 migration: kind="latched" -> "state", mode/modeValue/toggleBit
-- dropped (protocol v2, Task 1) -----------------------------------------
-- An old (pre-v5) file with latched command entries, page-key remapping
-- deliberately NOT exercised here (that's Task 2's own separate migration
-- step -- this file's own C.VERSION comment).
do
  local oldLatched = {
    version = 4,
    commands = {
      { id = "mood1", label = "Happy", kind = "latched", mode = "A", modeValue = -75, page = "moods", at = 1, w = 2, h = 2 },
      { id = "mood2", label = "Sassy", kind = "latched", mode = "B", modeValue = 25, page = "moods", at = 3, w = 2, h = 2, toggleBit = 2 },
      { id = "snd1",  label = "Beep",  kind = "momentary", slot = 1, page = "sounds" },
    },
  }
  local migrated = C.migrate(oldLatched)
  t.eq(migrated.version, C.VERSION, "v4-with-latched migrated to current version")
  t.eq(migrated.commands[1].kind, "state", "migration converts kind='latched' to kind='state' (entry 1)")
  t.eq(migrated.commands[2].kind, "state", "migration converts kind='latched' to kind='state' (entry 2)")
  t.eq(migrated.commands[3].kind, "momentary", "migration leaves a non-latched entry's kind untouched")
  for i, cmd in ipairs(migrated.commands) do
    t.ok(cmd.mode == nil, "migrated command " .. i .. " carries no 'mode' field")
    t.ok(cmd.modeValue == nil, "migrated command " .. i .. " carries no 'modeValue' field")
    t.ok(cmd.toggleBit == nil, "migrated command " .. i .. " carries no 'toggleBit' field")
  end
  t.eq(migrated.commands[1].id, "mood1", "migration preserves entry identity/order (id)")
  t.eq(migrated.commands[1].label, "Happy", "migration preserves unrelated fields (label)")
  t.eq(migrated.commands[1].at, 1, "migration preserves unrelated fields (grid placement)")

  -- Task 2: page-key remap runs in the SAME migration chain -- moods ->
  -- page3, sounds -> page1 (non-colliding placements untouched: mood1/2 sit
  -- at=1/3 rows1-2, snd1 has no explicit at at all).
  t.eq(migrated.commands[1].page, "page3", "migration remaps 'moods' -> 'page3' (entry 1)")
  t.eq(migrated.commands[2].page, "page3", "migration remaps 'moods' -> 'page3' (entry 2)")
  t.eq(migrated.commands[3].page, "page1", "migration remaps 'sounds' -> 'page1' (entry 3)")

  -- CRITICAL FIX regression proof: a converted latched entry never carried
  -- a `slot` (it addressed a mode channel instead) -- commands.lua's
  -- M.define() now requires one on every state-kind entry. Migration must
  -- assign each converted entry a fresh, unique, in-range slot (the lowest
  -- free one, scanned against every entry's slot in the array) so the
  -- migrated array actually passes M.define() -- NOT just "looks converted"
  -- in isolation, which is exactly what the original (buggy) fix missed.
  t.ok(math.tointeger(migrated.commands[1].slot) ~= nil, "migrated mood1 was assigned a real integer slot")
  t.ok(math.tointeger(migrated.commands[2].slot) ~= nil, "migrated mood2 was assigned a real integer slot")
  t.ok(migrated.commands[1].slot >= 1 and migrated.commands[1].slot <= 64, "mood1's assigned slot is in range 1..64")
  t.ok(migrated.commands[2].slot >= 1 and migrated.commands[2].slot <= 64, "mood2's assigned slot is in range 1..64")
  t.ok(migrated.commands[1].slot ~= migrated.commands[2].slot, "mood1 and mood2 get DIFFERENT assigned slots")
  t.ok(migrated.commands[1].slot ~= migrated.commands[3].slot, "an assigned slot never collides with an existing entry's own slot (snd1=1)")
  t.eq(migrated.commands[1].slot, 2, "lowest-free-slot assignment is deterministic: snd1 already claims 1, so mood1 (array order 1st) gets 2")
  t.eq(migrated.commands[2].slot, 3, "mood2 (array order 2nd) gets the NEXT lowest free slot (3)")

  -- The whole migrated array actually passes the REAL M.define() -- this
  -- is the exact chain resolveCommands runs in ONE pcall; before the fix,
  -- this raised "mood1: state requires a slot" and discarded every entry.
  local defineOk, defineErrOrTbl = pcall(Commands.define, migrated.commands)
  t.ok(defineOk, "migrated commands array passes the real commands.define(): " .. tostring(defineErrOrTbl))
  if defineOk then
    t.eq(defineErrOrTbl.byId.mood1.kind, "state", "define() accepts the migrated mood1 as kind=state")
    t.eq(defineErrOrTbl.byId.snd1.slot, 1, "define() leaves the pre-existing momentary entry's own slot untouched")
  end

  -- The migrated commands array survives a real serialize/deserialize
  -- round-trip with the stripped fields gone for good, not just absent
  -- in-memory.
  local roundTripped = C.deserialize(C.serialize(migrated))
  for i, cmd in ipairs(roundTripped.commands) do
    t.ok(cmd.mode == nil, "round-tripped command " .. i .. " still carries no 'mode' field")
    t.ok(cmd.modeValue == nil, "round-tripped command " .. i .. " still carries no 'modeValue' field")
  end
end

-- A config already on kind="state" (nothing to migrate) survives untouched.
do
  local alreadyState = {
    version = 5,
    commands = { { id = "s1", label = "S1", kind = "state", slot = 33, page = "moods", feedbackBit = 2 } },
  }
  local migrated = C.migrate(alreadyState)
  t.eq(migrated.commands[1].kind, "state", "an already kind='state' entry is left as kind='state'")
  t.eq(migrated.commands[1].feedbackBit, 2, "feedbackBit is untouched by the latched migration step")
  t.eq(migrated.commands[1].page, "page3", "the page-key remap still runs even on an already-state entry")
end

do
  local alreadyMigrated = {
    version = 5,
    commands = { { id = "s1", label = "S1", kind = "state", slot = 33, page = "page3", feedbackBit = 2 } },
  }
  local migrated = C.migrate(alreadyMigrated)
  t.eq(migrated.commands[1].page, "page3",
    "an already-canonical 'page3' entry is left untouched (idempotent remap)")
end

-- Migration never crashes on a malformed/absent cfg.commands -- that's
-- main.lua's resolveCommands' problem to reject at runtime, not this
-- migration step's.
t.ok(pcall(C.migrate, { version = 4 }), "migration with no commands key at all does not crash")
t.ok(pcall(C.migrate, { version = 4, commands = 5 }), "migration with a non-table commands value does not crash")
t.ok(pcall(C.migrate, { version = 4, commands = { snd1 = { kind = "latched" } } }),
  "migration with a map-shaped (non-array) commands table does not crash")

-- Regression guard (found while fixing the slot-assignment Critical above):
-- the slot-assignment rewrite walks cfg.commands via ipairs() to build a
-- (possibly shorter) new array -- ipairs() silently sees ZERO entries on a
-- map-shaped table, so a naive rewrite would replace a non-empty map with
-- an empty array, turning main.lua's resolveCommands "map-shaped ->
-- commandsBad, file left untouched" outcome into a silent reseed instead.
-- A map-shaped commands table (and a bare non-table value) must pass
-- through completely UNCHANGED so that guard downstream still fires.
do
  local mapShaped = { snd1 = { id = "snd1", kind = "latched", mode = "A", modeValue = 5 } }
  local migrated = C.migrate({ version = 4, commands = mapShaped })
  t.eq(migrated.commands, mapShaped, "a map-shaped cfg.commands is passed through BY REFERENCE, completely untouched")
  t.eq(migrated.commands.snd1.kind, "latched", "a map-shaped entry's kind is NOT rewritten (not an array migration can safely walk)")

  local nonTable = C.migrate({ version = 4, commands = 5 })
  t.eq(nonTable.commands, 5, "a non-table cfg.commands value is passed through unchanged too")
end

-- ---- v5 migration: slot exhaustion fallback --------------------------
-- If all 64 slots are already claimed by other entries, a converted
-- latched entry that needs one can't get one -- reviewer's required
-- fallback: drop that ONE entry, keep the rest of the array intact and
-- commands.define()-valid, rather than emit an unassignable slot-less
-- entry that would trip the same whole-array pcall failure this fix
-- exists to prevent.
do
  local MAX = Commands.MAX_SLOTS   -- 45 under protocol v3 (3 banks of 15)
  local full = { version = 4, commands = {} }
  for s = 1, MAX do
    full.commands[s] = { id = "m" .. s, label = "M" .. s, kind = "momentary", slot = s, page = "sounds" }
  end
  full.commands[MAX + 1] = { id = "orphan", label = "Orphan", kind = "latched", mode = "A", modeValue = 5, page = "moods" }

  local migrated = C.migrate(full)
  t.eq(#migrated.commands, MAX, "with every slot already claimed, the unassignable latched entry is dropped (all others survive)")
  local sawOrphan = false
  for _, cmd in ipairs(migrated.commands) do
    if cmd.id == "orphan" then sawOrphan = true end
  end
  t.ok(not sawOrphan, "the slot-exhausted entry ('orphan') is the one dropped")
  for s = 1, MAX do
    t.eq(migrated.commands[s].id, "m" .. s, "surviving entry " .. s .. " is untouched by the exhaustion fallback")
  end

  -- The survivors still pass the real M.define() -- the drop must leave a
  -- fully valid array behind, not just a shorter broken one.
  local defineOk = pcall(Commands.define, migrated.commands)
  t.ok(defineOk, "the surviving entries (after the exhaustion drop) still pass the real commands.define()")
end

-- ---- v5 migration, part 2: page-key remap (protocol v2, Task 2) -----------
-- sounds->page1, moves->page2, moods+sliders->page3, independent of the
-- latched->state step above (a plain momentary/proportional entry's page
-- remaps identically).
do
  local Grid = require "grid"
  local oldPages = {
    version = 4,
    commands = {
      { id = "snd1", label = "Snd1", kind = "momentary", slot = 1, page = "sounds" },
      { id = "mov1", label = "Mov1", kind = "momentary", slot = 2, page = "moves" },
      { id = "mood1", label = "Mood1", kind = "state", slot = 33, page = "moods" },
      { id = "sl1", label = "Sl1", kind = "proportional", slot = 3, page = "sliders" },
      { id = "unk1", label = "Unk1", kind = "momentary", slot = 4, page = "somewhereelse" },
    },
  }
  local migrated = C.migrate(oldPages)
  t.eq(migrated.commands[1].page, "page1", "sounds -> page1")
  t.eq(migrated.commands[2].page, "page2", "moves -> page2")
  t.eq(migrated.commands[3].page, "page3", "moods -> page3")
  t.eq(migrated.commands[4].page, "page3", "sliders -> page3 (merged with moods)")
  t.eq(migrated.commands[5].page, "somewhereelse",
    "an unrecognized page key is passed through untouched (not this migration's problem)")

  -- Cross-check the self-contained pageCollides scan (duplicated 10x6 cell
  -- math, this file's own C.migrate() comment) against the REAL
  -- ui/grid.lua G.validate, to catch drift between the two.
  t.eq(Grid.COLS, 10, "drift guard: ui/grid.lua G.COLS still 10 (pageCollides assumes this)")
  t.eq(Grid.ROWS, 6, "drift guard: ui/grid.lua G.ROWS still 6 (pageCollides assumes this)")
end

-- Non-colliding page3 merge (default-shaped: moods at rows1-2, sliders at
-- row5): existing at/w/h placements survive migration untouched.
do
  local noCollide = {
    version = 4,
    commands = {
      { id = "mood1", label = "Mood1", kind = "state", slot = 33, page = "moods", at = 1, w = 2, h = 2 },
      { id = "sl1", label = "Sl1", kind = "proportional", slot = 3, page = "sliders", at = 41, w = 5, h = 1 },
    },
  }
  local migrated = C.migrate(noCollide)
  t.eq(migrated.commands[1].at, 1, "non-colliding merge: mood1's placement is untouched")
  t.eq(migrated.commands[2].at, 41, "non-colliding merge: sl1's placement is untouched")
end

-- Colliding page3 merge: both entries used at=1 on their own independent
-- (pre-merge) grids -- now colliding on the same page3 -- EVERY page3
-- entry's at/w/h is stripped so main.lua's own G.autoPlace reflows the whole
-- page fresh (this migration step itself never re-autoPlaces -- config.lua
-- deliberately stays grid.lua-independent, per its own comment).
do
  local Grid = require "grid"
  local Commands = require "commands"
  local colliding = {
    version = 4,
    commands = {
      { id = "mood1", label = "Mood1", kind = "state", slot = 33, page = "moods", at = 1, w = 2, h = 2 },
      { id = "sl1", label = "Sl1", kind = "proportional", slot = 3, page = "sliders", at = 1, w = 5, h = 1 },
      -- an unrelated page1 entry's placement must be UNAFFECTED by a page3 collision
      { id = "snd1", label = "Snd1", kind = "momentary", slot = 1, page = "sounds", at = 5, w = 2, h = 2 },
    },
  }
  local migrated = C.migrate(colliding)
  t.ok(migrated.commands[1].at == nil, "colliding merge: mood1's at is stripped")
  t.ok(migrated.commands[1].w == nil, "colliding merge: mood1's w is stripped")
  t.ok(migrated.commands[2].at == nil, "colliding merge: sl1's at is stripped")
  t.eq(migrated.commands[3].at, 5, "colliding merge: an unrelated page1 entry's placement is left alone")

  -- The stripped entries must still be usable by the REAL downstream
  -- placement chain (commands.define + Grid.autoPlace) -- proving "reflow
  -- fresh" actually works, not just that the fields went nil.
  local tbl = Commands.define(migrated.commands)
  local page3 = {}
  for _, d in ipairs(tbl.list) do
    if d.page == "page3" then page3[#page3 + 1] = d end
  end
  local placed = Grid.autoPlace(page3)
  t.eq(Grid.validate(placed), true, "the stripped page3 entries re-autoPlace into a valid, non-colliding layout")
end

-- ---- v5 migration, part 3: pageTitles remap --------------------------
do
  local withTitles = { version = 4, pageTitles = { sounds = "Show", moves = "Go" } }
  local migrated = C.migrate(withTitles)
  t.eq(migrated.pageTitles.page1, "Show", "pageTitles: sounds -> page1")
  t.eq(migrated.pageTitles.page2, "Go", "pageTitles: moves -> page2")
end

do
  -- moods wins over sliders when both name page3 (deterministic tie-break,
  -- this file's own migratePageTitles comment) -- exercised both orderings
  -- since Lua's pairs() order is unspecified.
  local moodsFirst = { version = 4, pageTitles = { moods = "Feels", sliders = "Bars" } }
  t.eq(C.migrate(moodsFirst).pageTitles.page3, "Feels", "pageTitles: moods wins over sliders on page3 (moods-first input)")

  local slidersFirst = { version = 4, pageTitles = { sliders = "Bars", moods = "Feels" } }
  t.eq(C.migrate(slidersFirst).pageTitles.page3, "Feels", "pageTitles: moods wins over sliders on page3 (sliders-first input)")
end

do
  -- A file with no pageTitles key at all migrates to an empty table (same
  -- fillMissing path as ever), and one already on page1/2/3 is untouched.
  t.ok(type(C.migrate({ version = 4 }).pageTitles) == "table", "migration with no pageTitles key at all does not crash")
  local already = { version = 5, pageTitles = { page1 = "Show" } }
  t.eq(C.migrate(already).pageTitles.page1, "Show", "an already-canonical pageTitles key is left untouched")
end

-- Field bug regression (2026-08-05): ETHOS's restricted io THROWS on the
-- old-style "*a" read format. The old single-pcall read aborted before the
-- "a" fallback, so every on-radio config read returned nil and the loader
-- .bad-quarantined perfectly good files, reseeding defaults each launch.
do
  local goodContent = C.serialize(C.defaults())
  -- (1) io that throws on "*a" but supports "a" (the real ETHOS behavior):
  local renamed = {}
  local ethosLikeIo = {
    open = function(path, mode)
      if mode == "r" and path == "/cfg/x.lua" then
        return {
          read = function(_, fmt)
            if fmt == "*a" then error("bad argument: invalid format") end
            if fmt == "a" then return goodContent end
            return nil
          end,
          close = function() end,
        }
      end
      return nil
    end,
    rename = function(from, to) renamed[#renamed + 1] = { from, to } end,
  }
  local cfg, wasBad = C.load("/cfg/x.lua", ethosLikeIo)
  t.ok(not wasBad, "ETHOS-like io ('*a' throws, 'a' works): config loads")
  t.eq(cfg.version, C.VERSION, "ETHOS-like io: content parsed, not defaults-from-failure")
  t.eq(#renamed, 0, "ETHOS-like io: nothing quarantined")

  -- (2) io where ALL read formats fail: defaults, file left untouched.
  local renamed2 = {}
  local deadReadIo = {
    open = function(path, mode)
      if mode == "r" then
        return { read = function() error("no reads at all") end, close = function() end }
      end
      return nil
    end,
    rename = function(from, to) renamed2[#renamed2 + 1] = { from, to } end,
  }
  local cfg2, wasBad2 = C.load("/cfg/y.lua", deadReadIo)
  t.ok(wasBad2, "dead-read io: flagged as fallback")
  t.eq(cfg2.channels.cmd, 7, "dead-read io: defaults returned")
  t.eq(#renamed2, 0, "dead-read io: file NOT renamed to .bad (read failure is not corruption)")
end

-- Field bug regression round 2 (2026-08-05, ETHOS simulator): reads via
-- ANY format string can fail while C-style BYTE-COUNT reads work -- and
-- the old truncate-in-place save destroyed configs to 0 bytes when a
-- write failed mid-file. memIo below is a tiny in-memory filesystem
-- shaped like ETHOS io (open/rename/remove; per-handle read/write/close)
-- with toggles for those two field behaviors.
local function memIo(opts)
  opts = opts or {}
  local files = {}
  local io_ = { files = files }
  io_.open = function(path, mode)
    if mode == "r" then
      if files[path] == nil then return nil end
      local pos = 0
      return {
        read = function(_, fmt)
          if opts.countReadsOnly and type(fmt) ~= "number" then
            error("bad argument: unsupported format")
          end
          local data = files[path]
          if type(fmt) == "number" then
            if pos >= #data then return nil end
            local chunk = data:sub(pos + 1, pos + fmt)
            pos = pos + #chunk
            return chunk
          end
          return data
        end,
        close = function() end,
      }
    end
    if mode == "w" then
      if opts.failWrites then
        files[path] = "" -- "w" truncates BEFORE the write fails: the destroyer
        return { write = function() error("write failed") end, close = function() end }
      end
      files[path] = ""
      return {
        write = function(_, s) files[path] = files[path] .. s return true end,
        close = function() end,
      }
    end
    return nil
  end
  io_.rename = function(from, to)
    if files[from] == nil then error("no such file") end
    files[to] = files[from]
    files[from] = nil
  end
  io_.remove = function(path) files[path] = nil end
  return io_
end

do
  -- (3) count-only reads (the ETHOS behavior evidence points at): every
  -- format string throws, f:read(4096) works -> load succeeds.
  local io3 = memIo({ countReadsOnly = true })
  io3.files["/cfg/z.lua"] = C.serialize(C.defaults())
  local cfg3, wasBad3 = C.load("/cfg/z.lua", io3)
  t.ok(not wasBad3, "count-only-read io: config loads via chunked numeric reads")
  t.eq(cfg3.version, C.VERSION, "count-only-read io: real content, not defaults")

  -- (4) atomic save: a save whose writes ALL fail leaves the live file
  -- byte-for-byte intact (the old code truncated it to 0 bytes first).
  local io4 = memIo({ failWrites = true })
  local before = C.serialize(C.defaults())
  io4.files["/cfg/live.lua"] = before
  local ok4 = C.save("/cfg/live.lua", C.defaults(), io4)
  t.ok(not ok4, "failing-write io: save reports failure")
  t.eq(io4.files["/cfg/live.lua"], before, "failing-write io: LIVE file untouched (no 0-byte destruction)")

  -- (5) working io: save round-trips through tmp+verify+rename, live file
  -- ends up with exactly the serialized bytes and no tmp litter.
  local io5 = memIo()
  io5.files["/cfg/live.lua"] = "old content"
  local ok5 = C.save("/cfg/live.lua", C.defaults(), io5)
  t.ok(ok5, "working io: save succeeds")
  t.eq(io5.files["/cfg/live.lua"], C.serialize(C.defaults()), "working io: live file has the new serialized bytes")
  t.eq(io5.files["/cfg/live.lua.tmp"], nil, "working io: no .tmp file left behind")

  -- (6) an EMPTY (0-byte) config -- the old destroyer's artifact -- seeds
  -- defaults without quarantining.
  local io6 = memIo()
  io6.files["/cfg/empty.lua"] = ""
  local cfg6, wasBad6 = C.load("/cfg/empty.lua", io6)
  t.ok(wasBad6, "empty file: flagged as fallback")
  t.eq(cfg6.channels.cmd, 7, "empty file: defaults returned")
  t.eq(io6.files["/cfg/empty.lua.bad"], nil, "empty file: NOT quarantined to .bad")
end

-- THE field bug (2026-08-05, found by driving the simulator under a
-- debugger and reading its own console): ETHOS's io library is NOT
-- standard Lua io. Its file handles are opaque and carry NO methods --
-- `io.read(file, count)` / `io.write(file, data)` / `io.close(file)` are
-- FUNCTIONS on the io table. Every `f:read(...)` therefore threw "attempt
-- to call a nil value", pcall swallowed it, C.load fell back to defaults,
-- and the sim rendered the built-in layout as though it were the user's
-- own config -- for two days. ethosIo below is that API shape exactly:
-- handles with no methods at all, byte-count reads only.
local function ethosIo(files)
  local io_ = { files = files or {} }
  io_.open = function(path, mode)
    if mode == "r" then
      if io_.files[path] == nil then return nil end
      return { __path = path, __pos = 0 } -- NO methods, like ETHOS
    end
    if mode == "w" then
      io_.files[path] = ""
      return { __path = path, __write = true }
    end
    return nil
  end
  io_.read = function(f, count)
    if type(count) ~= "number" then error("ETHOS io.read takes a byte count") end
    local data = io_.files[f.__path] or ""
    if f.__pos >= #data then return nil end
    local chunk = data:sub(f.__pos + 1, f.__pos + count)
    f.__pos = f.__pos + #chunk
    return chunk
  end
  io_.write = function(f, s) io_.files[f.__path] = (io_.files[f.__path] or "") .. s return true end
  io_.close = function() return true end
  io_.rename = function(from, to)
    if io_.files[from] == nil then return nil, "missing" end
    io_.files[to] = io_.files[from]; io_.files[from] = nil
    return true
  end
  io_.remove = function(path) io_.files[path] = nil return true end
  return io_
end

do
  local content = C.serialize(C.defaults())
  local io7 = ethosIo({ ["/scripts/droidix/cfg_m.lua"] = content })
  local cfg7, wasBad7 = C.load("/scripts/droidix/cfg_m.lua", io7)
  t.ok(not wasBad7, "ETHOS-style io (function API, no handle methods): config LOADS")
  t.eq(cfg7.version, C.VERSION, "ETHOS-style io: real content parsed, not defaults-from-failure")

  -- Saves must work through the same function API (and land atomically).
  local io8 = ethosIo({ ["/scripts/droidix/cfg_m.lua"] = "old" })
  local tbl = C.defaults()
  tbl.debugOverlay = true
  local ok8 = C.save("/scripts/droidix/cfg_m.lua", tbl, io8)
  t.ok(ok8, "ETHOS-style io: save succeeds")
  t.eq(io8.files["/scripts/droidix/cfg_m.lua"], C.serialize(tbl), "ETHOS-style io: live file holds the new bytes")
  t.eq(io8.files["/scripts/droidix/cfg_m.lua.tmp"], nil, "ETHOS-style io: no .tmp litter")

  -- Round-trip: what save wrote, load reads back.
  local cfg9 = C.load("/scripts/droidix/cfg_m.lua", io8)
  t.eq(cfg9.debugOverlay, true, "ETHOS-style io: save -> load round-trips the edit")
end

-- Hold timeout (2026-08-05): the only bound on a held command, since ETHOS
-- never reports the release of a long press. Present in defaults, and
-- main.lua treats an out-of-range value as "use the built-in default".
do
  local dh = C.defaults()
  t.eq(dh.holdTimeoutMs, 1500, "defaults carry a hold timeout")
  -- Migration puts it onto an older file that predates the key.
  local older = C.migrate({ version = 5, channels = { cmd = 7 } })
  t.eq(older.holdTimeoutMs, 1500, "an older config gains the hold timeout on migrate")
  -- A user-set value survives migration untouched.
  local custom = C.migrate({ version = 5, holdTimeoutMs = 5000 })
  t.eq(custom.holdTimeoutMs, 5000, "a user's own hold timeout is preserved")
end

-- ---- v6 migration: the 45-slot ceiling (protocol v3) --------------------
-- v2 allowed slots up to 64; v3's ladder+bank wire can only express 45. An
-- out-of-range slot fails commands.define(), which would fail the WHOLE
-- array and reseed the user's console from defaults -- so those entries are
-- folded onto free slots in range instead.
do
  t.eq(C.defaults().channels.alt, 16, "the bank channel defaults to CH16")

  local cfg6 = C.migrate({ version = 5, commands = {
    { id = "a", label = "A", kind = "momentary", slot = 1,  page = "page1" },
    { id = "b", label = "B", kind = "momentary", slot = 50, page = "page1" },  -- out of range
    { id = "c", label = "C", kind = "momentary", slot = 64, page = "page1" },  -- out of range
  }})
  t.eq(#cfg6.commands, 3, "in-range and out-of-range entries all survive")
  t.eq(cfg6.commands[1].slot, 1, "an in-range slot is left exactly where it was")
  t.ok(cfg6.commands[2].slot >= 1 and cfg6.commands[2].slot <= Commands.MAX_SLOTS,
    "an out-of-range slot is folded into range (got " .. tostring(cfg6.commands[2].slot) .. ")")
  t.ok(cfg6.commands[3].slot >= 1 and cfg6.commands[3].slot <= Commands.MAX_SLOTS,
    "...and so is the next one")
  t.ok(cfg6.commands[2].slot ~= cfg6.commands[3].slot, "the folded entries do not collide with each other")
  t.ok(cfg6.commands[2].slot ~= 1 and cfg6.commands[3].slot ~= 1, "nor with the slot already claimed")
  t.ok(pcall(Commands.define, cfg6.commands), "the migrated array passes the real commands.define()")

  -- Ordering is preserved -- a remap must not reshuffle the user's console.
  t.eq(cfg6.commands[1].id, "a", "array order is preserved (1)")
  t.eq(cfg6.commands[2].id, "b", "array order is preserved (2)")
  t.eq(cfg6.commands[3].id, "c", "array order is preserved (3)")

  -- Nothing to fold: an already-valid config passes through untouched.
  local clean = C.migrate({ version = 5, commands = {
    { id = "x", label = "X", kind = "momentary", slot = 45, page = "page1" },
  }})
  t.eq(clean.commands[1].slot, 45, "slot 45 is in range under v3 and is not touched")
end

t.done()
