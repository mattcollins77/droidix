// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: file I/O -- Open/Save (Task 3,
// 2026-08-04-droidix-configurator). Two families of exports, same split as
// deploy.mjs (see that file's own header comment for the rationale):
//
//  PURE / node-tested (tests/test_fileio.mjs): deriveModelFromFilename,
//  sanitizeModelName, cfgFilename, buildOpenedState,
//  activeIsPageTitleInput.
//
//  BROWSER-ONLY ADAPTERS (thin -- each is one File System Access / Blob-
//  download call with no decision logic of its own; exercised via
//  Playwright/manual, see tests/e2e-notes.md): hasOpenPicker,
//  hasDirectoryPicker, pickOpenFile, ensureReadWritePermission,
//  writeToHandle, downloadBytes, downloadText.
//
// No window/document access at module top level (this file is imported by
// node tests too) -- every browser API reference lives inside a function
// body, only reached when that function is actually called.
export const DEFAULT_MODEL = "default";

// ---------------------------------------------------------------------
// Pure
// ---------------------------------------------------------------------

/**
 * deriveModelFromFilename(filename) -> string | null
 * The model name embedded in an opened file's own name, per the
 * `cfg_<model>.lua` naming convention README.md's "Per-model buttons"
 * section documents (main.lua's own `<modelkey>` sanitization happens on
 * the WRITE side there; this is the READ side, used only to prefill the
 * editable model-name field on Open -- see buildOpenedState() below). Any
 * name not matching `cfg_....lua` exactly (no extension, a different
 * prefix, a bare `.lua`, etc.) returns null -- NOT a guess; the caller
 * decides the fallback (buildOpenedState() keeps whatever model name was
 * already in the UI, or DEFAULT_MODEL).
 */
export function deriveModelFromFilename(filename) {
  if (typeof filename !== "string") return null;
  const m = /^cfg_(.*)\.lua$/.exec(filename);
  return m ? m[1] : null;
}

/**
 * sanitizeModelName(name) -> string
 * TRUE byte-for-byte parity with config.lua's C.modelKey (`(raw:gsub("%W",
 * "_"))`, scripts/droidix/config.lua:185-190) -- not just the same VISIBLE
 * result on plain ASCII input, but the same operation, at the same
 * granularity, on the same underlying bytes:
 *   - Lua patterns match BYTES, not characters, and `%W` is "not %w" where
 *     %w (default C locale) is exactly [A-Za-z0-9] -- so gsub("%W", "_")
 *     replaces every byte that isn't an ASCII letter or digit with a SINGLE
 *     "_" byte (an existing "_" is itself non-%w, so it round-trips to "_"
 *     unchanged; net effect identical either way). A multi-byte UTF-8
 *     character (anything outside ASCII) has EVERY one of its bytes
 *     replaced independently, so e.g. "café" (UTF-8: 63 61 66 C3 A9) becomes
 *     "caf__" -- ONE underscore per byte of the 2-byte "é", not one
 *     underscore for the whole character. Mirrored here via TextEncoder
 *     (name -> UTF-8 bytes) + a byte-range check, never a JS regex over the
 *     string's UTF-16 code units (that would collapse "é" to a single "_").
 *   - No trim: `raw:gsub(...)` never strips anything, so leading/trailing
 *     whitespace bytes are replaced in place like any other non-%w byte
 *     ("  padded  " -> "__padded__"), not removed.
 *   - No empty-result fallback: `raw = raw or "default"` in modelKey only
 *     substitutes DEFAULT_MODEL when raw is nil (no `.path`/`.name` on the
 *     model API at all) -- a raw value that IS a string, even "", is used
 *     AS-IS; gsub("", "%W", "_") is still "". So an empty `name` here
 *     sanitizes to "" (cfgFilename("") is therefore "cfg_.lua", matching
 *     the modelKey the radio itself would compute for an empty model name)
 *     -- ONLY a non-string `name` (the JS equivalent of "no accessor to
 *     call at all", not "callable but returns empty") falls back to
 *     DEFAULT_MODEL, mirroring the `raw or "default"` nil case exactly.
 * Applied at every point a typed model name becomes part of a FILE NAME
 * (cfgFilename() below, and therefore every Save-without-a-handle download,
 * Deploy's own cfg entry, and the zip bundle's cfg entry) -- the UI's own
 * model-name field keeps showing whatever the user actually typed,
 * unsanitized (app.mjs), the same "store/display as typed, sanitize only at
 * the point of use" split editor.mjs's page-title override already follows.
 */
