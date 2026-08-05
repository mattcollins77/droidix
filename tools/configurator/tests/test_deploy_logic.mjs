// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/deploy.mjs's pure exports (see that file's own header
// comment for the pure/adapter split). The directory-walk and directory-
// write functions (buildManifest, writeEntry, deployEntries,
// listImmediateEntries, verifyWrittenEntry) take an abstract "handle"
// interface -- an async entries()/getDirectoryHandle()/getFileHandle()
// shape matching the REAL FileSystemDirectoryHandle API -- so this test
// drives them against small in-memory fakes (fakeDir/fakeFile below)
// instead of a real browser.
//
// Trustworthy deploy (2026-08-05-droidix-deploy-trust): the old single-shot
// deployTo() is gone, replaced by the two-phase prepareDeployPlan()/
// writeDeployPlan() (see deploy.mjs's own header comment for why) -- both
// ARE the "real orchestration logic worth proving end-to-end" this suite's
// own prior deployTo() test already established the precedent for, so they
// get the same fake `window.showDirectoryPicker`/`indexedDB` treatment,
// now covering the 3 folder-normalization scenarios (droidix-folder target,
// scripts-folder target, empty/"other" target) plus an existing-cfg-name
// mismatch, per this task's own spec. There's also a dedicated "storage
// seam" test for getTargetHandle()'s forcePick behavior -- root-causing a
// user report that a target re-pick didn't take effect: this test proves
// the read/write seam itself was already correct (a forced re-pick DOES
// overwrite the persisted handle, and a later plain call DOES read back the
// new one) -- see deploy.mjs's own getTargetHandle() doc comment for where
// the actual bug turned out to be (an app.mjs UI-layer race, fixed there).
//
// `window.showDirectoryPicker`/`indexedDB` don't exist under plain node, so
// withFakeGlobals() (below) installs small fake globals per test block,
// cleaned up in a `finally` so they never leak into any other test file run
// in the same process via run.mjs -- faithfully replaying the exact
// synchronous-assignment-then-async-fire event-callback sequence
// deploy.mjs's own openDb/idbGetHandle/idbSetHandle rely on (`req.onX = ...`
// is always assigned AFTER the triggering call returns, in the same
// synchronous tick -- these fakes defer their own callback firing via
// setTimeout(0) specifically so that ordering holds).
import { createHarness } from "./helper.mjs";
import { parse, serialize } from "../lib/codec.mjs";
import {
  buildManifest,
  manifestFromFileList,
  listImmediateEntries,
  buildBundleEntries,
  writeEntry,
  deployEntries,
  verifyWrittenEntry,
  ensurePermission,
  getSourceHandle,
  getTargetHandle,
  peekStoredTarget,
  prepareDeployPlan,
  writeDeployPlan,
  sanitizeManifest,
} from "../lib/deploy.mjs";

const t = createHarness();
const enc = new TextEncoder();
const dec = new TextDecoder();

// ---------------------------------------------------------------------
// Fakes: a minimal in-memory stand-in for FileSystemDirectoryHandle /
// FileSystemFileHandle, just the surface buildManifest/writeEntry actually
// call.
// ---------------------------------------------------------------------
function domError(name, msg) {
  const e = new Error(msg || name);
  e.name = name;
  return e;
}

function fakeFile(name, initialText) {
  const file = {
    name,
    kind: "file",
    _bytes: initialText !== undefined ? enc.encode(initialText) : new Uint8Array(0),
    async getFile() {
      const bytes = file._bytes;
      return {
        name,
        async arrayBuffer() {
          return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
        },
      };
    },
    async createWritable() {
      return {
        async write(data) {
          file._bytes = data instanceof Uint8Array ? data : enc.encode(String(data));
        },
        async close() {},
      };
    },
  };
  return file;
}

function fakeDir(name, children = {}) {
  const dir = {
    name,
    kind: "directory",
    _children: children,
    async *entries() {
      for (const [n, h] of Object.entries(dir._children)) yield [n, h];
    },
    async getDirectoryHandle(childName, opts = {}) {
      const existing = dir._children[childName];
      if (existing && existing.kind === "directory") return existing;
      if (existing) throw domError("TypeMismatchError", `${childName} is not a directory`);
      if (!opts.create) throw domError("NotFoundError", `${childName} not found`);
      const created = fakeDir(childName);
      dir._children[childName] = created;
      return created;
    },
    async getFileHandle(childName, opts = {}) {
      const existing = dir._children[childName];
      if (existing && existing.kind === "file") return existing;
      if (existing) throw domError("TypeMismatchError", `${childName} is not a file`);
      if (!opts.create) throw domError("NotFoundError", `${childName} not found`);
      const created = fakeFile(childName);
      dir._children[childName] = created;
      return created;
    },
  };
  return dir;
}

// A fake FileSystemDirectoryHandle that's ALSO permission-API-shaped (for
// ensurePermission's own queryPermission/requestPermission calls on a
// handle reused from the fake IndexedDB on a later call).
function fakePermissionedDir(name, children = {}) {
  const dir = fakeDir(name, children);
  dir.queryPermission = async () => "granted";
  dir.requestPermission = async () => "granted";
  return dir;
}

// A minimal fake IndexedDB: one flat key->value store, faithfully replaying
// the request/transaction event-callback ordering deploy.mjs's own
// openDb/idbGetHandle/idbSetHandle actually rely on (see this file's own
// header comment) -- every callback fires via a deferred setTimeout(0) so
// it only ever runs AFTER the caller has finished synchronously assigning
// `req.onX = ...`/`tx.onX = ...` in the same tick, exactly like a real
// IndexedDB implementation's own task-queue semantics. Returns `{indexedDB,
// kv}` -- exposing the raw `kv` Map lets a test pre-seed a value directly
// (bypassing deploy.mjs's own idbSetHandle wrapper entirely) to simulate a
// LEGACY bare-handle entry stored before this task's `{handle, pickedAt}`
// wrapper shape existed.
function makeFakeIndexedDB() {
  const kv = new Map();
  const defer = (fn) => setTimeout(fn, 0);
  function makeRequest() {
    return { result: undefined, error: undefined, onsuccess: null, onerror: null };
  }
  const indexedDBFake = {
    open() {
      const req = makeRequest();
      const db = {
        objectStoreNames: { contains: (n) => n === "handles" },
        createObjectStore() {},
        transaction() {
          const txState = { oncomplete: null, onerror: null };
          return {
            objectStore() {
              return {
                get(key) {
                  const r = makeRequest();
                  defer(() => {
                    r.result = kv.get(key);
                    if (r.onsuccess) r.onsuccess();
                  });
                  return r;
                },
                put(value, key) {
                  kv.set(key, value);
                  defer(() => {
                    if (txState.oncomplete) txState.oncomplete();
                  });
                  return makeRequest();
                },
              };
            },
            get oncomplete() { return txState.oncomplete; },
            set oncomplete(fn) { txState.oncomplete = fn; },
            get onerror() { return txState.onerror; },
            set onerror(fn) { txState.onerror = fn; },
          };
        },
      };
      defer(() => {
        req.result = db;
        if (req.onupgradeneeded) req.onupgradeneeded();
        if (req.onsuccess) req.onsuccess();
      });
      return req;
    },
  };
  return { indexedDB: indexedDBFake, kv };
}

