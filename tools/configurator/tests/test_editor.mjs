// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/editor.mjs: pure hit-testing/drag/resize/add/slot/
// selection logic behind the canvas editor's direct-manipulation
// interactions. Uses a gap=0, cellW=cellH=100 area (1000x600, COLS=10 x
// ROWS=6) throughout so pixel<->cell pitch math has no rounding ambiguity
// -- every expected number below is hand-derived against that exact grid,
// not copied from the implementation.
import { createHarness } from "./helper.mjs";
import { autoPlace } from "../lib/geometry.mjs";
import {
  cellAt,
  hitTest,
  dragMoveAt,
  resizePlacement,
  withPlacement,
  isValidPlacement,
  firstFreeSlot,
  firstFreeFeedbackBit,
  BANKS,
  SLOTS_PER_BANK,
  bankFor,
  slotInBank,
  wireValuesFor,
  nextCommandId,
  addButtonPlacement,
  createButton,
  deleteCommand,
  applyKindChange,
  buildSlotAssignments,
  buildFeedbackBitAssignments,
  selectionReducer,
  exportGateState,
  effectivePageTitle,
  parseSettingsNumber,
  MAX_SLOTS,
  FEEDBACK_BIT_MAX,
} from "../lib/editor.mjs";

const t = createHarness();
const area = { x: 0, y: 0, w: 1000, h: 600 };
const gap = 0;

t.eq(MAX_SLOTS, 45, "sanity: editor.mjs's MAX_SLOTS is the protocol v3 ceiling (3 banks of 15)");
t.eq(BANKS * SLOTS_PER_BANK, MAX_SLOTS, "the bank split accounts for every slot, with none left over");
t.eq(bankFor(1), 1, "slot 1 is the first rung of bank 1");
t.eq(bankFor(SLOTS_PER_BANK), 1, "the last slot of bank 1 is still bank 1");
t.eq(bankFor(SLOTS_PER_BANK + 1), 2, "the next slot after it opens bank 2");
t.eq(slotInBank(SLOTS_PER_BANK + 1), 1, "...and lands on rung 1 of that bank");
t.eq(bankFor(MAX_SLOTS), BANKS, "the last slot sits in the last bank");
t.eq(slotInBank(MAX_SLOTS), SLOTS_PER_BANK, "...on its last rung");
{
  // The wire values are the radio's, not a second table typed here: a
  // mismatch means the browser would show a number the robot never sees.
  const w = wireValuesFor(SLOTS_PER_BANK + 1);
  t.eq(w.alt, 1050, "bank 2 is named by the middle value on the bank channel");
  t.eq(w.ladder, wireValuesFor(1).ladder, "the same rung in a different bank reuses the same ladder value");
}
t.eq(FEEDBACK_BIT_MAX, 15, "sanity: editor.mjs's FEEDBACK_BIT_MAX is sourced from model.mjs's constant");

// ---- cellAt -------------------------------------------------------------
t.eq(cellAt(area, gap, 5, 5), 1, "top-left pixel is cell 1");
t.eq(cellAt(area, gap, 150, 5), 2, "one cell right, same row");
t.eq(cellAt(area, gap, 5, 150), 11, "one cell down, same col (row 2, col 1)");
t.eq(cellAt(area, gap, 999, 599), 60, "bottom-right pixel is the last cell (60)");
t.eq(cellAt(area, gap, -500, -500), 1, "off-canvas negative point clamps to cell 1");
t.eq(cellAt(area, gap, 5000, 5000), 60, "off-canvas huge point clamps to the last cell");

// ---- hitTest --------------------------------------------------------------
{
  const cmds = [{ id: "a", at: 1, w: 2, h: 2 }];
  t.eq(hitTest(cmds, area, gap, 150, 50), cmds[0], "point inside a's 2x2 span hits a");
  t.eq(hitTest(cmds, area, gap, 250, 50), null, "point just outside a's span (col 2) hits nothing");
  t.eq(hitTest([], area, gap, 50, 50), null, "no commands on the page: never hits");
}