export function sanitizeModelName(name) {
  if (typeof name !== "string") return DEFAULT_MODEL;
  return sanitizeAsciiBytes(name);
}

/**
 * sanitizeAsciiBytes(s) -> string
 * The raw byte-parity rule sanitizeModelName applies (see its own comment
 * for the full rationale: UTF-8 BYTE-level `%W` -> `_`, one underscore per
 * non-alnum byte, no trim, no empty-result fallback) -- factored out (Task
 * 3, protocol v2 addendum 3) so lib/images.mjs's own filename sanitizer can
 * reuse the EXACT same rule (spec: "Filename sanitized... byte-parity rule
 * reuse") without a second hand-copied TextEncoder loop that could drift
 * from this one. `s` must already be a string -- unlike sanitizeModelName,
 * this has no DEFAULT_MODEL fallback for a non-string input (a different
 * caller might want a different fallback, or none at all); sanitizeModelName
 * itself is now just that nil-check plus a direct call to this function.
 */
export function sanitizeAsciiBytes(s) {
  const bytes = new TextEncoder().encode(s);
  let out = "";
  for (const b of bytes) {
    const isDigit = b >= 0x30 && b <= 0x39; // 0-9
    const isUpper = b >= 0x41 && b <= 0x5a; // A-Z
    const isLower = b >= 0x61 && b <= 0x7a; // a-z
    out += isDigit || isUpper || isLower ? String.fromCharCode(b) : "_";
  }
  return out;
}

/**
 * cfgFilename(model) -> string
 * `cfg_<sanitized model>.lua` -- the exact name deriveModelFromFilename's
 * own regex expects to see again on a later Open, and the name main.lua
 * itself writes/reads on the radio (README.md "Per-model buttons").
 */
export function cfgFilename(model) {
  return `cfg_${sanitizeModelName(model)}.lua`;
}

/**
 * buildOpenedState({cfg, filename, previousModel}) -> {cfg, filename, model}
 * The state fields app.mjs's Open flow (picker, fallback `<input
 * type=file>`, or drag-drop -- all three funnel through this same function,
 * see app.mjs's loadFromFile()) writes onto the running `state` object
 * after a file is parsed: `cfg` passed through as-is, `filename` passed
 * through, `model` = deriveModelFromFilename(filename) if the opened file's
 * own name matches the `cfg_<model>.lua` convention, else `previousModel`
 * (whatever model name was already in the UI before this Open -- opening a
 * differently-named export shouldn't blank out a name the user already
 * typed) falling back to DEFAULT_MODEL if that's also missing. Pure:
 * doesn't touch a `state` object itself (app.mjs does the assignment) and
 * doesn't validate `cfg` (the existing refreshStatus()/model.mjs validate()
 * pass after load already covers that, same as every other mutation).
 */
export function buildOpenedState({ cfg, filename, previousModel }) {
  const derived = deriveModelFromFilename(filename);
  return { cfg, filename, model: derived || previousModel || DEFAULT_MODEL };
}

/**
 * activeIsPageTitleInput(pageRowEls, activeElement) -> boolean
 * True iff `activeElement` (app.mjs passes `document.activeElement`) is one
 * of the Pages panel's own title `<input>`s (app.mjs's `pageRowEls`, `{key:
 * {titleInput, ...}}`, built once at boot -- see app.mjs's own comment on
 * why those inputs are never torn down/rebuilt). This is the seam for the
 * Task 2 review finding this task fixes: opening a NEW file while one of
 * those inputs is focused must blur it FIRST (app.mjs's loadFromFile()
 * calls `document.activeElement.blur()` when this returns true, before
 * swapping in the new cfg) -- otherwise refreshPages()'s own "don't stomp
 * active typing" skip (it never resyncs a focused input's `.value` from
 * state) would leave that field showing stale text from the file that just
 * got replaced, and the user's very next keystroke into it would write that
 * stale text into the NEWLY opened file's `pageTitles`, silently
 * overwriting whatever override the opened file actually had for that page.
 * Pure: `pageRowEls`/`activeElement` are compared by reference only, no DOM
 * calls here -- node-testable with plain fake objects; the actual
 * `.blur()` call stays in app.mjs.
 */