// withFakeGlobals(showDirectoryPicker, fn) -- installs `window` (just the
// one method every caller here needs) and a fresh fake `indexedDB`, runs
// `fn(kv)` (kv = the fake DB's raw backing Map, for pre-seeding a legacy
// entry), and always restores the real globals afterward -- shared by every
// browser-adapter test block below so none of them has to hand-roll its own
// save/restore boilerplate (this suite's own prior deployTo() test did,
// once, for a single block; this task adds several more such blocks).
async function withFakeGlobals(showDirectoryPicker, fn) {
  const savedWindow = globalThis.window;
  const savedIndexedDB = globalThis.indexedDB;
  const { indexedDB: fakeDB, kv } = makeFakeIndexedDB();
  globalThis.window = { showDirectoryPicker };
  globalThis.indexedDB = fakeDB;
  try {
    await fn(kv);
  } finally {
    if (savedWindow === undefined) delete globalThis.window;
    else globalThis.window = savedWindow;
    if (savedIndexedDB === undefined) delete globalThis.indexedDB;
    else globalThis.indexedDB = savedIndexedDB;
  }
}

// ---- buildManifest ------------------------------------------------------
{
  const src = fakeDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- main\n"),
    "commands.lua": fakeFile("commands.lua", "-- commands\n"),
    ui: fakeDir("ui", {
      "pages.lua": fakeFile("pages.lua", "-- pages\n"),
      "grid.lua": fakeFile("grid.lua", "-- grid\n"),
    }),
    icons: fakeDir("icons", {}), // empty subdirectory: contributes nothing
  });

  const manifest = await buildManifest(src);
  t.deepEq(
    manifest.map((f) => f.path),
    ["commands.lua", "main.lua", "ui/grid.lua", "ui/pages.lua"],
    "buildManifest walks recursively, returns forward-slash relative paths, path-sorted"
  );
  const mainEntry = manifest.find((f) => f.path === "main.lua");
  t.eq(dec.decode(mainEntry.bytes), "-- main\n", "file bytes read via getFile().arrayBuffer() round-trip correctly");
  t.ok(mainEntry.bytes instanceof Uint8Array, "manifest entries carry a Uint8Array, not a raw ArrayBuffer");
}

// ---- listImmediateEntries (trustworthy deploy, folder normalization's own
// read side) ----------------------------------------------------------------
{
  const dir = fakeDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- main\n"),
    "commands.lua": fakeFile("commands.lua", "-- commands\n"),
    ui: fakeDir("ui", { "pages.lua": fakeFile("pages.lua", "-- pages\n") }),
  });
  const entries = await listImmediateEntries(dir);
  t.deepEq(
    entries.slice().sort((a, b) => (a.name < b.name ? -1 : 1)),
    [
      { name: "commands.lua", kind: "file" },
      { name: "main.lua", kind: "file" },
      { name: "ui", kind: "directory" },
    ],
    "listImmediateEntries lists only the TOP level (never recurses into ui/), {name, kind} pairs"
  );
}
{
  const empty = fakeDir("empty", {});
  t.deepEq(await listImmediateEntries(empty), [], "listImmediateEntries on an empty directory returns an empty array");
}

// ---- manifestFromFileList (webkitdirectory fallback) ----------------------
{
  const files = [
    { webkitRelativePath: "droidix/main.lua", name: "main.lua", async arrayBuffer() { return enc.encode("-- main\n").buffer; } },
    { webkitRelativePath: "droidix/ui/pages.lua", name: "pages.lua", async arrayBuffer() { return enc.encode("-- pages\n").buffer; } },
  ];
  const manifest = await manifestFromFileList(files);
  t.deepEq(
    manifest.map((f) => f.path),
    ["main.lua", "ui/pages.lua"],
    "manifestFromFileList strips the leading (selected-folder) path segment and sorts"
  );
  t.eq(dec.decode(manifest[1].bytes), "-- pages\n", "manifestFromFileList reads file bytes correctly");
}
{
  // A single loose file (no folder picked -- no '/' in webkitRelativePath).
  const files = [{ name: "main.lua", async arrayBuffer() { return enc.encode("x").buffer; } }];
  const manifest = await manifestFromFileList(files);
  t.deepEq(manifest.map((f) => f.path), ["main.lua"], "a single flat file (no '/') keeps its own name as-is");
}

// ---- buildBundleEntries ---------------------------------------------------
{
  const manifest = [
    { path: "main.lua", bytes: enc.encode("X") },
    { path: "ui/pages.lua", bytes: enc.encode("Y") },
  ];
  const cfg = { commands: [] };
  const entries = buildBundleEntries(manifest, "X20RS test!", cfg);
  t.eq(entries.length, manifest.length + 1, "buildBundleEntries appends exactly one cfg entry to the source manifest");
  t.deepEq(
    entries.map((e) => e.path),
    ["droidix/main.lua", "droidix/ui/pages.lua", "droidix/cfg_X20RS_test_.lua"],
    "every manifest path gets a droidix/ prefix (default basePrefix); the cfg entry's name is sanitized via fileio.mjs's cfgFilename"
  );
  const cfgEntry = entries[entries.length - 1];
  t.eq(dec.decode(cfgEntry.bytes), serialize(cfg), "cfg entry bytes are codec.mjs's serialize(cfg) output");
  t.ok(cfgEntry.bytes !== manifest[0].bytes, "sanity: distinct byte buffer, not aliased to a manifest entry");

  // trivia (a preserved header comment) round-trips through to the cfg entry.
  const { trivia } = parse("-- my header\n{\n}");
  const withHeader = buildBundleEntries(manifest, "x", cfg, trivia);
  t.eq(
    dec.decode(withHeader[withHeader.length - 1].bytes),
    "-- my header\n" + serialize(cfg),
    "trivia (header comment) is preserved in the cfg entry when provided"
  );
}

