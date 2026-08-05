// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: canvas preview renderer (Task 2,
// 2026-08-04-droidix-configurator; protocol v2 parity, Task 3,
// 2026-08-04-droidix-protocol-v2). Draws the logical 784x426 "tool zone"
// (tools/mockup.py's own draw_redesign(784, 426, ...) size -- the approved
// visual reference, tools/mockups/redesign-tool.png) into a 2D canvas
// context, composited the SAME way the real Lua renderer does: bezel ->
// face (+dim when state-off) -> gloss band -> seat line (state-engaged) ->
// icon/label -- OR image (replaces bezel/face/gloss entirely) -- per
// scripts/droidix/ui/components.lua's CP.drawButton, CP.drawSliderTrack,
// CP.drawLabelMarker, CP.drawStatusStrip, CP.drawGear (read line-by-line
// while writing this file). Every color comes from data/generated.mjs's
// `palette`/`faces` (the generator's snapshot of ui/theme.lua's
// TH.palette()) -- never a hand-typed hex here.
//
// Protocol v2 (Task 2b/3, spec §5b): the bottom tab rail is GONE -- content
// area is the window minus the header ONLY, and the header itself gains a
// current-page-name slot (CP.pageNameRect/CP.drawStatusStrip's own Lua
// counterpart) plus up to 3 statusItems label+value cells. CP.drawTabRail/
// railTabs() are DELETED here too (not legacy-kept -- nothing in this
// module or app.mjs calls them once the click-to-cycle page-name hotspot
// replaces the old per-tab click routing, mirroring components.lua's own
// "deleted, not legacy-marked" treatment of CP.drawTabRail itself).
//
// A handful of small layout constants (gloss band height/inset, seat-line
// geometry, status-strip segment/signal/chip/page-name/status-cell
// geometry, label-marker underline, image pressed-border width, ...) are
// NOT part of generated.mjs's curated `gridConsts` (that list is scoped to
// what geometry.mjs/model.mjs need for VALIDATION, not chrome painting) --
// they're hardcoded below in `TH`, mirroring ui/theme.lua's own same-named
// constants verbatim (each commented with its Lua source). These are
// presentation-only: getting one wrong changes how the preview LOOKS, never
// what a saved config validates as, so they don't need generator/
// drift-test tracking the way gridConsts/palette/faces do.
//
// This module only touches a CanvasRenderingContext2D it's handed -- no
// other DOM/window API, no state of its own beyond the swappable icon
// drawer below -- so app.mjs (the actual DOM glue: canvas element,
// resize/DPR handling, event wiring, image loading) stays thin, per the
// brief.
import { palette, faces, gridConsts } from "../data/generated.mjs";
import { iconDataUris } from "../data/icons.mjs";
import { emojiChars } from "../data/emoji.mjs";
import { cellRect, gapFor } from "./geometry.mjs";

// Logical preview size: tools/mockup.py's "tool" zone (as opposed to the
// 784x300 "widget" zone) -- the brief's own "784x426 scaled 1x, crisp".
export const W = 784;
export const H = 426;

// ---- palette role aliases (mirrors tools/mockup.py's ALL-CAPS names / ----
// ui/theme.lua's TH.palette() role comments, so the draw functions below
// read against the same names the Lua source and the approved mockup use).
const HULL = palette.bg;
const PANEL = palette.card;
const PANEL_HI = palette.cardPressed;
const STEEL = palette.textDim;
const WHITE = palette.text;
const CAUTION = palette.warn;
const OK = palette.ok;
const ALERT = palette.crit;
const BLUE = palette.blue;
const BEZEL = palette.bezel;
const ACCENT = palette.accent;

