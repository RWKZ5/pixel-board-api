"use strict";

const KNOWN_SAMPLES = [
  { hex: "#363F18", rgb: [54, 63, 24], label: "عينة أخضر زيتوني" },
  { hex: "#5F3965", rgb: [95, 57, 101], label: "عينة بنفسجي" },
  { hex: "#FFFA4B", rgb: [255, 250, 75], label: "أصفر عند السلايدر 0" },
  { hex: "#FFE9BB", rgb: [255, 233, 187], label: "عينة عاجي فاتح" },
  { hex: "#838027", rgb: [131, 128, 39], label: "أصفر عند السلايدر 0.487" },
  { hex: "#00297D", rgb: [0, 41, 125], label: "أزرق عند السلايدر 0.511" },
  { hex: "#000000", rgb: [0, 0, 0], label: "أسود عند السلايدر 1" }
];

function clamp01(value) {
  if (!Number.isFinite(value)) throw new TypeError("Expected a finite number.");
  return Math.max(0, Math.min(1, value));
}

function rgbToHsv(r, g, b) {
  const values = [r, g, b];
  if (values.some(v => !Number.isFinite(v) || v < 0 || v > 255)) {
    throw new RangeError("RGB channels must be from 0 to 255.");
  }
  r /= 255; g /= 255; b /= 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b), d = max - min;
  let h = 0;
  if (d !== 0) {
    if (max === r) h = ((g - b) / d) % 6;
    else if (max === g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;
    h /= 6;
    if (h < 0) h += 1;
  }
  return [h, max === 0 ? 0 : d / max, max];
}

function hsvToRgb(h, s, v) {
  h = ((h % 1) + 1) % 1;
  s = clamp01(s); v = clamp01(v);
  const i = Math.floor(h * 6), f = h * 6 - i;
  const p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s);
  const choices = [[v,t,p],[q,v,p],[p,v,t],[p,q,v],[t,p,v],[v,p,q]];
  return choices[i % 6].map(channel => Math.round(channel * 255));
}

// Observed slider anchors support the working model: knob 0 = full value,
// knob 1 = black. Intermediate behavior is modeled as V = 1 - knob.
function sliderToValue(position) {
  return 1 - clamp01(position);
}

function applyBrightnessSlider(rgb, position) {
  if (!Array.isArray(rgb) || rgb.length !== 3) throw new TypeError("rgb must be [r,g,b].");
  const [h, s] = rgbToHsv(rgb[0], rgb[1], rgb[2]);
  return hsvToRgb(h, s, sliderToValue(position));
}

module.exports = { KNOWN_SAMPLES, rgbToHsv, hsvToRgb, sliderToValue, applyBrightnessSlider };