// ---- buildBundleEntries: basePrefix param (trustworthy deploy, folder
// normalization -- 2026-08-05-droidix-deploy-trust) -------------------------
{
  const manifest = [
    { path: "main.lua", bytes: enc.encode("X") },
    { path: "ui/pages.lua", bytes: enc.encode("Y") },
  ];
  const cfg = { commands: [] };
  const images = [{ filename: "logo.png", bytes: enc.encode("PNG") }];
  const entries = buildBundleEntries(manifest, "mymodel", cfg, undefined, images, "");
  t.deepEq(
    entries.map((e) => e.path),
    ["main.lua", "ui/pages.lua", "images/logo.png", "cfg_mymodel.lua"],
    "basePrefix '' writes every entry with NO droidix/ segment at all -- the droidix-folder target case, makes a droidix/droidix/ nest structurally impossible"
  );
}
{
  const manifest = [{ path: "main.lua", bytes: enc.encode("X") }];
  const cfg = { commands: [] };
  const withDefault = buildBundleEntries(manifest, "m", cfg);
  const withExplicitDroidix = buildBundleEntries(manifest, "m", cfg, undefined, undefined, "droidix");
  t.deepEq(withDefault.map((e) => e.path), withExplicitDroidix.map((e) => e.path), "omitting basePrefix defaults to the SAME 'droidix' prefix an explicit 'droidix' produces -- fully backward compatible with every pre-existing call site (Download bundle's own 5-arg call, this file's own earlier blocks)");
}

// ---- buildBundleEntries: cfg_*.lua collision guard (Task 3 review finding, fixed this task) ----
{
  // A source manifest that (unusually) already contains a top-level
  // cfg_*.lua of its own -- must never end up duplicated/shadowed by the
  // synthetic entry; the synthetic (current in-memory config) always wins,
  // and the stale manifest one is dropped outright rather than written
  // under any path.
  const manifest = [
    { path: "main.lua", bytes: enc.encode("X") },
    { path: "cfg_stale.lua", bytes: enc.encode("STALE, must never be shipped") },
    { path: "cfg_mymodel.lua", bytes: enc.encode("ALSO STALE, same name as the synthetic entry") },
    { path: "ui/cfg_not_top_level.lua", bytes: enc.encode("stray cfg at ANY depth is runtime/deploy output, never source -- dropped since 2026-08-05's sanitizeManifest") },
  ];
  const cfg = { commands: [] };
  const entries = buildBundleEntries(manifest, "mymodel", cfg);
  t.deepEq(
    entries.map((e) => e.path),
    ["droidix/main.lua", "droidix/cfg_mymodel.lua"],
    "every cfg_*.lua BASENAME from the source manifest is dropped at any depth (sanitizeManifest subsumes the old top-level-only collision guard); exactly one droidix/cfg_mymodel.lua entry survives, from the synthetic write, not the stale manifest copy"
  );
  const cfgEntry = entries.find((e) => e.path === "droidix/cfg_mymodel.lua");
  t.eq(dec.decode(cfgEntry.bytes), serialize(cfg), "the surviving cfg_mymodel.lua entry is the CURRENT in-memory config, not the stale manifest bytes");
}

// ---- buildBundleEntries: images param (Task 3, addendum 3 -- custom image
// buttons) -----------------------------------------------------------------
{
  const manifest = [{ path: "main.lua", bytes: enc.encode("X") }];
  const cfg = { commands: [] };
  const images = [
    { filename: "logo.png", bytes: enc.encode("PNGBYTES1") },
    { filename: "icon.png", bytes: enc.encode("PNGBYTES2") },
  ];
  const entries = buildBundleEntries(manifest, "mymodel", cfg, undefined, images);
  t.deepEq(
    entries.map((e) => e.path),
    ["droidix/main.lua", "droidix/images/logo.png", "droidix/images/icon.png", "droidix/cfg_mymodel.lua"],
    "every images[] entry becomes a droidix/images/<filename> entry, ahead of the synthetic cfg entry"
  );
  const logoEntry = entries.find((e) => e.path === "droidix/images/logo.png");
  t.eq(dec.decode(logoEntry.bytes), "PNGBYTES1", "an images[] entry's bytes are written verbatim");
}
{
  // A Map (the shape app.mjs's own in-memory image store actually uses) is
  // accepted too, not just a plain array.
  const manifest = [];
  const cfg = { commands: [] };
  const images = new Map([["a.png", enc.encode("AAA")]]);
  const entries = buildBundleEntries(manifest, "m", cfg, undefined, images);
  t.deepEq(entries.map((e) => e.path), ["droidix/images/a.png", "droidix/cfg_m.lua"], "a Map<filename, bytes> images store is accepted directly (Map.entries() shape)");
}
{
  // Collision guard, same precedent as the cfg_*.lua one above: a stale
  // on-disk images/<name> from the granted source manifest must never win
  // over (or duplicate alongside) the CURRENT in-memory upload of the same
  // name.
  const manifest = [
    { path: "main.lua", bytes: enc.encode("X") },
    { path: "images/logo.png", bytes: enc.encode("STALE ON-DISK COPY") },
  ];
  const cfg = { commands: [] };
  const images = [{ filename: "logo.png", bytes: enc.encode("FRESH IN-MEMORY UPLOAD") }];
  const entries = buildBundleEntries(manifest, "m", cfg, undefined, images);
  const logoEntries = entries.filter((e) => e.path === "droidix/images/logo.png");
  t.eq(logoEntries.length, 1, "exactly one droidix/images/logo.png entry survives -- never duplicated");
  t.eq(dec.decode(logoEntries[0].bytes), "FRESH IN-MEMORY UPLOAD", "the in-memory image store entry wins over a stale same-named manifest (on-disk) entry");
}
{
  // Omitted images param: fully backward compatible with every pre-existing
  // 3/4-arg call site (this test file's own earlier blocks already prove
  // this implicitly; asserted explicitly here too).
  const manifest = [{ path: "main.lua", bytes: enc.encode("X") }];
  const cfg = { commands: [] };
  const entries = buildBundleEntries(manifest, "m", cfg);
  t.deepEq(entries.map((e) => e.path), ["droidix/main.lua", "droidix/cfg_m.lua"], "omitted images param: no images/ entries appended, behaves exactly as before this addendum");
}

