#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Matt Collins
"""Droidix icon mask + boot emblem generator (Task 5, grid-UI redesign).

Deterministic (no randomness anywhere below) and re-runnable: every run
regenerates every file from scratch and overwrites scripts/droidix/icons/ in
place -- safe to run as often as wanted, e.g. after tweaking a shape here.

    python3 tools/gen-icons.py

Requires Pillow (PIL) -- host/dev-machine only, never imported by any Lua
runtime code.

Two kinds of output, matching ETHOS's two distinct image primitives
(docs/research/ethos-image-ui.md sec1.1/1.2/1.4, VERIFIED against
docs/luadoc-26.1.0-rc6/namespacelcd.html):

  * Masks (lcd.loadMask / lcd.drawMask): white-on-transparent RGBA PNGs,
    ONE PER NAME PER SIZE -- "<name>-32.png" and "<name>-48.png" -- since
    drawMask never scales its argument (confirmed by omission from the
    LuaDoc signature, corroborated by the research doc's issue-tracker
    citations), main.lua picks whichever pre-rendered size variant actually
    fits a given button rect (ui/theme.lua's TH.ICON_SIZE / main.lua's
    shrink-only selection) rather than loading one and stretching it. Pure
    white fill: a mask is tinted at DRAW time by whatever lcd.color() is
    set to (components.lua's CP.drawButton/CP.drawGear), so the stored RGB
    channels of the opaque pixels are irrelevant -- white just makes a raw
    view of the PNG (e.g. in an image viewer, without a tint applied)
    legible on its own.

  * The boot-screen emblem (lcd.loadBitmap / lcd.drawBitmap): ONE full-color
    droidix-emblem.png, ~200px square. drawBitmap DOES scale (unlike
    drawMask -- see the research doc's own worked-example survey), so a
    single source resolution is enough; main.lua draws it at a fixed
    on-screen size regardless. Astromech palette (matches ui/theme.lua's
    TH.palette() literals exactly): hull #1A1D21, steel #8E99A3,
    blue #2E67C8, orange #E8842A. Reads as a droid dome + photoreceptor eye
    -- simple, bold, legible at a glance as the boot-screen hero -- not
    fine detail that would vanish at boot-icon size.

Every shape below is drawn at SUPERSAMPLE-times its target pixel size with
plain PIL.ImageDraw primitives (ellipse/polygon/rectangle -- no external
fonts, no randomness), then LANCZOS-downsampled to the exact target size:
flat ImageDraw primitives rendered directly at native 32/48px alone come out
visibly jagged; supersampling + downsampling anti-aliases the edges cheaply
at generation time (a one-off host-side cost -- irrelevant to the
radio-side runtime this feeds).
"""
import math
import os

from PIL import Image, ImageDraw

OUT_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "scripts", "droidix", "icons",
)

SUPERSAMPLE = 4
MASK_SIZES = (32, 48)
EMBLEM_SIZE = 200

WHITE = (255, 255, 255, 255)
TRANSPARENT = (0, 0, 0, 0)

# Astromech palette -- MUST match scripts/droidix/ui/theme.lua's TH.palette()
# RGB literals exactly (that function's own comment: "immutable identity
# across all radio hosts and ETHOS versions").
HULL = (0x1A, 0x1D, 0x21, 255)
STEEL = (0x8E, 0x99, 0xA3, 255)
BLUE = (0x2E, 0x67, 0xC8, 255)
ORANGE = (0xE8, 0x84, 0x2A, 255)


def _canvas(size):
    """A blank supersampled square RGBA canvas plus its draw handle."""
    hi = size * SUPERSAMPLE
    img = Image.new("RGBA", (hi, hi), TRANSPARENT)
    return img, ImageDraw.Draw(img), hi


def _finish(img, size):
    """Downsample a supersampled canvas to the final target size."""
    return img.resize((size, size), Image.LANCZOS)


# ---- Mask glyphs (white-on-transparent) ------------------------------------

def draw_gear(size):
    img, d, hi = _canvas(size)
    cx = cy = hi / 2
    body_r = hi * 0.34
    hole_r = hi * 0.14
    tooth_r = hi * 0.09
    teeth = 8
    d.ellipse([cx - body_r, cy - body_r, cx + body_r, cy + body_r], fill=WHITE)
    for i in range(teeth):
        angle = (2 * math.pi / teeth) * i
        tx = cx + math.cos(angle) * body_r
        ty = cy + math.sin(angle) * body_r
        d.ellipse([tx - tooth_r, ty - tooth_r, tx + tooth_r, ty + tooth_r], fill=WHITE)
    d.ellipse([cx - hole_r, cy - hole_r, cx + hole_r, cy + hole_r], fill=TRANSPARENT)
    return _finish(img, size)


