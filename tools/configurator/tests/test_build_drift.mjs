// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for build.mjs: proves the committed ../configurator.html (the
// double-click-to-open deliverable) is exactly what a fresh
// `node build.mjs` produces from the CURRENT index.html + lib/*.mjs +
// data/*.mjs on disk right now -- same "regenerate to a scratch location,
// byte-diff against the committed file" pattern
// tests/test_configurator_fixtures.lua's own drift test uses for
// data/generated.mjs (Task 1), just for the single-file build instead of
// the generated data snapshot. A failure here means someone edited
// index.html or a lib/*.mjs file without re-running
// `node tools/configurator/build.mjs` and committing the result.
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createHarness } from "./helper.mjs";
import { buildHtml } from "../build.mjs";

const t = createHarness();
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const committedPath = path.join(__dirname, "..", "..", "configurator.html");

const built = buildHtml();

// Write to an actual temp file (not just an in-memory string compare) so
// this test also proves the CLI's own write path -- writeFileSync/
// readFileSync round-trip -- doesn't itself introduce any encoding drift.
const scratchDir = mkdtempSync(path.join(tmpdir(), "droidix-configurator-build-"));
const scratchPath = path.join(scratchDir, "configurator.html");
writeFileSync(scratchPath, built, "utf8");

const committed = readFileSync(committedPath, "utf8");
const rebuilt = readFileSync(scratchPath, "utf8");

t.eq(
  rebuilt,
  committed,
  "tools/configurator.html byte-matches a fresh `node tools/configurator/build.mjs` run -- regenerate and commit both if this fails"
);

// A couple of cheap sanity checks on the built artifact itself, independent
// of the byte-identity check above (these would also catch "the committed
// file itself is stale AND wrong", not just "stale").
t.ok(built.includes('<canvas id="canvas">'), "sanity: the built page still contains the preview canvas element");
t.ok(built.includes("NS.app = (function"), "sanity: the built page inlines the app entry-point module");
t.ok(!/<script[^>]+type=["']module["']/.test(built), "sanity: no ES module script tag survives the build (blocked over file://)");
t.ok(!/^\s*(import|export)\s/m.test(built.replace(/<style>[\s\S]*?<\/style>/, "")), "sanity: no bare import/export statement survives the build");

// The built page's inline script must actually PARSE as plain (non-module)
// JavaScript. Byte-identity alone shipped a broken artifact once: an ES
// import rename (`X as Y`) was inlined verbatim into a destructuring
// pattern -- a SyntaxError the browser hit at load ("Unexpected identifier
// 'as'", configurator stuck at "Loading…") while every suite stayed green
// because nothing ever parsed the artifact. `new Function` parses without
// executing (no DOM needed) and throws on any syntax error.
{
  // Strip HTML comments first: the page's own dev-notes comment mentions
  // "<script>" in prose, which would otherwise start a bogus match.
  const withoutComments = built.replace(/<!--[\s\S]*?-->/g, "");
  const scripts = [...withoutComments.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
  t.ok(scripts.length >= 1, "artifact parse check: found the inline script block(s)");
  for (let i = 0; i < scripts.length; i++) {
    let parseError = null;
    try {
      new Function(scripts[i]);
    } catch (e) {
      parseError = e;
    }
    t.ok(parseError === null,
      "artifact parse check: inline script block " + i + " parses as plain JS" +
      (parseError ? " -- " + parseError.message : ""));
  }
}

t.done();
