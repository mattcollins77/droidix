// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for index.html itself (the DEV/SOURCE page, NOT the built
// ../configurator.html -- see that file's own header comment and
// test_build_drift.mjs for the build-artifact side of this pair): a cheap
// regression guard against the exact bug this test was added for -- the
// page's own `<script type="module" src="...">` tag pointing at a path
// that doesn't exist on disk (silently 404s in the browser, so the page
// never boots, with no error surfaced anywhere build.mjs or the other
// suites would catch -- build.mjs only checks the tag's TEXT against its
// own moduleTagRe, never that the `src` it names actually resolves to a
// real file). Parses the tag with a regex (same shape as build.mjs's own
// moduleTagRe, deliberately looser here since this test's job is "does the
// path resolve", not "does build.mjs's exact expected string still match"),
// resolves `src` relative to index.html's own directory (same convention
// as a browser's own module resolution for a relative script src), and
// fs.statSync()s it.
import { readFileSync, statSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { createHarness } from "./helper.mjs";

const t = createHarness();
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const indexPath = path.join(__dirname, "..", "index.html");
const indexHtml = readFileSync(indexPath, "utf8");

const m = /<script\s+type="module"\s+src="([^"]+)"><\/script>/.exec(indexHtml);
t.ok(m !== null, "index.html contains a <script type=\"module\" src=\"...\"> tag");

if (m) {
  const src = m[1];
  const resolved = path.resolve(path.dirname(indexPath), src);
  let exists = true;
  try {
    statSync(resolved);
  } catch {
    exists = false;
  }
  t.ok(exists, `index.html's module src "${src}" resolves to an existing file (${resolved}) -- a stale/wrong path here 404s silently in the browser and the dev page never boots`);
}

t.done();
