-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix pages as data. Adding/reshaping pages means editing THIS file only.
-- Min ETHOS: 26.1.0
local PG = {}

-- KIND is intentionally duplicated from commands.KIND because this module must remain dofile-loadable
-- on the radio where require() paths aren't guaranteed. Tests cross-check the values to prevent drift.
-- Protocol v2 (2026-08-04-droidix-protocol-v2): LATCHED -> STATE (see
-- commands.lua's own header comment on the kind rename). Addendum 2 (Task 2)
-- adds LABEL, the fourth, non-interactive marker kind.
local KIND = { MOMENTARY = "momentary", STATE = "state", PROPORTIONAL = "proportional", LABEL = "label" }

-- Protocol v2 (spec §5, Task 2): canonical page order for PG.pagesFor is now
-- EXACTLY THREE keys -- page1/page2/page3, replacing the old four
-- (sounds/moves/moods/sliders). "Kinds mix freely on any page" (per-command
-- kind dispatch, main.lua) is what makes the old dedicated "sliders" page
-- kind unnecessary -- every canonical page below is plain "grid" now; a
-- proportional command just draws as a slider track wherever it lands.
-- "settings" is deliberately excluded here since it is never referenced by a
-- command (it's always-on native-form UI, not commandTable-driven) and is
-- appended unconditionally at the end below instead.
local CANONICAL_ORDER = { "page1", "page2", "page3" }

function PG.pages()
  return {
    { key = "page1",    title = "Sounds",   kind = "grid" },
    { key = "page2",    title = "Moves",    kind = "grid" },
    { key = "page3",    title = "Extras",   kind = "grid" },
    { key = "settings", title = "Settings", kind = "settings" },
  }
end

-- Task 2 (grid-UI): default grid placement (at/w/h) for each starter
-- command, validated against ui/grid.lua's 10x6 engine (see test_pages.lua).
-- Each page lays its buttons out on its OWN independent 10x6 grid -- "at"
-- numbers are only unique WITHIN a page, not across pages (e.g. sounds'
-- at=41 below and sliders' at=41 are different cells on different
-- pages/screens; nothing collides).
--
-- Moves/moods use uniform 2x2 blocks, tiled left-to-right, top-to-bottom, 5
-- blocks per row-band (cols 1-2, 3-4, 5-6, 7-8, 9-10 -- fully spanning the
-- 10 columns), a new band starting every 2 rows:
--   band 1 = rows 1-2 -> at 1,3,5,7,9
--   band 2 = rows 3-4 -> at 21,23,25,27,29
--   band 3 = rows 5-6 -> at 41,43,45,47,49
-- This is exactly what G.autoPlace would produce for a stream of bare 2x2
-- blocks, so these two pages' layouts are what "no explicit placement"
-- would auto-place to anyway -- just spelled out so it's easy to hand-edit
-- per-model without needing to run autoPlace mentally.
--   moves   (8): band 1 first 4 (1,3,5,7) + band 2 first 4 (21,23,25,27)
--   moods   (4): band 1 first 4 (1,3,5,7)
-- Sliders are two 5-wide x 1-tall bars side by side on row 5
-- (at=41 cols1-5, at=46 cols6-10) -- rows 1-4 free for headroom, row 6
-- free below.
local BAND_AT = { 1, 3, 5, 7, 9, 21, 23, 25, 27, 29, 41, 43, 45, 47, 49 }

-- v3 (2026-08-04-droidix-v3-header): sounds is DELIBERATELY NOT a uniform
-- 2x2 grid any more -- tools/mockup.py's draw_redesign LAYOUT table (the
-- pixel spec this ports verbatim) demonstrates the varied button sizes the
-- 10x6 grid engine supports: two 3x3 "hero" buttons (Beep, with its
-- speaker icon; Scream) flanking two 2x3 standard buttons (Whistle, Chirp)
-- across rows 1-3; five uniform 2x2 buttons across rows 4-5 (Laugh,
-- Grumble, Alarm, Sad, Excited); and a row of compact controls on row 6 --
-- two 2x1 bars (Chat 1, Chat 2) plus one wide 4x1 bar (Random). Rows 1-3
-- and rows 4-5 each fully span all 10 columns (3+2+2+3 = 10; 2*5 = 10); row
-- 6 uses only 8 of its 10 columns (2+2+4), leaving a 2-cell gap between the
-- chat pair and Random -- all independently G.validate()'d (test_pages.lua)
-- against ui/grid.lua's 10x6 engine, same as every other page. Keyed by
-- name (not indexed positionally like BAND_AT/MOVES_AT above) since sounds'
-- iteration order below no longer matches this table's own visual reading
-- order.
local SOUND_LAYOUT = {
  Beep      = { at = 1,  w = 3, h = 3 },
  Whistle   = { at = 4,  w = 2, h = 3 },
  Chirp     = { at = 6,  w = 2, h = 3 },
  Scream    = { at = 8,  w = 3, h = 3 },
  Laugh     = { at = 31, w = 2, h = 2 },
  Grumble   = { at = 33, w = 2, h = 2 },
  Alarm     = { at = 35, w = 2, h = 2 },
  Sad       = { at = 37, w = 2, h = 2 },
  Excited   = { at = 39, w = 2, h = 2 },
  ["Chat 1"] = { at = 51, w = 2, h = 1 },
  ["Chat 2"] = { at = 53, w = 2, h = 1 },
  Random    = { at = 57, w = 4, h = 1 },
}

-- moves (8) is deliberately its OWN list, not BAND_AT[1..8]: BAND_AT is one
-- flat sequence across band boundaries, so BAND_AT[1..8] would give
-- {1,3,5,7,9, 21,23,25} -- an asymmetric 5+3 split (band 1's 5th slot,
-- at=9, spills into what's meant to read as band 2). The documented,
-- intended default is the symmetric 4+4 split above, so it's spelled out
-- explicitly here instead of indexed off the shared table.
local MOVES_AT = { 1, 3, 5, 7, 21, 23, 25, 27 }

-- Task 5: a FEW starter buttons per page carry an icon (config-facing BASE
-- name, e.g. "speaker" -- main.lua's icon cache appends "-32"/"-48" itself
-- and picks whichever size fits; see tools/gen-icons.py for the generated
-- set). Deliberately sparse, not exhaustive -- most starter buttons stay
-- label-only, matching the spec's "tasteful, not every button" guidance --
-- except moods, where all 4 mood names already have an exact 1:1 semantic
-- match to one of the 4 generated face icons, so using all 4 there reads
-- as complete rather than arbitrary.
local SOUND_ICONS = { Beep = "speaker" }
local MOVE_ICONS = { ["Dome L"] = "arrow-left", ["Dome R"] = "arrow-right" }
local MOOD_ICONS = { Happy = "face-happy", Sassy = "face-sad",
                     Alarmed = "face-alert", Sleepy = "face-sleep" }

-- Task 2 (arcade visual system): per-button `color` (config.lua's Task 2
-- schema addition, validated against commands.lua's M.COLOR_NAMES) seeded
-- explicitly on every starter command, mirroring the approved mockup's
-- spirit rather than left to main.lua's kind-based fallback (which only
-- ever kicks in for a command that OMITS `color` entirely -- see
-- main.lua's faceNameFor). The mapping, spelled out here since it isn't
-- otherwise obvious from the table literals below:
--   sounds: "orange" (CAUTION -- an effect you're actively triggering),
--     except "Random" -> "red" (the one sound that's a wildcard/surprise
--     rather than a routine, named effect -- reads as an alert accent)
--   moves: "steel" (a neutral, mechanical default), except "Dome L"/
--     "Dome R" -> "blue" (the two directional dome moves get the same
--     R2-dome blue as their own left/right icon arrows -- an identity
--     accent, not a caution one)
--   moods: "blue" (all four -- also the state kind's own fallback
--     default, spelled out explicitly here rather than left implicit)
--   sliders: "blue" (both -- also the proportional kind's own fallback
--     default, spelled out explicitly for the same reason)
-- Seeded sound colors mirror the approved v3 mockup demo (tools/mockups/
-- redesign-tool.png): heroes/standards orange, celebration pair green,
-- Alarm red, the two mood-ish sounds blue, compact chats steel, Random red.
local SOUND_COLORS = { Laugh = "green", Grumble = "green", Alarm = "red",
                       Sad = "blue", Excited = "blue",
                       ["Chat 1"] = "steel", ["Chat 2"] = "steel",
                       Random = "red" }
local MOVE_COLORS = { ["Dome L"] = "blue", ["Dome R"] = "blue" }

function PG.defaultCommands()
  local defs = {}
  local soundNames = { "Beep", "Whistle", "Chirp", "Scream", "Laugh", "Grumble",
                       "Alarm", "Chat 1", "Chat 2", "Sad", "Excited", "Random" }
  for i, name in ipairs(soundNames) do
    -- v3 (2026-08-04-droidix-v3-header): at/w/h come from SOUND_LAYOUT's
    -- varied-size demo layout (name-keyed, see its own comment above), not
    -- a uniform 2x2 BAND_AT slot -- every sound button is still
    -- KIND.MOMENTARY regardless of its footprint (the mockup's `pressed`/
    -- `latched` opts on Chirp/Sad/Excited are DEMO paint states for the
    -- pixel spec, not command kinds).
    local layout = SOUND_LAYOUT[name]
    defs[#defs + 1] = { id = "snd" .. i, label = name, kind = KIND.MOMENTARY, slot = i, page = "page1",
                        at = layout.at, w = layout.w, h = layout.h, icon = SOUND_ICONS[name],
                        color = SOUND_COLORS[name] or "orange" }
  end
  local moveNames = { "Dome L", "Dome R", "Nod", "Shake", "Wiggle", "Spin", "Bow", "Reset" }
  for i, name in ipairs(moveNames) do
    defs[#defs + 1] = { id = "mov" .. i, label = name, kind = KIND.MOMENTARY, slot = 12 + i, page = "page2",
                        at = MOVES_AT[i], w = 2, h = 2, icon = MOVE_ICONS[name],
                        color = MOVE_COLORS[name] or "steel" }
  end
  -- Protocol v2 (Task 2, spec §5): moods and sliders now share ONE page
  -- (page3, "Extras" -- the old dedicated "moods"/"sliders" pages are gone,
  -- "kinds mix freely on any page"). Placements are UNCHANGED from their old
  -- independent grids (moods: BAND_AT[1..4] = 1,3,5,7, rows 1-2; sliders:
  -- at=41/46, row 5) -- spelled out here rather than relying on a generic
  -- collision check because the two ranges never overlapped even when they
  -- were separate grids, so the shipped starter set needs no re-autoPlace
  -- (that fallback exists for a hand-edited/migrated config that DOES
  -- collide -- see config.lua's migratePageKeys). Moods are kind=state
  -- (dropped mode/modeValue entirely -- see this file's own KIND comment). A
  -- state-kind command uses a plain CMD-band slot, same as momentary/
  -- proportional (commands.lua's M.define); slots 23-26 continue on from
  -- sounds (1-12), moves (13-20), sliders (21-22) -- no collision.
  -- Colors/icons/placements (BAND_AT/MOOD_ICONS) are UNCHANGED from the
  -- pre-v2 latched set.
  local moods = { "Happy", "Sassy", "Alarmed", "Sleepy" }
  for i, name in ipairs(moods) do
    defs[#defs + 1] = { id = "mood" .. i, label = name, kind = KIND.STATE,
                        slot = 22 + i, page = "page3",
                        at = BAND_AT[i], w = 2, h = 2, icon = MOOD_ICONS[name],
                        color = "blue" }
  end
  defs[#defs + 1] = { id = "domespeed", label = "Dome Speed", kind = KIND.PROPORTIONAL, slot = 21, page = "page3",
                      at = 41, w = 5, h = 1, color = "blue" }
  defs[#defs + 1] = { id = "volume",    label = "Volume",     kind = KIND.PROPORTIONAL, slot = 22, page = "page3",
                      at = 46, w = 5, h = 1, color = "blue" }
  return defs
end

-- Task 4: per-model page list, driven by which pages a command table
-- actually references. Canonical metadata order (sounds, moves, moods,
-- sliders), filtered down to only pages some command uses. Settings is
-- NEVER included -- it's opened from the status-strip gear hotspot
-- (main.lua), not a commandTable-driven router page at all, so it has no
-- place in this list under any circumstance (PG.pages() above still carries
-- its title/kind metadata, for whatever wants to look that up). Errors if
-- any command references a page key unknown to PG.pages() -- this is what
-- lets main.lua's resolveCommands trip its safe-fallback on a bogus page
-- reference, the same way commands.define()/PG.validate() trip it for other
-- kinds of invalid command sets.
--
-- Task 2 (grid-UI) originally landed this with an `includeSettings` opt-out
-- parameter (default true) so this task could flip the seam without
-- breaking Task 2/3's own call sites/tests before main.lua was ready to
-- stop treating settings as a router page. That seam is removed now that
-- main.lua (this task) never wants settings in the list at all -- see
-- test_pages.lua for the updated single-arg expectations.
--
-- effectiveTitle(builtinTitle, overrides, key) -> string (Task 2,
-- 2026-08-04-droidix-configurator: editable tab names). `overrides` is
-- cfg.pageTitles (config.lua's C.defaults() field, `{}` by default) --
-- optional so every pre-existing PG.pagesFor(commandTable) call site
-- (tests, and any future one that doesn't care about custom titles) keeps
-- working unchanged. A non-empty (post-trim) string override wins;
-- anything else (missing key, non-string, empty/all-whitespace after
-- trim) falls back to the built-in title -- this is intentionally NOT a
-- validation failure (spec: "titles are lenient"), just a display
-- decision, so a malformed override can never trip commandsBad the way a
-- bad command entry does.
--
-- UPPERCASE policy: CP.drawTabRail's own header comment states uppercase
-- is "the CALLER's responsibility" and explicitly avoids any per-paint
-- string transform (Global Constraints) -- grepping the whole codebase
-- confirms NO call site ever uppercases a page title before it reaches
-- drawTabRail, so the shipped rail has been silently rendering mixed-case
-- titles ("Sounds", not "SOUNDS"), a fidelity gap against the approved
-- mockup (tools/mockups/redesign-tool.png, tools/mockup.py's own
-- hardcoded-uppercase demo tab list) that this task's "rail renders
-- titles uppercase, implement consistently" requirement finally closes.
-- The transform happens HERE, once per PG.pagesFor() call (config
-- load/resolve time, not per paint -- same "compute once" convention as
-- main.lua's own `cmd.eyebrow = cmd.label:upper()`), so CP.drawTabRail
-- itself needs no change at all: it already just draws whatever
-- `tab.title` it's handed. cfg.pageTitles/PG.pages() themselves still
-- store/catalog the ORIGINAL mixed-case text (never uppercased) --
-- only PG.pagesFor's OWN output (the thing that actually reaches the
-- rail) is uppercase.
local function effectiveTitle(builtinTitle, overrides, key)
  if overrides then
    local v = overrides[key]
    if type(v) == "string" then
      local trimmed = v:match("^%s*(.-)%s*$")
      if trimmed ~= "" then return trimmed:upper() end
    end
  end
  return builtinTitle:upper()
end

function PG.pagesFor(commandTable, titleOverrides)
  local metaByKey = {}
  for _, p in ipairs(PG.pages()) do metaByKey[p.key] = p end

  local referenced = {}
  for _, d in ipairs(commandTable.list) do
    if not metaByKey[d.page] then
      error(d.id .. ": unknown page '" .. tostring(d.page) .. "'")
    end
    referenced[d.page] = true
  end

  local out = {}
  for _, key in ipairs(CANONICAL_ORDER) do
    if referenced[key] then
      local p = metaByKey[key]
      out[#out + 1] = { key = p.key, title = effectiveTitle(p.title, titleOverrides, key), kind = p.kind }
    end
  end
  return out
end

function PG.buttonsFor(pageKey, commandTable)
  local out = {}
  for _, d in ipairs(commandTable.list) do
    if d.page == pageKey then out[#out + 1] = d end
  end
  return out
end

-- LEGACY (Task 4): superseded by ui/grid.lua's G.validate, which
-- main.lua's resolveCommands calls instead (per-page, against the real
-- 10x6 grid -- at/w/h bounds and overlap, not just a raw per-page count).
-- Kept, not deleted, purely because test_pages.lua still exercises it
-- directly as a standalone unit (GRID_CAPACITY's own count-based check is
-- still valid on its own narrower terms); not called from main.lua anymore.
--
-- fix-wave finding 5: GRID_CAPACITY (12) is itself LEGACY, folded in here
-- rather than living as a stale file-top constant -- it matched
-- theme.lua's now-unused TH.GRID_COLS(4) * TH.GRID_ROWS(3), the OLD 4x3=12
-- grid this file's per-page button layout used BEFORE the grid-UI redesign
-- replaced it with ui/grid.lua's 10x6 G.COLS*G.ROWS (60-cell) engine. "must
-- match theme GRID_COLS * GRID_ROWS" was true when this constant was
-- written and is still numerically true today (TH.GRID_COLS/GRID_ROWS are
-- themselves unused/legacy now, kept in theme.lua for the same
-- not-deleted-just-superseded reason), but it has no bearing on the current
-- 10x6 grid or on G.validate above -- kept only for THIS function's own
-- narrower, standalone count-based check.
local GRID_CAPACITY = 12
function PG.validate(pages, commandTable)
  local pageByKey = {}
  for _, p in ipairs(pages) do pageByKey[p.key] = p end
  local counts = {}
  for _, d in ipairs(commandTable.list) do
    local p = pageByKey[d.page]
    if not p then error(d.id .. ": unknown page '" .. d.page .. "'") end
    if p.kind == "grid" then
      counts[d.page] = (counts[d.page] or 0) + 1
      if counts[d.page] > GRID_CAPACITY then
        error("page '" .. d.page .. "' exceeds grid capacity of " .. GRID_CAPACITY)
      end
    end
  end
  return true
end

PG.KIND = KIND

return PG
