-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local APP = require "app"
local A = require "announce"
local PG = require "pages"

-- Boot machine
local clock = 0
local telemOk = false
local boot = APP.newBoot({
  config = function() return true end,
  sources = function() return true end,
  telem = function() return telemOk end,
}, function() return clock end)

t.eq(boot.state, "config", "boot starts at config")
boot:tick()
t.eq(boot.state, "config", "dwell holds state")
clock = 450; boot:tick()
t.eq(boot.state, "sources", "advances after dwell")
t.eq(boot.results.config, true, "config check recorded")
clock = 900; boot:tick()
clock = 1350; boot:tick()
t.eq(boot.state, "announce", "telem failure does not halt boot")
t.eq(boot.results.telem, false, "telem failure recorded")
clock = 1800; boot:tick()
t.eq(boot.state, "done", "boot completes")

-- Skip
clock = 0
local boot2 = APP.newBoot({ config = function() return true end,
                            sources = function() return true end,
                            telem = function() return true end },
                          function() return clock end)
boot2:skip()
t.eq(boot2.state, "done", "skip jumps to done")

-- Throw handling (pcall wrapping)
clock = 0
local boot3 = APP.newBoot({ config = function() error("boom") end,
                            sources = function() return true end,
                            telem = function() return true end },
                          function() return clock end)
t.eq(boot3.state, "config", "boot starts at config")
boot3:tick()
t.eq(boot3.state, "config", "dwell holds state")
clock = 450; boot3:tick()
t.eq(boot3.results.config, false, "throwing check recorded as false")
t.eq(boot3.state, "sources", "throw does not halt boot")
clock = 900; boot3:tick()
clock = 1350; boot3:tick()
clock = 1800; boot3:tick()
t.eq(boot3.state, "done", "boot completes despite throw")

-- Router
local bus = A.new()
local emitted = {}
bus:on("pageChanged", function(k) emitted[#emitted + 1] = k end)
local router = APP.newRouter(PG.pages(), bus)
t.eq(router.activeKey, "page1", "starts on first page")
router:setPage("page3")
t.eq(router.activeKey, "page3", "page switches")
t.eq(emitted[1], "page3", "pageChanged emitted")
router:setPage("page3")
t.eq(#emitted, 1, "re-selecting active page is a no-op")
router:setPage("bogus")
t.eq(router.activeKey, "page3", "unknown key ignored")
t.eq(router:activePage().title, "Extras", "activePage resolves")

t.done()
