// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: deploy plan -- pure logic (trustworthy
// deploy, 2026-08-05-droidix-deploy-trust). User-reported: deploys silently
// landed in wrong places/filenames -- a "one click, no review" Deploy button
// with no folder-normalization at all let a `scripts/droidix` folder picked
// as the TARGET (an easy mistake -- it's also exactly what's picked for the
// SOURCE) nest a `droidix/droidix/` bundle nobody ever looks at. This module
// owns every DECISION the new confirm-before-writing Deploy flow makes
// (what kind of folder was picked, where the bundle should actually land so
// nesting is structurally impossible, what the write plan/existing-file
// picture looks like, whether an existing cfg_*.lua's name conflicts with
// the current Model field) as plain functions of plain data -- no
// FileSystemDirectoryHandle/window/indexedDB access anywhere in this file,
// so it's node-testable exactly like editor.mjs/model.mjs/session.mjs (see
// tests/test_deployplan.mjs). lib/deploy.mjs's own browser-only adapters
// (which DO touch real handles -- listing a directory's immediate entries,
// walking into a `droidix` child) call these with the plain {name, kind}
// listings they read; app.mjs's own confirm-dialog glue calls these again
// to decide what to render, and never re-derives any of this logic itself.
//
// No window/document/browser APIs; loadable by both the page and node.
import { deriveModelFromFilename } from "./fileio.mjs";
import { relativeTime } from "./session.mjs";

// ---------------------------------------------------------------------
// Folder normalization (spec: "Nesting a droidix/droidix must be
// impossible")
// ---------------------------------------------------------------------

// The two files present in EVERY real scripts/droidix tree (main.lua is the
// widget entry point, commands.lua defines the command table) -- their
// joint presence, at the TOP LEVEL of whatever folder was picked, is the
// signal that folder already IS a droidix folder, not a parent that should
// get one nested inside it.
const DROIDIX_MARKER_FILES = ["main.lua", "commands.lua"];

/**
 * detectFolderKind(entries) -> "droidix-folder" | "scripts-folder" | "other"
 * `entries`: the IMMEDIATE children of a candidate deploy target, each
 * `{name, kind: "file"|"directory"}` (deploy.mjs's own listImmediateEntries()
 * -- a SHALLOW single-level listing, never a recursive walk; this decision
 * only ever needs to look at the top level of what was picked).
 *   - "droidix-folder": the picked folder itself already contains BOTH
 *     marker files -- it IS the droidix folder (most likely: the user
 *     picked `scripts/droidix` directly, exactly the mistake that used to
 *     nest a `droidix/droidix/` bundle). The caller must write DIRECTLY
 *     into it, no `droidix/` child appended.
 *   - "scripts-folder": no marker files at this level, but a `droidix`
 *     subdirectory already exists -- the picked folder looks like a
 *     `scripts/`-shaped parent that already has (or once had) a bundle
 *     written into it. Standard `<target>/droidix/` layout.
 *   - "other": neither -- an empty folder, or something unrelated. Still
 *     the standard `<target>/droidix/` layout (the ONLY other reasonable
 *     choice for a folder that doesn't already look like anything in
 *     particular), but the caller should say so explicitly (see
 *     folderKindNote() below) since it's the least-certain case.
 */
export function detectFolderKind(entries) {
  const list = Array.isArray(entries) ? entries : [];
  const fileNames = new Set(list.filter((e) => e && e.kind === "file").map((e) => e.name));
  if (DROIDIX_MARKER_FILES.every((f) => fileNames.has(f))) return "droidix-folder";
  const hasDroidixChild = list.some((e) => e && e.kind === "directory" && e.name === "droidix");
  if (hasDroidixChild) return "scripts-folder";
  return "other";
}

