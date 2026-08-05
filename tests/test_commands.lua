-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local C = require "commands"

-- Band geometry v2 (2026-08-04-droidix-protocol-v2): 64 slots, 32 per side.
-- FIRST_BAND_PERCENT = 11.40625 (10 + BAND_SPACING_PERCENT/2), BAND_SPACING_PERCENT
-- = 2.8125 (90/32). Corner slots (1, 32, 33, 64) plus a couple of interior
-- spot-checks -- equal-or-stronger replacement for the old 32-slot-era table.
t.near(C.bandPercent(1), -11.40625, 0.001, "slot 1 = first negative band")
t.near(C.bandPercent(32), -98.59375, 0.001, "slot 32 = outermost negative")
t.near(C.bandPercent(33), 11.40625, 0.001, "slot 33 = first positive band")
t.near(C.bandPercent(64), 98.59375, 0.001, "slot 64 = outermost positive")
t.near(C.bandPercent(16), -(11.40625 + 15 * 2.8125), 0.001, "slot 16 = interior negative spot-check")
t.near(C.bandPercent(48), 11.40625 + 15 * 2.8125, 0.001, "slot 48 = interior positive spot-check")
t.ok(not pcall(C.bandPercent, 0), "slot 0 rejected")
t.ok(not pcall(C.bandPercent, 65), "slot 65 rejected")

t.eq(C.SLOTS_PER_SIDE, 32, "SLOTS_PER_SIDE is 32")
t.eq(C.MAX_SLOTS, 64, "MAX_SLOTS is 64")
t.near(C.FIRST_BAND_PERCENT, 11.40625, 0.00001, "FIRST_BAND_PERCENT exact")
t.near(C.BAND_SPACING_PERCENT, 2.8125, 0.00001, "BAND_SPACING_PERCENT exact")

-- All 64 bands are unique, ordered, clear the idle band, and stay in ±100%.
local seen = {}
local lastNeg, lastPos = nil, nil
for slot = 1, 64 do
  local p = C.bandPercent(slot)
  t.ok(math.abs(p) >= C.IDLE_BAND_HALF_PERCENT + 2, "band outside idle guard: " .. slot)
  t.ok(math.abs(p) <= 100, "band within ±100%: " .. slot)
  local key = string.format("%.5f", p)
  t.ok(not seen[key], "band unique across all 64 slots: slot " .. slot)
  seen[key] = true
  if slot <= 32 then
    -- Negative side: strictly decreasing (more negative) as slot increases.
    if lastNeg then t.ok(p < lastNeg, "negative side strictly ordered: slot " .. slot) end
    lastNeg = p
  else
    -- Positive side: strictly increasing as slot increases.
    if lastPos then t.ok(p > lastPos, "positive side strictly ordered: slot " .. slot) end
    lastPos = p
  end
end
for slot = 1, 31 do
  local gap = math.abs(C.bandPercent(slot + 1) - C.bandPercent(slot))
  t.near(gap, C.BAND_SPACING_PERCENT, 0.001, "uniform spacing negative side")
end
for slot = 33, 63 do
  local gap = math.abs(C.bandPercent(slot + 1) - C.bandPercent(slot))
  t.near(gap, C.BAND_SPACING_PERCENT, 0.001, "uniform spacing positive side")
end

-- Idle band (±8%, unchanged) never overlaps any of the 64 bands.
for slot = 1, 64 do
  t.ok(math.abs(C.bandPercent(slot)) > C.IDLE_BAND_HALF_PERCENT, "slot " .. slot .. " clears the idle band")
end

-- SBUS conversion (nominal FrSky mapping, verified on channel monitor)
t.eq(C.sbusValue(0), 992, "idle sbus value")
t.eq(C.sbusValue(100), 1812, "full positive sbus value")
t.eq(C.sbusValue(-100), 173, "full negative sbus value")

-- ---- KIND: momentary/state/proportional (protocol v2) ---------------------
t.eq(C.KIND.MOMENTARY, "momentary", "KIND.MOMENTARY")
t.eq(C.KIND.STATE, "state", "KIND.STATE")
t.eq(C.KIND.PROPORTIONAL, "proportional", "KIND.PROPORTIONAL")
t.ok(C.KIND.LATCHED == nil, "KIND.LATCHED no longer exists")

-- Command table validation
local ok1, tbl = pcall(C.define, {
  { id = "beep",  label = "Beep",  kind = C.KIND.MOMENTARY,    slot = 1,  page = "sounds" },
  { id = "scream",label = "Scream",kind = C.KIND.MOMENTARY,    slot = 2,  page = "sounds" },
  { id = "mood",  label = "Happy", kind = C.KIND.STATE,        slot = 33, page = "moods" },
  { id = "dome",  label = "Dome",  kind = C.KIND.PROPORTIONAL, slot = 3,  page = "sliders" },
})
t.ok(ok1, "valid table accepted")
t.eq(tbl.byId.beep.slot, 1, "byId lookup")
t.eq(tbl.byId.mood.kind, C.KIND.STATE, "state-kind command round-trips")

