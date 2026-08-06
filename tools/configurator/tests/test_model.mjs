// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/model.mjs: config validation parity with the REAL Lua
// resolve chain (scripts/droidix/commands.lua's M.define + main.lua's
// autoPlaceByPage + ui/pages.lua's PG.pagesFor + ui/grid.lua's G.validate --
// see main.lua's resolveCommands for the exact chain and error-precedence
// this ports). Driven by the shared fixture manifest (spec §5):
// fixtures/manifest.mjs here, fixtures/manifest.lua on the Lua side
// (tests/test_configurator_fixtures.lua) -- both generated from the same
// source table by tools/gen-configurator-data.lua, so they can't drift from
// each other without the generator's own drift test catching it first (see
// that Lua test for the actual agreement/drift proof).
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { createHarness } from "./helper.mjs";
import { parse } from "../lib/codec.mjs";
import { validate, newDefault, migrate, migrateLatchedCommands, migratePageKeys, migratePageTitles, MAX_SLOTS } from "../lib/model.mjs";
import { serialize } from "../lib/codec.mjs";
import { fixtures } from "../fixtures/manifest.mjs";
import { defaults as generatedDefaults, colorNames, pageMeta } from "../data/generated.mjs";

const t = createHarness();
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fixturesDir = path.join(__dirname, "..", "fixtures");

function loadFixtureCfg(file) {
  const text = readFileSync(path.join(fixturesDir, file), "utf8");
  return parse(text).value;
}

// ---- newDefault() ----------------------------------------------------
{
  const d = newDefault();
  t.ok(d !== generatedDefaults, "newDefault() returns a fresh object, not the generated module's own reference");
  t.deepEq(d, generatedDefaults, "newDefault() is structurally equal to the generated default snapshot");
  const res = validate(d);
  t.ok(res.ok, "newDefault() validates as ok");
  t.eq(res.errors.length, 0, "newDefault() has no validation errors");

  // Deep-copy proof: mutating the result (including nested arrays) must
  // never affect a second call or the generated module's own data.
  d.commands.push({ id: "mutated" });
  d.commands[0].label = "MUTATED";
  const d2 = newDefault();
  t.ok(d2.commands.length < d.commands.length, "mutating one newDefault() result doesn't grow the next call's commands");
  t.ok(d2.commands[0].label !== "MUTATED", "mutating one newDefault() result doesn't affect the next call's data");
  t.ok(generatedDefaults.commands[0].label !== "MUTATED", "mutating a newDefault() result never touches the generated module's own data");
}

// ---- manifest-driven fixture verdicts ---------------------------------
// Protocol v2 (Task 3): 13 fixtures (was 7) -- 6 new invalid classes added
// for the v2 schema (kinds/feedbackBit/label/page rename), see
// tools/gen-configurator-data.lua's own FIXTURE_MANIFEST comment.
t.ok(fixtures.length >= 13, "at least 13 fixtures listed in the manifest (protocol v2: +6 new invalid classes)");
for (const fx of fixtures) {
  const cfg = loadFixtureCfg(fx.file);
  const res = validate(cfg);
  if (fx.verdict === "valid") {
    t.ok(res.ok, `${fx.file}: manifest says valid, validate() must return ok`);
    t.eq(res.errors.length, 0, `${fx.file}: valid fixture has no errors`);
  } else {
    t.ok(!res.ok, `${fx.file}: manifest says invalid, validate() must return not-ok`);
    t.ok(res.errors.length >= 1, `${fx.file}: invalid fixture reports at least one error`);
    t.eq(res.errors[0].class, fx.errorClass, `${fx.file}: first reported error class matches the manifest's errorClass`);
  }
}

// ---- colorNames / pageMeta sourced from generated.mjs, not hand-typed ----
t.deepEq(colorNames, ["blue", "green", "orange", "red", "steel"], "sanity: generated colorNames is the five face names");
t.ok(pageMeta.some((p) => p.key === "settings"), "sanity: generated pageMeta includes the settings page (excluded from router, not from the catalog)");

