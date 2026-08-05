-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix host-test helper. Plain Lua 5.4, no dependencies.
local t = { count = 0 }

function t.eq(got, want, msg)
  t.count = t.count + 1
  if got ~= want then
    error(string.format("%s: expected %s, got %s",
      msg or "eq failed", tostring(want), tostring(got)), 2)
  end
end

function t.ok(cond, msg)
  t.count = t.count + 1
  if not cond then error(msg or "ok failed", 2) end
end

function t.near(got, want, eps, msg)
  t.count = t.count + 1
  if type(got) ~= "number" or math.abs(got - want) > eps then
    error(string.format("%s: expected %s ±%s, got %s",
      msg or "near failed", tostring(want), tostring(eps), tostring(got)), 2)
  end
end

function t.done()
  print(string.format("OK (%d assertions)", t.count))
end

return t