// Presentation-only constants, see this file's header comment. Each is
// cited against its ui/theme.lua source name (same literal value).
const TH = {
  GLOSS_FRAC: 38, // TH.GLOSS_FRAC (percent of face height)
  GLOSS_MAX_H: 26, // TH.GLOSS_MAX_H
  GLOSS_INSET: 4, // TH.GLOSS_INSET
  GLOSS_TOP: 3, // TH.GLOSS_TOP
  SEAT_LINE_H: 2, // TH.SEAT_LINE_H
  SEAT_LINE_INSET: 8, // TH.SEAT_LINE_INSET
  SEAT_LINE_BOTTOM: 4, // TH.SEAT_LINE_BOTTOM
  // Protocol v2: the "unconfirmed" (optimistic-only) seat-line variant --
  // wider horizontal inset than the confirmed line's SEAT_LINE_INSET, so it
  // reads visibly shorter. TH.SEAT_LINE_UNCONFIRMED_INSET (theme.lua).
  SEAT_LINE_UNCONFIRMED_INSET: 16,
  BTN_GROUP_GAP: 10, // TH.BTN_GROUP_GAP
  BTN_GROUP_LABEL_H: 18, // TH.BTN_GROUP_LABEL_H
  BTN_GROUP_LABEL_CY: 9, // TH.BTN_GROUP_LABEL_CY
  ICON_PAD: 6, // TH.ICON_PAD
  ICON_SIZE: 32, // TH.ICON_SIZE
  ICON_SIZE_LARGE: 48, // TH.ICON_SIZE_LARGE
  ICON_LARGE_MIN: 110, // TH.ICON_LARGE_MIN
  STRIP_BASELINE_H: 3, // TH.STRIP_BASELINE_H
  STRIP_BATT_X: 12, // TH.STRIP_BATT_X
  STRIP_SEG_W: 101, // TH.STRIP_SEG_W
  STRIP_SEG_H: 14, // TH.STRIP_SEG_H
  SEG_COUNT: 8, // TH.SEG_COUNT
  SEG_GAP: 3, // TH.SEG_GAP
  STRIP_VOLT_GAP: 8, // TH.STRIP_VOLT_GAP
  STRIP_SIGNAL_X: 70, // TH.STRIP_SIGNAL_X
  SIGNAL_BARS: 4, // TH.SIGNAL_BARS
  SIGNAL_BAR_W: 5, // TH.SIGNAL_BAR_W
  SIGNAL_BAR_STEP: 8, // TH.SIGNAL_BAR_STEP
  SIGNAL_BAR_MIN_H: 5, // TH.SIGNAL_BAR_MIN_H
  SIGNAL_BAR_GROWTH: 4, // TH.SIGNAL_BAR_GROWTH
  SIGNAL_BASELINE_DY: 8, // TH.SIGNAL_BASELINE_DY
  CHIP_W: 66, // TH.CHIP_W
  CHIP_H: 20, // TH.CHIP_H
  STRIP_CHIP_MARGIN: 10, // TH.STRIP_CHIP_MARGIN
  GEAR_SIZE: 28, // TH.GEAR_SIZE
  RIVET_R: 2, // TH.RIVET_R
  EDGE_HILITE_H: 1, // TH.EDGE_HILITE_H
  TICK_STEP_PCT: 10, // TH.TICK_STEP_PCT
  SLIDER_PAD: 12, // TH.SLIDER_PAD
  // Protocol v2 (Task 2b, spec §5b): header page-name slot -- TH.PAGE_NAME_GAP/W.
  PAGE_NAME_GAP: 14,
  PAGE_NAME_W: 110,
  // Protocol v2 (addendum, statusItems, spec §3b): TH.STATUS_CELL_*/START_GAP.
  STATUS_CELL_W: 56,
  STATUS_CELL_GAP: 14,
  STATUS_START_GAP: 18,
  STATUS_LABEL_DY: -7,
  STATUS_VALUE_DY: 6,
  // Protocol v2 (addendum 2, label elements): TH.LABEL_UNDERLINE_*.
  LABEL_UNDERLINE_H: 2,
  LABEL_UNDERLINE_INSET: 6,
  // Protocol v2 (addendum 3, image buttons): TH.IMAGE_PRESSED_BORDER_W.
  IMAGE_PRESSED_BORDER_W: 3,
  // Protocol v2 (spec §3): error alert badge -- TH.ERROR_BADGE_SIZE/GAP.
  ERROR_BADGE_SIZE: 8,
  ERROR_BADGE_GAP: 8,
};

// ---------------------------------------------------------------------
// Low-level draw primitives
// ---------------------------------------------------------------------

function roundedRectPath(ctx, x, y, w, h, r) {
  const rr = Math.max(0, Math.min(r, w / 2, h / 2));
  ctx.beginPath();
  ctx.moveTo(x + rr, y);
  ctx.arcTo(x + w, y, x + w, y + h, rr);
  ctx.arcTo(x + w, y + h, x, y + h, rr);
  ctx.arcTo(x, y + h, x, y, rr);
  ctx.arcTo(x, y, x + w, y, rr);
  ctx.closePath();
}

function fillRoundedRect(ctx, x, y, w, h, r, color) {
  roundedRectPath(ctx, x, y, w, h, r);
  ctx.fillStyle = color;
  ctx.fill();
}

// Chamfered ("hull plate") geometry, 2026-08-05 -- the octagon
// ui/components.lua's CP.fillChamferRect/CP.strokeChamferRect draw with
// rectangles and triangles. Canvas gets a real path instead, which is the
// same SHAPE by construction; the cut depth comes from the generated
// gridConsts snapshot, so preview and radio can't drift.
function chamferPath(ctx, x, y, w, h, c) {
  const cc = Math.max(0, Math.min(c, w / 2, h / 2));
  ctx.beginPath();
  ctx.moveTo(x + cc, y);
  ctx.lineTo(x + w - cc, y);
  ctx.lineTo(x + w, y + cc);
  ctx.lineTo(x + w, y + h - cc);
  ctx.lineTo(x + w - cc, y + h);
  ctx.lineTo(x + cc, y + h);
  ctx.lineTo(x, y + h - cc);
  ctx.lineTo(x, y + cc);
  ctx.closePath();
}

function fillChamferRect(ctx, x, y, w, h, c, color) {
  if (w <= 0 || h <= 0) return;
  chamferPath(ctx, x, y, w, h, c);
  ctx.fillStyle = color;
  ctx.fill();
}

function strokeChamferRect(ctx, x, y, w, h, c, color, width) {
  if (w <= 0 || h <= 0) return;
  // Inset by half the stroke so the ring sits INSIDE the plate, matching
  // the Lua side's nested-1px-octagon rings (which never spill outward).
  const half = width / 2;
  chamferPath(ctx, x + half, y + half, w - width, h - width, Math.max(0, c - half));
  ctx.strokeStyle = color;
  ctx.lineWidth = width;
  ctx.lineJoin = "miter";
  ctx.stroke();
}

// The lit-top-left / shadowed-bottom-right machined edge (CP.strokeBevel).
function strokeBevel(ctx, x, y, w, h, c, lit, shadow) {
  if (w <= 1 || h <= 1) return;
  const cc = Math.max(0, Math.min(c, w / 2, h / 2));
  ctx.lineWidth = 1;
  ctx.lineCap = "square";
  ctx.strokeStyle = lit;
  ctx.beginPath();
  ctx.moveTo(x, y + h - cc - 0.5);
  ctx.lineTo(x + 0.5, y + cc);        // left
  ctx.lineTo(x + cc, y + 0.5);        // top-left cut
  ctx.lineTo(x + w - cc, y + 0.5);    // top
  ctx.lineTo(x + w - 0.5, y + cc);    // top-right cut
  ctx.stroke();
  ctx.strokeStyle = shadow;
  ctx.beginPath();
  ctx.moveTo(x + w - 0.5, y + cc);
  ctx.lineTo(x + w - 0.5, y + h - cc); // right
  ctx.lineTo(x + w - cc, y + h - 0.5); // bottom-right cut
  ctx.lineTo(x + cc, y + h - 0.5);     // bottom
  ctx.lineTo(x + 0.5, y + h - cc);     // bottom-left cut
  ctx.stroke();
}