// ---- writeEntry / deployEntries: creates, overwrites, NEVER deletes -------
{
  const target = fakeDir("target-root", {
    droidix: fakeDir("droidix", {
      "main.lua": fakeFile("main.lua", "-- OLD main, must be overwritten\n"),
      "cfg_othermodel.lua": fakeFile("cfg_othermodel.lua", "-- a DIFFERENT model's config, must survive untouched\n"),
    }),
  });

  const entries = [
    { path: "droidix/main.lua", bytes: enc.encode("-- NEW main\n") },
    { path: "droidix/ui/pages.lua", bytes: enc.encode("-- NEW pages\n") }, // ui/ doesn't exist yet
    { path: "droidix/cfg_mymodel.lua", bytes: enc.encode("{\n}") },
  ];

  const progressCalls = [];
  const result = await deployEntries(target, entries, (done, total, path) => progressCalls.push([done, total, path]));

  t.eq(result.written, 3, "deployEntries reports every entry written");
  t.deepEq(progressCalls.map((c) => c[0]), [1, 2, 3], "progress callback fires once per entry, monotonically, in order");
  t.ok(
    progressCalls.every((c) => c[1] === 3),
    "progress total is entries.length on every call"
  );
  t.eq(progressCalls[1][2], "droidix/ui/pages.lua", "progress callback's 3rd argument is the entry's own path");

  const droidixDir = target._children.droidix;
  t.eq(dec.decode(droidixDir._children["main.lua"]._bytes), "-- NEW main\n", "an existing file is overwritten (createWritable truncates), not appended/duplicated");
  t.ok(droidixDir._children.ui, "an intermediate directory that didn't exist yet is created");
  t.eq(dec.decode(droidixDir._children.ui._children["pages.lua"]._bytes), "-- NEW pages\n", "a file under a newly-created directory is written correctly");
  t.ok(droidixDir._children["cfg_mymodel.lua"], "the new model's own cfg file is written");

  // The whole point of this task's deploy-protection requirement:
  t.ok(droidixDir._children["cfg_othermodel.lua"], "a DIFFERENT model's pre-existing cfg file is NEVER deleted by deploy");
  t.eq(
    dec.decode(droidixDir._children["cfg_othermodel.lua"]._bytes),
    "-- a DIFFERENT model's config, must survive untouched\n",
    "...and its content is untouched (deploy never even opens a file it didn't write)"
  );
}

// ---- writeEntry: single-entry direct call (deployEntries' own building block) --
{
  const target = fakeDir("t", {});
  await writeEntry(target, { path: "a/b/c.txt", bytes: enc.encode("hi") });
  t.ok(target._children.a && target._children.a._children.b && target._children.a._children.b._children["c.txt"], "writeEntry creates every intermediate directory for a multi-segment path");
  t.eq(dec.decode(target._children.a._children.b._children["c.txt"]._bytes), "hi", "writeEntry writes the leaf file's bytes correctly");
}

// ---- verifyWrittenEntry (trustworthy deploy, spec §4's own "verified
// writes") -------------------------------------------------------------
{
  const target = fakeDir("t", {});
  const entry = { path: "droidix/cfg_m.lua", bytes: enc.encode("{\n}") };
  await writeEntry(target, entry);
  t.eq(await verifyWrittenEntry(target, entry), true, "a freshly-written entry, read back via the SAME handle, verifies true (byte-identical)");
}
{
  const target = fakeDir("t", {});
  const written = { path: "droidix/cfg_m.lua", bytes: enc.encode("{\n}") };
  await writeEntry(target, written);
  const tamperedExpectation = { path: "droidix/cfg_m.lua", bytes: enc.encode("{\n  DIFFERENT\n}") };
  t.eq(await verifyWrittenEntry(target, tamperedExpectation), false, "a byte mismatch (read-back content differs from what verifyWrittenEntry is asked to compare against) verifies false, never throws");
}
{
  const target = fakeDir("t", {});
  const neverWritten = { path: "droidix/cfg_missing.lua", bytes: enc.encode("{\n}") };
  t.eq(await verifyWrittenEntry(target, neverWritten), false, "a path that was never written at all verifies false (the getFileHandle/getDirectoryHandle NotFoundError is caught, not re-thrown)");
}

// ---- ensurePermission ------------------------------------------------------
{
  const alreadyGranted = {
    queryPermission: async () => "granted",
    requestPermission: async () => {
      throw new Error("requestPermission should never be called when queryPermission already says granted");
    },
  };
  t.eq(await ensurePermission(alreadyGranted, "read"), true, "already-granted permission short-circuits without prompting");
}
{
  let requestedWith = null;
  const promptThenGrant = {
    queryPermission: async () => "prompt",
    requestPermission: async (opts) => {
      requestedWith = opts;
      return "granted";
    },
  };
  t.eq(await ensurePermission(promptThenGrant, "readwrite"), true, "queryPermission=prompt falls through to requestPermission, which grants");
  t.deepEq(requestedWith, { mode: "readwrite" }, "requestPermission is called with the requested mode");
}
{
  const denied = { queryPermission: async () => "prompt", requestPermission: async () => "denied" };
  t.eq(await ensurePermission(denied, "read"), false, "a denied re-request resolves to false, not a thrown error");
}
t.eq(await ensurePermission(null, "read"), false, "a missing handle resolves to false, never throws");
t.eq(await ensurePermission({}, "read"), false, "a handle without the permission API at all resolves to false");

