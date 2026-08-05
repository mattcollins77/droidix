-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local A = require "announce"

local bus = A.new()
local got = {}
bus:on("pageChanged", function(d) got[#got + 1] = "a:" .. d end)
bus:on("pageChanged", function(d) got[#got + 1] = "b:" .. d end)

bus:emit("pageChanged", "sounds")
t.eq(#got, 2, "both subscribers called")
t.eq(got[1], "a:sounds", "first subscriber payload")

t.ok(bus:isEnabled("pageChanged"), "enabled by default")
bus:setEnabled("pageChanged", false)
bus:emit("pageChanged", "moods")
t.eq(#got, 2, "disabled event not delivered")
bus:setEnabled("pageChanged", true)
bus:emit("pageChanged", "moods")
t.eq(#got, 4, "re-enabled event delivered")

-- A throwing subscriber must not break emit
local after = false
bus:on("battLow", function() error("boom") end)
bus:on("battLow", function() after = true end)
bus:emit("battLow", 1)
t.ok(after, "subscriber after a throwing one still runs")

-- Emit with no subscribers is a no-op
bus:emit("neverSubscribed", nil)
t.ok(true, "emit without subscribers is safe")

t.done()
