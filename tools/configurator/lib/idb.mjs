// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: generic IndexedDB helpers (session
// persistence, 2026-08-05-droidix-session-persist). Extracted from
// deploy.mjs's own openDb/idbGet/idbSet (Task 3, 2026-08-04-droidix-
// configurator) -- those were hand-written against ONE specific database/
// store shape (droidix-configurator's "handles" store, role ->
// FileSystemHandle). This module generalizes the exact same request/
// transaction event-callback pattern (see deploy.mjs's own header comment
// on why a fake IndexedDB test double has to defer every callback via
// setTimeout(0) to match this ordering: `req.onX = ...`/`tx.onX = ...` is
// always assigned AFTER the triggering call returns, in the same
// synchronous tick) so a second caller doesn't have to hand-copy it a
// second time -- this task's own uploaded-image blob store (app.mjs's
// browser-only adapters) is that second caller. deploy.mjs itself is
// refactored on top of this module (same DB_NAME/STORE_NAME/DB_VERSION
// constants, same get/set behavior, unchanged byte-for-byte from a caller's
// point of view -- test_deploy_logic.mjs's own fake IndexedDB passes
// against this refactor unmodified).
//
// No window/document/indexedDB access at module top level (this file is
// imported by node tests too, both directly -- tests/test_idb.mjs -- and
// transitively through deploy.mjs's own test_deploy_logic.mjs, which
// installs a fake `indexedDB` global) -- every `indexedDB` reference lives
// inside a function body, only reached when that function is actually
// called.

/**
 * openDatabase(name, version, upgrade) -> Promise<IDBDatabase>
 * Opens (creating/upgrading if needed) database `name` at `version`;
 * `upgrade(db)` is called synchronously inside the browser's own
 * `onupgradeneeded` (the ONLY place object stores may be created), e.g.
 * `(db) => { if (!db.objectStoreNames.contains("images"))
 * db.createObjectStore("images"); }` -- the same "check contains() first"
 * idiom deploy.mjs's own openDb() already used, now shared. Rejects with
 * the underlying `IDBOpenDBRequest.error` on failure.
 */
export function openDatabase(name, version, upgrade) {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(name, version);
    req.onupgradeneeded = () => upgrade(req.result);
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

/**
 * idbGet(db, store, key) -> Promise<value | null>
 * `null` for a missing key -- never `undefined` -- so every caller has one
 * "not found" sentinel to check, regardless of what falsy value (0, "",
 * false) a real stored value might legitimately be (deploy.mjs's own
 * pre-extraction idbGet used `req.result || null`, a falsy check that
 * happened to be safe only because every value it ever stored was a
 * truthy FileSystemHandle object -- this stricter `undefined`-only check is
 * the correct general rule for a shared helper with a second, differently-
 * shaped caller).
 */
export function idbGet(db, store, key) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction(store, "readonly");
    const req = tx.objectStore(store).get(key);
    req.onsuccess = () => resolve(req.result === undefined ? null : req.result);
    req.onerror = () => reject(req.error);
  });
}

/**
 * idbSet(db, store, key, value) -> Promise<void>
 * Resolves on the transaction's own `oncomplete` (not the `put()` request's
 * `onsuccess`) -- matches deploy.mjs's own pre-extraction idbSet exactly,
 * the correct signal that the write actually committed.
 */
export function idbSet(db, store, key, value) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction(store, "readwrite");
    tx.objectStore(store).put(value, key);
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
}

/**
 * idbGetAllEntries(db, store) -> Promise<[[key, value], ...]>
 * Every entry currently in `store`, as `[key, value]` pairs -- this task's
 * own image-blob restore (app.mjs needs every filename -> Blob pair back at
 * boot, not just one at a time). Walks a cursor rather than calling
 * `getAll()`/`getAllKeys()` as two separate requests -- one cursor pass
 * gets both key and value together, and needs no extra IDBObjectStore
 * method beyond `openCursor()` (the same minimal surface get()/put() above
 * already assume, matching test_deploy_logic.mjs's own fakeDir/fakeFile
 * "just the surface actually called" convention).
 */
export function idbGetAllEntries(db, store) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction(store, "readonly");
    const req = tx.objectStore(store).openCursor();
    const out = [];
    req.onsuccess = () => {
      const cursor = req.result;
      if (cursor) {
        out.push([cursor.key, cursor.value]);
        cursor.continue();
      } else {
        resolve(out);
      }
    };
    req.onerror = () => reject(req.error);
  });
}

/**
 * idbClear(db, store) -> Promise<void>
 * Removes every entry from `store` -- Discard session's own image-blob wipe
 * (app.mjs), same "resolve on transaction oncomplete" contract as idbSet().
 */
export function idbClear(db, store) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction(store, "readwrite");
    tx.objectStore(store).clear();
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
}