// ---- non-fixture structural edge cases (mirrors test_main_load.lua's own
// non-table / map-shaped cfg.commands scenarios beyond the committed
// fixture set) --------------------------------------------------------
{
  const res = validate({ commands: 5 });
  t.ok(!res.ok, "non-table cfg.commands (a bare number) is invalid");
  t.eq(res.errors[0].class, "type", "non-table cfg.commands error class is 'type'");
}
{
  const res = validate({ commands: { snd1: { id: "snd1" } } });
  t.ok(!res.ok, "map-shaped (non-array) non-empty cfg.commands is invalid");
  t.eq(res.errors[0].class, "shape", "map-shaped cfg.commands error class is 'shape'");
}
{
  const res = validate({ commands: [] });
  t.ok(res.ok, "empty array cfg.commands is valid (means 'use built-in defaults', not an error)");
}
{
  const res = validate({ commands: {} });
  t.ok(res.ok, "empty object cfg.commands is valid too (Lua can't tell {} apart from an empty array either)");
}

// ---- error precedence parity: commands.define-equivalent runs BEFORE
// grid placement (mirrors commands.lua's M.define raising before
// resolveCommands ever reaches G.autoPlace/G.validate).
{
  const res = validate({
    commands: [
      { id: "a", label: "A", kind: "momentary", slot: 1, page: "sounds", at: 1, w: 2, h: 2 },
      { id: "a", label: "A2", kind: "momentary", slot: 2, page: "sounds", at: 1, w: 2, h: 2 }, // duplicate id AND overlapping at
    ],
  });
  t.ok(!res.ok, "duplicate id + overlapping placement together: still invalid");
  t.eq(res.errors[0].class, "duplicate-id", "commands.define's duplicate-id check wins over the later grid overlap check");
}

// ---- protocol v2 error-class coverage (Task 3: deferred by Task 1/2's own
// disclosed scope notes -- "configurator model error-class test coverage
// for the new classes was deferred to you"). Each block below drives
// validate() directly (not just via the fixture manifest, which already
// covers a representative single-violation instance per class above) so
// every DISTINCT new error class from commands.lua's M.define/model.mjs's
// defineCommands gets its own explicit, hand-derived assertion -- and so a
// VALID use of each new field/kind is proven to pass too, not just the
// invalid cases.
// ---------------------------------------------------------------------
const base = { id: "x", label: "X", page: "page1" };

