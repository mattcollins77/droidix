// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: config model + validation parity (Task 1,
// 2026-08-04-droidix-configurator). validate(cfg) is a JS port of the SAME
// resolve chain main.lua's resolveCommands() runs, in the SAME order, so a
// config this rejects is exactly a config that would trip main.lua's own
// `commandsBad` in-memory fallback (and vice versa) -- see
// tests/test_configurator_fixtures.lua for the cross-language proof against
// the REAL Lua modules, and this file's own tests (test_model.mjs) for the
// shared-fixture-manifest-driven proof on this side.
//
// Fix-wave finding 3 (Important, scope correction -- the parity claim above
// is precise, but easy to over-read): validate() mirrors resolveCommands()
// SPECIFICALLY, and resolveCommands() itself already assumes ALREADY-
// MIGRATED input -- on the radio, config.lua's Config.load ALWAYS runs
// C.migrate() before resolveCommands ever sees a loaded file, so a raw
// pre-v2 shape (kind="latched", old sounds/moves/moods/sliders page keys)
// never actually reaches it in practice. validate() alone, called directly
// against a freshly-parsed file, does NOT carry that same precondition for
// free -- it used to reject a genuine old file outright (the "latched" kind
// has its own dedicated rejected error class specifically because it's
// meant to have been migrated already). migrate() (below) closes that gap:
// app.mjs's Open flow now runs it immediately after parse(), before
// validate() or anything else touches the result -- the same
// deserialize-then-migrate order config.lua's Config.load itself uses --
// so "the web app validates exactly like the radio" is now true for a
// genuine pre-v2 file too, not just an already-current-schema one.
//
// The chain, precedence exactly matching main.lua's resolveCommands +
// commands.lua's M.define + ui/pages.lua's PG.pagesFor + ui/grid.lua's
// G.validate (in THIS order -- an entry that fails more than one check only
// ever reports the FIRST one, same as the Lua chain's own `error()`-on-
// first-problem, `pcall`-caught semantics):
//
//   1. cfg.commands isn't a table at all (JS: not an object/array)
//      -> invalid, class "type".
//   2. cfg.commands is present but EMPTY (no keys, whether array- or
//      object-shaped -- Lua can't tell an empty map from an empty array
//      either) -> VALID (means "use the built-in starter set" -- main.lua's
//      resolveCommands seeds it, doesn't mark commandsBad).
//   3. cfg.commands is non-empty but not a proper sequential array (a
//      map-shaped table, `#cmds==0` in Lua terms) -> invalid, class
//      "shape".
//   4. Per-entry shape/kind/color/slot/feedbackBit checks (commands.lua's
//      M.define, protocol v2): missing/duplicate id, missing label/page,
//      invalid color, a "latched" kind rejected with its own migrate-hint
//      class (distinct from a genuinely unknown kind), a stray mode/
//      modeValue/toggleBit field rejected on ANY kind, kind-specific slot
//      range (1..64)+uniqueness (momentary/state/proportional all use a
//      plain CMD-band slot now), unknown kind, then feedbackBit (optional
//      int 0..15, unique, state-kind only). See defineCommands() below for
//      the exact per-check error classes (mirroring M.define's own check
//      order id -> dup-id -> label -> page -> color -> latched-hint ->
//      mode-field-sweep -> kind block -> feedbackBit).
//   5. Grid auto-placement per page (main.lua's autoPlaceByPage / ui/
//      grid.lua's G.autoPlace, class "capacity" on exhaustion) -- runs for
//      EVERY page group referenced, including an unknown one; this really
//      does run before the unknown-page check below, matching
//      resolveCommands' own call order.
//   6. Unknown page keys (ui/pages.lua's PG.pagesFor, class "page"),
//      checked in the ORIGINAL command list order (not grouped-by-page
//      order), matching PG.pagesFor's own `ipairs(commandTable.list)` scan.
//   7. Per-(known, referenced)-page grid placement validation (ui/grid.lua's
//      G.validate, classes "shape"/"size"/"range"/"wrap"/"overflow"/
//      "overlap" -- see geometry.mjs), in PG.pagesFor's own canonical page
//      order (sounds, moves, moods, sliders -- "settings" is never grid-
//      validated, mirroring PG.pagesFor's own CANONICAL_ORDER exclusion).
//
// No window/document/browser APIs; loadable by both the page and node.
import { colorNames, pageMeta, defaults, protocol } from "../data/generated.mjs";
import { autoPlace, validatePlacement } from "./geometry.mjs";