def draw_speaker(size):
    img, d, hi = _canvas(size)
    # Body box + cone, astromech "chest speaker" glyph.
    d.rectangle([hi * 0.10, hi * 0.36, hi * 0.40, hi * 0.64], fill=WHITE)
    d.polygon([
        (hi * 0.40, hi * 0.36), (hi * 0.66, hi * 0.14),
        (hi * 0.66, hi * 0.86), (hi * 0.40, hi * 0.64),
    ], fill=WHITE)
    # Two sound-wave arcs to the right of the cone mouth.
    stroke = max(1, round(hi * 0.05))
    d.arc([hi * 0.58, hi * 0.28, hi * 0.86, hi * 0.72], start=-45, end=45,
          fill=WHITE, width=stroke)
    d.arc([hi * 0.58, hi * 0.14, hi * 1.00, hi * 0.86], start=-40, end=40,
          fill=WHITE, width=stroke)
    return _finish(img, size)


def _arrow_up_canvas(hi):
    """Base 'up'-pointing arrow (head + shaft) at a hi x hi supersampled
    canvas; other directions are simple 90/180-degree rotations of this one
    shape rather than independently-derived coordinates."""
    img = Image.new("RGBA", (hi, hi), TRANSPARENT)
    d = ImageDraw.Draw(img)
    d.polygon([
        (hi * 0.5, hi * 0.08), (hi * 0.86, hi * 0.56), (hi * 0.14, hi * 0.56),
    ], fill=WHITE)
    d.rectangle([hi * 0.38, hi * 0.48, hi * 0.62, hi * 0.90], fill=WHITE)
    return img


def draw_arrow(direction, size):
    hi = size * SUPERSAMPLE
    img = _arrow_up_canvas(hi)
    if direction == "down":
        img = img.rotate(180)
    elif direction == "left":
        img = img.rotate(90)
    elif direction == "right":
        img = img.rotate(-90)
    elif direction != "up":
        raise ValueError("unknown arrow direction: " + direction)
    return _finish(img, size)


def draw_bolt(size):
    img, d, hi = _canvas(size)
    d.polygon([
        (hi * 0.58, hi * 0.05), (hi * 0.28, hi * 0.56), (hi * 0.46, hi * 0.56),
        (hi * 0.38, hi * 0.95), (hi * 0.74, hi * 0.42), (hi * 0.54, hi * 0.42),
    ], fill=WHITE)
    return _finish(img, size)


def draw_dome(size):
    img, d, hi = _canvas(size)
    cx = hi / 2
    dome_r = hi * 0.36
    dome_cy = hi * 0.46
    # Rounded dome top (upper half of a circle) ...
    d.pieslice([cx - dome_r, dome_cy - dome_r, cx + dome_r, dome_cy + dome_r],
               start=180, end=360, fill=WHITE)
    # ... sitting on a flat collar/neck band.
    d.rectangle([cx - dome_r, dome_cy, cx + dome_r, hi * 0.66], fill=WHITE)
    # Photoreceptor "eye" punched out of the dome face.
    eye_r = hi * 0.08
    eye_cx, eye_cy = cx + dome_r * 0.25, dome_cy - dome_r * 0.15
    d.ellipse([eye_cx - eye_r, eye_cy - eye_r, eye_cx + eye_r, eye_cy + eye_r],
              fill=TRANSPARENT)
    return _finish(img, size)


def draw_face(kind, size):
    img, d, hi = _canvas(size)
    cx = cy = hi / 2
    r = hi * 0.42
    stroke = max(1, round(hi * 0.06))
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=WHITE, width=stroke)

    eye_r = hi * 0.05
    eye_dx, eye_y = hi * 0.16, cy - hi * 0.10
    if kind == "sleep":
        # Closed eyes: short flat lines instead of dots.
        half = hi * 0.06
        d.line([(cx - eye_dx - half, eye_y), (cx - eye_dx + half, eye_y)],
               fill=WHITE, width=stroke)
        d.line([(cx + eye_dx - half, eye_y), (cx + eye_dx + half, eye_y)],
               fill=WHITE, width=stroke)
    else:
        d.ellipse([cx - eye_dx - eye_r, eye_y - eye_r, cx - eye_dx + eye_r, eye_y + eye_r], fill=WHITE)
        d.ellipse([cx + eye_dx - eye_r, eye_y - eye_r, cx + eye_dx + eye_r, eye_y + eye_r], fill=WHITE)

    mouth_box = [cx - hi * 0.20, cy + hi * 0.02, cx + hi * 0.20, cy + hi * 0.30]
    if kind == "happy":
        # "smile" -- the bottom arc of a circle (corners raised relative to
        # the dip in the middle).
        d.arc(mouth_box, start=20, end=160, fill=WHITE, width=stroke)
    elif kind == "sad":
        # "frown" -- the top arc of a circle, shifted down (corners
        # drooped relative to a raised middle).
        frown_box = [cx - hi * 0.20, cy + hi * 0.14, cx + hi * 0.20, cy + hi * 0.42]
        d.arc(frown_box, start=200, end=340, fill=WHITE, width=stroke)
    elif kind == "alert":
        # Small round "O" mouth (startled) plus two angled eyebrow ticks.
        o_r = hi * 0.07
        d.ellipse([cx - o_r, cy + hi * 0.14 - o_r, cx + o_r, cy + hi * 0.14 + o_r],
                   outline=WHITE, width=stroke)
        brow_y = eye_y - hi * 0.10
        d.line([(cx - eye_dx - hi * 0.07, brow_y + hi * 0.03), (cx - eye_dx + hi * 0.07, brow_y - hi * 0.03)],
               fill=WHITE, width=stroke)
        d.line([(cx + eye_dx - hi * 0.07, brow_y - hi * 0.03), (cx + eye_dx + hi * 0.07, brow_y + hi * 0.03)],
               fill=WHITE, width=stroke)
    elif kind == "sleep":
        # Flat, relaxed mouth line.
        d.line([(cx - hi * 0.14, cy + hi * 0.18), (cx + hi * 0.14, cy + hi * 0.18)],
               fill=WHITE, width=stroke)
    else:
        raise ValueError("unknown face kind: " + kind)

    return _finish(img, size)


