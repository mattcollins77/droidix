// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix visual configurator: Lua-literal codec (Task 1,
// 2026-08-04-droidix-configurator). Parses/serializes the config-literal
// subset scripts/droidix/config.lua's own serializer produces and its
// deserializer accepts -- a single table constructor, nested tables keyed
// by `["string"]` or `[N]` (never dot notation), string/number/boolean
// leaves. NOT a general Lua parser: no function calls, no arithmetic
// expressions, no `return` prefix (matching what's actually on disk --
// config.lua writes C.serialize(tbl)'s output directly; the "return " is
// prepended only at C.deserialize() time, never stored).
//
// ---- What round-trips byte-identically, and what doesn't -----------------
// HARD requirement (met, proven by tests/test_codec.mjs against every
// committed fixture): parse(text) then serialize(value[, trivia]) reproduces
// the exact original bytes for any text OUR serializer wrote (this codec's
// own serialize(), or config.lua's C.serialize()) -- same key sort order
// (`tostring(a) < tostring(b)`, matching config.lua's comparator exactly,
// including the surprising lexicographic-not-numeric order for array
// indices >= 10 -- see test_codec.mjs's "key sort order" case), same %q
// string escaping (byte-for-byte port of Lua 5.4's lstrlib.c addquoted:
// `"`/`\`/newline get a literal backslash prefix, other control bytes
// (<0x20 or 0x7F) become `\d`/`\dd`/`\ddd` decimal escapes, zero-padded to 3
// digits only when the NEXT byte is itself an ASCII digit, to avoid
// ambiguity), same 2-space-per-level indent and trailing comma after every
// entry including the last, no trailing newline at EOF.
//
// NOT preserved (documented scope, not a bug): arbitrary comments/
// whitespace inside the table body (re-serializing always re-canonicalizes
// formatting -- parse() tolerates them on the way in, but they're gone on
// the way out); a Lua FLOAT literal that happens to hold a whole-number
// value (e.g. `10.0`) is indistinguishable from the Lua INTEGER `10` once
// parsed into a plain JS number, so it always re-serializes as the bare
// integer form `10`. This is safe for every field this schema actually
// uses: batt.low/critical/hyst are genuinely fractional (11.1, 10.5, 0.1 --
// no ambiguity possible), and every other numeric field (channels, slot,
// at/w/h, modeValue) is written as a plain Lua integer literal by both
// config.lua's own defaults and every fixture here. A leading run of `--`
// comment lines before the opening `{` (a "header") IS preserved, captured
// into `trivia.header` and re-emitted verbatim by serialize(value, trivia)
// -- config.lua's own serializer never emits one, so real on-disk files
// never exercise this path, but it's here for forward compatibility with a
// future writer that does.
//
// A JS object with no keys and a JS array with no elements serialize
// identically (`{\n}`) -- Lua can't tell an empty map from an empty array
// either (config.lua's own comment on this, config.lua:~55 "the two are
// indistinguishable and don't need to be told apart"). A map-shaped table's
// keys that came in as Lua NUMBER keys collapse to string object-property
// keys once parsed (JS plain objects have no other key space) -- but
// serialize() re-emits any object key that's a CANONICAL non-negative
// integer string ("0", "3", "15", ... -- never "01"/"-1"/"3.0") as a bare
// `[N]` bracket, matching config.lua's own C.serialize exactly (its
// serializeValue only branches on `type(k) == "string"`, so a real Lua
// table indexed by number ALWAYS gets a bare bracket, array-shaped or not
// -- see codec.mjs's own isCanonicalIntegerKey for the full rationale,
// added for protocol v2's errorLabels (bit 0..15 -> label) sparse-integer-
// keyed map). Every OTHER map-shaped table in this schema (cfg.channels, a
// command entry's own fields, ...) is string-keyed with names that never
// look like a bare integer, so this narrow rule never fires for them.
//
// No window/document/browser APIs; loadable by both the page and node.

// ---------------------------------------------------------------------
// serialize
// ---------------------------------------------------------------------