// kind-latched: a fresh "latched" kind is rejected with its own migrate-hint
// class, distinct from a genuinely unknown kind.
{
  const res = validate({ commands: [{ ...base, kind: "latched", slot: 1 }] });
  t.ok(!res.ok, "fresh kind='latched' is invalid");
  t.eq(res.errors[0].class, "kind-latched", "kind='latched' error class is 'kind-latched', not the generic 'kind'");
}
// kind: a genuinely unknown kind still reports the generic class.
{
  const res = validate({ commands: [{ ...base, kind: "bogus", slot: 1 }] });
  t.ok(!res.ok, "an unknown kind is invalid");
  t.eq(res.errors[0].class, "kind", "a genuinely unknown (non-'latched') kind's error class is 'kind'");
}
// mode-field: mode/modeValue/toggleBit are rejected on ANY kind.
{
  const res = validate({ commands: [{ ...base, kind: "momentary", slot: 1, mode: "A" }] });
  t.ok(!res.ok, "a stray 'mode' field on a momentary command is invalid");
  t.eq(res.errors[0].class, "mode-field", "mode field error class is 'mode-field'");
}
{
  const res = validate({ commands: [{ ...base, kind: "state", slot: 1, modeValue: 5 }] });
  t.eq(res.errors[0].class, "mode-field", "modeValue field error class is also 'mode-field' (state kind, not just momentary)");
}
{
  const res = validate({ commands: [{ ...base, kind: "momentary", slot: 1, toggleBit: 2 }] });
  t.eq(res.errors[0].class, "mode-field", "toggleBit field error class is also 'mode-field'");
}
// label-field: slot/icon/image are all forbidden on kind='label', same class.
{
  const res = validate({ commands: [{ ...base, kind: "label" }] });
  t.ok(res.ok, "a bare label (no slot/icon/image) is valid");
}
{
  const res = validate({ commands: [{ ...base, kind: "label", slot: 1 }] });
  t.eq(res.errors[0].class, "label-field", "label + slot error class is 'label-field'");
}
{
  const res = validate({ commands: [{ ...base, kind: "label", icon: "gear" }] });
  t.eq(res.errors[0].class, "label-field", "label + icon error class is also 'label-field'");
}
{
  const res = validate({ commands: [{ ...base, kind: "label", image: "logo.png" }] });
  t.eq(res.errors[0].class, "label-field", "label + image error class is also 'label-field'");
}
// feedback-bit-kind: feedbackBit is state-kind only.
{
  const res = validate({ commands: [{ ...base, kind: "momentary", slot: 1, feedbackBit: 0 }] });
  t.eq(res.errors[0].class, "feedback-bit-kind", "feedbackBit on a momentary command's error class is 'feedback-bit-kind'");
}
{
  const res = validate({ commands: [{ ...base, kind: "proportional", slot: 1, feedbackBit: 0 }] });
  t.eq(res.errors[0].class, "feedback-bit-kind", "feedbackBit on a proportional command is also 'feedback-bit-kind'");
}
// feedback-bit-range: 0..15 inclusive; both ends valid, one past either end invalid.
{
  const res = validate({ commands: [{ ...base, kind: "state", slot: 1, feedbackBit: 0 }] });
  t.ok(res.ok, "feedbackBit=0 (range floor) is valid");
}
{
  const res = validate({ commands: [{ ...base, kind: "state", slot: 1, feedbackBit: 15 }] });
  t.ok(res.ok, "feedbackBit=15 (range ceiling) is valid");
}
{
  const res = validate({ commands: [{ ...base, kind: "state", slot: 1, feedbackBit: -1 }] });
  t.eq(res.errors[0].class, "feedback-bit-range", "feedbackBit=-1 error class is 'feedback-bit-range'");
}
{
  const res = validate({ commands: [{ ...base, kind: "state", slot: 1, feedbackBit: 16 }] });
  t.eq(res.errors[0].class, "feedback-bit-range", "feedbackBit=16 (one past the ceiling) error class is 'feedback-bit-range'");
}
{
  const res = validate({ commands: [{ ...base, kind: "state", slot: 1, feedbackBit: 1.5 }] });
  t.eq(res.errors[0].class, "feedback-bit-range", "a non-integer feedbackBit error class is also 'feedback-bit-range'");
}
// feedback-bit-dupe: unique across the whole table.
{
  const res = validate({
    commands: [
      { id: "a", label: "A", page: "page1", kind: "state", slot: 1, feedbackBit: 3 },
      { id: "b", label: "B", page: "page1", kind: "state", slot: 2, feedbackBit: 3 },
    ],
  });
  t.eq(res.errors[0].class, "feedback-bit-dupe", "two commands sharing a feedbackBit: error class is 'feedback-bit-dupe'");
}
{
  // Two DIFFERENT feedbackBits: valid, proving the check is uniqueness, not
  // "at most one state command may have a feedbackBit at all".
  const res = validate({
    commands: [
      { id: "a", label: "A", page: "page1", kind: "state", slot: 1, feedbackBit: 0 },
      { id: "b", label: "B", page: "page1", kind: "state", slot: 2, feedbackBit: 1 },
    ],
  });
  t.ok(res.ok, "two state commands with DIFFERENT feedbackBits are both valid");
}
// slot-range: protocol v3, 1..45 (3 banks of 15, not the old flat 64).
{
  const res = validate({ commands: [{ ...base, kind: "momentary", slot: 45 }] });
  t.ok(res.ok, "slot=45 (the last slot of the last bank) is valid");
}
{
  const res = validate({ commands: [{ ...base, kind: "momentary", slot: 46 }] });
  t.eq(res.errors[0].class, "slot-range", "slot=46 (one past the ceiling) error class is 'slot-range'");
}

