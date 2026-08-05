// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: custom image buttons -- pure logic (Task 3,
// 2026-08-04-droidix-protocol-v2, addendum 3, spec §1c). Everything about
// "what filename should this upload be stored under", "what size should we
// resize it to", and "which grid-command math produces that recommended
// size" lives here, pure and node-tested (tests/test_images.mjs) -- the
// actual canvas resize (drawImage onto an offscreen canvas, reading a File
// via an <img>/createImageBitmap) is a thin BROWSER-ONLY adapter in
// app.mjs, same pure/adapter split as fileio.mjs/deploy.mjs (see those
// files' own header comments).
//
// No window/document/canvas APIs anywhere in this file -- loadable by both
// the page and node.
import { sanitizeAsciiBytes } from "./fileio.mjs";
import { gridConsts } from "../data/generated.mjs";

/**
 * sanitizeImageFilename(name) -> string
 * The stored filename for an uploaded image: the byte-parity `%W`->`_`
 * rule (fileio.mjs's sanitizeAsciiBytes -- see its own comment; spec:
 * "Filename sanitized... byte-parity rule reuse") applied to the ORIGINAL
 * filename's own base name (extension stripped first, so a literal "." in
 * "my.icon.png" doesn't itself get replaced), always re-suffixed `.png` --
 * the configurator always re-encodes an uploaded image to PNG via canvas
 * (spec: "resizes via canvas, stores the PNG in-app"), regardless of the
 * source file's own format, so the STORED filename is always `....png`
 * even when the upload was a `.jpg`/`.webp`/etc. A base that sanitizes to
 * "" (e.g. the source had no usable filename at all, or was pure symbols)
 * falls back to "image" so the result is never a bare ".png".
 */
export function sanitizeImageFilename(name) {
  const raw = typeof name === "string" ? name : "";
  const dot = raw.lastIndexOf(".");
  const base = dot > 0 ? raw.slice(0, dot) : raw;
  const sanitized = sanitizeAsciiBytes(base);
  return (sanitized === "" ? "image" : sanitized) + ".png";
}

/**
 * uniqueImageFilename(name, existing) -> string
 * `name` (already sanitizeImageFilename()'d) made unique against `existing`
 * (an iterable of filenames already in the in-memory image store): the
 * name itself if free, else `<base>-2.png`, `<base>-3.png`, ... -- the
 * first suffix not already taken (same "first free N" idiom as editor.mjs's
 * nextCommandId). Lets a second upload for a DIFFERENT command reuse a
 * visually-identical original filename (e.g. two different "icon.png"
 * uploads) without silently overwriting the first one's stored bytes.
 */
export function uniqueImageFilename(name, existing) {
  const used = new Set(existing);
  if (!used.has(name)) return name;
  const dot = name.lastIndexOf(".");
  const base = dot > 0 ? name.slice(0, dot) : name;
  const ext = dot > 0 ? name.slice(dot) : "";
  let n = 2;
  while (used.has(`${base}-${n}${ext}`)) n++;
  return `${base}-${n}${ext}`;
}

/**
 * recommendedImageSize(rect) -> {w, h}
 * The EXACT pixel size (integers) an image uploaded for a button/slider at
 * pixel rect `rect` (e.g. geometry.mjs's cellRect() output for the
 * command's own at/w/h span) should be resized to -- the same
 * BEZEL_INSET-narrowed "face interior" rect components.lua's own
 * drawImageButton draws into (rect shrunk by gridConsts.BEZEL_INSET on
 * every side), so the stored PNG needs no further on-robot scaling at all
 * (lcd.drawBitmap still fits/letterboxes it defensively, but a
 * recommended-size upload should already match 1:1). Never negative
 * (clamped to >= 0, matching drawImageButton's own fw/fh floor).
 */
export function recommendedImageSize(rect) {
  const inset = gridConsts.BEZEL_INSET;
  return {
    w: Math.max(0, Math.round(rect.w - 2 * inset)),
    h: Math.max(0, Math.round(rect.h - 2 * inset)),
  };
}

/**
 * fitImportRect(srcW, srcH, dstW, dstH, mode) -> {dx, dy, dw, dh}
 * The destination-canvas draw rect for importing a `srcW`x`srcH` source
 * image onto a `dstW`x`dstH` canvas (the recommendedImageSize() target) --
 * app.mjs's own canvas resize step draws the source image into exactly
 * this rect (`ctx.drawImage(img, 0, 0, srcW, srcH, dx, dy, dw, dh)`) and
 * nowhere else, so this function is the ENTIRE resize decision, pure and
 * testable without a real canvas/Image.
 *   - mode === "stretch": fills the WHOLE destination canvas (dx=dy=0,
 *     dw=dstW, dh=dstH) -- may distort the source's own aspect ratio
 *     (spec: "Stretch-to-fit").
 *   - anything else (the "keep-aspect" default): scales the source to the
 *     LARGEST size that fits entirely inside dstW x dstH preserving its own
 *     aspect ratio, centered -- the leftover canvas area outside that rect
 *     is left untouched (transparent, since app.mjs clears the canvas
 *     first), so the hull shows through those bars at render time (spec:
 *     "Keep-aspect on import").
 * Degenerate src dimensions (<= 0) fall back to stretch (no aspect ratio to
 * preserve) rather than producing a zero-size/NaN rect.
 */
export function fitImportRect(srcW, srcH, dstW, dstH, mode) {
  if (mode === "stretch" || !(srcW > 0) || !(srcH > 0)) {
    return { dx: 0, dy: 0, dw: dstW, dh: dstH };
  }
  const scale = Math.min(dstW / srcW, dstH / srcH);
  const dw = Math.round(srcW * scale);
  const dh = Math.round(srcH * scale);
  return { dx: Math.round((dstW - dw) / 2), dy: Math.round((dstH - dh) / 2), dw, dh };
}

/**
 * referencedImageFilenames(cfg) -> string[]
 * Every distinct, non-empty `image` filename referenced by cfg.commands, in
 * first-appearance order -- pure scan, no store/deploy knowledge. Used both
 * by missingImages() (below) and by app.mjs's Deploy/Download-bundle flow
 * (which needs to know WHICH store entries to actually ship).
 */
export function referencedImageFilenames(cfg) {
  const out = [];
  const seen = new Set();
  const commands = cfg && Array.isArray(cfg.commands) ? cfg.commands : [];
  for (const c of commands) {
    if (c && typeof c.image === "string" && c.image !== "" && !seen.has(c.image)) {
      seen.add(c.image);
      out.push(c.image);
    }
  }
  return out;
}

/**
 * missingImages(cfg, storeFilenames) -> string[]
 * Every filename referencedImageFilenames(cfg) names that ISN'T present in
 * `storeFilenames` (an iterable of filenames currently in the in-memory
 * image store) -- the exact set Save should warn about (spec addendum 3:
 * "Save-of-cfg alone warns if referenced images aren't yet deployed" -- in
 * this configurator's terms, "aren't in the in-memory store this session",
 * since Save only ever writes the .lua text, never image bytes; Deploy/
 * Download bundle are what actually ship images/ -- see deploy.mjs's own
 * `images` param). Order matches referencedImageFilenames()'s own
 * first-appearance order.
 */
export function missingImages(cfg, storeFilenames) {
  const have = new Set(storeFilenames);
  return referencedImageFilenames(cfg).filter((f) => !have.has(f));
}