function isControlByte(code) {
  return code < 0x20 || code === 0x7f;
}

// Byte-for-byte port of Lua 5.4's lstrlib.c addquoted() (the %q format
// specifier's implementation) -- see this file's header comment for the
// exact rules. Operates on JS UTF-16 code units rather than raw bytes: for
// any character outside the ASCII control-byte range (which is exactly the
// set this function treats specially) that's a lossless, order-preserving
// stand-in for Lua's byte-oriented scan, since a non-control Unicode
// character re-encodes to the same UTF-8 bytes on both ends.
function quoteLuaString(s) {
  let out = '"';
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    const code = s.charCodeAt(i);
    if (ch === '"' || ch === "\\") {
      out += "\\" + ch;
    } else if (ch === "\n") {
      out += "\\\n";
    } else if (isControlByte(code)) {
      const next = s[i + 1];
      const nextIsDigit = next !== undefined && next >= "0" && next <= "9";
      out += "\\" + (nextIsDigit ? String(code).padStart(3, "0") : String(code));
    } else {
      out += ch;
    }
  }
  out += '"';
  return out;
}

// See this file's header comment ("NOT preserved") for the documented
// integer/float scope decision this implements.
function formatLuaNumber(n) {
  if (Number.isInteger(n)) return String(n);
  if (!Number.isFinite(n)) return n > 0 ? "inf" : Number.isNaN(n) ? "nan" : "-inf";
  // %.14g-equivalent: 14 significant digits, trailing zeros trimmed. Every
  // number this schema actually serializes is a simple 1-3 decimal-digit
  // fraction (batt thresholds), well within this formatter's tested range.
  let s = n.toPrecision(14);
  if (s.includes("e") || s.includes("E")) return s;
  if (s.includes(".")) {
    s = s.replace(/0+$/, "").replace(/\.$/, "");
  }
  return s;
}

