// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: session autosave -- pure logic (session
// persistence, 2026-08-05-droidix-session-persist). User-reported bug:
// refreshing the page loses every unsaved edit -- app.mjs never persisted
// the in-progress editing session anywhere; only an explicit Save/Deploy/
// Download bundle ever left the browser tab at all. This module owns every
// DECISION this feature makes (what to write, how to read it back, whether
// a stored snapshot is even usable, what "changed since last Save/Deploy"
// means, how to phrase "restored from N minutes ago") as plain functions of
// plain data -- no localStorage/IndexedDB/Date.now access anywhere in this
// file, so it's node-testable exactly like editor.mjs/model.mjs/codec.mjs
// (see tests/test_session.mjs). app.mjs's own thin adapters
// (localStorage.getItem/setItem/removeItem, a debounce setTimeout,
// `Date.now()`, `window.addEventListener("beforeunload", ...)`, and
// lib/idb.mjs's generic IndexedDB helpers for the image-blob side) are the
// ONLY place a browser API appears -- every one of them just calls a
// function from this file and does what it says.
//
// Snapshot shape (the JSON string written to localStorage under
// STORAGE_KEY): {v, model, cfgText, trivia?, savedAt}. `cfgText` is
// codec.mjs's own serialize(cfg, trivia) output (spec: "reuse codec
// serialize -- it's the canonical format"), so restoring a snapshot is
// EXACTLY the same codepath as opening a file whose content happens to be
// that text: parse -> migrate -> validate (see app.mjs's own
// restoreSessionFromStorage(), which deliberately mirrors loadFromFile()'s
// own parse-then-migrate order). `trivia` is carried as its own field
// (rather than being baked into `cfgText` a second way) only because
// codec.mjs's own parse()/serialize() split already treats a leading header
// comment that way -- keeping the same split here means app.mjs's restore
// path can call `serialize(cfg, trivia)` again completely unchanged from
// how Save/Deploy/Download already call it.
//
// Custom uploaded images are NOT part of this module at all -- they're
// blobs, not JSON-safe, and codec.mjs/this module's own "pure function of
// plain data" contract has no use for a Blob. See app.mjs's own IndexedDB
// image-blob adapter (lib/idb.mjs, IMAGE_DB_NAME/IMAGE_STORE_NAME below)
// instead; this module only exports the coordinates (db/store names), not
// any image-handling logic.
import { serialize } from "./codec.mjs";

// localStorage key for the autosaved snapshot (spec: "on every config
// mutation... persist to localStorage: the serialized cfg, model name, and
// a timestamp"). Namespaced like deploy.mjs's own IndexedDB DB_NAME, so a
// browser profile with other local tools open never collides.
export const STORAGE_KEY = "droidix-configurator-session";
export const SNAPSHOT_VERSION = 1;

// IndexedDB coordinates for the uploaded-image blob store (spec: "Uploaded
// images... persist to IndexedDB as blobs keyed by filename"). A SEPARATE
// database from deploy.mjs's own "droidix-configurator" (FS-handle roles,
// role -> FileSystemHandle, Task 3) -- different shape entirely (filename
// -> Blob, no "role" concept, no permission API on the stored value) --
// keeping it separate means Discard session's own idbClear() can never
// accidentally touch a remembered Deploy source/target handle, and vice
// versa a Deploy-handle re-grant flow never has to reason about images at
// all.
export const IMAGE_DB_NAME = "droidix-configurator-session";
export const IMAGE_DB_VERSION = 1;
export const IMAGE_STORE_NAME = "images";

// Debounce window (spec: "Debounce lightly (e.g. 300ms) so drag operations
// don't thrash"). Kept here, not hand-typed again in app.mjs, so the number
// lives in exactly one place -- this module's own doc comment is the
// natural spot a future reader looks for "why 300".
export const AUTOSAVE_DEBOUNCE_MS = 300;

/**
 * buildSnapshot({cfg, model, trivia, now}) -> {json, savedAt}
 * The exact JSON string app.mjs's localStorage adapter writes
 * (`localStorage.setItem(STORAGE_KEY, json)`), plus the `savedAt` timestamp
 * it embeds (returned separately so a caller never has to re-parse its own
 * just-built JSON just to log/display the timestamp it already knows).
 * `now` -- caller-supplied ms-epoch (app.mjs passes `Date.now()`) -- is
 * never read from a real clock in here, keeping this a pure function of its
 * arguments (node-testable without faking time). `trivia` is optional
 * (mirrors codec.mjs's own serialize(cfg, trivia) contract) -- only its
 * `.header` string, if present, is carried into the snapshot (the one field
 * codec.mjs's own parse()/serialize() round-trip actually uses).
 */
export function buildSnapshot({ cfg, model, trivia, now }) {
  const snapshot = { v: SNAPSHOT_VERSION, model, cfgText: serialize(cfg, trivia), savedAt: now };
  if (trivia && typeof trivia.header === "string") snapshot.trivia = { header: trivia.header };
  return { json: JSON.stringify(snapshot), savedAt: now };
}