const COLOR_NAMES = new Set(colorNames);
const PAGE_KEYS = new Set(pageMeta.map((p) => p.key));
// PG.pagesFor's own CANONICAL_ORDER: every cataloged page except
// "settings" (ui/pages.lua's own comment: settings is gear-opened UI, never
// a command-routed page, so G.validate never runs against it).
const CANONICAL_PAGE_ORDER = pageMeta.filter((p) => p.key !== "settings").map((p) => p.key);

// Protocol v2 (2026-08-04-droidix-protocol-v2, Task 1): LATCHED -> STATE
// (see commands.lua's own header comment on the kind rename). "latched" is
// still checked for explicitly below (defineCommands), just no longer as a
// member of the live KIND set -- it survives only as a rejected value with
// its own migrate-hint error class. Addendum 2 (Task 2): LABEL joins the
// live set -- a non-interactive marker (see defineCommands' own LABEL
// branch below). Task 3 owns the full parity pass for it: the kind-selector
// UI (app.mjs), fixture coverage (valid-custom.lua's own label entry,
// invalid-label-with-slot.lua), and this KIND export itself, imported
// directly by editor.mjs's applyKindChange and app.mjs's property panel.
export const KIND = { MOMENTARY: "momentary", STATE: "state", PROPORTIONAL: "proportional", LABEL: "label" };
// Protocol v3 (ladder + bank): 45 buttons, 15 per bank across 3 banks.
// Every one of these numbers comes from commands.lua via the generated
// snapshot -- editor.mjs's slot manager and images.mjs/app.mjs read them
// from here, so there is one source of truth rather than a second
// hand-typed copy drifting from the radio's.
export const SLOTS_PER_BANK = protocol.SLOTS_PER_BANK;
export const BANKS = protocol.BANKS;
export const MAX_SLOTS = protocol.MAX_SLOTS;
export const FEEDBACK_BIT_MAX = protocol.FEEDBACK_BIT_MAX;

/**
 * bankFor(slot) -> 1..BANKS
 * slotInBank(slot) -> 1..SLOTS_PER_BANK (the rung on the ladder channel)
 *
 * The same split commands.lua's M.bankFor/M.slotInBank do: slots fill bank
 * 1 first, so a console that stays under 15 buttons never switches banks
 * and never pays the bank-settle delay.
 */
export function bankFor(slot) {
  return Math.floor((slot - 1) / SLOTS_PER_BANK) + 1;
}
export function slotInBank(slot) {
  return ((slot - 1) % SLOTS_PER_BANK) + 1;
}
/** The raw SBUS pair a slot transmits: {ladder, alt}. */
export function wireValuesFor(slot) {
  return {
    ladder: protocol.LADDER_SBUS[slotInBank(slot) - 1],
    alt: protocol.ALT_SBUS[bankFor(slot) - 1],
  };
}

function err(path, msg, cls) {
  return { path, msg, class: cls };
}