// ---- Storage seam (trustworthy deploy, root-causing "the persisted target
// handle survived a re-pick" -- 2026-08-05-droidix-deploy-trust) -----------
// This is the direct test of the seam the user report pointed at: does a
// forced re-pick actually REPLACE what's persisted, and does a later plain
// call read the NEW value back, never the stale one? Proves the answer is
// yes for the code AS WRITTEN -- see deploy.mjs's own getTargetHandle() doc
// comment for where the real bug (a UI-layer race in app.mjs, not this
// seam) turned out to live.
await withFakeGlobals(
  (() => {
    let current = null;
    let calls = 0;
    const picker = async () => {
      calls++;
      return current;
    };
    picker.setNext = (dir) => { current = dir; };
    picker.callCount = () => calls;
    return picker;
  })(),
  async () => {
    const picker = globalThis.window.showDirectoryPicker;
    const dirA = fakePermissionedDir("folder-A");
    const dirB = fakePermissionedDir("folder-B");

    picker.setNext(dirA);
    const h1 = await getTargetHandle();
    t.eq(h1.name, "folder-A", "first-ever call: no stored handle, so the picker is prompted and its result returned");
    t.eq(picker.callCount(), 1, "sanity: exactly one picker prompt so far");

    const h2 = await getTargetHandle();
    t.eq(h2.name, "folder-A", "a later plain (non-forced) call reuses the stored handle");
    t.eq(picker.callCount(), 1, "...without prompting the picker again");

    picker.setNext(dirB);
    const h3 = await getTargetHandle({ forcePick: true });
    t.eq(h3.name, "folder-B", "forcePick:true returns the FRESHLY picked handle (B), never the stale stored one (A)");
    t.eq(picker.callCount(), 2, "forcePick:true always prompts, even though a stored handle (with valid permission) already existed");

    // The actual storage-seam assertion: a PLAIN call made AFTER the forced
    // re-pick must read back B, proving the re-pick's own idbSetHandle()
    // call genuinely overwrote the persisted "target" entry rather than,
    // say, silently no-op'ing or writing under a different key.
    const h4 = await getTargetHandle();
    t.eq(h4.name, "folder-B", "the storage seam: a plain call AFTER a forced re-pick reads back the NEW handle (B), not the old one (A) -- the persisted value was genuinely replaced");
    t.eq(picker.callCount(), 2, "...reused from storage, no third picker prompt");

    const peeked = await peekStoredTarget();
    t.eq(peeked.name, "folder-B", "peekStoredTarget() (app.mjs's own boot-time/dialog label source) reflects the post-re-pick value too");
    t.ok(Number.isFinite(peeked.pickedAt), "a freshly-picked handle's pickedAt is a real timestamp (Date.now() at pick time), not null");
  }
);

// Legacy stored-handle shape (a bare handle, no {handle, pickedAt} wrapper
// -- what every version of this app before 2026-08-05-droidix-deploy-trust
// itself wrote) must still read back correctly: never mistaken for a
// missing/corrupt entry, degrading only its own pickedAt to null.
await withFakeGlobals(
  async () => { throw new Error("picker should never be invoked -- a valid stored (legacy-shaped) handle with granted permission must be reused"); },
  async (kv) => {
    const legacyHandle = fakePermissionedDir("legacy-folder");
    kv.set("target", legacyHandle); // bare handle, bypassing idbSetHandle's own {handle, pickedAt} wrapper entirely
    const h = await getTargetHandle();
    t.eq(h.name, "legacy-folder", "a legacy bare-handle IndexedDB entry (pre-dating pickedAt tracking) is still read back and reused correctly");
    const peeked = await peekStoredTarget();
    t.eq(peeked.name, "legacy-folder", "peekStoredTarget() also handles the legacy shape");
    t.eq(peeked.pickedAt, null, "...with pickedAt gracefully null (unknown), not a thrown error or a garbage value");
  }
);

// ---- prepareDeployPlan() / writeDeployPlan(): the full end-to-end
// orchestration, against fake `window.showDirectoryPicker`/`indexedDB`
// globals -- one block per folder-normalization scenario spec §7 calls for
// (droidix-folder target, scripts-folder target, empty/"other" target),
// plus an explicit existing-cfg-name-mismatch check folded into scenario 1
// (spec's own 4th named scenario).
// ---------------------------------------------------------------------

// Scenario 1: droidix-folder target (the exact mistake that used to nest
// droidix/droidix/ -- the user picks scripts/droidix ITSELF as the deploy
// target) -- doubles as the "existing-cfg-mismatch" scenario: the target
// already has a DIFFERENT model's cfg_*.lua sitting in it.
const scenario1 = {
  sourceDir: fakePermissionedDir("droidix", { "main.lua": fakeFile("main.lua", "-- main\n") }),
  targetDir: fakePermissionedDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- OLD main\n"),
    "commands.lua": fakeFile("commands.lua", "-- OLD commands\n"),
    "cfg_oldmodel.lua": fakeFile("cfg_oldmodel.lua", "-- a DIFFERENT model, already deployed here\n"),
  }),
};
await withFakeGlobals(
  async (pickOpts) => (pickOpts.mode === "read" ? scenario1.sourceDir : scenario1.targetDir),
  async () => {
    const cfg = { commands: [] };
    const plan = await prepareDeployPlan();

    t.eq(plan.folderKind, "droidix-folder", "the picked folder itself has main.lua + commands.lua -> detected as a droidix folder, not a parent needing one nested inside it");
    t.deepEq(plan.existingCfgNames, ["cfg_oldmodel.lua"], "prepareDeployPlan() surfaces the existing (different-model) cfg_*.lua sitting at the droidix-folder target's own top level -- the existing-cfg-mismatch scenario: 'newmodel' (about to be written) != 'oldmodel' (already there)");
    t.eq(plan.manifest.length, 1, "the source manifest (main.lua only, in this fake) is read once during prepareDeployPlan(), reused verbatim by writeDeployPlan() below");

    const progressPaths = [];
    const result = await writeDeployPlan(plan, "newmodel", cfg, undefined, [], (done, total, path) => progressPaths.push(path));

    t.eq(result.targetName, "droidix", "writeDeployPlan() returns the target handle's own name");
    t.eq(result.written, 2, "2 files written: main.lua + the synthetic cfg_newmodel.lua (droidix-folder basePrefix has no images this scenario)");
    t.eq(result.verified, true, "the cfg entry read back byte-identical to what was sent -- verified writes (spec §4)");
    t.eq(result.cfgPath, "cfg_newmodel.lua", "NO droidix/ prefix on the written cfg path -- writeDeployPlan() derived basePrefix '' from plan.folderKind via deployplan.mjs's own basePrefixForFolderKind()");
    t.deepEq(progressPaths, ["main.lua", "cfg_newmodel.lua"], "progress callback paths also carry no droidix/ prefix, matching what was actually written");

    t.ok(!scenario1.targetDir._children.droidix, "no droidix/droidix/ nest was created -- the whole point of folder normalization");
    t.eq(dec.decode(scenario1.targetDir._children["main.lua"]._bytes), "-- main\n", "main.lua was overwritten with the SOURCE's bytes, written directly at the target's own top level");
    t.ok(scenario1.targetDir._children["cfg_newmodel.lua"], "the new model's cfg file was written directly at the target's own top level");
    t.ok(scenario1.targetDir._children["cfg_oldmodel.lua"], "the pre-existing DIFFERENT model's cfg file is NEVER deleted, still sitting right where it was (deploy never deletes)");
    t.eq(dec.decode(scenario1.targetDir._children["cfg_oldmodel.lua"]._bytes), "-- a DIFFERENT model, already deployed here\n", "...and its own content is untouched");
  }
);

