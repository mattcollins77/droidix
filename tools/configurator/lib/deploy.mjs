// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: deploy + bundle manifest (Task 3,
// 2026-08-04-droidix-configurator; trustworthy deploy,
// 2026-08-05-droidix-deploy-trust). Two families of exports:
//
//  PURE / node-tested (tests/test_deploy_logic.mjs) -- touch only the
//  handle-shaped objects passed in as arguments (real
//  FileSystemDirectoryHandle/FileSystemFileHandle objects in the browser,
//  small fakes in the test): buildManifest, manifestFromFileList,
//  listImmediateEntries, buildBundleEntries, writeEntry, deployEntries,
//  verifyWrittenEntry, ensurePermission.
//
//  BROWSER-ONLY ADAPTERS (thin -- each one either calls a real File System
//  Access / IndexedDB API directly or just composes the pure functions
//  above; `window`/`indexedDB` don't exist under plain node, so
//  isFSAccessSupported is exercised via Playwright/manual only, see
//  tests/e2e-notes.md. getSourceHandle/getTargetHandle/peekStoredTarget/
//  prepareDeployPlan/writeDeployPlan -- the adapters with real
//  orchestration logic worth proving end-to-end -- ARE node-tested
//  (tests/test_deploy_logic.mjs) against small fake
//  `window.showDirectoryPicker`/`indexedDB` globals): isFSAccessSupported,
//  getSourceHandle, getTargetHandle, peekStoredTarget, prepareDeployPlan,
//  writeDeployPlan.
//
// Deploy NEVER deletes: every write below is create-if-missing
// (`{create: true}`) + overwrite-in-place (`createWritable()` truncates
// just that one file) -- a target directory's own pre-existing files that
// aren't in the entries list (most importantly another model's own
// `cfg_*.lua` sitting next to this one inside `droidix/`) are never
// touched, let alone removed. `removeEntry` is never called anywhere in
// this module. See tools/deploy-sim.sh's own `--exclude 'cfg_*.lua'` fix
// (this same task) for the equivalent guarantee on the shell-script deploy
// path.
//
// Trustworthy deploy (2026-08-05-droidix-deploy-trust) -- user-reported:
// deploys silently landed in wrong places/filenames. Deploy is now a
// two-phase flow, matching the real shape a "confirm before writing"
// UX needs (spec: "ALWAYS shown before writing"):
//   1. prepareDeployPlan() -- resolves source/target handles (prompting
//      only as needed, same one-click-reuse contract as before) and reads
//      enough about both (a full source manifest, a SHALLOW listing of the
//      target's own top level) to know exactly what a deploy WOULD do --
//      writes nothing.
//   2. writeDeployPlan() -- given a plan from step 1 (plus whatever the
//      user edited in the confirm dialog meanwhile, e.g. the Model field),
//      actually writes the bundle and reads the cfg entry BACK to verify
//      it landed correctly (spec §4).
// This replaces the old single-shot deployTo() (Task 3) entirely -- a
// single "pick handles, walk source, write" function no longer matches a
// UX that must show the user a plan and let them change the target or the
// model name BEFORE any byte is written. See app.mjs's own confirm-dialog
// glue (openDeployDialog()/confirmDeploy()) for the two call sites.
//
// No window/document/indexedDB access at module top level (this file is
// imported by node tests too) -- every browser API reference lives inside
// a function body, only reached when that function is actually called.
import { serialize } from "./codec.mjs";
import { cfgFilename, hasDirectoryPicker } from "./fileio.mjs";
import { openDatabase, idbGet as idbGetGeneric, idbSet as idbSetGeneric } from "./idb.mjs";
import { detectFolderKind, basePrefixForFolderKind, findExistingCfgFiles, hasDroidixDirChild } from "./deployplan.mjs";
import { diffManifest } from "./library.mjs";

const DB_NAME = "droidix-configurator";
const DB_VERSION = 1;
const STORE_NAME = "handles";
export const ROLE_SOURCE = "source";
export const ROLE_TARGET = "target";

// ---------------------------------------------------------------------
// Pure: manifest building (source-tree walk)
// ---------------------------------------------------------------------

/**
 * buildManifest(dirHandle, basePath = "") -> Promise<[{path, bytes}]>
 * Recursively walks `dirHandle` (anything shaped like a
 * FileSystemDirectoryHandle -- an async `entries()` yielding `[name,
 * handle]` pairs, each handle carrying `.kind` ("file"|"directory") and,
 * for files, an async `getFile()` -> `{arrayBuffer()}`) and returns a flat,
 * PATH-SORTED list of every file under it, `path` relative to `dirHandle`
 * itself (forward-slash joined, no leading slash). Sorted so the result --
 * and therefore anything built from it (a zip, a deploy's own progress
 * count) -- is deterministic regardless of directory iteration order.
 */