// ---------------------------------------------------------------------
// migrate: pre-v2 (v4-and-earlier) file support (fix-wave finding 3,
// Important)
// ---------------------------------------------------------------------
// Ported field-for-field from scripts/droidix/config.lua's three v5
// migration steps -- migrateLatchedCommands, migratePageKeys,
// migratePageTitles (see each Lua function's own comment for the full
// rationale; this port mirrors their exact algorithms, including slot
// auto-assign determinism and the page3 collision-reflow strip). Config.lua
// itself also runs fillMissing() (default-key filling) and stamps
// `version` inside C.migrate() -- deliberately NOT ported here: neither
// affects cfg.commands/cfg.pageTitles (fillMissing's own defaults for both
// are empty tables, a no-op against anything migration already produced --
// see config.lua's C.migrate comment), and nothing downstream in this file
// (validate(), the property panel, Save/Deploy) reads cfg.version at all.
//
// Before this port existed, opening a genuine pre-v2 file (kind="latched"
// commands, old sounds/moves/moods/sliders page keys) in the configurator
// always failed validate() outright -- "latched" has its own rejected
// migrate-hint error class (kind-latched, defineCommands below) precisely
// BECAUSE it's meant to be migrated before it ever reaches validate(), the
// same as it is on the radio (config.lua's C.load ALWAYS runs C.migrate
// before main.lua's resolveCommands ever sees a loaded file) -- the
// configurator's Open flow just never actually did that migration step.
// app.mjs's loadFromFile() now calls migrate(parsed.value) immediately
// after parse(), before anything else touches the opened cfg (mirroring
// config.lua's own Config.load = deserialize + migrate, in that order).
//
// These are dependency-free by design (same convention config.lua's own
// header comment states for its migration functions) -- pure functions
// over plain objects/arrays, no imports beyond MAX_SLOTS/PAGE_KEY_MAP
// already declared in this module. Like config.lua's versions, they mutate
// entries IN PLACE (never aliasing a caller's own array, but the individual
// command/pageTitles objects ARE the same references passed in) -- safe
// here because the only caller (app.mjs's loadFromFile) runs this exactly
// once on an object graph fresh out of codec.mjs's parse(), which nothing
// else holds a reference to yet.
const PAGE_KEY_MAP = { sounds: "page1", moves: "page2", moods: "page3", sliders: "page3" };
const MIGRATE_GRID_COLS = 10;
const MIGRATE_GRID_ROWS = 6;

/**
 * migrateLatchedCommands(commands) -> commands
 * Converts every old kind="latched" entry to kind="state" and strips the
 * retired mode/modeValue/toggleBit fields from EVERY entry regardless of
 * kind -- see config.lua's function of the same name for the full
 * rationale (a latched entry never carried a slot; one is assigned
 * deterministically, lowest unused 1..MAX_SLOTS in array order, matching
 * config.lua's own firstFreeSlot scan exactly -- MAX_SLOTS here is the SAME
 * exported constant defineCommands' own slot-range check uses, so there's
 * no second hand-typed 64 to drift). Slot-exhaustion drops that ONE entry
 * (never the whole array) -- config.lua's own documented fallback. A
 * non-array `commands` (not a table at all, or a map-shaped/genuinely-empty
 * one -- codec.mjs's parse() never produces an array for either) passes
 * through completely unchanged, same guard config.lua's own ipairs-based
 * walk needs and for the identical reason (never silently replace a
 * map-shaped table with an empty array).
 */
export function migrateLatchedCommands(commands) {
  if (!Array.isArray(commands) || commands.length === 0) return commands;

  const usedSlots = new Set();
  for (const cmd of commands) {
    if (cmd && typeof cmd === "object" && Number.isInteger(cmd.slot)) usedSlots.add(cmd.slot);
  }
  function firstFreeSlot() {
    for (let s = 1; s <= MAX_SLOTS; s++) {
      if (!usedSlots.has(s)) return s;
    }
    return null;
  }

  const out = [];
  for (const cmd of commands) {
    if (cmd === null || typeof cmd !== "object") {
      out.push(cmd);
      continue;
    }
    const wasLatched = cmd.kind === "latched";
    if (wasLatched) cmd.kind = "state";
    delete cmd.mode;
    delete cmd.modeValue;
    delete cmd.toggleBit;
    if (wasLatched && !Number.isInteger(cmd.slot)) {
      const slot = firstFreeSlot();
      if (slot !== null) {
        cmd.slot = slot;
        usedSlots.add(slot);
        out.push(cmd);
      }
      // else: MAX_SLOTS exhausted -- drop this ONE entry, mirrors
      // config.lua's migrateLatchedCommands exactly.
    } else {
      out.push(cmd);
    }
  }
  return out;
}