function fillRect(ctx, x, y, w, h, color) {
  ctx.fillStyle = color;
  ctx.fillRect(x, y, w, h);
}

function centerText(ctx, cx, cy, text, font, color) {
  ctx.font = font;
  ctx.fillStyle = color;
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(text, cx, cy);
}

// drawImageFitted(ctx, img, x, y, w, h) -- addendum 3 (custom image
// buttons): aspect-preserving letterbox fit within the given rect,
// mirroring the robot's own lcd.drawBitmap scaling behavior (docs/research/
// ethos-image-ui.md, cited by components.lua's own header comment) -- the
// image is scaled to the LARGEST size that fits entirely inside w x h,
// centered, so the hull/face-inset background shows through any leftover
// gap rather than the image stretching/distorting.
function drawImageFitted(ctx, img, x, y, w, h) {
  const iw = img && (img.naturalWidth || img.width);
  const ih = img && (img.naturalHeight || img.height);
  if (!iw || !ih || w <= 0 || h <= 0) return;
  const scale = Math.min(w / iw, h / ih);
  const dw = iw * scale;
  const dh = ih * scale;
  const dx = x + (w - dw) / 2;
  const dy = y + (h - dh) / 2;
  ctx.drawImage(img, dx, dy, dw, dh);
}

// ---- icon placeholder -----------------------------------------------
// Task 2 scope: no real PNG loading yet for ICONS (that needs a directory
// handle) -- a tinted circle with the icon/label's initial letter, drawn
// through a SWAPPABLE indirection so a future pass can drop in real
// lcd.drawMask-equivalent image drawing without touching drawButton's own
// layout math (icon position/size are computed once, above this call).
// (Custom BUTTON images -- addendum 3 -- are a separate opts.image path,
// see drawButton below; they ARE real, uploaded images, not placeholders.)
// Real icon drawing (2026-08-05). Two kinds, matching the radio exactly:
//
//   * mask icons -- the generated white-on-transparent PNGs, embedded as
//     data URIs (data/icons.mjs) and TINTED here the way lcd.drawMask
//     tints them on the radio: draw the mask into a scratch canvas, then
//     flood it with the tint through "source-in", which keeps the mask's
//     alpha and replaces its colour.
//   * emoji icons ("emoji-<slug>") -- drawn as the emoji CHARACTER from
//     the same font the radio's PNG was rasterised from, so the preview is
//     the same artwork without a megabyte of inlined bitmaps.
//
// Images decode asynchronously; until one is ready its slot stays empty
// rather than flashing a placeholder, and onRepaint() (below) lets the app
// redraw once decoding finishes.
const iconImages = new Map();
let onIconsReady = null;

/** setIconRepaint(fn) -> called once when a newly-requested icon decodes. */
export function setIconRepaint(fn) {
  onIconsReady = fn || null;
}

function maskImage(name) {
  const cached = iconImages.get(name);
  if (cached !== undefined) return cached;
  const uri = iconDataUris[name];
  if (!uri) {
    iconImages.set(name, null);
    return null;
  }
  const img = new Image();
  img.onload = () => { if (onIconsReady) onIconsReady(); };
  img.src = uri;
  iconImages.set(name, img);
  return img;
}

let tintCanvas = null;
function drawTintedMask(ctx, img, x, y, size, tint) {
  if (!tintCanvas) tintCanvas = document.createElement("canvas");
  tintCanvas.width = size;
  tintCanvas.height = size;
  const tctx = tintCanvas.getContext("2d");
  tctx.clearRect(0, 0, size, size);
  tctx.drawImage(img, 0, 0, size, size);
  tctx.globalCompositeOperation = "source-in";
  tctx.fillStyle = tint;
  tctx.fillRect(0, 0, size, size);
  tctx.globalCompositeOperation = "source-over";
  ctx.drawImage(tintCanvas, x, y);
}

export function defaultIconPlaceholder(ctx, cx, cy, size, tint, bodyColor, name) {
  const slug = typeof name === "string" && name.startsWith("emoji-") ? name.slice(6) : null;
  if (slug) {
    const ch = emojiChars[slug];
    if (ch) {
      ctx.save();
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      // Emoji glyphs sit small inside their em box; 1.2x lands them on the
      // same optical size as a mask icon of the same nominal size.
      ctx.font = `${Math.round(size * 1.2)}px "Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", sans-serif`;
      ctx.fillText(ch, cx, cy + size * 0.05);
      ctx.restore();
      return;
    }
  }
  const img = name ? maskImage(name) : null;
  if (img && img.complete && img.naturalWidth > 0) {
    drawTintedMask(ctx, img, Math.round(cx - size / 2), Math.round(cy - size / 2), size, tint);
    return;
  }
  if (img) return; // still decoding -- draw nothing rather than a false shape
  // Unknown icon name: keep the old initial-letter marker so a config
  // naming an icon this build doesn't have is still visible as "something".
  ctx.beginPath();
  ctx.arc(cx, cy, size / 2, 0, Math.PI * 2);
  ctx.fillStyle = tint;
  ctx.fill();
  const initial = (name || "?").charAt(0).toUpperCase();
  centerText(ctx, cx, cy, initial, `bold ${Math.round(size * 0.5)}px sans-serif`, bodyColor);
}

let iconDrawer = defaultIconPlaceholder;

/** setIconDrawer(fn) -> replaces the icon-drawing function. */
export function setIconDrawer(fn) {
  iconDrawer = fn || defaultIconPlaceholder;
}

// ---------------------------------------------------------------------
// Grid layout (shared with app.mjs's hit-testing/drag math -- ONE source
// of truth for "where is the grid, how wide is a gap").
// ---------------------------------------------------------------------

