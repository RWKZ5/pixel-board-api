"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const sharp = require("sharp");
const { buildMatricesFromBuffer, COLS, ROWS } = require("../image-converter");

test("returns 66x42 RGB, alpha and HSV matrices", async () => {
  const input = await sharp({
    create: { width: 12, height: 12, channels: 4, background: { r: 255, g: 0, b: 0, alpha: 1 } }
  }).png().toBuffer();

  const result = await buildMatricesFromBuffer(input);
  assert.equal(result.matrix.length, ROWS);
  assert.equal(result.alpha_matrix.length, ROWS);
  assert.equal(result.hsv_matrix.length, ROWS);
  assert.equal(result.matrix[0].length, COLS);
  assert.equal(result.alpha_matrix[0].length, COLS);
  assert.equal(result.hsv_matrix[0].length, COLS);
  assert.deepEqual(result.hsv_matrix[21][33], [0, 1, 1]);
});

test("preserves proportions with transparent padding instead of stretching", async () => {
  const input = await sharp({
    create: { width: 12, height: 12, channels: 4, background: { r: 20, g: 80, b: 220, alpha: 1 } }
  }).png().toBuffer();

  const result = await buildMatricesFromBuffer(input);
  assert.equal(result.alpha_matrix[21][33], 255);
  assert.equal(result.alpha_matrix[0][33], 255);
  assert.equal(result.alpha_matrix[21][0], 0);
  assert.equal(result.alpha_matrix[21][65], 0);
});