/**
 * decodeSnapshot(raw) -> {model, cfgText, trivia, savedAt} | null
 * `raw` is whatever `localStorage.getItem(STORAGE_KEY)` returned -- a
 * string, or `null`/`undefined` if nothing's stored (or storage was never
 * reachable at all -- app.mjs's own adapter passes `null` on a thrown
 * `getItem()`, e.g. private-browsing storage lockouts). `null` covers every
 * "not usable" case uniformly: missing, not valid JSON, not an object, or
 * missing/wrong-typed `cfgText`/`model` -- so every caller (restoreDecision()
 * below; app.mjs never calls this directly) has exactly ONE branch for
 * "there's nothing to restore, same as a genuinely-empty entry". `savedAt`
 * falls back to `null` (not `0`/`NaN`) when missing or not a finite number
 * -- relativeTime()/restoreStatusMessage() below both treat a `null`
 * savedAt as "unknown" rather than computing a nonsense delta against it.
 * `trivia` is only carried through when it's exactly the shape
 * buildSnapshot() itself would have written (`{header: <string>}`) --
 * anything else (hand-edited localStorage, a future/older schema) is
 * dropped rather than passed through malformed to codec.mjs's serialize().
 */
export function decodeSnapshot(raw) {
  if (typeof raw !== "string" || raw === "") return null;
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return null;
  }
  if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) return null;
  if (typeof parsed.cfgText !== "string" || parsed.cfgText === "") return null;
  if (typeof parsed.model !== "string") return null;
  const savedAt = Number.isFinite(parsed.savedAt) ? parsed.savedAt : null;
  const trivia = parsed.trivia && typeof parsed.trivia === "object" && typeof parsed.trivia.header === "string"
    ? { header: parsed.trivia.header }
    : undefined;
  return { model: parsed.model, cfgText: parsed.cfgText, trivia, savedAt };
}

/**
 * restoreDecision(raw) -> {kind: "defaults"} | {kind: "restore", model, cfgText, trivia, savedAt}
 * The single yes/no app.mjs's boot sequence needs: boot from newDefault()
 * (`{kind: "defaults"}` -- covers "never autosaved a session", "corrupt/
 * unreadable localStorage entry", AND "Discard session" -- that button's own
 * app.mjs handler clears storage then reboots, landing right back on this
 * same "no snapshot" branch, via the exact same decision function, not a
 * second hand-written reset path) -- or restore the decoded snapshot
 * (app.mjs then runs `cfgText` through codec.mjs's own parse()+migrate(),
 * exactly like opening a file -- see this file's own header comment).
 */
export function restoreDecision(raw) {
  const decoded = decodeSnapshot(raw);
  if (!decoded) return { kind: "defaults" };
  return { kind: "restore", ...decoded };
}

/**
 * fingerprint(cfg, model) -> string
 * The "does the CURRENT in-memory session differ from what was last
 * actually Saved/Deployed/Downloaded" identity app.mjs's beforeunload guard
 * compares against (spec: "track a 'synced' fingerprint"). Built from the
 * SAME canonical codec.mjs serialize() the snapshot itself uses, so two
 * cfgs that would round-trip to byte-identical Lua text always produce the
 * same fingerprint regardless of e.g. object key insertion order (a plain
 * `JSON.stringify(cfg)` would NOT have that property -- codec.mjs's own
 * serializeValue sorts keys, JSON.stringify doesn't). `model` is appended
 * separately (not embedded in `cfg` -- it's UI-only state, see app.mjs's own
 * state.model comment) since Save/Deploy/Download's own OUTPUT depends on it
 * too (it names the written file/bundle entry) -- a model-name-only edit is
 * exactly as "unsynced" as a cfg edit for this guard's purposes. Joined with
 * a single space: serialize()'s own output is a table literal that always
 * ends in `}` (never a trailing separator character of its own -- see
 * codec.mjs's own header comment on its exact output shape), so this can
 * never ambiguously fuse the tail of one half into the head of the other.
 */
export function fingerprint(cfg, model) {
  return serialize(cfg) + " " + (typeof model === "string" ? model : "");
}

/**
 * relativeTime(savedAtMs, nowMs) -> string
 * The "<relative time>" half of "Restored unsaved session (from <relative
 * time>)" (spec §2) -- coarse, human-scale buckets (never "3.2 minutes
 * ago"), matching how a "last edited" chip reads elsewhere on the web.
 * `savedAtMs` may be `null` (decodeSnapshot()'s own "unknown timestamp"
 * case) -> "an unknown time", never a thrown error or a garbage string. A
 * NEGATIVE delta (`savedAtMs` somehow after `nowMs` -- a system clock
 * changed underneath a long-open tab, most plausibly) clamps to "just now"
 * rather than printing a nonsensical "-3 minutes ago".
 */
export function relativeTime(savedAtMs, nowMs) {
  if (!Number.isFinite(savedAtMs)) return "an unknown time";
  const deltaMs = Math.max(0, nowMs - savedAtMs);
  const s = Math.floor(deltaMs / 1000);
  if (s < 5) return "just now";
  if (s < 60) return `${s} seconds ago`;
  const m = Math.floor(s / 60);
  if (m < 60) return m === 1 ? "1 minute ago" : `${m} minutes ago`;
  const h = Math.floor(m / 60);
  if (h < 24) return h === 1 ? "1 hour ago" : `${h} hours ago`;
  const d = Math.floor(h / 24);
  if (d === 1) return "yesterday";
  return `${d} days ago`;
}

/**
 * restoreStatusMessage(savedAtMs, nowMs) -> string
 * The exact status-line text spec §2 calls for: "Restored unsaved session
 * (from <relative time>)." -- app.mjs's own restore banner appends its
 * "Discard session" link/button after this as a separate DOM element (a UI
 * concern, out of scope for this pure module).
 */
export function restoreStatusMessage(savedAtMs, nowMs) {
  return `Restored unsaved session (from ${relativeTime(savedAtMs, nowMs)}).`;
}