ICONS = {
    "gear": draw_gear,
    "speaker": draw_speaker,
    "arrow-up": lambda s: draw_arrow("up", s),
    "arrow-down": lambda s: draw_arrow("down", s),
    "arrow-left": lambda s: draw_arrow("left", s),
    "arrow-right": lambda s: draw_arrow("right", s),
    "face-happy": lambda s: draw_face("happy", s),
    "face-sad": lambda s: draw_face("sad", s),
    "face-alert": lambda s: draw_face("alert", s),
    "face-sleep": lambda s: draw_face("sleep", s),
    "bolt": draw_bolt,
    "dome": draw_dome,
}



# ---- Extra mask glyphs (2026-08-05: "a lot more to choose from") ----------
# Drawn from a handful of shared primitives rather than one bespoke routine
# per icon, so the set stays visually consistent (same stroke weight, same
# optical margins) and cheap to extend. Every glyph is authored inside the
# same 0..1 unit square the originals use, scaled by the supersampled canvas.

def _sw(hi):
    """Standard stroke width: one weight across the whole icon set."""
    return max(1, round(hi * 0.09))


def _line(d, hi, x0, y0, x1, y1, w=None):
    d.line([(hi * x0, hi * y0), (hi * x1, hi * y1)], fill=WHITE,
           width=w or _sw(hi), joint="curve")


def _ring(d, hi, cx, cy, r, w=None):
    w = w or _sw(hi)
    d.ellipse([hi * (cx - r), hi * (cy - r), hi * (cx + r), hi * (cy + r)],
              outline=WHITE, width=w)


def _disc(d, hi, cx, cy, r):
    d.ellipse([hi * (cx - r), hi * (cy - r), hi * (cx + r), hi * (cy + r)], fill=WHITE)


def _box(d, hi, x0, y0, x1, y1, w=None):
    d.rectangle([hi * x0, hi * y0, hi * x1, hi * y1], outline=WHITE, width=w or _sw(hi))


def _fill(d, hi, x0, y0, x1, y1):
    d.rectangle([hi * x0, hi * y0, hi * x1, hi * y1], fill=WHITE)


def _poly(d, hi, pts):
    d.polygon([(hi * x, hi * y) for x, y in pts], fill=WHITE)


def _glyph(fn):
    """Wrap a unit-square drawing function into an ICONS-compatible one."""
    def draw(size):
        img, d, hi = _canvas(size)
        fn(d, hi)
        return _finish(img, size)
    return draw


def _power(d, hi):
    d.arc([hi * 0.18, hi * 0.18, hi * 0.82, hi * 0.82], start=-60, end=240,
          fill=WHITE, width=_sw(hi))
    _line(d, hi, 0.5, 0.10, 0.5, 0.46)


def _battery(d, hi):
    _box(d, hi, 0.10, 0.28, 0.80, 0.72)
    _fill(d, hi, 0.82, 0.42, 0.92, 0.58)
    _fill(d, hi, 0.18, 0.36, 0.52, 0.64)


def _plug(d, hi):
    _line(d, hi, 0.34, 0.08, 0.34, 0.34)
    _line(d, hi, 0.66, 0.08, 0.66, 0.34)
    _fill(d, hi, 0.22, 0.36, 0.78, 0.60)
    d.pieslice([hi * 0.22, hi * 0.36, hi * 0.78, hi * 0.86], start=0, end=180, fill=WHITE)
    _line(d, hi, 0.5, 0.74, 0.5, 0.94)


def _bulb(d, hi):
    _disc(d, hi, 0.5, 0.42, 0.26)
    _fill(d, hi, 0.40, 0.62, 0.60, 0.76)
    _fill(d, hi, 0.42, 0.80, 0.58, 0.88)


def _torch(d, hi):
    _poly(d, hi, [(0.30, 0.10), (0.70, 0.10), (0.62, 0.32), (0.38, 0.32)])
    _fill(d, hi, 0.42, 0.34, 0.58, 0.90)


