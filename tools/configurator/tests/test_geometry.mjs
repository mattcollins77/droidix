// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/geometry.mjs: the JS port of ui/grid.lua's G.cellRect /
// G.validate / G.autoPlace math. Same integer semantics (Math.floor
// everywhere) -- expectations below are the SAME numbers
// tests/test_grid.lua asserts against the real Lua module (spot-checked by
// hand against that file), so this is a parity proof, not just a smoke test.
import { createHarness } from "./helper.mjs";
import { COLS, ROWS, cellRect, cellSize, gapFor, validatePlacement, autoPlace } from "../lib/geometry.mjs";

const t = createHarness();

// ---- constants, sourced from generated.mjs, not hand-typed --------------
t.eq(COLS, 10, "10 columns");
t.eq(ROWS, 6, "6 rows");

// ---- cellRect -------------------------------------------------------------
// 780x294 area, gap=8: cellW = floor((780 - 8*11)/10) = 69
//                      cellH = floor((294 - 8*7)/6)   = 39
const area = { x: 0, y: 0, w: 780, h: 294 };

const r1 = cellRect(area, 1, 2, 1, 8);
t.eq(r1.x, 8, "at=1: x is left gap");
t.eq(r1.y, 8, "at=1: y is top gap");
t.eq(r1.w, 146, "at=1 w=2: pixel width is 2*cellW + 1 inner gap (2*69+8)");
t.eq(r1.h, 39, "at=1 h=1: pixel height is 1*cellH");

const r2 = cellRect(area, 60, 1, 1, 8);
t.eq(r2.x, 701, "at=60: x is 9 cells + 10 gaps in (8 + 9*(69+8))");
t.eq(r2.y, 243, "at=60: y is 5 cells + 6 gaps in (8 + 5*(39+8))");
t.eq(r2.w, 69, "at=60 w=1: pixel width is 1*cellW");
t.eq(r2.h, 39, "at=60 h=1: pixel height is 1*cellH");

for (let at = 1; at <= COLS * ROWS; at++) {
  const r = cellRect(area, at, 1, 1, 8);
  t.ok(r.x >= area.x && r.x + r.w <= area.x + area.w, `at=${at}: rect within horizontal bounds`);
  t.ok(r.y >= area.y && r.y + r.h <= area.y + area.h, `at=${at}: rect within vertical bounds`);
}

// fix-wave finding 1a parity: cellW/cellH clamp to >= 1, never negative, for
// a pathologically small area (mirrors tests/test_grid.lua's own case).
const tinyArea = { x: 0, y: 0, w: 5, h: 5 };
const rTiny = cellRect(tinyArea, 1, 1, 1, 8);
t.ok(rTiny.w >= 1, "tiny area: cellW clamps to >= 1, never negative");
t.ok(rTiny.h >= 1, "tiny area: cellH clamps to >= 1, never negative");

// ---- validatePlacement ------------------------------------------------
// Non-overlapping, in-bounds entries all pass.
{
  const res = validatePlacement([
    { id: "a", at: 1, w: 2, h: 2 },
    { id: "b", at: 3, w: 2, h: 2 },
  ]);
  t.ok(res.ok, "two non-overlapping in-bounds entries: valid");
  t.eq(res.errors.length, 0, "no errors on a valid placement");
}

// Missing/non-integer at/w/h.
{
  const res = validatePlacement([{ id: "a", at: 1, w: 2.5, h: 2 }]);
  t.ok(!res.ok, "non-integer w is invalid");
  t.eq(res.errors.length, 1, "exactly one error for non-integer w");
  t.eq(res.errors[0].class, "shape", "non-integer w/h/at error class is 'shape'");
}
{
  const res = validatePlacement([{ id: "a", w: 2, h: 2 }]);
  t.ok(!res.ok, "missing at is invalid");
  t.eq(res.errors[0].class, "shape", "missing at error class is 'shape'");
}

// w or h < 1.
{
  const res = validatePlacement([{ id: "a", at: 1, w: 0, h: 2 }]);
  t.ok(!res.ok, "w < 1 is invalid");
  t.eq(res.errors[0].class, "size", "w<1 error class is 'size'");
}

// at out of the 1..60 range.
{
  const res = validatePlacement([{ id: "a", at: 61, w: 1, h: 1 }]);
  t.ok(!res.ok, "at=61 is out of range");
  t.eq(res.errors[0].class, "range", "out-of-range at error class is 'range'");
}
{
  const res = validatePlacement([{ id: "a", at: 0, w: 1, h: 1 }]);
  t.ok(!res.ok, "at=0 is out of range");
}

// Row wrap: col0 + w > COLS.
{
  // at=9 -> col0=8; w=3 -> 8+3=11 > 10.
  const res = validatePlacement([{ id: "a", at: 9, w: 3, h: 1 }]);
  t.ok(!res.ok, "at=9 w=3 wraps past the right edge");
  t.eq(res.errors[0].class, "wrap", "wrap error class is 'wrap'");
}

// Bottom overflow: row0 + h > ROWS.
{
  // at=51 -> row0=5; h=2 -> 5+2=7 > 6.
  const res = validatePlacement([{ id: "a", at: 51, w: 1, h: 2 }]);
  t.ok(!res.ok, "at=51 h=2 overflows the bottom edge");
  t.eq(res.errors[0].class, "overflow", "overflow error class is 'overflow'");
}

