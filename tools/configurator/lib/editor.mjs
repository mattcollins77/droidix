// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: editor pure logic (Task 2,
// 2026-08-04-droidix-configurator). Everything a pointer/keyboard
// interaction needs to turn "where did the user click/drag/press" into
// "what's the new cfg.commands array" -- hit-testing, drag/resize pixel<->
// cell math (snap-to-cell, clamped on-grid), add-button placement, slot
// assignment, and a tiny selection/page reducer. No window/document/canvas
// APIs anywhere in this file -- app.mjs (DOM glue) calls these with plain
// numbers/objects it reads off pointer events, then hands the result to
// model.mjs's validate() before committing it to the in-memory cfg. Every
// function here is a pure function of its arguments (new arrays/objects
// out, inputs never mutated), same convention as geometry.mjs/model.mjs --
// loadable by both the page and node, and node-tested (test_editor.mjs).
import { COLS, ROWS, cellSize, validatePlacement } from "./geometry.mjs";
import {
  MAX_SLOTS as MODEL_MAX_SLOTS,
  FEEDBACK_BIT_MAX as MODEL_FEEDBACK_BIT_MAX,
  BANKS as MODEL_BANKS,
  SLOTS_PER_BANK as MODEL_SLOTS_PER_BANK,
  bankFor as modelBankFor,
  slotInBank as modelSlotInBank,
  wireValuesFor as modelWireValuesFor,
} from "./model.mjs";

// Protocol v2 (Task 3): re-exported from model.mjs, the single source of
// truth for these two numbers (model.mjs's validate() is what actually
// enforces them) -- editor.mjs used to hand-duplicate its own MAX_SLOTS=32
// literal here, which is exactly the drift Task 1/2's own disclosed-scope
// notes flagged as deferred to this task (geometry v2 bumped it to 64).
export const MAX_SLOTS = MODEL_MAX_SLOTS;
// Protocol v3 bank split, re-exported here so app.mjs keeps taking its
// slot vocabulary from one import rather than reaching past editor.mjs
// into model.mjs for half of it.
export const BANKS = MODEL_BANKS;
export const SLOTS_PER_BANK = MODEL_SLOTS_PER_BANK;
export const bankFor = modelBankFor;
export const slotInBank = modelSlotInBank;
export const wireValuesFor = modelWireValuesFor;
export const FEEDBACK_BIT_MAX = MODEL_FEEDBACK_BIT_MAX;

// The 8 resize handles a selected button exposes, compass-point names
// (matches the 4 corners + 4 edge midpoints the property panel/canvas
// brief calls for). Order is draw order, not semantically significant.
export const HANDLES = ["nw", "n", "ne", "e", "se", "s", "sw", "w"];

const WEST = new Set(["nw", "w", "sw"]);
const EAST = new Set(["ne", "e", "se"]);
const NORTH = new Set(["nw", "n", "ne"]);
const SOUTH = new Set(["sw", "s", "se"]);

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

// ---------------------------------------------------------------------
// Hit-testing / pixel <-> cell conversion
// ---------------------------------------------------------------------

/**
 * cellAt(area, gap, px, py) -> integer 1..COLS*ROWS
 * The grid cell a raw canvas pixel point falls in, clamped to the grid's
 * own bounds when the point is outside `area` entirely (a click just past
 * the last row/column still resolves to the nearest edge cell -- never
 * returns null/out-of-range, so callers never need a separate "outside the
 * grid" branch for e.g. "click empty cell to add a button").
 */
export function cellAt(area, gap, px, py) {
  const { cellW, cellH } = cellSize(area, gap);
  const col = clamp(Math.floor((px - area.x - gap) / (cellW + gap)), 0, COLS - 1);
  const row = clamp(Math.floor((py - area.y - gap) / (cellH + gap)), 0, ROWS - 1);
  return row * COLS + col + 1;
}

/**
 * hitTest(commandsOnPage, area, gap, px, py) -> command | null
 * The command entry (from `commandsOnPage`, each already carrying at/w/h)
 * whose cell span contains the point, or null if the point lands on an
 * empty cell. Compares against the CELL the point falls in (via cellAt),
 * not raw pixel rects, so a click anywhere inside a button's gap-inclusive
 * footprint counts, matching how cellRect itself lays buttons out.
 */