/**
 * layout() -> {area, gap} for the fixed 784x426 preview canvas.
 * Protocol v2 (Task 2b/3, spec §5b): content area is the window minus the
 * header ONLY now -- no more RAIL_H subtraction (the tab rail is gone;
 * mirrors main.lua's own contentArea() exactly). The grid gets the freed
 * ~32px, same as the real radio's content area grew when Task 2b landed.
 */
export function layout() {
  return {
    area: { x: 0, y: gridConsts.STRIP_AT_BOTTOM ? 0 : gridConsts.STRIP_H, w: W, h: H - gridConsts.STRIP_H },
    gap: gapFor(H),
  };
}

// ---------------------------------------------------------------------
// Button (arcade face) -- ports components.lua's CP.drawButton
// ---------------------------------------------------------------------

function iconSizeFor(faceW, faceH) {
  return Math.min(faceW, faceH) >= TH.ICON_LARGE_MIN ? TH.ICON_SIZE_LARGE : TH.ICON_SIZE;
}

// Largest-first shrink-to-fit, mirroring components.lua's CP.fitText walk
// over th.BTN_FONTS (FONT_L_BOLD/FONT_M_BOLD/FONT_S) against the face's own
// width -- canvas measureText stands in for lcdLike.getTextSize.
function fitLabelFont(ctx, label, maxW, preferLarge) {
  const tiers = preferLarge
    ? ["bold 19px sans-serif", "bold 15px sans-serif", "13px sans-serif"]
    : ["bold 15px sans-serif", "13px sans-serif"];
  for (const font of tiers) {
    ctx.font = font;
    if (ctx.measureText(label).width <= maxW) return font;
  }
  return tiers[tiers.length - 1];
}

// fitPageNameFont(ctx, text, maxW) -- review finding (post-Task-3): the
// header page-name draw was a bare fixed-size centerText() call with no
// shrink-to-fit at all, unlike every OTHER text draw in this file. Mirrors
// components.lua's own CP.fitText walk over TH.PAGE_NAME_FONTS
// ("FONT_S","FONT_XS") against the SAME fixed pnRect.w slot -- largest
// first, falling back to the SMALLEST tier (never truly hidden) if even
// that doesn't measure inside maxW, exactly CP.fitText's own "best-effort,
// always returns SOME font" contract (spec's own "page name wins -- never
// shrinks to make room for statusItems, but an oversized CUSTOM title still
// draws, just smaller" -- Lua doesn't clip/truncate either, so neither does
// this port).
function fitPageNameFont(ctx, text, maxW) {
  const tiers = ["13px sans-serif", "11px sans-serif"];
  for (const font of tiers) {
    ctx.font = font;
    if (ctx.measureText(text).width <= maxW) return font;
  }
  return tiers[tiers.length - 1];
}

// drawImageButton(ctx, rect, opts) -- addendum 3 (custom image buttons,
// spec §1c): opts.image REPLACES the bezel/face/gloss composition entirely,
// drawn fitted (letterboxed) at the same BEZEL_INSET-narrowed geometry the
// face path would have used -- mirrors components.lua's own
// drawImageButton local function exactly (pressed -> accent border ring
// instead of a lightened face; seat line drawn identically to the normal
// path since it's already a pure overlay).
function drawImageButton(ctx, rect, opts) {
  const inset = gridConsts.BEZEL_INSET;
  const fx = rect.x + inset;
  const fy = rect.y + inset;
  const fw = Math.max(0, rect.w - 2 * inset);
  const fh = Math.max(0, rect.h - 2 * inset);

  drawImageFitted(ctx, opts.image, fx, fy, fw, fh);

  if (opts.pressed) {
    const bw = TH.IMAGE_PRESSED_BORDER_W;
    fillRect(ctx, fx, fy, fw, bw, ACCENT); // top
    fillRect(ctx, fx, fy + fh - bw, fw, bw, ACCENT); // bottom
    fillRect(ctx, fx, fy, bw, fh, ACCENT); // left
    fillRect(ctx, fx + fw - bw, fy, bw, fh, ACCENT); // right
  }

  if (opts.latchedState === true) {
    const unconfirmed = opts.confirmed === false;
    const inset2 = unconfirmed ? TH.SEAT_LINE_UNCONFIRMED_INSET : TH.SEAT_LINE_INSET;
    fillRect(ctx, fx + inset2, fy + fh - TH.SEAT_LINE_BOTTOM, fw - 2 * inset2, TH.SEAT_LINE_H, unconfirmed ? STEEL : WHITE);
  }
}

/**
 * drawButton(ctx, cmd, rect, opts) -- opts.latchedState: null (not a
 * state-kind command -- plain face), true (state + engaged -- seat line),
 * false (state + off -- dim face/text). opts.confirmed: only meaningful
 * when latchedState===true (Global Constraints, protocol v2) -- nil/true
 * draws the normal full-length white seat line; `false` (an optimistic
 * flip not yet ack-confirmed -- i.e. no feedbackBit configured, or a
 * pending toggle) draws the dimmer/shorter "unconfirmed" variant instead.
 * opts.image: addendum 3 (custom image buttons) -- when present, REPLACES
 * bezel/face/gloss entirely (see drawImageButton above); every other opt
 * still applies as an overlay. Composition order (non-image path) matches
 * CP.drawButton exactly: bezel -> face(+dim) -> gloss -> seat line ->
 * icon/label.
 */
