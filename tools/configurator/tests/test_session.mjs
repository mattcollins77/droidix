// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/session.mjs's pure exports (session persistence,
// 2026-08-05-droidix-session-persist). See that file's own header comment
// for the pure/adapter split -- no localStorage/IndexedDB/Date.now access
// anywhere in lib/session.mjs itself, so every decision this feature makes
// is testable here exactly like editor.mjs/model.mjs/codec.mjs; the actual
// browser storage calls (app.mjs's own thin adapters) are exercised via
// Playwright/manual only, see tests/e2e-notes.md.
import { createHarness } from "./helper.mjs";
import { parse, serialize } from "../lib/codec.mjs";
import { newDefault } from "../lib/model.mjs";
import {
  STORAGE_KEY,
  SNAPSHOT_VERSION,
  IMAGE_DB_NAME,
  IMAGE_DB_VERSION,
  IMAGE_STORE_NAME,
  AUTOSAVE_DEBOUNCE_MS,
  buildSnapshot,
  decodeSnapshot,
  restoreDecision,
  fingerprint,
  relativeTime,
  restoreStatusMessage,
} from "../lib/session.mjs";

const t = createHarness();

// ---- sanity: constants -----------------------------------------------
t.eq(typeof STORAGE_KEY, "string", "STORAGE_KEY is a string");
t.ok(STORAGE_KEY.length > 0, "STORAGE_KEY is non-empty");
t.eq(SNAPSHOT_VERSION, 1, "SNAPSHOT_VERSION starts at 1");
t.eq(typeof IMAGE_DB_NAME, "string", "IMAGE_DB_NAME is a string");
t.eq(typeof IMAGE_STORE_NAME, "string", "IMAGE_STORE_NAME is a string");
t.ok(Number.isInteger(IMAGE_DB_VERSION) && IMAGE_DB_VERSION >= 1, "IMAGE_DB_VERSION is a positive integer");
t.eq(AUTOSAVE_DEBOUNCE_MS, 300, "AUTOSAVE_DEBOUNCE_MS matches the spec's own '300ms' example");

// ---- buildSnapshot / decodeSnapshot: round-trip, incl. model name --------
{
  const cfg = newDefault();
  cfg.commands[0].label = "Round Trip Label";
  const { json, savedAt } = buildSnapshot({ cfg, model: "x20rs", trivia: undefined, now: 1_000_000 });
  t.eq(savedAt, 1_000_000, "buildSnapshot returns the caller-supplied `now` as savedAt, not a real clock read");
  t.eq(typeof json, "string", "buildSnapshot returns a JSON string");

  const decoded = decodeSnapshot(json);
  t.ok(decoded !== null, "decodeSnapshot successfully decodes buildSnapshot's own output");
  t.eq(decoded.model, "x20rs", "model name round-trips through the snapshot");
  t.eq(decoded.savedAt, 1_000_000, "savedAt round-trips through the snapshot");
  t.eq(decoded.cfgText, serialize(cfg), "cfgText is exactly codec.mjs's own serialize(cfg) output (canonical format, spec: 'reuse codec serialize')");

  // The round-trip goes all the way through codec.mjs's own parse() too --
  // not just "the JSON envelope round-trips", but "the ACTUAL cfg value
  // restoring this snapshot would produce is the same cfg that was
  // snapshotted".
  const reparsed = parse(decoded.cfgText).value;
  t.eq(reparsed.commands[0].label, "Round Trip Label", "the restored cfg's own edited field survives the full buildSnapshot -> decodeSnapshot -> codec.parse round trip");
}

// buildSnapshot/decodeSnapshot: trivia (header comment) round-trips too.
{
  const cfg = newDefault();
  const { trivia } = parse("-- my header\n" + serialize(cfg));
  const { json } = buildSnapshot({ cfg, model: "m", trivia, now: 42 });
  const decoded = decodeSnapshot(json);
  t.deepEq(decoded.trivia, { header: "-- my header\n" }, "a header comment's trivia round-trips through the snapshot");
  t.eq(decoded.cfgText, "-- my header\n" + serialize(cfg), "cfgText itself also carries the header (serialize(cfg, trivia)), not just the separate trivia field");
}

