// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/library.mjs's pure exports (model library,
// 2026-08-05). See that file's own header comment for the pure/adapter
// split -- naming, summaries, ordering, the deploy selection and the
// source-vs-target diff are all plain functions of plain data here; the
// IndexedDB adapters are exercised via Playwright/manual only (see
// tests/e2e-notes.md).
import { createHarness } from "./helper.mjs";
import { serialize } from "../lib/codec.mjs";
import { newDefault } from "../lib/model.mjs";
import {
  modelKey,
  validateModelName,
  makeEntry,
  entrySummary,
  sortEntries,
  cfgEntriesFor,
  deploySummaryLines,
  diffManifest,
} from "../lib/library.mjs";

const t = createHarness();
const enc = new TextEncoder();

// ---- modelKey / validateModelName ------------------------------------
t.eq(modelKey("BDX"), "BDX", "a plain name is its own key");
t.eq(modelKey("  BDX  "), "BDX", "surrounding whitespace is trimmed before sanitising");
t.eq(modelKey("R2 D2"), "R2_D2", "the key uses the SAME sanitisation the deployed filename does");
t.eq(modelKey(""), "", "an empty name has no key");
t.eq(modelKey(null), "", "a non-string name has no key, and never throws");

t.ok(!validateModelName("").ok, "an empty name is rejected");
t.ok(!validateModelName("   ").ok, "a whitespace-only name is rejected");
t.ok(!validateModelName("!!!").ok, "a name that sanitises away to nothing is rejected");
t.eq(validateModelName("BDX").key, "BDX", "a good name validates and reports its key");
{
  const dup = validateModelName("BDX", new Set(["BDX"]));
  t.ok(!dup.ok, "a name already in the library is rejected rather than silently overwriting it");
  t.ok(/already in the library/.test(dup.reason), "...and says so in words the UI can show");
  const ok = validateModelName("BDX2", new Set(["BDX"]));
  t.ok(ok.ok, "a different name against the same library is fine");
  // Collision is on the KEY, not the typed text: two names that sanitise
  // to one filename would deploy over each other.
  t.ok(!validateModelName("R2 D2", new Set(["R2_D2"])).ok,
    "collision is detected on the sanitised key, so two names can't share one cfg file");
}

// ---- makeEntry / entrySummary ----------------------------------------
{
  const cfg = newDefault();
  const e = makeEntry({ name: " BDX ", cfg, trivia: "-- header\n", nowMs: 1000 });
  t.eq(e.key, "BDX", "entry key is the sanitised name");
  t.eq(e.name, "BDX", "entry name is the trimmed display name");
  t.eq(e.trivia, "-- header\n", "trivia round-trips onto the entry");
  t.eq(e.updatedAt, 1000, "updatedAt is the passed clock, never read from Date.now inside");
  const noTime = makeEntry({ name: "X", cfg });
  t.eq(noTime.updatedAt, null, "a missing clock stores null rather than NaN");
  t.eq(makeEntry({ name: "X", cfg }).trivia, null, "absent trivia normalises to null");
}
{
  const cfg = {
    commands: [
      { id: "a", kind: "momentary", page: "page1" },
      { id: "b", kind: "state", page: "page1" },
      { id: "c", kind: "label", page: "page2" },      // decoration, not a control
      { id: "d", kind: "proportional", page: "page3" },
      null,                                            // junk entry, must not throw
    ],
  };
  const s = entrySummary({ key: "BDX", name: "BDX", cfg, updatedAt: 1000 }, 1000 + 60_000);
  t.eq(s.buttons, 3, "label entries are excluded from the button count (they aren't controls)");
  t.eq(s.pages, 3, "pages counts distinct pages that carry entries");
  t.eq(s.filename, "cfg_BDX.lua", "the row shows the exact filename this model deploys to");
  t.eq(s.updatedLabel, "1 minute ago", "updated time reuses session.mjs's own relative-time wording");
  t.eq(entrySummary({ key: "X", name: "X", cfg: {}, updatedAt: null }, 0).updatedLabel, "never saved",
    "an entry with no timestamp says so plainly");
  t.eq(entrySummary({ key: "X", name: "X", cfg: {} }, 0).buttons, 0, "a config with no commands counts zero");
}

// ---- sortEntries -----------------------------------------------------
{
  const e = (n) => ({ key: n, name: n, cfg: {} });
  const sorted = sortEntries([e("zeta"), e("Alpha"), e("beta")]).map((x) => x.name);
  t.deepEq(sorted, ["Alpha", "beta", "zeta"], "entries sort case-insensitively by display name");
  t.deepEq(sortEntries([]).map((x) => x.name), [], "an empty library sorts to empty");
  const orig = [e("b"), e("a")];
  sortEntries(orig);
  t.deepEq(orig.map((x) => x.name), ["b", "a"], "sortEntries returns a new array, never reorders the caller's");
}