function isPlainObject(v) {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function tableKeyList(v) {
  return Array.isArray(v) ? v.map((_, i) => i + 1) : Object.keys(v);
}

// isCanonicalIntegerKey(k) -> true iff the STRING `k` is exactly how a Lua
// number key would `tostring()` (no leading zeros, no sign other than a
// bare "0", digits only) -- e.g. "0"/"3"/"15", but NOT "01"/"-1"/"3.0"/"c1".
//
// Protocol v2 (Task 3, 2026-08-04-droidix-protocol-v2): errorLabels (bit ->
// label, spec §4) is the first schema field this codec ever needs to
// round-trip a Lua table whose keys are NUMBERS but not a sequential 1..n
// run (config.lua's own header comment: "bit (0..15) -> display label...
// optional/sparse") -- main.lua's own computeErrorBitLabels reads it with a
// NUMBER key (`labels[bit]`, `bit` a plain Lua for-loop integer), so a file
// this codec WRITES for that field must serialize with the SAME bare `[N]`
// syntax config.lua's own C.serialize would (see that file's
// serializeValue -- it only branches on `type(k) == "string"`, never on
// "is this table array-shaped", so a Lua map indexed by number 0/3/etc.
// ALWAYS gets bare `[0]`/`[3]` brackets, quoted `["..."]` only for an
// actual Lua STRING key) -- a quoted `["0"]` is a DIFFERENT Lua table slot
// entirely (Lua never coerces between a number key and a string key), so
// getting this wrong wouldn't just be a cosmetic round-trip mismatch, it
// would silently break every errorLabels entry a saved-from-this-tool file
// carries (the robot's `labels[bit]` numeric lookup would find nothing).
//
// JS plain objects can't natively distinguish "this property name came
// from a Lua NUMBER key" from "...a Lua STRING key that happens to look
// like a number" once parse() has collapsed both into the same string
// property-name space -- so this is a serialize-TIME heuristic, applied to
// EVERY plain-object key, parsed or freshly constructed by app.mjs's own
// UI code alike (e.g. `cfg.errorLabels[String(bit)] = text`): a canonical
// non-negative-integer-shaped property name is ALWAYS treated as a Lua
// number key on the way out. This is deliberately, narrowly scoped to keys
// that look EXACTLY like a Lua number's own tostring() output (so it can't
// misfire on an id like "c1" or "snd10") -- the one theoretical corner case
// this doesn't handle (a user hand-naming a COMMAND `id` a bare digit
// string, e.g. "0", then relying on cfg.bandOverrides["0"] being a Lua
// STRING key) is the same "never arises in practice" scope this file's own
// header comment already carves out for every other map-shaped table in
// this schema -- every real string-keyed table here (batt1, snd1, page1,
// c1, ...) is never a bare digit, by construction of how this codebase
// names things.
function isCanonicalIntegerKey(k) {
  return /^(0|[1-9]\d*)$/.test(k);
}

function serializeValue(v, out, indent) {
  const t = typeof v;
  if (t === "number") {
    out.push(formatLuaNumber(v));
  } else if (t === "boolean") {
    out.push(String(v));
  } else if (t === "string") {
    out.push(quoteLuaString(v));
  } else if (Array.isArray(v) || isPlainObject(v)) {
    out.push("{\n");
    const isArray = Array.isArray(v);
    const keys = tableKeyList(v);
    // Sort by tostring(key) as a plain string comparison, matching
    // config.lua's `table.sort(keys, function(a,b) return tostring(a) <
    // tostring(b) end)` exactly -- lexicographic, not numeric, for array
    // indices (see this file's header comment).
    keys.sort((a, b) => {
      const sa = String(a), sb = String(b);
      return sa < sb ? -1 : sa > sb ? 1 : 0;
    });
    const nextIndent = indent + "  ";
    for (const k of keys) {
      out.push(nextIndent);
      const bareNumberKey = !isArray && isCanonicalIntegerKey(k);
      out.push(isArray || bareNumberKey ? "[" + k + "] = " : "[" + quoteLuaString(k) + "] = ");
      const child = isArray ? v[k - 1] : v[k];
      serializeValue(child, out, nextIndent);
      out.push(",\n");
    }
    out.push(indent + "}");
  } else {
    throw new Error("codec.serialize: cannot serialize value of type " + (v === null ? "null" : t));
  }
}

/**
 * serialize(value, trivia?) -> string
 * Byte-matches scripts/droidix/config.lua's C.serialize for any `value`
 * this schema produces (plain JS objects for Lua maps, plain JS arrays for
 * Lua 1..n sequential-key tables, strings/numbers/booleans for leaves). If
 * `trivia.header` is present (from a prior parse()), it's re-emitted
 * verbatim before the table -- see this file's header comment.
 */
export function serialize(value, trivia) {
  const out = [];
  if (trivia && typeof trivia.header === "string") out.push(trivia.header);
  serializeValue(value, out, "");
  return out.join("");
}

// ---------------------------------------------------------------------
// parse
// ---------------------------------------------------------------------

const SIMPLE_ESCAPES = {
  a: "\x07", b: "\b", f: "\f", n: "\n", r: "\r", t: "\t", v: "\v",
  "\\": "\\", '"': '"', "'": "'",
};

class Lexer {
  constructor(text) {
    this.text = text;
    this.pos = 0;
  }

  error(msg) {
    const upTo = this.text.slice(0, this.pos);
    const line = upTo.split("\n").length;
    throw new Error(`codec.parse: ${msg} (line ${line}, offset ${this.pos})`);
  }

  peekChar() {
    return this.text[this.pos];
  }

  // Skips whitespace, `-- line comments`, and `--[[ long comments ]]`
  // (any `=`-level bracket, `--[=*[ ... ]=*]`).
  skipTrivia() {
    for (;;) {
      const c = this.text[this.pos];
      if (c === " " || c === "\t" || c === "\n" || c === "\r") {
        this.pos++;
        continue;
      }
      if (c === "-" && this.text[this.pos + 1] === "-") {
        this.pos += 2;
        const longOpen = this.tryMatchLongBracketOpen();
        if (longOpen !== null) {
          this.skipLongBracketBody(longOpen);
        } else {
          while (this.pos < this.text.length && this.text[this.pos] !== "\n") this.pos++;
        }
        continue;
      }
      break;
    }
  }

  // At `this.pos` sitting right after `--`: if a long-bracket opener
  // (`[`, `=`*, `[`) is present, consumes it and returns its `=` level;
  // otherwise leaves `this.pos` untouched and returns null.
  tryMatchLongBracketOpen() {
    const start = this.pos;
    if (this.text[this.pos] !== "[") return null;
    let p = this.pos + 1;
    let level = 0;
    while (this.text[p] === "=") {
      level++;
      p++;
    }
    if (this.text[p] !== "[") {
      this.pos = start;
      return null;
    }
    this.pos = p + 1;
    return level;
  }

  skipLongBracketBody(level) {
    const closer = "]" + "=".repeat(level) + "]";
    const end = this.text.indexOf(closer, this.pos);
    if (end === -1) this.error("unterminated long comment");
    this.pos = end + closer.length;
  }

  // Reads one Lua string literal starting AT the opening quote.
  readString() {
    const quote = this.text[this.pos];
    this.pos++;
    let out = "";
    for (;;) {
      const ch = this.text[this.pos];
      if (ch === undefined) this.error("unterminated string literal");
      if (ch === quote) {
        this.pos++;
        return out;
      }
      if (ch === "\n") this.error("unescaped newline inside string literal");
      if (ch === "\\") {
        this.pos++;
        const esc = this.text[this.pos];
        if (esc === undefined) this.error("unterminated escape sequence");
        if (esc === "\n") {
          out += "\n";
          this.pos++;
        } else if (esc in SIMPLE_ESCAPES) {
          out += SIMPLE_ESCAPES[esc];
          this.pos++;
        } else if (esc === "x") {
          const hex = this.text.slice(this.pos + 1, this.pos + 3);
          if (!/^[0-9a-fA-F]{2}$/.test(hex)) this.error("invalid \\x escape");
          out += String.fromCharCode(parseInt(hex, 16));
          this.pos += 3;
        } else if (esc >= "0" && esc <= "9") {
          let digits = "";
          let p = this.pos;
          while (digits.length < 3 && this.text[p] >= "0" && this.text[p] <= "9") {
            digits += this.text[p];
            p++;
          }
          out += String.fromCharCode(parseInt(digits, 10));
          this.pos = p;
        } else {
          this.error("unsupported escape sequence '\\" + esc + "'");
        }
        continue;
      }
      out += ch;
      this.pos++;
    }
  }

  // Reads one Lua numeric literal (decimal integer or float, optional
  // leading `-`, optional exponent). Hex literals are out of scope (unused
  // by this schema).
  readNumber() {
    const start = this.pos;
    if (this.text[this.pos] === "-") this.pos++;
    while (this.text[this.pos] >= "0" && this.text[this.pos] <= "9") this.pos++;
    if (this.text[this.pos] === ".") {
      this.pos++;
      while (this.text[this.pos] >= "0" && this.text[this.pos] <= "9") this.pos++;
    }
    if (this.text[this.pos] === "e" || this.text[this.pos] === "E") {
      this.pos++;
      if (this.text[this.pos] === "+" || this.text[this.pos] === "-") this.pos++;
      while (this.text[this.pos] >= "0" && this.text[this.pos] <= "9") this.pos++;
    }
    const lexeme = this.text.slice(start, this.pos);
    if (!/^-?\d+(\.\d+)?([eE][+-]?\d+)?$/.test(lexeme)) this.error("invalid number literal '" + lexeme + "'");
    return Number(lexeme);
  }
}

function parseValue(lx) {
  lx.skipTrivia();
  const c = lx.peekChar();
  if (c === "{") return parseTable(lx);
  if (c === '"' || c === "'") return lx.readString();
  if (c === "-" || (c >= "0" && c <= "9")) return lx.readNumber();
  if (lx.text.startsWith("true", lx.pos)) {
    lx.pos += 4;
    return true;
  }
  if (lx.text.startsWith("false", lx.pos)) {
    lx.pos += 5;
    return false;
  }
  lx.error("expected a value (table/string/number/boolean)");
}

function parseKey(lx) {
  lx.skipTrivia();
  if (lx.peekChar() !== "[") lx.error("expected '[' to start a table key");
  lx.pos++;
  lx.skipTrivia();
  let key;
  const c = lx.peekChar();
  if (c === '"' || c === "'") {
    key = { kind: "string", value: lx.readString() };
  } else if (c === "-" || (c >= "0" && c <= "9")) {
    key = { kind: "number", value: lx.readNumber() };
  } else {
    lx.error("expected a quoted string or a number as a table key");
  }
  lx.skipTrivia();
  if (lx.peekChar() !== "]") lx.error("expected ']' to close a table key");
  lx.pos++;
  return key;
}

function parseTable(lx) {
  lx.skipTrivia();
  if (lx.peekChar() !== "{") lx.error("expected '{' to start a table");
  lx.pos++;

  const entries = []; // [{key, value}]
  for (;;) {
    lx.skipTrivia();
    if (lx.peekChar() === "}") {
      lx.pos++;
      break;
    }
    const key = parseKey(lx);
    lx.skipTrivia();
    if (lx.peekChar() !== "=") lx.error("expected '=' after a table key");
    lx.pos++;
    const value = parseValue(lx);
    entries.push({ key, value });
    lx.skipTrivia();
    if (lx.peekChar() === "," || lx.peekChar() === ";") {
      lx.pos++;
      continue;
    }
    lx.skipTrivia();
    if (lx.peekChar() === "}") {
      lx.pos++;
      break;
    }
    lx.error("expected ',' or '}' after a table entry");
  }

  return buildTableValue(entries);
}

// Decides array-vs-object the same way this module's serializer decides it
// on the way out: every key a number key AND the number-key set is exactly
// {1..n} -> array; otherwise -> plain object (number keys collapse to
// string property keys -- see this file's header comment on that scope
// decision).
function buildTableValue(entries) {
  if (entries.length === 0) return {};
  let isArray = true;
  const seen = new Set();
  for (const { key } of entries) {
    if (key.kind !== "number" || !Number.isInteger(key.value) || key.value < 1) {
      isArray = false;
      break;
    }
    seen.add(key.value);
  }
  if (isArray) {
    for (let i = 1; i <= entries.length; i++) {
      if (!seen.has(i)) {
        isArray = false;
        break;
      }
    }
  }
  if (isArray) {
    const arr = new Array(entries.length);
    for (const { key, value } of entries) arr[key.value - 1] = value;
    return arr;
  }
  const obj = {};
  for (const { key, value } of entries) obj[String(key.value)] = value;
  return obj;
}

/**
 * parse(luaText) -> {value, trivia}
 * Parses the config-literal subset (see this file's header comment):
 * `value` is a plain JS structure (objects for Lua maps, arrays for
 * sequential-integer-key Lua tables, string/number/boolean leaves) suitable
 * for direct programmatic use (model.mjs validation, UI editing). `trivia`
 * currently carries just `{header}`, a leading run of `--` comment lines
 * before the opening `{`, if present -- everything else about source
 * formatting (interior comments/whitespace/key order) is intentionally
 * discarded; see the "NOT preserved" section of this file's header comment.
 */
export function parse(luaText) {
  const lx = new Lexer(luaText);
  let header;
  const headerMatch = /^(?:[ \t]*--[^\n]*\n)+/.exec(luaText);
  if (headerMatch) {
    header = headerMatch[0];
    lx.pos = header.length;
  }
  const value = parseTable(lx);
  lx.skipTrivia();
  if (lx.pos !== luaText.length) lx.error("unexpected trailing content after the top-level table");
  const trivia = {};
  if (header !== undefined) trivia.header = header;
  return { value, trivia };
}