// Overlap with an earlier entry.
{
  const res = validatePlacement([
    { id: "a", at: 1, w: 2, h: 2 },
    { id: "b", at: 2, w: 2, h: 2 },
  ]);
  t.ok(!res.ok, "overlapping entries are invalid");
  t.eq(res.errors[0].class, "overlap", "overlap error class is 'overlap'");
}

// Every single cell 1..60 stays fully inside the area for cellRect (already
// swept above); validatePlacement itself accepts every single 1x1 cell.
{
  const singles = [];
  for (let at = 1; at <= COLS * ROWS; at++) singles.push({ id: "c" + at, at, w: 1, h: 1 });
  const res = validatePlacement(singles);
  t.ok(res.ok, "60 non-overlapping single cells tile the whole grid validly");
}

// ---- autoPlace ------------------------------------------------------------
// Bare entries (no `at`) get a default 2x2 span, left-to-right/top-to-bottom.
{
  const res = autoPlace([{ id: "a" }, { id: "b" }]);
  t.ok(res.ok, "autoPlace on two bare entries succeeds");
  t.eq(res.entries[0].at, 1, "first bare entry auto-places at=1");
  t.eq(res.entries[0].w, 2, "first bare entry defaults to w=2");
  t.eq(res.entries[0].h, 2, "first bare entry defaults to h=2");
  t.eq(res.entries[1].at, 3, "second bare entry auto-places at=3 (next free 2x2 slot)");
}

// An explicit `at` is honored verbatim and reserves occupancy for later
// bare entries.
{
  const res = autoPlace([{ id: "explicit", at: 47, w: 3, h: 2 }, { id: "bare" }]);
  t.ok(res.ok, "autoPlace with one explicit + one bare entry succeeds");
  t.eq(res.entries[0].at, 47, "explicit at is honored verbatim");
  t.eq(res.entries[0].w, 3, "explicit w is honored verbatim");
  t.eq(res.entries[1].at, 1, "bare entry still auto-places at the first free cell (1, untouched by at=47)");
}

// An explicit `at` with missing w/h still gets the 2x2 default (not 1x1),
// landing on the OUTPUT entry itself.
{
  const res = autoPlace([{ id: "a", at: 10 }]);
  t.ok(res.ok, "autoPlace with explicit at, missing w/h succeeds");
  t.eq(res.entries[0].at, 10, "explicit at preserved");
  t.eq(res.entries[0].w, 2, "missing w defaults to 2 even with explicit at");
  t.eq(res.entries[0].h, 2, "missing h defaults to 2 even with explicit at");
}

// Does not mutate the input array/objects.
{
  const input = [{ id: "a", label: "keep-me" }];
  const res = autoPlace(input);
  t.eq(input[0].at, undefined, "autoPlace does not mutate the caller's input entries");
  t.eq(res.entries[0].label, "keep-me", "autoPlace's output copy preserves other fields");
}

// Exhaustion: 15 bare 2x2 blocks exactly fill the 60-cell grid (60/4=15);
// a 16th has no room left (mirrors tests/test_main_load.lua Scenario E's
// "16 bare 2x2 buttons overflow" case, at the geometry layer).
{
  const fifteen = [];
  for (let i = 0; i < 15; i++) fifteen.push({ id: "f" + i });
  const okRes = autoPlace(fifteen);
  t.ok(okRes.ok, "15 bare 2x2 blocks exactly fill the 60-cell grid");

  const sixteen = [];
  for (let i = 0; i < 16; i++) sixteen.push({ id: "f" + i });
  const badRes = autoPlace(sixteen);
  t.ok(!badRes.ok, "16 bare 2x2 blocks exceed grid capacity");
  t.eq(badRes.error.class, "capacity", "capacity-exceeded error class is 'capacity'");
}

// ---- cellSize ---------------------------------------------------------
// Same 780x294/gap=8 area as the cellRect block above: cellW=69, cellH=39.
{
  const s = cellSize(area, 8);
  t.eq(s.cellW, 69, "cellSize matches cellRect's own internal cellW");
  t.eq(s.cellH, 39, "cellSize matches cellRect's own internal cellH");
}
{
  const s = cellSize(tinyArea, 8);
  t.ok(s.cellW >= 1, "cellSize: tiny area cellW clamps to >= 1");
  t.ok(s.cellH >= 1, "cellSize: tiny area cellH clamps to >= 1");
}

// ---- gapFor -------------------------------------------------------------
// Protocol v2 (Task 2b/3): content band = H - STRIP_H only (no RAIL_H term
// -- the tab rail is gone). 784x426 tool-zone size: content = 426-34=392,
// perRow = floor((392 - 7*16)/6) = 46 >= MIN_CELL_H(24) -- roomy gutter.
{
  t.eq(gapFor(426), 16, "gapFor(426): tool-zone height uses the roomy 16px gutter");
}
// A short widget-zone height: content = 250-34=216, perRow =
// floor((216-112)/6) = 17 < MIN_CELL_H(24) -- falls back to the compact 6px
// gutter, mirroring main.lua's own gridGapFor at an equivalently short
// window (ui/theme.lua's TH.GUTTER_COMPACT comment). (Pre-Task-2b this
// same 300px case fell into the compact branch too, but only because the
// content band still subtracted the now-retired RAIL_H term -- post-rail
// the content band is taller, so a shorter H is needed to still exercise
// this branch; picked to comfortably clear the tile-mode floor of ~220px so
// this is a genuine "roomy grid, compact gutter" case, not the "too small
// to show a grid at all" one.)
{
  t.eq(gapFor(250), 6, "gapFor(250): a short widget-zone height falls back to the compact 6px gutter");
}

t.done();
