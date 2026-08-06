-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix visual configurator: generated-data snapshot writer (Task 1,
-- 2026-08-04-droidix-configurator). Host-only tool, run with lua5.4:
--
--   /opt/homebrew/opt/lua@5.4/bin/lua5.4 tools/gen-configurator-data.lua
--
-- (from the repo root; an optional first CLI arg overrides the output
-- DIRECTORY for all three files below (each keeps its own basename inside
-- it) -- used by tests/test_configurator_fixtures.lua's drift test to
-- regenerate to a scratch location and byte-diff every one of them against
-- its committed counterpart. That directory must already exist; this script
-- only opens files inside it, it never creates directories).
--
-- Loads the SAME modules the radio runs (host-style require, identical
-- package.path convention to tests/*.lua) and writes THREE generated files:
--
--   tools/configurator/data/generated.mjs      -- palette/grid constants +
--                                                  default command snapshot
--   tools/configurator/fixtures/manifest.mjs   -- shared fixture manifest
--   tools/configurator/fixtures/manifest.lua   -- ...its Lua twin
--
-- so tools/configurator/lib/*.mjs never hand-types a value that could drift
-- from ui/pages.lua, ui/theme.lua, scripts/droidix/commands.lua, or
-- scripts/droidix/config.lua -- AND so the fixture manifest the JS test
-- suite reads (tests/test_model.mjs) and the one the Lua test suite reads
-- (tests/test_configurator_fixtures.lua) can never silently fork: both are
-- generated from the SAME FIXTURE_MANIFEST table below, by the SAME script,
-- so the drift test that catches data/generated.mjs going stale (re-run
-- this script, commit the result) also IS the proof the two manifests still
-- agree with each other (spec §5) -- they can't drift from each other
-- without drifting from this script's own committed output first.
--
-- Deterministic by construction: every table below is walked with keys
-- SORTED the same way config.lua's own serializer sorts them
-- (`tostring(a) < tostring(b)`), never via raw `pairs()` order (which Lua
-- does not guarantee stable across runs/builds) -- two runs against the same
-- source tree always produce byte-identical output.
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;" .. package.path

local Config = require "config"
local Commands = require "commands"
local Pages = require "pages"
local Grid = require "grid"
local Theme = require "theme"

-- ---- gather the source data -------------------------------------------

-- Theme.palette() needs an lcdLike with an RGB(r, g, b) color constructor;
-- the real one (main.lua's `lcd.RGB`) packs r,g,b into a simulator color
-- int. Handing it a substitute that instead returns a CSS-ready "#rrggbb"
-- hex string is a lossless re-encoding of the exact same r,g,b inputs --
-- the JS preview wants hex strings, not packed simulator ints.
local function hex(r, g, b)
  return string.format("#%02x%02x%02x", r, g, b)
end
local pal = Theme.palette({ RGB = hex })

local palette = {}
for k, v in pairs(pal) do
  if k ~= "faces" then palette[k] = v end
end
local faces = pal.faces

-- Curated grid/button geometry constants (Task 1 needs COLS/ROWS/GUTTER for
-- geometry.mjs's G.cellRect/G.validate port; the rest are the shape
-- constants Task 2's preview renderer will need next -- all read directly
-- off Grid/Theme, never hand-typed here).
local gridConsts = {
  COLS = Grid.COLS,
  ROWS = Grid.ROWS,
  GUTTER = Theme.GUTTER,
  GUTTER_COMPACT = Theme.GUTTER_COMPACT,
  MIN_CELL_H = Theme.MIN_CELL_H,
  STRIP_H = Theme.STRIP_H,
  -- RAIL_H (Theme.RAIL_H) is deliberately NOT curated here any more (Task 4,
  -- 2026-08-04-droidix-protocol-v2 docs pass): it was kept in this snapshot
  -- only because geometry.mjs's gapFor() used to subtract it before the
  -- Task 2b/3 rail-removal fix (see that function's own comment, and
  -- theme.lua's TH.RAIL_H comment) -- nothing in tools/configurator/lib/*.mjs
  -- has read gridConsts.RAIL_H since that fix landed (verified: `grep -rn
  -- '\.RAIL_H' tools/configurator/lib` matches zero live reads, only
  -- comments). Theme.RAIL_H ITSELF stays defined in theme.lua, legacy-marked,
  -- same "kept, not deleted" convention as its sibling rail constants
  -- (RAIL_TEXT_DY, RAIL_SEP_INSET, TAB_INDICATOR_H) -- this is only about
  -- no longer exporting it into the generated JS snapshot nothing reads.
  SCREEN_W = Theme.SCREEN_W,
  SCREEN_H = Theme.SCREEN_H,
  BEZEL_INSET = Theme.BEZEL_INSET,
  BEZEL_RADIUS = Theme.BEZEL_RADIUS,
  FACE_RADIUS = Theme.FACE_RADIUS,
  BTN_RADIUS = Theme.BTN_RADIUS,
  GEAR_SLOT_W = Theme.GEAR_SLOT_W,
  -- Button-look shape constants (2026-08-05): the preview renderer draws
  -- the chamfered/outlined plates with the SAME numbers ui/components.lua
  -- uses, so "what the configurator shows" and "what the radio draws" stay
  -- one source of truth rather than two hand-synced literals.
  BEZEL_CHAMFER = Theme.BEZEL_CHAMFER,
  FACE_CHAMFER = Theme.FACE_CHAMFER,
  OUTLINE_W = Theme.OUTLINE_W,
  OUTLINE_W_THICK = Theme.OUTLINE_W_THICK,
  SHEEN_MAX_H = Theme.SHEEN_MAX_H,
  SHEEN_INSET = Theme.SHEEN_INSET,
  GLOSS_FRAC = Theme.GLOSS_FRAC,
  GLOSS_INSET = Theme.GLOSS_INSET,
  GLOSS_TOP = Theme.GLOSS_TOP,
  KEYLINE_W = Theme.KEYLINE_W,
  -- Strip position (2026-08-05): the preview must place the status strip
  -- where the radio does, or the editor lies about the layout.
  STRIP_AT_BOTTOM = Theme.STRIP_AT_BOTTOM,
}

-- The enum lists the configurator's own Button-look selects are built
-- from -- generated, so a style added in theme.lua can never be missing
-- from the picker (or offered by it before the radio understands it).
local lookOptions = {
  BTN_STYLES = Theme.BTN_STYLES,
  OUTLINE_WIDTHS = Theme.OUTLINE_WIDTHS,
  OUTLINE_BGS = Theme.OUTLINE_BGS,
}

-- The wire protocol the configurator has to agree with: how many buttons
-- fit, how they divide into banks, and the exact SBUS values the radio
-- sends. model.mjs derives its own MAX_SLOTS from this rather than
-- hand-typing a second copy, and the Button pane reads the ladder/bank
-- numbers straight out of it to show what a slot will transmit.
local protocol = {
  SLOTS_PER_BANK = Commands.SLOTS_PER_BANK,
  BANKS = Commands.BANKS,
  MAX_SLOTS = Commands.MAX_SLOTS,
  FEEDBACK_BIT_MAX = Commands.FEEDBACK_BIT_MAX,
  LADDER_SBUS = Commands.LADDER_SBUS,
  RELEASED_SBUS = Commands.RELEASED_SBUS,
  ALT_SBUS = Commands.ALT_SBUS,
}

-- The full default cfg a fresh model actually gets: Config.defaults()'s own
-- `commands = {}` means "seed from Pages.defaultCommands() on first
-- create()" (main.lua's resolveCommands, config.lua's own header comment) --
-- model.mjs's newDefault() wants that already-seeded shape (what a user
-- actually sees/edits), not the empty placeholder.
local defaults = Config.defaults()
defaults.commands = Pages.defaultCommands()

-- Sorted array of the five valid per-command face/color names
-- (commands.lua's M.COLOR_NAMES, a set -- sort for determinism).
local colorNames = {}
for name in pairs(Commands.COLOR_NAMES) do colorNames[#colorNames + 1] = name end
table.sort(colorNames)

-- Full page catalog (includes "settings", which PG.pagesFor deliberately
-- excludes from the per-model router list -- pageMeta is the general
-- lookup table, not that filtered list).
local pageMeta = Pages.pages()

-- Icon base names the config-facing `color`/`icon` fields may reference:
-- every "<name>-32.png"/"<name>-48.png" mask pair under scripts/droidix/
-- icons, deduped down to its base name (main.lua appends "-32"/"-48" itself
-- and picks whichever size fits -- ui/pages.lua's own comment). The
-- "-32"/"-48" suffix requirement naturally excludes the two files that
-- don't follow that naming convention: droidix.png (the tool/widget
-- registration icon, not a per-button icon) and droidix-emblem.png (the
-- fixed-size boot-screen bitmap, drawBitmap-loaded, never a mask) -- no
-- special-case exclusion needed beyond the pattern match itself.
local function listIconNames()
  local p = assert(io.popen("ls scripts/droidix/icons"), "could not list scripts/droidix/icons")
  local seen, names = {}, {}
  for line in p:lines() do
    local base = line:match("^(.+)%-32%.png$") or line:match("^(.+)%-48%.png$")
    if base and not seen[base] then
      seen[base] = true
      names[#names + 1] = base
    end
  end
  p:close()
  table.sort(names)
  return names
end
local iconNames = listIconNames()

-- Shared fixture manifest (spec §5): the canonical list driving BOTH
-- fixtures/manifest.mjs (tools/configurator/tests/test_model.mjs) and
-- fixtures/manifest.lua (tests/test_configurator_fixtures.lua) below --
-- see this file's own header comment on why generating both from here is
-- what proves they agree. `errorClass` is the FIRST error class
-- lib/model.mjs's validate() reports for an invalid fixture (see
-- lib/geometry.mjs / lib/model.mjs's own header comments for the class
-- vocabulary) -- every invalid fixture here is crafted to trip exactly one
-- violation, so this is unambiguous. Add a new fixture by: (1) writing the
-- .lua file itself (Config.serialize'd, same convention as every fixture
-- here), (2) adding its row here, (3) re-running this script.
local FIXTURE_MANIFEST = {
  { file = "valid-default.lua", verdict = "valid" },
  { file = "valid-custom.lua", verdict = "valid" },
  { file = "invalid-overlap.lua", verdict = "invalid", errorClass = "overlap" },
  { file = "invalid-slot-dupe.lua", verdict = "invalid", errorClass = "duplicate-slot" },
  { file = "invalid-color.lua", verdict = "invalid", errorClass = "color" },
  { file = "invalid-page.lua", verdict = "invalid", errorClass = "page" },
  { file = "invalid-wrap.lua", verdict = "invalid", errorClass = "wrap" },
  -- Protocol v2 (2026-08-04-droidix-protocol-v2, Task 3): new invalid
  -- classes introduced by the v2 schema (kinds/feedbackBit/label/page
  -- rename) -- see each fixture file's own minimal single-violation
  -- content; errorClass values match model.mjs's validate()/defineCommands
  -- exactly (commands.lua's M.define own error() message classes).
  { file = "invalid-latched-fresh.lua", verdict = "invalid", errorClass = "kind-latched" },
  { file = "invalid-feedbackbit-dupe.lua", verdict = "invalid", errorClass = "feedback-bit-dupe" },
  { file = "invalid-feedbackbit-range.lua", verdict = "invalid", errorClass = "feedback-bit-range" },
  { file = "invalid-old-mode-field.lua", verdict = "invalid", errorClass = "mode-field" },
  { file = "invalid-label-with-slot.lua", verdict = "invalid", errorClass = "label-field" },
  -- Distinct from invalid-page.lua's own "unknown page entirely" case: this
  -- fixture references a RETIRED pre-v5 page key ("sounds") that a fresh
  -- (non-migrated) config may no longer use -- same errorClass ("page"),
  -- deliberately different, more meaningful scenario per this task's brief.
  { file = "invalid-bad-page-key.lua", verdict = "invalid", errorClass = "page" },
}

-- ---- deterministic Lua-value -> JS-literal serializer ------------------

local toJs

local function jsonString(s)
  local out = { '"' }
  for i = 1, #s do
    local b = s:byte(i)
    local c = s:sub(i, i)
    if c == '"' or c == "\\" then
      out[#out + 1] = "\\" .. c
    elseif b == 10 then
      out[#out + 1] = "\\n"
    elseif b == 13 then
      out[#out + 1] = "\\r"
    elseif b == 9 then
      out[#out + 1] = "\\t"
    elseif b < 32 then
      out[#out + 1] = string.format("\\u%04x", b)
    else
      out[#out + 1] = c
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

-- true (+count) iff every key is a positive integer and the key set is
-- exactly {1..count} -- i.e. a plain Lua array with no holes/extra map keys.
local function arrayShape(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" or k % 1 ~= 0 or k < 1 then return false end
    n = n + 1
  end
  for i = 1, n do
    if t[i] == nil then return false end
  end
  return true, n
end

local function toJsScalar(v, indent)
  local tv = type(v)
  if tv == "number" or tv == "boolean" then
    return tostring(v)
  elseif tv == "string" then
    return jsonString(v)
  elseif tv == "table" then
    return toJs(v, indent)
  else
    error("cannot emit JS literal for type: " .. tv)
  end
end

function toJs(t, indent)
  local nextIndent = indent .. "  "
  local isArray, n = arrayShape(t)
  if isArray then
    if n == 0 then return "[]" end
    local parts = {}
    for i = 1, n do
      parts[#parts + 1] = nextIndent .. toJsScalar(t[i], nextIndent)
    end
    return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
  else
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    if #keys == 0 then return "{}" end
    local parts = {}
    for _, k in ipairs(keys) do
      parts[#parts + 1] = nextIndent .. jsonString(tostring(k)) .. ": " .. toJsScalar(t[k], nextIndent)
    end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
  end
end

-- ---- assemble + write ---------------------------------------------------

local function writeFile(outPath, content)
  local f, err = io.open(outPath, "w")
  if not f then
    io.stderr:write("gen-configurator-data: could not open " .. outPath .. " for writing: " .. tostring(err) .. "\n")
    os.exit(1)
  end
  f:write(content)
  f:close()
  print("wrote " .. outPath)
end

local outDir = arg[1]
local genPath = outDir and (outDir .. "/generated.mjs") or "tools/configurator/data/generated.mjs"
local manifestJsPath = outDir and (outDir .. "/manifest.mjs") or "tools/configurator/fixtures/manifest.mjs"
local manifestLuaPath = outDir and (outDir .. "/manifest.lua") or "tools/configurator/fixtures/manifest.lua"

local genLines = {
  "// GENERATED — run tools/gen-configurator-data.lua",
  "// Do not hand-edit. Snapshot of Droidix's Lua-side palette/grid constants",
  "// and default command set (ui/pages.lua, ui/theme.lua,",
  "// scripts/droidix/commands.lua, scripts/droidix/config.lua). Regenerate",
  "// after changing any of those; tests/test_configurator_fixtures.lua's",
  "// drift test fails the Lua suite if this file no longer matches.",
  "",
  "export const palette = " .. toJs(palette, "") .. ";",
  "",
  "export const faces = " .. toJs(faces, "") .. ";",
  "",
  "export const gridConsts = " .. toJs(gridConsts, "") .. ";",
  "export const lookOptions = " .. toJs(lookOptions, "") .. ";",
  "",
  "export const protocol = " .. toJs(protocol, "") .. ";",
  "",
  "export const colorNames = " .. toJs(colorNames, "") .. ";",
  "",
  "export const pageMeta = " .. toJs(pageMeta, "") .. ";",
  "",
  "export const iconNames = " .. toJs(iconNames, "") .. ";",
  "",
  "export const defaults = " .. toJs(defaults, "") .. ";",
  "",
}
writeFile(genPath, table.concat(genLines, "\n"))

local manifestJsLines = {
  "// GENERATED — run tools/gen-configurator-data.lua",
  "// Do not hand-edit. Shared fixture manifest (spec §5): one canonical",
  "// list (this script's own FIXTURE_MANIFEST table) drives BOTH this JS",
  "// array (tools/configurator/tests/test_model.mjs) and fixtures/",
  "// manifest.lua (tests/test_configurator_fixtures.lua) -- the drift test",
  "// proves they agree by regenerating both from that same source and",
  "// byte-diffing each against its committed file.",
  "",
  "export const fixtures = " .. toJs(FIXTURE_MANIFEST, "") .. ";",
  "",
}
writeFile(manifestJsPath, table.concat(manifestJsLines, "\n"))

local manifestLuaText = table.concat({
  "-- GENERATED — run tools/gen-configurator-data.lua",
  "-- Do not hand-edit. Lua twin of fixtures/manifest.mjs -- see that",
  "-- file's header comment; both are generated from the same source table.",
  "return " .. Config.serialize(FIXTURE_MANIFEST),
  "",
}, "\n")
writeFile(manifestLuaPath, manifestLuaText)
