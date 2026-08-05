// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Host test for lib/fileio.mjs's pure exports (see that file's own header
// comment for the pure/adapter split -- only the pure half is testable
// under node; the File System Access / Blob-download adapters are
// exercised via Playwright/manual, see tests/e2e-notes.md).
import { createHarness } from "./helper.mjs";
import {
  DEFAULT_MODEL,
  deriveModelFromFilename,
  sanitizeModelName,
  cfgFilename,
  buildOpenedState,
  activeIsPageTitleInput,
} from "../lib/fileio.mjs";

const t = createHarness();

// ---- deriveModelFromFilename ---------------------------------------------
t.eq(deriveModelFromFilename("cfg_x20rs.lua"), "x20rs", "plain model name");
t.eq(deriveModelFromFilename("cfg_My Model 1.lua"), "My Model 1", "spaces/mixed-case captured verbatim (sanitized only at cfgFilename())");
t.eq(deriveModelFromFilename("cfg_.lua"), "", "empty capture group (cfg_.lua) is a match, empty string -- caller decides the fallback");
t.eq(deriveModelFromFilename("notes.txt"), null, "wrong extension: no match");
t.eq(deriveModelFromFilename("cfg_x20rs.lua.txt"), null, "must end exactly in .lua, not just contain it");
t.eq(deriveModelFromFilename("config.lua"), null, "missing the cfg_ prefix: no match");
t.eq(deriveModelFromFilename(""), null, "empty filename: no match");
t.eq(deriveModelFromFilename(null), null, "non-string filename: null, never throws");
t.eq(deriveModelFromFilename(undefined), null, "undefined filename: null, never throws");

// ---- sanitizeModelName ------------------------------------------------
// TRUE byte-for-byte parity with config.lua's C.modelKey
// (`(raw:gsub("%W", "_"))`, scripts/droidix/config.lua:185-190) -- see
// fileio.mjs's own header comment on sanitizeModelName for the exact rule
// (no trim, no empty-result fallback, UTF-8 BYTE-level replacement).
t.eq(sanitizeModelName("x20rs"), "x20rs", "already-clean name passes through");
t.eq(sanitizeModelName("My Model #1!"), "My_Model__1_", "non [A-Za-z0-9] bytes become _, one-for-one");
t.eq(sanitizeModelName("v1.2.3"), "v1_2_3", "dots (ASCII, non-alphanumeric) become _ same as any other punctuation");
t.eq(sanitizeModelName("  padded  "), "__padded__", "NO trim: leading/trailing whitespace bytes are replaced in place, not stripped (matches Lua's gsub, which never trims)");
t.eq(sanitizeModelName(""), "", "empty string sanitizes to empty string (NOT DEFAULT_MODEL) -- raw=\"\" is a string, so Lua's `raw or \"default\"` never fires; gsub(\"\", ...) is still \"\"");
t.eq(sanitizeModelName("   "), "___", "whitespace-only sanitizes to underscores, one per byte -- not a fallback to DEFAULT_MODEL");
t.eq(sanitizeModelName("###"), "___", "an all-punctuation name still sanitizes to underscores (not empty, no fallback)");
t.eq(sanitizeModelName(null), DEFAULT_MODEL, "non-string input falls back to DEFAULT_MODEL (mirrors raw=nil, the ONLY case Lua's `raw or \"default\"` fires), never throws");
t.eq(sanitizeModelName(undefined), DEFAULT_MODEL, "undefined input also falls back to DEFAULT_MODEL, never throws");
t.eq(sanitizeModelName("café"), "caf__", 'multi-byte UTF-8: "é" is 2 bytes (0xC3 0xA9) in UTF-8, EACH replaced independently -- 2 underscores, not 1 (a JS regex over UTF-16 code units would wrongly produce "caf_")');
t.eq(sanitizeModelName("R2’s"), "R2___s", 'a 3-byte UTF-8 case: U+2019 (RIGHT SINGLE QUOTATION MARK) encodes to 3 bytes in UTF-8 (0xE2 0x80 0x99) -- 3 underscores');
t.eq(DEFAULT_MODEL, "default", "sanity: DEFAULT_MODEL is the README's documented modelkey fallback");

// ---- cfgFilename ------------------------------------------------------
t.eq(cfgFilename("x20rs"), "cfg_x20rs.lua", "cfgFilename wraps sanitizeModelName's output");
t.eq(cfgFilename("My Model #1!"), "cfg_My_Model__1_.lua", "cfgFilename sanitizes an unclean model name");
t.eq(cfgFilename(""), "cfg_.lua", "an empty model name produces cfg_.lua, matching the modelKey the radio itself computes for raw=\"\" -- byte parity, not a friendlier JS-side fallback");
t.eq(cfgFilename(null), "cfg_default.lua", "a non-string model name (no model at all) still falls back to cfg_default.lua");

// Round-trip: a name cfgFilename() produces is re-derivable by
// deriveModelFromFilename() (Open -> prefill -> Save -> re-Open stays
// stable for any already-sanitized model name).
for (const m of ["x20rs", "default", "my_other_bot"]) {
  t.eq(deriveModelFromFilename(cfgFilename(m)), m, `cfgFilename/deriveModelFromFilename round-trip for "${m}"`);
}

// ---- buildOpenedState -----------------------------------------------------
{
  const cfg = { commands: [] };
  const r = buildOpenedState({ cfg, filename: "cfg_astromech.lua", previousModel: "whatever" });
  t.ok(r.cfg === cfg, "buildOpenedState passes cfg through by reference, unchanged");
  t.eq(r.filename, "cfg_astromech.lua", "filename passed through");
  t.eq(r.model, "astromech", "model derived from a matching filename wins over previousModel");
}
{
  const r = buildOpenedState({ cfg: {}, filename: "export.lua", previousModel: "keepme" });
  t.eq(r.model, "keepme", "non-matching filename: falls back to previousModel");
}
{
  const r = buildOpenedState({ cfg: {}, filename: "export.lua", previousModel: undefined });
  t.eq(r.model, DEFAULT_MODEL, "non-matching filename AND no previousModel: falls back to DEFAULT_MODEL");
}
{
  const r = buildOpenedState({ cfg: {}, filename: "export.lua", previousModel: "" });
  t.eq(r.model, DEFAULT_MODEL, "an empty-string previousModel is treated as missing, falls back to DEFAULT_MODEL");
}

// ---- activeIsPageTitleInput (the Open-time blur seam) ---------------------
{
  const soundsInput = { tag: "sounds-title-input" };
  const movesInput = { tag: "moves-title-input" };
  const pageRowEls = {
    sounds: { titleInput: soundsInput },
    moves: { titleInput: movesInput },
  };
  t.eq(activeIsPageTitleInput(pageRowEls, soundsInput), true, "the currently-focused element IS one of the page-title inputs");
  t.eq(activeIsPageTitleInput(pageRowEls, movesInput), true, "...matches any of them, not just the first");
  t.eq(activeIsPageTitleInput(pageRowEls, { tag: "some-other-input" }), false, "a focused element that isn't any page-title input");
  t.eq(activeIsPageTitleInput(pageRowEls, null), false, "no focused element (document.activeElement can be body/null) -> false");
  t.eq(activeIsPageTitleInput({}, soundsInput), false, "no page rows built yet (pre-boot) -> false, never throws");
  t.eq(activeIsPageTitleInput(null, soundsInput), false, "missing pageRowEls entirely -> false, never throws");
}

t.done();
