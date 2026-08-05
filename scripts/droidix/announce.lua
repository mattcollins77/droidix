-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix event bus. Pure Lua. Events: driveEnabled, driveDisabled, battLow,
-- battCritical, pageChanged, modeChanged, bootDone.
-- Min ETHOS: 26.1.0
local A = {}
A.__index = A

function A.new()
  return setmetatable({ subs = {}, disabled = {} }, A)
end

function A:on(event, fn)
  local list = self.subs[event]
  if not list then list = {}; self.subs[event] = list end
  list[#list + 1] = fn
end

function A:setEnabled(event, on)
  self.disabled[event] = (not on) or nil
end

function A:isEnabled(event)
  return not self.disabled[event]
end

function A:emit(event, data)
  if self.disabled[event] then return end
  local list = self.subs[event]
  if not list then return end
  for i = 1, #list do
    pcall(list[i], data)
  end
end

return A