// Same self-contained 10x6 cell-occupancy scan as config.lua's own
// pageCollides -- deliberately duplicated rather than imported from
// geometry.mjs's autoPlace/validatePlacement (which use the SAME COLS/ROWS
// via data/generated.mjs's gridConsts already), matching config.lua's own
// "dependency-free migration step" convention exactly (that file's own
// comment: doesn't require ui/grid.lua either, for the identical reason).
function pageCollides(entries) {
  const occupied = new Set();
  for (const e of entries) {
    if (!Number.isInteger(e.at)) continue;
    const w = Number.isInteger(e.w) ? e.w : 2;
    const h = Number.isInteger(e.h) ? e.h : 2;
    const col0 = (e.at - 1) % MIGRATE_GRID_COLS;
    const row0 = Math.floor((e.at - 1) / MIGRATE_GRID_COLS);
    if (col0 + w > MIGRATE_GRID_COLS || row0 + h > MIGRATE_GRID_ROWS) return true;
    for (let r = 0; r < h; r++) {
      for (let c = 0; c < w; c++) {
        const cell = (row0 + r) * MIGRATE_GRID_COLS + (col0 + c) + 1;
        if (occupied.has(cell)) return true;
        occupied.add(cell);
      }
    }
  }
  return false;
}

/**
 * migratePageKeys(commands) -> commands
 * Remaps the old four page keys onto the new canonical three -- sounds->
 * page1, moves->page2, moods AND sliders BOTH ->page3 -- then, if moods and
 * sliders' merged page3 entries collide (each was previously validated
 * against its OWN independent 10x6 grid), strips at/w/h from EVERY page3
 * entry so this module's OWN validate() (which already runs autoPlace() per
 * page group, geometry.mjs) reflows the whole page fresh and
 * deterministically the next time it runs -- no need to call autoPlace()
 * here directly, unlike a naive port might; validate()'s existing per-page
 * autoPlace step already treats any entry missing `at` as needing
 * placement (geometry.mjs's autoPlace, its own comment), which is exactly
 * what deleting at/w/h below produces. See config.lua's migratePageKeys for
 * the identical algorithm this mirrors, including the map-shaped/empty
 * pass-through guard.
 */
export function migratePageKeys(commands) {
  if (!Array.isArray(commands) || commands.length === 0) return commands;

  const out = commands.slice();
  for (const cmd of out) {
    if (cmd && typeof cmd === "object" && typeof cmd.page === "string" && PAGE_KEY_MAP[cmd.page]) {
      cmd.page = PAGE_KEY_MAP[cmd.page];
    }
  }

  const page3 = out.filter((cmd) => cmd && typeof cmd === "object" && cmd.page === "page3");
  if (page3.length > 0 && pageCollides(page3)) {
    for (const cmd of page3) {
      delete cmd.at;
      delete cmd.w;
      delete cmd.h;
    }
  }
  return out;
}

/**
 * migratePageTitles(pageTitles) -> pageTitles
 * The same sounds/moves/moods/sliders -> page1/page2/page3 remap, applied
 * to cfg.pageTitles -- moods wins deterministically if both moods and
 * sliders have a title (there's no PLACEMENT collision concept for a
 * title), matching config.lua's own tie-break exactly (that file's own
 * comment: "moods' state-kind buttons read as the more primary content").
 * The tie-break is checked EXPLICITLY (`k === "moods"`), so the result is
 * the same regardless of Object.keys() enumeration order.
 */
export function migratePageTitles(pageTitles) {
  if (pageTitles === null || typeof pageTitles !== "object" || Array.isArray(pageTitles)) return pageTitles;
  const out = {};
  for (const k of Object.keys(pageTitles)) {
    const newKey = PAGE_KEY_MAP[k] || k;
    if (out[newKey] === undefined || k === "moods") {
      out[newKey] = pageTitles[k];
    }
  }
  return out;
}

