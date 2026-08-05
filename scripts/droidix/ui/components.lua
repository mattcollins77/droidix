-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Matt Collins
-- Droidix UI components: pure layout/hit-test + draw helpers.
-- Draw helpers take lcdLike as a parameter and are exercised in the simulator.
-- Draw-call signatures VERIFIED (Task 11) against the live LuaDoc
-- (frsky-rc.com/.../LuaDoc/namespacelcd.html): lcd.drawFilledRectangle is
-- documented as (x, y, w, h) only — no radius/rounding parameter. See
-- ui/theme.lua's BTN_RADIUS/GAUGE_RADIUS comments for the corner-radius
-- caveat this implies for the draw helpers below.
-- FONT TRUTH (Task 1, grid-UI redesign, superseding the FONT_STD/BOLD/
-- ITALIC claim below): the frsky-rc.com live LuaDoc cited above serves
-- stale 1.6.x content. The authoritative, version-pinned reference is the
-- vendored 26.1.0-RC6 doc, and its "Fonts" constants group
-- (docs/luadoc-26.1.0-rc6/namespacebase.html:78-102) lists exactly these
-- 12 FONT_* constants, and ONLY these — FONT_STD, FONT_BOLD, and
-- FONT_ITALIC do NOT exist in 26.1.0-RC6:
--   FONT_XXS
--   FONT_XS       FONT_XS_BOLD
--   FONT_S        FONT_S_BOLD
--   FONT_M        FONT_M_BOLD    FONT_M_ITALIC
--   FONT_L        FONT_L_BOLD
--   FONT_XL
--   FONT_XXL
-- Every FONT_* reference in this file and in main.lua has been swept
-- against this list (Task 1); all pre-existing usages (FONT_L_BOLD,
-- FONT_S, FONT_XS below; FONT_XXL, FONT_S in main.lua) were already valid
-- 26.1.0 names, so no call sites needed replacing. TH.BTN_FONTS
-- (ui/theme.lua) is the auto-fit fallback order for button labels, consumed
-- via CP.fitText below.
-- VERIFIED (Task 2, astromech redesign, same LuaDoc): lcd.drawFilledCircle
-- (x, y, r) and lcd.drawRectangle (x, y, w, h, [thickness=1]) both exist and
-- are used below — the status strip's SAFE chip outline is the main
-- surviving hollow-rect use (drawSegGauge's own missing-state hollow
-- outline was REPLACED by filled pal.card blocks in Task 3, see
-- CP.drawSegGauge below).
-- VERIFIED (Task 3, visual system v2, same LuaDoc): lcd.drawCircle(x, y, r)
-- (hollow, namespacelcd.html:307-333) and lcd.drawMask(x, y, mask) (native
-- size only, no w/h args, namespacelcd.html:457-481 — tinted by whatever
-- lcd.color() is set to beforehand, exactly like every other draw
-- primitive here, NOT a parameter of drawMask itself) both exist and are
-- used below — CP.drawTabRail's inactive position dots, and
-- CP.drawButton/CP.drawGear's optional icon masks, respectively. Masks are
-- NEVER scaled (confirmed by omission — issue #2284 in
-- docs/research/ethos-image-ui.md §1.1 — and by the Mask handle exposing
-- no width()/height() query, unlike the unrelated Bitmap class), so icon
-- placement below uses TH.ICON_SIZE/TH.GEAR_SIZE as LAYOUT nominals only,
-- never passed to drawMask.
-- Min ETHOS: 26.1.0
local CP = {}

-- CP.contentArea: LEGACY (fix-wave finding 6, Trivial), unused by main.lua.
-- Still subtracts the retired th.TABBAR_H term (theme.lua's own TABBAR_H
-- comment: "kept defined, unchanged... do not read TABBAR_H from new
-- code"), so its result no longer matches the real content area at all --
-- main.lua has computed its OWN local contentArea() (window minus the
-- header ONLY, no tab-bar/rail term) since the grid-UI/rail-removal tasks
-- (see that function's own comment for why it's a deliberate local copy,
-- not a repoint of this one). Kept defined rather than deleted -- same
-- "kept, legacy, not deleted" convention this codebase applies to retired
-- layout CONSTANTS (theme.lua's TABBAR_H/RAIL_H/RAIL_TEXT_DY/...) -- now
-- extended to this whole HELPER FUNCTION, since deleting it would also
-- silently drop test_components.lua's own direct coverage of it for no
-- functional gain (nothing downstream calls it any more to regress).
function CP.contentArea(th, w, h)
  -- w/h: the ACTUAL drawable window (lcd.getWindowSize()) — ETHOS's title
  -- bar makes it smaller than the physical panel for system tools. The
  -- theme constants are only the pre-first-paint fallback.
  return { x = 0, y = th.STRIP_H,
           w = w or th.SCREEN_W,
           h = (h or th.SCREEN_H) - th.STRIP_H - th.TABBAR_H }
end

function CP.layoutGrid(cols, rows, area, gap)
  local rects = {}
  local cellW = math.floor((area.w - gap * (cols + 1)) / cols)
  local cellH = math.floor((area.h - gap * (rows + 1)) / rows)
  for row = 1, rows do
    for col = 1, cols do
      rects[#rects + 1] = {
        x = area.x + gap + (col - 1) * (cellW + gap),
        y = area.y + gap + (row - 1) * (cellH + gap),
        w = cellW, h = cellH,
      }
    end
  end
  return rects
end

function CP.hitTest(regions, x, y)
  for i = 1, #regions do
    local r = regions[i]
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
      return r
    end
  end
  return nil
end

-- CP.fitText(lcdLike, fontNames, text, maxW) -> fontName|nil
-- Text auto-fit helper (Task 1). fontNames is an ORDERED list of font NAME
-- STRINGS (e.g. TH.BTN_FONTS), largest-desired first; each is resolved via
-- _G at call time (not baked in at require-time) so this stays a pure-ish
-- function of the caller's font table, and so a caller can pass e.g.
-- TH.BTN_FONTS unmodified. Names whose global doesn't exist (nil) are
-- skipped entirely -- never passed to lcdLike.font(). Walking in order, each
-- resolved font is set via lcdLike.font(...) and measured with
-- lcdLike.getTextSize(text); the first whose width fits maxW is returned
-- immediately. If lcdLike.getTextSize doesn't exist at all (older/minimal
-- host stub), no measuring is possible -- return the first resolved name
-- unmeasured rather than erroring. If nothing fits, returns the last
-- resolved name (best-effort, so callers always get SOME font to draw
-- with); returns nil only when not one name in the list resolves to a real
-- global.
function CP.fitText(lcdLike, fontNames, text, maxW)
  local lastAvailable = nil
  for i = 1, #fontNames do
    local fontValue = _G[fontNames[i]]
    if fontValue ~= nil then
      lcdLike.font(fontValue)
      lastAvailable = fontNames[i]
      if not lcdLike.getTextSize then
        return lastAvailable
      end
      local w = lcdLike.getTextSize(text)
      if w and w <= maxW then
        return lastAvailable
      end
    end
  end
  return lastAvailable
end

-- ===== Draw helpers (radio/simulator only below this line) =====

-- CP.fillRoundedRect(lcdLike, x, y, w, h, r, color) (Task 1, arcade visual
-- system, spec: "rounded rect = 2 rects + 4 filled circles" -- Global
-- Constraints, since lcd.drawFilledRectangle has no radius parameter, see
-- this file's header). Composition: a horizontal band covering every row
-- EXCEPT the top/bottom `r` rows (full width) plus a vertical band covering
-- every column EXCEPT the left/right `r` columns (full height) -- together
-- these two filled rects cover the whole w*h area except the four r*r
-- corner squares -- then a full drawFilledCircle of radius r, centered
-- exactly on each of those four corner squares, fills each one in with the
-- correct rounded shape (the circle's far side simply overlaps into the
-- already-filled bands, same color, harmless). r is clamped to
-- <= min(w,h)//2 (a radius any larger would make the two bands overlap
-- negatively / the corner circles overlap each other) -- ALWAYS the same 2
-- rect + 4 circle call sequence, even when the clamp pins r down to 0 (a
-- degenerate but still-correct rounded rect, i.e. a plain rect drawn via
-- this same 6-call composition rather than a special-cased early return).
function CP.fillRoundedRect(lcdLike, x, y, w, h, r, color)
  local maxR = math.min(w, h) // 2
  if r > maxR then r = maxR end
  if r < 0 then r = 0 end

  lcdLike.color(color)
  lcdLike.drawFilledRectangle(x, y + r, w, h - 2 * r)
  lcdLike.drawFilledRectangle(x + r, y, w - 2 * r, h)
  lcdLike.drawFilledCircle(x + r, y + r, r)
  -- 2026-08-05 corner fix: drawFilledRectangle's w/h are EXCLUSIVE (the rect
  -- covers x .. x+w-1), so a corner circle centred at x+w-r spilled one
  -- pixel past the right/bottom edges -- two corners bulged while the other
  -- two sat flush, which is exactly the "corners look odd" this was
  -- reported as. The right/bottom centres are the last covered pixel.
  lcdLike.drawFilledCircle(x + w - 1 - r, y + r, r)
  lcdLike.drawFilledCircle(x + r, y + h - 1 - r, r)
  lcdLike.drawFilledCircle(x + w - 1 - r, y + h - 1 - r, r)
