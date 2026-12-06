"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { rgbToHsv } = require("../color-utils");

test("converts primary colors to normalized HSV", () => {
  assert.deepEqual(rgbToHsv(255, 0, 0), [0, 1, 1]);
  assert.deepEqual(rgbToHsv(0, 255, 0), [0.33333, 1, 1]);
  assert.deepEqual(rgbToHsv(0, 0, 255), [0.66667, 1, 1]);
});

test("converts grayscale without inventing hue or saturation", () => {
  assert.deepEqual(rgbToHsv(128, 128, 128), [0, 0, 0.50196]);
  assert.deepEqual(rgbToHsv(255, 255, 255), [0, 0, 1]);
  assert.deepEqual(rgbToHsv(0, 0, 0), [0, 0, 0]);
});

test("rejects invalid RGB channel values", () => {
  assert.throws(() => rgbToHsv(-1, 0, 0), RangeError);
  assert.throws(() => rgbToHsv(256, 0, 0), RangeError);
});
