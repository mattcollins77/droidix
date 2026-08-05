-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix visual configurator: shared-fixture parity + generator drift test
-- (Task 1, 2026-08-04-droidix-configurator, spec §5).
--
-- Two independent proofs live in this file:
--
--   1. Fixture parity: tools/configurator/fixtures/*.lua's declared verdict
--      (fixtures/manifest.lua) matches what the REAL Lua resolve chain
--      actually does with it -- commands.lua's M.define, then the SAME
--      per-page auto-placement + validation main.lua's resolveCommands runs
--      (ui/grid.lua's G.autoPlace, ui/pages.lua's PG.pagesFor, G.validate).
--      This is re-implemented standalone below (resolveVerdict()), not
--      extracted from main.lua (resolveCommands is a local function with no
--      exported seam) -- same pattern test_main_load.lua's own Theme/App/
--      Pages/Grid requires already use to check main.lua's behavior without
--      loading its full ETHOS-global-dependent surface. The JS side proves
--      the SAME verdicts against the SAME manifest (structurally -- see
--      fixtures/manifest.mjs) independently, via
--      tools/configurator/tests/test_model.mjs.
--
--   2. Generator drift: tools/gen-configurator-data.lua writes THREE
--      generated files (data/generated.mjs, fixtures/manifest.mjs,
--      fixtures/manifest.lua) from the current ui/pages.lua, ui/theme.lua,
--      commands.lua, config.lua, and its own FIXTURE_MANIFEST table.
--      Regenerating all three to a scratch directory and byte-diffing them
--      against what's committed proves neither drifted -- AND, since
--      manifest.mjs/manifest.lua are generated from the SAME source table
--      by the SAME script, this is also the proof the two manifests still
--      agree with each other (spec §5): they can't disagree without at
--      least one of them having drifted from this script's own current
--      output first.
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local Config = require "config"
local Commands = require "commands"
local Pages = require "pages"
local Grid = require "grid"

local FIXTURES_DIR = "tools/configurator/fixtures/"

-- ---- standalone re-implementation of main.lua's resolveCommands --------
-- (grouping + auto-place step only; see that file's own comment for why
-- per-page order is preserved but the flat list's overall order can change)
local function autoPlaceByPage(list)
  local byPage, order = {}, {}
  for _, d in ipairs(list) do
    local group = byPage[d.page]
    if not group then
      group = {}
      byPage[d.page] = group
      order[#order + 1] = d.page
    end
    group[#group + 1] = d
  end
  local out = {}
  for _, pageKey in ipairs(order) do
    for _, d in ipairs(Grid.autoPlace(byPage[pageKey])) do
      out[#out + 1] = d
    end
  end
  return out
end

--- resolveVerdict(cmds) -> true (valid) | false (invalid, "commandsBad" in
--- main.lua's own terms). Runs the exact same triage + pcall'd chain
--- resolveCommands does: non-table -> invalid; genuinely empty -> valid
--- (built-in seed); non-empty but not array-shaped -> invalid; else
--- commands.define + per-page G.autoPlace + PG.pagesFor + per-page
--- G.validate, all inside one pcall.
local function resolveVerdict(cmds)
  if type(cmds) ~= "table" then return false end
  if next(cmds) == nil then return true end
  if #cmds == 0 then return false end

  local ok, tbl = pcall(Commands.define, cmds)
  if not ok then return false end

  local ok2 = pcall(function()
    tbl.list = autoPlaceByPage(tbl.list)
    tbl.byId = {}
    for _, d in ipairs(tbl.list) do tbl.byId[d.id] = d end
    local pages = Pages.pagesFor(tbl)
    for _, pg in ipairs(pages) do
      Grid.validate(Pages.buttonsFor(pg.key, tbl))
    end
  end)
  return ok2
end

-- ---- fixture parity, driven by the shared manifest ----------------------
local manifest = dofile(FIXTURES_DIR .. "manifest.lua")
t.ok(type(manifest) == "table" and #manifest >= 7, "manifest.lua lists at least 7 fixtures")

for _, fx in ipairs(manifest) do
  local path = FIXTURES_DIR .. fx.file
  local f = assert(io.open(path, "r"), "could not open fixture " .. path)
  local content = f:read("*a")
  f:close()

  local cfg, derr = Config.deserialize(content)
  t.ok(cfg ~= nil, fx.file .. ": deserializes as valid Lua (" .. tostring(derr) .. ")")

  local valid = resolveVerdict(cfg.commands)
  if fx.verdict == "valid" then
    t.ok(valid, fx.file .. ": manifest says valid, the real resolve chain must accept it")
  else
    t.ok(not valid, fx.file .. ": manifest says invalid ('" .. tostring(fx.errorClass) ..
      "'), the real resolve chain must reject it (commandsBad-equivalent)")
  end
end

-- ---- Fix-wave finding 3 (Important): pre-v2 file migration parity -------
-- Deliberately NOT part of the generic manifest-driven loop above -- that
-- loop tests resolveVerdict() WITHOUT migration, mirroring main.lua's
-- resolveCommands() in isolation (every one of the 13 manifest fixtures is
-- already current-schema; several of the "invalid" ones --
-- invalid-latched-fresh.lua, invalid-old-mode-field.lua -- specifically
-- prove a raw, UNMIGRATED bad shape is rejected, which running migration
-- first would silently "fix" and turn valid, defeating their own purpose).
-- A genuine pre-v2 file is different in kind: on the radio, Config.load
-- ALWAYS runs Config.migrate() before resolveCommands ever sees a loaded
-- file (config.lua's own C.migrate comment) -- so THIS fixture's verdict is
-- checked through that same full deserialize-then-migrate-then-resolve
-- chain, proving the Lua-side twin of what the JS port's migrate()+
-- validate() now does too (tools/configurator/tests/test_model.mjs's own
-- migration tests, including a pinned-shape comparison generated straight
-- from this same fixture via this same Config.migrate call).
do
  local path = FIXTURES_DIR .. "valid-v4-migrate.lua"
  local f = assert(io.open(path, "r"), "could not open fixture " .. path)
  local content = f:read("*a")
  f:close()

  local cfg, derr = Config.deserialize(content)
  t.ok(cfg ~= nil, "valid-v4-migrate.lua: deserializes as valid Lua (" .. tostring(derr) .. ")")

  -- Sanity: the RAW pre-migration shape does NOT resolve on its own (the
  -- latched entry has no slot at all -- Commands.define rejects it) --
  -- proving this fixture genuinely NEEDS migration, not just incidentally
  -- passing resolveVerdict() already without it.
  t.ok(not resolveVerdict(cfg.commands), "valid-v4-migrate.lua: the RAW pre-migration shape does NOT resolve on its own")

  Config.migrate(cfg)
  t.ok(resolveVerdict(cfg.commands),
    "valid-v4-migrate.lua: valid on the Lua side once migrated -- the SAME chain a real Config.load would run")

  -- pageTitles migrates too (resolveVerdict only ever covers commands) --
  -- moods wins the page3 title tie-break over sliders, sounds remaps to
  -- page1, and none of the old keys survive alongside the new ones.
  t.eq(cfg.pageTitles.page1, "Sounds Custom", "valid-v4-migrate.lua: pageTitles.sounds remaps to page1")
  t.eq(cfg.pageTitles.page3, "Moods Custom", "valid-v4-migrate.lua: pageTitles moods/sliders merge onto page3, moods wins")
  t.ok(cfg.pageTitles.moods == nil and cfg.pageTitles.sliders == nil and cfg.pageTitles.sounds == nil,
    "valid-v4-migrate.lua: old pageTitles keys are gone after migration, not left alongside the new ones")
end

-- ---- generator drift test (+ the two manifests' agreement, see header) --
local function readAll(path)
  local f = assert(io.open(path, "r"), "could not open " .. path)
  local content = f:read("*a")
  f:close()
  return content
end

do
  local tmpDir = os.tmpname()
  os.remove(tmpDir)  -- os.tmpname() creates a plain FILE; we want an empty dir instead
  local mkOk = os.execute("mkdir -p '" .. tmpDir .. "'")
  t.ok(mkOk and true or false, "drift test: scratch directory created")

  -- Re-run the generator in-process (rebinding the CLI `arg` table the
  -- script reads its output-directory override from, then restoring it) --
  -- equivalent to `lua5.4 tools/gen-configurator-data.lua <tmpDir>` without
  -- spawning a subprocess.
  local savedArg = arg
  arg = { tmpDir }
  dofile("tools/gen-configurator-data.lua")
  arg = savedArg

  local outputs = {
    { fresh = tmpDir .. "/generated.mjs", committed = "tools/configurator/data/generated.mjs" },
    { fresh = tmpDir .. "/manifest.mjs", committed = "tools/configurator/fixtures/manifest.mjs" },
    { fresh = tmpDir .. "/manifest.lua", committed = "tools/configurator/fixtures/manifest.lua" },
  }
  for _, o in ipairs(outputs) do
    local freshContent = readAll(o.fresh)
    local committedContent = readAll(o.committed)
    t.eq(freshContent, committedContent,
      "drift test: " .. o.committed .. " byte-matches a fresh regeneration (re-run tools/gen-configurator-data.lua and commit if this fails)")
  end

  os.execute("rm -rf '" .. tmpDir .. "'")
end

t.done()
