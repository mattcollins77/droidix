-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local T = require "telem"

-- EMA smoother
local s = T.smoother(0.5)
t.eq(s(nil), nil, "nil before first sample")
t.near(s(10), 10, 0.001, "first sample initializes")
t.near(s(20), 15, 0.001, "ema blends")
t.near(s(nil), 15, 0.001, "nil sample holds value")

-- Battery classifier with hysteresis
local c = T.battClassifier(11.1, 10.5, 0.1)
t.eq(c(12.6), "ok", "full battery ok")
t.eq(c(11.05), "low", "below low threshold")
t.eq(c(11.15), "low", "within hysteresis stays low")
t.eq(c(11.25), "ok", "above low+hyst recovers")
t.eq(c(10.4), "critical", "below critical")
t.eq(c(10.55), "critical", "within hysteresis stays critical")
t.eq(c(10.7), "low", "recovers to low, not ok")
t.eq(c(nil), "ok", "missing telemetry never alarms")

-- Regression: hysteresis memory preserved across telemetry dropout
local d = T.battClassifier(11.1, 10.5, 0.1)
t.eq(d(11.05), "low", "dropout scenario: drive to low")
t.eq(d(nil), "ok", "dropout scenario: nil returns ok")
t.eq(d(11.15), "low", "dropout scenario: 11.15V stays low (hysteresis memory preserved)")
t.eq(d(11.25), "ok", "dropout scenario: 11.25V recovers to ok")

t.done()