/**
 * migrate(cfg) -> cfg
 * The single entry point app.mjs's Open flow calls, mirroring
 * config.lua's own Config.load = deserialize THEN migrate (in that order,
 * unconditionally, every load) -- see this section's own header comment for
 * why fillMissing/version-stamping aren't ported. `cfg` must already be the
 * parsed object (codec.mjs's parse().value) -- a non-object `cfg` (parse()
 * never actually produces one, but defensive regardless) passes through
 * completely unchanged, letting validate() report its own "commands must be
 * a table" error downstream exactly as it would have pre-migration.
 *
 * Bug fix (2026-08-05-droidix-deploy-trust review follow-up, live-
 * reproduced via Playwright while verifying that same review's Important
 * fix): `cfg.commands`/`cfg.pageTitles` are now only ever reassigned when
 * the corresponding migrate*() helper's OWN input was already present
 * (`!== undefined`). The helpers themselves already pass an absent field
 * straight through unchanged (migrateLatchedCommands(undefined) ->
 * undefined, migratePageTitles(undefined) -> undefined -- see each one's
 * own "non-array/non-object passes through unchanged" doc comment/test) --
 * but this function used to reassign that `undefined` result back onto
 * `cfg` UNCONDITIONALLY, which in JS creates a brand-new OWN property
 * (`cfg.pageTitles = undefined` is NOT the same as `cfg.pageTitles` never
 * having existed -- `Object.keys(cfg)`/a `for...in` now includes
 * "pageTitles" either way, this codec's own serializeValue() included).
 * codec.mjs's serialize() throws outright the moment it walks ANY object
 * key whose value is `undefined` ("cannot serialize value of type
 * undefined") -- harmless for as long as serialize() was only ever called
 * at an explicit Save/Deploy/Download click (gated behind validate().ok
 * passing first for Save/Deploy, and any file missing `commands`/
 * `pageTitles` entirely fails THAT gate immediately on `commands` alone
 * regardless), but session persistence (2026-08-05-droidix-session-persist)
 * added TWO new serialize()-based calls to the Open path itself
 * (loadFromFile()'s own updateSyncedFingerprint()/persistSessionNow(),
 * deliberately UNGATED by validity -- autosave/the beforeunload guard must
 * keep working on a mid-edit, currently-invalid cfg too) -- so opening a
 * genuinely minimal/edge-case `.lua` file missing `pageTitles` (or,
 * separately, `commands` -- the exact same bug pattern) entirely now threw
 * an UNCAUGHT exception partway through loadFromFile(), silently aborting
 * the rest of Open (the file visibly never finished opening; no error
 * surfaced anywhere in the UI). Guarding the reassignment fixes it at the
 * root -- a cfg missing one of these fields keeps missing it after
 * migrate(), exactly as if migrate() had never touched it, matching what a
 * caller reading migrateLatchedCommands()/migratePageTitles()'s own "passes
 * through unchanged" doc comments would already expect.
 */
export function migrate(cfg) {
  if (cfg === null || typeof cfg !== "object") return cfg;
  if (cfg.commands !== undefined) {
    cfg.commands = migrateLatchedCommands(cfg.commands);
    cfg.commands = migratePageKeys(cfg.commands);
    cfg.commands = migrateSlotCeiling(cfg.commands);
  }
  if (cfg.pageTitles !== undefined) {
    cfg.pageTitles = migratePageTitles(cfg.pageTitles);
  }
  if (cfg.channels !== undefined && cfg.channels !== null && typeof cfg.channels === "object"
    && cfg.channels.alt === undefined) {
    // Protocol v3 added the bank channel; a file written before it has no
    // opinion, so it gets the same default a fresh config would.
    cfg.channels.alt = defaults.channels.alt;
  }
  return cfg;
}

