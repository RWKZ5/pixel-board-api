"use strict";

const sharp = require("sharp");
const { rgbToHsv } = require("./color-utils");

const COLS = 66;
const ROWS = 42;
const STAGE_SCALE = 4;

/**
 * Convert an image into the drawing grid.
 *
 * The board is wide (66:42), so a normal "contain" resize can shrink a
 * portrait subject and waste many cells on empty margins. Use libvips'
 * attention crop to fill the grid, then downsample in two controlled stages.
 *
 * Note: attention cropping is saliency-based, NOT a face detector. It often
 * favors visually prominent areas, but cannot guarantee that the face is
 * selected. A user-controlled crop is the next step if this is insufficient.
 */
async function buildMatricesFromBuffer(inputBuffer) {
  const { data, info } = await sharp(inputBuffer, { failOn: "error" })
    .rotate()
    // Stage 1: crop to the board's aspect ratio and retain a larger working grid.
    .resize(COLS * STAGE_SCALE, ROWS * STAGE_SCALE, {
      fit: "cover",
      position: sharp.strategy.attention,
      kernel: sharp.kernel.lanczos3
    })
    // Gentle color separation; avoid aggressive contrast that can erase skin detail.
    .modulate({ saturation: 1.06 })
    // Stage 2: reduce to the final grid with a softer reconstruction filter.
    .resize(COLS, ROWS, {
      fit: "fill",
      kernel: sharp.kernel.mitchell
    })
    .sharpen({ sigma: 0.55, m1: 0.7, m2: 1.25 })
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