export async function buildManifest(dirHandle, basePath = "") {
  const out = [];
  for await (const [name, handle] of dirHandle.entries()) {
    const p = basePath ? basePath + "/" + name : name;
    if (handle.kind === "directory") {
      out.push(...(await buildManifest(handle, p)));
    } else {
      const file = await handle.getFile();
      out.push({ path: p, bytes: new Uint8Array(await file.arrayBuffer()) });
    }
  }
  out.sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  return out;
}

/**
 * manifestFromFileList(files) -> Promise<[{path, bytes}]>
 * The equivalent of buildManifest() for the `<input type=file
 * webkitdirectory>` fallback (any browser without showDirectoryPicker --
 * see fileio.mjs's hasDirectoryPicker() / this file's isFSAccessSupported):
 * `files` is anything array-like of File-shaped objects
 * (`.webkitRelativePath` or `.name`, async `.arrayBuffer()`). Each file's
 * relative path has its OWN leading folder segment stripped -- the user
 * selects the `droidix` folder itself, so its `webkitRelativePath` starts
 * with `droidix/...`; stripping that first segment lines the result up
 * with buildManifest()'s own dirHandle-relative paths (both produce
 * `"main.lua"`, never one producing `"droidix/main.lua"`). A flat,
 * single-segment name (no `/` at all -- only possible if a single loose
 * file was selected rather than a folder) is kept as-is. Sorted, same as
 * buildManifest().
 */
export async function manifestFromFileList(files) {
  const out = [];
  for (const f of files) {
    const rel = f.webkitRelativePath || f.name;
    const parts = rel.split("/");
    const path = parts.length > 1 ? parts.slice(1).join("/") : parts[0];
    out.push({ path, bytes: new Uint8Array(await f.arrayBuffer()) });
  }
  out.sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  return out;
}

/**
 * listImmediateEntries(dirHandle) -> Promise<[{name, kind}]>
 * A SHALLOW (single-level, never recursive) listing of `dirHandle`'s own
 * immediate children -- `kind` is `"file"` or `"directory"`, same vocabulary
 * buildManifest() already reads off each handle's own `.kind`. This is the
 * read side of folder normalization (trustworthy deploy,
 * 2026-08-05-droidix-deploy-trust): deployplan.mjs's own detectFolderKind()/
 * findExistingCfgFiles() both consume exactly this shape, so this function's
 * only job is turning a handle into that plain array -- no decision logic
 * of its own. Reuses the same handle-shaped `entries()` async iterator
 * buildManifest() already assumes, so the SAME fakeDir() test double this
 * suite already has covers this function too, no new fake needed.
 */
export async function listImmediateEntries(dirHandle) {
  const out = [];
  for await (const [name, handle] of dirHandle.entries()) {
    out.push({ name, kind: handle.kind });
  }
  return out;
}

/**
 * sanitizeManifest(manifest) -> {clean, dropped}
 * Field-observed 2026-08-05: a source folder polluted by the OLD
 * pre-normalization deploy bug (a `droidix/droidix/...` nest inside it, or
 * a target tree mistakenly granted as the SOURCE, complete with its
 * runtime-written `cfg_*.lua` files) fed buildManifest() paths that a
 * deploy then faithfully re-shipped -- re-depositing the nest one level
 * deeper on every deploy and shipping stale configs past the top-level-only
 * cfg guard in buildBundleEntries(). This strips both classes out of a
 * manifest wholesale: any entry with a `droidix` PATH SEGMENT at any depth
 * (a real scripts/droidix tree has no legitimate `droidix/` subfolder --
 * its only subdirectories are ui/, icons/, images/), and any entry whose
 * BASENAME matches `cfg_*.lua` at any depth (runtime/deploy output, never
 * source). `dropped` lists the removed paths so the confirm dialog can say
 * exactly what was skipped instead of silently shrinking the file count.
 * Pure; call it once at plan time (prepareDeployPlan()) so the dialog's
 * count and the write use the SAME cleaned list.
 */
export function sanitizeManifest(manifest) {
  const cfgBaseRe = /^cfg_.*\.lua$/i;
  const clean = [];
  const dropped = [];
  for (const f of manifest) {
    const segments = f.path.split("/");
    const isNested = segments.includes("droidix");
    const isCfg = cfgBaseRe.test(segments[segments.length - 1]);
    if (isNested || isCfg) dropped.push(f.path);
    else clean.push(f);
  }
  return { clean, dropped };
}