/**
 * basePrefixForFolderKind(kind) -> "" | "droidix"
 * The path prefix deploy.mjs's own buildBundleEntries(..., basePrefix) uses
 * for every written path: empty for "droidix-folder" (write directly into
 * the picked folder -- this is the ONE branch that makes a
 * `droidix/droidix/` nest structurally impossible, since there's no
 * `droidix/` segment prepended at all when the target already IS one),
 * `"droidix"` for every other case (the standard layout).
 */
export function basePrefixForFolderKind(kind) {
  return kind === "droidix-folder" ? "" : "droidix";
}

/**
 * folderKindNote(kind, targetName) -> string
 * The explanatory sentence the confirm dialog shows under the target
 * folder's own name -- spec: "say so in the dialog" (the droidix-folder
 * case) and "an explicit note" (the "other" case). Every branch names the
 * folder explicitly (never a bare "it" / "this folder") since the whole
 * point of the confirm dialog is to remove ambiguity about WHERE a write is
 * about to land.
 */
export function folderKindNote(kind, targetName) {
  const name = targetName || "(unnamed folder)";
  if (kind === "droidix-folder") {
    return `"${name}" already IS a droidix folder (it has main.lua + commands.lua) — writing directly into it, no droidix/ subfolder nested inside.`;
  }
  if (kind === "scripts-folder") {
    return `"${name}" already contains a droidix/ folder — writing into ${name}/droidix/, the standard layout.`;
  }
  return `"${name}" doesn't look like an existing droidix or scripts folder yet — using the standard ${name}/droidix/ layout.`;
}

/**
 * hasDroidixDirChild(entries) -> boolean
 * True iff `entries` (the same shallow {name, kind} listing shape
 * detectFolderKind() consumes) contains a DIRECTORY named `droidix`. Called
 * on the droidix-LEVEL folder's own listing (the picked folder itself for a
 * "droidix-folder" target, its `droidix/` child otherwise): a `droidix/`
 * directory sitting INSIDE a droidix folder is never a legitimate layout --
 * it's the leftover of the pre-normalization deploy bug that nested
 * `droidix/droidix/` bundles (field-observed 2026-08-05: a stale persisted
 * target handle pointed at one of these nests, and since the nest is ALSO
 * named "droidix" the confirm dialog's leaf-name label looked identical to
 * the real folder). The confirm dialog surfaces this loudly (see
 * nestedDroidixNote()); deploy.mjs's own manifest sanitization
 * independently guarantees a nest is never SHIPPED even when present.
 */
export function hasDroidixDirChild(entries) {
  const list = Array.isArray(entries) ? entries : [];
  return list.some((e) => e && e.kind === "directory" && e.name === "droidix");
}

/**
 * nestedDroidixNote(targetName) -> string
 * The warning line the confirm dialog shows when hasDroidixDirChild() fired
 * on the deploy's droidix-level folder. Explicit about all three things the
 * user needs: what was found, that this deploy won't touch it, and that
 * deleting it is the fix (ETHOS never loads it, so deletion is safe).
 */
export function nestedDroidixNote(targetName) {
  const name = targetName || "(unnamed folder)";
  return (
    `Warning: "${name}" contains a nested droidix/ folder — leftover from an old deploy bug. ` +
    `This deploy won't write into it, and ETHOS never loads it — delete that nested folder to avoid confusion.`
  );
}

/**
 * sourceUnusableNote(sourceName) -> string
 * The blocking warning the confirm dialog shows when the plan's
 * `sourceUnusable` flag is set (deploy.mjs's prepareDeployPlan(): the
 * sanitized source manifest is missing the droidix marker files, so a
 * deploy would ship an incomplete-or-empty script set). Names the folder,
 * says what's wrong, and points at the one control that fixes it.
 */
export function sourceUnusableNote(sourceName) {
  const name = sourceName || "(unnamed folder)";
  return (
    `Source folder "${name}" doesn't contain the Droidix scripts (no main.lua + commands.lua after ` +
    `skipping stray files) — there is nothing to deploy from it. Click "Change source…" and pick your ` +
    `repo's scripts/droidix folder.`
  );
}