export function drawButton(ctx, cmd, rect, opts) {
  opts = opts || {};
  const latchedState = "latchedState" in opts ? opts.latchedState : null;

  if (opts.image) {
    drawImageButton(ctx, rect, { ...opts, latchedState });
    return;
  }

  const face = faces[cmd.color] || faces.steel;

  // Button look (2026-08-05): cfg.buttonStyle / cfg.outlineWidth /
  // cfg.outlineBg, mirroring CP.drawButton's own branches so the preview
  // shows what the radio will actually draw.
  const style = (opts.buttonStyle === "outline" || opts.buttonStyle === "round") ? opts.buttonStyle : "chamfer";
  const outlined = style === "outline";
  const chamfered = style === "chamfer" || outlined;

  if (chamfered) {
    fillChamferRect(ctx, rect.x, rect.y, rect.w, rect.h, gridConsts.BEZEL_CHAMFER, BEZEL);
  } else {
    fillRoundedRect(ctx, rect.x, rect.y, rect.w, rect.h, gridConsts.BEZEL_RADIUS, BEZEL);
  }

  const inset = gridConsts.BEZEL_INSET;
  const fx = rect.x + inset;
  const fy = rect.y + inset;
  const fw = Math.max(0, rect.w - 2 * inset);
  const fh = Math.max(0, rect.h - 2 * inset);

  const isDim = latchedState === false;
  let body = face.face;
  let textColor = face.text;
  if (isDim) {
    body = face.dim;
    textColor = face.dimText;
  }
  if (outlined) {
    const bgName = opts.outlineBg || "card";
    if (bgName === "hull") body = palette.bg;
    else if (bgName === "panel") body = palette.cardPressed;
    else if (bgName === "match") body = isDim ? face.shadowDim : face.shadow;
    else body = palette.card;
    textColor = bgName === "match"
      ? (isDim ? face.edgeDim : face.edge)   // brighter, same hue -- see components.lua
      : (isDim ? face.dim : face.face);
  }

  if (chamfered) {
    fillChamferRect(ctx, fx, fy, fw, fh, gridConsts.FACE_CHAMFER, body);
    if (outlined) {
      const ringW = opts.outlineWidth === "thick" ? gridConsts.OUTLINE_W_THICK : gridConsts.OUTLINE_W;
      strokeChamferRect(ctx, fx, fy, fw, fh, gridConsts.FACE_CHAMFER, isDim ? face.dim : face.face, ringW);
      if (fw > 2 * ringW && fh > 2 * ringW) {
        strokeChamferRect(ctx, fx + ringW, fy + ringW, fw - 2 * ringW, fh - 2 * ringW,
          gridConsts.FACE_CHAMFER - ringW, isDim ? face.shadowDim : face.shadow, 1);
      }
    } else {
      strokeBevel(ctx, fx, fy, fw, fh, gridConsts.FACE_CHAMFER,
        isDim ? face.edgeDim : face.edge, isDim ? face.shadowDim : face.shadow);
    }
  } else {
    fillRoundedRect(ctx, fx, fy, fw, fh, gridConsts.FACE_RADIUS, body);
  }

  // Sheen: narrow and tucked under the lit edge for the chamfer style, the
  // original band for "round", none at all for outline (its plate is dark
  // by design -- a lighter band would read as a fill creeping back in).
  const sheenInset = chamfered ? gridConsts.FACE_CHAMFER + gridConsts.SHEEN_INSET : TH.GLOSS_INSET;
  const sheenTop = chamfered ? gridConsts.KEYLINE_W + gridConsts.SHEEN_INSET : TH.GLOSS_TOP;
  const sheenCap = chamfered ? gridConsts.SHEEN_MAX_H : TH.GLOSS_MAX_H;
  const glossW = outlined ? 0 : fw - 2 * sheenInset;
  const glossH = Math.min(Math.floor((fh * TH.GLOSS_FRAC) / 100), sheenCap);
  if (glossW > 0 && glossH > 0) {
    fillRect(ctx, fx + sheenInset, fy + sheenTop, glossW, glossH, isDim ? face.glossDim : face.gloss);
  }

  if (latchedState === true) {
    const unconfirmed = opts.confirmed === false;
    const seatInset = unconfirmed ? TH.SEAT_LINE_UNCONFIRMED_INSET : TH.SEAT_LINE_INSET;
    fillRect(ctx, fx + seatInset, fy + fh - TH.SEAT_LINE_BOTTOM, fw - 2 * seatInset, TH.SEAT_LINE_H, unconfirmed ? STEEL : WHITE);
  }

  // main.lua uppercases every grid button's label BEFORE handing it to
  // CP.drawButton as opts.label ("UPPERCASE is the CALLER's responsibility"
  // -- components.lua's own comment) -- this function is that caller's
  // JS-side equivalent.
  const label = (cmd.label || "").toUpperCase();
  const maxLabelW = Math.max(0, fw - 2 * TH.ICON_PAD);
  const iconSize = iconSizeFor(fw, fh);
  const hasIcon = !!cmd.icon && fw >= iconSize + 2 * TH.ICON_PAD && fh >= iconSize + 2 * TH.ICON_PAD;
  const faceCy = fy + fh / 2;

  if (hasIcon) {
    const groupH = iconSize + TH.BTN_GROUP_GAP + TH.BTN_GROUP_LABEL_H;
    const iconCy = faceCy - groupH / 2 + iconSize / 2;
    iconDrawer(ctx, fx + fw / 2, iconCy, iconSize, textColor, body, cmd.icon);
    const labelCy = faceCy + groupH / 2 - TH.BTN_GROUP_LABEL_CY;
    const font = fitLabelFont(ctx, label, maxLabelW, false);
    centerText(ctx, fx + fw / 2, labelCy, label, font, textColor);
  } else {
    const font = fitLabelFont(ctx, label, maxLabelW, fh >= 56);
    centerText(ctx, fx + fw / 2, faceCy, label, font, textColor);
  }
}

// ---------------------------------------------------------------------
// Label marker -- ports components.lua's CP.drawLabelMarker (addendum 2,
// 2026-08-04-droidix-protocol-v2, spec §1b)
// ---------------------------------------------------------------------

