// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/images.mjs: custom image buttons' pure logic (Task 3,
// 2026-08-04-droidix-protocol-v2, addendum 3, spec §1c) -- filename
// sanitize/uniqueness, recommended size math, the stretch/keep-aspect
// import-rect decision, and the referenced-vs-stored diff Save's warning
// uses. No canvas/Image anywhere here (those live in app.mjs, browser-only,
// see tests/e2e-notes.md) -- every function under test takes/returns plain
// numbers/strings/objects.
import { createHarness } from "./helper.mjs";
import {
  sanitizeImageFilename,
  uniqueImageFilename,
  recommendedImageSize,
  fitImportRect,
  referencedImageFilenames,
  missingImages,
} from "../lib/images.mjs";

const t = createHarness();

// ---- sanitizeImageFilename ------------------------------------------------
{
  t.eq(sanitizeImageFilename("logo.png"), "logo.png", "a plain already-safe .png name round-trips unchanged");
  t.eq(sanitizeImageFilename("My Logo (final).jpg"), "My_Logo__final_.png", "non-alnum bytes become '_', extension always normalizes to .png regardless of source format");
  t.eq(sanitizeImageFilename("weird.name.with.dots.webp"), "weird_name_with_dots.png", "only the LAST '.' is treated as the extension separator -- earlier dots in the base are sanitized like any other byte");
  t.eq(sanitizeImageFilename("café.png"), "caf__.png", "byte-parity: one '_' per UTF-8 byte of a multi-byte character, not one per character (same rule as fileio.mjs's sanitizeModelName)");
  t.eq(sanitizeImageFilename("***.png"), "___.png", "every non-alnum byte becomes its own '_' -- a symbols-only base is still non-empty, just all underscores");
  t.eq(sanitizeImageFilename("noext"), "noext.png", "a name with no extension at all still gets .png appended");
  t.eq(sanitizeImageFilename(".hidden"), "_hidden.png", "a leading-dot name (dot at index 0) is NOT treated as an extension separator (dot>0 check) -- the whole thing is the base");
  t.eq(sanitizeImageFilename(""), "image.png", "a genuinely empty base (empty filename) falls back to 'image', never a bare '.png'");
  t.eq(sanitizeImageFilename(undefined), "image.png", "a non-string name is treated as empty, falls back to 'image.png'");
}

// ---- uniqueImageFilename ---------------------------------------------------
{
  t.eq(uniqueImageFilename("logo.png", []), "logo.png", "a free name is returned unchanged");
  t.eq(uniqueImageFilename("logo.png", ["logo.png"]), "logo-2.png", "first collision gets a -2 suffix");
  t.eq(uniqueImageFilename("logo.png", ["logo.png", "logo-2.png"]), "logo-3.png", "fills the first free suffix, not just past the max");
  t.eq(uniqueImageFilename("logo.png", ["logo.png", "logo-3.png"]), "logo-2.png", "a gap (logo-2 free even though logo-3 is taken) is filled first");
  t.eq(uniqueImageFilename("noext", []), "noext", "sanity: a free extensionless name is returned untouched too");
  t.eq(uniqueImageFilename("noext", ["noext"]), "noext-2", "a colliding extensionless name still gets a -2 suffix (no '.ext' to preserve)");
}

// ---- recommendedImageSize --------------------------------------------------
{
  // gridConsts.BEZEL_INSET is 3 (data/generated.mjs) -- matches
  // components.lua's drawImageButton fx/fy/fw/fh math exactly.
  const size = recommendedImageSize({ x: 0, y: 0, w: 100, h: 60 });
  t.eq(size.w, 94, "recommendedImageSize narrows w by 2*BEZEL_INSET (100 - 2*3)");
  t.eq(size.h, 54, "recommendedImageSize narrows h by 2*BEZEL_INSET (60 - 2*3)");
}
{
  const size = recommendedImageSize({ x: 0, y: 0, w: 4, h: 4 });
  t.ok(size.w >= 0 && size.h >= 0, "recommendedImageSize never goes negative for a pathologically small rect");
}

// ---- fitImportRect ----------------------------------------------------
{
  const r = fitImportRect(200, 100, 94, 54, "stretch");
  t.deepEq(r, { dx: 0, dy: 0, dw: 94, dh: 54 }, "stretch mode fills the whole destination canvas exactly, ignoring source aspect ratio");
}
{
  // Source is wider-than-tall (2:1); dest is roughly square-ish (94x54,
  // ~1.74:1) -- width is the constraining dimension.
  const r = fitImportRect(200, 100, 94, 54, "keep-aspect");
  t.eq(r.dw, 94, "keep-aspect: width fills the destination when width is the binding constraint");
  t.eq(r.dh, 47, "keep-aspect: height scales proportionally (100 * (94/200) = 47)");
  t.eq(r.dx, 0, "keep-aspect: no horizontal letterbox when width is the binding constraint");
  t.eq(r.dy, 4, "keep-aspect: vertical letterbox centers the shorter image ((54-47)/2 rounds to 4)");
}
{
  // Source is taller-than-wide; height becomes the binding constraint.
  const r = fitImportRect(50, 100, 94, 54, "keep-aspect");
  t.eq(r.dh, 54, "keep-aspect: height fills the destination when height is the binding constraint");
  t.eq(r.dw, 27, "keep-aspect: width scales proportionally (50 * (54/100) = 27)");
  t.eq(r.dy, 0, "keep-aspect: no vertical letterbox when height is the binding constraint");
  t.ok(r.dx > 0, "keep-aspect: horizontal letterbox centers the narrower image");
}
{
  const r = fitImportRect(0, 0, 40, 40, "keep-aspect");
  t.deepEq(r, { dx: 0, dy: 0, dw: 40, dh: 40 }, "degenerate (zero) source dimensions fall back to filling the destination rather than NaN/zero output");
}
{
  const r = fitImportRect(40, 40, 40, 40); // mode omitted
  t.eq(r.dw, 40, "an omitted mode defaults to the keep-aspect branch, not stretch");
}

// ---- referencedImageFilenames ----------------------------------------------
{
  const cfg = {
    commands: [
      { id: "a", image: "logo.png" },
      { id: "b", image: "" }, // empty string: not a real reference
      { id: "c" }, // no image field at all
      { id: "d", image: "logo.png" }, // duplicate -- listed once
      { id: "e", image: "second.png" },
    ],
  };
  t.deepEq(referencedImageFilenames(cfg), ["logo.png", "second.png"], "referencedImageFilenames dedupes, skips empty/absent, preserves first-appearance order");
}
{
  t.deepEq(referencedImageFilenames({ commands: [] }), [], "no commands: no referenced images");
  t.deepEq(referencedImageFilenames({}), [], "missing cfg.commands entirely: no referenced images, no crash");
}

// ---- missingImages ----------------------------------------------------
{
  const cfg = { commands: [{ id: "a", image: "logo.png" }, { id: "b", image: "missing.png" }] };
  t.deepEq(missingImages(cfg, ["logo.png"]), ["missing.png"], "missingImages lists only referenced-but-not-in-store filenames");
  t.deepEq(missingImages(cfg, ["logo.png", "missing.png"]), [], "every referenced image present in the store: no warning");
  t.deepEq(missingImages(cfg, []), ["logo.png", "missing.png"], "an empty store: every referenced image is missing");
}
{
  t.deepEq(missingImages({ commands: [] }, ["unused.png"]), [], "no references at all: nothing missing, regardless of store contents");
}

t.done();