// ---- dragMoveAt -------------------------------------------------------
{
  const orig = { at: 1, w: 2, h: 2 };
  t.eq(dragMoveAt(area, gap, orig, 100, 0), 2, "drag one cell right: col0 0->1, at=2");
  t.eq(dragMoveAt(area, gap, orig, 0, 100), 11, "drag one cell down: row0 0->1, at=11");
  t.eq(dragMoveAt(area, gap, orig, 100, 100), 12, "drag one cell right + down: at=12");
  t.eq(dragMoveAt(area, gap, orig, -1000, 0), 1, "drag far past the left edge clamps: col0 can't go below 0");
  t.eq(dragMoveAt(area, gap, orig, 0, -1000), 1, "drag far past the top edge clamps: row0 can't go below 0");
}
{
  // Full-width button (w=10): can't move horizontally at all.
  const full = { at: 1, w: 10, h: 2 };
  t.eq(dragMoveAt(area, gap, full, 100, 0), 1, "a full-width button can't move right (no room)");
}

// ---- resizePlacement ----------------------------------------------------
{
  // East handle: only w changes, anchor fixed.
  const r = resizePlacement({ at: 1, w: 2, h: 2 }, "e", 100, 0, area, gap);
  t.eq(r.at, 1, "east-handle resize: anchor unchanged");
  t.eq(r.w, 3, "east-handle resize: w grows by one cell");
  t.eq(r.h, 2, "east-handle resize: h unchanged");
}
{
  // West handle, dragging left (negative dx): grows w, anchor shifts left.
  const r = resizePlacement({ at: 3, w: 2, h: 2 }, "w", -100, 0, area, gap);
  t.eq(r.at, 2, "west-handle drag-left: anchor shifts one cell left (col0 2->1)");
  t.eq(r.w, 3, "west-handle drag-left: w grows by one cell");
}
{
  // West handle, dragging right (positive dx): shrinks w, anchor shifts right.
  const r = resizePlacement({ at: 1, w: 3, h: 2 }, "w", 100, 0, area, gap);
  t.eq(r.at, 2, "west-handle drag-right: anchor shifts one cell right (col0 0->1)");
  t.eq(r.w, 2, "west-handle drag-right: w shrinks by one cell");
}
{
  // North handle: at=21 -> col0=0, row0=2.
  const r = resizePlacement({ at: 21, w: 2, h: 2 }, "n", 0, -100, area, gap);
  t.eq(r.at, 11, "north-handle drag-up: anchor shifts one row up (row0 2->1)");
  t.eq(r.h, 3, "north-handle drag-up: h grows by one cell");
}
{
  // South handle: only h changes.
  const r = resizePlacement({ at: 1, w: 2, h: 2 }, "s", 0, 100, area, gap);
  t.eq(r.at, 1, "south-handle resize: anchor unchanged");
  t.eq(r.h, 3, "south-handle resize: h grows by one cell");
}
{
  // Corner (se): both w and h grow, anchor fixed.
  const r = resizePlacement({ at: 1, w: 2, h: 2 }, "se", 100, 100, area, gap);
  t.eq(r.at, 1, "se-corner resize: anchor unchanged");
  t.eq(r.w, 3, "se-corner resize: w grows");
  t.eq(r.h, 3, "se-corner resize: h grows");
}
{
  // Corner (nw): at=13 -> col0=2, row0=1. Both anchor coords shift.
  const r = resizePlacement({ at: 13, w: 2, h: 2 }, "nw", -100, -100, area, gap);
  t.eq(r.at, 2, "nw-corner resize: anchor shifts up-left (row0 1->0, col0 2->1)");
  t.eq(r.w, 3, "nw-corner resize: w grows");
  t.eq(r.h, 3, "nw-corner resize: h grows");
}
{
  // Clamped: west handle can't push the anchor past the grid's own left edge.
  const r = resizePlacement({ at: 1, w: 2, h: 2 }, "w", -1000, 0, area, gap);
  t.eq(r.at, 1, "west-handle resize clamps: anchor can't go past col0=0");
  t.eq(r.w, 2, "west-handle resize clamps: w unchanged when already at the left edge");
}
{
  // Clamped: east handle can't grow w past the grid's own right edge.
  const r = resizePlacement({ at: 1, w: 2, h: 2 }, "e", 100000, 0, area, gap);
  t.eq(r.w, 10, "east-handle resize clamps: w maxes out at COLS - col0");
}

