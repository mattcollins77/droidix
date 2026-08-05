-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix telemetry logic: EMA smoothing + battery state with hysteresis.
-- Pure Lua; source acquisition lives in main.lua adapters (radio-only).
-- Min ETHOS: 26.1.0
local T = {}

function T.smoother(alpha)
  local value = nil
  return function(sample)
    if sample == nil then return value end
    if value == nil then value = sample
    else value = value + alpha * (sample - value) end
    return value
  end
end

function T.battClassifier(lowV, critV, hystV)
  local state = "ok"
  return function(volts)
    if volts == nil then return "ok" end
    if state == "critical" then
      if volts >= critV + hystV then state = "low" end
    end
    if state == "low" then
      if volts >= lowV + hystV then state = "ok" end
    end
    -- Sequential (non-exclusive) if-blocks intentionally allow same-call cascade:
    -- critical→low (recovery) followed by low→ok if warranted by single sample.
    if volts < critV then state = "critical"
    elseif volts < lowV and state == "ok" then state = "low" end
    return state
  end
end

return T
