#!/usr/bin/env node
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: single-file build (Task 2,
// 2026-08-04-droidix-configurator).
//
//   node tools/configurator/build.mjs [outPath]
//
// Why this exists: index.html loads lib/app.mjs (and everything it
// transitively `import`s) as real ES modules -- correct for editing and for
// serving over a local static server, but Chrome/Edge/Firefox all refuse a
// bare `<script type="module">` fetched from a file:// URL (no origin to
// satisfy the module loader's CORS check), and "run a local server" is
// friction for what's meant to be a double-click-to-open tool. Rather than
// duplicating logic between an ES-module source tree and a hand-maintained
// standalone file (drifts silently), this script mechanically INLINES the
// same source files index.html already loads into one plain, non-module
// <script> -- `node tests/configurator/build.mjs` regenerates the
// committed ../configurator.html from index.html + lib/*.mjs + data/*.mjs
// deterministically; test_build_drift.mjs fails the suite if the committed
// file and a fresh build ever disagree.
//
// Transform, per module file (MANIFEST order below, a manual dependency
// list -- these modules have no import cycles, so a fixed order is enough,
// no graph-sort needed):
//   1. `import { a, b } from "SPEC";` (single- or multi-line brace list) ->
//      `const { a, b } = NS.<ns>;`, where NS is one shared plain object and
//      <ns> is the imported module's own namespace key (SPEC resolved
//      relative to the importING file's own directory, then matched
//      against every MANIFEST entry's absolute path).
//   2. `import * as x from "SPEC";` -> `const x = NS.<ns>;` (app.mjs's own
//      `import * as render from "./render.mjs"`).
//   3. `export function NAME`/`export const NAME` (top-level only, start of
//      line) -> `function NAME`/`const NAME`, and NAME is collected.
//   4. The whole transformed body is wrapped in its own IIFE assigned to
//      `NS.<ns>`, `return`ing every collected NAME -- each module keeps its
//      OWN scope (so e.g. model.mjs's internal `err()` helper can't collide
//      with some other module's own same-named internal helper) and reads
//      its dependencies only through NS.<theirNs>.<name>, exactly mirroring
//      what its own `import` used to name.
// index.html's `<script type="module" src="./lib/app.mjs"></script>` tag is
// replaced with a single `<script>` containing `const NS = {};` followed by
// every wrapped module, in MANIFEST order (app.mjs, the entry point, last
// -- it runs its own top-level DOM-wiring code immediately, same as it does
// today under a real module load).
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// Dependency order: every entry's own imports must resolve to an ns that's
// ALREADY been defined earlier in this list (no forward references at
// script-execution time -- each module's IIFE runs top-to-bottom).
const MANIFEST = [
  { file: "data/generated.mjs", ns: "generated" },
  // Icon artwork (2026-08-05): mask PNGs as data URIs + the emoji
  // slug->character map, so the single-file build draws real icons offline.
  { file: "data/icons.mjs", ns: "icons" },
  { file: "data/emoji.mjs", ns: "emoji" },
  { file: "lib/codec.mjs", ns: "codec" },
  { file: "lib/geometry.mjs", ns: "geometry" },
  { file: "lib/model.mjs", ns: "model" },
  { file: "lib/editor.mjs", ns: "editor" },
  { file: "lib/render.mjs", ns: "render" },
  { file: "lib/zip.mjs", ns: "zip" },
  { file: "lib/fileio.mjs", ns: "fileio" },
  { file: "lib/images.mjs", ns: "images" },
  { file: "lib/idb.mjs", ns: "idb" },
  { file: "lib/session.mjs", ns: "session" },
  { file: "lib/library.mjs", ns: "library" },
  { file: "lib/deployplan.mjs", ns: "deployplan" },
  { file: "lib/deploy.mjs", ns: "deploy" },
  { file: "lib/app.mjs", ns: "app" },
];

function absPath(relFile) {
  return path.resolve(__dirname, relFile);
}

function nsForAbsPath(target) {
  const entry = MANIFEST.find((m) => absPath(m.file) === target);
  if (!entry) {
    throw new Error(`build.mjs: import resolves to a file not in MANIFEST: ${target}`);
  }
  return entry.ns;
}

function resolveSpecToNs(currentAbsFile, spec) {
  const target = path.resolve(path.dirname(currentAbsFile), spec);
  return nsForAbsPath(target);
}

function rewriteImports(src, currentAbsFile) {
  src = src.replace(/import\s*\*\s*as\s+(\w+)\s*from\s*["']([^"']+)["'];?/g, (_m, varName, spec) => {
    const ns = resolveSpecToNs(currentAbsFile, spec);
    return `const ${varName} = NS.${ns};`;
  });
  src = src.replace(/import\s*\{([\s\S]*?)\}\s*from\s*["']([^"']+)["'];?/g, (_m, names, spec) => {
    const ns = resolveSpecToNs(currentAbsFile, spec);
    const cleaned = names
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean)
      // ES import renames (`X as Y`) must become destructuring renames
      // (`X: Y`) — keeping `as` is a SyntaxError in a plain script, which
      // shipped once as a stuck-at-"Loading…" configurator (2026-08-05).
      // test_build_drift.mjs now syntax-parses the built artifact to make
      // this class of bug unshippable.
      .map((s) => s.replace(/^(\w+)\s+as\s+(\w+)$/, "$1: $2"))
      .join(", ");
    return `const { ${cleaned} } = NS.${ns};`;
  });
  return src;
}