end

--- CP.fillChamferRect(lcdLike, x, y, w, h, c, color)
-- A rectangle with its four corners cut at 45 degrees ("hull plate", the
-- 2026-08-05 button shape). Built from three rectangles and four triangles
-- -- no circle rasterisation, so the silhouette stays crisp at any size,
-- unlike the rounded corners this replaces. `c` is the cut depth, clamped
-- to half the shorter side; c == 0 degrades to a plain rectangle.
function CP.fillChamferRect(lcdLike, x, y, w, h, c, color)
  if w <= 0 or h <= 0 then return end
  local maxC = math.min(w, h) // 2
  if c > maxC then c = maxC end
  if c < 0 then c = 0 end

  lcdLike.color(color)
  if c == 0 then
    lcdLike.drawFilledRectangle(x, y, w, h)
    return
  end
  -- Last covered pixel on each axis (drawFilledRectangle's w/h are
  -- exclusive; triangle vertices are inclusive coordinates).
  local x2, y2 = x + w - 1, y + h - 1
  lcdLike.drawFilledRectangle(x, y + c, w, h - 2 * c)          -- full-width middle
  lcdLike.drawFilledRectangle(x + c, y, w - 2 * c, c)          -- top band
  lcdLike.drawFilledRectangle(x + c, y2 - c + 1, w - 2 * c, c) -- bottom band
  lcdLike.drawFilledTriangle(x, y + c, x + c, y, x + c, y + c)
  lcdLike.drawFilledTriangle(x2, y + c, x2 - c, y, x2 - c, y + c)
  lcdLike.drawFilledTriangle(x, y2 - c, x + c, y2, x + c, y2 - c)
  lcdLike.drawFilledTriangle(x2, y2 - c, x2 - c, y2, x2 - c, y2 - c)
end

--- CP.strokeChamferRect(lcdLike, x, y, w, h, c, color, width)
-- A closed chamfered outline `width` px thick, drawn as `width` nested
-- 1px octagons (the outline style's colour ring). Each nested ring insets
-- by one pixel on every side and reduces its cut by one, so the corners
-- stay parallel instead of fanning out. Stops early if the shape collapses.
function CP.strokeChamferRect(lcdLike, x, y, w, h, c, color, width)
  width = width or 1
  lcdLike.color(color)
  for i = 0, width - 1 do
    local rx, ry = x + i, y + i
    local rw, rh = w - 2 * i, h - 2 * i
    if rw <= 1 or rh <= 1 then return end
    local rc = c - i
    if rc < 0 then rc = 0 end
    local maxC = math.min(rw, rh) // 2
    if rc > maxC then rc = maxC end
    local x2, y2 = rx + rw - 1, ry + rh - 1
    lcdLike.drawLine(rx + rc, ry, x2 - rc, ry)          -- top
    lcdLike.drawLine(rx + rc, y2, x2 - rc, y2)          -- bottom
    lcdLike.drawLine(rx, ry + rc, rx, y2 - rc)          -- left
    lcdLike.drawLine(x2, ry + rc, x2, y2 - rc)          -- right
    lcdLike.drawLine(rx, ry + rc, rx + rc, ry)          -- top-left cut
    lcdLike.drawLine(x2 - rc, ry, x2, ry + rc)          -- top-right cut
    lcdLike.drawLine(rx, y2 - rc, rx + rc, y2)          -- bottom-left cut
    lcdLike.drawLine(x2 - rc, y2, x2, y2 - rc)          -- bottom-right cut
  end
end

--- CP.strokeBevel(lcdLike, x, y, w, h, c, lit, shadow)
-- The machined edge that makes a flat fill read as a physical plate: a
-- hairline along the top/left run (plus the two chamfers that touch it) in
-- `lit`, and the bottom/right run in `shadow`. Callers swap the two colours
-- to invert the bevel for a pressed plate. Pure drawLine work -- the eight
-- segments of the chamfered octagon, split into a lit half and a shadowed
-- half at the two "corner" chamfers.
function CP.strokeBevel(lcdLike, x, y, w, h, c, lit, shadow)
  if w <= 1 or h <= 1 then return end
  local maxC = math.min(w, h) // 2
  if c > maxC then c = maxC end
  if c < 0 then c = 0 end
  local x2, y2 = x + w - 1, y + h - 1

  lcdLike.color(lit)
  lcdLike.drawLine(x + c, y, x2 - c, y)          -- top
  lcdLike.drawLine(x, y + c, x, y2 - c)          -- left
  lcdLike.drawLine(x, y + c, x + c, y)           -- top-left chamfer
  lcdLike.drawLine(x2 - c, y, x2, y + c)         -- top-right chamfer

  lcdLike.color(shadow)
  lcdLike.drawLine(x + c, y2, x2 - c, y2)        -- bottom
  lcdLike.drawLine(x2, y + c, x2, y2 - c)        -- right
  lcdLike.drawLine(x2 - c, y2, x2, y2 - c)       -- bottom-right chamfer
  lcdLike.drawLine(x, y2 - c, x + c, y2)         -- bottom-left chamfer
end

-- CP.ctextV(lcdLike, x, yCenter, text, flags) -- fix-wave finding 3
-- (Important): vertical-center text correction. The LuaDoc documents NO
-- vertical anchor for lcd.drawText at all (docs/luadoc-26.1.0-rc6/
-- namespacelcd.html: `flags (integer, optional): LEFT / RIGHT / CENTERED` --
-- horizontal only) -- yet several draw helpers below port tools/mockup.py's
-- y values VERBATIM, and mockup.py's own `ctext()` defaults to Pillow's
-- anchor="mm"/"rm" (vertically CENTERED on the y it's given), not top-left.
-- The one place in this codebase with a CONFIRMED-working convention is
-- CP.drawButton's own label draws, which assume `y` is TOP-anchored and
-- subtract labelH//2 to make it read as centered. This helper applies that
-- exact same correction so every OTHER chrome text draw that inherited a
-- mockup.py "vertical center" y (drawStatusStrip's chip label and battery
-- voltage text, drawTabRail's tab titles) reads correctly too, instead of
-- sitting ~half a line low.
-- Measures via lcdLike.getTextSize (same as CP.fitText/CP.drawButton);
-- nil-guarded fallback to drawing at `yCenter` UNCHANGED when getTextSize
-- doesn't exist (older/minimal host stub -- CP.fitText's own identical
-- guard) rather than erroring or guessing a height.
-- VERIFY in the real 26.1.0-RC6 simulator: this whole correction assumes
-- ETHOS top-anchors drawText, matching drawButton's own working assumption.
-- If the simulator instead shows ETHOS already vertically centers drawText
-- by default, this function is the ONLY place that needs to change (drop
-- the `- th // 2` and just call lcdLike.drawText(x, yCenter, text, flags))
-- -- every call site below stays untouched either way.
function CP.ctextV(lcdLike, x, yCenter, text, flags)
  local y = yCenter
  if lcdLike.getTextSize then
    local _, textH = lcdLike.getTextSize(text)
    if textH then y = yCenter - textH // 2 end
  end
  lcdLike.drawText(x, y, text, flags)
end

-- CP.iconSizeFor(th, faceW, faceH) -> number (v3, 2026-08-04-droidix-v3-header)
-- Shared shrink-only icon-size RULE, now owned by theme.lua's
-- TH.ICON_LARGE_MIN/TH.ICON_SIZE_LARGE constants instead of being
-- duplicated with a DIFFERENT threshold in main.lua. mockup.py's
-- arcade_button: `isz = 48 if min(fw, fh) >= 110 else 32` -- fw/fh there are
-- the FACE's own interior dimensions (a button rect already narrowed by
-- BEZEL_INSET on each side), NOT the raw button rect -- callers must pass
-- faceW/faceH, not rect.w/rect.h. Two call sites share this one rule:
-- CP.drawButton's own opts.iconSize fallback just below (faceW/faceH
-- already computed there as fw/fh) and main.lua's iconSizeFor (which first
-- subtracts 2*BEZEL_INSET from its button rect to get faceW/faceH,
-- mirroring this exact math) -- see main.lua's own comment on that call
-- site for why a caller-supplied opts.iconSize still always wins over this
-- fallback.
function CP.iconSizeFor(th, faceW, faceH)
  if math.min(faceW, faceH) >= th.ICON_LARGE_MIN then return th.ICON_SIZE_LARGE end
  return th.ICON_SIZE