export function hitTest(commandsOnPage, area, gap, px, py) {
  const at = cellAt(area, gap, px, py);
  const col = (at - 1) % COLS;
  const row = Math.floor((at - 1) / COLS);
  for (const cmd of commandsOnPage) {
    if (!Number.isInteger(cmd.at) || !Number.isInteger(cmd.w) || !Number.isInteger(cmd.h)) continue;
    const c0 = (cmd.at - 1) % COLS;
    const r0 = Math.floor((cmd.at - 1) / COLS);
    if (col >= c0 && col < c0 + cmd.w && row >= r0 && row < r0 + cmd.h) return cmd;
  }
  return null;
}

// ---------------------------------------------------------------------
// Drag (move) / resize
// ---------------------------------------------------------------------

/**
 * dragMoveAt(area, gap, orig, dxPx, dyPx) -> integer `at`
 * Candidate cell-anchor for a button being dragged by (dxPx, dyPx) pixels
 * from its original placement (`orig` = {at, w, h}): the pixel delta snaps
 * to whole cells (nearest, via Math.round of the delta / cell pitch), and
 * the result is clamped so the button's own w x h span always stays fully
 * on-grid (never a wrap/overflow candidate -- overlap with a SIBLING button
 * is a separate concern, see withPlacement/isValidPlacement below).
 */
export function dragMoveAt(area, gap, orig, dxPx, dyPx) {
  const { cellW, cellH } = cellSize(area, gap);
  const dCols = Math.round(dxPx / (cellW + gap));
  const dRows = Math.round(dyPx / (cellH + gap));
  const col0 = (orig.at - 1) % COLS;
  const row0 = Math.floor((orig.at - 1) / COLS);
  const newCol0 = clamp(col0 + dCols, 0, COLS - orig.w);
  const newRow0 = clamp(row0 + dRows, 0, ROWS - orig.h);
  return newRow0 * COLS + newCol0 + 1;
}

/**
 * resizePlacement(orig, handle, dxPx, dyPx, area, gap) -> {at, w, h}
 * Candidate placement for a button being resized by dragging one of the 8
 * HANDLES. A west/north handle moves the anchor (`at`) while shrinking/
 * growing the span from that edge (the OPPOSITE edge stays fixed); an
 * east/south handle only changes w/h (the anchor never moves). w/h are
 * always clamped to >= 1 and to the grid's own bounds (COLS/ROWS from the
 * anchor's fixed edge) -- a candidate this returns is always in-bounds on
 * its own, though it may still overlap a sibling (same "geometry only,
 * caller composes with validatePlacement" split as dragMoveAt).
 */
export function resizePlacement(orig, handle, dxPx, dyPx, area, gap) {
  const { cellW, cellH } = cellSize(area, gap);
  const dCols = Math.round(dxPx / (cellW + gap));
  const dRows = Math.round(dyPx / (cellH + gap));
  let col0 = (orig.at - 1) % COLS;
  let row0 = Math.floor((orig.at - 1) / COLS);
  let w = orig.w;
  let h = orig.h;

  if (WEST.has(handle)) {
    const newCol0 = clamp(col0 + dCols, 0, col0 + w - 1);
    w += col0 - newCol0;
    col0 = newCol0;
  } else if (EAST.has(handle)) {
    w = clamp(w + dCols, 1, COLS - col0);
  }

  if (NORTH.has(handle)) {
    const newRow0 = clamp(row0 + dRows, 0, row0 + h - 1);
    h += row0 - newRow0;
    row0 = newRow0;
  } else if (SOUTH.has(handle)) {
    h = clamp(h + dRows, 1, ROWS - row0);
  }

  return { at: row0 * COLS + col0 + 1, w, h };
}

/**
 * withPlacement(commandsOnPage, id, placement) -> new array
 * `commandsOnPage` with the entry matching `id` shallow-merged with
 * `placement` (e.g. {at, w, h} from dragMoveAt/resizePlacement) -- every
 * other entry is returned as-is. Never mutates the input.
 */
export function withPlacement(commandsOnPage, id, placement) {
  return commandsOnPage.map((c) => (c.id === id ? { ...c, ...placement } : c));
}

/**
 * isValidPlacement(commandsOnPage, id, placement) -> boolean
 * True iff swapping in `placement` for the entry `id` (see withPlacement)
 * leaves the whole page's placement valid per geometry.mjs's
 * validatePlacement (no wrap/overflow/overlap) -- the single check both the
 * live drag-tint preview and the drop-commit/revert decision share.
 */
export function isValidPlacement(commandsOnPage, id, placement) {
  return validatePlacement(withPlacement(commandsOnPage, id, placement)).ok;
}

// ---------------------------------------------------------------------
// Add / delete / kind change
// ---------------------------------------------------------------------

