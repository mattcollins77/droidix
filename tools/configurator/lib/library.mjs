// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: the model library (2026-08-05).
//
// Until now the configurator held exactly ONE config at a time: whatever was
// last opened or edited. Deploying to a radio that flies several models meant
// opening each cfg file in turn and deploying each one separately -- easy to
// forget one, easy to deploy the wrong one, and nothing on screen ever showed
// which models existed.
//
// This module is the local, persistent list of models the user has set up.
// Every entry is a complete config plus the metadata the UI needs to describe
// it; the deploy flow writes the SELECTED entries as `cfg_<model>.lua` files
// in one pass.
//
// Split, exactly like deployplan.mjs/deploy.mjs: everything above the
// "Browser-only" divider is pure logic over plain data (node-tested,
// tests/test_library.mjs); below it are the thin IndexedDB adapters. No
// window/indexedDB access at module top level, so node can import this file.
import { cfgFilename, sanitizeModelName } from "./fileio.mjs";
import { relativeTime } from "./session.mjs";

// Own database, separate from the deploy handles and the session snapshot:
// this data has a different lifetime (it is the user's library, not a
// crash-recovery buffer) and must survive Discard session.
export const LIBRARY_DB_NAME = "droidix-library";
export const LIBRARY_DB_VERSION = 1;
export const LIBRARY_STORE = "models";

// ---------------------------------------------------------------------
// Pure: entry shape, naming, summaries
// ---------------------------------------------------------------------

/**
 * modelKey(name) -> string
 * The library's own key for a model, and the basis of its deployed
 * filename: fileio.mjs's sanitizeModelName() verbatim, so a library entry
 * and the `cfg_<model>.lua` it deploys to can never disagree about the
 * name (that mismatch is exactly how a config once landed under a filename
 * the radio never reads). Empty/blank input -> "" (rejected by
 * validateModelName below rather than silently becoming "default").
 */
export function modelKey(name) {
  return sanitizeModelName(typeof name === "string" ? name.trim() : "");
}

/**
 * validateModelName(name, existingKeys?) -> {ok, reason?, key?}
 * A name is usable when it survives sanitisation as a non-empty key and
 * doesn't collide with another entry. `existingKeys` (optional) is the set
 * of keys already in the library -- pass it when creating/renaming so the
 * caller can refuse a duplicate BEFORE it silently overwrites one.
 */
export function validateModelName(name, existingKeys) {
  const raw = typeof name === "string" ? name.trim() : "";
  if (raw === "") return { ok: false, reason: "Give the model a name." };
  const key = modelKey(raw);
  // sanitizeModelName maps every non-alphanumeric BYTE to "_", so a name
  // like "!!!" survives as "___" -- a legal filename that tells the user
  // nothing and collides with the next such name. Require at least one
  // real character rather than accepting a row of underscores.
  if (key === "" || !/[A-Za-z0-9]/.test(key)) {
    return { ok: false, reason: "That name has no letters or digits in it." };
  }
  if (existingKeys) {
    const has = existingKeys instanceof Set ? existingKeys.has(key) : (existingKeys || []).includes(key);
    if (has) return { ok: false, reason: `A model called "${raw}" is already in the library.` };
  }
  return { ok: true, key };
}

/**
 * makeEntry({name, cfg, trivia, nowMs}) -> entry
 * A library record. `cfg` is stored as-is (the caller owns cloning); the
 * entry carries its own `key` so a rename is a delete+put rather than a
 * silent key/name drift.
 */
export function makeEntry({ name, cfg, trivia, nowMs }) {
  const key = modelKey(name);
  return {
    key,
    name: typeof name === "string" ? name.trim() : "",
    cfg,
    trivia: trivia === undefined ? null : trivia,
    updatedAt: Number.isFinite(nowMs) ? nowMs : null,
  };
}

/**
 * entrySummary(entry, nowMs) -> {key, name, filename, buttons, pages, updatedLabel}
 * Everything the models list shows for one row. `buttons` counts real
 * commands (labels are decoration, not controls -- counting them would
 * overstate what the model actually does); `pages` counts how many pages
 * carry at least one entry.
 */
export function entrySummary(entry, nowMs) {
  const cfg = (entry && entry.cfg) || {};
  const cmds = Array.isArray(cfg.commands) ? cfg.commands : [];
  let buttons = 0;
  const pages = new Set();
  for (const c of cmds) {
    if (!c || typeof c !== "object") continue;
    if (c.kind !== "label") buttons++;
    if (typeof c.page === "string" && c.page !== "") pages.add(c.page);
  }
  return {
    key: entry.key,
    name: entry.name,
    filename: cfgFilename(entry.name),
    buttons,
    pages: pages.size,
    updatedLabel: Number.isFinite(entry.updatedAt) ? relativeTime(entry.updatedAt, nowMs) : "never saved",
  };
}

/**
 * sortEntries(entries) -> entries (new array)
 * Alphabetical by display name, case-insensitively -- a library is a list
 * you scan by eye, so "most recently touched" ordering (which reshuffles
 * under you as you work) would be the wrong default.
 */
export function sortEntries(entries) {
  return (entries || []).slice().sort((a, b) => {
    const an = (a.name || a.key || "").toLowerCase();
    const bn = (b.name || b.key || "").toLowerCase();
    return an < bn ? -1 : an > bn ? 1 : 0;
  });
}