// ---------------------------------------------------------------------
// Existing cfg_*.lua detection (spec: "any cfg_*.lua ALREADY in the
// target's droidix/ folder -- with a mismatch warning + one-click 'use
// that name'")
// ---------------------------------------------------------------------

// Byte-for-byte the SAME convention deploy.mjs's own buildBundleEntries()
// collision guard already uses (its own `cfgNameRe`) -- kept as a single
// literal here rather than exported/shared, since this module has no other
// reason to import from deploy.mjs (that would invert the pure-logic ->
// adapter dependency direction every other lib/*.mjs file in this app
// keeps one-way).
const CFG_NAME_RE = /^cfg_.*\.lua$/i;

/**
 * findExistingCfgFiles(entries) -> string[]
 * Every `cfg_*.lua` filename among `entries` (the immediate children of
 * whatever folder will actually receive `cfg_<model>.lua` -- the droidix-
 * level folder, AFTER normalization: the picked folder itself for a
 * "droidix-folder" target, its `droidix/` child for anything else), sorted.
 */
export function findExistingCfgFiles(entries) {
  const list = Array.isArray(entries) ? entries : [];
  return list
    .filter((e) => e && e.kind === "file" && CFG_NAME_RE.test(e.name))
    .map((e) => e.name)
    .sort();
}

/**
 * buildExistingCfgReport(existingCfgFilenames, currentCfgFilename) ->
 *   {names, mismatches}
 * `names`: every existing cfg_*.lua found there (findExistingCfgFiles()'s
 * own output, passed through unchanged) -- the confirm dialog lists ALL of
 * them, not just a mismatching one, per spec. `mismatches`: the subset that
 * ISN'T `currentCfgFilename` (fileio.mjs's cfgFilename(state.model)) -- any
 * non-empty `mismatches` is the "mismatch warning" spec calls for; the
 * dialog offers a one-click "use that name" per mismatching entry (each one
 * independently -- app.mjs's own modelNameForExistingCfg() below is what a
 * click on one of them actually applies).
 */
export function buildExistingCfgReport(existingCfgFilenames, currentCfgFilename) {
  const names = Array.isArray(existingCfgFilenames) ? existingCfgFilenames.slice() : [];
  const mismatches = names.filter((n) => n !== currentCfgFilename);
  return { names, mismatches };
}

/**
 * modelNameForExistingCfg(cfgFilename) -> string | null
 * The model name the confirm dialog's "use that name" link applies to the
 * Model field when clicked -- a thin, explicitly-named re-export of
 * fileio.mjs's own deriveModelFromFilename() (spec §6: "the deploy dialog's
 * 'use existing name' writes it back to the field" -- reusing the EXACT
 * same read-side rule Open's own model-name prefill already uses, rather
 * than a second hand-written `cfg_(.*)\.lua` regex that could drift from
 * it). `null` for a name that doesn't actually match the convention (should
 * never happen for a name findExistingCfgFiles() itself produced, but this
 * stays defensive rather than assuming that invariant forever holds).
 */
export function modelNameForExistingCfg(cfgFilename) {
  return deriveModelFromFilename(cfgFilename);
}

// ---------------------------------------------------------------------
// File plan text (spec: "the exact file plan")
// ---------------------------------------------------------------------

/**
 * buildFilePlan({basePrefix, fileCount, imageCount, cfgFilename}) ->
 *   {filesLine, cfgLine}
 * The two lines of "the exact file plan" spec §1 calls for:
 *   - `filesLine`: e.g. `"droidix/ — 42 files + 3 images"` (basePrefix
 *     `"droidix"`) or `"(this folder) — 42 files"` (basePrefix `""`, the
 *     droidix-folder case -- there's no droidix/ SEGMENT being written, so
 *     the line says so instead of a misleading empty-string label).
 *     `imageCount === 0` omits the "+ N images" clause entirely (spec's own
 *     example format, `"droidix/ — N files + M images"`, is for the common
 *     case; an image-less deploy shouldn't read as "+ 0 images").
 *   - `cfgLine`: the exact path the cfg entry will be written at, e.g.
 *     `"droidix/cfg_bdx_bin.lua"` or (droidix-folder case) `"cfg_bdx_bin.lua"`.
 * Singular/plural handled for both nouns (1 file, 2 files; 1 image, 2
 * images).
 */