/**
 * migrateSlotCeiling(commands) -> commands
 * Port of config.lua's own migrateSlotCeiling: protocol v3 lowered the
 * ceiling from 64 slots to 45, so a file written against the old geometry
 * can carry slots the radio no longer has. Each over-ceiling entry is
 * folded onto the lowest free slot in range, preserving array order; only
 * an entry that cannot be placed at all (every slot claimed) is dropped.
 * Slot numbers ARE the button numbers the robot decodes, so this is a real
 * remap -- but the alternative, silently invalidating the whole config, is
 * worse. Non-arrays and already-valid lists pass through by reference,
 * matching the Lua function's own contract.
 */
function migrateSlotCeiling(commands) {
  if (!Array.isArray(commands)) return commands;
  const claimed = new Set();
  for (const c of commands) {
    if (c && typeof c === "object" && Number.isInteger(c.slot) && c.slot >= 1 && c.slot <= MAX_SLOTS) {
      claimed.add(c.slot);
    }
  }
  const firstFree = () => {
    for (let slot = 1; slot <= MAX_SLOTS; slot++) {
      if (!claimed.has(slot)) return slot;
    }
    return null;
  };
  let dropped = false;
  for (const c of commands) {
    if (c && typeof c === "object" && typeof c.slot === "number" && c.slot > MAX_SLOTS) {
      const slot = firstFree();
      if (slot !== null) {
        c.slot = slot;
        claimed.add(slot);
      } else {
        dropped = true;
      }
    }
  }
  if (!dropped) return commands;
  return commands.filter(
    (c) => !(c && typeof c === "object" && typeof c.slot === "number" && c.slot > MAX_SLOTS)
  );
}

function tableKeyCount(v) {
  return Array.isArray(v) ? v.length : Object.keys(v).length;
}