/**
 * buildBundleEntries(manifest, model, cfg, trivia?, images?) -> [{path, bytes}]
 * The single list both the Deploy button and the Download-bundle button
 * write out, built from `manifest` (buildManifest()/manifestFromFileList()'s
 * own scripts/droidix-relative paths) plus the current in-memory config:
 * every manifest entry's path gets a `droidix/` prefix (so writing it
 * relative to a target's `scripts/` directory lands at
 * `<target>/droidix/...`, and zipping it produces a `droidix/` top-level
 * folder ready to drop into any `scripts/` directory -- spec §4's bundle
 * shape), plus one more synthetic entry, `droidix/cfg_<model>.lua` (model
 * name sanitized by fileio.mjs's cfgFilename -- the same rule main.lua's
 * own `<modelkey>` fallback uses), serialized from `cfg` via codec.mjs's
 * serialize() (byte-identical to what config.lua itself would write;
 * `trivia` preserves a round-tripped file's leading header comment if it
 * had one -- see codec.mjs's own header comment on trivia). Pure: no
 * network/DOM/handle access, just array/string building.
 *
 * Task 3 review finding (deferred to this task): `manifest` is a live read
 * of whatever the granted source directory actually contains right now --
 * nothing stops it from already holding a top-level `cfg_*.lua` (a stray
 * leftover from manually copying a deployed bundle back into the dev tree,
 * an unusual repo layout, etc.), which would otherwise land in `entries` at
 * a path that could collide with the synthetic entry below (once the
 * model name happens to sanitize to a match) or just sit there
 * unrelated-but-confusingly-named either way. So: any manifest entry whose
 * OWN top-level name matches the `cfg_*.lua` convention is dropped before
 * the synthetic entry is appended -- this function's whole job is writing
 * out the CURRENT in-memory, edited config, which must always be the one
 * and only `cfg_*.lua` this bundle ships; a stale one from the source side
 * is never something this tool has any business shipping verbatim. (No
 * corresponding case exists for buildManifest()'s real caller: the actual
 * `scripts/droidix/` tree this repo ships never contains a `cfg_*.lua` --
 * see tools/deploy-sim.sh's own `--exclude 'cfg_*.lua'` -- so this guard
 * only ever fires on an unusual source directory; see test_deploy_logic.mjs
 * for the collision it protects against.)
 *
 * Addendum 3 (custom image buttons, protocol v2, Task 3): `images` --
 * optional, an iterable of `{filename, bytes}` (or any Map-like with the
 * same shape via `.entries()`/array form -- app.mjs passes the in-memory
 * image store, images.mjs's own referencedImageFilenames() decides which
 * ones actually matter) -- each becomes a synthetic
 * `droidix/images/<filename>` entry, same "always wins" precedent as the
 * cfg_*.lua collision guard just above: an uploaded/edited image THIS
 * session is definitionally more current than whatever the granted source
 * directory's own `images/` subfolder happens to contain on disk (a
 * previous deploy's own output, most likely), so any manifest entry at the
 * SAME `images/<filename>` path is dropped in favor of the in-memory one,
 * never written twice or shadowed. Omitted/empty `images`: behaves exactly
 * as before this addendum (backward compatible -- every pre-existing
 * caller/test with a 3- or 4-arg call keeps working unchanged).
 *
 * Trustworthy deploy (2026-08-05-droidix-deploy-trust): `basePrefix`,
 * defaulted to `"droidix"` (byte-identical to every pre-existing call site's
 * own hardcoded prefix, so Download bundle and every existing test are
 * unaffected) -- pass `""` (deployplan.mjs's own basePrefixForFolderKind()
 * for a "droidix-folder" target) to write every entry WITHOUT a leading
 * `droidix/` segment at all, i.e. directly into whatever handle the caller
 * writes `entries` into. This is the one behavioral change that makes a
 * `droidix/droidix/` nest structurally impossible: a target that already
 * IS a droidix folder (deployplan.mjs's own detectFolderKind()) gets its
 * bundle written straight into it, never wrapped in one more `droidix/`
 * layer.
 */
export function buildBundleEntries(manifest, model, cfg, trivia, images, basePrefix = "droidix") {
  const enc = new TextEncoder();
  const imageList = images ? Array.from(images, (v) => (Array.isArray(v) ? { filename: v[0], bytes: v[1] } : v)) : [];
  const imagePaths = new Set(imageList.map((im) => "images/" + im.filename));
  const prefix = basePrefix ? basePrefix + "/" : "";
  // sanitizeManifest() here too (not only at plan time): this function is
  // also the Download-bundle path's entry builder, and defense in depth
  // costs nothing -- its cfg-basename rule subsumes the original top-level
  // `cfg_*.lua` collision guard this filter used to apply directly.
  const entries = sanitizeManifest(manifest)
    .clean.filter((f) => !imagePaths.has(f.path))
    .map((f) => ({ path: prefix + f.path, bytes: f.bytes }));
  for (const im of imageList) {
    entries.push({ path: prefix + "images/" + im.filename, bytes: im.bytes });
  }
  entries.push({
    path: prefix + cfgFilename(model),
    bytes: enc.encode(serialize(cfg, trivia)),
  });
  return entries;
}

// ---------------------------------------------------------------------
// Pure: writing entries into a target directory (never deletes)
// ---------------------------------------------------------------------