// ---- withPlacement / isValidPlacement ------------------------------------
{
  const cmds = [
    { id: "a", at: 1, w: 2, h: 2 },
    { id: "b", at: 3, w: 2, h: 2 },
  ];
  const moved = withPlacement(cmds, "a", { at: 5, w: 2, h: 2 });
  t.eq(moved[0].at, 5, "withPlacement updates the matching entry");
  t.eq(moved[1], cmds[1], "withPlacement leaves the non-matching entry untouched (same reference)");
  t.eq(cmds[0].at, 1, "withPlacement never mutates the input array's own entries");

  t.ok(!isValidPlacement(cmds, "a", { at: 3, w: 2, h: 2 }), "moving a onto b's cell is invalid (overlap)");
  t.ok(isValidPlacement(cmds, "a", { at: 5, w: 2, h: 2 }), "moving a to a free cell is valid");
}

// ---- firstFreeSlot ------------------------------------------------------
{
  t.eq(firstFreeSlot([{ slot: 1 }, { slot: 2 }, { slot: 4 }]), 3, "first gap in a sparse slot list");
  t.eq(firstFreeSlot([{ kind: "label" }, { slot: 1 }]), 2, "non-slotted (label) entries are ignored");
  const full = [];
  for (let s = 1; s <= MAX_SLOTS; s++) full.push({ slot: s });
  t.eq(firstFreeSlot(full), null, "every slot 1..45 taken: no free slot");
}

// ---- firstFreeFeedbackBit ------------------------------------------------
{
  t.eq(firstFreeFeedbackBit([{ feedbackBit: 0 }, { feedbackBit: 1 }, { feedbackBit: 3 }]), 2, "first gap in a sparse feedbackBit list");
  t.eq(firstFreeFeedbackBit([{ kind: "momentary" }, { feedbackBit: 0 }]), 1, "non-feedbackBit entries are ignored");
  const full = [];
  for (let b = 0; b <= FEEDBACK_BIT_MAX; b++) full.push({ feedbackBit: b });
  t.eq(firstFreeFeedbackBit(full), null, "every bit 0..15 taken: no free bit");
}

// ---- nextCommandId --------------------------------------------------------
{
  t.eq(nextCommandId([{ id: "foo" }]), "cmd1", "no cmdN ids yet: starts at cmd1");
  t.eq(nextCommandId([{ id: "cmd1" }, { id: "cmd2" }]), "cmd3", "next after a contiguous run");
  t.eq(nextCommandId([{ id: "cmd1" }, { id: "cmd3" }]), "cmd2", "fills the first gap, not just past the max");
}

// ---- addButtonPlacement ---------------------------------------------------
{
  t.eq(addButtonPlacement([], 1), 1, "empty page: guessed cell honored verbatim");
  t.eq(addButtonPlacement([], 10), 9, "guess at the right edge (col 9) clamps left so the 2x2 span fits");
  t.eq(
    addButtonPlacement([{ id: "a", at: 1, w: 2, h: 2 }], 1),
    3,
    "guess collides with an existing button: falls back to the next free 2x2 span (at=3)"
  );
  const fifteen = [];
  for (let i = 0; i < 15; i++) fifteen.push({ id: "f" + i });
  const filled = autoPlace(fifteen).entries; // exactly fills the 60-cell grid, 15 * 2x2
  t.eq(addButtonPlacement(filled, 1), null, "a completely full page has no room for a new 2x2 button");
}