/**
 * firstFreeSlot(commands, max = 64) -> integer | null
 * Smallest slot number in 1..max not currently used by ANY command's
 * `slot` field (across the whole config, not just one page -- slots are
 * global per commands.lua's M.define uniqueness check). null if every slot
 * is taken. Geometry v2 (Task 1): max defaults to 64, not 32.
 */
export function firstFreeSlot(commands, max = MAX_SLOTS) {
  const used = new Set();
  for (const c of commands) if (Number.isInteger(c.slot)) used.add(c.slot);
  for (let s = 1; s <= max; s++) if (!used.has(s)) return s;
  return null;
}

/**
 * nextCommandId(commands, prefix = "cmd") -> string
 * A fresh `id` not already used by any command: `${prefix}1`,
 * `${prefix}2`, ... -- the first suffix not already taken.
 */
export function nextCommandId(commands, prefix = "cmd") {
  const used = new Set(commands.map((c) => c.id));
  let n = 1;
  while (used.has(`${prefix}${n}`)) n++;
  return `${prefix}${n}`;
}

/**
 * addButtonPlacement(commandsOnPage, atGuess) -> integer `at` | null
 * Placement for a brand-new 2x2 button on the page `commandsOnPage`
 * already occupies. Prefers the clicked cell (`atGuess`, clamped so the
 * 2x2 span stays on-grid); if that guess collides with an existing button,
 * falls back to the first free 2x2 span in reading order (mirrors
 * geometry.mjs's autoPlace scan). null if the page has no room left for a
 * 2x2 block at all.
 */
export function addButtonPlacement(commandsOnPage, atGuess) {
  const w = 2;
  const h = 2;
  const col0 = clamp((atGuess - 1) % COLS, 0, COLS - w);
  const row0 = clamp(Math.floor((atGuess - 1) / COLS), 0, ROWS - h);
  const guessAt = row0 * COLS + col0 + 1;
  const probe = (at) => [...commandsOnPage, { id: "__probe__", at, w, h }];
  if (validatePlacement(probe(guessAt)).ok) return guessAt;
  for (let at = 1; at <= COLS * ROWS; at++) {
    const c0 = (at - 1) % COLS;
    const r0 = Math.floor((at - 1) / COLS);
    if (c0 + w > COLS || r0 + h > ROWS) continue;
    if (validatePlacement(probe(at)).ok) return at;
  }
  return null;
}

/**
 * createButton(commands, page, atGuess) -> command | null
 * The full new-button flow for "click an empty cell": a 2x2 momentary
 * button placed via addButtonPlacement (scoped to `page`'s own commands),
 * given the next free id and the next free slot (scoped to ALL commands,
 * slots are global). Returns null if the page is full (no 2x2 room) or
 * every slot is already taken -- either way, the caller does nothing (the
 * click was a no-op), never a partially-built command.
 */
export function createButton(commands, page, atGuess) {
  const commandsOnPage = commands.filter((c) => c.page === page);
  const at = addButtonPlacement(commandsOnPage, atGuess);
  if (at === null) return null;
  const slot = firstFreeSlot(commands);
  if (slot === null) return null;
  return {
    id: nextCommandId(commands),
    label: "New Button",
    kind: "momentary",
    page,
    color: "steel",
    at,
    w: 2,
    h: 2,
    slot,
  };
}

/**
 * deleteCommand(commands, id) -> new array
 * `commands` with the entry matching `id` removed (no-op, same length, if
 * `id` isn't present).
 */
export function deleteCommand(commands, id) {
  return commands.filter((c) => c.id !== id);
}

/**
 * applyKindChange(cmd, commands, newKind) -> new command
 * `cmd` with `kind` switched to `newKind` and the kind-specific fields
 * reshaped to match (mirrors commands.lua's M.define per-kind field
 * requirements, model.mjs's own validate() chain -- protocol v2, Task 1/2:
 * momentary/state/proportional/label, "latched" and mode/modeValue no
 * longer exist anywhere):
 *   - momentary/state/proportional all require a plain CMD-band slot --
 *     switching TO any of these three keeps an already-valid slot
 *     unchanged (same "don't reassign what's already fine" contract the
 *     old momentary<->proportional case always had), or assigns a fresh
 *     free one (via firstFreeSlot, scoped to every OTHER command so `cmd`'s
 *     own prior slot, if any, is eligible to be reused) when `cmd` doesn't
 *     already carry one in range -- covers the "coming from label" case,
 *     which has no slot at all.
 *   - `feedbackBit` is state-kind-only (commands.lua's M.define) --
 *     switching AWAY from "state" drops it; switching TO "state" leaves it
 *     alone (nil = "no ack bit configured", a valid, common state -- this
 *     function never invents one; the feedbackBit manager UI is where a
 *     user opts in).
 *   - switching TO "label" drops `slot`/`feedbackBit`/`icon`/`image`
 *     entirely (commands.lua's M.define LABEL branch forbids all four) --
 *     `label`/`color`/`page`/`at`/`w`/`h` all carry over unchanged (a label
 *     still occupies grid cells and still has text + an optional color,
 *     just reinterpreted as a text tint rather than a face).
 * `commands` is read-only here (never mutated); the caller is responsible
 * for splicing the result back into its own cfg.commands array.
 */