t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.MOMENTARY, slot = 1, page = "p" },
  { id = "a", label = "B", kind = C.KIND.MOMENTARY, slot = 2, page = "p" },
}), "duplicate id rejected")
t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.MOMENTARY, slot = 1, page = "p" },
  { id = "b", label = "B", kind = C.KIND.MOMENTARY, slot = 1, page = "p" },
}), "duplicate slot rejected")
t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.MOMENTARY, page = "p" },
}), "momentary without slot rejected")
t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.STATE, page = "p" },
}), "state without slot rejected (uses a plain CMD band, same as momentary)")

-- ---- "latched" rejection: distinct migrate-hint message --------------------
local latchedOk, latchedErr = pcall(C.define, {
  { id = "a", label = "A", kind = "latched", mode = "A", modeValue = 10, page = "p" },
})
t.ok(not latchedOk, "a fresh 'latched' kind is rejected")
t.ok(tostring(latchedErr):find("state") ~= nil,
  "the 'latched' rejection message hints at migrating to 'state': " .. tostring(latchedErr))
t.ok(tostring(latchedErr):find("unknown kind") == nil,
  "the 'latched' rejection message is distinct from the generic 'unknown kind' error")

local unknownOk, unknownErr = pcall(C.define, {
  { id = "a", label = "A", kind = "bogus", slot = 1, page = "p" },
})
t.ok(not unknownOk, "a genuinely unknown kind is still rejected")
t.ok(tostring(unknownErr):find("unknown kind") ~= nil,
  "a genuinely unknown (non-'latched') kind reports the generic 'unknown kind' message: " .. tostring(unknownErr))

-- ---- mode/modeValue/toggleBit: rejected as retired fields ------------------
t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.STATE, slot = 1, page = "p", mode = "A" },
}), "a state-kind entry carrying a stray 'mode' field is rejected")
t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.MOMENTARY, slot = 1, page = "p", modeValue = 5 },
}), "a momentary entry carrying a stray 'modeValue' field is rejected")
t.ok(not pcall(C.define, {
  { id = "a", label = "A", kind = C.KIND.STATE, slot = 1, page = "p", toggleBit = 2 },
}), "a state-kind entry carrying a stray 'toggleBit' field is rejected")

-- ---- feedbackBit: optional int 0..15, unique, STATE-kind only --------------
local fbOk, fbTbl = pcall(C.define, {
  { id = "s1", label = "S1", kind = C.KIND.STATE, slot = 33, page = "p", feedbackBit = 0 },
  { id = "s2", label = "S2", kind = C.KIND.STATE, slot = 34, page = "p", feedbackBit = 15 },
})
t.ok(fbOk, "feedbackBit 0 and 15 (range boundaries) accepted, unique across entries")
t.eq(fbTbl.byId.s1.feedbackBit, 0, "feedbackBit 0 round-trips")
t.eq(fbTbl.byId.s2.feedbackBit, 15, "feedbackBit 15 round-trips")

local fbOmittedOk = pcall(C.define, {
  { id = "s1", label = "S1", kind = C.KIND.STATE, slot = 33, page = "p" },
})
t.ok(fbOmittedOk, "an OMITTED feedbackBit is accepted (nil -- optimistic-unconfirmed rendering, Task 2)")

t.ok(not pcall(C.define, {
  { id = "s1", label = "S1", kind = C.KIND.STATE, slot = 33, page = "p", feedbackBit = -1 },
}), "feedbackBit below 0 rejected")
t.ok(not pcall(C.define, {
  { id = "s1", label = "S1", kind = C.KIND.STATE, slot = 33, page = "p", feedbackBit = 16 },
}), "feedbackBit above 15 rejected")
t.ok(not pcall(C.define, {
  { id = "s1", label = "S1", kind = C.KIND.STATE, slot = 33, page = "p", feedbackBit = 2.5 },
}), "a non-integer feedbackBit is rejected")
t.ok(not pcall(C.define, {
  { id = "s1", label = "S1", kind = C.KIND.STATE, slot = 33, page = "p", feedbackBit = 0 },
  { id = "s2", label = "S2", kind = C.KIND.STATE, slot = 34, page = "p", feedbackBit = 0 },
}), "duplicate feedbackBit across two state commands rejected")
t.ok(not pcall(C.define, {
  { id = "m1", label = "M1", kind = C.KIND.MOMENTARY, slot = 1, page = "p", feedbackBit = 0 },
}), "feedbackBit on a momentary (non-state) command rejected")
t.ok(not pcall(C.define, {
  { id = "p1", label = "P1", kind = C.KIND.PROPORTIONAL, slot = 1, page = "p", feedbackBit = 0 },
}), "feedbackBit on a proportional (non-state) command rejected")

-- Task 2 (arcade visual system): optional `color` field, validated against
-- the five real face names (M.COLOR_NAMES).
t.ok(C.COLOR_NAMES.orange and C.COLOR_NAMES.green and C.COLOR_NAMES.blue
  and C.COLOR_NAMES.red and C.COLOR_NAMES.steel, "M.COLOR_NAMES lists all five face names")