def _eye(d, hi):
    d.chord([hi * 0.06, hi * 0.20, hi * 0.94, hi * 0.80], start=180, end=360,
            fill=WHITE)
    d.chord([hi * 0.06, hi * 0.20, hi * 0.94, hi * 0.80], start=0, end=180,
            fill=WHITE)
    d.ellipse([hi * 0.40, hi * 0.38, hi * 0.60, hi * 0.62], fill=TRANSPARENT)


def _camera(d, hi):
    _poly(d, hi, [(0.32, 0.18), (0.68, 0.18), (0.74, 0.30), (0.26, 0.30)])
    _fill(d, hi, 0.08, 0.30, 0.92, 0.84)
    d.ellipse([hi * 0.36, hi * 0.42, hi * 0.64, hi * 0.72], fill=TRANSPARENT)


def _lock_body(d, hi, shackle_y):
    d.arc([hi * 0.28, hi * shackle_y, hi * 0.72, hi * (shackle_y + 0.44)],
          start=180, end=360, fill=WHITE, width=_sw(hi))
    _fill(d, hi, 0.20, 0.46, 0.80, 0.88)


def _lock(d, hi):
    _lock_body(d, hi, 0.14)


def _unlock(d, hi):
    d.arc([hi * 0.44, hi * 0.10, hi * 0.88, hi * 0.54], start=180, end=340,
          fill=WHITE, width=_sw(hi))
    _fill(d, hi, 0.14, 0.46, 0.74, 0.88)


def _bell(d, hi):
    d.pieslice([hi * 0.18, hi * 0.16, hi * 0.82, hi * 0.86], start=180, end=360, fill=WHITE)
    _fill(d, hi, 0.18, 0.60, 0.82, 0.72)
    _disc(d, hi, 0.5, 0.84, 0.09)
    _disc(d, hi, 0.5, 0.14, 0.07)


def _siren(d, hi):
    d.pieslice([hi * 0.24, hi * 0.30, hi * 0.76, hi * 0.96], start=180, end=360, fill=WHITE)
    _fill(d, hi, 0.18, 0.74, 0.82, 0.86)
    _line(d, hi, 0.14, 0.30, 0.02, 0.20)
    _line(d, hi, 0.86, 0.30, 0.98, 0.20)
    _line(d, hi, 0.5, 0.22, 0.5, 0.06)


def _antenna(d, hi):
    # Mast + broadcast arcs, all fully inside the canvas.
    _line(d, hi, 0.5, 0.46, 0.5, 0.92)
    _fill(d, hi, 0.30, 0.88, 0.70, 0.96)
    _disc(d, hi, 0.5, 0.42, 0.09)
    d.arc([hi * 0.26, hi * 0.18, hi * 0.74, hi * 0.66], start=200, end=340,
          fill=WHITE, width=_sw(hi))
    d.arc([hi * 0.10, hi * 0.02, hi * 0.90, hi * 0.82], start=210, end=330,
          fill=WHITE, width=_sw(hi))


def _signal(d, hi):
    for i, (x, h) in enumerate([(0.14, 0.24), (0.38, 0.42), (0.62, 0.60), (0.86, 0.78)]):
        _fill(d, hi, x - 0.09, 0.88 - h, x + 0.09, 0.88)


def _play(d, hi):
    _poly(d, hi, [(0.26, 0.12), (0.86, 0.5), (0.26, 0.88)])


def _pause(d, hi):
    _fill(d, hi, 0.24, 0.14, 0.42, 0.86)
    _fill(d, hi, 0.58, 0.14, 0.76, 0.86)


def _stop(d, hi):
    _fill(d, hi, 0.20, 0.20, 0.80, 0.80)


def _record(d, hi):
    _disc(d, hi, 0.5, 0.5, 0.32)


def _next(d, hi):
    _poly(d, hi, [(0.16, 0.16), (0.62, 0.5), (0.16, 0.84)])
    _fill(d, hi, 0.68, 0.16, 0.84, 0.84)


def _prev(d, hi):
    _poly(d, hi, [(0.84, 0.16), (0.38, 0.5), (0.84, 0.84)])
    _fill(d, hi, 0.16, 0.16, 0.32, 0.84)


def _star(d, hi):
    pts = []
    for i in range(10):
        ang = math.radians(-90 + i * 36)
        r = 0.44 if i % 2 == 0 else 0.18
        pts.append((0.5 + math.cos(ang) * r, 0.5 + math.sin(ang) * r))
    _poly(d, hi, pts)


def _heart(d, hi):
    d.ellipse([hi * 0.10, hi * 0.18, hi * 0.52, hi * 0.60], fill=WHITE)
    d.ellipse([hi * 0.48, hi * 0.18, hi * 0.90, hi * 0.60], fill=WHITE)
    _poly(d, hi, [(0.10, 0.44), (0.90, 0.44), (0.5, 0.92)])


def _warning(d, hi):
    _poly(d, hi, [(0.5, 0.08), (0.96, 0.88), (0.04, 0.88)])
    d.rectangle([hi * 0.45, hi * 0.38, hi * 0.55, hi * 0.66], fill=TRANSPARENT)
    d.ellipse([hi * 0.44, hi * 0.72, hi * 0.56, hi * 0.84], fill=TRANSPARENT)