/**
 * drawLabelMarker(ctx, cmd, rect) -- non-interactive visual marker: renders
 * `cmd.label` (uppercased here, same "caller uppercases" policy as
 * drawButton) with NO background panel (the hull already shows through --
 * this function only ever draws the text + a subtle underline rule), tinted
 * by `cmd.color` (one of the five face names, reused as a TEXT tint here --
 * there's no background to contrast against, mirrors CP.drawLabelMarker's
 * own comment exactly).
 */
export function drawLabelMarker(ctx, cmd, rect) {
  const face = faces[cmd.color] || faces.steel;
  const label = (cmd.label || "").toUpperCase();
  const maxW = Math.max(0, rect.w - 2 * TH.LABEL_UNDERLINE_INSET);
  if (label) {
    const font = fitLabelFont(ctx, label, maxW, rect.h >= 56);
    centerText(ctx, rect.x + rect.w / 2, rect.y + rect.h / 2, label, font, face.face);
  }
  fillRect(ctx, rect.x + TH.LABEL_UNDERLINE_INSET, rect.y + rect.h - TH.LABEL_UNDERLINE_H, Math.max(0, rect.w - 2 * TH.LABEL_UNDERLINE_INSET), TH.LABEL_UNDERLINE_H, PANEL_HI);
}

// ---------------------------------------------------------------------
// Slider track -- ports components.lua's CP.drawSliderTrack
// ---------------------------------------------------------------------

/**
 * drawSlider(ctx, cmd, rect, opts) -- opts.percent: a DEMO fill percentage
 * (0..100). The editor has no live telemetry, so this is static chrome
 * only, same spirit as the header's demo battery/signal readout.
 */
export function drawSlider(ctx, cmd, rect, opts) {
  const pct = Math.max(0, Math.min(100, (opts && opts.percent) ?? 50));
  fillRect(ctx, rect.x, rect.y, rect.w, rect.h, PANEL);

  for (let p = TH.TICK_STEP_PCT; p < 100; p += TH.TICK_STEP_PCT) {
    const tx = rect.x + Math.floor((rect.w * p) / 100);
    fillRect(ctx, tx, rect.y, TH.EDGE_HILITE_H, rect.h, PANEL_HI);
  }

  const fillW = Math.floor((rect.w * pct) / 100);
  fillRect(ctx, rect.x, rect.y, fillW, rect.h, BLUE);

  const chipW = Math.floor(TH.CHIP_W / 2);
  const chipX = rect.x + rect.w - chipW;
  fillRect(ctx, chipX, rect.y, chipW, rect.h, PANEL);
  centerText(ctx, chipX + chipW / 2, rect.y + rect.h / 2, `${Math.floor(pct)}%`, "13px sans-serif", WHITE);

  const eyebrow = (cmd.label || "").toUpperCase();
  if (eyebrow) {
    ctx.font = "11px sans-serif";
    ctx.fillStyle = STEEL;
    ctx.textAlign = "left";
    ctx.textBaseline = "top";
    ctx.fillText(eyebrow, rect.x + TH.SLIDER_PAD, rect.y + TH.SLIDER_PAD);
  }
}

// ---------------------------------------------------------------------
// Header -- ports components.lua's CP.drawStatusStrip + CP.pageNameRect +
// CP.drawGear
// ---------------------------------------------------------------------

function drawGear(ctx, x, y, w, h) {
  fillRect(ctx, x, y, w, h, HULL);
  const cx = x + w / 2;
  const cy = y + h / 2;
  const reach = TH.GEAR_SIZE / 2;
  const bodyR = reach - TH.RIVET_R;
  ctx.strokeStyle = STEEL;
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  ctx.arc(cx, cy, bodyR, 0, Math.PI * 2);
  ctx.stroke();
  for (const [dx, dy] of [
    [0, -reach],
    [0, reach],
    [-reach, 0],
    [reach, 0],
  ]) {
    ctx.beginPath();
    ctx.arc(cx + dx, cy + dy, TH.RIVET_R, 0, Math.PI * 2);
    ctx.fillStyle = STEEL;
    ctx.fill();
  }
}

/**
 * pageNameRect() -> {x, y, w, h}
 * The header's current-page-name slot -- ports components.lua's
 * CP.pageNameRect exactly (same battery-cell -> signal-bar-cluster ->
 * page-name-gap derivation), against this preview's own fixed header
 * geometry (gear box flush to the right, same as main.lua's own
 * gear-narrowed headerRect). Shared by drawHeader (drawing) and app.mjs
 * (hit-testing the click-to-cycle hotspot) so the two always agree exactly
 * -- same "undrawn must never be tappable" discipline the real radio's
 * rebuildHitRegions/CP.pageNameRect pairing already establishes.
 */
export function pageNameRect() {
  const stripH = gridConsts.STRIP_H;
  const battX = TH.STRIP_BATT_X;
  const segEndX = battX + TH.STRIP_SEG_W + TH.SEG_GAP;
  const sigX = segEndX + TH.STRIP_SIGNAL_X;
  const pnX = sigX + TH.SIGNAL_BARS * TH.SIGNAL_BAR_STEP + TH.PAGE_NAME_GAP;
  const stripY = gridConsts.STRIP_AT_BOTTOM ? H - stripH : 0;
  return { x: pnX, y: stripY, w: TH.PAGE_NAME_W, h: stripH - TH.STRIP_BASELINE_H };
}