local colorOk, colorTbl = pcall(C.define, {
  { id = "col1", label = "Col1", kind = C.KIND.MOMENTARY, slot = 6, page = "p", color = "orange" },
})
t.ok(colorOk, "a valid color is accepted")
t.eq(colorTbl.byId.col1.color, "orange", "the accepted color round-trips onto the defined command")
t.ok(pcall(C.define, {
  { id = "col2", label = "Col2", kind = C.KIND.MOMENTARY, slot = 7, page = "p" },
}), "an OMITTED color is accepted (nil -- caller resolves a kind default)")
t.ok(not pcall(C.define, {
  { id = "col3", label = "Col3", kind = C.KIND.MOMENTARY, slot = 8, page = "p", color = "purple" },
}), "an invalid color (not one of the five face names) is rejected")
t.ok(not pcall(C.define, {
  { id = "col4", label = "Col4", kind = C.KIND.STATE, slot = 9, page = "p", color = "" },
}), "an empty-string color is rejected (not one of the five face names)")

-- Regression (post-Task-4 review finding): M.define must NOT alias the
-- caller's def tables into its returned byId/list. Callers (main.lua) mutate
-- runtime command objects after define() (Task 3's `cmd.eyebrow =
-- cmd.label:upper()` precompute); if list/byId held the SAME tables as the
-- input array, that mutation would leak straight back into the caller's
-- array -- which, for main.lua's resolveCommands, IS state.cfg.commands,
-- the user-editable list persisted verbatim to the model's cfg file. A
-- shallow copy at define()-time breaks the alias at the source, independent
-- of any one caller's mutation habits.
local srcDefs = {
  { id = "alias1", label = "Alias1", kind = C.KIND.MOMENTARY, slot = 5, page = "sounds" },
}
local aliasTbl = C.define(srcDefs)
t.ok(aliasTbl.list[1] ~= srcDefs[1],
  "define() does not alias the input def table into tbl.list")
t.ok(aliasTbl.byId.alias1 ~= srcDefs[1],
  "define() does not alias the input def table into tbl.byId")
aliasTbl.list[1].eyebrow = "ALIAS1"  -- simulate main.lua's Task 3 precompute
t.ok(srcDefs[1].eyebrow == nil,
  "mutating the returned command table does not leak fields back into the caller's array")
t.eq(aliasTbl.list[1].label, "Alias1", "the copy still carries the original field values")

-- ---- Addendum 2: KIND.LABEL (non-interactive marker) -----------------------
t.eq(C.KIND.LABEL, "label", "KIND.LABEL")

local labelOk, labelTbl = pcall(C.define, {
  { id = "lbl1", label = "Section", kind = C.KIND.LABEL, page = "p", at = 1, w = 4, h = 1 },
})
t.ok(labelOk, "a bare label entry (no slot/feedbackBit/icon/image) is accepted")
t.eq(labelTbl.byId.lbl1.kind, C.KIND.LABEL, "label kind round-trips")

t.ok(pcall(C.define, {
  { id = "lbl2", label = "Tint", kind = C.KIND.LABEL, page = "p", color = "green" },
}), "a label entry MAY carry a color (text tint, not a face background)")

t.ok(not pcall(C.define, {
  { id = "lbl3", label = "Bad", kind = C.KIND.LABEL, page = "p", slot = 1 },
}), "a label entry carrying 'slot' is rejected")
t.ok(not pcall(C.define, {
  { id = "lbl4", label = "Bad", kind = C.KIND.LABEL, page = "p", icon = "speaker" },
}), "a label entry carrying 'icon' is rejected")
t.ok(not pcall(C.define, {
  { id = "lbl5", label = "Bad", kind = C.KIND.LABEL, page = "p", image = "logo.png" },
}), "a label entry carrying 'image' is rejected")
t.ok(not pcall(C.define, {
  { id = "lbl6", label = "Bad", kind = C.KIND.LABEL, page = "p", feedbackBit = 0 },
}), "a label entry carrying 'feedbackBit' is rejected (kind ~= state, generic message)")

-- ---- Addendum 3: `image` field (lenient -- no structural validation beyond
-- the label-kind exclusion above; a bad/missing filename is a runtime
-- concern, not a define()-time one) --------------------------------------
t.ok(pcall(C.define, {
  { id = "img1", label = "Logo", kind = C.KIND.MOMENTARY, slot = 1, page = "p", image = "logo.png" },
}), "a momentary command may carry an 'image' filename")
t.ok(pcall(C.define, {
  { id = "img2", label = "Logo", kind = C.KIND.STATE, slot = 33, page = "p", image = "on.png" },
}), "a state command may carry an 'image' filename")
t.ok(pcall(C.define, {
  { id = "img3", label = "Logo", kind = C.KIND.PROPORTIONAL, slot = 2, page = "p", image = "slider.png" },
}), "a proportional command may carry an 'image' filename")
local imgOk, imgTbl = pcall(C.define, {
  { id = "img4", label = "Logo", kind = C.KIND.MOMENTARY, slot = 3, page = "p", image = 42 },
})
t.ok(imgOk, "a non-string 'image' value is accepted at define()-time (lenient; main.lua's loadBitmap pcall handles it)")

t.done()