def _info(d, hi):
    _ring(d, hi, 0.5, 0.5, 0.42)
    _disc(d, hi, 0.5, 0.28, 0.07)
    _fill(d, hi, 0.43, 0.42, 0.57, 0.76)


def _question(d, hi):
    _ring(d, hi, 0.5, 0.5, 0.42)
    d.arc([hi * 0.32, hi * 0.20, hi * 0.68, hi * 0.52], start=160, end=20,
          fill=WHITE, width=_sw(hi))
    _line(d, hi, 0.5, 0.46, 0.5, 0.60)
    _disc(d, hi, 0.5, 0.74, 0.07)


def _check(d, hi):
    w = round(hi * 0.13)
    _line(d, hi, 0.14, 0.52, 0.40, 0.78, w)
    _line(d, hi, 0.40, 0.78, 0.88, 0.22, w)


def _cross(d, hi):
    w = round(hi * 0.13)
    _line(d, hi, 0.18, 0.18, 0.82, 0.82, w)
    _line(d, hi, 0.82, 0.18, 0.18, 0.82, w)


def _plus(d, hi):
    _fill(d, hi, 0.42, 0.12, 0.58, 0.88)
    _fill(d, hi, 0.12, 0.42, 0.88, 0.58)


def _minus(d, hi):
    _fill(d, hi, 0.12, 0.42, 0.88, 0.58)


def _home(d, hi):
    _poly(d, hi, [(0.5, 0.08), (0.96, 0.48), (0.04, 0.48)])
    _fill(d, hi, 0.16, 0.46, 0.84, 0.90)
    d.rectangle([hi * 0.42, hi * 0.62, hi * 0.58, hi * 0.90], fill=TRANSPARENT)


def _target(d, hi):
    _ring(d, hi, 0.5, 0.5, 0.42)
    _ring(d, hi, 0.5, 0.5, 0.22)
    _disc(d, hi, 0.5, 0.5, 0.07)


def _compass(d, hi):
    _ring(d, hi, 0.5, 0.5, 0.42)
    # Needle: solid north half, outlined south half -- the standard compass
    # read, and legible once the ring shrinks to 32px.
    _poly(d, hi, [(0.5, 0.18), (0.66, 0.58), (0.5, 0.50), (0.34, 0.58)])
    d.polygon([(hi * 0.5, hi * 0.82), (hi * 0.34, hi * 0.42),
               (hi * 0.5, hi * 0.50), (hi * 0.66, hi * 0.42)],
              outline=WHITE, width=max(1, round(hi * 0.05)))


def _wrench(d, hi):
    d.arc([hi * 0.10, hi * 0.10, hi * 0.58, hi * 0.58], start=120, end=40,
          fill=WHITE, width=round(hi * 0.13))
    _line(d, hi, 0.44, 0.44, 0.86, 0.86, round(hi * 0.15))


def _timer(d, hi):
    _ring(d, hi, 0.5, 0.56, 0.36)
    _fill(d, hi, 0.38, 0.06, 0.62, 0.16)
    _line(d, hi, 0.5, 0.56, 0.5, 0.32)
    _line(d, hi, 0.5, 0.56, 0.68, 0.62)


def _gauge(d, hi):
    d.arc([hi * 0.06, hi * 0.16, hi * 0.94, hi * 1.04], start=180, end=360,
          fill=WHITE, width=_sw(hi))
    _line(d, hi, 0.5, 0.60, 0.74, 0.32)
    _disc(d, hi, 0.5, 0.60, 0.08)


def _fire(d, hi):
    # Outer flame: a teardrop leaning off vertical, with an inner cut-out
    # so it reads as fire and not a leaf at 32px.
    _poly(d, hi, [(0.52, 0.04), (0.74, 0.30), (0.80, 0.24), (0.86, 0.52),
                  (0.78, 0.78), (0.56, 0.94), (0.30, 0.90), (0.16, 0.68),
                  (0.22, 0.44), (0.34, 0.54), (0.36, 0.30)])
    d.polygon([(hi * 0.52, hi * 0.44), (hi * 0.66, hi * 0.66),
               (hi * 0.56, hi * 0.84), (hi * 0.40, hi * 0.72),
               (hi * 0.44, hi * 0.56)], fill=TRANSPARENT)


def _chat(d, hi):
    _fill(d, hi, 0.08, 0.16, 0.92, 0.66)
    _poly(d, hi, [(0.24, 0.64), (0.46, 0.64), (0.24, 0.92)])


def _hand(d, hi):
    # Three fingers + thumb over a rounded palm, with transparent gaps
    # between the fingers so the silhouette still reads as a hand.
    for x0, y0 in ((0.28, 0.26), (0.45, 0.16), (0.62, 0.26)):
        d.rounded_rectangle([hi * x0, hi * y0, hi * (x0 + 0.13), hi * 0.66],
                            radius=hi * 0.065, fill=WHITE)
    d.rounded_rectangle([hi * 0.14, hi * 0.46, hi * 0.28, hi * 0.70],
                        radius=hi * 0.06, fill=WHITE)
    d.pieslice([hi * 0.16, hi * 0.48, hi * 0.84, hi * 0.98], start=0, end=180, fill=WHITE)
    _fill(d, hi, 0.16, 0.60, 0.84, 0.74)


