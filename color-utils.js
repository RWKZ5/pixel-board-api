"use strict";

function rgbToHsv(r, g, b) {
  for (const channel of [r, g, b]) {
    if (!Number.isFinite(channel) || channel < 0 || channel > 255) {
      throw new RangeError("RGB channels must be finite numbers from 0 to 255.");
    }
  }

  r /= 255;
  g /= 255;
  b /= 255;

  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const delta = max - min;
  let h = 0;

  if (delta > 0) {
    if (max === r) h = ((g - b) / delta) % 6;
    else if (max === g) h = (b - r) / delta + 2;
    else h = (r - g) / delta + 4;

    h /= 6;
    if (h < 0) h += 1;
  }

  return [
    Number(h.toFixed(5)),
    Number((max === 0 ? 0 : delta / max).toFixed(5)),
    Number(max.toFixed(5))
  ];
}

module.exports = { rgbToHsv };