end

-- Arcade visual system (Task 1, 2026-08-04-droidix-arcade). REWRITE per
-- tools/mockup.py's arcade_button(), the pixel spec this redesign
-- implements verbatim (see theme.lua's own Task 1 constants block, which
-- cites the exact mockup.py literal each dimension replaces). Order of
-- composition, matching arcade_button exactly:
--   bezel rounded-rect -> face rounded-rect (pressed -> pal.faces[n].pressed;
--   latched==false -> dim + dimText) -> gloss band (flat rect, "only where
--   it fits") -> latched==true -> white seat line -> label / icon-over-label
--   -> sending -> accent square dot, top-right of the FACE.
-- opts.faceName selects one of pal.faces' five precomputed tones (nil ->
-- the CALLER's responsibility to resolve a kind default, e.g. main.lua,
-- Task 2 -- this function still needs SOME face to draw, so it falls back
-- to "steel", a neutral default, rather than erroring on the nil lookup;
-- keeps this function usable standalone, e.g. by a caller mid-Task-2-wiring
-- that hasn't started passing faceName yet). opts.latched is now TRI-STATE
-- (Task 1 changes its semantics from the astromech redesign's plain
-- boolean): nil = not a latched-kind control at all (plain face, no dim, no
-- seat line); true = latched AND engaged (white seat line); false = latched
-- AND currently off (dim face + dimText label, per mockup.py). opts.sending
-- REPLACES the old circular TH.SEND_DOT_R dot with a filled TH.SEND_DOT
-- SQUARE (Task 1) -- the arcade mockup's whole aesthetic is rounded-rect/
-- square, no other free-floating circular accents. The kind edge-bar and
-- bevel bands from the astromech/v2 redesigns are GONE entirely -- a
-- button's kind/latch state now reads through its FACE (color + dim + seat
-- line), not a separate stripe. opts.iconMask draws ONLY when the face
-- interior can actually contain it (iconSize + 2*ICON_PAD in both
-- dimensions, same clamp fix-wave finding 1c introduced pre-Task-1) --
-- falls back to the plain label-only layout otherwise; see the fits-check
-- right before the icon/label branch below for why this is still needed
-- post-rewrite (main.lua's icon selection never itself refuses a small
-- rect, and the grid permits 1x1 buttons).
-- Addendum 3 (custom image buttons, 2026-08-04-droidix-protocol-v2, Task 2):
-- opts.image (a loaded Bitmap handle, main.lua's pcall'd/cached
-- lcd.loadBitmap) REPLACES the bezel/face/gloss composition entirely (spec
-- §1c: "the image REPLACES the face rendering (no bezel/face/gloss)") --
-- drawn fitted via drawBitmap at the SAME BEZEL_INSET-narrowed geometry the
-- face path below would have used (keeps a mixed page of image and normal
-- buttons reading as one consistent grid rhythm; platform scaling is
-- aspect-preserving letterbox per docs/research/ethos-image-ui.md, so hull
-- shows through any gap rather than the image stretching/distorting).
-- Interaction states overlay ON TOP of the image, same visual language as
-- the normal face path (pressed/sending/seat-line), just composited
-- differently since there's no face body to lighten/dim: pressed draws a
-- solid accent BORDER ring (TH.IMAGE_PRESSED_BORDER_W) instead of a
-- lightened face; sending/seat-line are drawn IDENTICALLY to the normal
-- path (same colors, same geometry) since both already work as pure
-- overlays with no dependency on the face body underneath. No label/icon
-- draws in this branch -- an image button's artwork IS its label.
local function drawImageButton(lcdLike, th, pal, rect, opts)
  local fx, fy = rect.x + th.BEZEL_INSET, rect.y + th.BEZEL_INSET
  local fw, fh = rect.w - 2 * th.BEZEL_INSET, rect.h - 2 * th.BEZEL_INSET
  if fw < 0 then fw = 0 end
  if fh < 0 then fh = 0 end

  lcdLike.drawBitmap(fx, fy, opts.image, fw, fh)

  if opts.pressed then
    lcdLike.color(pal.accent)
    local bw = th.IMAGE_PRESSED_BORDER_W
    lcdLike.drawFilledRectangle(fx, fy, fw, bw)                      -- top
    lcdLike.drawFilledRectangle(fx, fy + fh - bw, fw, bw)             -- bottom
    lcdLike.drawFilledRectangle(fx, fy, bw, fh)                       -- left
    lcdLike.drawFilledRectangle(fx + fw - bw, fy, bw, fh)             -- right
  end

  if opts.latched == true then
    lcdLike.color(opts.confirmed == false and pal.textDim or pal.text)
    local inset = (opts.confirmed == false) and th.SEAT_LINE_UNCONFIRMED_INSET or th.SEAT_LINE_INSET
    lcdLike.drawFilledRectangle(fx + inset, fy + fh - th.SEAT_LINE_BOTTOM,
      fw - 2 * inset, th.SEAT_LINE_H)
  end

  if opts.sending then
    lcdLike.color(pal.accent)
    lcdLike.drawFilledRectangle(fx + fw - th.ICON_PAD - th.SEND_DOT, fy + th.ICON_PAD,
      th.SEND_DOT, th.SEND_DOT)
  end
end