// ---------------------------------------------------------------------
// Pure: the deploy selection
// ---------------------------------------------------------------------

/**
 * cfgEntriesFor(entries, selectedKeys, serialize) -> [{path, bytes, key, filename}]
 * The `cfg_<model>.lua` writes a deploy should perform, one per SELECTED
 * library entry, in library order. `serialize` is codec.mjs's serialize
 * (injected rather than imported so this stays testable without pulling the
 * codec into the pure layer's dependency set). Paths are RELATIVE to the
 * droidix folder -- deploy.mjs adds whatever base prefix the target needs,
 * exactly as it does for the single-config path.
 */
export function cfgEntriesFor(entries, selectedKeys, serialize) {
  const sel = selectedKeys instanceof Set ? selectedKeys : new Set(selectedKeys || []);
  const out = [];
  const enc = new TextEncoder();
  for (const entry of sortEntries(entries)) {
    if (!sel.has(entry.key)) continue;
    const filename = cfgFilename(entry.name);
    out.push({
      key: entry.key,
      filename,
      path: filename,
      bytes: enc.encode(serialize(entry.cfg, entry.trivia === null ? undefined : entry.trivia)),
    });
  }
  return out;
}

/**
 * deploySummaryLines({scriptCount, scriptsChanged, cfgEntries, skipScripts}) -> string[]
 * The plain-English list the confirm dialog shows, so what is about to
 * happen is readable without decoding a file tree. Deliberately states the
 * SKIPPED case too ("scripts unchanged") -- a deploy that writes nothing
 * but configs should say so, not look like it silently did less than asked.
 */
export function deploySummaryLines({ scriptCount, scriptsChanged, cfgEntries, skipScripts }) {
  const lines = [];
  if (skipScripts) {
    lines.push(`Program files: skipped (${scriptCount} on the radio already match)`);
  } else if (scriptsChanged === 0) {
    lines.push(`Program files: ${scriptCount} files, all identical — rewriting anyway`);
  } else if (Number.isFinite(scriptsChanged)) {
    lines.push(`Program files: ${scriptCount} files (${scriptsChanged} new or changed)`);
  } else {
    lines.push(`Program files: ${scriptCount} files`);
  }
  if (!cfgEntries || cfgEntries.length === 0) {
    lines.push("Model configs: none selected");
  } else {
    for (const e of cfgEntries) lines.push(`Model config: ${e.filename}`);
  }
  return lines;
}

// ---------------------------------------------------------------------
// Pure: what actually differs on the target
// ---------------------------------------------------------------------

function bytesEqual(a, b) {
  if (!a || !b || a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}

/**
 * diffManifest(manifest, targetBytesByPath) -> {changed, same, changedPaths}
 * Compares the source manifest against what the target already holds
 * (`targetBytesByPath`: a Map of path -> Uint8Array for the files that
 * exist there; missing paths simply aren't in the map). This is what lets
 * the deploy say "7 files changed" instead of "42 files" every single time,
 * and what makes a scripts-skip safe to offer: skipping is only ever
 * offered when NOTHING differs.
 */
export function diffManifest(manifest, targetBytesByPath) {
  const map = targetBytesByPath instanceof Map ? targetBytesByPath : new Map();
  const changedPaths = [];
  for (const f of manifest || []) {
    if (!bytesEqual(map.get(f.path), f.bytes)) changedPaths.push(f.path);
  }
  return {
    changed: changedPaths.length,
    same: (manifest || []).length - changedPaths.length,
    changedPaths,
  };
}

// ---------------------------------------------------------------------
// Browser-only adapters (IndexedDB)
// ---------------------------------------------------------------------

import { openDatabase, idbGet, idbSet, idbGetAllEntries } from "./idb.mjs";

function openLibraryDb() {
  return openDatabase(LIBRARY_DB_NAME, LIBRARY_DB_VERSION, (db) => {
    if (!db.objectStoreNames.contains(LIBRARY_STORE)) db.createObjectStore(LIBRARY_STORE);
  });
}

/** listEntries() -> Promise<entry[]> (sorted; [] when the store is empty or unavailable) */
export async function listEntries() {
  try {
    const db = await openLibraryDb();
    // idb.mjs's cursor walk yields [key, value] PAIRS (see its own comment),
    // not {key, value} objects.
    const rows = await idbGetAllEntries(db, LIBRARY_STORE);
    return sortEntries(rows.map(([, value]) => value).filter((v) => v && v.key));
  } catch {
    return [];
  }
}

/** getEntry(key) -> Promise<entry|null> */
export async function getEntry(key) {
  try {
    const db = await openLibraryDb();
    const v = await idbGet(db, LIBRARY_STORE, key);
    return v || null;
  } catch {
    return null;
  }
}

/** putEntry(entry) -> Promise<void> */
export async function putEntry(entry) {
  const db = await openLibraryDb();
  await idbSet(db, LIBRARY_STORE, entry.key, entry);
}

/** deleteEntry(key) -> Promise<void> */
export function deleteEntry(key) {
  return openLibraryDb().then(
    (db) =>
      new Promise((resolve, reject) => {
        const tx = db.transaction(LIBRARY_STORE, "readwrite");
        tx.objectStore(LIBRARY_STORE).delete(key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
      })
  );
}