export function applyKindChange(cmd, commands, newKind) {
  const next = { ...cmd, kind: newKind };
  if (newKind === "label") {
    delete next.slot;
    delete next.feedbackBit;
    delete next.icon;
    delete next.image;
    return next;
  }
  if (!Number.isInteger(next.slot) || next.slot < 1 || next.slot > MAX_SLOTS) {
    const others = commands.filter((c) => c.id !== cmd.id);
    next.slot = firstFreeSlot(others);
  }
  if (newKind !== "state") {
    delete next.feedbackBit;
  }
  return next;
}

// ---------------------------------------------------------------------
// feedbackBit manager data (protocol v2, Task 3)
// ---------------------------------------------------------------------

/**
 * firstFreeFeedbackBit(commands, max = FEEDBACK_BIT_MAX) -> integer | null
 * Smallest bit number in 0..max not currently used by ANY command's
 * `feedbackBit` field (global, same uniqueness scope as slots -- see
 * commands.lua's M.define). null if every bit 0..15 is already claimed.
 * Mirrors firstFreeSlot's own shape exactly, just 0-based and over a
 * smaller/different field.
 */
export function firstFreeFeedbackBit(commands, max = FEEDBACK_BIT_MAX) {
  const used = new Set();
  for (const c of commands) if (Number.isInteger(c.feedbackBit)) used.add(c.feedbackBit);
  for (let b = 0; b <= max; b++) if (!used.has(b)) return b;
  return null;
}

/**
 * buildFeedbackBitAssignments(commands, max = FEEDBACK_BIT_MAX) -> {bits}
 * `bits`: one entry per bit number 0..max, `{bit, commands}` -- `commands`
 * is every command currently claiming that feedbackBit (normally 0 or 1,
 * intentionally NOT deduped -- same "reflect live, possibly-still-invalid
 * editor state so the manager panel can flag a duplicate visually" contract
 * buildSlotAssignments' own doc comment describes). Mirrors
 * buildSlotAssignments' own shape, 16 chips (0..15) instead of 64.
 */
export function buildFeedbackBitAssignments(commands, max = FEEDBACK_BIT_MAX) {
  const bits = [];
  for (let b = 0; b <= max; b++) {
    bits.push({ bit: b, commands: commands.filter((c) => c.feedbackBit === b) });
  }
  return { bits };
}

// ---------------------------------------------------------------------
// Slot manager data
// ---------------------------------------------------------------------

/**
 * buildSlotAssignments(commands, max = 64) -> {slots}
 * `slots`: one entry per slot number 1..max, `{slot, commands}` --
 * `commands` is every command currently claiming that slot (normally 0 or
 * 1, but intentionally NOT deduped/filtered to exactly one -- this reflects
 * the LIVE, possibly-still-invalid editor state, e.g. two commands
 * momentarily sharing a slot mid-edit, so the slot manager panel can flag a
 * duplicate visually before the user fixes it; model.mjs's own validate()
 * is still the source of truth for whether the config as a whole is valid).
 * Protocol v2 (Task 1/3): 64 slots (was 32); the old `modeA`/`modeB`
 * result fields are GONE -- mode/modeValue no longer exist anywhere
 * (Global Constraints) -- see buildFeedbackBitAssignments (above) for their
 * closest analogue, the feedbackBit manager's own 0..15 chip data.
 */
export function buildSlotAssignments(commands, max = MAX_SLOTS) {
  const slots = [];
  for (let s = 1; s <= max; s++) {
    slots.push({ slot: s, commands: commands.filter((c) => c.slot === s) });
  }
  return { slots };
}

// ---------------------------------------------------------------------
// Selection / page reducer
// ---------------------------------------------------------------------

/**
 * selectionReducer(state, action) -> new state
 * Tiny state machine for "what's selected, what page is the canvas
 * showing": {type: "select", id}, {type: "clear"}, {type: "setPage",
 * page} (switching pages always clears the selection -- a selected button
 * on a page that's no longer showing would be a dangling reference to
 * something the user can't see or edit). Unknown action types return
 * `state` unchanged. `state` is never mutated.
 */