// ---- Fix-wave finding 3 (Important): pre-v2 migration port -------------
// migrateLatchedCommands/migratePageKeys/migratePageTitles/migrate() are a
// field-for-field port of config.lua's own v5 migration steps -- see
// model.mjs's own header comment on this section for the full rationale
// and scope (fillMissing/version-stamping deliberately NOT ported).

// ---- migrateLatchedCommands: unit-level -----------------------------
{
  t.eq(migrateLatchedCommands(undefined), undefined, "migrateLatchedCommands: non-array passes through unchanged (undefined)");
  t.deepEq(migrateLatchedCommands({ snd1: {} }), { snd1: {} },
    "migrateLatchedCommands: a map-shaped (non-array) object passes through unchanged");
  t.deepEq(migrateLatchedCommands([]), [], "migrateLatchedCommands: an empty array passes through unchanged");
}
{
  // Basic conversion: kind flips, retired fields stripped, a slot is
  // assigned deterministically (lowest free 1..MAX_SLOTS) since the entry
  // had none -- mirrors config.lua's own firstFreeSlot scan.
  const out = migrateLatchedCommands([
    { id: "a", kind: "latched", mode: "toggle", modeValue: 1, toggleBit: 0, page: "moods" },
    { id: "b", kind: "momentary", slot: 1, page: "sounds" },
  ]);
  t.eq(out.length, 2, "migrateLatchedCommands: both entries survive");
  t.eq(out[0].kind, "state", "migrateLatchedCommands: kind='latched' becomes 'state'");
  t.eq(out[0].mode, undefined, "migrateLatchedCommands: mode stripped");
  t.eq(out[0].modeValue, undefined, "migrateLatchedCommands: modeValue stripped");
  t.eq(out[0].toggleBit, undefined, "migrateLatchedCommands: toggleBit stripped");
  t.eq(out[0].slot, 2, "migrateLatchedCommands: assigned the lowest free slot (1 already used by 'b')");
  t.eq(out[1].kind, "momentary", "migrateLatchedCommands: a non-latched entry's kind is untouched");
  t.eq(out[1].slot, 1, "migrateLatchedCommands: a non-latched entry's existing slot is untouched");
}
{
  // A latched entry that ALREADY has a slot (a hand-authored/re-migrated
  // edge case, not a real v4 shape -- config.lua's own comment) keeps that
  // slot rather than being reassigned.
  const out = migrateLatchedCommands([{ id: "a", kind: "latched", slot: 9, page: "moods" }]);
  t.eq(out[0].slot, 9, "migrateLatchedCommands: an already-slotted latched entry keeps its own slot");
}
{
  // Slot exhaustion: ALL MAX_SLOTS already claimed -> the one unassignable
  // entry is DROPPED, every other entry survives (config.lua's own
  // documented fallback, never the whole array).
  const filler = [];
  for (let s = 1; s <= MAX_SLOTS; s++) filler.push({ id: "f" + s, kind: "momentary", slot: s, page: "page1" });
  const out = migrateLatchedCommands([...filler, { id: "overflow", kind: "latched", page: "moods" }]);
  t.eq(out.length, MAX_SLOTS, "migrateLatchedCommands: slot exhaustion drops only the one unassignable entry");
  t.ok(!out.some((c) => c.id === "overflow"), "migrateLatchedCommands: the dropped entry is specifically the unassignable one");
}