// buildSnapshot: no trivia at all -> decodeSnapshot's own trivia is undefined.
{
  const cfg = newDefault();
  const { json } = buildSnapshot({ cfg, model: "m", trivia: undefined, now: 1 });
  const decoded = decodeSnapshot(json);
  t.eq(decoded.trivia, undefined, "no trivia given: decoded trivia is undefined, not an empty object");
}

// ---- decodeSnapshot: corrupt/unusable input -> null, never throws --------
t.eq(decodeSnapshot(null), null, "null raw input -> null");
t.eq(decodeSnapshot(undefined), null, "undefined raw input -> null");
t.eq(decodeSnapshot(""), null, "empty string raw input -> null");
t.eq(decodeSnapshot("not json at all {{{"), null, "invalid JSON -> null, not a thrown SyntaxError");
t.eq(decodeSnapshot("42"), null, "valid JSON but not an object (a bare number) -> null");
t.eq(decodeSnapshot("null"), null, "JSON null -> null");
t.eq(decodeSnapshot("[1,2,3]"), null, "a JSON array (not a plain object) -> null");
t.eq(decodeSnapshot(JSON.stringify({ model: "m" })), null, "missing cfgText -> null");
t.eq(decodeSnapshot(JSON.stringify({ cfgText: "{\n}" })), null, "missing model -> null");
t.eq(decodeSnapshot(JSON.stringify({ cfgText: "", model: "m" })), null, "empty-string cfgText -> null (never a usable Lua table body)");
t.eq(decodeSnapshot(JSON.stringify({ cfgText: "{\n}", model: 5 })), null, "non-string model -> null");
{
  const decoded = decodeSnapshot(JSON.stringify({ cfgText: "{\n}", model: "m" }));
  t.ok(decoded !== null, "a minimal-but-valid envelope (no savedAt, no trivia) still decodes");
  t.eq(decoded.savedAt, null, "missing savedAt falls back to null, not 0/NaN/undefined");
  t.eq(decoded.trivia, undefined, "missing trivia falls back to undefined");
}
t.eq(decodeSnapshot(JSON.stringify({ cfgText: "{\n}", model: "m", savedAt: "not a number" })).savedAt, null, "non-numeric savedAt falls back to null rather than surviving as a string");
t.eq(decodeSnapshot(JSON.stringify({ cfgText: "{\n}", model: "m", trivia: "not an object" })).trivia, undefined, "a malformed trivia field (not {header: string}) is dropped, not passed through");
t.eq(decodeSnapshot(JSON.stringify({ cfgText: "{\n}", model: "m", trivia: { header: 5 } })).trivia, undefined, "a trivia.header that isn't a string is dropped too");

// ---- restoreDecision: the matrix spec §6 explicitly calls for ------------
// "no snapshot -> defaults"
t.deepEq(restoreDecision(null), { kind: "defaults" }, "no snapshot (null localStorage entry) -> defaults");
t.deepEq(restoreDecision(""), { kind: "defaults" }, "no snapshot (empty-string localStorage entry) -> defaults");
t.deepEq(restoreDecision("{corrupt"), { kind: "defaults" }, "an unreadable/corrupt snapshot -> defaults, same branch as no snapshot at all");

// "snapshot -> restored"
{
  const cfg = newDefault();
  const { json, savedAt } = buildSnapshot({ cfg, model: "astromech", trivia: undefined, now: 555 });
  const decision = restoreDecision(json);
  t.eq(decision.kind, "restore", "a valid snapshot -> restore");
  t.eq(decision.model, "astromech", "restore decision carries the model name through");
  t.eq(decision.cfgText, serialize(cfg), "restore decision carries the cfgText through, unchanged");
  t.eq(decision.savedAt, savedAt, "restore decision carries the timestamp through");
}

// "discard -> defaults": Discard session's own app.mjs handler clears
// localStorage (localStorage.removeItem), which is exactly the "no
// snapshot" input this same restoreDecision() already treats as defaults --
// proving there's no SEPARATE "discarded" state this function needs to
// know about, just the same null/empty branch reused.
{
  let storage = JSON.stringify({ cfgText: "{\n}", model: "was-here" }); // as if a session had been autosaved
  t.eq(restoreDecision(storage).kind, "restore", "sanity: a session was present before discard");
  storage = null; // simulates localStorage.removeItem(STORAGE_KEY)
  t.deepEq(restoreDecision(storage), { kind: "defaults" }, "discard (storage cleared) -> defaults, the exact same decision/branch as never having autosaved at all");
}