// Per-entry checks mirroring commands.lua's M.define exactly (same order,
// same first-failure-wins semantics -- stops at the first bad entry, same
// as M.define's `error()` call escaping ipairs on the spot). Returns
// {ok:true, list} (list = shallow copies, same "never alias the caller's
// entries" contract M.define documents) or {ok:false, error}.
function defineCommands(cmds) {
  const byId = new Set();
  const bySlot = new Map();
  const byFeedbackBit = new Map();
  const list = [];
  for (let i = 0; i < cmds.length; i++) {
    const d = cmds[i] || {};
    const idx = i + 1;
    if (typeof d.id !== "string" || d.id === "") {
      return { ok: false, error: err(`commands[${i}].id`, `command ${idx}: missing id`, "missing-id") };
    }
    if (byId.has(d.id)) {
      return { ok: false, error: err(`commands[${i}].id`, `duplicate command id: ${d.id}`, "duplicate-id") };
    }
    if (typeof d.label !== "string") {
      return { ok: false, error: err(`commands[${i}].label`, `${d.id}: missing label`, "missing-label") };
    }
    if (typeof d.page !== "string") {
      return { ok: false, error: err(`commands[${i}].page`, `${d.id}: missing page`, "missing-page") };
    }
    if (d.color !== undefined && d.color !== null && !COLOR_NAMES.has(d.color)) {
      return { ok: false, error: err(`commands[${i}].color`, `${d.id}: invalid color '${d.color}'`, "color") };
    }
    // Protocol v2: "latched" gets its own distinct migrate-hint error class
    // (not "kind") -- mirrors commands.lua's M.define, checked before the
    // mode/modeValue/toggleBit sweep below so a legacy latched entry (which
    // naturally still carries those fields) reports the more specific
    // message first.
    if (d.kind === "latched") {
      return {
        ok: false,
        error: err(`commands[${i}].kind`,
          `${d.id}: kind 'latched' is no longer supported -- migrate to kind 'state'`, "kind-latched"),
      };
    }
    // mode/modeValue/toggleBit are retired fields (Global Constraints: "NO
    // mode/modeValue/toggleBit anywhere post-migration") -- rejected on ANY
    // kind, not just state.
    if (d.mode !== undefined || d.modeValue !== undefined || d.toggleBit !== undefined) {
      return {
        ok: false,
        error: err(`commands[${i}]`,
          `${d.id}: mode/modeValue/toggleBit are no longer supported fields (removed in protocol v2)`, "mode-field"),
      };
    }
    if (d.kind === KIND.MOMENTARY || d.kind === KIND.STATE || d.kind === KIND.PROPORTIONAL) {
      if (d.slot === undefined || d.slot === null) {
        return { ok: false, error: err(`commands[${i}].slot`, `${d.id}: ${d.kind} requires a slot`, "missing-slot") };
      }
      if (!Number.isInteger(d.slot) || d.slot < 1 || d.slot > MAX_SLOTS) {
        return { ok: false, error: err(`commands[${i}].slot`, `${d.id}: slot out of range 1..${MAX_SLOTS}: ${d.slot}`, "slot-range") };
      }
      if (bySlot.has(d.slot)) {
        return { ok: false, error: err(`commands[${i}].slot`, `duplicate slot ${d.slot}: ${d.id}`, "duplicate-slot") };
      }
      bySlot.set(d.slot, d.id);
    } else if (d.kind === KIND.LABEL) {
      // Addendum 2: non-interactive marker -- no slot/icon/image (mirrors
      // commands.lua's M.define LABEL branch exactly, own dedicated
      // messages/classes per field).
      if (d.slot !== undefined && d.slot !== null) {
        return { ok: false, error: err(`commands[${i}].slot`, `${d.id}: label kind does not support 'slot'`, "label-field") };
      }
      if (d.icon !== undefined && d.icon !== null) {
        return { ok: false, error: err(`commands[${i}].icon`, `${d.id}: label kind does not support 'icon'`, "label-field") };
      }
      if (d.image !== undefined && d.image !== null) {
        return { ok: false, error: err(`commands[${i}].image`, `${d.id}: label kind does not support 'image'`, "label-field") };
      }
    } else {
      return { ok: false, error: err(`commands[${i}].kind`, `${d.id}: unknown kind ${JSON.stringify(d.kind)}`, "kind") };
    }
    // feedbackBit: optional int 0..15, unique, STATE-kind only (spec §4).
    // Validated AFTER the kind dispatch above, mirroring commands.lua's
    // M.define ordering.
    if (d.feedbackBit !== undefined && d.feedbackBit !== null) {
      if (d.kind !== KIND.STATE) {
        return { ok: false, error: err(`commands[${i}].feedbackBit`, `${d.id}: feedbackBit is only valid on kind 'state'`, "feedback-bit-kind") };
      }
      if (!Number.isInteger(d.feedbackBit) || d.feedbackBit < 0 || d.feedbackBit > FEEDBACK_BIT_MAX) {
        return {
          ok: false,
          error: err(`commands[${i}].feedbackBit`,
            `${d.id}: feedbackBit out of range 0..${FEEDBACK_BIT_MAX}: ${d.feedbackBit}`, "feedback-bit-range"),
        };
      }
      if (byFeedbackBit.has(d.feedbackBit)) {
        return { ok: false, error: err(`commands[${i}].feedbackBit`, `duplicate feedbackBit ${d.feedbackBit}: ${d.id}`, "feedback-bit-dupe") };
      }
      byFeedbackBit.set(d.feedbackBit, d.id);
    }
    byId.add(d.id);
    list.push({ ...d });
  }
  return { ok: true, list };
}

/**
 * validate(cfg) -> {ok, errors: [{path, msg, class}]}
 * See this file's header comment for the full chain. `errors` currently
 * only ever holds ONE element on failure (first-failure-wins, matching the
 * Lua chain's own semantics) -- kept as an array for a stable shape a
 * future pass could extend to collect multiple problems.
 */
