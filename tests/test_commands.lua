-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local C = require "commands"

-- Protocol v3 (2026-08-06): ladder + bank. These values are the ROBOT's
-- decode table quoted exactly -- 15 ladder rungs, a RELEASED value, and
-- three bank values on a second channel. If an assertion here fails, the
-- radio and the robot have stopped agreeing about what a button means, so
-- every one is written against the raw SBUS words rather than percentages.
local LADDER = { 288, 376, 478, 580, 682, 784, 834, 886,
                 1090, 1192, 1294, 1396, 1498, 1600, 1702 }
local ALT = { 172, 1050, 1811 }

t.eq(C.MAX_SLOTS, 45, "45 buttons: 3 banks of 15")
t.eq(C.SLOTS_PER_BANK, 15, "15 rungs per bank")
t.eq(C.BANKS, 3, "3 banks")
t.eq(#C.LADDER_SBUS, #LADDER, "the ladder has 15 rungs")
for i = 1, #LADDER do
  t.eq(C.LADDER_SBUS[i], LADDER[i], "ladder rung " .. i .. " matches the robot's table exactly")
end
t.eq(#C.ALT_SBUS, #ALT, "three bank values")
for i = 1, #ALT do
  t.eq(C.ALT_SBUS[i], ALT[i], "bank " .. i .. " value matches the robot's table exactly")
end
t.eq(C.RELEASED_SBUS, 172, "RELEASED is 172 -- the bottom of the range, not the centre")

-- Every button 1..45 encodes to the rung and bank the robot expects, and
-- the percentages the radio publishes land back on those exact words.
for button = 1, C.MAX_SLOTS do
  local bank = (button - 1) // 15 + 1
  local rung = (button - 1) % 15 + 1
  t.eq(C.bankFor(button), bank, "button " .. button .. " is in bank " .. bank)
  t.eq(C.slotInBank(button), rung, "button " .. button .. " is rung " .. rung)
  t.eq(C.sbusValue(C.ladderPercent(button)), LADDER[rung],
    "button " .. button .. " publishes ladder SBUS " .. LADDER[rung])
  t.eq(C.sbusValue(C.altPercent(button)), ALT[bank],
    "button " .. button .. " publishes bank SBUS " .. ALT[bank])
end
t.eq(C.sbusValue(C.RELEASED_PERCENT), 172, "RELEASED round-trips through the percent mapping")

-- Bank boundaries are where an off-by-one hurts most: 15/16 and 30/31.
t.eq(C.bankFor(15), 1, "button 15 is the last of bank 1")
t.eq(C.bankFor(16), 2, "button 16 is the first of bank 2")
t.eq(C.bankFor(30), 2, "button 30 is the last of bank 2")
t.eq(C.bankFor(31), 3, "button 31 is the first of bank 3")
t.eq(C.slotInBank(16), 1, "button 16 is rung 1 of its bank")
t.eq(C.slotInBank(45), 15, "button 45 is the last rung of bank 3")

-- The robot's own bank thresholds (>1200 = bank 3, >900 = bank 2, else 1)
-- must classify what we send. 1050 was chosen over centre precisely so
-- bank 2 sits mid-window rather than 92 counts off a boundary.
local function bankFromWire(sbus)
  if sbus > 1200 then return 3 elseif sbus > 900 then return 2 else return 1 end
end
for bank = 1, 3 do
  t.eq(bankFromWire(ALT[bank]), bank, "the robot's thresholds decode bank " .. bank .. " from what we send")
end
t.ok(ALT[2] - 900 >= 140 and 1200 - ALT[2] >= 140,
  "bank 2 sits mid-window, >=140 counts clear of both boundaries (got " .. (ALT[2] - 900) .. "/" .. (1200 - ALT[2]) .. ")")

-- No smoothing is possible on this channel: adjacent rungs get as close as
-- 50 counts, which is the constraint that forbids ramping.
local tightest = math.huge
for i = 1, #LADDER - 1 do tightest = math.min(tightest, LADDER[i + 1] - LADDER[i]) end
t.eq(tightest, 50, "the tightest rung spacing is 50 counts (slots 6/7/8)")

-- RELEASED must not be mistakable for any rung.
for i = 1, #LADDER do
  t.ok(math.abs(LADDER[i] - 172) >= 100, "rung " .. i .. " is well clear of RELEASED")
end

t.ok(not pcall(C.ladderPercent, 0), "button 0 rejected")
t.ok(not pcall(C.ladderPercent, 46), "button 46 rejected -- 45 is the ceiling")
t.ok(not pcall(C.altPercent, 46), "bank lookup rejects out-of-range buttons too")

-- SBUS conversion (nominal FrSky mapping, verified on channel monitor)
t.eq(C.sbusValue(0), 992, "idle sbus value")
t.eq(C.sbusValue(100), 1812, "full positive sbus value")
t.eq(C.sbusValue(-100), 173, "full negative sbus value")

-- ETHOS reads a registered source's raw value in -1024..1024 units, NOT
-- percent (confirmed on the wire: publishing rung 13's 61.74 as a source
-- value reached the receiver as SBUS 1041 -- 61.74/1024 of full travel --
-- where 1498 was intended). The radio then builds the SBUS word as
-- trunc(992 + units x 1639/2048) -- the exact factor (0.800293, not 0.8)
-- is pinned down by the receiver log: 632.268 units arrived as 1497 (a
-- hair under 1498), -770 as 375, and 761 as 1601 where a plain 0.8
-- predicts 1600; only 1639/2048 fits every observation. So each published
-- unit must be an integer near the centre of its word's unit window, and
-- this block holds it to that: simulate the radio and require every word
-- to land dead-on with real margin from BOTH boundaries -- no tolerance,
-- because the robot's decoder matches these words exactly.
local function radioWord(units)
  local w = 992 + units * 1639 / 2048
  return math.floor(w), w - math.floor(w)
end
local function checkWireWord(u, target, what)
  t.eq(u % 1, 0, what .. " publishes integer units")
  local word, margin = radioWord(u)
  t.eq(word, target, what .. " lands exactly on SBUS " .. target)
  t.ok(margin >= 0.1 and margin <= 0.9,
    what .. " sits clear of both word boundaries (got margin " .. string.format("%.3f", margin) .. ")")
end
for i = 1, #LADDER do
  checkWireWord(C.sourceUnits(C.percentFor(LADDER[i])), LADDER[i], "rung " .. i)
end
for b = 1, #ALT do
  checkWireWord(C.sourceUnits(C.percentFor(ALT[b])), ALT[b], "bank " .. b)
end
t.eq(C.sourceUnits(C.RELEASED_PERCENT), -1024, "RELEASED clamps to full negative deflection")
checkWireWord(C.sourceUnits(C.RELEASED_PERCENT), 172, "RELEASED")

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