function CP.drawButton(lcdLike, th, pal, rect, opts)
  if opts.image then
    drawImageButton(lcdLike, th, pal, rect, opts)
    return
  end

  local face = pal.faces[opts.faceName] or pal.faces.steel

  -- Bezel: the darker plate the face is seated into, always drawn full rect.
  -- 2026-08-05: shape comes from th.BTN_STYLE -- "chamfer" cuts the corners
  -- at 45 degrees (hull plate), "round" keeps the previous arcade radius.
  -- "outline" (2026-08-05): a dark plate ringed in the command's own colour
  -- instead of filled with it -- reads as a lit HUD element rather than an
  -- arcade cap, and lets the colour work as a signal (which control is
  -- which) rather than as a wash. Shares the chamfered silhouette.
  local outlined = th.BTN_STYLE == "outline"
  local chamfered = th.BTN_STYLE == "chamfer" or outlined
  if chamfered then
    CP.fillChamferRect(lcdLike, rect.x, rect.y, rect.w, rect.h, th.BEZEL_CHAMFER, pal.bezel)
  else
    CP.fillRoundedRect(lcdLike, rect.x, rect.y, rect.w, rect.h, th.BEZEL_RADIUS, pal.bezel)
  end

  -- Face: inset BEZEL_INSET on every side, its own (smaller) radius.
  local fx, fy = rect.x + th.BEZEL_INSET, rect.y + th.BEZEL_INSET
  local fw, fh = rect.w - 2 * th.BEZEL_INSET, rect.h - 2 * th.BEZEL_INSET
  if fw < 0 then fw = 0 end
  if fh < 0 then fh = 0 end

  local body, textColor = face.face, face.text
  if opts.pressed then body = face.pressed end
  if opts.latched == false then
    body = face.dim
    textColor = face.dimText
  end

  -- Outline style: the plate stays dark and the colour becomes a ring plus
  -- the label. PRESSED floods the plate with a darkened wash of the same
  -- colour (and flips the label to that face's own text tone) so a press is
  -- unmistakable without a shape change; latched-off drops ring and label
  -- to the dim tones, matching every other style's "off" convention.
  if outlined then
    local isDim = opts.latched == false
    if opts.pressed then
      body = face.shadow
      textColor = face.text
    else
      -- Plate colour: a named neutral, or "match" for a darkened wash of
      -- the button's own colour (th.OUTLINE_BGS). An unknown name falls
      -- back to the mid neutral rather than drawing nothing.
      local bgName = th.OUTLINE_BG
      if bgName == "hull" then body = pal.bg
      elseif bgName == "panel" then body = pal.cardPressed
      elseif bgName == "match" then body = isDim and face.shadowDim or face.shadow
      else body = pal.card
      end
      -- On a colour-matched plate the label would otherwise sit on a
      -- darkened version of its own colour -- too little separation. The
      -- lit edge tone is the same hue, brighter, so it reads cleanly
      -- without introducing a second colour.
      if bgName == "match" then
        textColor = isDim and face.edgeDim or face.edge
      else
        textColor = isDim and face.dim or face.face
      end
    end
  end

  if chamfered then
    CP.fillChamferRect(lcdLike, fx, fy, fw, fh, th.FACE_CHAMFER, body)
    -- Machined bevel over the face. A pressed plate swaps lit/shadow so it
    -- reads as sunk into the hull; a latched-off plate uses the dim tones
    -- so its edge sits at the same relative strength as its darkened body.
    local isDim = opts.latched == false
    if outlined then
      -- The colour ring IS the button: OUTLINE_W nested chamfer strokes in
      -- the command's own face colour, with a single darker stroke just
      -- inside it so the ring reads as a raised lip rather than a flat
      -- sticker -- the "shading" half of this style.
      local ring = isDim and face.dim or face.face
      local ringW = th.OUTLINE_WIDTH_NAME == "thick" and th.OUTLINE_W_THICK or th.OUTLINE_W
      CP.strokeChamferRect(lcdLike, fx, fy, fw, fh, th.FACE_CHAMFER, ring, ringW)
      local inset = ringW
      if fw > 2 * inset and fh > 2 * inset then
        CP.strokeChamferRect(lcdLike, fx + inset, fy + inset, fw - 2 * inset, fh - 2 * inset,
          th.FACE_CHAMFER - inset, isDim and face.shadowDim or face.shadow, 1)
      end
    else
      local lit = isDim and face.edgeDim or face.edge
      local shade = isDim and face.shadowDim or face.shadow
      if opts.pressed then lit, shade = shade, lit end
      CP.strokeBevel(lcdLike, fx, fy, fw, fh, th.FACE_CHAMFER, lit, shade)
    end
  else
    CP.fillRoundedRect(lcdLike, fx, fy, fw, fh, th.FACE_RADIUS, body)
  end

  -- Gloss: a single flat lighter band near the face's top (NOT a gradient
  -- -- Global Constraints), precomputed ONCE at palette build (face.gloss --
  -- see theme.lua's TH.FACE_BRIGHT_SUM comment for why this is the base
  -- face's own brightness, not a live re-check of the current pressed/dim
  -- `body`) -- drawn regardless of PRESSED state, matching mockup.py's gloss
  -- compositing order. fix-wave finding 1 (Important): latched-OFF (dim) is
  -- the one exception -- mockup.py computes its gloss band from the POST-dim
  -- `body`, so a dim face must draw the separately-precomputed face.glossDim
  -- (theme.lua's own comment on it) instead of the base face.gloss, or the
  -- top third of a latched-off button reads full-brightness (LIT) against
  -- the approved mockup. Skipped entirely when the face is too small to fit
  -- any gloss band at all ("only where it fits").
  -- v3 (2026-08-04-droidix-v3-header): glossH is now CAPPED at
  -- TH.GLOSS_MAX_H (mockup.py: `gloss_h = min(int(fh * 0.38), 26)`) so a
  -- tall hero face (the varied-size default layout's 3x3/3x2 buttons,
  -- ui/pages.lua's sounds page) still reads as a thin sheen near the top
  -- rather than a band covering a third of the button.
  -- 2026-08-05 (chamfer style): the sheen becomes a narrow highlight tucked
  -- under the lit top edge rather than the arcade gloss band over a third
  -- of the plate -- the bevel above now does the "this is a solid object"
  -- work, so the sheen only has to suggest a light source. It also insets
  -- past the chamfer so it can't spill over the cut corners.
  local sheenInset = chamfered and (th.FACE_CHAMFER + th.SHEEN_INSET) or th.GLOSS_INSET
  local sheenTop = chamfered and (th.KEYLINE_W + th.SHEEN_INSET) or th.GLOSS_TOP
  local sheenCap = chamfered and th.SHEEN_MAX_H or th.GLOSS_MAX_H
  local glossW = fw - 2 * sheenInset
  local glossH = math.min((fh * th.GLOSS_FRAC) // 100, sheenCap)
  -- The outline style has no sheen: its plate is dark by design, and a
  -- lighter band across it would read as a fill creeping back in.
  if outlined then glossW = 0 end
  if glossW > 0 and glossH > 0 then
    lcdLike.color(opts.latched == false and face.glossDim or face.gloss)
    lcdLike.drawFilledRectangle(fx + sheenInset, fy + sheenTop, glossW, glossH)
  end

  -- Latched-ON: a white seat line near the face's own bottom (engaged
  -- state) -- REPLACES the astromech redesign's full-width bottom edge bar.
  -- Protocol v2 (Task 2): opts.confirmed is the ack-mask-vs-optimistic
  -- render rule (Global Constraints) -- nil/true (the common case: no
  -- feedbackBit configured on this command at all, OR the mask has caught
  -- up) draws the normal full-length pal.text line; `confirmed == false`
  -- (an optimistic local flip still awaiting ack confirmation) draws the
  -- dimmer/shorter "unconfirmed" variant instead (pal.textDim, a wider
  -- TH.SEAT_LINE_UNCONFIRMED_INSET). Every EXISTING caller that never
  -- passes opts.confirmed at all (e.g. test_components.lua's direct
  -- latched=true calls) keeps rendering the confirmed/full style
  -- unchanged -- only an EXPLICIT `false` switches variants.
  if opts.latched == true then
    lcdLike.color(opts.confirmed == false and pal.textDim or pal.text)
    local inset = (opts.confirmed == false) and th.SEAT_LINE_UNCONFIRMED_INSET or th.SEAT_LINE_INSET
    lcdLike.drawFilledRectangle(fx + inset, fy + fh - th.SEAT_LINE_BOTTOM,
      fw - 2 * inset, th.SEAT_LINE_H)
  end

  -- Label / icon-over-label. Label auto-fit via CP.fitText (th.BTN_FONTS,
  -- largest-first) against the face's own width, ICON_PAD margin each side
  -- (small-padding convention shared with the rest of this file). UPPERCASE
  -- is the CALLER's responsibility (no per-paint string transform here --
  -- Global Constraints).
  local label = opts.label or ""
  local maxLabelW = fw - 2 * th.ICON_PAD
  if maxLabelW < 0 then maxLabelW = 0 end
  local fontName = CP.fitText(lcdLike, th.BTN_FONTS, label, maxLabelW)
  local labelW, labelH = 0, 0
  if fontName and lcdLike.getTextSize then
    labelW, labelH = lcdLike.getTextSize(label)
  end

  -- Icon fits-check (review Important, restored -- fix-wave finding 1c's
  -- original clamp): iconFilenameFor/iconSizeFor (main.lua) never return
  -- "no icon" purely for a small rect, and G.validate permits 1x1 buttons,
  -- so at compact-gutter minimums (TH.MIN_CELL_H=24) a 32px icon mask would
  -- otherwise overflow the face by ~8px top AND bottom -- an
  -- already-reachable regression, not a hypothetical. Treat the button as
  -- icon-less -- for BOTH the draw call and the layout branch below, not
  -- just a skipped drawMask -- whenever the FACE interior can't contain
  -- iconSize + 2*ICON_PAD in BOTH dimensions; falls back to the plain
  -- label-only layout (full fw width), same as no opts.iconMask at all.
  local iconSize = opts.iconSize or CP.iconSizeFor(th, fw, fh)
  -- opts.iconBitmap (2026-08-05, emoji icons): a full-COLOUR bitmap that
  -- replaces the tinted mask. Emoji are only legible in their own colours,
  -- and lcd.drawBitmap scales (unlike drawMask), so one bitmap serves every
  -- icon size. Everything else about the icon-over-label group is
  -- identical, so the two share this whole branch.
  local hasIcon = (opts.iconMask ~= nil or opts.iconBitmap ~= nil)
    and fw >= iconSize + 2 * th.ICON_PAD
    and fh >= iconSize + 2 * th.ICON_PAD

  if hasIcon then
    -- Icon-over-label (Task 1: the ONLY icon layout -- mockup.py's
    -- arcade_button has no icon-left variant). v3
    -- (2026-08-04-droidix-v3-header) REWRITE: icon and label now draw as
    -- ONE CENTERED GROUP instead of two independently anchored elements
    -- (icon at a fixed upper-third fraction, label a fixed distance off the
    -- bottom) -- mockup.py's arcade_button: `cy = fy + fh // 2; gh = isz +
    -- 10 + 18; icon(..., cy - gh // 2 + isz // 2, ...); ctext(..., cy + gh
    -- // 2 - 9, label, ...)`. Both always draw together (mockup.py never
    -- hides the label for an icon, unlike the astromech/v2 redesigns'
    -- "icon-only" fallback) -- this branch is ONLY reached once the
    -- fits-check above has already confirmed the icon has room, so that
    -- "always together" holds without ever overflowing the face. The
    -- group's own top edge (`faceCy - groupH // 2`) IS the icon's drawMask
    -- top-left Y directly: the mockup's icon() helper's own `+ isz // 2`
    -- (group-top -> icon center, its drawing convention) and the `-
    -- iconSize // 2` needed here (icon center -> drawMask top-left) cancel
    -- exactly, so there's no separate "icon center" to compute at all.
    local faceCy = fy + fh // 2
    local groupH = iconSize + th.BTN_GROUP_GAP + th.BTN_GROUP_LABEL_H
    local groupTop = faceCy - groupH // 2
    local iconX = fx + fw // 2 - iconSize // 2
    if opts.iconBitmap ~= nil then
      -- Colour bitmap: no lcd.color() tint (it would do nothing useful to
      -- an already-coloured image), and an explicit w/h so drawBitmap
      -- scales it to the SAME box a mask of this size would have filled.
      lcdLike.drawBitmap(iconX, groupTop, opts.iconBitmap, iconSize, iconSize)
    else
      lcdLike.color(textColor)
      lcdLike.drawMask(iconX, groupTop, opts.iconMask)
    end
    if fontName then
      local labelCy = faceCy + groupH // 2 - th.BTN_GROUP_LABEL_CY
      lcdLike.color(textColor)
      lcdLike.drawText(fx + fw // 2 - labelW // 2, labelCy - labelH // 2, label)
    end
  elseif fontName then
    lcdLike.color(textColor)
    lcdLike.drawText(fx + (fw - labelW) // 2, fy + (fh - labelH) // 2, label)
  end

  -- Sending indicator: a small accent SQUARE at the face's top-right
  -- corner, drawn ONLY while a command is actively transmitting.
  if opts.sending then
    lcdLike.color(pal.accent)
    lcdLike.drawFilledRectangle(fx + fw - th.ICON_PAD - th.SEND_DOT, fy + th.ICON_PAD,
      th.SEND_DOT, th.SEND_DOT)
  end
end

-- Addendum 2 (label marker elements, 2026-08-04-droidix-protocol-v2, Task
-- 2). CP.drawLabelMarker(lcdLike, th, pal, rect, opts) -- opts = { label =
-- <pre-uppercased text, same "caller uppercases, never per-paint" contract
-- as CP.drawButton's opts.label>, colorName = <optional face-name string,
-- tints the TEXT itself -- default "steel"> }. Spec §1b: "renders its label
-- text ... NO background panel (hull shows through; a subtle underline
-- rule)" -- no bezel, no face fill, no gloss, no icon, no interaction
-- states at all (labels are non-interactive; rebuildHitRegions never gives
-- one a hit region in the first place). `colorName` selects the same
-- pal.faces[...] tone CP.drawButton uses for a face BACKGROUND, but reads
-- its raw `.face` color here instead of the `.text` field -- there's no
-- background to contrast against, the color itself IS the text tint.
function CP.drawLabelMarker(lcdLike, th, pal, rect, opts)
  local face = pal.faces[opts.colorName] or pal.faces.steel
  local label = opts.label or ""
  local maxW = rect.w - 2 * th.LABEL_UNDERLINE_INSET
  if maxW < 0 then maxW = 0 end
  local fontName = CP.fitText(lcdLike, th.BTN_FONTS, label, maxW)
  if fontName then
    lcdLike.color(face.face)
    CP.ctextV(lcdLike, rect.x + rect.w // 2, rect.y + rect.h // 2, label, CENTERED)
  end
  lcdLike.color(pal.cardPressed)
  lcdLike.drawFilledRectangle(rect.x + th.LABEL_UNDERLINE_INSET, rect.y + rect.h - th.LABEL_UNDERLINE_H,
    rect.w - 2 * th.LABEL_UNDERLINE_INSET, th.LABEL_UNDERLINE_H)
end

-- Visual system v2 (Task 3): RENAMED from CP.drawSlider (spec: "slider
-- rendered inside its grid rect ... eyebrow + chip kept, geometry from
-- rect") — behaviorally unchanged, it already rendered from an arbitrary
-- caller-supplied `rect` before this rename; the rename just makes that
-- "works in any grid rect, not just a dedicated slider page" contract the
-- function's actual name. The CP.drawSlider deprecated alias that used to
-- live here (kept only for main.lua's pre-Task-4 call site) was removed
-- once Task 4 repointed main.lua at this name directly.
function CP.drawSliderTrack(lcdLike, th, pal, rect, opts)
  lcdLike.color(pal.card)
  lcdLike.drawFilledRectangle(rect.x, rect.y, rect.w, rect.h)

  local pct = math.min(100, math.max(0, opts.percent or 0))

  -- Tick lines every TICK_STEP_PCT% across the track, drawn before the fill
  -- so the blue fill naturally covers whichever ticks it has passed.
  lcdLike.color(pal.cardPressed)
  local p = th.TICK_STEP_PCT
  while p < 100 do
    local tx = rect.x + math.floor(rect.w * p / 100)
    lcdLike.drawFilledRectangle(tx, rect.y, th.EDGE_HILITE_H, rect.h)
    p = p + th.TICK_STEP_PCT
  end

  local fillW = math.floor(rect.w * pct / 100)
  lcdLike.color(pal.blue)
  lcdLike.drawFilledRectangle(rect.x, rect.y, fillW, rect.h)

  -- Right value-readout chip: its own card-colored box, drawn on top of the
  -- track/fill/ticks so it reads as a distinct "window" rather than part of
  -- the bar underneath.
  local chipW = th.CHIP_W // 2
  local chipX = rect.x + rect.w - chipW
  lcdLike.color(pal.card)
  lcdLike.drawFilledRectangle(chipX, rect.y, chipW, rect.h)
  lcdLike.color(pal.text)
  lcdLike.font(FONT_S)
  lcdLike.drawText(chipX + chipW // 2, rect.y + rect.h // 2,
    tostring(math.floor(pct)) .. "%", CENTERED)

  -- Eyebrow caption, above-left: the caller passes the text ALREADY
  -- uppercased (no per-paint string transforms here — allocation-hygiene
  -- constraint). Falls back to opts.label so a caller still on the
  -- pre-redesign field name keeps working without a crash.
  local eyebrow = opts.eyebrow or opts.label
  if eyebrow then
    lcdLike.color(pal.textDim)
    lcdLike.font(FONT_XS)
    lcdLike.drawText(rect.x + th.SLIDER_PAD, rect.y + th.SLIDER_PAD, eyebrow)
  end
end

-- Replaces drawGauge (deleted) everywhere: a row of th.SEG_COUNT blocks
-- instead of a single continuous bar. opts = { fraction, state, missing }.
-- Visual system v2 (Task 3, spec: "missing telemetry = dimmed track ... no
-- hollow segment outlines"): missing=true renders every block dim FILLED
-- (pal.card, the same "unlit" tone an in-range-but-0%-lit segment already
-- uses) instead of Task 2's original hollow (drawRectangle) outline — the
-- caller is responsible for also showing a "--" readout (drawStatusStrip's
-- drawBattGauge does this below).
function CP.drawSegGauge(lcdLike, th, pal, rect, opts)
  local fraction = math.min(1, math.max(0, opts.fraction or 0))
  local litCount = math.floor(fraction * th.SEG_COUNT + 0.5)
  local litColor = pal.ok
  if opts.state == "low" then litColor = pal.warn
  elseif opts.state == "critical" then litColor = pal.crit end

  local segW = (rect.w - (th.SEG_COUNT - 1) * th.SEG_GAP) // th.SEG_COUNT
  for i = 1, th.SEG_COUNT do
    local x = rect.x + (i - 1) * (segW + th.SEG_GAP)
    local color = pal.card
    if not opts.missing and i <= litCount then color = litColor end
    lcdLike.color(color)
    lcdLike.drawFilledRectangle(x, rect.y, segW, rect.h)
  end
end

-- Reused rect/opts tables for the status strip's battery gauge (fix-wave
-- finding 2c, still honored in v3): drawStatusStrip runs from paint() and
-- previously allocated fresh rect/opts tables on every call — a hot-path
-- allocation. This module-local pair is mutated in place instead; safe
-- because Droidix's paint()/draw calls are never reentrant or concurrent.
-- v3 (2026-08-04-droidix-v3-header) drops the strip's SECOND battery cell
-- entirely (the user-reported "header too deep" fix) — the SECOND
-- rect/opts pair this used to need (battGaugeRect2/battGaugeOpts2) is gone
-- with it; batt2 stays available in telemetry/settings/debug (main.lua),
-- just not drawn in this strip any more.
local battGaugeRect = { x = 0, y = 0, w = 0, h = 0 }
local battGaugeOpts = { fraction = 0, state = nil, missing = false }

-- Protocol v2 (Task 2b, spec §5b): CP.drawTabRail is RETIRED (DELETED, not
-- legacy-marked) -- the bottom tab rail it drew is gone entirely, replaced
-- by the header's own page-name hotspot (CP.pageNameRect/CP.drawStatusStrip,
-- below). Deleted rather than kept-legacy (this codebase's usual "kept, not
-- deleted" convention for retired constants/branches) because nothing else
-- in scripts/droidix/** calls it any more -- main.lua's own paint() call
-- site is removed in this same task, and it was never called from anywhere
-- else. (tools/configurator/lib/render.mjs has its own SEPARATE,
-- independently-implemented JS rail-drawing function for the preview --
-- untouched here, Task 3's own parity pass owns bringing that preview in
-- line with the header/page-name design.) Its own theme constants
-- (TH.RAIL_H, TH.RAIL_TEXT_DY, TH.RAIL_SEP_INSET, TH.TAB_INDICATOR_H,
-- pal.rail) ARE kept, legacy-marked -- see theme.lua -- this codebase's
-- usual convention prefers legacy-marking layout CONSTANTS over deleting
-- them, even when the one function that consumed them is gone. (Task 4,
-- 2026-08-04-droidix-protocol-v2 docs pass: RAIL_H was believed to be the
-- one exception among these, still exported into the configurator's
-- generated data snapshot for its own JS-side rail rendering -- re-verified
-- false, that JS rendering was already removed by Task 3 (this comment's
-- own "untouched here" was itself stale); gen-configurator-data.lua no
-- longer exports it either, see that script's own comment. RAIL_H now
-- matches its siblings exactly: legacy, Lua-only.)

-- v3 (2026-08-04-droidix-v3-header) REWRITE per tools/mockup.py's
-- draw_redesign() status-strip block: panel bg + a bottom CAUTION "identity
-- line" baseline; left, ONE battery cell (8 segs + voltage, no eyebrow
-- label -- see CP.drawStatusStrip below); center-left, a 4-bar ascending
-- signal-strength indicator; right, the compact DRIVE/SAFE chip. The page
-- title, "n / m" position line, second battery cell, and RSSI/session
-- telemetry line the PREVIOUS (Task 1) drawBattCell/drawStatusStrip drew
-- are GONE entirely (user-reported "header too deep" -- the v2 strip tried
-- to carry too much). The gear icon itself is still NOT drawn here
-- (unchanged from every prior redesign): the caller narrows `rect.w` to
-- leave room for its own separate gear hotspot (main.lua's gearBoxRect +
-- CP.drawGear), so this function's own right-aligned chip already shifts
-- left to make room without knowing anything about the gear. fix-wave
-- finding 6 (trivial, still honored): the baseline this function draws
-- below therefore only spans the NARROWED rect it's handed, stopping short
-- of the gear column -- main.lua's paint() fills in that last gear-width
-- baseline segment itself, right after CP.drawGear, since only it knows the
-- gear box's geometry.
--
-- All fields read from `status` are nil-safe (a caller passing `{}` gets a
-- sane render -- an unlit gauge/"--" voltage, zero signal bars lit, a SAFE
-- chip): this is what lets a tile-mode paint() hand this same function the
-- WHOLE window (see this function's signature note) before any telemetry
-- has ever arrived.
-- Protocol v2 (Task 2b, 2026-08-04-droidix-protocol-v2, spec §5b): shared
-- page-name hotspot/draw geometry -- computed from the SAME internal strip
-- layout math CP.drawStatusStrip uses (battery cell width -> signal-bar
-- cluster -> page-name gap), so main.lua's rebuildHitRegions can build a hit
-- region that always agrees EXACTLY with where the name actually draws --
-- same "undrawn must never be tappable" discipline main.lua's own
-- gearBoxRect already enforces for the gear hotspot (a shared-geometry
-- function rather than two independently-hand-derived rects that could
-- drift apart). `rect` is the SAME (gear-narrowed) strip rect both the
-- caller's CP.drawStatusStrip call and main.lua's own gearBoxRect-derived
-- header rect already agree on.
function CP.pageNameRect(th, rect)
  local segEndX = rect.x + th.STRIP_BATT_X + th.STRIP_SEG_W + th.SEG_GAP
  local sigX = segEndX + th.STRIP_SIGNAL_X
  local pageNameX = sigX + th.SIGNAL_BARS * th.SIGNAL_BAR_STEP + th.PAGE_NAME_GAP
  return { x = pageNameX, y = rect.y, w = th.PAGE_NAME_W, h = rect.h }
end

function CP.drawStatusStrip(lcdLike, th, pal, rect, status)
  lcdLike.color(pal.card)
  lcdLike.drawFilledRectangle(rect.x, rect.y, rect.w, rect.h)

  -- The accent "identity line" hugs the edge that FACES the content: the
  -- strip's bottom when it's a top header, its top when it sits along the
  -- bottom (th.STRIP_AT_BOTTOM, 2026-08-05) -- either way it reads as the
  -- separator between the strip and the buttons, never as a stray underline
  -- against the screen edge.
  lcdLike.color(pal.accent)
  local baselineY = th.STRIP_AT_BOTTOM and rect.y or (rect.y + rect.h - th.STRIP_BASELINE_H)
  lcdLike.drawFilledRectangle(rect.x, baselineY, rect.w, th.STRIP_BASELINE_H)

  -- Content vertical center: the strip's own middle, EXCLUDING the baseline
  -- band beneath it (mockup.py: `cy = (STRIP_H - 3) // 2`, i.e. centered
  -- over the panel area above the identity line, not the whole strip).
  -- ...and the content centers over the panel area BESIDE that line, so a
  -- bottom strip shifts its row down by the baseline's own height rather
  -- than sitting a few px high.
  local cy = rect.y + (rect.h - th.STRIP_BASELINE_H) // 2
    + (th.STRIP_AT_BOTTOM and th.STRIP_BASELINE_H or 0)

  -- Battery: ONE 8-seg cell (batt1 only, fix-wave/v3 -- batt2 stays
  -- available in telemetry/settings/debug, main.lua, just not drawn here)
  -- plus its voltage readout ("N.NV" or "--" when absent), vertically
  -- centered on `cy`. rect/opts reused across calls (fix-wave finding 2c,
  -- still honored).
  battGaugeRect.x, battGaugeRect.w, battGaugeRect.h =
    rect.x + th.STRIP_BATT_X, th.STRIP_SEG_W, th.STRIP_SEG_H
  battGaugeRect.y = cy - th.STRIP_SEG_H // 2
  local value = status.batt1
  local isMissing = status.batt1Missing or value == nil
  -- fix-wave finding 2 (Important, still honored): the approved mockup's
  -- gauge-fill law maps the USEFUL LiPo range (TH.BATT_EMPTY_V..
  -- TH.BATT_FULL_V), not raw 0V..BATT_FULL_V -- `value/BATT_FULL_V` alone
  -- lights ~8/8 for nearly any healthy reading (mockup.py: `frac = (v -
  -- 10.5) / (12.6 - 10.5)`, 12.4V ≈ 7/8, 11.9V ≈ 5/8 -- theme.lua's own
  -- TH.BATT_EMPTY_V comment). A missing value falls back to TH.BATT_EMPTY_V
  -- itself (fraction 0); CP.drawSegGauge clamps to [0,1] regardless
  -- (opts.missing additionally forces every segment unlit either way).
  battGaugeOpts.fraction = ((value or th.BATT_EMPTY_V) - th.BATT_EMPTY_V) / (th.BATT_FULL_V - th.BATT_EMPTY_V)
  battGaugeOpts.state = status.batt1State
  battGaugeOpts.missing = isMissing
  CP.drawSegGauge(lcdLike, th, pal, battGaugeRect, battGaugeOpts)

  -- Nominal end of the segment strip (SEG_COUNT full pitches, matching
  -- CP.drawSegGauge's own segW*count+gap*(count-1) geometry for
  -- STRIP_SEG_W/SEG_GAP) -- shared anchor for both the voltage text and the
  -- signal bars, mirroring mockup.py's own `segx + 8 * 13` reused for both.
  local segEndX = battGaugeRect.x + th.STRIP_SEG_W + th.SEG_GAP
  local voltX = segEndX + th.STRIP_VOLT_GAP
  lcdLike.color(status.batt1V and pal.text or pal.textDim)
  lcdLike.font(FONT_S)
  CP.ctextV(lcdLike, voltX, cy,
    status.batt1VText or (status.batt1V and string.format("%.1fV", status.batt1V) or "--"))

  -- Signal: TH.SIGNAL_BARS ascending bars, lit count from status.signalLevel
  -- (0..SIGNAL_BARS, main.lua's wakeup() -- nil treated as 0, no signal).
  -- Unlit bars draw pal.cardPressed (PANEL_HI), matching mockup.py's own
  -- unlit tone; lit bars draw pal.ok (green), matching its lit tone.
  local sigX = segEndX + th.STRIP_SIGNAL_X

  -- Protocol v2 (Task 2, spec §3): error alert badge, drawn just LEFT of the
  -- signal-bar cluster (theme.lua's TH.ERROR_BADGE_* comment) while
  -- status.errorActive is true (main.lua's rising-edge/mask tracking sets
  -- this from the errorFlags telemetry source -- nil/false/absent all read
  -- as "no active errors", same nil-safe convention as every other status.*
  -- field this function reads).
  --
  -- Fix-wave finding 9 (Trivial): status.errorDropout (main.lua's own
  -- comment on that field -- a nil/unresolving errorFlags source, DISTINCT
  -- from the robot confirming mask 0) dims the badge to pal.cardPressed
  -- (the same steel "unlit" tone the signal bars below already use for
  -- their own off state) instead of the full alert pal.crit -- the LAST
  -- KNOWN error state keeps showing (status.errorActive is preserved,
  -- untouched, through a dropout -- see main.lua), just visibly
  -- de-emphasized so "we don't currently know" reads differently from "the
  -- robot confirms this is still wrong".
  if status.errorActive then
    lcdLike.color(status.errorDropout and pal.cardPressed or pal.crit)
    lcdLike.drawFilledRectangle(sigX - th.ERROR_BADGE_GAP - th.ERROR_BADGE_SIZE, cy - th.ERROR_BADGE_SIZE // 2,
      th.ERROR_BADGE_SIZE, th.ERROR_BADGE_SIZE)
  end

  local litBars = status.signalLevel or 0
  if litBars < 0 then litBars = 0 end
  if litBars > th.SIGNAL_BARS then litBars = th.SIGNAL_BARS end
  for i = 0, th.SIGNAL_BARS - 1 do
    local barH = th.SIGNAL_BAR_MIN_H + i * th.SIGNAL_BAR_GROWTH
    lcdLike.color(i < litBars and pal.ok or pal.cardPressed)
    lcdLike.drawFilledRectangle(sigX + i * th.SIGNAL_BAR_STEP, cy + th.SIGNAL_BASELINE_DY - barH,
      th.SIGNAL_BAR_W, barH)
  end

  -- Right: compact DRIVE/SAFE chip (always filled -- accent+hull text when
  -- driveOn, cardPressed+steel text otherwise), vertically centered on `cy`.
  -- Computed HERE (not down at its own draw call, below) -- Protocol v2
  -- (Task 2b, spec §5b) needs chipX already in hand to size the statusItems
  -- cells' available width before drawing them.
  local chipX = rect.x + rect.w - th.STRIP_CHIP_MARGIN - th.CHIP_W

  -- Protocol v2 (Task 2b, spec §5b): current-page name, "compact, between
  -- the signal bars and status cells" -- REPLACES the retired tab rail as
  -- the primary "where am I" indicator (main.lua's page-name hotspot,
  -- rebuildHitRegions, taps this same slot to cycle pages). status.pageName
  -- is the ALREADY-uppercased effective title -- fix-wave finding 7
  -- (Trivial, comment fixed): set fresh every paint() directly from
  -- state.router:activePage().title, NOT cached/dirty-compared in wakeup()
  -- (a wakeup()-only cache went stale for one tick on the page-name TAP path
  -- specifically -- see main.lua's own paint()-time comment on
  -- state.status.pageName for the full story). Still no per-paint STRING
  -- work here, just a different-from-wakeup() TIME the plain field read
  -- happens at -- `.title` itself is precomputed once per page at resolve
  -- time (ui/pages.lua's PG.pagesFor/effectiveTitle), same "caller
  -- uppercases, never per-paint" contract as everything else in this file.
  -- CP.pageNameRect is a SHARED helper (not inlined here) so
  -- main.lua's rebuildHitRegions can build a hit region that always agrees
  -- EXACTLY with what gets drawn -- same "undrawn must never be tappable"
  -- discipline main.lua's own gearBoxRect already enforces for the gear
  -- hotspot. The page name ALWAYS gets its fixed slot ("page name wins" --
  -- spec's own words); only the statusItems cells below it ever shrink.
  local pageNameRect = CP.pageNameRect(th, rect)
  if status.pageName then
    local fontName = CP.fitText(lcdLike, th.PAGE_NAME_FONTS, status.pageName, pageNameRect.w)
    if fontName then
      lcdLike.color(pal.text)
      CP.ctextV(lcdLike, pageNameRect.x + pageNameRect.w // 2, cy, status.pageName, CENTERED)
    end
  end

  -- Addendum (configurable status readouts, Task 2, spec §3b): up to 3
  -- label+value cells, one per cfg.statusItems header entry (main.lua
  -- pre-filters/caps this to <= 3 and threads it in as status.items -- this
  -- function trusts that UPSTREAM cap, it does not re-slice by count). Each
  -- item shape: { label = <pre-uppercased text>, cachedText = <cached
  -- formatted value string, or "--">, missing = <bool, dims the value
  -- text> } -- field name matches main.lua's own state.headerStatusItems
  -- entries verbatim (no reshaping at the call site). nil/absent
  -- status.items draws nothing, same nil-safe convention as every other
  -- optional status.* field.
  --
  -- Protocol v2 (Task 2b, spec §5b): "if 3 status cells + page name can't
  -- fit, page name wins and cells cap at 2" -- generalized here as a WIDTH
  -- fit, not a hardcoded count: however many whole cells actually fit in
  -- the space between the page-name slot's own right edge and the chip
  -- (both gapped by TH.STATUS_START_GAP, symmetric breathing room) is the
  -- real cap, clamped to >= 0. At the stock ~750px strip width this always
  -- comfortably fits all 3 (the literal "cap at 2" case only bites on a
  -- narrower window) -- test_components.lua exercises both widths.
  if status.items then
    local itemsX = pageNameRect.x + pageNameRect.w + th.STATUS_START_GAP
    local availableW = chipX - th.STATUS_START_GAP - itemsX
    local maxFit = (availableW + th.STATUS_CELL_GAP) // (th.STATUS_CELL_W + th.STATUS_CELL_GAP)
    if maxFit < 0 then maxFit = 0 end
    for i, item in ipairs(status.items) do
      if i > maxFit then break end
      local cellCx = itemsX + (i - 1) * (th.STATUS_CELL_W + th.STATUS_CELL_GAP) + th.STATUS_CELL_W // 2
      lcdLike.color(pal.textDim)
      lcdLike.font(FONT_XS)
      CP.ctextV(lcdLike, cellCx, cy + th.STATUS_LABEL_DY, item.label or "", CENTERED)
      lcdLike.color(item.missing and pal.textDim or pal.text)
      lcdLike.font(FONT_S)
      CP.ctextV(lcdLike, cellCx, cy + th.STATUS_VALUE_DY, item.cachedText or "--", CENTERED)
    end
  end

  local chipY = cy - th.CHIP_H // 2
  lcdLike.color(status.driveOn and pal.accent or pal.cardPressed)
  lcdLike.drawFilledRectangle(chipX, chipY, th.CHIP_W, th.CHIP_H)
  lcdLike.color(status.driveOn and pal.accentText or pal.textDim)
  lcdLike.font(FONT_M_BOLD)
  CP.ctextV(lcdLike, chipX + th.CHIP_W // 2, cy, status.driveOn and "DRIVE" or "SAFE", CENTERED)
end

-- Visual system v2 (Task 3, spec: "gear icon mask tinted textDim, accent
-- when settings open, primitive fallback circle+teeth-dots if mask
-- missing"). `active` is a trailing optional flag (beyond the plan
-- block's 5-name CP.drawGear(lcdLike, th, pal, rect, gearMask) signature)
-- so a caller can request the accent tint while settings are open — the
-- plan's own interface prose calls this out explicitly ("accent when
-- opts/flag active"); Task 4 wires state.settingsOpen through here. The
-- gear icon (mask or primitive) is centered in `rect` at TH.GEAR_SIZE — a
-- LAYOUT nominal only, same caveat as TH.ICON_SIZE (see this file's
-- header): masks never scale and expose no queryable native size.
function CP.drawGear(lcdLike, th, pal, rect, gearMask, active)
  local tint = active and pal.accent or pal.textDim
  if gearMask then
    lcdLike.color(tint)
    lcdLike.drawMask(rect.x + (rect.w - th.GEAR_SIZE) // 2,
      rect.y + (rect.h - th.GEAR_SIZE) // 2, gearMask)
    return
  end

  -- Primitive fallback: a hollow body circle plus four fixed-offset
  -- (N/E/S/W) filled "tooth" dots — no trig needed, matching the
  -- codebase's existing fixed-offset dot idiom (the tab rail's own
  -- position dots, and the pre-rail tab bar's corner rivets) rather than a
  -- parametric gear-tooth outline.
  local cx = rect.x + rect.w // 2
  local cy = rect.y + rect.h // 2
  local reach = th.GEAR_SIZE // 2
  local toothR = th.RIVET_R
  local bodyR = reach - toothR
  lcdLike.color(tint)
  lcdLike.drawCircle(cx, cy, bodyR)
  lcdLike.drawFilledCircle(cx, cy - reach, toothR)
  lcdLike.drawFilledCircle(cx, cy + reach, toothR)
  lcdLike.drawFilledCircle(cx - reach, cy, toothR)
  lcdLike.drawFilledCircle(cx + reach, cy, toothR)
end

return CP
