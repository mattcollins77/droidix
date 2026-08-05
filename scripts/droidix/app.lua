-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix app core: boot preflight machine + page router. Pure Lua.
-- Min ETHOS: 26.1.0
local APP = {}

APP.BOOT_STATES = { "config", "sources", "telem", "announce", "done" }
APP.BOOT_DWELL_MS = 400

local Boot = {}
Boot.__index = Boot

function APP.newBoot(checks, now)
  return setmetatable({
    checks = checks, now = now,
    state = APP.BOOT_STATES[1], stateIndex = 1,
    stateSince = now(), results = {},
  }, Boot)
end

function Boot:tick()
  if self.state == "done" then return self.state end
  if self.now() - self.stateSince >= APP.BOOT_DWELL_MS then
    local check = self.checks[self.state]
    if check then
      local ok, result = pcall(check)
      local v = ok and (result == true)
      self.results[self.state] = v
    end
    self.stateIndex = self.stateIndex + 1
    self.state = APP.BOOT_STATES[self.stateIndex]
    self.stateSince = self.now()
  end
  return self.state
end

function Boot:skip()
  self.stateIndex = #APP.BOOT_STATES
  self.state = "done"
end

local Router = {}
Router.__index = Router

function APP.newRouter(pages, bus)
  local byKey = {}
  for _, p in ipairs(pages) do byKey[p.key] = p end
  return setmetatable({
    pages = pages, byKey = byKey, bus = bus,
    activeKey = pages[1].key,
  }, Router)
end

function Router:setPage(key)
  if key == self.activeKey or not self.byKey[key] then return end
  self.activeKey = key
  self.bus:emit("pageChanged", key)
end

function Router:activePage()
  return self.byKey[self.activeKey]
end

return APP
