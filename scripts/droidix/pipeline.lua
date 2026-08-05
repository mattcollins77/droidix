-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix command pipeline: queue + pulse state machine. Pure Lua, tick-driven.
-- States: idle -> assert (PULSE_MS at band) -> gap (IDLE_GAP_MS at idle) -> idle.
--
-- Protocol v2 (2026-08-04-droidix-protocol-v2, Global Constraints): adds a
-- FIFTH state, "hold", for a state-kind command's press-duration assertion
-- (TOUCH_START..TOUCH_END -- Task 2 wires the actual touch events; this
-- module only owns the generic hold state machine). Exact contract, test-
-- pinned:
--   pipe:holdStart(band) -> if a pulse is in ASSERT/GAP, the hold is
--     PENDING and asserts the moment the pipeline next reaches idle (ahead
--     of anything already queued -- a hold takes priority the instant idle
--     is reached); otherwise (pipeline already idle) it asserts
--     immediately. Returns true if the hold was accepted (asserted now or
--     queued pending), false if a hold was ALREADY requested (asserting OR
--     merely pending) -- "holds never queue behind each other" (spec §2):
--     only one live/pending hold at a time by construction. The caller
--     (main.lua, Task 2) gives reject haptic on a false return.
--   pipe:holdEnd() -> if a hold is currently asserting, publishes idle
--     (0/0) and immediately resumes anything queued behind it (mirroring
--     the gap->idle->tick() cascade below); returns "asserted". If a hold
--     was only PENDING (never got to assert because a prior pulse was still
--     in flight when TOUCH_END already arrived), the pending request is NOT
--     simply dropped (fix-wave finding 1, Important: a caller's optimistic
--     UI flip -- main.lua's endStateHold -- fires on tap-classified release
--     regardless of pipeline state, so silently dropping this would let the
--     SCREEN show engaged while nothing was ever sent over the wire) --
--     instead it's converted into a normal queued pulse of that same band
--     (press(band, 0)), which asserts once the pipeline reaches idle behind
--     whatever's already in flight, same as any other queued press; returns
--     "queued". A no-op ("noop") with no hold active at all.
--   press() during a hold: unaffected -- it already just enqueues
--     regardless of state, so a momentary/proportional press arriving
--     while state=="hold" queues and runs only after holdEnd() returns the
--     pipeline to idle.
--   busy(): already `state ~= "idle"`, which covers a pending hold for
--     free -- holdStart only ever sets holdPending while state is
--     "assert"/"gap" (both already busy), and busy() picks up "hold"
--     itself once asserted.
--   reset(): clears any pending/asserting hold too (see its own comment).
-- Min ETHOS: 26.1.0
local P = {}
P.__index = P

P.PULSE_MS = 150     -- ~15 SBUS frames asserted -- comfortably under the
                     -- robot's own recommended ~400ms tap/hold classify
                     -- threshold (main.lua's HOLD_CLASSIFY_MS mirrors that
                     -- same number for its local optimistic guess), so a
                     -- queued pulse this short is indistinguishable on the
                     -- wire from a genuine tap -- see holdEnd()'s pending-
                     -- hold-to-pulse conversion below (fix-wave finding 1).
P.IDLE_GAP_MS = 100  -- idle held between pulses so the robot sees idle->band->idle

function P.new(deps)
  return setmetatable({
    now = deps.now, setCmd = deps.setCmd, setArg = deps.setArg,
    queue = {}, head = 1, tail = 0,
    state = "idle", stateSince = 0,
    current = nil, onSent = nil,
    holdPending = nil,  -- band percent staged while a pulse finishes ahead of it, or nil
    holdBand = nil,     -- the band percent currently asserted via hold (state=="hold"), or nil
  }, P)
end

function P:press(bandPercent, argPercent)
  self.tail = self.tail + 1
  self.queue[self.tail] = { band = bandPercent, arg = argPercent or 0 }
end

function P:pending()
  local queued = self.tail - self.head + 1
  if self.state ~= "idle" then queued = queued + 1 end
  return queued