// ---- migratePageKeys: unit-level -------------------------------------
{
  t.eq(migratePageKeys(undefined), undefined, "migratePageKeys: non-array passes through unchanged");
  t.deepEq(migratePageKeys([]), [], "migratePageKeys: an empty array passes through unchanged");
}
{
  const out = migratePageKeys([
    { id: "a", page: "sounds" },
    { id: "b", page: "moves" },
    { id: "c", page: "moods" },
    { id: "d", page: "sliders" },
    { id: "e", page: "page1" },  // already-canonical, untouched
  ]);
  t.eq(out[0].page, "page1", "migratePageKeys: sounds -> page1");
  t.eq(out[1].page, "page2", "migratePageKeys: moves -> page2");
  t.eq(out[2].page, "page3", "migratePageKeys: moods -> page3");
  t.eq(out[3].page, "page3", "migratePageKeys: sliders -> page3 (merges with moods)");
  t.eq(out[4].page, "page1", "migratePageKeys: an already-canonical page key is untouched");
}
{
  // No collision on the merged page3: at/w/h are left completely alone.
  const out = migratePageKeys([
    { id: "m1", page: "moods", at: 1, w: 2, h: 2 },
    { id: "s1", page: "sliders", at: 41, w: 5, h: 1 },
  ]);
  t.eq(out[0].at, 1, "migratePageKeys: non-colliding page3 entries keep their at (moods)");
  t.eq(out[1].at, 41, "migratePageKeys: non-colliding page3 entries keep their at (sliders)");
}
{
  // A genuine collision on the merged page3: at/w/h stripped from EVERY
  // page3 entry (not just the colliding pair), so validate()'s own
  // autoPlace step (geometry.mjs) reflows the whole page fresh.
  const out = migratePageKeys([
    { id: "m1", page: "moods", at: 1, w: 2, h: 2 },
    { id: "s1", page: "sliders", at: 1, w: 2, h: 2 },  // same cells: collides
  ]);
  t.eq(out[0].at, undefined, "migratePageKeys: a page3 collision strips at from the FIRST colliding entry too");
  t.eq(out[0].w, undefined, "migratePageKeys: ...and w");
  t.eq(out[0].h, undefined, "migratePageKeys: ...and h");
  t.eq(out[1].at, undefined, "migratePageKeys: a page3 collision strips at from the SECOND colliding entry");
  // Reflow proof: the stripped entries validate cleanly once autoPlace runs
  // (validate()'s own per-page step), proving the strip is recoverable, not
  // just a destructive side effect.
  const res = validate({ commands: [
    { id: "m1", label: "M1", kind: "momentary", page: "page3", slot: 1, at: out[0].at, w: out[0].w, h: out[0].h },
    { id: "s1", label: "S1", kind: "momentary", page: "page3", slot: 2, at: out[1].at, w: out[1].w, h: out[1].h },
  ] });
  t.ok(res.ok, "migratePageKeys: the stripped page3 entries re-place cleanly through validate()'s own autoPlace step");
}

// ---- migratePageTitles: unit-level -------------------------------------
{
  t.eq(migratePageTitles(null), null, "migratePageTitles: null passes through unchanged");
  t.deepEq(migratePageTitles({}), {}, "migratePageTitles: an empty object passes through unchanged");
}
{
  const out = migratePageTitles({ sounds: "S", moves: "M", moods: "Moods!", sliders: "Sliders!" });
  t.eq(out.page1, "S", "migratePageTitles: sounds -> page1");
  t.eq(out.page2, "M", "migratePageTitles: moves -> page2");
  t.eq(out.page3, "Moods!", "migratePageTitles: moods wins the page3 tie-break over sliders");
  t.eq(out.moods, undefined, "migratePageTitles: old keys don't survive alongside the new ones");
  t.eq(out.sliders, undefined, "migratePageTitles: old keys don't survive alongside the new ones (sliders)");
}
{
  // Tie-break is order-independent: sliders encountered AFTER moods must
  // still lose (moods always wins, not "whichever came last").
  const out = migratePageTitles({ sliders: "Sliders!", moods: "Moods!" });
  t.eq(out.page3, "Moods!", "migratePageTitles: moods still wins even when sliders is encountered first in key order");
}