// Scenario 2: scripts-folder target (the standard, already-deployed-before
// case -- the target has a droidix/ child, no marker files at its OWN top
// level).
const scenario2 = {
  sourceDir: fakePermissionedDir("droidix", { "main.lua": fakeFile("main.lua", "-- main\n") }),
  targetDir: fakePermissionedDir("scripts", {
    droidix: fakeDir("droidix", { "main.lua": fakeFile("main.lua", "-- OLD main\n") }),
  }),
};
await withFakeGlobals(
  async (pickOpts) => (pickOpts.mode === "read" ? scenario2.sourceDir : scenario2.targetDir),
  async () => {
    const cfg = { commands: [] };
    const plan = await prepareDeployPlan();

    t.eq(plan.folderKind, "scripts-folder", "no marker files at the target's own top level, but it already has a droidix/ child -> standard layout");
    t.deepEq(plan.existingCfgNames, [], "the droidix/ child is empty of any cfg_*.lua so far -- nothing to flag as a mismatch");

    const result = await writeDeployPlan(plan, "mymodel", cfg, undefined, [], () => {});
    t.eq(result.cfgPath, "droidix/cfg_mymodel.lua", "standard droidix/ prefix applied");
    t.eq(result.verified, true, "verified writes still hold for the standard-layout case");

    const droidixOut = scenario2.targetDir._children.droidix;
    t.eq(dec.decode(droidixOut._children["main.lua"]._bytes), "-- main\n", "main.lua landed under the target's existing droidix/ child, overwritten with the source's bytes");
    t.ok(droidixOut._children["cfg_mymodel.lua"], "the cfg entry landed under droidix/ too");
  }
);

// Scenario 3: empty/"other" target (a genuinely empty folder -- neither
// marker files nor a droidix/ child yet).
const scenario3 = {
  sourceDir: fakePermissionedDir("droidix", { "main.lua": fakeFile("main.lua", "-- main\n") }),
  targetDir: fakePermissionedDir("empty-target", {}),
};
await withFakeGlobals(
  async (pickOpts) => (pickOpts.mode === "read" ? scenario3.sourceDir : scenario3.targetDir),
  async () => {
    const cfg = { commands: [] };
    const plan = await prepareDeployPlan();

    t.eq(plan.folderKind, "other", "an empty target matches neither the droidix-folder nor the scripts-folder signal -- falls back to 'other'");
    t.deepEq(plan.existingCfgNames, [], "nothing exists there yet to peek into -- prepareDeployPlan() never even attempts a getDirectoryHandle('droidix') call for a target with no droidix/ child listed");

    const result = await writeDeployPlan(plan, "freshmodel", cfg, undefined, [], () => {});
    t.eq(result.cfgPath, "droidix/cfg_freshmodel.lua", "standard droidix/ layout used for the 'other' case too (the ONLY other reasonable choice), matching deployplan.mjs's own folderKindNote() wording");

    t.ok(scenario3.targetDir._children.droidix, "a droidix/ child was created fresh under the previously-empty target");
    t.ok(scenario3.targetDir._children.droidix._children["cfg_freshmodel.lua"], "the cfg entry landed there");
  }
);

// ---- sanitizeManifest (field fix, 2026-08-05) -------------------------
// A source tree polluted by the pre-normalization deploy bug (a nested
// droidix/droidix/ bundle inside it and/or runtime-written cfg_*.lua
// files) must never be re-shipped by a deploy -- re-shipping the nest
// deposited it one level deeper on every deploy.
{
  const { clean, dropped } = sanitizeManifest([
    { path: "main.lua", bytes: new Uint8Array([1]) },
    { path: "ui/pages.lua", bytes: new Uint8Array([2]) },
    { path: "droidix/main.lua", bytes: new Uint8Array([3]) },
    { path: "droidix/droidix/main.lua", bytes: new Uint8Array([4]) },
    { path: "cfg_bdx_bin.lua", bytes: new Uint8Array([5]) },
    { path: "droidix/cfg_default.lua", bytes: new Uint8Array([6]) },
  ]);
  t.deepEq(
    clean.map((f) => f.path),
    ["main.lua", "ui/pages.lua"],
    "sanitizeManifest keeps only the legitimate tree -- every droidix/-segment path (any depth) and every cfg_*.lua basename is dropped"
  );
  t.deepEq(
    dropped,
    ["droidix/main.lua", "droidix/droidix/main.lua", "cfg_bdx_bin.lua", "droidix/cfg_default.lua"],
    "dropped paths are reported (the confirm dialog's 'skipped N stray source files' note), never silently discarded"
  );
}
{
  const { clean, dropped } = sanitizeManifest([{ path: "icons/droidix.png", bytes: new Uint8Array([7]) }]);
  t.eq(clean.length, 1, "a FILE merely named droidix.* is not a droidix path SEGMENT -- kept");
  t.eq(dropped.length, 0, "…and nothing reported dropped");
}
{
  // Defense in depth: buildBundleEntries() runs the same filter itself, so
  // even a caller that skips plan-time sanitization can't ship a nest.
  const entries = buildBundleEntries(
    [
      { path: "main.lua", bytes: enc.encode("-- main\n") },
      { path: "droidix/main.lua", bytes: enc.encode("-- NESTED garbage\n") },
    ],
    "m",
    { commands: [] },
    undefined,
    []
  );
  t.deepEq(
    entries.map((e) => e.path),
    ["droidix/main.lua", "droidix/cfg_m.lua"],
    "buildBundleEntries drops the nested-source entry itself; only the legitimate main.lua (prefixed) + synthetic cfg remain"
  );
}