// ---- createButton -----------------------------------------------------
{
  const cmd = createButton([], "sounds", 1);
  t.ok(cmd !== null, "createButton on an empty config succeeds");
  t.eq(cmd.id, "cmd1", "createButton assigns the first free id");
  t.eq(cmd.page, "sounds", "createButton stamps the requested page");
  t.eq(cmd.kind, "momentary", "createButton defaults to momentary");
  t.eq(cmd.at, 1, "createButton honors the clicked cell");
  t.eq(cmd.w, 2, "createButton defaults to w=2");
  t.eq(cmd.h, 2, "createButton defaults to h=2");
  t.eq(cmd.slot, 1, "createButton assigns the first free slot");
}
{
  // Slot scoping is GLOBAL (across pages); placement scoping is PER-PAGE.
  const existing = [{ id: "x", page: "moves", at: 1, w: 2, h: 2, slot: 1, kind: "momentary" }];
  const cmd = createButton(existing, "sounds", 1);
  t.eq(cmd.at, 1, "placement ignores a same-`at` button on a DIFFERENT page");
  t.eq(cmd.slot, 2, "slot assignment is global: skips a slot used on another page");
  t.eq(cmd.id, "cmd1", "id generation doesn't collide with a differently-prefixed existing id");
}
{
  const fifteen = [];
  for (let i = 0; i < 15; i++) fifteen.push({ id: "f" + i, page: "sounds" });
  const full = autoPlace(fifteen).entries.map((c) => ({ ...c, page: "sounds" }));
  t.eq(createButton(full, "sounds", 1), null, "createButton on a full page returns null");
}
{
  const noSlots = [];
  for (let s = 1; s <= MAX_SLOTS; s++) noSlots.push({ id: "s" + s, page: "elsewhere", slot: s });
  t.eq(createButton(noSlots, "sounds", 1), null, "createButton with every slot taken returns null (target page itself is empty)");
}

// ---- deleteCommand ----------------------------------------------------
{
  const cmds = [{ id: "a" }, { id: "b" }];
  t.deepEq(deleteCommand(cmds, "a"), [{ id: "b" }], "deleteCommand removes the matching entry");
  t.deepEq(deleteCommand(cmds, "zzz"), cmds, "deleteCommand is a no-op for an unknown id");
  t.eq(cmds.length, 2, "deleteCommand never mutates the input array");
}

// ---- applyKindChange (protocol v2: momentary/state/proportional/label) --
{
  const cmd = { id: "a", kind: "momentary", slot: 5, label: "X", page: "sounds", at: 1, w: 2, h: 2 };
  const next = applyKindChange(cmd, [cmd], "label");
  t.eq(next.kind, "label", "kind switches to label");
  t.eq("slot" in next, false, "momentary->label drops slot");
  t.eq("feedbackBit" in next, false, "momentary->label drops feedbackBit (was absent, stays absent)");
  t.eq("icon" in next, false, "momentary->label drops icon");
  t.eq("image" in next, false, "momentary->label drops image");
  t.eq(next.label, "X", "applyKindChange preserves unrelated fields (label text)");
  t.eq(next.at, 1, "applyKindChange preserves unrelated fields (at)");
  t.eq(cmd.kind, "momentary", "applyKindChange never mutates the input command");
}
{
  // label -> a slotted kind: no slot to keep, so a fresh one is assigned,
  // skipping a sibling's claimed slot.
  const cmd = { id: "a", kind: "label", label: "Y", page: "page3", at: 3, w: 2, h: 2 };
  const other = { id: "other", slot: 1, kind: "momentary" };
  const next = applyKindChange(cmd, [cmd, other], "momentary");
  t.eq(next.kind, "momentary", "kind switches to momentary");
  t.eq(next.slot, 2, "label->momentary assigns the first free slot, skipping the sibling's slot 1");
}
{
  // Already has a valid, unique slot: kind-change to another slotted kind
  // keeps it rather than reassigning.
  const cmd = { id: "a", kind: "momentary", slot: 5, page: "page3", at: 1, w: 2, h: 1 };
  const next = applyKindChange(cmd, [cmd], "proportional");
  t.eq(next.slot, 5, "an already-valid slot survives a momentary->proportional kind change unchanged");
}
{
  // feedbackBit is state-kind-only: switching AWAY from state drops it;
  // switching TO state leaves any existing feedbackBit (or its absence)
  // untouched -- this function never invents a bit on its own.
  const cmd = { id: "a", kind: "state", slot: 5, feedbackBit: 3, page: "page3", at: 1, w: 2, h: 2 };
  const toMomentary = applyKindChange(cmd, [cmd], "momentary");
  t.eq("feedbackBit" in toMomentary, false, "state->momentary drops feedbackBit");
  t.eq(toMomentary.slot, 5, "state->momentary keeps the already-valid slot");

  const bare = { id: "b", kind: "momentary", slot: 6, page: "page3", at: 3, w: 2, h: 2 };
  const toState = applyKindChange(bare, [bare], "state");
  t.eq("feedbackBit" in toState, false, "momentary->state does NOT invent a feedbackBit (stays absent/optional)");
  t.eq(toState.kind, "state", "kind switches to state");
}

