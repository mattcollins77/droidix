// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/codec.mjs: the Lua-literal parser/serializer, byte-
// matched against scripts/droidix/config.lua's own serializeValue (see that
// file for the format: sorted string keys as `["k"] = `, numeric keys as
// `[N] = `, 2-space-per-level indent, `%q` strings, trailing commas after
// every entry including the last, no trailing newline at EOF).
//
// The hard requirement (task brief): byte-identical round-trip for files
// OUR serializer wrote. All 7 committed fixtures (tools/configurator/
// fixtures/*.lua) were produced by scripts/droidix/config.lua's real
// C.serialize (see the scratch generator used to create them) -- parsing
// then re-serializing every one of them must reproduce the exact original
// bytes. That's proven below, fixture by fixture, plus targeted unit
// coverage of the trickier format details (key sort order, %q string
// escaping, integer vs. float number formatting) against ground truth
// captured directly from a real lua5.4 run.
import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { createHarness } from "./helper.mjs";
import { parse, serialize } from "../lib/codec.mjs";
import { defaults as generatedDefaults } from "../data/generated.mjs";

const t = createHarness();
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fixturesDir = path.join(__dirname, "..", "fixtures");

// ---- byte-identical round-trip on every committed fixture ----------------
// (manifest.lua lives alongside the config fixtures but is a Lua MODULE --
// `return {...}` after a header comment, not a bare config-literal table --
// so it's excluded here; it's covered by its own header-comment/`return`
// prefix distinctness, not this loop.)
const fixtureFiles = readdirSync(fixturesDir).filter((f) => f.endsWith(".lua") && f !== "manifest.lua");
t.ok(fixtureFiles.length >= 7, "at least 7 .lua fixtures present to round-trip");

for (const file of fixtureFiles) {
  const original = readFileSync(path.join(fixturesDir, file), "utf8");
  const { value, trivia } = parse(original);
  const out = serialize(value, trivia);
  t.eq(out, original, `${file}: parse() then serialize() reproduces the exact original bytes`);
}

// ---- codec.serialize(generated defaults) matches the Lua-produced fixture
// directly (cross-checks the generator, the codec, and config.lua's own
// serializer all agree on the SAME default snapshot, not just that codec.mjs
// round-trips its own output).
{
  const expected = readFileSync(path.join(fixturesDir, "valid-default.lua"), "utf8");
  const out = serialize(generatedDefaults);
  t.eq(out, expected, "serialize(generated defaults) byte-matches fixtures/valid-default.lua");
}

// ---- key sort order: tostring(a) < tostring(b), NOT numeric order --------
// Ground truth (captured from a real lua5.4 run against config.lua's own
// C.serialize on a 12-element array): keys 1..12 sort LEXICOGRAPHICALLY by
// their string form -- "1","10","11","12","2","3",...,"9" -- not
// numerically. This is the single trickiest format detail in the whole
// serializer; config.lua's own table.sort comparator is `tostring(a) <
// tostring(b)`, applied uniformly to every table regardless of key type.
{
  const arr = [];
  for (let i = 1; i <= 12; i++) arr.push(i);
  const out = serialize(arr);
  const expected =
    "{\n" +
    "  [1] = 1,\n" +
    "  [10] = 10,\n" +
    "  [11] = 11,\n" +
    "  [12] = 12,\n" +
    "  [2] = 2,\n" +
    "  [3] = 3,\n" +
    "  [4] = 4,\n" +
    "  [5] = 5,\n" +
    "  [6] = 6,\n" +
    "  [7] = 7,\n" +
    "  [8] = 8,\n" +
    "  [9] = 9,\n" +
    "}";
  t.eq(out, expected, "array keys sort lexicographically by decimal string, not numerically (matches real lua5.4 C.serialize output)");
}

// ---- %q string escaping + number formatting + nested tables --------------
// Ground truth captured from a real lua5.4 run:
//   local t = { version = 4, name = "Say \"Hi\" \\ back", list = {10,20,30},
//               nested = { a = 1, b = { c = true, d = false } },
//               neg = -75, frac = 11.1 }
//   C.serialize(t)
{
  const value = {
    version: 4,
    name: 'Say "Hi" \\ back',
    list: [10, 20, 30],
    nested: { a: 1, b: { c: true, d: false } },
    neg: -75,
    frac: 11.1,
  };
  const out = serialize(value);
  const expected =
    "{\n" +
    '  ["frac"] = 11.1,\n' +
    '  ["list"] = {\n' +
    "    [1] = 10,\n" +
    "    [2] = 20,\n" +
    "    [3] = 30,\n" +
    "  },\n" +
    '  ["name"] = "Say \\"Hi\\" \\\\ back",\n' +
    '  ["neg"] = -75,\n' +
    '  ["nested"] = {\n' +
    '    ["a"] = 1,\n' +
    '    ["b"] = {\n' +
    '      ["c"] = true,\n' +
    '      ["d"] = false,\n' +
    "    },\n" +
    "  },\n" +
    '  ["version"] = 4,\n' +
    "}";
  t.eq(out, expected, "quoted strings, nested tables, booleans, negative/float numbers all byte-match a real lua5.4 C.serialize run");
}

