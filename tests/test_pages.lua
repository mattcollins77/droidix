-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
package.path = "scripts/droidix/?.lua;scripts/droidix/ui/?.lua;tests/?.lua;" .. package.path
local t = require "helper"
local C = require "commands"
local PG = require "pages"
local G = require "grid"

-- Cross-check: PG.KIND must match C.KIND to prevent drift
t.eq(PG.KIND.MOMENTARY, C.KIND.MOMENTARY, "KIND.MOMENTARY matches commands")
t.eq(PG.KIND.STATE, C.KIND.STATE, "KIND.STATE matches commands")
t.eq(PG.KIND.PROPORTIONAL, C.KIND.PROPORTIONAL, "KIND.PROPORTIONAL matches commands")
-- Addendum 2 (label marker elements, Task 2): LABEL joins the duplicated
-- KIND set the same way STATE did in Task 1.
t.eq(PG.KIND.LABEL, C.KIND.LABEL, "KIND.LABEL matches commands")

local defs = PG.defaultCommands()
local tbl = C.define(defs)   -- must not error
t.ok(#defs >= 20, "starter set is meaningfully populated")

-- Task 2 (grid-UI): defaults carry explicit grid placement, and every
-- page's own placements validate on ui/grid.lua's 10x6 engine. "at" is
-- only unique WITHIN a page (each page is its own independent grid), so
-- entries must be grouped by page before calling G.validate -- validating
-- the flat defs list as one page would spuriously collide (e.g. page3's
-- moods and sliders both legitimately use at=41-ish numbers on the SAME
-- page now, but at genuinely distinct cells -- see the collision-free
-- default layout comment in ui/pages.lua).
for _, d in ipairs(defs) do
  t.ok(math.tointeger(d.at) ~= nil, d.id .. ": default command has integer 'at'")
  t.ok(math.tointeger(d.w) ~= nil, d.id .. ": default command has integer 'w'")
  t.ok(math.tointeger(d.h) ~= nil, d.id .. ": default command has integer 'h'")
end

-- Protocol v2 (spec §5, Task 2): canonical page keys are page1/page2/page3
-- (sounds/moves/moods/sliders retired -- migrated by config.lua's C.migrate,
-- covered in test_config.lua, not here).
local defPageKeys = { "page1", "page2", "page3" }
for _, key in ipairs(defPageKeys) do
  local btns = PG.buttonsFor(key, tbl)
  t.ok(#btns > 0, "page '" .. key .. "' has default buttons to validate")
  t.eq(G.validate(btns), true, "page '" .. key .. "' default placements validate on the grid")
end

-- Regression: moves' (page2) default placement is the documented symmetric
-- 4+4 band split (band 1 first 4, band 2 first 4), NOT BAND_AT[1..8], which
-- would give an asymmetric 5+3 split (1,3,5,7,9 / 21,23,25) by spilling
-- band 1's 5th slot (at=9) in before band 2 starts.
local moves = PG.buttonsFor("page2", tbl)
local movesAt = {}
for i, m in ipairs(moves) do movesAt[i] = m.at end
local expectedMovesAt = { 1, 3, 5, 7, 21, 23, 25, 27 }
t.eq(#movesAt, #expectedMovesAt, "page2 (moves): 8 default placements")
for i, expected in ipairs(expectedMovesAt) do
  t.eq(movesAt[i], expected, "page2 (moves): placement " .. i .. " is at=" .. expected .. " (symmetric 4+4 band split)")
end

local pages = PG.pages()
t.eq(pages[1].key, "page1", "page1 first")
t.eq(pages[#pages].key, "settings", "settings page last")
for _, p in ipairs(pages) do
  t.ok(p.title and p.kind, "page " .. p.key .. " fully defined")
end
-- Protocol v2 (spec §5): "sliders" dies as a page KIND -- every canonical
-- page is plain "grid" now (per-command kind dispatch draws a proportional
-- entry as a slider track wherever it lands).
for _, p in ipairs(pages) do
  if p.key ~= "settings" then
    t.eq(p.kind, "grid", "page '" .. p.key .. "' is kind='grid' (the dedicated 'sliders' page kind is retired)")
  end
end
t.eq(pages[1].title, "Sounds", "page1's built-in title is Sounds")
t.eq(pages[2].title, "Moves", "page2's built-in title is Moves")
t.eq(pages[3].title, "Extras", "page3's built-in title is Extras (moods+sliders merged)")

t.eq(PG.validate(pages, tbl), true, "default set validates")

local sounds = PG.buttonsFor("page1", tbl)
t.eq(#sounds, 12, "12 sound buttons on page1")
t.eq(sounds[1].kind, C.KIND.MOMENTARY, "sound buttons are momentary")

-- v3 (2026-08-04-droidix-v3-header): sounds' (page1) default layout is the
-- varied-size demo from tools/mockup.py's LAYOUT table (two 3x3 hero
-- buttons, two 2x3 standards, five 2x2 standards, two 2x1 compacts, one 4x1
-- wide bar) -- ALL still kind=momentary (the mockup's `pressed`/`latched`
-- opts on Chirp/Sad/Excited were paint-time DEMO states for the pixel spec,
-- not command kinds). Validates on the grid same as every uniform page, and
-- a spot-check of the hero/bar rects (via an independently computed
-- G.cellRect, same pattern main.lua's own tests use) proves the varied
-- sizes reach real pixel geometry, not just an abstract cell-overlap check.
do
  local byLabel = {}
  for _, d in ipairs(sounds) do byLabel[d.label] = d end

  t.eq(byLabel.Beep.w, 3, "Beep is a 3x3 hero button")
  t.eq(byLabel.Beep.h, 3, "Beep is a 3x3 hero button")
  t.eq(byLabel.Scream.w, 3, "Scream is a 3x3 hero button")
  t.eq(byLabel.Scream.h, 3, "Scream is a 3x3 hero button")
  t.eq(byLabel.Random.w, 4, "Random is a 4x1 wide bar")
  t.eq(byLabel.Random.h, 1, "Random is a 4x1 wide bar")
  for _, d in ipairs(sounds) do
    t.eq(d.kind, C.KIND.MOMENTARY, "'" .. d.label .. "': varied size does not change its kind (still momentary)")
  end
  t.eq(G.validate(sounds), true, "sounds' (page1) varied-size default layout validates on the 10x6 grid")

  local area = { x = 0, y = 0, w = 700, h = 400 }
  local gap = 16
  local heroRect = G.cellRect(area, byLabel.Beep.at, byLabel.Beep.w, byLabel.Beep.h, gap)
  local standardRect = G.cellRect(area, byLabel.Laugh.at, byLabel.Laugh.w, byLabel.Laugh.h, gap)
  t.ok(heroRect.w > standardRect.w, "hero (3x3) rect is wider than a standard 2x2 rect")
  t.ok(heroRect.h > standardRect.h, "hero (3x3) rect is taller than a standard 2x2 rect")
  local barRect = G.cellRect(area, byLabel.Random.at, byLabel.Random.w, byLabel.Random.h, gap)
  t.ok(barRect.w > standardRect.w, "the 4x1 Random bar is wider than a standard 2x2 rect")
  t.ok(barRect.h < standardRect.h, "the 4x1 Random bar is shorter than a standard 2x2 rect")
end

-- page3: moods (4 state buttons) + sliders (2 proportional) now share ONE
-- page (spec §5: "kinds mix freely on any page") -- 6 buttons total, and
-- the mix of kinds is exactly the point of this merge.
local extras = PG.buttonsFor("page3", tbl)
t.eq(#extras, 6, "page3 (moods+sliders merged): 6 default placements")
local moods, sliders = {}, {}
for _, d in ipairs(extras) do
  if d.kind == C.KIND.STATE then moods[#moods + 1] = d
  elseif d.kind == C.KIND.PROPORTIONAL then sliders[#sliders + 1] = d end
end
t.eq(#moods, 4, "4 mood (state-kind) buttons on page3")
t.eq(#sliders, 2, "2 slider (proportional-kind) buttons on page3")
t.ok(moods[1].mode == nil, "moods carry no 'mode' field any more (state kind, not latched)")
t.ok(math.tointeger(moods[1].slot) ~= nil, "moods carry a plain slot, same as momentary/proportional")
t.eq(G.validate(extras), true, "page3's mixed moods+sliders layout validates on the grid (non-colliding by construction)")

-- Overfull grid rejected
local overfull = {}
for i = 1, 13 do
  overfull[i] = { id = "c" .. i, label = "C" .. i, kind = C.KIND.MOMENTARY, slot = i, page = "page1" }
end
t.ok(not pcall(PG.validate, pages, C.define(overfull)), "13 buttons on one grid page rejected")

-- Unknown page rejected
local stray = C.define({ { id = "x", label = "X", kind = C.KIND.MOMENTARY, slot = 1, page = "nowhere" } })
t.ok(not pcall(PG.validate, pages, stray), "unknown page rejected")

-- Task 4: PG.pagesFor(commandTable) -- canonical order, filtered to
-- referenced pages. Settings is NEVER included (Task 4, grid-UI): it's
-- opened from the status-strip gear hotspot in main.lua, not a
-- commandTable-driven router page -- PG.pages() above still carries its
-- title/kind metadata for whatever wants to look that up, but PG.pagesFor
-- never appends it, unconditionally, regardless of what's referenced.
local mixed = C.define({
  { id = "s1",  label = "S1",  kind = C.KIND.MOMENTARY,    slot = 1,  page = "page1" },
  { id = "sl1", label = "Sl1", kind = C.KIND.PROPORTIONAL, slot = 21, page = "page3" },
})
local pf = PG.pagesFor(mixed)
t.eq(#pf, 2, "pagesFor: page1+page3 command set -> 2 pages (settings never included)")
t.eq(pf[1].key, "page1", "pagesFor: page1 first (canonical order)")
t.eq(pf[2].key, "page3", "pagesFor: page3 second (page2 skipped, not referenced)")

local pfFull = PG.pagesFor(tbl)  -- tbl = C.define(PG.defaultCommands()) from above
t.eq(#pfFull, 3, "pagesFor: full default command set -> all 3 commandTable-driven pages")
local canonical = { "page1", "page2", "page3" }
for i, key in ipairs(canonical) do
  t.eq(pfFull[i].key, key, "pagesFor: full set canonical order position " .. i)
end
for _, p in ipairs(pfFull) do
  t.ok(p.key ~= "settings", "pagesFor: settings never appears, even for the full default set")
end

-- pagesFor must reject a command referencing an unknown page key -- this is
-- what lets main.lua's resolveCommands trip its fallback on a bogus page
-- (rather than silently building a page list that omits it).
local bogusPage = C.define({ { id = "b1", label = "B1", kind = C.KIND.MOMENTARY, slot = 1, page = "xyz" } })
t.ok(not pcall(PG.pagesFor, bogusPage), "pagesFor rejects a command referencing an unknown page key")

-- Reviewer minor (updated for Task 4): empty command list -> zero pages,
-- not even settings -- there is no longer any circumstance under which
-- PG.pagesFor appends it.
local emptyPf = PG.pagesFor({ list = {} })
t.eq(#emptyPf, 0, "pagesFor: empty command list -> no pages at all (settings never appended)")

-- Reviewer minor: canonical order must come from PG.pages()'s metadata
-- order, not from the order commands happen to appear in the input array.
-- "mixed" above (page1 then page3) doesn't prove this since that happens
-- to already match canonical order; here the input lists page3, then
-- page2, then page1 -- reverse of canonical -- and the output must still
-- land page1, page2, page3.
local reversedInput = C.define({
  { id = "sl2",  label = "Sl2",  kind = C.KIND.PROPORTIONAL, slot = 22, page = "page3" },
  { id = "mood2",label = "Mood2",kind = C.KIND.STATE,        slot = 23, page = "page2" },
  { id = "s2",   label = "S2",   kind = C.KIND.MOMENTARY,    slot = 2,  page = "page1" },
})
local pfReversed = PG.pagesFor(reversedInput)
t.eq(#pfReversed, 3, "pagesFor: reversed-order input -> 3 referenced pages")
t.eq(pfReversed[1].key, "page1", "pagesFor: canonical order wins over input order (page1 first)")
t.eq(pfReversed[2].key, "page2", "pagesFor: canonical order wins over input order (page2 second)")
t.eq(pfReversed[3].key, "page3", "pagesFor: canonical order wins over input order (page3 third)")

-- Task 2 (2026-08-04-droidix-configurator): editable tab names + the
-- render-time uppercase policy (PG.pagesFor's own header comment). Every
-- title PG.pagesFor emits is uppercase, whether it's the built-in
-- catalog title or a user override -- PG.pages() itself (the raw
-- catalog) is untouched/still mixed-case, see the "raw catalog" block
-- below.
t.eq(pf[1].title, "SOUNDS", "pagesFor with no titleOverrides arg: built-in title, uppercased")
t.eq(pf[2].title, "EXTRAS", "pagesFor with no titleOverrides arg: second page's built-in title, uppercased")

local overridden = PG.pagesFor(mixed, { page1 = "Show Time" })
t.eq(overridden[1].title, "SHOW TIME", "pagesFor: non-empty override wins, uppercased")
t.eq(overridden[2].title, "EXTRAS", "pagesFor: a page with no override still gets its uppercased built-in title")

t.eq(PG.pagesFor(mixed, { page1 = "  Show Time  " })[1].title, "SHOW TIME",
  "pagesFor: override is trimmed before uppercasing")
t.eq(PG.pagesFor(mixed, { page1 = "" })[1].title, "SOUNDS",
  "pagesFor: empty-string override is ignored, built-in title stands")
t.eq(PG.pagesFor(mixed, { page1 = "   " })[1].title, "SOUNDS",
  "pagesFor: whitespace-only override is ignored (trims to empty), built-in title stands")
t.eq(PG.pagesFor(mixed, { page1 = 42 })[1].title, "SOUNDS",
  "pagesFor: non-string override is ignored (not a validation failure), built-in title stands")
t.eq(PG.pagesFor(mixed, {})[1].title, "SOUNDS",
  "pagesFor: empty overrides table behaves exactly like no overrides at all")
t.eq(PG.pagesFor(mixed, nil)[1].title, "SOUNDS",
  "pagesFor: explicit nil titleOverrides is the same as omitting the argument")

-- The raw catalog (PG.pages()) is never mutated by pagesFor's title
-- resolution -- it still reports every built-in title mixed-case, exactly
-- as authored (test_app.lua's router test also depends on this).
local rawPage1
for _, p in ipairs(PG.pages()) do
  if p.key == "page1" then rawPage1 = p end
end
t.eq(rawPage1.title, "Sounds", "PG.pages()'s own catalog keeps its original mixed-case title, untouched by pagesFor")

-- ---- Addendum 2 (label marker elements, Task 2): kind=label commands ------
-- Non-interactive, occupies grid cells like any other entry (at/w/h), but
-- carries no slot/feedbackBit/icon/image (commands.lua's own validation,
-- test_commands.lua covers the rejection messages) -- here we only prove it
-- participates normally in the page/placement machinery: define(), grid
-- placement/validation, and PG.pagesFor all treat it like any other entry.
do
  local withLabel = C.define({
    { id = "hdr1", label = "Section", kind = C.KIND.LABEL, page = "page1", at = 1, w = 4, h = 1 },
    { id = "btn1", label = "Go", kind = C.KIND.MOMENTARY, slot = 1, page = "page1", at = 21, w = 2, h = 2 },
  })
  local page1Btns = PG.buttonsFor("page1", withLabel)
  t.eq(#page1Btns, 2, "a label entry is a normal member of PG.buttonsFor's page list")
  t.eq(G.validate(page1Btns), true, "a label entry participates in grid overlap validation like any placement")
  local pf2 = PG.pagesFor(withLabel)
  t.eq(#pf2, 1, "a page referenced only by a label+a button still resolves to one page")
end

t.done()
