#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Matt Collins
"""Droidix design mockup renderer.

Replicates the ETHOS drawing model (filled rects, lines, native-size masks,
fixed font sizes) with Pillow so the UI design can be iterated and REVIEWED
as images before touching Lua. Layout math mirrors scripts/droidix/ui/*.lua.

Usage: python3 tools/mockup.py [outdir]   (default tools/mockups/)
Renders: current design + proposed redesign at tool (784x426) and
widget-zone (784x300) sizes.
"""
import sys, os
from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "mockups")
os.makedirs(OUT, exist_ok=True)

# ---- theme tokens (mirror ui/theme.lua) ------------------------------------
HULL      = (0x1A, 0x1D, 0x21)
PANEL     = (0x2A, 0x2F, 0x35)
PANEL_HI  = (0x3D, 0x44, 0x4C)
STEEL     = (0x8E, 0x99, 0xA3)
WHITE     = (0xE8, 0xEC, 0xEF)
BLUE      = (0x2E, 0x67, 0xC8)
CAUTION   = (0xE8, 0x84, 0x2A)
OK        = (0x4C, 0xAF, 0x6E)
ALERT     = (0xD9, 0x46, 0x3C)

STRIP_H, RAIL_H, GUTTER, GUTTER_C = 56, 32, 16, 6
COLS, ROWS, MIN_CELL_H = 10, 6, 24

def font(size, bold=False):
    for name in (["/System/Library/Fonts/Helvetica.ttc"]):
        try:
            return ImageFont.truetype(name, size, index=1 if bold else 0)
        except Exception:
            pass
    return ImageFont.load_default()

F_XS, F_S, F_M, F_MB, F_LB = font(11), font(13), font(15), font(15, True), font(19, True)

def gap_for(h):
    content = h - STRIP_H - RAIL_H
    return GUTTER if (content - (ROWS + 1) * GUTTER) // ROWS >= MIN_CELL_H else GUTTER_C