export function selectionReducer(state, action) {
  switch (action.type) {
    case "select":
      return { ...state, selectedId: action.id };
    case "clear":
      return { ...state, selectedId: null };
    case "setPage":
      return { ...state, page: action.page, selectedId: null };
    default:
      return state;
  }
}

// ---------------------------------------------------------------------
// Export/save gate (review finding, Task 2 follow-up)
// ---------------------------------------------------------------------

/**
 * exportGateState(validationOk) -> {open, save, deploy, download}
 * Which top-bar buttons should be ENABLED, given whether the current cfg
 * currently validates ok (model.mjs's validate(cfg).ok). Open always stays
 * enabled (opening a DIFFERENT, possibly-valid file is never blocked by the
 * CURRENT file being invalid); Save/Deploy/Download all gate on the same
 * validity flag -- there's nothing here yet that distinguishes "can't save"
 * from "can't deploy" from "can't download" (spec: "the app refuses to
 * export an invalid config"), but this stays a small pure function (not
 * just an inline `!!validationOk` at each of 3 call sites in app.mjs) so
 * the DECISION is node-testable independent of the DOM, and so a future
 * per-button distinction has one seam to change instead of three.
 */
export function exportGateState(validationOk) {
  const enabled = !!validationOk;
  return { open: true, save: enabled, deploy: enabled, download: enabled };
}

// ---------------------------------------------------------------------
// Page titles (editable tab names)
// ---------------------------------------------------------------------

/**
 * effectivePageTitle(builtinTitle, overrides, key) -> string
 * The title to show/use for page `key`: a non-empty (after trim) string
 * override from `overrides` (cfg.pageTitles, {key -> title}) wins;
 * anything else (missing key, non-string, empty/all-whitespace after
 * trim) falls back to `builtinTitle` verbatim. Mirrors ui/pages.lua's own
 * effectiveTitle() exactly (same trim rule, same "lenient, never a
 * validation failure" contract) MINUS that Lua function's own uppercase
 * step -- this one deliberately returns the title AS TYPED/STORED, not
 * uppercased, because it has two different callers with two different
 * needs: render.mjs's canvas rail (which uppercases at its own
 * `.toUpperCase()` call site, same "store as-typed, uppercase at render"
 * policy as the Lua side) and app.mjs's pages-panel title text input
 * (which must show the user's own typed text back to them, not a
 * shouting-cased rewrite of it).
 */
export function effectivePageTitle(builtinTitle, overrides, key) {
  if (overrides) {
    const v = overrides[key];
    if (typeof v === "string") {
      const trimmed = v.trim();
      if (trimmed !== "") return trimmed;
    }
  }
  return builtinTitle;
}

// ---------------------------------------------------------------------
// Settings-form number parsing (review finding: integer coercion)
// ---------------------------------------------------------------------

/**
 * parseSettingsNumber(raw, opts = {}) -> number | undefined
 * The pure decision behind app.mjs's bindNumber() event listener: what
 * value (if any) a Settings-panel number `<input>`'s raw text should commit
 * as. `undefined` means "not a number the caller should commit" (matches
 * bindNumber's own "ignore this keystroke, wait for a valid one" behavior --
 * e.g. mid-edit "-" or "" while typing "-5"), same convention as
 * addButtonPlacement/firstFreeSlot returning null for "no valid result".
 * `opts.integer` (default false) rounds a finite parse to the nearest
 * integer via Math.round -- for the four channel fields (Ch: Cmd/Arg/Mode
 * A/Mode B, app.mjs's wireSettingsForm), which feed straight into
 * commands.lua's M.bandPercent(slot)-style channel-number math on the radio
 * (ETHOS's own `form.addNumberField` for these same fields, main.lua's
 * buildSettingsForm, is an INTEGER field -- ETHOS channel numbers are never
 * fractional) -- the HTML `<input type="number" min="1">` for those fields
 * has no `step` attribute (so a browser's own up/down spinner already only
 * ever produces whole numbers), but nothing previously stopped a user from
 * TYPING "7.5" directly and having that fractional value land straight in
 * `state.cfg.channels.*`. The battery-threshold fields (step="0.1") pass no
 * `opts` (or `{integer: false}`) and keep their existing float behavior
 * unchanged.
 */
export function parseSettingsNumber(raw, opts = {}) {
  const v = parseFloat(raw);
  if (!Number.isFinite(v)) return undefined;
  return opts.integer ? Math.round(v) : v;
}
