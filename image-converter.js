"use strict";

const sharp = require("sharp");
const { rgbToHsv } = require("./color-utils");

const COLS = 66;
const ROWS = 42;

async function buildMatricesFromBuffer(inputBuffer) {
  const { data, info } = await sharp(inputBuffer)
    .rotate()
    .resize(COLS, ROWS, {
      fit: "contain",
      kernel: sharp.kernel.lanczos3,
      background: { r: 0, g: 0, b: 0, alpha: 0 }
    })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });

  if (!data || info.width !== COLS || info.height !== ROWS || info.channels < 4) {
    throw new Error("Failed to process image pixels.");
  }

  const matrix = [];
  const alpha_matrix = [];
  const hsv_matrix = [];
  let offset = 0;

  for (let row = 0; row < ROWS; row++) {
    const rgbRow = [];
    const alphaRow = [];
    const hsvRow = [];

    for (let col = 0; col < COLS; col++) {
      const red = data[offset];
      const green = data[offset + 1];
      const blue = data[offset + 2];
      const alpha = data[offset + 3];

      rgbRow.push([red, green, blue]);
      alphaRow.push(alpha);
      hsvRow.push(rgbToHsv(red, green, blue));
      offset += info.channels;
    }

    matrix.push(rgbRow);
    alpha_matrix.push(alphaRow);
    hsv_matrix.push(hsvRow);
  }

  return { matrix, alpha_matrix, hsv_matrix };
}

module.exports = { buildMatricesFromBuffer, COLS, ROWS };