/**
 * writeEntry(rootHandle, entry) -> Promise<void>
 * Writes one `{path, bytes}` entry (a buildBundleEntries() path, e.g.
 * `"droidix/ui/pages.lua"`) into `rootHandle` (a
 * FileSystemDirectoryHandle-shaped object, real or faked -- see this
 * file's header comment): walks/creates every intermediate directory
 * segment (`getDirectoryHandle(seg, {create:true})`), then creates-or-
 * overwrites the leaf file (`getFileHandle(name, {create:true})` +
 * `createWritable()`/`write()`/`close()`, which TRUNCATES just that one
 * file's own prior content -- never touches a sibling).
 */
export async function writeEntry(rootHandle, entry) {
  const segments = entry.path.split("/");
  const fileName = segments.pop();
  let dir = rootHandle;
  for (const seg of segments) {
    dir = await dir.getDirectoryHandle(seg, { create: true });
  }
  const fileHandle = await dir.getFileHandle(fileName, { create: true });
  const writable = await fileHandle.createWritable();
  await writable.write(entry.bytes);
  await writable.close();
}

/**
 * deployEntries(rootHandle, entries, onProgress?) -> Promise<{written}>
 * Writes every entry via writeEntry(), in order, calling
 * `onProgress(doneCount, totalCount, entry.path)` after each one (the
 * "per-file count" progress UI the brief calls for -- app.mjs's own
 * onProgress just updates a status string). Sequential, not
 * Promise.all-parallel, on purpose: predictable progress counting and no
 * risk of two entries racing to create the same intermediate directory.
 */
export async function deployEntries(rootHandle, entries, onProgress) {
  let done = 0;
  for (const entry of entries) {
    await writeEntry(rootHandle, entry);
    done++;
    if (onProgress) onProgress(done, entries.length, entry.path);
  }
  return { written: done };
}

