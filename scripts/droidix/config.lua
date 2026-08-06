-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix config: versioned schema, Lua-literal serialization, migration, safe IO.
-- Pure Lua; file/model APIs are injected (io_, model_).
-- Min ETHOS: 26.1.0
local C = {}

-- v4 (Task 2, grid-UI): ui/pages.lua's default command defs gain explicit
-- grid placement fields (at/w/h, validated by the new ui/grid.lua). This
-- doesn't change config.lua's own shape at all -- placements live on the
-- command defs, not in the config schema -- so, like v1->v2 and v2->v3
-- before it, this is a straight version-number bump; C.migrate()'s
-- fillMissing() already carries any pre-v4 file forward correctly.
--
-- Task 4 (grid-UI) deliberately does NOT bump this to v5 for the new
-- sources.pageSwitch default (below): unlike the at/w/h and
-- commands-array additions that earned v2/v3/v4 bumps, fillMissing() is
-- NOT version-gated at all -- it recursively fills ANY key present in
-- C.defaults() but absent from the loaded table, on every C.migrate() call,
-- regardless of the input's stamped version. A single new default key on an
-- already-versioned nested table (sources) needs no version marker to be
-- picked up correctly; the version number here is a human-facing changelog
-- convenience, not a functional migration gate.
--
-- Task 2 (arcade visual system, 2026-08-04-droidix-arcade) deliberately does
-- NOT bump this to v5 for the new per-command `color` field (ui/pages.lua's
-- seeded defaults; validated in commands.lua's M.define()) either, for a
-- sharper reason than the pageSwitch case above: fillMissing() (below) only
-- ever fills missing KEYS on config.lua's own top-level/nested tables
-- (channels, batt, sources, ...) -- it has no concept of "per-array-entry
-- defaults" and never reaches INTO cfg.commands' individual entries at all.
-- An empty cfg.commands is wholesale reseeded from Pages.defaultCommands()
-- instead (main.lua's resolveCommands), so there is no migration path a
-- version bump could gate here in the first place -- an old on-disk entry
-- with no `color` key simply omits it forever, exactly like `icon` (Task 5)
-- before it; main.lua's kind-based fallback (faceNameFor) covers that at
-- render time, not a config-load-time migration.
--
-- v5 (2026-08-04-droidix-protocol-v2, Task 1): DOES earn a real bump,
-- unlike the two cases just above -- unlike a merely-missing key,
-- fillMissing() can't touch this one at all: an old-format command entry
-- HAS a value at cmd.kind ("latched") and at cmd.mode/cmd.modeValue, so
-- there's nothing "missing" for fillMissing's own pairs()-walk to fill in;
-- the value itself has to be rewritten. See migrateLatchedCommands() below
-- for that rewrite (kind="latched"->"state", drop mode/modeValue/
-- toggleBit) -- it runs unconditionally inside C.migrate(), not gated on
-- the input's own stamped version, since a latched entry is recognized by
-- VALUE, not by version number. Page-key remapping (sounds->page1, etc.) is
-- a SEPARATE migration step Task 2 owns, deliberately NOT done here --
-- C.migrate()'s own comment documents why this stays a chain of small,
-- independent steps rather than one growing function.
C.VERSION = 6

-- Protocol v2 (spec §2, Task 1): CH9/CH10 (the old ModeA/ModeB channels) are
-- FREED -- main.lua no longer registers DroidixModeA/DroidixModeB sources at
-- all (Task 2), so a stored channel NUMBER for them is dead config surface
-- with nothing left to inform (channels.cmd/arg are themselves purely
-- informational too -- read by nobody in main.lua's own logic, just
-- user-facing documentation of which channel they've mapped the mix to in
-- ETHOS's own native mixer). Dropped from C.defaults() going forward; an
-- OLD on-disk file that still carries channels.modeA/modeB is left with
-- those harmless stale keys (fillMissing only ever ADDS missing keys, never
-- strips extras) -- functionally inert, not worth a dedicated migration step.
function C.defaults()
  return {
    version = C.VERSION,
    -- Protocol v3: `alt` is the bank channel (CH16 by default).
    channels = { cmd = 7, arg = 8, alt = 16 },
    batt = { low = 11.1, critical = 10.5, hyst = 0.1 },
    announce = {},        -- event name -> false to disable (absent = enabled)
    debugOverlay = false,
    -- Button look (2026-08-05): "chamfer" (filled hull plate, the default),
    -- "outline" (dark plate ringed in the command's colour) or "round" (the
    -- original arcade cap). Purely cosmetic -- an unknown value falls back
    -- to the theme's own default rather than failing the load, so a
    -- hand-edited typo can never brick the console (main.lua's
    -- applyButtonStyle). fillMissing() carries it onto older files with no
    -- version bump, same as every other additive key here.
    buttonStyle = "chamfer",
    -- Outline-style options, ignored by the other styles. outlineWidth:
    -- "thin" (hairline ring) or "thick" (double). outlineBg: the plate
    -- behind the ring -- "hull"/"panel"/"card" neutrals, or "match" for a
    -- darkened wash of each button's OWN colour. Both validated against
    -- ui/theme.lua's own lists at paint time, same fall-back-to-default
    -- rule as buttonStyle.
    -- How long a held command keeps transmitting after the radio stops
    -- hearing from your finger (2026-08-05). ETHOS stops reporting a touch
    -- once it becomes a long press and never sends the release, so this is
    -- the only bound on a hold. Shorter = a released command stops sooner;
    -- longer = longer holds are possible. Anything outside 500..15000 falls
    -- back to main.lua's own default rather than being trusted.
    holdTimeoutMs = 1500,
    outlineWidth = "thin",
    outlineBg = "card",
    bandOverrides = {},   -- command id -> percent, for field recalibration
    -- Task 4 (grid-UI): pageSwitch has no sensible non-empty built-in
    -- placeholder (unlike batt1/batt2/rssi/drive above, which all name a
    -- real telemetry/switch channel that plausibly exists) -- "" is the
    -- explicit "disabled" sentinel, deliberately NOT nil. A nil-valued key
    -- is never stored in a Lua table (`t.k = nil` is indistinguishable from
    -- `t.k` never having been assigned), so it would never appear in
    -- `pairs(C.defaults().sources)` and fillMissing() (below) would never
    -- carry it onto an old on-disk config at all -- functionally harmless
    -- for a lookup (`cfg.sources.pageSwitch` reads nil either way), but it
    -- would make "did migration actually run" unverifiable/untestable for
    -- this field, unlike every other default here. "" is a real stored
    -- value that round-trips through serialize/deserialize and migrates
    -- onto old files exactly like every other key.
    -- Protocol v2 (spec §3, Task 2): two new source pickers, same "" =
    -- disabled sentinel convention as pageSwitch (see that field's own
    -- comment above for why "" and not nil). stateFeedback names the S.Port
    -- state-ack-mask sensor (main.lua reads it as a 16-bit int, bit N =
    -- feedbackBit N's current on/off); errorFlags names the S.Port
    -- error-bitfield sensor (main.lua does rising-edge-per-bit announce +
    -- drives the status-strip alert badge).
    sources = { batt1 = "Voltage", batt2 = "Voltage2", rssi = "RSSI", drive = "SB", pageSwitch = "",
                stateFeedback = "", errorFlags = "" },
    -- Protocol v2 (spec §4, Task 2): bit (0..15) -> display label for the
    -- errorFlags mask. Optional/sparse -- a bit with no entry here still
    -- announces/badges, just under a generic "Error N" fallback label
    -- (main.lua precomputes this fallback once per bit, not per announce).
    errorLabels = {},
    -- Addendum (configurable status readouts, spec §3b, Task 2): ordered
    -- list of { source, label, format, header }. Empty by default (no
    -- custom readouts) -- main.lua's own resolveStatusItems() is the
    -- LENIENT validator (skip a malformed entry, never fall back the whole
    -- config the way commandsBad does for cfg.commands); config.lua itself
    -- does not validate the shape at all, same "schema/migration only, no
    -- semantic validation" division of labor as cfg.commands.
    statusItems = {},
    stats = {},           -- reserved: Phase 3 press counts
    scenes = {},          -- reserved: Phase 2 sequencer
    -- Task 2 (2026-08-04-droidix-configurator): editable tab names.
    -- page key ("sounds"/"moves"/"moods"/"sliders") -> the user's own
    -- rail-tab title, stored EXACTLY as typed (never uppercased -- see
    -- ui/pages.lua's PG.pagesFor/effectiveTitle for the render-time
    -- uppercase policy). Empty by default (every page uses its built-in
    -- title); like pageSwitch above, this is deliberately NOT
    -- version-gated -- fillMissing() below carries a bare `{}` onto any
    -- pre-existing on-disk file the same way it does for every other new
    -- key here, no C.VERSION bump needed. A missing/non-string/empty
    -- (post-trim) entry for a given key is NOT a validation failure --
    -- ui/pages.lua's PG.pagesFor just falls back to that page's built-in
    -- title -- so this key can never trip commandsBad.
    pageTitles = {},

    -- Schema v3 (Task 4): per-model command set. Empty means "use the
    -- built-in starter set" -- main.lua's resolveCommands() seeds this list
    -- from Pages.defaultCommands() on first create() and marks the config
    -- dirty so the very first debounced save writes the full, editable list
    -- into this model's own cfg file (discoverability). A pre-populated list
    -- here is the user's per-model customization; main.lua validates it and
    -- falls back to built-ins IN MEMORY ONLY (this file is left untouched)
    -- if it's structurally invalid.
    commands = {},
  }
end

local function serializeValue(v, out, indent)
  local tv = type(v)
  if tv == "number" or tv == "boolean" then
    out[#out + 1] = tostring(v)
  elseif tv == "string" then
    out[#out + 1] = string.format("%q", v)
  elseif tv == "table" then
    out[#out + 1] = "{\n"
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      out[#out + 1] = indent .. "  "
      if type(k) == "string" then
        out[#out + 1] = "[" .. string.format("%q", k) .. "] = "
      else
        out[#out + 1] = "[" .. tostring(k) .. "] = "
      end
      serializeValue(v[k], out, indent .. "  ")
      out[#out + 1] = ",\n"
    end
    out[#out + 1] = indent .. "}"
  else
    error("cannot serialize type: " .. tv)
  end
end

function C.serialize(tbl)
  local out = {}
  serializeValue(tbl, out, "")
  return table.concat(out)
end

function C.deserialize(str)
  if type(str) ~= "string" then return nil, "not a string" end
  -- Guard against pathological configs: size limit and function definitions.
  -- Configs written by serialize() are small; this rejects huge tables and code injections.
  -- Note: serializer never emits "function", so rejecting it is safe.
  -- Residual risk: deeply nested tables or complex nested expressions could still consume
  -- CPU/memory during load/pcall, but they require no globals and are rare in practice.
  if #str > 1048576 then return nil, "config too large" end
  if str:find("function") then return nil, "config contains function" end
  local chunk, err = load("return " .. str, "config", "t", {})
  if not chunk then return nil, err end
  local ok, result = pcall(chunk)
  if not ok or type(result) ~= "table" then return nil, "not a table" end
  return result
end

local function fillMissing(dst, src)
  for k, v in pairs(src) do
    if dst[k] == nil then
      dst[k] = v
    elseif type(v) == "table" and type(dst[k]) == "table" then
      fillMissing(dst[k], v)
    end
  end
end

-- v5 migration step (protocol v2, Task 1): converts every old kind="latched"
-- command entry to kind="state" and strips the retired mode/modeValue/
-- toggleBit fields from EVERY entry regardless of kind (Global Constraints:
-- "NO mode/modeValue/toggleBit anywhere post-migration" -- a stray field on
-- some OTHER kind would be just as invalid post-migration as it is on a
-- former latched entry). A malformed cfg.commands (non-table, map-shaped,
-- ...) is main.lua's resolveCommands' problem to reject at runtime
-- (commandsBad), not this migration's; passed through unchanged (this
-- function only ever rewrites values it can actually walk with ipairs(),
-- never raises).
--
-- CRITICAL FIX (post-Task-1 review): a latched entry never carried a `slot`
-- (it addressed a mode channel instead, via mode/modeValue) -- but
-- commands.lua's M.define() now requires STATE-kind entries to carry one,
-- same as momentary/proportional (protocol v2: state asserts a plain CMD
-- band). Converting kind without ALSO assigning a slot left every migrated
-- entry slot-less, which M.define() rejects -- and since resolveCommands
-- runs M.define() over the WHOLE array inside one pcall, ONE unmigratable
-- entry discarded the user's ENTIRE saved command list on upgrade
-- (reviewer-reproduced: a v4 file's 4 seeded latched moods are exactly this
-- case). Fixed by assigning each converted entry the lowest UNUSED slot in
-- 1..MAX_SLOTS (scanned against every entry's slot in the array, filled in
-- deterministically in array order so the same input always migrates to
-- the same output) -- this preserves the user's button, at its existing
-- page/at/w/h/color/icon, under a fresh band. Only entries that WERE
-- latched and didn't already carry a slot get one assigned; a hand-authored
-- kind="state" entry with no slot is a REAL validation error (main.lua's
-- commandsBad), not something migration should silently paper over.
--
-- Slot exhaustion (all MAX_SLOTS already claimed) is exactly the scenario
-- that produced the original bug if left unhandled -- one unassignable
-- entry must not sacrifice the rest of the array again. Falls back to
-- dropping that ONE entry (reviewer's required fallback direction),
-- returning a shorter but otherwise-intact, fully commands.define()-valid
-- array, rather than emitting a slot-less entry that would trip the same
-- whole-array pcall failure this fix exists to prevent.
--
-- MAX_SLOTS is a local literal (45 under protocol v3 -- 3 banks of 15; it
-- was 64 under v2's band table), not `require`d from commands.lua --
-- config.lua deliberately stays a standalone, dependency-free module (no
-- other function here requires/dofiles a sibling script/droidix module);
-- test_config.lua's own migration tests assert the assigned slots land in
-- range AND that the real commands.lua M.define() accepts them, so a
-- future geometry change drifting the two apart is caught immediately.
--
-- Deliberately its OWN small function, not inlined into C.migrate() below:
-- keeps C.migrate() a short, growing CHAIN of independent migration steps
-- (page-key remapping is Task 2's own separate step, landing here the same
-- way) rather than one function accumulating every migration's logic
-- directly in its body. Returns the (possibly shorter) migrated array --
-- unlike fillMissing's in-place convention, this one CAN change the
-- array's length (the slot-exhaustion drop above), so the caller must use
-- the return value rather than assume in-place mutation alone is enough.
local MIGRATE_MAX_SLOTS = 45

local function migrateLatchedCommands(commands)
  if type(commands) ~= "table" then return commands end
  -- Regression guard (found while implementing the slot-assignment fix
  -- above): a genuinely empty table and a NON-empty but map-shaped one
  -- (`#commands == 0` yet `next(commands) ~= nil`, e.g. a hand-edited
  -- `{ snd1 = {...} }`) must pass through UNCHANGED, not get rebuilt via
  -- the ipairs()-driven array walk below -- ipairs() silently sees zero
  -- entries for a map-shaped table, so blindly returning the walk's `out`
  -- would replace a non-empty map with an empty array, turning main.lua's
  -- resolveCommands "map-shaped -> commandsBad, file left untouched"
  -- outcome (test_main_load.lua's own regression test) into a silent
  -- reseed-from-defaults instead -- exactly the kind of silent data loss
  -- this whole migration step exists to prevent, just from the opposite
  -- direction. Whether a shape is valid at all is resolveCommands' own
  -- runtime guard to make, not this migration's.
  if next(commands) == nil or #commands == 0 then return commands end

  -- Pass 1: every slot already claimed by ANY entry (latched or not) --
  -- migration never reassigns an existing slot, only fills one in for a
  -- former latched entry that never had one.
  local usedSlots = {}
  for _, cmd in ipairs(commands) do
    if type(cmd) == "table" and type(cmd.slot) == "number" then
      usedSlots[cmd.slot] = true
    end
  end
  local function firstFreeSlot()
    for s = 1, MIGRATE_MAX_SLOTS do
      if not usedSlots[s] then return s end
    end
    return nil
  end

  -- Pass 2: convert kind, strip retired fields, assign a slot to a
  -- converted-and-slotless entry (or drop it, slots-exhausted fallback).
  local out = {}
  for _, cmd in ipairs(commands) do
    if type(cmd) ~= "table" then
      out[#out + 1] = cmd
    else
      local wasLatched = cmd.kind == "latched"
      if wasLatched then cmd.kind = "state" end
      cmd.mode = nil
      cmd.modeValue = nil
      cmd.toggleBit = nil
      if wasLatched and type(cmd.slot) ~= "number" then
        local slot = firstFreeSlot()
        if slot then
          cmd.slot = slot
          usedSlots[slot] = true
          out[#out + 1] = cmd
        end
        -- else: MIGRATE_MAX_SLOTS exhausted -- drop this ONE entry; every
        -- other entry in the array still survives (see comment above).
      else
        out[#out + 1] = cmd
      end
    end
  end
  return out
end

-- v5 migration step, part 2 (protocol v2, spec §5, Task 2): remaps the old
-- four page keys onto the new canonical three -- sounds->page1, moves->
-- page2, moods AND sliders BOTH ->page3 ("kinds mix freely on any page").
-- Runs unconditionally inside C.migrate(), independent of
-- migrateLatchedCommands above (same "chain of small, independent steps"
-- convention -- this file's own C.VERSION comment); entries are recognized
-- by their CURRENT page VALUE, not by version number, so it's naturally
-- idempotent (an already-page1/2/3 entry, or any other unrecognized page
-- key, passes through untouched).
--
-- Because moods and sliders now land on the SAME page, their existing at/w/h
-- placements (each previously validated against its OWN independent 10x6
-- grid) might collide. Detected with a small self-contained cell-occupancy
-- scan -- config.lua deliberately does NOT require ui/grid.lua (this file's
-- own dependency-free convention, migrateLatchedCommands' comment above), so
-- the 10x6 cell math is duplicated here, same convention as ui/pages.lua's
-- own KIND duplication; test_config.lua cross-checks pageCollides against
-- the real ui/grid.lua G.validate to catch drift. On a real collision, EVERY
-- page3 entry has its at/w/h stripped (not just the colliding pair) so
-- main.lua's resolveCommands' own G.autoPlace (already pcall'd into the same
-- per-page placement chain, autoPlaceByPage) reflows the whole page fresh
-- and deterministically; a NON-colliding page3 (e.g. the shipped starter
-- set, whose default moods/slider placements never overlapped even when
-- they were on separate grids) is left completely untouched, preserving the
-- user's hand-arranged layout.
local MIGRATE_GRID_COLS = 10
local MIGRATE_GRID_ROWS = 6

local PAGE_KEY_MAP = { sounds = "page1", moves = "page2", moods = "page3", sliders = "page3" }

local function pageCollides(entries)
  local occupied = {}
  for _, e in ipairs(entries) do
    local at = math.tointeger(e.at)
    if at ~= nil then
      local w = math.tointeger(e.w) or 2
      local h = math.tointeger(e.h) or 2
      local col0 = (at - 1) % MIGRATE_GRID_COLS
      local row0 = (at - 1) // MIGRATE_GRID_COLS
      if col0 + w > MIGRATE_GRID_COLS or row0 + h > MIGRATE_GRID_ROWS then return true end
      for r = 0, h - 1 do
        for c = 0, w - 1 do
          local cell = (row0 + r) * MIGRATE_GRID_COLS + (col0 + c) + 1
          if occupied[cell] then return true end
          occupied[cell] = true
        end
      end
    end
  end
  return false
end

local function migratePageKeys(commands)
  if type(commands) ~= "table" then return commands end
  -- Same map-shaped/non-array/empty pass-through guard as
  -- migrateLatchedCommands above, and for the identical reason: ipairs()
  -- silently sees zero entries on a map-shaped table, so a naive rewrite
  -- would replace a non-empty map with an empty array, defeating
  -- resolveCommands' own "map-shaped -> commandsBad, file left untouched"
  -- guard.
  if next(commands) == nil or #commands == 0 then return commands end

  local out = {}
  for i, cmd in ipairs(commands) do
    if type(cmd) == "table" and type(cmd.page) == "string" and PAGE_KEY_MAP[cmd.page] then
      cmd.page = PAGE_KEY_MAP[cmd.page]
    end
    out[i] = cmd
  end

  local page3 = {}
  for _, cmd in ipairs(out) do
    if type(cmd) == "table" and cmd.page == "page3" then page3[#page3 + 1] = cmd end
  end
  if #page3 > 0 and pageCollides(page3) then
    for _, cmd in ipairs(page3) do
      cmd.at, cmd.w, cmd.h = nil, nil, nil
    end
  end
  return out
end

-- v5 migration step, part 3 (Task 2): the same sounds/moves/moods/sliders ->
-- page1/page2/page3 remap, applied to cfg.pageTitles (a user's custom tab
-- name would otherwise silently stop applying post-migration -- its key
-- would name a page that no longer exists, and page1/2/3 would fall back to
-- their built-in titles instead). moods and sliders both landing on page3
-- is the one genuine ambiguity (spec doesn't address a TITLE collision, only
-- a PLACEMENT one on the commands side) -- moods wins deterministically when
-- both are present (arbitrary but stable tie-break), since moods'
-- state-kind buttons read as the more "primary" content of the merged page
-- in the shipped starter set.
local function migratePageTitles(pageTitles)
  if type(pageTitles) ~= "table" then return pageTitles end
  local out = {}
  for k, v in pairs(pageTitles) do
    local newKey = PAGE_KEY_MAP[k] or k
    if out[newKey] == nil or k == "moods" then
      out[newKey] = v
    end
  end
  return out
end

-- v6 (protocol v3, 2026-08-06): the slot ceiling dropped from 64 to 45 (3
-- banks of 15). An existing config can therefore carry slots the wire can
-- no longer express -- and an out-of-range slot fails commands.define(),
-- which would fail the WHOLE array and reseed the user's console from
-- defaults. So each offending entry is folded onto the first free slot in
-- range instead, preserving array order; only an entry that cannot be
-- placed at all (every slot claimed) is dropped, the same convention the
-- latched migration above already uses. Slot numbers ARE the button
-- numbers the robot decodes, so this is a real remap: it is called out in
-- the docs, and the alternative (silently invalidating the config) is
-- worse.
local function migrateSlotCeiling(commands)
  if type(commands) ~= "table" then return commands end
  local claimed = {}
  for _, c in ipairs(commands) do
    if type(c) == "table" and type(c.slot) == "number" and c.slot >= 1 and c.slot <= MIGRATE_MAX_SLOTS then
      claimed[c.slot] = true
    end
  end
  local function firstFree()
    for slot = 1, MIGRATE_MAX_SLOTS do
      if not claimed[slot] then return slot end
    end
    return nil
  end
  -- Fold in place, and only rebuild the array if something genuinely has to
  -- be dropped. A map-shaped or already-valid `commands` therefore comes
  -- back BY REFERENCE, unchanged -- the same pass-through contract
  -- migrateLatchedCommands keeps, which a downstream guard relies on.
  local dropped = false
  for _, c in ipairs(commands) do
    if type(c) == "table" and type(c.slot) == "number" and c.slot > MIGRATE_MAX_SLOTS then
      local slot = firstFree()
      if slot then
        c.slot = slot
        claimed[slot] = true
      else
        dropped = true
      end
    end
  end
  if not dropped then return commands end
  local out = {}
  for _, c in ipairs(commands) do
    local unplaceable = type(c) == "table" and type(c.slot) == "number" and c.slot > MIGRATE_MAX_SLOTS
    if not unplaceable then out[#out + 1] = c end
  end
  return out
end

function C.migrate(tbl)
  if type(tbl) ~= "table" then return C.defaults() end
  -- version-specific migrations chain here as C.VERSION grows
  tbl.commands = migrateLatchedCommands(tbl.commands)
  tbl.commands = migratePageKeys(tbl.commands)
  tbl.commands = migrateSlotCeiling(tbl.commands)
  tbl.pageTitles = migratePageTitles(tbl.pageTitles)
  fillMissing(tbl, C.defaults())
  tbl.version = C.VERSION
  return tbl
end

-- Read the whole file, trying every read style a restricted io might
-- support, each in its OWN protected call. History (all field-found in the
-- ETHOS simulator, 2026-08-05): the old-style "*a" format THROWS (first
-- fix: try "a" first); evidence now says format-string reads can fail
-- entirely while BYTE-COUNT reads (`f:read(4096)`, C-style) work -- so
-- chunked numeric reads are the final fallback. Host Lua accepts all
-- three, which is why host tests never caught either bug.
-- ETHOS's io library is NOT standard Lua io (confirmed 2026-08-05 by
-- driving the simulator under a debugger): its handles are opaque and
-- carry NO methods -- you call `io.read(file, count)` / `io.write(file,
-- data)` / `io.close(file)` as FUNCTIONS on the io table. Standard Lua
-- uses `f:read(...)`. Every helper below therefore tries the method style
-- first (host Lua, every test fake) and falls back to the function style
-- off the io table (ETHOS). Using only the method style is what made
-- every on-sim config read fail silently -- pcall swallowed the "attempt
-- to call a nil value", C.load fell back to defaults, and the built-in
-- layout rendered as if it were the user's own config.
-- C.DIAG: when true, every failed read/write attempt prints the real
-- error. Off by default (a radio has no console); main.lua flips it on
-- when a config load falls back, so the NEXT thing in the log says why.
C.DIAG = false
local function diag(msg)
  if C.DIAG then print("Droidix/io: " .. msg) end
end

local function tryRead(io_, f, arg)
  local ok, data = pcall(function() return f:read(arg) end)
  if ok and type(data) == "string" then return data end
  if not ok then diag("f:read(" .. tostring(arg) .. ") threw: " .. tostring(data)) end
  if io_ and io_.read then
    local ok2, data2 = pcall(io_.read, f, arg)
    if ok2 and type(data2) == "string" then return data2 end
    diag("io.read(f," .. tostring(arg) .. ") " .. (ok2 and ("returned " .. type(data2)) or ("threw: " .. tostring(data2))))
  else
    diag("io_.read absent")
  end
  return nil
end

local function fclose(io_, f)
  local ok = pcall(function() f:close() end)
  if not ok and io_ and io_.close then pcall(io_.close, f) end
end

local function fwrite(io_, f, s)
  local ok = pcall(function() f:write(s) end)
  if ok then return true end
  if io_ and io_.write then
    local ok2 = pcall(io_.write, f, s)
    if ok2 then return true end
  end
  return false
end

local function readAll(io_, f)
  local data = tryRead(io_, f, "a")
  if data then return data end
  data = tryRead(io_, f, "*a")
  if data then return data end
  -- Byte-count reads: ETHOS's own documented form, and the only one that
  -- works when format strings aren't supported at all. Sizes descend
  -- because a restricted io may cap a single read (an over-large request
  -- errors or returns nothing) -- the first size that yields any data
  -- wins and drives the rest of the file.
  for _, size in ipairs({ 4096, 1024, 512, 256, 64 }) do
    local parts = {}
    while true do
      local chunk = tryRead(io_, f, size)
      if chunk == nil or #chunk == 0 then break end
      parts[#parts + 1] = chunk
    end
    if #parts > 0 then
      diag("byte-count reads worked at size " .. size)
      return table.concat(parts)
    end
    -- Nothing at this size: rewind if the io supports it, then try smaller.
    local sok = pcall(function() return f:seek("set", 0) end)
    if not sok and io_ and io_.seek then pcall(io_.seek, f, 0) end
  end
  diag("every read style failed")
  return nil
end

-- readBack(io_, path) -> string|nil: full contents via readAll, nil when
-- the file can't be opened/read. Save's verify step.
local function readBack(io_, path)
  local f = io_.open(path, "r")
  if not f then return nil end
  local data = readAll(io_, f)
  fclose(io_, f)
  return data
end

-- Write `data` through f in small chunks, erroring on any failed chunk.
-- Chunked because ETHOS's restricted io (field evidence 2026-08-05: a
-- 0-byte cfg_*.lua left behind by an in-sim save) can fail on writes a
-- host Lua accepts; small chunks + assert give it every chance to work
-- and a loud failure when it doesn't.
local function writeAll(io_, f, data)
  local CHUNK = 512
  for i = 1, #data, CHUNK do
    -- No assert on write's return value: several io implementations
    -- (including test fakes and possibly ETHOS's) return nothing on a
    -- successful write. Failures surface as THROWS (caught by the
    -- caller's pcall) or as a read-back mismatch in save's verify step.
    if not fwrite(io_, f, data:sub(i, i + CHUNK - 1)) then error("write failed") end
  end
  return true
end

function C.save(path, tbl, io_)
  local data = C.serialize(tbl)
  -- NEVER open the live file with "w" first: that truncates it before a
  -- single byte lands, so a mid-write io failure destroys the config to a
  -- 0-byte file (field bug 2026-08-05, seen in the ETHOS simulator).
  -- Write a sibling tmp file, read it back to verify, and only then move
  -- it over the live path -- a failed save now leaves the old config
  -- byte-for-byte intact.
  local tmp = path .. ".tmp"
  local f, err = io_.open(tmp, "w")
  if not f then
    -- io without a writable tmp path: last resort, direct write (the old
    -- behavior, still chunked+pcalled).
    local df, derr = io_.open(path, "w")
    if not df then return false, derr end
    local dok, dwerr = pcall(writeAll, io_, df, data)
    fclose(io_, df)
    return dok, dwerr
  end
  local ok, werr = pcall(writeAll, io_, f, data)
  fclose(io_, f)
  if ok then
    -- Verify by read-back where the io allows reading; a nil read-back
    -- (read-hostile io) skips verification rather than failing the save --
    -- otherwise an io with broken reads could never save at all.
    local back = readBack(io_, tmp)
    if back ~= nil and back ~= data then
      ok, werr = false, "tmp verify failed"
    end
  end
  if not ok then
    if io_.remove then pcall(io_.remove, tmp) end
    return false, werr
  end
  if io_.rename then
    if io_.remove then pcall(io_.remove, path) end -- some io impls refuse rename-over-existing
    -- A rename can fail two ways: THROW (pcall false) or return falsy
    -- (os.rename's nil+err). An io whose rename returns NOTHING on
    -- success (rs.n == 1) still counts as success.
    local rs = table.pack(pcall(io_.rename, tmp, path))
    local renamed = rs[1] and (rs.n == 1 or (rs[2] ~= nil and rs[2] ~= false))
    if renamed then
      local live = readBack(io_, path)
      -- nil read-back = read-hostile io, trust the rename; a readable
      -- mismatch falls through to the direct rewrite below.
      if live == nil or live == data then return true end
    end
  end
  -- No (working) rename: rewrite the live file directly from the verified
  -- data; the tmp file already proved this io can complete the write.
  local df, derr = io_.open(path, "w")
  if not df then return false, derr end
  local dok, dwerr = pcall(writeAll, io_, df, data)
  fclose(io_, df)
  if io_.remove then pcall(io_.remove, tmp) end
  return dok, dwerr
end

function C.load(path, io_)
  local f = io_.open(path, "r")
  if not f then
    diag("open(" .. tostring(path) .. ",'r') returned nil -- file missing or path not visible to io")
    return C.defaults(), false
  end
  local content = readAll(io_, f)
  fclose(io_, f)
  if content == "" then
    -- An EMPTY file is a known artifact of the old truncate-in-place save
    -- destroying a config mid-write (field bug 2026-08-05) -- treat it as
    -- missing (seed defaults), never as corruption worth quarantining.
    return C.defaults(), true
  end
  if content == nil then
    -- READ failure (io quirk, transient) is not CORRUPTION: fall back to
    -- defaults for this session but leave the file completely untouched --
    -- renaming a possibly-good file to .bad here is how a working config
    -- got destroyed in the field.
    return C.defaults(), true
  end
  local tbl = C.deserialize(content)
  if not tbl then
    if io_.rename then
      -- Only rename if .bad doesn't already exist: preserve evidence on repeated corruption
      local badPath = path .. ".bad"
      local badExists = io_.open(badPath, "r")
      if badExists then badExists:close() end
      if not badExists then
        pcall(io_.rename, path, badPath)
      end
    end
    return C.defaults(), true
  end
  return C.migrate(tbl), false
end

function C.modelKey(model_)
  local raw
  if model_.path then raw = model_.path() elseif model_.name then raw = model_.name() end
  raw = raw or "default"
  return (raw:gsub("%W", "_"))
end

return C
