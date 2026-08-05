// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Matt Collins
// Droidix configurator JS test helper. Plain Node ESM, no dependencies --
// mirrors tests/helper.lua's t.eq/t.ok/t.near/t.done shape so the two test
// suites (Lua host tests, this one) read the same way. Each test file
// creates its own harness (`createHarness()`), runs top-level assertions,
// and calls `t.done()` last; an assertion failure throws, so running a test
// file standalone (`node tools/configurator/tests/test_x.mjs`) fails loudly
// with a non-zero exit code, same as a Lua test file erroring out.
function fmt(v) {
  try {
    return JSON.stringify(v);
  } catch {
    return String(v);
  }
}

export function createHarness() {
  let count = 0;

  function eq(got, want, msg) {
    count++;
    if (!Object.is(got, want)) {
      throw new Error(`${msg || "eq failed"}: expected ${fmt(want)}, got ${fmt(got)}`);
    }
  }

  function structurallyEqual(a, b) {
    if (Object.is(a, b)) return true;
    if (typeof a !== typeof b || a === null || b === null) return false;
    if (typeof a !== "object") return false;
    if (Array.isArray(a) !== Array.isArray(b)) return false;
    const aKeys = Object.keys(a);
    const bKeys = Object.keys(b);
    if (aKeys.length !== bKeys.length) return false;
    for (const k of aKeys) {
      if (!Object.prototype.hasOwnProperty.call(b, k)) return false;
      if (!structurallyEqual(a[k], b[k])) return false;
    }
    return true;
  }

  // Order-independent for object keys (array ELEMENT order still matters,
  // via the numeric-index keys Object.keys/hasOwnProperty already checks).
  function deepEq(got, want, msg) {
    count++;
    if (!structurallyEqual(got, want)) {
      throw new Error(`${msg || "deepEq failed"}: expected ${fmt(want)}, got ${fmt(got)}`);
    }
  }

  function ok(cond, msg) {
    count++;
    if (!cond) throw new Error(msg || "ok failed");
  }

  function near(got, want, eps, msg) {
    count++;
    if (typeof got !== "number" || Math.abs(got - want) > eps) {
      throw new Error(`${msg || "near failed"}: expected ${want} ±${eps}, got ${fmt(got)}`);
    }
  }

  function done() {
    console.log(`OK (${count} assertions)`);
  }

  function assertionCount() {
    return count;
  }

  return { eq, deepEq, ok, near, done, assertionCount };
}
