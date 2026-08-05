// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/idb.mjs's generic IndexedDB helpers (session
// persistence, 2026-08-05-droidix-session-persist -- extracted from
// deploy.mjs's own openDb/idbGet/idbSet, see that file's own header comment
// for the full rationale). `indexedDB` doesn't exist under plain node, so
// this test installs a small fake global -- same "defer every callback via
// setTimeout(0)" shape test_deploy_logic.mjs's own fake already proved
// faithfully replays a real IndexedDB implementation's request/transaction
// event-callback ordering (`req.onX = ...` always assigned AFTER the
// triggering call returns, in the same synchronous tick) -- cleaned up in a
// `finally` so it never leaks into another test file run in the same
// process via run.mjs.
import { createHarness } from "./helper.mjs";
import { openDatabase, idbGet, idbSet, idbGetAllEntries, idbClear } from "../lib/idb.mjs";

const t = createHarness();

// A minimal fake IndexedDB: one database, any number of named object
// stores, each a flat Map. Faithful enough to exercise every lib/idb.mjs
// export (get/put/openCursor/clear), not a full IndexedDB reimplementation.
function makeFakeIndexedDB() {
  const databases = new Map(); // name -> {stores: Map<storeName, Map<key,value>>}
  const defer = (fn) => setTimeout(fn, 0);
  function makeRequest() {
    return { result: undefined, error: undefined, onsuccess: null, onerror: null };
  }
  function getOrCreateDb(name) {
    if (!databases.has(name)) databases.set(name, { stores: new Map() });
    return databases.get(name);
  }
  function makeStoreApi(storeMap) {
    return {
      get(key) {
        const r = makeRequest();
        defer(() => {
          r.result = storeMap.get(key);
          if (r.onsuccess) r.onsuccess();
        });
        return r;
      },
      put(value, key) {
        storeMap.set(key, value);
        const r = makeRequest();
        defer(() => {
          if (r.onsuccess) r.onsuccess();
        });
        return r;
      },
      clear() {
        storeMap.clear();
        const r = makeRequest();
        defer(() => {
          if (r.onsuccess) r.onsuccess();
        });
        return r;
      },
      openCursor() {
        const entries = Array.from(storeMap.entries());
        const req = makeRequest();
        let i = 0;
        function step() {
          defer(() => {
            if (i >= entries.length) {
              req.result = null;
            } else {
              const [key, value] = entries[i];
              i++;
              req.result = {
                key,
                value,
                continue() {
                  step();
                },
              };
            }
            if (req.onsuccess) req.onsuccess();
          });
        }
        step();
        return req;
      },
    };
  }
  function makeTx(dbEntry, mode) {
    const txState = { oncomplete: null, onerror: null };
    return {
      objectStore(storeName) {
        if (!dbEntry.stores.has(storeName)) dbEntry.stores.set(storeName, new Map());
        return makeStoreApi(dbEntry.stores.get(storeName));
      },
      get oncomplete() { return txState.oncomplete; },
      set oncomplete(fn) {
        txState.oncomplete = fn;
        // A write transaction "completes" shortly after being handed its
        // completion callback -- deferred so it fires after any per-request
        // onsuccess callbacks already scheduled in the same tick (matches
        // test_deploy_logic.mjs's own fake tx.oncomplete convention: put()
        // itself defers its own completion trigger).
        if (mode === "readwrite") defer(() => { if (txState.oncomplete) txState.oncomplete(); });
      },
      get onerror() { return txState.onerror; },
      set onerror(fn) { txState.onerror = fn; },
    };
  }
  return {
    open(name) {
      const req = makeRequest();
      const dbEntry = getOrCreateDb(name);
      const db = {
        objectStoreNames: { contains: (n) => dbEntry.stores.has(n) },
        createObjectStore(n) { dbEntry.stores.set(n, new Map()); },
        transaction(storeName, mode) { return makeTx(dbEntry, mode); },
      };
      defer(() => {
        req.result = db;
        if (req.onupgradeneeded) req.onupgradeneeded();
        if (req.onsuccess) req.onsuccess();
      });
      return req;
    },
  };
}

const savedIndexedDB = globalThis.indexedDB;
globalThis.indexedDB = makeFakeIndexedDB();

try {
  // ---- openDatabase: upgrade callback creates the store -----------------
  const db = await openDatabase("test-db", 1, (d) => {
    if (!d.objectStoreNames.contains("widgets")) d.createObjectStore("widgets");
  });
  t.ok(db.objectStoreNames.contains("widgets"), "openDatabase's upgrade callback created the requested store");

  // ---- idbGet: missing key -> null, never undefined ----------------------
  t.eq(await idbGet(db, "widgets", "nope"), null, "idbGet on a missing key resolves to null");

  // ---- idbSet / idbGet: round-trip ---------------------------------------
  await idbSet(db, "widgets", "a", { n: 1 });
  await idbSet(db, "widgets", "b", { n: 2 });
  t.deepEq(await idbGet(db, "widgets", "a"), { n: 1 }, "idbGet returns exactly what idbSet stored");
  t.deepEq(await idbGet(db, "widgets", "b"), { n: 2 }, "idbGet on a second key returns its own value, independent of the first");

  // idbSet overwrites an existing key in place (put(), not add()).
  await idbSet(db, "widgets", "a", { n: 99 });
  t.deepEq(await idbGet(db, "widgets", "a"), { n: 99 }, "idbSet on an existing key overwrites it");

  // ---- idbGetAllEntries: every [key, value] pair -------------------------
  const all = await idbGetAllEntries(db, "widgets");
  t.eq(all.length, 2, "idbGetAllEntries returns every entry currently in the store");
  const asObj = Object.fromEntries(all);
  t.deepEq(asObj, { a: { n: 99 }, b: { n: 2 } }, "idbGetAllEntries' own [key, value] pairs match what was stored");

  // idbGetAllEntries on an empty store -> empty array, not an error.
  await openDatabase("test-db", 1, (d) => {
    if (!d.objectStoreNames.contains("empty-store")) d.createObjectStore("empty-store");
  });
  const db2 = await openDatabase("test-db", 1, () => {});
  t.deepEq(await idbGetAllEntries(db2, "empty-store"), [], "idbGetAllEntries on a never-written-to store returns an empty array");

  // ---- idbClear: wipes every entry ---------------------------------------
  await idbClear(db, "widgets");
  t.deepEq(await idbGetAllEntries(db, "widgets"), [], "idbClear removes every entry from the store");
  t.eq(await idbGet(db, "widgets", "a"), null, "idbGet on a key that was cleared resolves to null, same as never having been set");

  // A second, independently-named database is fully isolated from the first
  // (this task's own image-blob store uses a DIFFERENT database name than
  // deploy.mjs's FS-handle store -- see session.mjs's own header comment on
  // why).
  const otherDb = await openDatabase("other-db", 1, (d) => {
    if (!d.objectStoreNames.contains("widgets")) d.createObjectStore("widgets");
  });
  t.eq(await idbGet(otherDb, "widgets", "a"), null, "a same-named store in a DIFFERENT database is a completely separate namespace");
} finally {
  if (savedIndexedDB === undefined) delete globalThis.indexedDB;
  else globalThis.indexedDB = savedIndexedDB;
}

t.done();