export function buildFilePlan({ basePrefix, fileCount, imageCount, cfgFilename }) {
  const dirLabel = basePrefix ? `${basePrefix}/` : "(this folder)";
  const filesWord = fileCount === 1 ? "file" : "files";
  const imagesClause = imageCount > 0 ? ` + ${imageCount} image${imageCount === 1 ? "" : "s"}` : "";
  const filesLine = `${dirLabel} — ${fileCount} ${filesWord}${imagesClause}`;
  const cfgLine = basePrefix ? `${basePrefix}/${cfgFilename}` : cfgFilename;
  return { filesLine, cfgLine };
}

// ---------------------------------------------------------------------
// Target identity label (spec: "target folder identity ... walk parent
// names if the API allows, else show the leaf name + a 'picked <relative
// time>' note")
// ---------------------------------------------------------------------

/**
 * targetPathLabel(targetName, pickedAtMs, nowMs) -> string
 * The File System Access API's FileSystemDirectoryHandle deliberately
 * exposes NO way to walk up to a parent directory (no `.parent`, no
 * ancestor-listing method of any kind -- a handle only ever knows about
 * itself and its own descendants, by design, for the exact sandboxing
 * reason the API exists at all) -- so "walk parent names if the API
 * allows" always resolves to "it doesn't" in practice, and this always
 * falls to the "leaf name + picked <relative time>" half of spec's own
 * fallback description. `pickedAtMs` is `null` for a handle whose grant
 * predates this task's own pickedAt tracking (see deploy.mjs's own
 * unwrapStoredHandle() -- legacy stored handles have no timestamp) -- the
 * label degrades to the bare name rather than a nonsensical "picked an
 * unknown time" (relativeTime() itself already renders that phrase for a
 * genuinely-unknown timestamp, but a bare name reads better here than
 * repeating it inline every time).
 */
export function targetPathLabel(targetName, pickedAtMs, nowMs) {
  const name = targetName || "(unnamed folder)";
  if (!Number.isFinite(pickedAtMs)) return name;
  return `${name} (picked ${relativeTime(pickedAtMs, nowMs)})`;
}

/**
 * destinationKind(pathHint) -> "simulator" | "radio" | "unknown"
 * A best-effort read of WHAT the chosen folder is, from the only clue the
 * File System Access API gives us: the handle's own leaf name plus whatever
 * the picker told us about its parents. "persist" only ever appears in an
 * ETHOS simulator's storage path; a radio's SD card doesn't have it. Used
 * to label the confirm dialog in the user's terms ("the simulator") rather
 * than a bare folder name, and to decide whether the quit-the-Suite warning
 * is even relevant.
 */
export function destinationKind(pathHint) {
  const h = typeof pathHint === "string" ? pathHint.toLowerCase() : "";
  if (h.includes("persist") || h.includes("simulator") || h.includes("/.simulator")) return "simulator";
  if (h.includes("radio") || h.includes("sd") || h.includes("volumes")) return "radio";
  return "unknown";
}

/**
 * destinationLabel(kind, folderName) -> string
 * The one-line answer to "where is this going?" -- names the KIND first,
 * because that is what the user is deciding between, and the folder second
 * as the evidence.
 */
export function destinationLabel(kind, folderName) {
  const name = folderName || "(unnamed folder)";
  if (kind === "simulator") return `the simulator — ${name}`;
  if (kind === "radio") return `the radio — ${name}`;
  return name;
}