// ---- fingerprint: change detection ----------------------------------------
{
  const cfgA = newDefault();
  const cfgB = newDefault();
  t.eq(fingerprint(cfgA, "m"), fingerprint(cfgB, "m"), "two structurally-identical cfgs (same model) produce the SAME fingerprint");

  const cfgC = newDefault();
  cfgC.commands[0].label = "Changed";
  t.ok(fingerprint(cfgA, "m") !== fingerprint(cfgC, "m"), "editing a command's label changes the fingerprint");

  t.ok(fingerprint(cfgA, "m") !== fingerprint(cfgA, "other-model"), "changing ONLY the model name (same cfg) also changes the fingerprint -- a model-name-only edit is 'unsynced' too");

  // Deterministic regardless of how the object was built (key insertion
  // order) -- the whole point of using codec.mjs's own canonical serialize()
  // rather than a plain JSON.stringify.
  const reordered = {};
  const original = newDefault();
  for (const k of Object.keys(original).reverse()) reordered[k] = original[k];
  t.eq(fingerprint(original, "m"), fingerprint(reordered, "m"), "fingerprint is independent of object key insertion order (canonical serialize(), not JSON.stringify)");
}
{
  // Round-trip identity: a snapshot's own cfgText, re-parsed, fingerprints
  // identically to the cfg it was built from -- the property the
  // beforeunload guard actually relies on (restoring a session and
  // immediately checking "is this synced" must be well-defined).
  const cfg = newDefault();
  const { json } = buildSnapshot({ cfg, model: "m", trivia: undefined, now: 1 });
  const restoredCfg = parse(decodeSnapshot(json).cfgText).value;
  t.eq(fingerprint(cfg, "m"), fingerprint(restoredCfg, "m"), "a cfg and its own restored-from-snapshot counterpart fingerprint identically");
}

// ---- relativeTime -----------------------------------------------------
t.eq(relativeTime(null, 1000), "an unknown time", "null savedAt -> 'an unknown time'");
t.eq(relativeTime(undefined, 1000), "an unknown time", "undefined savedAt -> 'an unknown time'");
t.eq(relativeTime(NaN, 1000), "an unknown time", "NaN savedAt -> 'an unknown time'");
t.eq(relativeTime(1000, 1000), "just now", "zero delta -> 'just now'");
t.eq(relativeTime(1000, 1000 + 4000), "just now", "under 5 seconds -> 'just now'");
t.eq(relativeTime(1000, 1000 + 5000), "5 seconds ago", "5 seconds -> '5 seconds ago'");
t.eq(relativeTime(1000, 1000 + 30_000), "30 seconds ago", "30 seconds -> '30 seconds ago'");
t.eq(relativeTime(0, 60_000), "1 minute ago", "exactly 60s -> singular '1 minute ago'");
t.eq(relativeTime(0, 2 * 60_000), "2 minutes ago", "2 minutes -> plural '2 minutes ago'");
t.eq(relativeTime(0, 59 * 60_000), "59 minutes ago", "59 minutes stays in minute buckets");
t.eq(relativeTime(0, 60 * 60_000), "1 hour ago", "exactly 60 minutes -> singular '1 hour ago'");
t.eq(relativeTime(0, 3 * 60 * 60_000), "3 hours ago", "3 hours -> plural '3 hours ago'");
t.eq(relativeTime(0, 23 * 60 * 60_000), "23 hours ago", "23 hours stays in hour buckets");
t.eq(relativeTime(0, 24 * 60 * 60_000), "yesterday", "exactly 24h -> 'yesterday'");
t.eq(relativeTime(0, 2 * 24 * 60 * 60_000), "2 days ago", "2 days -> '2 days ago'");
t.eq(relativeTime(0, 10 * 24 * 60 * 60_000), "10 days ago", "10 days -> '10 days ago'");
t.eq(relativeTime(5000, 1000), "just now", "savedAt AFTER now (clock skew) clamps to 'just now', never a negative duration");

// ---- restoreStatusMessage: the exact status-line text spec §2 calls for --
t.eq(restoreStatusMessage(0, 60_000), "Restored unsaved session (from 1 minute ago).", "restoreStatusMessage wraps relativeTime in the spec's own phrasing");
t.eq(restoreStatusMessage(null, 1000), "Restored unsaved session (from an unknown time).", "restoreStatusMessage handles an unknown timestamp gracefully too");

t.done();