// ---- migrate(): protocol v3 slot ceiling + bank channel ----------------
// Both steps are ports of config.lua's own v6 migration; the expected
// values here were produced by running Config.migrate() on the SAME input
// under lua5.4 (slots 3,60 -> 3,1 and channels.alt -> 16).
{
  const cfg = migrate({
    version: 5,
    channels: { cmd: 7, arg: 8 },
    commands: [
      { id: "a", kind: "momentary", label: "A", page: "page1", slot: 3, at: 1, w: 2, h: 1 },
      { id: "b", kind: "momentary", label: "B", page: "page1", slot: 60, at: 3, w: 2, h: 1 },
    ],
  });
  t.deepEq(cfg.commands.map((c) => c.slot), [3, 1],
    "migrate(): a slot past the v3 ceiling folds onto the lowest free slot, in array order");
  t.eq(cfg.channels.alt, 16, "migrate(): a pre-v3 file gains the default bank channel");
  t.ok(validate(cfg).ok, "migrate(): the folded config validates, rather than being rejected for slot-range");
}
{
  const cfg = migrate({
    commands: [{ id: "a", kind: "momentary", label: "A", page: "page1", slot: 45, at: 1, w: 2, h: 1 }],
    channels: { cmd: 7, arg: 8, alt: 9 },
  });
  t.eq(cfg.commands[0].slot, 45, "migrate(): a slot already inside the ceiling is left exactly as it was");
  t.eq(cfg.channels.alt, 9, "migrate(): a bank channel the user already chose is never overwritten");
}
{
  // Every slot claimed: an over-ceiling entry has nowhere to go and is
  // dropped, same convention as the latched migration.
  const full = [];
  for (let s = 1; s <= 45; s++) {
    full.push({ id: `c${s}`, kind: "momentary", label: "C", page: "page1", slot: s });
  }
  full.push({ id: "spill", kind: "momentary", label: "Spill", page: "page1", slot: 64 });
  const cfg = migrate({ commands: full });
  t.eq(cfg.commands.length, 45, "migrate(): with every slot claimed the unplaceable entry is dropped");
  t.ok(!cfg.commands.some((c) => c.id === "spill"), "migrate(): ...and it's the over-ceiling one that goes");
}

// ---- migrate(): full v4-style fixture, pinned against the REAL Lua
// migration output (tools/configurator/fixtures/valid-v4-migrate.lua,
// verified against a real lua5.4 Config.migrate() run -- see this file's
// own report for the exact command used) --------------------------------
{
  const rawCfg = loadFixtureCfg("valid-v4-migrate.lua");
  const preValidate = validate(rawCfg);
  t.ok(!preValidate.ok, "valid-v4-migrate.lua: the RAW pre-migration shape does NOT validate on its own");
  t.eq(preValidate.errors[0].class, "kind-latched",
    "valid-v4-migrate.lua: raw validate() rejects it for the same reason main.lua's resolveCommands would (kind-latched)");

  const migrated = migrate(rawCfg);
  t.ok(migrated === rawCfg, "migrate(): mutates and returns the SAME object (config.lua's own C.migrate convention)");

  const postValidate = validate(migrated);
  t.ok(postValidate.ok, "valid-v4-migrate.lua: validates OK once migrated -- the SAME twin verdict test_configurator_fixtures.lua proves on the Lua side");

  // Pinned literal, captured from a real `lua5.4` run of config.lua's own
  // Config.migrate() against this EXACT fixture's raw commands/pageTitles
  // (see gen_v4_fixture.lua in this task's report for the exact script) --
  // byte-compared via codec.mjs's own serialize(), the SAME serializer
  // already proven byte-identical to config.lua's C.serialize elsewhere
  // (test_codec.mjs). This is the strongest form of "the JS migration port
  // matches the Lua one" this suite can offer without shelling out to a
  // real lua5.4 binary at test time.
  const expectedMigratedText =
    "{\n" +
    '  ["commands"] = {\n' +
    "    [1] = {\n" +
    '      ["id"] = "grr1",\n' +
    '      ["kind"] = "state",\n' +
    '      ["label"] = "Growl",\n' +
    '      ["page"] = "page3",\n' +
    '      ["slot"] = 3,\n' +
    "    },\n" +
    "    [2] = {\n" +
    '      ["id"] = "snd1",\n' +
    '      ["kind"] = "momentary",\n' +
    '      ["label"] = "Beep",\n' +
    '      ["page"] = "page1",\n' +
    '      ["slot"] = 1,\n' +
    "    },\n" +
    "    [3] = {\n" +
    '      ["id"] = "sld1",\n' +
    '      ["kind"] = "proportional",\n' +
    '      ["label"] = "Speed",\n' +
    '      ["page"] = "page3",\n' +
    '      ["slot"] = 2,\n' +
    "    },\n" +
    "  },\n" +
    '  ["pageTitles"] = {\n' +
    '    ["page1"] = "Sounds Custom",\n' +
    '    ["page3"] = "Moods Custom",\n' +
    "  },\n" +
    "}";
  const actualMigratedText = serialize({ commands: migrated.commands, pageTitles: migrated.pageTitles });
  t.eq(actualMigratedText, expectedMigratedText,
    "migrate(): the migrated commands+pageTitles shape byte-matches a real lua5.4 Config.migrate() run on the identical fixture");
}