// Header chrome (battery/signal/page-name/statusItems cells/DRIVE-SAFE
// chip/gear). Battery/signal/chip are static DEMO values (tools/mockup.py's
// own draw_redesign() default args) -- the editor has no live telemetry.
// `pageName` (already the effective, uppercased title for the page
// currently shown) and `statusItemLabels` (the cfg's header=true
// cfg.statusItems entries, label text only -- see draw() below) come from
// the caller's cfg, everything else is demo chrome.
function drawHeader(ctx, pageName, statusItemLabels) {
  const stripH = gridConsts.STRIP_H;
  // 2026-08-05: the strip sits along the bottom on the radio; its accent
  // identity line hugs the edge that faces the CONTENT either way, and the
  // content row centres over the panel beside that line.
  const atBottom = !!gridConsts.STRIP_AT_BOTTOM;
  const stripY = atBottom ? H - stripH : 0;
  ctx.save();
  ctx.translate(0, stripY);
  fillRect(ctx, 0, 0, W, stripH, PANEL);
  fillRect(ctx, 0, atBottom ? 0 : stripH - TH.STRIP_BASELINE_H, W, TH.STRIP_BASELINE_H, CAUTION);
  const cy = (stripH - TH.STRIP_BASELINE_H) / 2 + (atBottom ? TH.STRIP_BASELINE_H : 0);

  const battX = TH.STRIP_BATT_X;
  const segW = Math.floor((TH.STRIP_SEG_W - (TH.SEG_COUNT - 1) * TH.SEG_GAP) / TH.SEG_COUNT);
  const demoLit = 7; // ~12.4V demo reading (tools/mockup.py's own default)
  for (let i = 0; i < TH.SEG_COUNT; i++) {
    const x = battX + i * (segW + TH.SEG_GAP);
    fillRect(ctx, x, cy - TH.STRIP_SEG_H / 2, segW, TH.STRIP_SEG_H, i < demoLit ? OK : PANEL_HI);
  }
  const segEndX = battX + TH.STRIP_SEG_W + TH.SEG_GAP;
  centerText(ctx, segEndX + TH.STRIP_VOLT_GAP + 16, cy, "12.4V", "13px sans-serif", WHITE);

  const sigX = segEndX + TH.STRIP_SIGNAL_X;
  for (let i = 0; i < TH.SIGNAL_BARS; i++) {
    const barH = TH.SIGNAL_BAR_MIN_H + i * TH.SIGNAL_BAR_GROWTH;
    fillRect(ctx, sigX + i * TH.SIGNAL_BAR_STEP, cy + TH.SIGNAL_BASELINE_DY - barH, TH.SIGNAL_BAR_W, barH, i < 3 ? OK : PANEL_HI);
  }

  const chipX = W - gridConsts.GEAR_SLOT_W - TH.STRIP_CHIP_MARGIN - TH.CHIP_W;

  // Protocol v2 (Task 2b, spec §5b): current-page name, between the signal
  // bars and the statusItems cells -- "page name wins", a FIXED slot that
  // never shrinks (only the cells below ever cap down). The SLOT itself
  // never shrinks; the TEXT does, via fitPageNameFont's own CP.fitText-style
  // shrink-to-fit (review finding, post-Task-3) -- a long custom pageTitles
  // override auto-drops to the smaller tier instead of silently overflowing
  // the fixed-width slot at a single hardcoded font size.
  const pnRect = pageNameRect();
  if (pageName) {
    const text = String(pageName).toUpperCase();
    const font = fitPageNameFont(ctx, text, pnRect.w);
    centerText(ctx, pnRect.x + pnRect.w / 2, cy, text, font, WHITE);
  }

  // Addendum (statusItems, spec §3b): up to 3 label+value cells, capped by
  // the REAL available width between the page-name slot's own right edge
  // and the chip (mirrors CP.drawStatusStrip's own width-driven cap-at-2/3
  // rule, not a hardcoded count). The editor has no live telemetry, so
  // every value renders "--" (dimmed) -- the documented "missing sensor"
  // rendering, which is simply always true in an offline preview.
  if (statusItemLabels && statusItemLabels.length > 0) {
    const itemsX = pnRect.x + pnRect.w + TH.STATUS_START_GAP;
    const availableW = chipX - TH.STATUS_START_GAP - itemsX;
    let maxFit = Math.floor((availableW + TH.STATUS_CELL_GAP) / (TH.STATUS_CELL_W + TH.STATUS_CELL_GAP));
    if (maxFit < 0) maxFit = 0;
    statusItemLabels.forEach((label, i) => {
      if (i >= maxFit) return;
      const cellCx = itemsX + i * (TH.STATUS_CELL_W + TH.STATUS_CELL_GAP) + TH.STATUS_CELL_W / 2;
      centerText(ctx, cellCx, cy + TH.STATUS_LABEL_DY, (label || "").toUpperCase(), "11px sans-serif", STEEL);
      centerText(ctx, cellCx, cy + TH.STATUS_VALUE_DY, "--", "13px sans-serif", STEEL);
    });
  }

  fillRect(ctx, chipX, cy - TH.CHIP_H / 2, TH.CHIP_W, TH.CHIP_H, PANEL_HI);
  centerText(ctx, chipX + TH.CHIP_W / 2, cy, "SAFE", "bold 13px sans-serif", STEEL);

  // Gear sits inside the translated strip too; the baseline band is on the
  // content-facing edge, so the gear box starts below it for a bottom strip.
  drawGear(ctx, W - gridConsts.GEAR_SLOT_W, atBottom ? TH.STRIP_BASELINE_H : 0,
    gridConsts.GEAR_SLOT_W, stripH - TH.STRIP_BASELINE_H);
  ctx.restore();
}

// ---------------------------------------------------------------------
// Selection outline + 8 resize handles
// ---------------------------------------------------------------------

/** handlePoints(rect) -> {nw,n,ne,e,se,s,sw,w: [x,y]} around rect's outline. */
export function handlePoints(rect) {
  const x0 = rect.x - 2;
  const y0 = rect.y - 2;
  const x1 = rect.x + rect.w + 2;
  const y1 = rect.y + rect.h + 2;
  const mx = (x0 + x1) / 2;
  const my = (y0 + y1) / 2;
  return {
    nw: [x0, y0],
    n: [mx, y0],
    ne: [x1, y0],
    e: [x1, my],
    se: [x1, y1],
    s: [mx, y1],
    sw: [x0, y1],
    w: [x0, my],
  };
}

export const HANDLE_SIZE = 8;