def _rotate(d, hi, cw=True):
    d.arc([hi * 0.14, hi * 0.14, hi * 0.86, hi * 0.86],
          start=(20 if cw else 160), end=(340 if cw else 480),
          fill=WHITE, width=_sw(hi))
    if cw:
        _poly(d, hi, [(0.86, 0.10), (0.96, 0.44), (0.66, 0.34)])
    else:
        _poly(d, hi, [(0.14, 0.10), (0.34, 0.34), (0.04, 0.44)])


def _shield(d, hi):
    _poly(d, hi, [(0.5, 0.06), (0.90, 0.22), (0.90, 0.52),
                  (0.5, 0.94), (0.10, 0.52), (0.10, 0.22)])


def _radar(d, hi):
    _ring(d, hi, 0.5, 0.5, 0.42)
    _ring(d, hi, 0.5, 0.5, 0.20)
    _line(d, hi, 0.5, 0.5, 0.82, 0.26)


def _drop(d, hi):
    _poly(d, hi, [(0.5, 0.06), (0.80, 0.50), (0.20, 0.50)])
    d.pieslice([hi * 0.18, hi * 0.24, hi * 0.82, hi * 0.92], start=0, end=180, fill=WHITE)


EXTRA_ICONS = {
    "power": _glyph(_power),
    "battery": _glyph(_battery),
    "plug": _glyph(_plug),
    "bulb": _glyph(_bulb),
    "torch": _glyph(_torch),
    "eye": _glyph(_eye),
    "camera": _glyph(_camera),
    "lock": _glyph(_lock),
    "unlock": _glyph(_unlock),
    "bell": _glyph(_bell),
    "siren": _glyph(_siren),
    "antenna": _glyph(_antenna),
    "signal": _glyph(_signal),
    "play": _glyph(_play),
    "pause": _glyph(_pause),
    "stop": _glyph(_stop),
    "record": _glyph(_record),
    "next": _glyph(_next),
    "prev": _glyph(_prev),
    "star": _glyph(_star),
    "heart": _glyph(_heart),
    "warning": _glyph(_warning),
    "info": _glyph(_info),
    "question": _glyph(_question),
    "check": _glyph(_check),
    "cross": _glyph(_cross),
    "plus": _glyph(_plus),
    "minus": _glyph(_minus),
    "home": _glyph(_home),
    "target": _glyph(_target),
    "compass": _glyph(_compass),
    "wrench": _glyph(_wrench),
    "timer": _glyph(_timer),
    "gauge": _glyph(_gauge),
    "fire": _glyph(_fire),
    "chat": _glyph(_chat),
    "hand": _glyph(_hand),
    "rotate-cw": _glyph(lambda d, hi: _rotate(d, hi, True)),
    "rotate-ccw": _glyph(lambda d, hi: _rotate(d, hi, False)),
    "shield": _glyph(_shield),
    "radar": _glyph(_radar),
    "drop": _glyph(_drop),
}
ICONS.update(EXTRA_ICONS)


# ---- Emoji icons (2026-08-05) ---------------------------------------------
# Full-COLOUR bitmaps, not masks: an emoji without its colour is an
# unreadable blob, so these ship as ordinary PNGs and main.lua draws them
# with lcd.drawBitmap (which scales) instead of lcd.drawMask (which tints
# and never scales). Rasterised from the system colour-emoji font, which
# only accepts specific pixel strikes -- EMOJI_STRIKE is one it renders at;
# every output size is downsampled from that single high-quality render.
EMOJI_FONT = "/System/Library/Fonts/Apple Color Emoji.ttc"
EMOJI_STRIKE = 160

