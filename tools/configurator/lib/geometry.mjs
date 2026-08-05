// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: grid geometry (Task 1,
// 2026-08-04-droidix-configurator). Pure JS port of scripts/droidix/ui/
// grid.lua's G.cellRect / G.validate / G.autoPlace -- same 10x6 per-page
// grid, same integer semantics (Math.floor everywhere G.lua uses `//`/
// `math.floor`), same error ORDER within a single entry and across entries,
// so a config that passes/fails here passes/fails the real Lua chain too
// (the parity contract this whole task exists to prove -- see
// tests/test_configurator_fixtures.lua).
//
// API style differs from grid.lua on purpose: G.validate/G.autoPlace raise
// a Lua error on the first problem found; validatePlacement/autoPlace here
// instead RETURN a result object ({ok, errors}/{ok, entries, error}), the
// same non-throwing convention model.mjs's own validate() uses -- still
// first-failure-wins (same order, same entry reported), just surfaced as
// data instead of an exception.
//
// No window/document/browser APIs; loadable by both the page and node.
import { gridConsts } from "../data/generated.mjs";

export const COLS = gridConsts.COLS;
export const ROWS = gridConsts.ROWS;

/**
 * cellSize(area, gap) -> {cellW, cellH}
 * The single-cell pixel pitch cellRect divides `area` into (factored out of
 * cellRect, Task 2, 2026-08-04-droidix-configurator, so the editor's own
 * drag/resize pixel<->cell math, lib/editor.mjs, uses the EXACT same
 * source of truth rather than re-deriving a parallel formula that could
 * drift from this one). Same >= 1 clamp as cellRect for a pathologically
 * small `area` (fix-wave finding 1a).
 */
export function cellSize(area, gap) {
  let cellW = Math.floor((area.w - gap * (COLS + 1)) / COLS);
  if (cellW < 1) cellW = 1;
  let cellH = Math.floor((area.h - gap * (ROWS + 1)) / ROWS);
  if (cellH < 1) cellH = 1;
  return { cellW, cellH };
}

/**
 * cellRect(area, at, w, h, gap) -> {x, y, w, h}
 * Pixel rect for a w x h cell span anchored at cell `at` (1-based, reading
 * order: row0 = floor((at-1)/COLS), col0 = (at-1) % COLS), inside `area`
 * ({x, y, w, h} pixels), with `gap` px between cells and around the outer
 * edge. Mirrors ui/grid.lua's G.cellRect exactly, including the >= 1 clamp
 * on cellW/cellH for a pathologically small `area` (fix-wave finding 1a).
 */
export function cellRect(area, at, w, h, gap) {
  const { cellW, cellH } = cellSize(area, gap);
  const col0 = (at - 1) % COLS;
  const row0 = Math.floor((at - 1) / COLS);
  return {
    x: area.x + gap + col0 * (cellW + gap),
    y: area.y + gap + row0 * (cellH + gap),
    w: w * cellW + (w - 1) * gap,
    h: h * cellH + (h - 1) * gap,
  };
}

/**
 * gapFor(H) -> gridConsts.GUTTER | gridConsts.GUTTER_COMPACT
 * Picks the roomy GUTTER unless the content band (H minus the fixed
 * STRIP_H header chrome) can't give every one of the ROWS grid rows at
 * least MIN_CELL_H px, in which case it falls back to the tighter
 * GUTTER_COMPACT (mirrors main.lua's own gridGapFor chooser, ui/theme.lua's
 * TH.GUTTER_COMPACT comment). `H` is the FULL preview canvas height (e.g.
 * 426 for the 784x426 tool-zone size), not the content band alone.
 *
 * Protocol v2 (Task 2b, spec §5b / Task 3 preview-parity fix): the content
 * band no longer subtracts a RAIL_H term -- the bottom tab rail is gone,
 * content area is the window minus the header ONLY, matching main.lua's own
 * gridGapFor post-rail-removal exactly. This function was left un-updated
 * when Task 2b changed the Lua side (that task's own disclosed carry-over
 * note); fixed here as part of this task's preview-parity pass.
 * gridConsts.RAIL_H itself is no longer part of the generated snapshot at
 * all (Task 4, 2026-08-04-droidix-protocol-v2 docs pass: re-verified this
 * module was the only would-be JS reader and it never actually read RAIL_H
 * post-fix, so gen-configurator-data.lua stopped exporting it -- see that
 * script's own comment; Theme.RAIL_H itself is unaffected, still defined
 * and legacy-marked in ui/theme.lua).
 */
export function gapFor(H) {
  const content = H - gridConsts.STRIP_H;
  const perRow = Math.floor((content - (ROWS + 1) * gridConsts.GUTTER) / ROWS);
  return perRow >= gridConsts.MIN_CELL_H ? gridConsts.GUTTER : gridConsts.GUTTER_COMPACT;
}

function entryLabel(e, i) {
  return e.id !== undefined && e.id !== null ? String(e.id) : "#" + i;
}

// A value counts as a placement integer iff it's a JS number, finite, and
// has no fractional part (Lua's math.tointeger semantics for a Lua number
// input -- there's no separate "not a number at all" case to distinguish in
// JS the way math.tointeger(nil) vs math.tointeger(2.5) differ in Lua, so
// missing/wrong-type/fractional all collapse to the same "shape" error
// class here, same as G.validate's single combined check).
function isPlacementInt(v) {
  return typeof v === "number" && Number.isFinite(v) && Number.isInteger(v);
}

