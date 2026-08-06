-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local P = require "pipeline"

-- Fake clock + recorded outputs
local clock = 0
local cmdLog, argLog = {}, {}
local pipe = P.new{
  now = function() return clock end,
  setCmd = function(p) cmdLog[#cmdLog + 1] = { at = clock, v = p } end,
  setArg = function(p) argLog[#argLog + 1] = { at = clock, v = p } end,
}

local function tickUntil(ms)  -- advance in 10ms wakeup-ish ticks
  while clock < ms do clock = clock + 10; pipe:tick() end
end

-- Single pulse: assert then return to idle
pipe:press(50, 30)
t.eq(pipe:pending(), 1, "one pending before tick")
pipe:tick()
t.eq(cmdLog[1].v, 50, "band asserted on tick")
t.eq(argLog[1].v, 30, "arg asserted with band")
t.ok(pipe:busy(), "busy during pulse")
tickUntil(P.PULSE_MS + 10)
t.eq(cmdLog[#cmdLog].v, 0, "returned to idle after PULSE_MS")
t.eq(argLog[#argLog].v, 0, "arg returned to idle")
tickUntil(P.PULSE_MS + P.IDLE_GAP_MS + 20)
t.ok(not pipe:busy(), "idle after gap")
t.eq(pipe:pending(), 0, "nothing pending")

-- Queueing: two presses never overlap, second waits out the idle gap
clock = 1000; cmdLog, argLog = {}, {}
pipe = P.new{
  now = function() return clock end,
  setCmd = function(p) cmdLog[#cmdLog + 1] = { at = clock, v = p } end,
  setArg = function(p) argLog[#argLog + 1] = { at = clock, v = p } end,
}
pipe:press(20); pipe:press(-40)
t.eq(pipe:pending(), 2, "two pending")
local function drain(ms) local target = clock + ms; while clock < target do clock = clock + 10; pipe:tick() end end
drain(P.PULSE_MS + P.IDLE_GAP_MS + P.PULSE_MS + P.IDLE_GAP_MS + 50)
-- Expected order of setCmd values: 20 … 0 … -40 … 0
t.eq(cmdLog[1].v, 20, "first band first")
local sawIdleBetween, sawSecond = false, false
for i = 2, #cmdLog do
  if cmdLog[i].v == -40 then
    sawSecond = true
    t.ok(sawIdleBetween, "idle asserted before second band")
    -- second band starts only after first idle held for IDLE_GAP_MS
    t.ok(cmdLog[i].at - cmdLog[i - 1].at >= P.IDLE_GAP_MS, "idle gap respected")
  elseif cmdLog[i].v == 0 and not sawSecond then
    sawIdleBetween = true
  end
end
t.ok(sawSecond, "second command sent")
t.eq(cmdLog[#cmdLog].v, 0, "ends at idle")

-- Ack hook
local acked = nil
pipe.onSent = function(p) acked = p end
pipe:press(60); drain(P.PULSE_MS + P.IDLE_GAP_MS + 30)
t.eq(acked, 60, "onSent fired with band percent")

-- Reset: forces idle immediately regardless of in-flight state, discards the
-- queue, and publishes 0/0 (fix-wave finding 1 — used by main.lua's
-- registerSystemTool `close` handler so closing mid-pulse can't leave a live
-- band asserted forever).
clock = 2000; cmdLog, argLog = {}, {}
pipe = P.new{
  now = function() return clock end,
  setCmd = function(p) cmdLog[#cmdLog + 1] = { at = clock, v = p } end,
  setArg = function(p) argLog[#argLog + 1] = { at = clock, v = p } end,
}
pipe:press(70, 40); pipe:press(30)
pipe:tick()  -- dequeues the first press, asserts it
t.ok(pipe:busy(), "busy mid-pulse before reset")
t.eq(pipe:pending(), 2, "one asserting + one queued before reset")
pipe:reset()
t.ok(not pipe:busy(), "idle immediately after reset")
t.eq(pipe:pending(), 0, "queue emptied by reset")
t.eq(cmdLog[#cmdLog].v, 0, "reset publishes cmd=0")
t.eq(argLog[#argLog].v, 0, "reset publishes arg=0")
pipe:tick()
t.eq(pipe:pending(), 0, "no queued command resurrects after reset (queue truly emptied)")

-- =====================================================================
-- Hold state machine (protocol v2, Global Constraints — exact contract)
-- =====================================================================

local function freshPipe(startClock)
  clock = startClock
  local log = {}
  local p = P.new{
    now = function() return clock end,
    setCmd = function(v) log[#log + 1] = { at = clock, v = v } end,
    setArg = function(v) end,
  }
  return p, log
end

-- ---- hold asserts immediately when the pipeline is already idle -----------
do
  local p, log = freshPipe(3000)
  t.ok(not p:busy(), "hold test: pipeline starts idle")
  local accepted = p:holdStart(40)
  t.ok(accepted, "holdStart on an idle pipeline is accepted")
  t.ok(p:busy(), "busy() true immediately once a hold asserts")
  t.eq(log[#log].v, 40, "band asserted immediately on holdStart from idle")

  -- Holds without a fixed duration: many ticks pass, nothing changes.
  for _ = 1, 20 do clock = clock + 10; p:tick() end
  t.ok(p:busy(), "hold stays asserted across many ticks (no fixed duration, unlike a pulse)")
  t.eq(log[#log].v, 40, "band stays asserted across many ticks")

  p:holdEnd()
  t.ok(not p:busy(), "holdEnd returns the pipeline to idle")
  t.eq(log[#log].v, 0, "holdEnd publishes cmd=0")
end

-- ---- hold PENDING behind an in-flight pulse (ASSERT phase) ----------------
do
  local p, log = freshPipe(4000)
  p:press(25)
  p:tick()  -- dequeues, asserts the pulse -> state "assert"
  t.eq(log[#log].v, 25, "hold-pending test: pulse asserted first")

  local accepted = p:holdStart(55)
  t.ok(accepted, "holdStart while a pulse is ASSERTing is accepted (queued as pending)")
  t.eq(log[#log].v, 25, "the pulse's own band is NOT interrupted by a pending hold")
  t.ok(p:busy(), "busy() true while the hold is merely pending (already true from the pulse)")

  -- Advance through the rest of ASSERT, then through GAP: the hold must
  -- assert the MOMENT the pipeline reaches idle, ahead of the gap->idle
  -- transition doing anything else.
  clock = clock + P.PULSE_MS  -- clears ASSERT
  p:tick()
  t.eq(log[#log].v, 0, "pulse returns to idle (gap phase) before the pending hold can assert")
  clock = clock + P.IDLE_GAP_MS  -- clears GAP
  p:tick()
  t.eq(log[#log].v, 55, "pending hold asserts the moment the pipeline reaches idle")
  t.ok(p:busy(), "busy() true once the pending hold has asserted")

  p:holdEnd()
  t.eq(log[#log].v, 0, "holdEnd on the now-asserted hold returns to idle")
  t.ok(not p:busy(), "pipeline idle after holdEnd")
end

-- ---- hold PENDING behind an in-flight pulse (GAP phase) -------------------
do
  local p, log = freshPipe(5000)
  p:press(25)
  p:tick()                       -- ASSERT
  clock = clock + P.PULSE_MS
  p:tick()                       -- -> GAP
  t.eq(log[#log].v, 0, "gap-pending test: pulse in its idle gap")

  local accepted = p:holdStart(66)
  t.ok(accepted, "holdStart while a pulse is in its GAP is accepted (queued as pending)")

  clock = clock + P.IDLE_GAP_MS
  p:tick()
  t.eq(log[#log].v, 66, "pending hold (requested during GAP) asserts once idle is reached")
  p:holdEnd()
end

-- ---- press() during a hold queues, and runs only after release ------------
do
  local p, log = freshPipe(6000)
  p:holdStart(10)
  t.eq(log[#log].v, 10, "queue-during-hold test: hold asserted")

  p:press(77)  -- a momentary/proportional press arriving mid-hold
  t.eq(p:pending(), 2, "press() during a hold queues (1 hold + 1 queued press)")
  t.eq(log[#log].v, 10, "queued press does not disturb the live hold band")

  for _ = 1, 5 do clock = clock + 10; p:tick() end
  t.eq(log[#log].v, 10, "queued press still does not run while the hold is live")

  local logLenBeforeEnd = #log
  p:holdEnd()  -- publishes idle AND resumes the queue in this same call (spec: "then queued pulses resume")
  local sawIdle, sawResume = false, false
  for i = logLenBeforeEnd + 1, #log do
    if log[i].v == 0 then sawIdle = true end
    if log[i].v == 77 then sawResume = true; t.ok(sawIdle, "the idle publish (0) precedes the resumed press (77)") end
  end
  t.ok(sawIdle, "holdEnd published cmd=0 on its way back to idle")
  t.ok(sawResume, "holdEnd's own resume immediately dequeues and asserts the queued press")
  t.eq(log[#log].v, 77, "queued press resumes and asserts once the hold ends")

  clock = clock + P.PULSE_MS
  p:tick()
  clock = clock + P.IDLE_GAP_MS
  p:tick()
  t.ok(not p:busy(), "pipeline reaches idle again after the resumed press completes")
end

-- ---- double-hold: a second holdStart while asserting is rejected ----------
do
  local p, log = freshPipe(7000)
  t.ok(p:holdStart(11), "first holdStart accepted")
  local logLenBefore = #log
  local secondAccepted = p:holdStart(22)
  t.ok(not secondAccepted, "a second holdStart while already holding returns false")
  t.eq(#log, logLenBefore, "the rejected second holdStart never touched setCmd")
  t.eq(log[#log].v, 11, "the ORIGINAL hold band is still the one asserted")
  p:holdEnd()
end

-- ---- double-hold: a second holdStart while a hold is only PENDING is
-- also rejected (one live/pending hold at a time by construction) ---------
do
  local p, log = freshPipe(7500)
  p:press(25)
  p:tick()  -- ASSERT, pulse in flight
  t.ok(p:holdStart(11), "first holdStart while a pulse is in flight is accepted (pending)")
  local secondAccepted = p:holdStart(22)
  t.ok(not secondAccepted, "a second holdStart while a hold is merely PENDING also returns false")

  -- Let the pulse finish; only the FIRST hold's band (11) must ever assert.
  clock = clock + P.PULSE_MS
  p:tick()
  clock = clock + P.IDLE_GAP_MS
  p:tick()
  t.eq(log[#log].v, 11, "only the first (accepted) pending hold's band asserts, never the rejected second")
  p:holdEnd()
end

-- ---- holdEnd on a merely-pending (never-asserted) hold converts it into a
-- queued pulse (fix-wave finding 1, Important) -- a state tap that arrives
-- and releases while a prior pulse is still in flight must still reach the
-- wire, not vanish, since main.lua's endStateHold flips the optimistic
-- display for exactly this case regardless of what the pipeline does. -----
do
  local p, log = freshPipe(8000)
  p:press(25)
  p:tick()  -- ASSERT, pulse in flight
  t.ok(p:holdStart(99), "hold requested while a pulse is in flight (pending)")
  local status = p:holdEnd()  -- released before the pending hold ever got to assert
  t.eq(status, "queued", "holdEnd on a merely-pending hold returns \"queued\"")
  t.eq(log[#log].v, 25, "converting the pending hold to a queued pulse does not disturb the in-flight pulse's own band")
  t.ok(p:busy(), "pipeline still busy: the in-flight pulse, then the newly-queued one behind it")

  clock = clock + P.PULSE_MS
  p:tick()  -- original pulse (25) -> GAP
  t.eq(log[#log].v, 0, "the original in-flight pulse still completes and idles normally")
  clock = clock + P.IDLE_GAP_MS
  p:tick()  -- original pulse -> idle, immediately dequeues the converted pulse
  t.eq(log[#log].v, 99, "the pending hold's band (99), converted to a pulse, asserts after the in-flight pulse finishes")
  t.ok(p:busy(), "busy asserting the converted pulse")

  clock = clock + P.PULSE_MS
  p:tick()
  t.eq(log[#log].v, 0, "the converted pulse returns to idle like any normal pulse")
  clock = clock + P.IDLE_GAP_MS
  p:tick()
  t.ok(not p:busy(), "pipeline reaches idle once the converted pulse's own gap elapses (a clean hold state, not stuck)")

  -- The pipeline is usable again afterward.
  t.ok(p:holdStart(44), "a fresh holdStart after a converted pending hold works normally")
  t.eq(log[#log].v, 44, "the fresh hold asserts")
  p:holdEnd()
end

-- ---- holdEnd on an ASSERTING hold still returns "asserted" (no pulse
-- conversion -- the band was already live on the wire) -----------------
do
  local p, log = freshPipe(8250)
  p:holdStart(17)
  local status = p:holdEnd()
  t.eq(status, "asserted", "holdEnd on a live hold returns \"asserted\"")
end

-- ---- holdEnd with no hold active at all is a harmless no-op, and returns
-- "noop" (fix-wave finding 1) ------------------------------------------
do
  local p, log = freshPipe(8500)
  local logLenBefore = #log
  local status = p:holdEnd()
  t.eq(status, "noop", "holdEnd with no hold active returns \"noop\"")
  t.eq(#log, logLenBefore, "holdEnd with nothing active never touches setCmd")
  t.ok(not p:busy(), "pipeline stays idle")
end

-- ---- reset() clears an asserting hold --------------------------------------
do
  local p, log = freshPipe(9000)
  p:holdStart(33)
  t.ok(p:busy(), "reset-clears-hold test: hold asserted")
  p:reset()
  t.ok(not p:busy(), "reset() clears an asserting hold")
  t.eq(log[#log].v, 0, "reset() publishes cmd=0 even though a hold was live")
  t.eq(p:pending(), 0, "reset() leaves nothing pending")
  p:tick()
  t.ok(not p:busy(), "no hold resurrects after reset")
end

-- ---- reset() clears a merely-pending hold ----------------------------------
do
  local p, log = freshPipe(9500)
  p:press(25)
  p:tick()  -- ASSERT, pulse in flight
  t.ok(p:holdStart(88), "reset-clears-pending-hold test: hold queued as pending")
  p:reset()
  t.ok(not p:busy(), "reset() immediately idles even with a pending hold and an in-flight pulse")
  t.eq(log[#log].v, 0, "reset() publishes cmd=0")

  -- Advance well past where the pending hold or the original pulse would
  -- have fired: neither must ever resurrect. Only entries logged AFTER
  -- reset() count -- the pulse legitimately asserted 25 once, earlier,
  -- before reset() ever ran.
  local logLenAfterReset = #log
  for _ = 1, 40 do clock = clock + 10; p:tick() end
  for i = logLenAfterReset + 1, #log do
    t.ok(log[i].v ~= 88, "the pending hold (88) never resurrects after reset()")
    t.ok(log[i].v ~= 25, "the original in-flight pulse (25) never resurrects after reset()")
  end
  t.ok(not p:busy(), "pipeline stays idle with nothing queued after reset()")
end

-- ---- a hold can be started again after a clean holdEnd (not a one-shot) ---
do
  local p, log = freshPipe(10000)
  p:holdStart(1)
  p:holdEnd()
  t.ok(p:holdStart(2), "a fresh holdStart after a clean holdEnd is accepted")
  t.eq(log[#log].v, 2, "the second hold's own band asserts")
  p:holdEnd()
  t.ok(not p:busy(), "idle after the second holdEnd too")
end

-- ---- Protocol v3: bank (ALT) sequencing -------------------------------
-- The robot latches the bank when the ladder value changes, and SBUS ships
-- every channel in one frame, so moving both at once is a race. A bank
-- change must therefore publish ALT first, hold the ladder RELEASED for
-- BANK_SETTLE_MS, and only then assert the rung.
do
  local clk = 0
  local cmdLog, altLog = {}, {}
  local RELEASED = -100.061
  local pipe3 = P.new{
    now = function() return clk end,
    setCmd = function(v) cmdLog[#cmdLog + 1] = { at = clk, v = v } end,
    setArg = function() end,
    setAlt = function(v) altLog[#altLog + 1] = { at = clk, v = v } end,
    idleCmd = RELEASED,
  }
  local function run(ms) local target = clk + ms; while clk < target do clk = clk + 10; pipe3:tick() end end

  -- First press ever: bank must be published, then settled, then asserted.
  pipe3:press(-85.9, 0, -100.061)   -- bank 1, rung 1
  pipe3:tick()
  t.eq(#altLog, 1, "bank change publishes ALT once")
  t.eq(altLog[1].v, -100.061, "...with the requested bank value")
  t.eq(cmdLog[#cmdLog].v, RELEASED, "ladder stays RELEASED while the bank settles")

  run(P.BANK_SETTLE_MS - 20)
  t.eq(cmdLog[#cmdLog].v, RELEASED, "ladder is STILL released before the settle elapses")
  run(40)
  t.eq(cmdLog[#cmdLog].v, -85.9, "the rung asserts once the bank has settled")

  -- Same bank again: no second ALT publish, and no settle delay.
  run(P.PULSE_MS + P.IDLE_GAP_MS + 40)
  local altCount = #altLog
  pipe3:press(-75.2, 0, -100.061)   -- same bank, different rung
  pipe3:tick()
  t.eq(#altLog, altCount, "a press on the SAME bank never re-publishes ALT")
  t.eq(cmdLog[#cmdLog].v, -75.2, "...and asserts immediately, with no settle")

  -- A different bank settles again.
  run(P.PULSE_MS + P.IDLE_GAP_MS + 40)
  pipe3:press(-85.9, 0, 7.077)      -- bank 2
  pipe3:tick()
  t.eq(#altLog, altCount + 1, "a press on a DIFFERENT bank publishes ALT again")
  t.eq(altLog[#altLog].v, 7.077, "...with bank 2's value")
  t.eq(cmdLog[#cmdLog].v, RELEASED, "ladder released again for the new bank's settle")
  run(P.BANK_SETTLE_MS + 20)
  t.eq(cmdLog[#cmdLog].v, -85.9, "bank 2's rung asserts after its settle")
end

do
  -- Idle is the INJECTED released value everywhere, never 0: after a pulse,
  -- after a hold, and after reset().
  local clk = 0
  local cmdLog = {}
  local RELEASED = -100.061
  local pipe3 = P.new{
    now = function() return clk end,
    setCmd = function(v) cmdLog[#cmdLog + 1] = v end,
    setArg = function() end,
    idleCmd = RELEASED,
  }
  local function run(ms) local target = clk + ms; while clk < target do clk = clk + 10; pipe3:tick() end end

  pipe3:press(-85.9, 0)            -- no alt: no settle
  pipe3:tick()
  run(P.PULSE_MS + 20)
  t.eq(cmdLog[#cmdLog], RELEASED, "a finished pulse returns the ladder to RELEASED, not 0")

  run(P.IDLE_GAP_MS + 20)   -- past the mandatory idle gap, back to idle
  pipe3:holdStart(11.959)
  t.eq(cmdLog[#cmdLog], 11.959, "hold asserts its rung")
  pipe3:holdEnd()
  t.eq(cmdLog[#cmdLog], RELEASED, "holdEnd returns the ladder to RELEASED")

  pipe3:press(-85.9, 0)
  pipe3:tick()
  pipe3:reset()
  t.eq(cmdLog[#cmdLog], RELEASED, "reset() publishes RELEASED")
end

do
  -- Releasing during the bank settle still reaches the robot: the rung had
  -- not asserted yet, so it becomes a queued tap on the now-parked bank.
  local clk = 0
  local cmdLog = {}
  local RELEASED = -100.061
  local pipe3 = P.new{
    now = function() return clk end,
    setCmd = function(v) cmdLog[#cmdLog + 1] = v end,
    setArg = function() end,
    setAlt = function() end,
    idleCmd = RELEASED,
  }
  local function run(ms) local target = clk + ms; while clk < target do clk = clk + 10; pipe3:tick() end end

  t.ok(pipe3:holdStart(-85.9, 7.077), "hold accepted, bank needs settling")
  t.eq(cmdLog[#cmdLog], RELEASED, "ladder released during the settle")
  t.eq(pipe3:holdEnd(), "queued", "releasing mid-settle converts the hold into a tap")
  run(P.BANK_SETTLE_MS + P.PULSE_MS)
  local sawRung = false
  for _, v in ipairs(cmdLog) do if v == -85.9 then sawRung = true end end
  t.ok(sawRung, "...and that tap actually reaches the wire")
end

t.done()