EMOJI = {
    "grin": "\U0001F600", "smile": "\U0001F604", "wink": "\U0001F609",
    "cool": "\U0001F60E", "laugh": "\U0001F602", "love": "\U0001F60D",
    "think": "\U0001F914", "sad": "\U0001F622", "cry": "\U0001F62D",
    "angry": "\U0001F620", "shock": "\U0001F631", "sleep": "\U0001F634",
    "sick": "\U0001F912", "party-face": "\U0001F973", "silly": "\U0001F61C",
    "shush": "\U0001F92B", "zip": "\U0001F910", "nerd": "\U0001F913",
    "star-struck": "\U0001F929", "money-face": "\U0001F911",
    "ghost": "\U0001F47B", "alien": "\U0001F47D", "robot": "\U0001F916",
    "skull": "\U0001F480", "poop": "\U0001F4A9", "clown": "\U0001F921",
    "wave": "\U0001F44B", "thumbs-up": "\U0001F44D", "thumbs-down": "\U0001F44E",
    "ok-hand": "\U0001F44C", "clap": "\U0001F44F", "fist": "\U0001F44A",
    "point-up": "\U0001F446", "point-down": "\U0001F447",
    "point-left": "\U0001F448", "point-right": "\U0001F449",
    "muscle": "\U0001F4AA", "pray": "\U0001F64F", "eyes": "\U0001F440",
    "brain": "\U0001F9E0", "ear": "\U0001F442", "mouth": "\U0001F444",
    "rocket": "\U0001F680", "ufo": "\U0001F6F8", "satellite": "\U0001F6F0",
    "star2": "\U00002B50", "sparkles": "\U00002728", "boom": "\U0001F4A5",
    "fire2": "\U0001F525", "zap": "\U000026A1", "sun": "\U00002600",
    "moon": "\U0001F319", "rainbow": "\U0001F308", "cloud": "\U00002601",
    "snow": "\U00002744", "droplet": "\U0001F4A7", "wind": "\U0001F4A8",
    "music": "\U0001F3B5", "notes": "\U0001F3B6", "trumpet": "\U0001F3BA",
    "drum": "\U0001F941", "bell2": "\U0001F514", "mute": "\U0001F507",
    "speaker2": "\U0001F50A", "mic": "\U0001F3A4", "headphone": "\U0001F3A7",
    "megaphone": "\U0001F4E2", "radio": "\U0001F4FB", "tv": "\U0001F4FA",
    "camera2": "\U0001F4F7", "video": "\U0001F4F9", "phone": "\U0001F4F1",
    "battery2": "\U0001F50B", "plug2": "\U0001F50C", "bulb2": "\U0001F4A1",
    "flashlight": "\U0001F526", "magnet": "\U0001F9F2", "gear2": "\U00002699",
    "wrench2": "\U0001F527", "hammer": "\U0001F528", "screwdriver": "\U0001FA9B",
    "nut-bolt": "\U0001F529", "toolbox": "\U0001F9F0", "gun": "\U0001F52B",
    "bomb": "\U0001F4A3", "shield2": "\U0001F6E1", "key": "\U0001F511",
    "lock2": "\U0001F512", "unlock2": "\U0001F513", "warning2": "\U000026A0",
    "no-entry": "\U000026D4", "stop2": "\U0001F6D1", "recycle": "\U0000267B",
    "check2": "\U00002705", "cross2": "\U0000274C", "question2": "\U00002753",
    "exclaim": "\U00002757", "heart2": "\U00002764", "broken-heart": "\U0001F494",
    "car": "\U0001F697", "truck": "\U0001F69A", "tractor": "\U0001F69C",
    "plane": "\U00002708", "helicopter": "\U0001F681", "boat": "\U0001F6A4",
    "train": "\U0001F686", "bike": "\U0001F6B2", "wheel": "\U0001F6DE",
    "trophy": "\U0001F3C6", "medal": "\U0001F3C5", "target2": "\U0001F3AF",
    "dice": "\U0001F3B2", "game": "\U0001F3AE", "joystick": "\U0001F579",
    "puzzle": "\U0001F9E9", "gift": "\U0001F381", "balloon": "\U0001F388",
    "party": "\U0001F389", "cake": "\U0001F382", "pizza": "\U0001F355",
    "coffee": "\U00002615", "beer": "\U0001F37A", "dog": "\U0001F436",
    "cat": "\U0001F431", "bird": "\U0001F426", "fish": "\U0001F41F",
    "bug": "\U0001F41B", "spider": "\U0001F577", "dinosaur": "\U0001F996",
    "dragon": "\U0001F409", "unicorn": "\U0001F984", "tree": "\U0001F333",
    "flower": "\U0001F337", "leaf": "\U0001F343", "cactus": "\U0001F335",
    "earth": "\U0001F30D", "mountain": "\U000026F0", "wave2": "\U0001F30A",
    "clock": "\U000023F0", "hourglass": "\U000023F3", "calendar": "\U0001F4C5",
    "flag": "\U0001F3C1", "map": "\U0001F5FA", "pin": "\U0001F4CD",
    "eye2": "\U0001F441", "footprint": "\U0001F463", "run": "\U0001F3C3",
    "dance": "\U0001F57A", "wizard": "\U0001F9D9", "crown": "\U0001F451",
    "gem": "\U0001F48E", "coin": "\U0001FA99", "money": "\U0001F4B0",
}