// Scenario 4 (field fix, 2026-08-05): polluted source + nested target.
// The source has a droidix/ nest and a stray cfg; the target is a real
// droidix folder that ALSO contains a nest. The plan must report both
// (droppedSourcePaths + nestedDroidix), and the write must neither ship
// the source garbage nor touch the target's nest.
const scenario4 = {
  sourceDir: fakePermissionedDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- main\n"),
    "cfg_stale.lua": fakeFile("cfg_stale.lua", "-- stale runtime cfg\n"),
    droidix: fakeDir("droidix", { "main.lua": fakeFile("main.lua", "-- nested garbage\n") }),
  }),
  targetDir: fakePermissionedDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- OLD main\n"),
    "commands.lua": fakeFile("commands.lua", "-- OLD commands\n"),
    droidix: fakeDir("droidix", { "main.lua": fakeFile("main.lua", "-- old nest, must stay untouched\n") }),
  }),
};
await withFakeGlobals(
  async (pickOpts) => (pickOpts.mode === "read" ? scenario4.sourceDir : scenario4.targetDir),
  async () => {
    const plan = await prepareDeployPlan();

    t.eq(plan.folderKind, "droidix-folder", "marker files win even with a droidix/ child alongside (detectFolderKind's own priority)");
    t.deepEq(plan.droppedSourcePaths, ["cfg_stale.lua", "droidix/main.lua"], "both pollution classes in the SOURCE are reported dropped");
    t.deepEq(
      plan.manifest.map((f) => f.path),
      ["main.lua"],
      "the plan's manifest -- the same list the dialog counts and the write ships -- holds only the legitimate tree"
    );
    t.eq(plan.nestedDroidix, true, "the TARGET's own droidix/ nest is flagged on the plan (the confirm dialog's loud warning)");

    const result = await writeDeployPlan(plan, "m", { commands: [] }, undefined, [], () => {});
    t.eq(result.written, 2, "only main.lua + the synthetic cfg were written -- no garbage shipped");
    t.eq(
      dec.decode(scenario4.targetDir._children.droidix._children["main.lua"]._bytes),
      "-- old nest, must stay untouched\n",
      "the target's pre-existing nest was not written into (and, per deploy-never-deletes, not removed either -- the dialog tells the user to delete it)"
    );
  }
);

// Scenario 5 (field fix, 2026-08-05): a clean target WITHOUT a nest must
// not warn -- ui/ and icons/ subdirectories are normal.
const scenario5 = {
  sourceDir: fakePermissionedDir("droidix", { "main.lua": fakeFile("main.lua", "-- main\n") }),
  targetDir: fakePermissionedDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- OLD\n"),
    "commands.lua": fakeFile("commands.lua", "-- OLD\n"),
    ui: fakeDir("ui", {}),
    icons: fakeDir("icons", {}),
  }),
};
await withFakeGlobals(
  async (pickOpts) => (pickOpts.mode === "read" ? scenario5.sourceDir : scenario5.targetDir),
  async () => {
    const plan = await prepareDeployPlan();
    t.eq(plan.nestedDroidix, false, "a normal droidix target (ui/, icons/ children only) never trips the nest warning");
    t.deepEq(plan.droppedSourcePaths, [], "a clean source reports nothing dropped");
  }
);

// Scenario 6 (field fix, 2026-08-05): stale persisted target handle whose
// folder no longer exists on disk (deleted/renamed since it was granted --
// e.g. cleaning up exactly the nest scenario 4 warns about). The first
// listImmediateEntries() read throws NotFoundError; prepareDeployPlan()
// must recover by re-prompting the picker once, not fail with an error the
// user can't act on.
{
  const deadTarget = fakePermissionedDir("droidix", {});
  deadTarget.entries = async function* () {
    throw domError("NotFoundError", "underlying folder was deleted");
  };
  const freshTarget = fakePermissionedDir("scripts", {
    droidix: fakeDir("droidix", { "main.lua": fakeFile("main.lua", "-- current\n") }),
  });
  const sourceDir = fakePermissionedDir("droidix", { "main.lua": fakeFile("main.lua", "-- main\n") });

  let targetPicks = 0;
  await withFakeGlobals(
    async (pickOpts) => {
      if (pickOpts.mode === "read") return sourceDir;
      targetPicks++;
      return freshTarget;
    },
    async (kv) => {
      // Pre-seed the persisted target with the DEAD handle -- the stored-
      // handle reuse path resolves it without a picker prompt, and only the
      // failed read reveals the folder is gone.
      kv.set("target", { handle: deadTarget, pickedAt: 123 });

      const plan = await prepareDeployPlan();
      t.eq(targetPicks, 1, "exactly one re-prompt: the dead stored handle's failed read triggers a fresh showDirectoryPicker() call");
      t.eq(plan.targetHandle.name, "scripts", "the plan carries the freshly-picked handle, not the dead one");
      t.eq(plan.folderKind, "scripts-folder", "…and every downstream decision runs against the fresh handle's real listing");
      t.deepEq(kv.get("target").handle.name, "scripts", "the fresh handle also replaced the dead one in storage, so the NEXT deploy reuses it silently");
    }
  );
}

// Scenario 7 (field fix #2, 2026-08-05): scripts-shaped SOURCE. The
// granted source is a `scripts`-level parent (field-observed: this put
// every manifest path under droidix/..., which sanitizeManifest -- doing
// its job -- then dropped wholesale, leaving a "0 files" deploy). The plan
// must descend into the source's droidix/ child and read the manifest from
// there.
const scenario7 = {
  sourceDir: fakePermissionedDir("scripts", {
    droidix: fakeDir("droidix", {
      "main.lua": fakeFile("main.lua", "-- main\n"),
      "commands.lua": fakeFile("commands.lua", "-- commands\n"),
      ui: fakeDir("ui", { "pages.lua": fakeFile("pages.lua", "-- pages\n") }),
    }),
  }),
  targetDir: fakePermissionedDir("empty-target", {}),
};
await withFakeGlobals(
  async (pickOpts) => (pickOpts.mode === "read" ? scenario7.sourceDir : scenario7.targetDir),
  async () => {
    const plan = await prepareDeployPlan();
    t.eq(plan.sourceName, "scripts/droidix", "the plan's source label shows the descent, so the dialog names the folder the manifest actually came from");
    t.deepEq(
      plan.manifest.map((f) => f.path),
      ["commands.lua", "main.lua", "ui/pages.lua"],
      "the manifest is read from the source's droidix/ child -- droidix-relative paths, nothing dropped, no droidix/ prefix for sanitizeManifest to nuke"
    );
    t.eq(plan.sourceUnusable, false, "both marker files present after normalization -> the source is usable, Deploy stays enabled");
    t.deepEq(plan.droppedSourcePaths, [], "nothing was sanitized away -- the descent happened BEFORE the manifest walk, not as a post-hoc filter");
  }
);