// ---- migrate(): a genuinely-absent commands/pageTitles field must stay
// absent, never become an own "undefined"-valued property (bug fix,
// 2026-08-05-droidix-deploy-trust review follow-up -- live-reproduced via
// Playwright while verifying that same review's own Important fix: opening
// a minimal .lua file missing `pageTitles` entirely used to throw an
// UNCAUGHT "codec.serialize: cannot serialize value of type undefined"
// partway through app.mjs's loadFromFile(), because session persistence's
// own updateSyncedFingerprint()/persistSessionNow() calls serialize() on
// the Open path unconditionally, unlike the old Save/Deploy-only call
// sites, which were always gated behind validate().ok first). The
// individual migrateLatchedCommands()/migratePageTitles() helpers already
// correctly pass an `undefined` input straight through (see each one's own
// unit tests above) -- this is specifically about migrate() itself no
// longer reassigning that `undefined` result BACK onto `cfg`, which is
// what actually creates the new enumerable-but-undefined property
// codec.mjs's serializeValue() can't handle. ------------------------------
{
  const cfg = { commands: [], version: 5 }; // pageTitles genuinely absent
  migrate(cfg);
  t.ok(!Object.prototype.hasOwnProperty.call(cfg, "pageTitles"), "migrate(): a cfg with no pageTitles key at all still has none after migrate() -- never gains an own 'pageTitles: undefined' property");
  serialize(cfg); // must not throw -- the actual regression this test guards against
  t.ok(true, "migrate(): serialize() on a cfg with no pageTitles key doesn't throw");
}
{
  const cfg = { version: 5 }; // commands genuinely absent too
  migrate(cfg);
  t.ok(!Object.prototype.hasOwnProperty.call(cfg, "commands"), "migrate(): a cfg with no commands key at all still has none after migrate() either");
  serialize(cfg); // must not throw
  t.ok(true, "migrate(): serialize() on a cfg with no commands key doesn't throw");
}
{
  // Sanity: a PRESENT pageTitles/commands (even genuinely empty) still
  // gets migrated exactly as before this fix -- the guard only skips a
  // truly-absent field, never a present-but-empty one.
  const cfg = { commands: [], pageTitles: { sounds: "Old Name" }, version: 4 };
  migrate(cfg);
  t.ok(Object.prototype.hasOwnProperty.call(cfg, "pageTitles"), "migrate(): a PRESENT pageTitles is still migrated (own property survives)");
  t.deepEq(cfg.pageTitles, { page1: "Old Name" }, "migrate(): the old sounds->page1 remap still runs for a present pageTitles -- this fix only skips a genuinely-absent field, not the migration itself");
}

t.done();