// ---- buildSlotAssignments (protocol v3: 45 slots across 3 banks) --------
{
  const commands = [
    { id: "a", slot: 1 },
    { id: "b", slot: 1 },
    { id: "c", slot: 3 },
  ];
  const { slots } = buildSlotAssignments(commands, 5);
  t.eq(slots.length, 5, "buildSlotAssignments returns exactly `max` slot entries");
  t.eq(slots[0].slot, 1, "slot entries are 1-indexed in order");
  t.eq(slots[0].commands.length, 2, "slot 1 shows BOTH commands claiming it (duplicate, not deduped)");
  t.eq(slots[1].commands.length, 0, "slot 2 has no claimants");
  t.eq(slots[2].commands.length, 1, "slot 3 has exactly c");
  t.eq(slots[2].commands[0].id, "c", "slot 3's claimant is c");
}
{
  const { slots } = buildSlotAssignments([]);
  t.eq(slots.length, MAX_SLOTS, "buildSlotAssignments defaults to MAX_SLOTS (45) entries");
}

// ---- buildFeedbackBitAssignments ------------------------------------------
{
  const commands = [
    { id: "a", kind: "state", feedbackBit: 0 },
    { id: "b", kind: "state", feedbackBit: 0 },
    { id: "c", kind: "state", feedbackBit: 2 },
    { id: "d", kind: "momentary" },
  ];
  const { bits } = buildFeedbackBitAssignments(commands, 3);
  t.eq(bits.length, 4, "buildFeedbackBitAssignments returns max+1 entries (0-indexed, inclusive)");
  t.eq(bits[0].bit, 0, "bit entries are 0-indexed in order");
  t.eq(bits[0].commands.length, 2, "bit 0 shows BOTH commands claiming it (duplicate, not deduped)");
  t.eq(bits[1].commands.length, 0, "bit 1 has no claimants");
  t.eq(bits[2].commands.length, 1, "bit 2 has exactly c");
  t.eq(bits[2].commands[0].id, "c", "bit 2's claimant is c");
}
{
  const { bits } = buildFeedbackBitAssignments([]);
  t.eq(bits.length, FEEDBACK_BIT_MAX + 1, "buildFeedbackBitAssignments defaults to 0..FEEDBACK_BIT_MAX inclusive (16 chips)");
}

// ---- selectionReducer ---------------------------------------------------
{
  const s0 = { selectedId: null, page: "sounds" };
  const s1 = selectionReducer(s0, { type: "select", id: "x" });
  t.eq(s1.selectedId, "x", "select action sets selectedId");
  t.eq(s1.page, "sounds", "select action leaves page unchanged");

  const s2 = selectionReducer(s1, { type: "clear" });
  t.eq(s2.selectedId, null, "clear action clears selectedId");

  const s3 = selectionReducer(s1, { type: "setPage", page: "moves" });
  t.eq(s3.page, "moves", "setPage action switches the page");
  t.eq(s3.selectedId, null, "setPage action also clears the selection");

  const s4 = selectionReducer(s0, { type: "unknown" });
  t.ok(s4 === s0, "an unrecognized action returns the same state reference unchanged");
}