export function activeIsPageTitleInput(pageRowEls, activeElement) {
  if (!activeElement || !pageRowEls) return false;
  return Object.values(pageRowEls).some((r) => r && r.titleInput === activeElement);
}

// ---------------------------------------------------------------------
// Browser-only adapters
// ---------------------------------------------------------------------

/**
 * hasOpenPicker() / hasDirectoryPicker() -> boolean
 * Feature checks for the File System Access API's two picker entry points
 * -- Open uses the former (falls back to a hidden `<input type=file>` +
 * drag-drop when unsupported); deploy.mjs's isFSAccessSupported() re-
 * exports the latter (Deploy has no writable-directory fallback at all --
 * see deploy.mjs). Both gate the "Browser support note" app.mjs shows at
 * boot (spec: "FS Access unavailable -> Save/Deploy show download/zip
 * paths automatically").
 */
export function hasOpenPicker() {
  return typeof window !== "undefined" && typeof window.showOpenFilePicker === "function";
}

export function hasDirectoryPicker() {
  return typeof window !== "undefined" && typeof window.showDirectoryPicker === "function";
}

/**
 * pickOpenFile() -> Promise<{file, handle}>
 * Prompts showOpenFilePicker() for a single `.lua` file; `handle` is the
 * FileSystemFileHandle (kept by app.mjs as state.fileHandle for a later
 * in-place Save), `file` its current File (readable via `.text()`). Rejects
 * with a DOMException named "AbortError" if the user cancels the picker
 * (native browser behavior, not wrapped here) -- app.mjs's own caller
 * checks `e.name === "AbortError"` to treat a cancel as a silent no-op, not
 * an error to report.
 */
export async function pickOpenFile() {
  const [handle] = await window.showOpenFilePicker({
    id: "droidix-open",
    types: [{ description: "Droidix config", accept: { "text/x-lua": [".lua"] } }],
  });
  const file = await handle.getFile();
  return { file, handle };
}

/**
 * ensureReadWritePermission(handle) -> Promise<boolean>
 * True iff `handle` (a FileSystemFileHandle from pickOpenFile(), stashed as
 * state.fileHandle) already has, or can be granted, "readwrite" permission
 * -- showOpenFilePicker() only grants "read" up front, so an in-place Save
 * needs this re-request before its own createWritable() call. Same
 * query-then-request shape as deploy.mjs's ensurePermission() (kept
 * separate rather than shared: this one's fixed to "readwrite" on a FILE
 * handle, that one's parametrized over "read"/"readwrite" on a DIRECTORY
 * handle -- different enough call sites that sharing would need the same
 * two-line body passed back out anyway). Never throws: false for a missing
 * handle or one without the permission API at all.
 */
export async function ensureReadWritePermission(handle) {
  if (!handle || typeof handle.queryPermission !== "function") return false;
  const opts = { mode: "readwrite" };
  if ((await handle.queryPermission(opts)) === "granted") return true;
  if (typeof handle.requestPermission !== "function") return false;
  return (await handle.requestPermission(opts)) === "granted";
}

/**
 * writeToHandle(handle, text) -> Promise<void>
 * Save-in-place: `handle.createWritable()` truncates and rewrites the WHOLE
 * file with `text` (codec.mjs's serialize() output, byte-identical to
 * config.lua's own serializer) -- call ensureReadWritePermission(handle)
 * first (app.mjs does).
 */
export async function writeToHandle(handle, text) {
  const writable = await handle.createWritable();
  await writable.write(text);
  await writable.close();
}

/**
 * downloadBytes(filename, bytes, mime) -> void
 * Save's no-handle fallback and the Download-bundle button's own always-on
 * path: a Blob + a transient `<a download>` click, the standard
 * no-library browser download trick. Synchronous from the caller's point of
 * view (no permission prompt -- unlike a real FS Access write, a download
 * can't fail on user consent).
 */
export function downloadBytes(filename, bytes, mime) {
  const blob = new Blob([bytes], { type: mime || "application/octet-stream" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

/**
 * downloadText(filename, text) -> void
 * downloadBytes() for a UTF-8 text file -- Save's fallback path. (Deploy's
 * bundle download goes through zip.mjs's binary buildZip() output straight
 * to downloadBytes() instead -- see app.mjs.)
 */
export function downloadText(filename, text) {
  downloadBytes(filename, new TextEncoder().encode(text), "text/x-lua");
}
