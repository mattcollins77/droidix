#!/usr/bin/env node
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: JS test suite entry point.
//
//   node tools/configurator/tests/run.mjs
//
// Discovers every tests/test_*.mjs file (sorted, so output order is
// deterministic), imports each one (each test file runs its own top-level
// assertions and prints its own "OK (<n> assertions)" line via helper.mjs's
// createHarness(), mirroring tests/helper.lua's t.done() on the Lua side),
// and reports a pass/fail summary. Any test file is also independently
// runnable on its own (`node tools/configurator/tests/test_codec.mjs`) for
// dev convenience -- same convention as the Lua suite's `tests/test_*.lua`.
import { readdirSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const files = readdirSync(__dirname)
  .filter((f) => f.startsWith("test_") && f.endsWith(".mjs"))
  .sort();

if (files.length === 0) {
  console.error("run.mjs: no test_*.mjs files found in " + __dirname);
  process.exit(1);
}

let failed = 0;
for (const file of files) {
  console.log(`== ${file} ==`);
  try {
    await import(pathToFileURL(path.join(__dirname, file)).href);
  } catch (e) {
    failed++;
    console.error(`FAILED: ${file}`);
    console.error(e && e.stack ? e.stack : e);
  }
}

console.log("");
if (failed > 0) {
  console.error(`${failed} of ${files.length} test file(s) FAILED`);
  process.exit(1);
}
console.log(`All ${files.length} test files passed.`);