function stripExportsAndCollect(src) {
  const names = [];
  // `export async function NAME` (Task 3's fileio.mjs/deploy.mjs -- every
  // File System Access / IndexedDB call is naturally async) as well as
  // plain `export function NAME`, in one pass: the `async `/`function`
  // split has to stay a single capturing group each side of `function` or
  // the async keyword is left dangling ("async function NAME" without its
  // leading "export " is still valid, so this isn't strictly required for
  // correctness, just for the "no export/import survives" sanity check
  // below to have a single, easy-to-read rule for the whole file).
  src = src.replace(/^export (async function|function) (\w+)/gm, (_m, kind, name) => {
    names.push(name);
    return `${kind} ${name}`;
  });
  src = src.replace(/^export const (\w+)/gm, (_m, name) => {
    names.push(name);
    return `const ${name}`;
  });
  src = src.replace(/^export class (\w+)/gm, (_m, name) => {
    names.push(name);
    return `class ${name}`;
  });
  return { src, names };
}

function buildModule(entry) {
  const file = absPath(entry.file);
  const raw = readFileSync(file, "utf8");
  const imported = rewriteImports(raw, file);
  const { src, names } = stripExportsAndCollect(imported);
  if (/^\s*import\s/m.test(src) || /^\s*export\s/m.test(src)) {
    throw new Error(`build.mjs: ${entry.file} still has an unrewritten import/export after transform -- check its syntax against build.mjs's supported patterns`);
  }
  const uniqueNames = [...new Set(names)];
  return `NS.${entry.ns} = (function () {\n"use strict";\n${src}\nreturn { ${uniqueNames.join(", ")} };\n})();\n`;
}

/**
 * buildHtml() -> string
 * The full ../configurator.html contents, computed fresh from index.html +
 * every MANIFEST module currently on disk. Pure function of repo state (no
 * side effects, doesn't write anything) -- both this script's CLI entry
 * point and test_build_drift.mjs call this directly.
 */
export function buildHtml() {
  const indexPath = absPath("index.html");
  const indexHtml = readFileSync(indexPath, "utf8");

  const scriptBody = ["const NS = {};", ...MANIFEST.map(buildModule)].join("\n");
  const inlineScript = `<script>\n${scriptBody}</script>`;

  const moduleTagRe = /<script type="module" src="\.\/lib\/app\.mjs"><\/script>/;
  if (!moduleTagRe.test(indexHtml)) {
    throw new Error('build.mjs: index.html no longer contains the expected <script type="module" src="./lib/app.mjs"></script> tag to replace');
  }
  const out = indexHtml.replace(moduleTagRe, inlineScript);

  if (/<script type=["']module["']/.test(out)) {
    throw new Error("build.mjs: built output still contains a module script tag (would fail to load over file://)");
  }
  return out;
}

const isMain = process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url;
if (isMain) {
  const outPath = process.argv[2] ? path.resolve(process.argv[2]) : absPath("../configurator.html");
  writeFileSync(outPath, buildHtml(), "utf8");
  console.log(`build.mjs: wrote ${outPath}`);
}