function bytesEqual(a, b) {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

/**
 * verifyWrittenEntry(rootHandle, entry) -> Promise<boolean>
 * Trustworthy deploy (spec §4): re-reads `entry.path` back out of
 * `rootHandle` (the SAME handle just written into -- via writeEntry()'s own
 * segment-walking convention, but WITHOUT `{create: true}`, since a
 * verification read of a file that was just written must fail loudly if
 * that file somehow isn't actually there, never silently create an empty
 * one) and byte-compares the result against `entry.bytes`. True iff every
 * byte matches; false on a length mismatch, a content mismatch, OR the file
 * genuinely not being readable back at all (a thrown
 * getDirectoryHandle/getFileHandle/getFile -- e.g. it was deleted by
 * something else in the instant between write and verify -- is caught and
 * treated as "not verified", not re-thrown, so the caller's own single
 * "verification failed" error message stays the one place this failure
 * mode is reported, see writeDeployPlan() below).
 */
/**
 * readEntryBytes(rootHandle, path) -> Promise<Uint8Array|null>
 * The bytes currently at `path` under `rootHandle`, or null if it isn't
 * there / can't be read. Same segment walk as writeEntry/verifyWrittenEntry
 * but WITHOUT {create:true} -- this is the read side of the source-vs-target
 * diff (library.mjs's diffManifest), and a missing file is an ordinary
 * answer ("not deployed yet"), never an error.
 */
export async function readEntryBytes(rootHandle, path) {
  try {
    const segments = path.split("/");
    const fileName = segments.pop();
    let dir = rootHandle;
    for (const seg of segments) dir = await dir.getDirectoryHandle(seg);
    const fileHandle = await dir.getFileHandle(fileName);
    const file = await fileHandle.getFile();
    return new Uint8Array(await file.arrayBuffer());
  } catch {
    return null;
  }
}

export async function verifyWrittenEntry(rootHandle, entry) {
  try {
    const segments = entry.path.split("/");
    const fileName = segments.pop();
    let dir = rootHandle;
    for (const seg of segments) {
      dir = await dir.getDirectoryHandle(seg);
    }
    const fileHandle = await dir.getFileHandle(fileName);
    const file = await fileHandle.getFile();
    const readBack = new Uint8Array(await file.arrayBuffer());
    return bytesEqual(readBack, entry.bytes);
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------
// Pure: permission re-request flow
// ---------------------------------------------------------------------

/**
 * ensurePermission(handle, mode) -> Promise<boolean>
 * True iff `handle` (real or faked -- anything with async
 * `queryPermission`/`requestPermission({mode})` methods, the
 * FileSystemHandle permission API shape) already has, or can be granted,
 * `mode` ("read" or "readwrite") access: checks queryPermission() first
 * (silent, no prompt -- the "already granted" case, the one-click-reuse
 * path for a handle persisted from a prior session) and only falls through
 * to requestPermission() (which MAY prompt the user) if that first check
 * isn't already "granted". Never throws: false if `handle` is missing or
 * doesn't carry the permission API at all.
 */
export async function ensurePermission(handle, mode) {
  if (!handle || typeof handle.queryPermission !== "function") return false;
  const opts = { mode };
  if ((await handle.queryPermission(opts)) === "granted") return true;
  if (typeof handle.requestPermission !== "function") return false;
  return (await handle.requestPermission(opts)) === "granted";
}

// ---------------------------------------------------------------------
// Browser-only adapters
// ---------------------------------------------------------------------

/**
 * isFSAccessSupported() -> boolean
 * Deploy has no writable-directory fallback at all (unlike Open/Save, which
 * degrade to a file input/download) -- this gates whether the Deploy button
 * is even enabled (app.mjs); when false, the UI points the user at Download
 * bundle instead (spec: "FS Access unavailable -> Save/Deploy show
 * download/zip paths automatically").
 */
export function isFSAccessSupported() {
  return hasDirectoryPicker();
}

// IndexedDB access itself is a thin wrapper around lib/idb.mjs's generic
// helpers (session persistence, 2026-08-05-droidix-session-persist --
// extracted from this file's own original openDb/idbGet/idbSet so a second
// caller, that task's own uploaded-image blob store, doesn't have to
// hand-copy this exact request/transaction event-callback pattern a second
// time; see lib/idb.mjs's own header comment). Same DB_NAME/STORE_NAME/
// DB_VERSION, same create-store-if-missing upgrade step as before.
function openDb() {
  return openDatabase(DB_NAME, DB_VERSION, (db) => {
    if (!db.objectStoreNames.contains(STORE_NAME)) db.createObjectStore(STORE_NAME);
  });
}

// Trustworthy deploy (2026-08-05-droidix-deploy-trust), spec §1's own
// "picked <relative time>" fallback (see deployplan.mjs's own
// targetPathLabel() -- the File System Access API exposes no way to walk a
// handle UP to its parent, so a "picked N minutes ago" note is the only
// identity signal beyond the bare leaf name this app can ever show):
// getSourceHandle/getTargetHandle now persist `{handle, pickedAt}` instead
// of a bare handle, `pickedAt` a `Date.now()` ms timestamp stamped at the
// moment a picker grant actually happens (a REUSED handle, via
// ensurePermission(), never re-stamps it -- `pickedAt` means "when was this
// folder actually chosen", not "when was it last used"). idbGetHandle()
// unwraps EITHER shape transparently: a real user's already-persisted
// IndexedDB entry from before this change is a bare handle object (no
// `.handle` property of its own, but IS itself a directory-handle-shaped
// object -- `.kind === "directory"`) -- that legacy shape is read back with
// `pickedAt: null` (deployplan.mjs's own targetPathLabel() degrades
// gracefully to the bare name for a null pickedAt), never mistaken for
// data loss or a corrupt entry.
function unwrapStoredHandle(stored) {
  if (!stored) return { handle: null, pickedAt: null };
  if (stored.handle) {
    return { handle: stored.handle, pickedAt: Number.isFinite(stored.pickedAt) ? stored.pickedAt : null };
  }
  return { handle: stored, pickedAt: null }; // legacy bare-handle shape, pre-dating pickedAt tracking
}

async function idbGetHandle(key) {
  const db = await openDb();
  const stored = await idbGetGeneric(db, STORE_NAME, key);
  return unwrapStoredHandle(stored);
}

async function idbSetHandle(key, handle, pickedAt) {
  const db = await openDb();
  await idbSetGeneric(db, STORE_NAME, key, { handle, pickedAt });
}

/**
 * getSourceHandle({forcePick}) -> Promise<FileSystemDirectoryHandle>
 * The granted `scripts/droidix` directory (read access): reuses the handle
 * persisted in IndexedDB from a prior grant (role "source") if it still has
 * -- or can silently/promptedly re-acquire, via ensurePermission() -- read
 * permission; otherwise (first ever use, `forcePick`, or a lost/denied
 * permission) prompts `showDirectoryPicker()` and persists the result for
 * next time. This is the one-click-after-first-grant path spec §4 calls
 * for.
 */
export async function getSourceHandle({ forcePick = false } = {}) {
  if (!forcePick) {
    const { handle: stored } = await idbGetHandle(ROLE_SOURCE);
    if (stored && (await ensurePermission(stored, "read"))) return stored;
  }
  const handle = await window.showDirectoryPicker({ id: "droidix-source", mode: "read" });
  await idbSetHandle(ROLE_SOURCE, handle, Date.now());
  return handle;
}

/**
 * getTargetHandle({forcePick}) -> Promise<FileSystemDirectoryHandle>
 * Same reuse-then-prompt pattern as getSourceHandle(), role "target",
 * "readwrite" permission -- this is the single remembered deploy target;
 * `forcePick: true` (app.mjs's "Change folder…" control) always SKIPS the
 * stored-handle branch entirely (never even reads it) and re-prompts via
 * `showDirectoryPicker()`, whose own resolved handle then unconditionally
 * overwrites the persisted one via idbSetHandle() below -- there is no
 * path through this function where `forcePick: true` can return a handle
 * that was never freshly picked. (Root-cause note, trustworthy deploy,
 * 2026-08-05-droidix-deploy-trust: a user-reported "the persisted target
 * handle survived a re-pick" traced to this function's read/write seam
 * being correct all along -- proven by this task's own dedicated storage-
 * seam test in test_deploy_logic.mjs -- the actual bug was a UI-layer race
 * in app.mjs's boot-time "target: <name>" label prefill, which could
 * resolve AFTER a fresh re-pick and stomp the label back to the stale name
 * even though the underlying stored handle WAS already correct; see
 * app.mjs's own targetLabelEpoch for the fix. Folder normalization,
 * deployplan.mjs's own detectFolderKind()/basePrefixForFolderKind(), fixes
 * the OTHER half of that report -- a `scripts/droidix` folder picked as the
 * TARGET no longer nests `droidix/droidix/`, regardless of which handle
 * ends up stored.)
 */
export async function getTargetHandle({ forcePick = false } = {}) {
  if (!forcePick) {
    const { handle: stored } = await idbGetHandle(ROLE_TARGET);
    if (stored && (await ensurePermission(stored, "readwrite"))) return stored;
  }
  const handle = await window.showDirectoryPicker({ id: "droidix-target", mode: "readwrite" });
  await idbSetHandle(ROLE_TARGET, handle, Date.now());
  return handle;
}

/**
 * peekStoredTarget() -> Promise<{name, pickedAt} | null>
 * The persisted target handle's own `.name` and `pickedAt` timestamp,
 * WITHOUT touching permissions (no prompt, ever) -- app.mjs uses this at
 * boot to prefill the "target: <name>" label with whatever was last used,
 * and the confirm dialog's own targetPathLabel() uses `pickedAt` for its
 * "picked <relative time>" note. Best-effort: `null` on any failure (e.g.
 * IndexedDB unavailable/blocked) or when nothing's stored yet, never
 * throws.
 */
export async function peekStoredTarget() {
  try {
    const { handle: stored, pickedAt } = await idbGetHandle(ROLE_TARGET);
    return stored ? { name: stored.name, pickedAt } : null;
  } catch {
    return null;
  }
}

/**
 * prepareDeployPlan({forcePickTarget}) -> Promise<{sourceHandle,
 *   targetHandle, targetPickedAt, manifest, folderKind, existingCfgNames}>
 * Trustworthy deploy (2026-08-05-droidix-deploy-trust) phase 1 -- see this
 * file's own header comment for the two-phase rationale. Resolves the
 * source handle (prompts only if never granted/lost), resolves the target
 * handle (prompts only on first use or `forcePickTarget` -- this is where
 * app.mjs's "Deploy…"/"Change folder…" controls actually differ), walks
 * the FULL source tree into a manifest (buildManifest() -- reused verbatim
 * by writeDeployPlan() below, so the confirm dialog's own file count is
 * GUARANTEED to match what actually gets written, not a separate re-count
 * that could drift from it between preview and confirm), and reads a
 * SHALLOW listing of the target's own top level to run deployplan.mjs's
 * own detectFolderKind() against it. When the detected kind isn't already
 * "droidix-folder" (i.e. the bundle will land under a `droidix/` child, not
 * directly in the picked folder), also peeks into that child -- if it
 * already exists -- for any existing `cfg_*.lua` (deployplan.mjs's own
 * findExistingCfgFiles()); a droidix-folder target's OWN top level was
 * already listed, no second read needed. Writes NOTHING -- this is purely
 * the "what would happen" read side; see writeDeployPlan() for the actual
 * write + verify.
 */
export async function prepareDeployPlan({ forcePickTarget = false, forcePickSource = false } = {}) {
  // Source-side normalization (field fix #2, 2026-08-05): the granted
  // SOURCE can be a `scripts`-shaped parent rather than scripts/droidix
  // itself (field-observed: a stored source handle at the scripts level put
  // EVERY manifest path under `droidix/...`, which sanitizeManifest() then
  // -- correctly refusing to ship nested droidix paths -- dropped
  // wholesale, leaving a "0 files" deploy). Exactly like the target side's
  // detectFolderKind() normalization: when the picked folder isn't itself a
  // droidix folder but has a `droidix/` child that IS one, descend into
  // that child and read the manifest from there.
  let sourceHandle = await getSourceHandle({ forcePick: forcePickSource });
  let sourceEntries;
  try {
    sourceEntries = await listImmediateEntries(sourceHandle);
  } catch (e) {
    // Same dead-stored-handle recovery as the target side below.
    if (e && (e.name === "NotFoundError" || e.name === "InvalidStateError")) {
      sourceHandle = await getSourceHandle({ forcePick: true });
      sourceEntries = await listImmediateEntries(sourceHandle);
    } else {
      throw e;
    }
  }
  let sourceName = sourceHandle.name;
  if (detectFolderKind(sourceEntries) !== "droidix-folder" && hasDroidixDirChild(sourceEntries)) {
    const child = await sourceHandle.getDirectoryHandle("droidix");
    if (detectFolderKind(await listImmediateEntries(child)) === "droidix-folder") {
      sourceName = `${sourceHandle.name}/droidix`;
      sourceHandle = child;
    }
  }

  // A persisted target handle can hold a still-"granted" permission to a
  // folder that no longer exists on disk (deleted/renamed since it was
  // picked -- e.g. cleaning up exactly the kind of stale droidix/droidix
  // nest a stored handle once pointed at). ensurePermission() can't see
  // that; the first actual READ is where it surfaces, as a NotFoundError
  // (or InvalidStateError on some platforms). Recover by re-prompting the
  // picker once -- the same flow a first-ever deploy takes -- instead of
  // failing the whole plan with an error the user can't act on.
  let targetHandle = await getTargetHandle({ forcePick: forcePickTarget });
  let targetEntries;
  try {
    targetEntries = await listImmediateEntries(targetHandle);
  } catch (e) {
    if (e && (e.name === "NotFoundError" || e.name === "InvalidStateError")) {
      targetHandle = await getTargetHandle({ forcePick: true });
      targetEntries = await listImmediateEntries(targetHandle);
    } else {
      throw e;
    }
  }
  const stored = await peekStoredTarget();
  const targetPickedAt = stored && stored.name === targetHandle.name ? stored.pickedAt : null;

  // Sanitize ONCE here so the confirm dialog's file count, its "skipped"
  // note, and the eventual write (writeDeployPlan() -> buildBundleEntries(),
  // which re-runs the same pure filter as defense in depth) all describe
  // the same cleaned list.
  const { clean: manifest, dropped: droppedSourcePaths } = sanitizeManifest(await buildManifest(sourceHandle));
  // A usable source must, after sanitization, still hold both droidix
  // marker files at its own top level (deployplan.mjs's
  // DROIDIX_MARKER_FILES convention -- same signal detectFolderKind()
  // trusts). Anything else means a deploy would ship an incomplete-or-empty
  // script set: the plan carries the flag so the confirm dialog can warn
  // and BLOCK the Deploy button (see app.mjs), pointing the user at
  // "Change source…" instead of silently writing a broken bundle.
  const manifestTopFiles = new Set(manifest.map((f) => f.path));
  const sourceUnusable = !(manifestTopFiles.has("main.lua") && manifestTopFiles.has("commands.lua"));
  const folderKind = detectFolderKind(targetEntries);

  let existingCfgNames;
  let droidixLevelEntries = null; // the listing of whatever folder will actually receive the bundle
  if (folderKind === "droidix-folder") {
    droidixLevelEntries = targetEntries;
    existingCfgNames = findExistingCfgFiles(targetEntries);
  } else {
    const droidixChild = targetEntries.find((e) => e.kind === "directory" && e.name === "droidix");
    if (droidixChild) {
      const droidixHandle = await targetHandle.getDirectoryHandle("droidix");
      droidixLevelEntries = await listImmediateEntries(droidixHandle);
      existingCfgNames = findExistingCfgFiles(droidixLevelEntries);
    } else {
      existingCfgNames = [];
    }
  }
  // A droidix/ directory INSIDE the droidix-level folder is never
  // legitimate -- it's the old deploy bug's leftover nest (see
  // deployplan.mjs's hasDroidixDirChild()). Flagged on the plan so the
  // confirm dialog warns loudly; the sanitized manifest above already
  // guarantees this deploy won't ADD to it.
  const nestedDroidix = droidixLevelEntries ? hasDroidixDirChild(droidixLevelEntries) : false;

  // What actually differs (2026-08-05, full-code deploy): read back every
  // manifest path the target already holds and byte-compare, so the dialog
  // can say "7 of 42 changed" -- and so "skip the program files" is only
  // ever offered when genuinely NOTHING differs. Best-effort: a target we
  // can't read yields `scriptDiff: null`, which the UI renders as a plain
  // file count rather than a fabricated number.
  let scriptDiff = null;
  try {
    let droidixHandle = targetHandle;
    if (basePrefixForFolderKind(folderKind) !== "") {
      try {
        droidixHandle = await targetHandle.getDirectoryHandle("droidix");
      } catch {
        // No droidix folder yet: nothing is deployed, so every file is new.
        // That's a KNOWN answer, not an unknown one -- saying "couldn't
        // compare" here would be needlessly vague on the commonest case of
        // all, a first deploy.
        droidixHandle = null;
      }
    }
    if (droidixHandle === null) {
      scriptDiff = diffManifest(manifest, new Map());
    } else {
      const existing = new Map();
      for (const f of manifest) {
        const bytes = await readEntryBytes(droidixHandle, f.path);
        if (bytes) existing.set(f.path, bytes);
      }
      scriptDiff = diffManifest(manifest, existing);
    }
  } catch {
    scriptDiff = null; // genuinely unreadable -- the UI says so rather than guessing
  }

  return { sourceHandle, sourceName, sourceUnusable, targetHandle, targetPickedAt, manifest, folderKind, existingCfgNames, droppedSourcePaths, nestedDroidix, scriptDiff };
}

/**
 * writeDeployPlan(plan, model, cfg, trivia, images, onProgress) ->
 *   Promise<{targetName, written, verified, cfgPath}>
 * Trustworthy deploy (2026-08-05-droidix-deploy-trust) phase 2 -- the
 * ACTUAL write, called only after app.mjs's confirm dialog has shown the
 * user `plan` (from prepareDeployPlan() above) and they clicked "Deploy".
 * `plan.folderKind` decides the base prefix (deployplan.mjs's own
 * basePrefixForFolderKind() -- empty for a target that already IS a
 * droidix folder, `"droidix"` otherwise), so this is the ONE place that
 * decision actually turns into different bytes written at different paths.
 * `model`/`cfg`/`trivia`/`images` are read fresh here (not cached on
 * `plan`) since the user may have used the confirm dialog's own "use that
 * name" link to change the Model field after prepareDeployPlan() already
 * ran -- the WRITE must reflect whatever's true at click time.
 *
 * Verified writes (spec §4): after every entry is written
 * (deployEntries()), the cfg entry specifically (buildBundleEntries()'s own
 * convention: always the LAST entry in its returned array) is read back via
 * verifyWrittenEntry() and byte-compared against what was sent. A mismatch
 * throws (rather than returning a "succeeded" result the caller would have
 * to remember to double-check) -- app.mjs's own confirmDeploy() catch
 * branch is the ONE place a deploy failure of any kind is reported, so
 * verification failing here reads through that exact same path, with a
 * message that names the target folder and what to check (disk space,
 * permissions) rather than a bare "verification failed".
 */
export async function writeDeployPlan(plan, model, cfg, trivia, images, onProgress, options) {
  const opts = options || {};
  const basePrefix = basePrefixForFolderKind(plan.folderKind);
  const prefix = basePrefix ? basePrefix + "/" : "";

  // Program files (2026-08-05, full-code deploy): skippable when the plan's
  // own byte-diff proved the target already holds every one of them. The
  // caller decides -- this function never guesses -- and `skipScripts` with
  // a non-zero diff is refused outright rather than quietly writing nothing,
  // because "skip" must only ever mean "identical", never "don't bother".
  const skipScripts = !!opts.skipScripts;
  if (skipScripts && plan.scriptDiff && plan.scriptDiff.changed > 0) {
    throw new Error(
      `refusing to skip the program files: ${plan.scriptDiff.changed} of ${plan.manifest.length} differ from this source`
    );
  }

  // Config writes: either the multi-model list the library selected, or the
  // single in-editor config (unchanged behaviour when no list is passed).
  const cfgWrites = Array.isArray(opts.cfgEntries) && opts.cfgEntries.length > 0
    ? opts.cfgEntries.map((e) => ({ path: prefix + e.path, bytes: e.bytes, filename: e.filename }))
    : null;

  let entries;
  if (cfgWrites) {
    const scripts = skipScripts
      ? []
      : buildBundleEntries(plan.manifest, model, cfg, trivia, images, basePrefix)
          // buildBundleEntries always appends the in-editor cfg last; with an
          // explicit list that entry would be a duplicate under a name the
          // user didn't select, so drop it and use the list verbatim.
          .slice(0, -1);
    entries = scripts.concat(cfgWrites);
  } else {
    entries = buildBundleEntries(plan.manifest, model, cfg, trivia, images, basePrefix);
    if (skipScripts) entries = [entries[entries.length - 1]];
  }

  const { written } = await deployEntries(plan.targetHandle, entries, onProgress);

  // Verify EVERY config written (not just the last one): a multi-model
  // deploy that silently half-landed would be the worst possible failure --
  // the user would believe all their models are on the radio.
  const cfgEntries = cfgWrites || [entries[entries.length - 1]];
  const verifiedPaths = [];
  for (const e of cfgEntries) {
    const ok = await verifyWrittenEntry(plan.targetHandle, e);
    if (!ok) {
      throw new Error(
        `deployed ${written} file(s), but verification failed: the written ${e.path} doesn't match what was sent -- ` +
          `check available disk space and write permissions on "${plan.targetHandle.name}", then try again`
      );
    }
    verifiedPaths.push(e.path);
  }

  return {
    targetName: plan.targetHandle.name,
    written,
    verified: true,
    cfgPath: verifiedPaths[verifiedPaths.length - 1],
    cfgPaths: verifiedPaths,
    scriptsWritten: skipScripts ? 0 : entries.length - cfgEntries.length,
  };
}
