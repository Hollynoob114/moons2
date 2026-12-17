import assert from "node:assert/strict";
import { normalizeBridge } from "./normalize-bridge.mjs";

// Representative pairs captured with moonc 1.0.0-rc1+3c0520448.
const samples = [
  ["3.14159265358979312", "3.1415926535897931"],
  ["1e-12", "1e-012"],
  ["1e+12", "1e+012"],
  ["1.11022302462515654e-16", "1.1102230246251565e-016"],
  ["2.00416836000897278e-292", "2.0041683600089728e-292"],
  ["20015118.2119471096", "20015118.21194711"],
  ["4294967296.0", "4294967296.0"],
  ["0.0", "0.0"],
];
for (const [unix, windows] of samples) {
  assert.equal(normalizeBridge(unix), windows);
  assert.equal(normalizeBridge(windows), windows);
  assert.equal(Number(unix), Number(windows));
}

const untouched = [
  '"3.14159265358979312, \\"1e-12\\""',
  "'1e-12'",
  '`1e-12 ${amount}`',
  "// 1e-12",
  "/* 1e-12\n 3.14159265358979312 */",
  "number1e-12 + x$1e-12 + π1e-12 + 17n + 0x1e-12",
];
for (const example of untouched) assert.equal(normalizeBridge(example), example);
assert.equal(normalizeBridge('"1e-12" + x / 1e-12'), '"1e-12" + x / 1e-012');
assert.throws(() => normalizeBridge("const r = /1e-12/g"), /Unsupported/);
assert.throws(() => normalizeBridge("/* 1e-12"), /Unsupported/);
assert.throws(() => normalizeBridge("`outer ${`inner 1e-12`}`"), /Unsupported/);
assert.throws(() => normalizeBridge("1e+999"), /round trip/);
console.log("Verified JS bridge literal normalization and protected tokens.");