// Round-trip the same value through parse(), too: parse(serialize(value))
// must recover the same structure.
{
  const value = { name: 'Say "Hi" \\ back', list: [1, 2, 3] };
  const text = serialize(value);
  const { value: reparsed } = parse(text);
  t.deepEq(reparsed, value, "parse(serialize(value)) recovers the original structure (quote/backslash escaping round-trips)");
}

// ---- empty tables ----------------------------------------------------
{
  t.eq(serialize({}), "{\n}", "empty object serializes as {\\n}");
  t.eq(serialize([]), "{\n}", "empty array serializes identically to an empty object (Lua can't tell them apart either)");
}

// ---- parse() tolerates non-canonical formatting (whitespace, comments,
// trailing commas, single-quoted strings) -- VALUE extraction only, no
// byte-round-trip claim for hand-written (non-serializer) text.
{
  const text = `
    -- a hand-written comment, not from our serializer
    {
      ["id"] = 'quoted with single-quotes',
      ["n"] = 5,      -- trailing comment
      ["list"] = { [1] = 1, [2] = 2, },
    }
  `;
  const { value } = parse(text);
  t.eq(value.id, "quoted with single-quotes", "single-quoted string literals parse correctly");
  t.eq(value.n, 5, "numbers parse correctly amid comments/whitespace");
  t.deepEq(value.list, [1, 2], "trailing comma before a closing brace is tolerated");
}

// ---- leading header comment is captured in trivia and re-emitted verbatim
{
  const text = '-- header line\n{\n  ["a"] = 1,\n}';
  const { value, trivia } = parse(text);
  t.eq(value.a, 1, "value parses correctly past a leading header comment");
  t.ok(typeof trivia.header === "string" && trivia.header.includes("header line"), "leading header comment captured in trivia");
  const out = serialize(value, trivia);
  t.eq(out, text, "serialize(value, trivia) re-emits the captured header verbatim, reproducing the original bytes");
}

// ---- malformed input is rejected, not silently misparsed ------------------
{
  let threw = false;
  try {
    parse("not lua at all ((");
  } catch {
    threw = true;
  }
  t.ok(threw, "parse() throws on malformed input rather than returning garbage");
}

// ---- sparse NUMBER-keyed map tables (protocol v2, Task 3: cfg.errorLabels,
// bit 0..15 -> label) serialize with BARE [N] brackets, matching
// config.lua's own C.serialize exactly -- NOT quoted ["N"] ones, which
// would be a DIFFERENT Lua table slot main.lua's numeric `labels[bit]`
// lookup would never find. See codec.mjs's own isCanonicalIntegerKey
// comment for the full rationale.
{
  // A hand-authored object with digit-string keys (exactly what app.mjs's
  // errorLabels editor builds: `cfg.errorLabels[String(bit)] = text`) must
  // serialize with bare brackets even though it was never itself parsed
  // from Lua source.
  const out = serialize({ 0: "Low Battery", 3: "Overheat" });
  t.eq(out, '{\n  [0] = "Low Battery",\n  [3] = "Overheat",\n}', "a plain object with canonical-integer string keys serializes with bare [N] brackets, not quoted");
}
{
  // Round-trip: parsing a bare-number-keyed Lua table and re-serializing it
  // reproduces the exact original bytes (this is also covered by the
  // fixture sweep above via invalid-feedbackbit-dupe.lua/
  // invalid-latched-fresh.lua's own errorLabels-shaped siblings in
  // valid-custom.lua, but this is the direct, minimal unit proof).
  const text = '{\n  ["errorLabels"] = {\n    [0] = "Low Battery",\n    [3] = "Overheat",\n  },\n}';
  const { value } = parse(text);
  t.deepEq(value.errorLabels, { "0": "Low Battery", "3": "Overheat" }, "parse() collapses number keys into string object-property keys (JS has no other key space)");
  t.eq(serialize(value), text, "re-serializing the parsed value reproduces the exact original bare-bracket bytes");
}
{
  // A key that only LOOKS like a number keeps its Lua string-key form --
  // "01" (leading zero) and "-1" (a Lua number key would tostring() to
  // "-1" too, but this codec's own formatLuaNumber never produces a
  // LEADING-zero or explicitly-signed-positive string key by construction,
  // so a key literally spelled that way in source is presumed to have been
  // an intentional STRING key) are left quoted, never coerced to a bare
  // bracket.
  const out = serialize({ "01": "a", "-1": "b", "3.0": "c" });
  t.eq(out, '{\n  ["-1"] = "b",\n  ["01"] = "a",\n  ["3.0"] = "c",\n}', "non-canonical-integer-shaped keys stay quoted string keys");
}

t.done();