def cell_rect(area, at, w, h, gap):
    cw = max(1, (area[2] - gap * (COLS + 1)) // COLS)
    ch = max(1, (area[3] - gap * (ROWS + 1)) // ROWS)
    c0, r0 = (at - 1) % COLS, (at - 1) // COLS
    return (area[0] + gap + c0 * (cw + gap), area[1] + gap + r0 * (ch + gap),
            cw * w + gap * (w - 1), ch * h + gap * (h - 1))

def ctext(d, cx, cy, s, f, fill, anchor="mm"):
    d.text((cx, cy), s, font=f, fill=fill, anchor=anchor)

SOUNDS = ["Beep", "Whistle", "Chirp", "Scream", "Laugh", "Grumble",
          "Alarm", "Chat 1", "Chat 2", "Sad", "Excited", "Random"]
AT = [1, 3, 5, 7, 9, 21, 23, 25, 27, 29, 41, 43]

def speaker_icon(d, cx, cy, size, fill):
    s = size / 32.0
    d.polygon([(cx-10*s, cy-4*s), (cx-4*s, cy-4*s), (cx+2*s, cy-10*s),
               (cx+2*s, cy+10*s), (cx-4*s, cy+4*s), (cx-10*s, cy+4*s)], fill=fill)
    d.arc([cx+4*s, cy-7*s, cx+13*s, cy+7*s], -60, 60, fill=fill, width=max(1, int(2*s)))

# ---- v2 redesign: Kyberpad-energy arcade buttons on astromech console ------
# All shapes are ETHOS-replicable: rounded rect = 2 rects + 4 filled circles;
# "gloss" = a precomputed lighter top band of the face color (shipped as
# palette pairs), not a gradient.
BEZEL = (0x10, 0x13, 0x16)

def lighten(c, f=0.22):
    return tuple(min(255, int(v + (255 - v) * f)) for v in c)

def darken(c, f=0.45):
    return tuple(int(v * (1 - f)) for v in c)

FACES = {  # per-button color faces (config `color` field) -> face, text
    "orange": (CAUTION, HULL), "green": (OK, HULL), "blue": (BLUE, WHITE),
    "red": (ALERT, WHITE), "steel": (PANEL_HI, WHITE),
}

def rrect(d, box, fill, r=10):
    d.rounded_rectangle(box, radius=r, fill=fill)

def arcade_button(d, x, y, w, h, face, text_col, label, pressed=False,
                  latched=None, icon=None, fL=None, fM=None):
    # bezel: darker ring seated into the hull
    rrect(d, [x, y, x + w, y + h], BEZEL, r=12)
    fx, fy, fw, fh = x + 3, y + 3, w - 6, h - 6
    body = lighten(face, 0.12) if pressed else face
    if latched is False:  # latched-off: dim socketed face
        body = darken(face, 0.45)
        text_col = (0xC8, 0xCE, 0xD4)
    rrect(d, [fx, fy, fx + fw, fy + fh], body, r=9)
    # gloss: lighter top band (precomputed tone, flat — ETHOS-safe);
    # bright faces get a visible sheen, dark faces only a whisper (a strong
    # band on dark faces reads as a border, not gloss)
    is_bright = sum(body) > 340
    gloss_h = min(int(fh * 0.38), 26)   # cap: deep faces get a sheen, not a split
    gloss = Image.new("RGB", (max(1, fw - 8), max(1, gloss_h)),
                      lighten(body, 0.14 if is_bright else 0.06))
    d._image.paste(gloss, (fx + 4, fy + 3))
    if latched is True:  # engaged: white seat line under the face
        d.rectangle([fx + 8, fy + fh - 4, fx + fw - 8, fy + fh - 2], fill=WHITE)
    cy = fy + fh // 2
    if icon:
        isz = 48 if min(fw, fh) >= 110 else 32   # icon scales with button
        # icon + label as one centered group
        gh = isz + 10 + 18
        icon(d, fx + fw // 2, cy - gh // 2 + isz // 2, isz, text_col)
        ctext(d, fx + fw // 2, cy + gh // 2 - 9, label, fM, text_col)
    else:
        ctext(d, fx + fw // 2, cy, label, fL if fh >= 56 else fM, text_col)

STRIP_H2 = 34  # shallow header (v3): no title, one battery, signal, drive, gear

def draw_redesign(W, H, path, batt=(12.4, 11.9), drive=False, page="SOUNDS"):
    global STRIP_H
    STRIP_H = STRIP_H2
    img = Image.new("RGB", (W, H), HULL)
    d = ImageDraw.Draw(img)
    gap = gap_for(H)

    # ---- status strip v3: single shallow band, orange baseline
    d.rectangle([0, 0, W, STRIP_H - 1], fill=PANEL)
    d.rectangle([0, STRIP_H - 3, W, STRIP_H - 1], fill=CAUTION)
    cy = (STRIP_H - 3) // 2
    # battery: one 8-seg cell + voltage, vertically centered
    v = batt[0]
    segx = 12
    frac = 0 if v is None else max(0.0, min(1.0, (v - 10.5) / (12.6 - 10.5)))
    lit = round(frac * 8)
    for sgi in range(8):
        c = (OK if v and v > 11.1 else (CAUTION if v else PANEL_HI)) if sgi < lit else PANEL_HI
        d.rectangle([segx + sgi * 13, cy - 7, segx + sgi * 13 + 10, cy + 7], fill=c)
    ctext(d, segx + 8 * 13 + 8, cy, ("%.1fV" % v) if v else "--", F_S,
          WHITE if v else STEEL, anchor="lm")
    # signal: 4 ascending bars, lit by strength (unlit steel outline feel)
    sx = segx + 8 * 13 + 70
    for bi in range(4):
        bh = 5 + bi * 4
        col = OK if bi < 3 else PANEL_HI   # demo: 3/4 signal
        d.rectangle([sx + bi * 8, cy + 8 - bh, sx + bi * 8 + 5, cy + 8], fill=col)
    # right: compact DRIVE chip + gear slot
    gear_w = 34
    chip_w, chip_h = 66, 20
    chip_x = W - gear_w - chip_w - 10
    chip_col = CAUTION if drive else PANEL_HI
    d.rectangle([chip_x, cy - chip_h // 2, chip_x + chip_w, cy + chip_h // 2], fill=chip_col)
    ctext(d, chip_x + chip_w // 2, cy, "DRIVE" if drive else "SAFE",
          F_MB, HULL if drive else STEEL)
    d.rectangle([W - gear_w, 0, W, STRIP_H - 3], fill=HULL)
    ctext(d, W - gear_w // 2, cy, "⚙", font(18), STEEL)

    # ---- grid: varied-size demo layout (heroes, standards, compacts)
    area = (0, STRIP_H, W, H - STRIP_H - RAIL_H)
    # (name, at, w, h, color, opts)
    LAYOUT = [
        ("BEEP",    1, 3, 3, "orange", dict(icon=speaker_icon)),   # hero
        ("WHISTLE", 4, 2, 3, "orange", {}),
        ("CHIRP",   6, 2, 3, "orange", dict(pressed=True)),
        ("SCREAM",  8, 3, 3, "orange", {}),                         # hero
        ("LAUGH",  31, 2, 2, "green", {}),
        ("GRUMBLE",33, 2, 2, "green", {}),
        ("ALARM",  35, 2, 2, "red", {}),
        ("SAD",    37, 2, 2, "blue", dict(latched=True)),
        ("EXCITED",39, 2, 2, "blue", dict(latched=False)),
        ("CHAT 1", 51, 2, 1, "steel", {}),
        ("CHAT 2", 53, 2, 1, "steel", {}),
        ("RANDOM", 57, 4, 1, "red", {}),                            # wide bar
    ]
    for name, at, wc, hc, color, opts in LAYOUT:
        x, y, w, h = cell_rect(area, at, wc, hc, gap)
        face, tcol = FACES[color]
        arcade_button(d, x, y, w, h, face, tcol, name,
                      pressed=opts.get("pressed", False),
                      latched=opts.get("latched"),
                      icon=opts.get("icon"),
                      fL=F_LB, fM=F_MB)

    # ---- tab rail: real segments, orange block on active
    ry = H - RAIL_H
    d.rectangle([0, ry, W, H], fill=(0x20, 0x24, 0x29))
    d.rectangle([0, ry, W, ry + 1], fill=PANEL_HI)
    tabs = ["SOUNDS", "MOVES", "MOODS", "SLIDERS"]
    tw = W // len(tabs)
    for i, t in enumerate(tabs):
        tx = i * tw
        active = i == 0
        if active:
            d.rectangle([tx, ry, tx + tw, ry + 3], fill=CAUTION)
        ctext(d, tx + tw // 2, ry + RAIL_H // 2 + 1, t, F_S, WHITE if active else STEEL)
        if i:
            d.rectangle([tx, ry + 8, tx + 1, H - 8], fill=PANEL_HI)
    img.save(path)
    return path

# ---- current (shipped) design, for honest comparison -----------------------
def draw_current(W, H, path):
    img = Image.new("RGB", (W, H), HULL)
    d = ImageDraw.Draw(img)
    gap = gap_for(H)
    d.rectangle([0, 0, W, STRIP_H - 1], fill=PANEL)
    ctext(d, 40, 20, "--", F_XS, STEEL)
    ctext(d, 40, 36, "--", F_XS, STEEL)
    ctext(d, W // 2, STRIP_H // 2, "S O U N D S", F_XS, STEEL)
    d.rectangle([W - 130, 6, W - 60, 26], outline=STEEL)
    ctext(d, W - 95, 16, "SAFE", F_XS, STEEL)
    ctext(d, W - 95, 36, "17:34  RSSI --", F_XS, STEEL)
    d.rectangle([W - 44, 10, W - 8, 46], fill=PANEL)
    ctext(d, W - 26, 28, "⚙", font(18), STEEL)
    area = (0, STRIP_H, W, H - STRIP_H - RAIL_H)
    for i, name in enumerate(SOUNDS):
        x, y, w, h = cell_rect(area, AT[i], 2, 2, gap)
        d.rectangle([x, y, x + w, y + h], fill=PANEL)
        d.rectangle([x, y, x + w, y + 2], fill=PANEL_HI)   # bevel band (reads as border)
        d.rectangle([x, y, x + 4, y + h], fill=STEEL)      # kind bar (bright)
        d.rectangle([x, y + h - 1, x + w, y + h], fill=(0x14, 0x17, 0x1A))
        if name == "Beep":
            speaker_icon(d, x + 22, y + h // 2, 26, WHITE)
            ctext(d, x + 40, y + h // 2, name, F_LB, WHITE, anchor="lm")
        else:
            ctext(d, x + w // 2, y + h // 2, name, F_LB, WHITE)
    ry = H - RAIL_H
    d.rectangle([0, ry, W, ry + 1], fill=PANEL_HI)
    ctext(d, 12, ry + RAIL_H // 2, "Sounds", F_S, WHITE, anchor="lm")
    for i in range(4):
        c = WHITE if i == 0 else PANEL_HI
        d.ellipse([W - 60 + i * 12, ry + RAIL_H // 2 - 3, W - 54 + i * 12, ry + RAIL_H // 2 + 3], fill=c)
    img.save(path)
    return path

if __name__ == "__main__":
    print(draw_current(784, 426, os.path.join(OUT, "current-tool.png")))
    print(draw_redesign(784, 426, os.path.join(OUT, "redesign-tool.png")))
    print(draw_redesign(784, 300, os.path.join(OUT, "redesign-widget.png")))
    print(draw_redesign(784, 426, os.path.join(OUT, "redesign-drive.png"), drive=True))