/**
 * validatePlacement(entries) -> {ok, errors: [{id, index, class, msg}]}
 * entries: list of {at, w, h, id, ...}. Checks, in this order, PER ENTRY
 * before moving to the next (mirrors ui/grid.lua's G.validate): missing/
 * non-integer at/w/h ("shape") -> w or h < 1 ("size") -> at out of the
 * 1..COLS*ROWS range ("range") -> row wrap, span crosses the right edge
 * ("wrap") -> bottom overflow, span crosses the bottom edge ("overflow")
 * -> overlap with an earlier entry in the list ("overlap"). Stops at the
 * FIRST problem found across the whole list (same as G.validate's `error()`
 * raising on the first bad entry) -- `errors` never has more than one
 * element; `ok` is only true if every entry clears every check.
 */
export function validatePlacement(entries) {
  const occupied = new Map();
  for (let i = 0; i < entries.length; i++) {
    const e = entries[i];
    const label = entryLabel(e, i + 1);
    if (!isPlacementInt(e.at) || !isPlacementInt(e.w) || !isPlacementInt(e.h)) {
      return {
        ok: false,
        errors: [{ id: label, index: i, class: "shape", msg: `entry '${label}': at/w/h must all be present integers` }],
      };
    }
    const at = e.at, w = e.w, h = e.h;
    if (w < 1 || h < 1) {
      return {
        ok: false,
        errors: [{ id: label, index: i, class: "size", msg: `entry '${label}': w and h must be >= 1` }],
      };
    }
    if (at < 1 || at > COLS * ROWS) {
      return {
        ok: false,
        errors: [{ id: label, index: i, class: "range", msg: `entry '${label}': at ${at} is out of range 1..${COLS * ROWS}` }],
      };
    }
    const col0 = (at - 1) % COLS;
    const row0 = Math.floor((at - 1) / COLS);
    if (col0 + w > COLS) {
      return {
        ok: false,
        errors: [{ id: label, index: i, class: "wrap", msg: `entry '${label}': wraps past the right edge (col ${col0} + w ${w} > ${COLS})` }],
      };
    }
    if (row0 + h > ROWS) {
      return {
        ok: false,
        errors: [{ id: label, index: i, class: "overflow", msg: `entry '${label}': overflows the bottom edge (row ${row0} + h ${h} > ${ROWS})` }],
      };
    }
    for (let r = 0; r < h; r++) {
      for (let c = 0; c < w; c++) {
        const cell = (row0 + r) * COLS + (col0 + c) + 1;
        const prev = occupied.get(cell);
        if (prev) {
          return {
            ok: false,
            errors: [{ id: label, index: i, class: "overlap", msg: `entries '${prev}' and '${label}' overlap at cell ${cell}` }],
          };
        }
        occupied.set(cell, label);
      }
    }
  }
  return { ok: true, errors: [] };
}

function fits(at, w, h, occupied) {
  const col0 = (at - 1) % COLS;
  const row0 = Math.floor((at - 1) / COLS);
  if (col0 + w > COLS || row0 + h > ROWS) return false;
  for (let r = 0; r < h; r++) {
    for (let c = 0; c < w; c++) {
      if (occupied.has((row0 + r) * COLS + (col0 + c) + 1)) return false;
    }
  }
  return true;
}

function claim(at, w, h, occupied) {
  const col0 = (at - 1) % COLS;
  const row0 = Math.floor((at - 1) / COLS);
  for (let r = 0; r < h; r++) {
    for (let c = 0; c < w; c++) {
      occupied.set((row0 + r) * COLS + (col0 + c) + 1, true);
    }
  }
}

function toIntOr(v, fallback) {
  return isPlacementInt(v) ? v : fallback;
}

/**
 * autoPlace(entries) -> {ok, entries} | {ok: false, error}
 * Returns a NEW list (input entries/objects are never mutated) where every
 * entry missing `at` gets a default 2x2 span placed left-to-right, top-to-
 * bottom into the first free cells, skipping cells already claimed by
 * entries that arrived with an explicit `at`. An entry that has `at` but is
 * missing w/h keeps its `at` exactly as given and also defaults to a 2x2
 * span (same default as a fully-bare entry) -- mirrors ui/grid.lua's
 * G.autoPlace exactly, including that it does NOT otherwise validate
 * explicit placements (pair with validatePlacement for that). On failure
 * (no room left for an entry needing placement), returns {ok: false, error}
 * instead of raising, naming the offending entry the same way G.autoPlace's
 * error message does.
 */
export function autoPlace(entries) {
  const occupied = new Map();
  const out = [];
  const pending = [];

  for (let i = 0; i < entries.length; i++) {
    const e = entries[i];
    const copy = { ...e };
    out.push(copy);
    if (e.at !== undefined && e.at !== null) {
      const at = toIntOr(e.at, e.at);
      const w = toIntOr(e.w, 2);
      const h = toIntOr(e.h, 2);
      copy.at = at;
      copy.w = w;
      copy.h = h;
      claim(at, w, h, occupied);
    } else {
      pending.push(i);
    }
  }

  for (const idx of pending) {
    const e = out[idx];
    const w = toIntOr(e.w, 2);
    const h = toIntOr(e.h, 2);
    let placedAt = null;
    for (let at = 1; at <= COLS * ROWS; at++) {
      if (fits(at, w, h, occupied)) {
        placedAt = at;
        break;
      }
    }
    if (placedAt === null) {
      const label = entryLabel(e, idx + 1);
      return {
        ok: false,
        error: { id: label, class: "capacity", msg: `autoPlace: no room left for entry '${label}' (${w}x${h})` },
      };
    }
    e.at = placedAt;
    e.w = w;
    e.h = h;
    claim(placedAt, w, h, occupied);
  }

  return { ok: true, entries: out };
}
