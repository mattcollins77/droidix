// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: STORE-only ZIP writer (Task 3,
// 2026-08-04-droidix-configurator). No compression, no third-party code --
// a minimal, from-scratch implementation of just enough of the PKZIP/APPNOTE
// format (local file headers, one central directory record per entry, one
// end-of-central-directory record) to produce a file any standard unzip
// tool (macOS Archive Utility, `unzip`, 7-Zip, Windows Explorer) opens
// cleanly. buildZip() is the only export apps need; crc32() is exported too
// (deploy.mjs doesn't need it, but tests/test_zip.mjs cross-checks it
// against a standard CRC-32 test vector, and it's handy to have on its own).
//
// Deliberately out of scope: DEFLATE compression (method 0 / STORE only --
// every entry's compressed size == its uncompressed size), Zip64 (>4GiB
// files/archives -- this tool's bundles are a few dozen small Lua/PNG
// files, nowhere close), non-ASCII filenames needing the UTF-8 flag (every
// path this schema ever produces -- scripts/droidix's own file tree plus
// `cfg_<model>.lua` -- is plain ASCII).
//
// Determinism: every entry's DOS mod-date/time fields are hardcoded to
// `1980-01-01 00:00:00` (the DOS epoch, encodes to date=0x0021, time=0x0000
// -- see APPNOTE.TXT §4.4.6) rather than read from the wall clock, so
// buildZip() is a pure function of its `files` argument: the exact same
// input always produces the exact same output bytes. That's what lets
// tests/test_zip.mjs compare buildZip() output byte-for-byte across runs,
// and it costs nothing real functionally -- an unzip tool showing
// "1980-01-01" as every entry's timestamp is a harmless cosmetic, not a
// correctness issue.
//
// No window/document/browser APIs; loadable by both the page and node.

// ---------------------------------------------------------------------
// CRC-32 (ISO-HDLC / zlib / zip -- polynomial 0xEDB88320, reflected)
// ---------------------------------------------------------------------

const CRC_TABLE = buildCrcTable();

function buildCrcTable() {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[n] = c >>> 0;
  }
  return table;
}

/**
 * crc32(bytes) -> integer (uint32)
 * Standard CRC-32 checksum of `bytes` (a Uint8Array), the same algorithm
 * ZIP's own local/central-directory headers require. Cross-checked in
 * tests/test_zip.mjs against the canonical check value for the ASCII string
 * "123456789" (0xCBF43926 -- the standard CRC-32/ISO-HDLC test vector).
 */
export function crc32(bytes) {
  let crc = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) {
    crc = CRC_TABLE[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

// ---------------------------------------------------------------------
// Little-endian byte packing helpers
// ---------------------------------------------------------------------

function u16(n) {
  return new Uint8Array([n & 0xff, (n >>> 8) & 0xff]);
}

function u32(n) {
  return new Uint8Array([n & 0xff, (n >>> 8) & 0xff, (n >>> 16) & 0xff, (n >>> 24) & 0xff]);
}

function concatBytes(chunks) {
  let total = 0;
  for (const c of chunks) total += c.length;
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.length;
  }
  return out;
}

// Fixed DOS date/time -- see this file's header comment ("Determinism").
const DOS_TIME = 0x0000;
const DOS_DATE = 0x0021; // 1980-01-01

/**
 * buildZip(files) -> Uint8Array
 * `files`: an array of `{path, bytes}` (`path` a forward-slash-joined
 * archive-relative name, e.g. `"droidix/main.lua"`; `bytes` a Uint8Array or
 * anything `new Uint8Array(x)` accepts, e.g. an ArrayBuffer straight from
 * `File.arrayBuffer()`). Returns the complete, ready-to-write .zip file
 * contents -- every entry stored (uncompressed, method 0), CRC-32'd, with a
 * matching central directory and end-of-central-directory record. An empty
 * `files` array produces a valid (if trivial) empty archive. Never
 * mutates its input.
 */
export function buildZip(files) {
  const enc = new TextEncoder();
  const localChunks = [];
  const centralChunks = [];
  let offset = 0;

  for (const f of files) {
    const nameBytes = enc.encode(f.path);
    const data = f.bytes instanceof Uint8Array ? f.bytes : new Uint8Array(f.bytes);
    const crc = crc32(data);
    const size = data.length;

    const localHeader = concatBytes([
      u32(0x04034b50), // local file header signature
      u16(20), // version needed to extract
      u16(0), // general purpose bit flag
      u16(0), // compression method: 0 = STORE
      u16(DOS_TIME),
      u16(DOS_DATE),
      u32(crc),
      u32(size), // compressed size == uncompressed size (STORE)
      u32(size), // uncompressed size
      u16(nameBytes.length),
      u16(0), // extra field length
    ]);
    const localEntry = concatBytes([localHeader, nameBytes, data]);
    localChunks.push(localEntry);

    const centralHeader = concatBytes([
      u32(0x02014b50), // central file header signature
      u16(20), // version made by
      u16(20), // version needed to extract
      u16(0), // general purpose bit flag
      u16(0), // compression method
      u16(DOS_TIME),
      u16(DOS_DATE),
      u32(crc),
      u32(size),
      u32(size),
      u16(nameBytes.length),
      u16(0), // extra field length
      u16(0), // file comment length
      u16(0), // disk number start
      u16(0), // internal file attributes
      u32(0), // external file attributes
      u32(offset), // relative offset of local header
    ]);
    centralChunks.push(concatBytes([centralHeader, nameBytes]));

    offset += localEntry.length;
  }

  const centralDir = concatBytes(centralChunks);
  const centralDirOffset = offset;

  const eocd = concatBytes([
    u32(0x06054b50), // end of central directory signature
    u16(0), // number of this disk
    u16(0), // disk where central directory starts
    u16(files.length), // number of central directory records on this disk
    u16(files.length), // total number of central directory records
    u32(centralDir.length),
    u32(centralDirOffset),
    u16(0), // comment length
  ]);

  return concatBytes([...localChunks, centralDir, eocd]);
}