def draw_emoji(char, size):
    """One emoji rasterised to `size` px, alpha preserved."""
    from PIL import ImageFont
    font = ImageFont.truetype(EMOJI_FONT, EMOJI_STRIKE)
    box = EMOJI_STRIKE * 2
    img = Image.new("RGBA", (box, box), TRANSPARENT)
    d = ImageDraw.Draw(img)
    d.text((box * 0.1, box * 0.1), char, font=font, embedded_color=True)
    bbox = img.getbbox()
    if bbox is None:
        return None
    glyph = img.crop(bbox)
    # Square it off (letterbox into a transparent square) so every emoji
    # lands on the same optical grid rather than stretching to fit.
    side = max(glyph.size)
    square = Image.new("RGBA", (side, side), TRANSPARENT)
    square.paste(glyph, ((side - glyph.width) // 2, (side - glyph.height) // 2))
    return square.resize((size, size), Image.LANCZOS)

def draw_emblem(size):
    hi = size * SUPERSAMPLE
    img = Image.new("RGBA", (hi, hi), TRANSPARENT)
    d = ImageDraw.Draw(img)
    cx = cy = hi / 2

    outer_r = hi * 0.47
    d.ellipse([cx - outer_r, cy - outer_r, cx + outer_r, cy + outer_r], fill=STEEL)

    body_r = hi * 0.42
    d.ellipse([cx - body_r, cy - body_r, cx + body_r, cy + body_r], fill=HULL)

    eye_cx, eye_cy = cx, cy - hi * 0.04
    eye_r = hi * 0.20
    d.ellipse([eye_cx - eye_r, eye_cy - eye_r, eye_cx + eye_r, eye_cy + eye_r], fill=BLUE)

    highlight_r = hi * 0.09
    d.ellipse([eye_cx - highlight_r, eye_cy - highlight_r,
               eye_cx + highlight_r, eye_cy + highlight_r], fill=ORANGE)

    # A few lower-rim panel rivets for astromech texture.
    rivet_r = hi * 0.018
    for angle_deg in (200, 250, 290, 340):
        angle = math.radians(angle_deg)
        rx = cx + math.cos(angle) * body_r * 0.85
        ry = cy + math.sin(angle) * body_r * 0.85
        d.ellipse([rx - rivet_r, ry - rivet_r, rx + rivet_r, ry + rivet_r], fill=STEEL)

    return _finish(img, size)



# ---- Configurator data modules (2026-08-05) -------------------------------
# The visual configurator has to SHOW these icons, and its deliverable is a
# single double-clickable HTML file -- it cannot fetch ../scripts/droidix/
# icons/ over file://. So the mask set is embedded as base64 data URIs
# (~60KB for the whole set, small enough to inline), while emoji are NOT:
# 153 colour PNGs would add ~1MB to the artifact, and every browser already
# has the same colour-emoji font this script rasterised from, so the
# configurator draws them as text from the slug -> character map below and
# gets a pixel-equivalent preview for free.
CONFIGURATOR_DATA_DIR = os.path.join("tools", "configurator", "data")


def write_configurator_data():
    import base64

    icons_path = os.path.join(CONFIGURATOR_DATA_DIR, "icons.mjs")
    emoji_path = os.path.join(CONFIGURATOR_DATA_DIR, "emoji.mjs")

    lines = [
        "// GENERATED - run tools/gen-icons.py; do not edit by hand.",
        "// Base64 data URIs for every MASK icon (the 48px variant), so the",
        "// single-file configurator can draw real icons offline. Emoji are",
        "// not here on purpose -- see data/emoji.mjs.",
        "export const iconDataUris = {",
    ]
    for name in sorted(ICONS):
        with open(os.path.join(OUT_DIR, "%s-48.png" % name), "rb") as fh:
            b64 = base64.b64encode(fh.read()).decode("ascii")
        lines.append('  "%s": "data:image/png;base64,%s",' % (name, b64))
    lines.append("};")
    lines.append("")
    with open(icons_path, "w") as fh:
        fh.write("\n".join(lines))

    elines = [
        "// GENERATED - run tools/gen-icons.py; do not edit by hand.",
        "// slug -> emoji character, for the icon named \"emoji-<slug>\".",
        "// The radio draws a rasterised PNG of this character; the",
        "// configurator draws the character itself, which is the same",
        "// artwork from the same font.",
        "export const emojiChars = {",
    ]
    for slug in sorted(EMOJI):
        elines.append('  "%s": "%s",' % (slug, EMOJI[slug]))
    elines.append("};")
    elines.append("")
    with open(emoji_path, "w") as fh:
        fh.write("\n".join(elines))

    return [icons_path, emoji_path]

def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    written = []
    for name in sorted(ICONS):
        fn = ICONS[name]
        for size in MASK_SIZES:
            img = fn(size)
            assert img.size == (size, size), (name, size, img.size)
            assert img.mode == "RGBA", (name, size, img.mode)
            path = os.path.join(OUT_DIR, "%s-%d.png" % (name, size))
            img.save(path)
            written.append(path)

    for slug in sorted(EMOJI):
        char = EMOJI[slug]
        for size in MASK_SIZES:
            img = draw_emoji(char, size)
            if img is None:
                print("skip (font has no glyph):", slug)
                continue
            path = os.path.join(OUT_DIR, "emoji-%s-%d.png" % (slug, size))
            img.save(path)
            written.append(path)

    emblem = draw_emblem(EMBLEM_SIZE)
    assert emblem.size == (EMBLEM_SIZE, EMBLEM_SIZE)
    emblem_path = os.path.join(OUT_DIR, "droidix-emblem.png")
    emblem.save(emblem_path)
    written.append(emblem_path)

    written.extend(write_configurator_data())

    for path in written:
        print("wrote", path)
    print("total: %d files" % len(written))


if __name__ == "__main__":
    main()