// Scenario 8 (field fix #2, 2026-08-05): unusable source + forcePickSource.
// An unrelated folder granted as source must flag sourceUnusable (the
// dialog blocks Deploy); and forcePickSource must bypass a perfectly-good
// STORED source handle in favor of a fresh pick -- the "Change source…"
// control's contract.
{
  const goodStoredSource = fakePermissionedDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- main\n"),
    "commands.lua": fakeFile("commands.lua", "-- commands\n"),
  });
  const unrelatedPickedSource = fakePermissionedDir("random-folder", {
    "readme.txt": fakeFile("readme.txt", "not a droidix tree at all\n"),
  });
  const targetDir = fakePermissionedDir("empty-target", {});
  let sourcePicks = 0;
  await withFakeGlobals(
    async (pickOpts) => {
      if (pickOpts.mode === "read") {
        sourcePicks++;
        return unrelatedPickedSource;
      }
      return targetDir;
    },
    async (kv) => {
      kv.set("source", { handle: goodStoredSource, pickedAt: 123 });
      const plan = await prepareDeployPlan({ forcePickSource: true });
      t.eq(sourcePicks, 1, "forcePickSource re-prompts the source picker even though a valid stored source handle exists");
      t.eq(plan.sourceName, "random-folder", "the plan carries the freshly-picked source, not the stored one");
      t.eq(plan.sourceUnusable, true, "an unrelated folder (no marker files, no droidix/ child to descend into) is flagged unusable -- the dialog's blocking warning");
      t.deepEq(kv.get("source").handle.name, "random-folder", "…and the fresh pick replaced the stored handle (same persistence contract as the target side)");
    }
  );
}

// ---- Full-code deploy + model library (2026-08-05) --------------------
// writeDeployPlan gains two options: an explicit list of cfg writes (one
// per selected library model) and a scripts skip that is only legal when
// the plan proved every program file identical.
{
  const sourceDir = fakePermissionedDir("droidix", {
    "main.lua": fakeFile("main.lua", "-- main\n"),
    "commands.lua": fakeFile("commands.lua", "-- commands\n"),
  });
  const targetDir = fakePermissionedDir("scripts", {});
  await withFakeGlobals(
    async (pickOpts) => (pickOpts.mode === "read" ? sourceDir : targetDir),
    async () => {
      const plan = await prepareDeployPlan();
      t.eq(plan.scriptDiff.changed, 2,
        "a target with nothing deployed reports every program file as new (not 'unknown')");

      const enc2 = new TextEncoder();
      const cfgEntries = [
        { key: "BDX", filename: "cfg_BDX.lua", path: "cfg_BDX.lua", bytes: enc2.encode("-- BDX\n") },
        { key: "Spare", filename: "cfg_Spare.lua", path: "cfg_Spare.lua", bytes: enc2.encode("-- Spare\n") },
      ];
      const result = await writeDeployPlan(plan, "ignored", { commands: [] }, undefined, [], () => {}, { cfgEntries });
      t.eq(result.written, 4, "2 program files + one cfg per selected model");
      t.deepEq(result.cfgPaths, ["droidix/cfg_BDX.lua", "droidix/cfg_Spare.lua"],
        "every selected model's config is written under the target's own layout");
      const droidix = targetDir._children.droidix;
      t.eq(dec.decode(droidix._children["cfg_BDX.lua"]._bytes), "-- BDX\n", "each config carries its OWN bytes");
      t.eq(dec.decode(droidix._children["cfg_Spare.lua"]._bytes), "-- Spare\n", "...for every model, not just the last");
      t.ok(!droidix._children["cfg_ignored.lua"],
        "the in-editor model name is NOT also written when an explicit list was given (no surprise extra file)");

      // Second plan: the same source is now byte-identical on the target.
      const plan2 = await prepareDeployPlan();
      t.eq(plan2.scriptDiff.changed, 0, "re-planning against an up-to-date target reports zero changes");

      const skipped = await writeDeployPlan(plan2, "ignored", { commands: [] }, undefined, [], () => {},
        { cfgEntries, skipScripts: true });
      t.eq(skipped.written, 2, "skipping the program files writes ONLY the configs");
      t.eq(skipped.scriptsWritten, 0, "...and reports zero program files written");
    }
  );
}
{
  // Refusing a bogus skip: the program files DO differ, so skipping them
  // would leave a radio running old code with new configs.
  const sourceDir = fakePermissionedDir("droidix", { "main.lua": fakeFile("main.lua", "-- NEW\n") });
  const targetDir = fakePermissionedDir("scripts", {
    droidix: fakeDir("droidix", { "main.lua": fakeFile("main.lua", "-- OLD\n") }),
  });
  await withFakeGlobals(
    async (pickOpts) => (pickOpts.mode === "read" ? sourceDir : targetDir),
    async () => {
      const plan = await prepareDeployPlan();
      t.eq(plan.scriptDiff.changed, 1, "a changed program file is detected by content, not timestamp");
      let threw = null;
      try {
        await writeDeployPlan(plan, "m", { commands: [] }, undefined, [], () => {}, { skipScripts: true });
      } catch (e) {
        threw = e.message;
      }
      t.ok(threw && /refusing to skip/.test(threw),
        "skipping is REFUSED when the program files actually differ (never a silent half-deploy)");
      t.eq(dec.decode(targetDir._children.droidix._children["main.lua"]._bytes), "-- OLD\n",
        "...and nothing was written by the refused deploy");
    }
  );
}

t.done();
