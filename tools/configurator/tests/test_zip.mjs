// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/zip.mjs: proves buildZip() produces a structurally
// correct STORE-only ZIP by parsing its own output back with a small,
// independent reader written right here (deliberately NOT reusing any of
// zip.mjs's own byte-packing helpers -- a bug that miscounts an offset the
// same wrong way in both buildZip() and a shared reader would slip past a
// test that shares code with the thing under test). See this task's report
// for a second, external cross-check: piping buildZip() output through the
// real `unzip -t`/`unzip -l` in a scratch directory.
import { createHarness } from "./helper.mjs";
import { buildZip, crc32 } from "../lib/zip.mjs";

const t = createHarness();
const enc = new TextEncoder();
const dec = new TextDecoder();

function readU16(bytes, off) {
  return bytes[off] | (bytes[off + 1] << 8);
}
function readU32(bytes, off) {
  return (bytes[off] | (bytes[off + 1] << 8) | (bytes[off + 2] << 16) | (bytes[off + 3] << 24)) >>> 0;
}

// Minimal independent ZIP reader: locate the end-of-central-directory
// record (our own writer never emits an archive comment, so it's always
// exactly the last 22 bytes -- a general-purpose reader would need to scan
// backward for the signature instead, unneeded here), walk the central
// directory it points at, then resolve each entry's actual file data via
// its own local header.
function readZip(bytes) {
  const eocdOff = bytes.length - 22;
  t.eq(readU32(bytes, eocdOff), 0x06054b50, "EOCD signature at the expected fixed (no-comment) offset");
  const totalEntries = readU16(bytes, eocdOff + 10);
  const cdSize = readU32(bytes, eocdOff + 12);
  const cdOffset = readU32(bytes, eocdOff + 16);

  const entries = [];
  let p = cdOffset;
  for (let i = 0; i < totalEntries; i++) {
    t.eq(readU32(bytes, p), 0x02014b50, `central directory signature at entry ${i}`);
    const method = readU16(bytes, p + 10);
    const crc = readU32(bytes, p + 16);
    const compSize = readU32(bytes, p + 20);
    const uncompSize = readU32(bytes, p + 24);
    const nameLen = readU16(bytes, p + 28);
    const extraLen = readU16(bytes, p + 30);
    const commentLen = readU16(bytes, p + 32);
    const localOffset = readU32(bytes, p + 42);
    const name = dec.decode(bytes.slice(p + 46, p + 46 + nameLen));
    entries.push({ name, method, crc, compSize, uncompSize, localOffset });
    p += 46 + nameLen + extraLen + commentLen;
  }
  t.eq(p, cdOffset + cdSize, "central directory records exactly fill the announced cdSize");

  for (const e of entries) {
    const lp = e.localOffset;
    t.eq(readU32(bytes, lp), 0x04034b50, `local file header signature for ${e.name}`);
    const lNameLen = readU16(bytes, lp + 26);
    const lExtraLen = readU16(bytes, lp + 28);
    const dataStart = lp + 30 + lNameLen + lExtraLen;
    e.data = bytes.slice(dataStart, dataStart + e.compSize);
  }
  return entries;
}

// ---- crc32() against the standard CRC-32/ISO-HDLC check value -----------
t.eq(crc32(enc.encode("123456789")), 0xcbf43926, 'crc32("123456789") matches the standard CRC-32 check value');
t.eq(crc32(new Uint8Array(0)), 0, "crc32 of empty input is 0");

// ---- buildZip() round-trip via the independent reader above -------------
const files = [
  { path: "droidix/main.lua", bytes: enc.encode('return "hello \\"world\\"\\n"') },
  { path: "droidix/icons/gear-32.png", bytes: new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0, 1, 2, 3, 250, 251, 252, 253]) },
  { path: "droidix/cfg_default.lua", bytes: enc.encode("{\n}") },
  { path: "droidix/empty.lua", bytes: new Uint8Array(0) },
];

const zipBytes = buildZip(files);
t.ok(zipBytes instanceof Uint8Array, "buildZip() returns a Uint8Array");

const entries = readZip(zipBytes);
t.eq(entries.length, files.length, "archive contains exactly the given files, no more/fewer");

for (const f of files) {
  const e = entries.find((x) => x.name === f.path);
  t.ok(e, `entry present for ${f.path}`);
  t.eq(e.method, 0, `${f.path}: STORE method (0), no compression`);
  t.eq(e.crc, crc32(f.bytes), `${f.path}: CRC-32 matches our own crc32() of the input bytes`);
  t.eq(e.compSize, f.bytes.length, `${f.path}: compressed size == uncompressed size (STORE)`);
  t.eq(e.uncompSize, f.bytes.length, `${f.path}: uncompressed size correct`);
  t.deepEq(Array.from(e.data), Array.from(f.bytes), `${f.path}: stored bytes are byte-identical to the input`);
}

// ---- determinism: same input -> byte-identical output -------------------
const zipBytesAgain = buildZip(files);
t.deepEq(Array.from(zipBytesAgain), Array.from(zipBytes), "buildZip() is deterministic (fixed DOS date/time, no wall-clock)");

// ---- empty archive --------------------------------------------------------
{
  const empty = buildZip([]);
  const entries2 = readZip(empty);
  t.eq(entries2.length, 0, "an empty file list produces a valid (parseable) empty archive");
}

// ---- buildZip() never mutates its input ----------------------------------
{
  const before = JSON.stringify(files.map((f) => f.path));
  buildZip(files);
  t.eq(JSON.stringify(files.map((f) => f.path)), before, "buildZip() doesn't mutate the files array/entries it's given");
}

t.done();