export function validate(cfg) {
  const cmds = cfg == null ? undefined : cfg.commands;

  if (cmds === undefined || cmds === null || typeof cmds !== "object") {
    return { ok: false, errors: [err("commands", "commands must be a table", "type")] };
  }
  if (tableKeyCount(cmds) === 0) {
    return { ok: true, errors: [] };
  }
  if (!Array.isArray(cmds)) {
    return { ok: false, errors: [err("commands", "commands must be a sequential array (map-shaped commands are invalid)", "shape")] };
  }

  const defined = defineCommands(cmds);
  if (!defined.ok) return { ok: false, errors: [defined.error] };

  // Group by page, preserving first-appearance order (mirrors main.lua's
  // autoPlaceByPage).
  const byPage = new Map();
  const pageOrder = [];
  for (const d of defined.list) {
    if (!byPage.has(d.page)) {
      byPage.set(d.page, []);
      pageOrder.push(d.page);
    }
    byPage.get(d.page).push(d);
  }

  // Auto-place every page group (capacity errors here), BEFORE the
  // unknown-page check -- matches resolveCommands running autoPlaceByPage
  // ahead of Pages.pagesFor.
  const placedByPage = new Map();
  for (const pageKey of pageOrder) {
    const placed = autoPlace(byPage.get(pageKey));
    if (!placed.ok) {
      return { ok: false, errors: [err("commands", placed.error.msg, placed.error.class)] };
    }
    placedByPage.set(pageKey, placed.entries);
  }

  // Unknown-page check, in ORIGINAL list order (mirrors PG.pagesFor's own
  // ipairs(commandTable.list) scan, not grouped-by-page order).
  for (const d of defined.list) {
    if (!PAGE_KEYS.has(d.page)) {
      return { ok: false, errors: [err("commands", `${d.id}: unknown page '${d.page}'`, "page")] };
    }
  }

  // Per-page grid validation, canonical page order, "settings" excluded
  // (mirrors PG.pagesFor's own CANONICAL_ORDER filter).
  for (const pageKey of CANONICAL_PAGE_ORDER) {
    const entries = placedByPage.get(pageKey);
    if (!entries) continue;
    const v = validatePlacement(entries);
    if (!v.ok) {
      return { ok: false, errors: [err("commands", v.errors[0].msg, v.errors[0].class)] };
    }
  }

  return { ok: true, errors: [] };
}

/**
 * newDefault() -> cfg
 * A fresh deep copy of the generated default cfg (data/generated.mjs's
 * `defaults`, already seeded with Pages.defaultCommands() -- see that
 * file's own header comment) -- safe for a caller to mutate freely without
 * affecting another call's result or the generated module's own data.
 */
export function newDefault() {
  return structuredClone(defaults);
}

/**
 * validateStatusItem(item) -> {ok, reason?}
 * Addendum (Task 2/3, spec §3b): the SAME lenient per-entry rule main.lua's
 * resolveStatusItems() applies to cfg.statusItems -- non-empty string
 * `source` and `label`; `format`, if present at all, must be a string (an
 * empty-string format is fine, same as an absent one -- main.lua's own `~=
 * ""` fallback-to-"%g" only changes the EFFECTIVE format used at render
 * time, not whether the entry itself is well-formed). `header` is never
 * checked here -- main.lua reads it as a plain truthy/falsy value, so
 * literally anything is "valid" for it. This is NOT part of validate()'s
 * cfg.commands chain and never gates Save/Deploy/Download (statusItems
 * problems are lenient -- brief: "skip bad entries silently... never
 * fallback the whole config") -- it exists purely so the configurator's own
 * Status readouts editor can flag a row inline (e.g. a dimmed/warned row)
 * the same way main.lua would silently skip it, without duplicating the
 * rule as untested UI-only logic.
 */
export function validateStatusItem(item) {
  if (item == null || typeof item !== "object") return { ok: false, reason: "not an entry" };
  if (typeof item.source !== "string" || item.source === "") return { ok: false, reason: "source is required" };
  if (typeof item.label !== "string" || item.label === "") return { ok: false, reason: "label is required" };
  if (item.format !== undefined && item.format !== null && typeof item.format !== "string") {
    return { ok: false, reason: "format must be a string" };
  }
  return { ok: true };
}