// ---- exportGateState (review finding: gate Save/Deploy/Download while
// the config is invalid) --------------------------------------------------
{
  const ok = exportGateState(true);
  t.eq(ok.open, true, "Open is always enabled when valid");
  t.eq(ok.save, true, "Save is enabled when valid");
  t.eq(ok.deploy, true, "Deploy is enabled when valid");
  t.eq(ok.download, true, "Download is enabled when valid");

  const bad = exportGateState(false);
  t.eq(bad.open, true, "Open stays enabled even when invalid (opening a different file is never blocked)");
  t.eq(bad.save, false, "Save is disabled when invalid");
  t.eq(bad.deploy, false, "Deploy is disabled when invalid");
  t.eq(bad.download, false, "Download is disabled when invalid");

  t.eq(exportGateState(undefined).save, false, "a falsy-but-not-strictly-false validationOk still disables (coerced)");
}

// ---- effectivePageTitle (editable tab names) -----------------------------
{
  t.eq(effectivePageTitle("Sounds", { sounds: "Show Time" }, "sounds"), "Show Time",
    "a non-empty override wins, returned AS TYPED (not uppercased -- that's the caller's job)");
  t.eq(effectivePageTitle("Sounds", { sounds: "  Show Time  " }, "sounds"), "Show Time",
    "override is trimmed");
  t.eq(effectivePageTitle("Sounds", { sounds: "" }, "sounds"), "Sounds",
    "empty-string override is ignored, built-in title stands");
  t.eq(effectivePageTitle("Sounds", { sounds: "   " }, "sounds"), "Sounds",
    "whitespace-only override is ignored (trims to empty)");
  t.eq(effectivePageTitle("Sounds", { sounds: 42 }, "sounds"), "Sounds",
    "non-string override is ignored, not a validation failure");
  t.eq(effectivePageTitle("Sounds", { moves: "Go" }, "sounds"), "Sounds",
    "override for a DIFFERENT key doesn't affect this one");
  t.eq(effectivePageTitle("Sounds", {}, "sounds"), "Sounds",
    "empty overrides object: built-in title stands");
  t.eq(effectivePageTitle("Sounds", undefined, "sounds"), "Sounds",
    "undefined overrides (e.g. cfg.pageTitles missing entirely): built-in title stands");
  t.eq(effectivePageTitle("Sounds", null, "sounds"), "Sounds",
    "null overrides: built-in title stands");
}

// ---- parseSettingsNumber (review finding: integer coercion for the four
// channel fields -- app.mjs's bindNumber()'s pure decision seam) ----------
{
  t.eq(parseSettingsNumber("7"), 7, "plain integer text, no opts: passes through as a float-typed 7");
  t.eq(parseSettingsNumber("7.5"), 7.5, "fractional text, no opts (battery-threshold fields): kept fractional");
  t.eq(parseSettingsNumber(""), undefined, "empty text: undefined (caller ignores, waits for a valid keystroke)");
  t.eq(parseSettingsNumber("abc"), undefined, "non-numeric text: undefined, never NaN leaking to the caller");
  t.eq(parseSettingsNumber("-"), undefined, "a bare minus sign (mid-typing \"-5\"): undefined, not committed yet");
  t.eq(parseSettingsNumber("-3.2"), -3.2, "negative fractional text, no opts: passes through");

  t.eq(parseSettingsNumber("7", { integer: true }), 7, "integer opt on already-whole text: unchanged");
  t.eq(parseSettingsNumber("7.5", { integer: true }), 8, "integer opt rounds .5 up (Math.round) -- channel fields (Ch: Cmd/Arg/Mode A/Mode B) never commit a fractional channel number");
  t.eq(parseSettingsNumber("7.4", { integer: true }), 7, "integer opt rounds .4 down");
  t.eq(parseSettingsNumber("-3.6", { integer: true }), -4, "integer opt rounds a negative value too");
  t.eq(parseSettingsNumber("", { integer: true }), undefined, "integer opt on empty text: still undefined, not 0");
  t.eq(parseSettingsNumber("abc", { integer: true }), undefined, "integer opt on non-numeric text: still undefined");
}

t.done();