// ---- cfgEntriesFor ---------------------------------------------------
{
  const cfgA = newDefault();
  const cfgB = newDefault();
  cfgB.debugOverlay = true;
  const entries = [
    makeEntry({ name: "BDX", cfg: cfgA, nowMs: 1 }),
    makeEntry({ name: "Spare", cfg: cfgB, nowMs: 2 }),
  ];

  const both = cfgEntriesFor(entries, new Set(["BDX", "Spare"]), serialize);
  t.deepEq(both.map((e) => e.path), ["cfg_BDX.lua", "cfg_Spare.lua"],
    "one write per selected model, named by the SAME rule the radio reads");
  t.eq(new TextDecoder().decode(both[1].bytes), serialize(cfgB),
    "each write carries that model's OWN serialized config");

  const one = cfgEntriesFor(entries, ["Spare"], serialize);
  t.deepEq(one.map((e) => e.key), ["Spare"], "an unselected model is not written at all");
  t.deepEq(cfgEntriesFor(entries, [], serialize), [], "selecting nothing writes nothing");
  t.deepEq(cfgEntriesFor(entries, ["ghost"], serialize), [],
    "a selection naming a model that isn't in the library is ignored, not an error");
}

// ---- diffManifest ----------------------------------------------------
{
  const manifest = [
    { path: "main.lua", bytes: enc.encode("A") },
    { path: "ui/pages.lua", bytes: enc.encode("B") },
    { path: "icons/gear-48.png", bytes: enc.encode("C") },
  ];
  const target = new Map([
    ["main.lua", enc.encode("A")],          // identical
    ["ui/pages.lua", enc.encode("DIFFERENT")], // changed
    // icons/gear-48.png missing entirely -> counts as changed
  ]);
  const d = diffManifest(manifest, target);
  t.eq(d.changed, 2, "changed counts both modified AND missing files");
  t.eq(d.same, 1, "same counts byte-identical files");
  t.deepEq(d.changedPaths, ["ui/pages.lua", "icons/gear-48.png"], "the changed paths are reported in manifest order");

  const allSame = diffManifest(manifest, new Map(manifest.map((f) => [f.path, f.bytes])));
  t.eq(allSame.changed, 0, "a target already holding every byte reports zero changes");
  t.eq(diffManifest(manifest, new Map()).changed, 3, "an empty target reports every file as changed");
  t.eq(diffManifest([], new Map()).changed, 0, "an empty manifest is not a change");
  t.eq(diffManifest(manifest, null).changed, 3, "a missing target map is treated as 'nothing there yet'");
  // Same length, different content -- the case a naive size check misses.
  t.eq(diffManifest([{ path: "x", bytes: enc.encode("AB") }], new Map([["x", enc.encode("AC")]])).changed, 1,
    "same-length-but-different content counts as changed (bytes are compared, not sizes)");
}

// ---- deploySummaryLines ----------------------------------------------
{
  const cfgEntries = [{ filename: "cfg_BDX.lua" }, { filename: "cfg_Spare.lua" }];
  const changed = deploySummaryLines({ scriptCount: 42, scriptsChanged: 7, cfgEntries });
  t.ok(/42 files \(7 new or changed\)/.test(changed[0]), "the summary states how many program files actually differ");
  t.eq(changed.length, 3, "...then one line per selected model config");
  t.ok(/cfg_BDX\.lua/.test(changed[1]) && /cfg_Spare\.lua/.test(changed[2]), "each config is named by its filename");

  const skipped = deploySummaryLines({ scriptCount: 42, scriptsChanged: 0, cfgEntries, skipScripts: true });
  t.ok(/skipped/.test(skipped[0]) && /already match/.test(skipped[0]),
    "a skipped scripts deploy SAYS it was skipped and why, instead of looking like it did nothing");

  const none = deploySummaryLines({ scriptCount: 42, scriptsChanged: 3, cfgEntries: [] });
  t.ok(/none selected/.test(none[1]), "selecting no models is stated outright, not silently omitted");

  const unknown = deploySummaryLines({ scriptCount: 5, scriptsChanged: undefined, cfgEntries: [] });
  t.ok(/5 files/.test(unknown[0]) && !/changed/.test(unknown[0]),
    "when the diff couldn't be computed the summary just states the count, never a made-up number");
}

t.done();