end

function P:busy() return self.state ~= "idle" end

-- Immediately asserts `bandPercent` via the hold state (internal -- called
-- either directly from holdStart (pipeline already idle) or from tick()'s
-- idle branch once a pending hold's prerequisite pulse has finished).
function P:assertHoldNow(bandPercent)
  self.setCmd(bandPercent)
  self.setArg(0)
  self.state, self.stateSince = "hold", self.now()
  self.holdBand = bandPercent
end

-- See this file's header comment for the full contract.
function P:holdStart(bandPercent)
  if self.state == "hold" or self.holdPending ~= nil then
    return false  -- a hold is already asserting or already pending -- reject
  end
  if self.state == "idle" then
    self:assertHoldNow(bandPercent)
  else
    self.holdPending = bandPercent  -- asserts once the in-flight pulse reaches idle (tick())
  end
  return true
end

-- See this file's header comment for the full contract. Returns "asserted",
-- "queued", or "noop" (fix-wave finding 1) so a caller CAN distinguish them,
-- though main.lua's own endStateHold doesn't need to branch on it today --
-- its optimistic UI flip is already correct for both cases, now that
-- "queued" actually reaches the wire (see that function's own comment).
function P:holdEnd()
  if self.state == "hold" then
    self.setCmd(0)
    self.setArg(0)
    self.state, self.stateSince = "idle", self.now()
    self.holdBand = nil
    self:tick()  -- resume any queued pulse immediately (same tick), mirroring gap's own self:tick() call
    return "asserted"
  elseif self.holdPending ~= nil then
    -- The hold never got to assert -- a prior pulse was still ASSERT/GAP
    -- when TOUCH_START arrived, and TOUCH_END has now arrived before that
    -- pulse finished letting the hold begin. Convert it into a normal
    -- queued pulse of the same band (see P.PULSE_MS's own comment for why a
    -- pulse this short reads as a tap on the wire) rather than discarding it
    -- -- main.lua's endStateHold flips its optimistic display for exactly
    -- this case (tap-classified release), so the wire must actually carry
    -- the tap for that flip to be truthful.
    local band = self.holdPending
    self.holdPending = nil
    self:press(band, 0)
    return "queued"
  end
  return "noop"
end

-- Force idle immediately, discarding any queued/in-flight command AND any
-- pending/asserting hold, and publish idle (0/0) through the same setCmd/
-- setArg the tool's outputs are fed through. Used by main.lua's
-- registerSystemTool `close` handler so a tool closed mid-pulse (or
-- mid-hold) never leaves a live band asserted indefinitely.
function P:reset()
  self.queue, self.head, self.tail = {}, 1, 0
  self.current = nil
  self.holdPending = nil
  self.holdBand = nil
  self.state, self.stateSince = "idle", self.now()
  self.setCmd(0)
  self.setArg(0)
end

function P:tick()
  local nowMs = self.now()
  if self.state == "idle" then
    if self.holdPending ~= nil then
      local band = self.holdPending
      self.holdPending = nil
      self:assertHoldNow(band)
      return
    end
    if self.head <= self.tail then
      self.current = self.queue[self.head]
      self.queue[self.head] = nil
      self.head = self.head + 1
      self.setCmd(self.current.band)
      self.setArg(self.current.arg)
      self.state, self.stateSince = "assert", nowMs
    end
  elseif self.state == "assert" then
    if nowMs - self.stateSince >= P.PULSE_MS then
      self.setCmd(0)
      self.setArg(0)
      self.state, self.stateSince = "gap", nowMs
    end
  elseif self.state == "gap" then
    if nowMs - self.stateSince >= P.IDLE_GAP_MS then
      if self.onSent then self.onSent(self.current.band) end
      self.current = nil
      self.state = "idle"
      self:tick()  -- start next queued pulse (or a pending hold) this same tick
    end
  end
  -- state == "hold": nothing time-based here; stays asserted until an
  -- explicit holdEnd() call (external, driven by TOUCH_END -- Task 2).
end

return P