function drawSelection(ctx, rect) {
  ctx.save();
  ctx.strokeStyle = CAUTION;
  ctx.lineWidth = 2;
  ctx.strokeRect(rect.x - 2, rect.y - 2, rect.w + 4, rect.h + 4);
  ctx.restore();
  const half = HANDLE_SIZE / 2;
  for (const [hx, hy] of Object.values(handlePoints(rect))) {
    ctx.fillStyle = CAUTION;
    ctx.fillRect(hx - half, hy - half, HANDLE_SIZE, HANDLE_SIZE);
    ctx.strokeStyle = BEZEL;
    ctx.lineWidth = 1;
    ctx.strokeRect(hx - half, hy - half, HANDLE_SIZE, HANDLE_SIZE);
  }
}

// ---------------------------------------------------------------------
// Top-level frame
// ---------------------------------------------------------------------

/**
 * draw(ctx, viewState) -- viewState: { cfg, page, pageTitle, selectedId,
 * dragPreview, engaged, images }.
 *   `pageTitle`: the effective (override-or-built-in) title for `page`,
 *   AS TYPED -- this function uppercases it itself at the draw call (same
 *   "store as-typed, uppercase at render" policy the Lua side follows);
 *   app.mjs computes it via editor.mjs's effectivePageTitle.
 *   `engaged`: a Set of state-kind command ids currently toggled "engaged"
 *   for preview purposes only (ephemeral UI state, never part of cfg -- see
 *   app.mjs). Protocol v2: an engaged command with a `feedbackBit`
 *   configured renders the CONFIRMED seat-line style (mirrors the real
 *   ack-mask rule once a mask is live); one without renders the
 *   unconfirmed/optimistic style always (Global Constraints: "no-feedbackBit
 *   state buttons render optimistic with the unconfirmed style") -- this is
 *   a deterministic per-command rule, not a second toggle, so the preview
 *   stays faithful without needing to simulate telemetry.
 *   `dragPreview`: null, or {id, at, w, h, valid} -- a translucent ghost
 *   drawn at the drag candidate's cell rect (green/valid, red/invalid); the
 *   real button stays drawn at its ORIGINAL placement until the drop
 *   actually commits (or reverts on an invalid drop).
 *   `images`: optional Map<filename, image-like> (an HTMLImageElement/
 *   ImageBitmap with naturalWidth/width, naturalHeight/height, decoded by
 *   app.mjs from the in-memory image store) -- a command whose `image`
 *   field names a filename present here draws via the addendum-3 image
 *   path instead of the normal face; a name absent from the map (not yet
 *   uploaded this session, or still decoding) falls back to the normal
 *   face, same lenient "missing/unloadable image -> face fallback"
 *   contract main.lua's own loadImage() documents.
 */
export function draw(ctx, viewState) {
  const { cfg, page, pageTitle, selectedId, dragPreview, engaged, images } = viewState;
  ctx.clearRect(0, 0, W, H);
  fillRect(ctx, 0, 0, W, H, HULL);

  const { area, gap } = layout();
  const commands = Array.isArray(cfg.commands) ? cfg.commands : [];
  const commandsOnPage = commands.filter((c) => c.page === page);

  let selectedRect = null;
  for (const cmd of commandsOnPage) {
    if (!Number.isInteger(cmd.at) || !Number.isInteger(cmd.w) || !Number.isInteger(cmd.h)) continue;
    const rect = cellRect(area, cmd.at, cmd.w, cmd.h, gap);
    if (cmd.kind === "label") {
      drawLabelMarker(ctx, cmd, rect);
    } else if (cmd.kind === "proportional") {
      drawSlider(ctx, cmd, rect, { percent: 50 });
    } else {
      // momentary / state (any other/unknown kind falls through here too --
      // drawButton itself is kind-agnostic beyond the latchedState opt).
      const isState = cmd.kind === "state";
      const isEngaged = isState && !!(engaged && engaged.has(cmd.id));
      const latchedState = isState ? isEngaged : null;
      const hasFeedbackBit = cmd.feedbackBit !== undefined && cmd.feedbackBit !== null;
      const confirmed = isEngaged ? hasFeedbackBit : undefined;
      const image = cmd.image && images ? images.get(cmd.image) : null;
      // Button look travels from the cfg into every plate (2026-08-05),
      // so the preview matches whatever style the user picked.
      drawButton(ctx, cmd, rect, {
        latchedState, confirmed, image: image || null,
        buttonStyle: cfg.buttonStyle, outlineWidth: cfg.outlineWidth, outlineBg: cfg.outlineBg,
      });
    }
    if (cmd.id === selectedId) selectedRect = rect;
  }

  if (dragPreview) {
    const rect = cellRect(area, dragPreview.at, dragPreview.w, dragPreview.h, gap);
    const tint = dragPreview.valid ? OK : ALERT;
    ctx.save();
    ctx.globalAlpha = 0.35;
    fillRoundedRect(ctx, rect.x, rect.y, rect.w, rect.h, gridConsts.BEZEL_RADIUS, tint);
    ctx.restore();
    ctx.strokeStyle = tint;
    ctx.lineWidth = 2;
    roundedRectPath(ctx, rect.x, rect.y, rect.w, rect.h, gridConsts.BEZEL_RADIUS);
    ctx.stroke();
  }

  // Addendum (statusItems, spec §3b): the first 3 header=true entries, in
  // cfg order -- mirrors main.lua's own resolveStatusItems() cap, applied
  // BEFORE drawHeader's own width-driven fit (which may cap further still).
  const statusItemLabels = [];
  if (Array.isArray(cfg.statusItems)) {
    for (const item of cfg.statusItems) {
      if (item && item.header && statusItemLabels.length < 3) statusItemLabels.push(item.label || "");
    }
  }

  drawHeader(ctx, pageTitle, statusItemLabels);
  if (selectedRect) drawSelection(ctx, selectedRect);
}
