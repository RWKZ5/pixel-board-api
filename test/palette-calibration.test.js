"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  KNOWN_SAMPLES,
  sliderToValue,
  applyBrightnessSlider
} = require("../palette-calibration");

test("retains the observed RGB samples", () => {
  assert.deepEqual(
    KNOWN_SAMPLES.slice(0, 4).map(sample => sample.hex),
    ["#363F18", "#5F3965", "#FFFA4B", "#FFE9BB"]
  );
});

test("brightness knob maps endpoints to full value and black", () => {
  assert.equal(sliderToValue(0), 1);
  assert.equal(sliderToValue(1), 0);
  assert.deepEqual(applyBrightnessSlider([255, 250, 75], 1), [0, 0, 0]);
});

test("yellow sample at 0.487 is reproduced within rounding tolerance", () => {
  const output = applyBrightnessSlider([255, 250, 75], 0.487);
  const expected = [131, 128, 39];
  output.forEach((channel, index) => assert.ok(Math.abs(channel - expected[index]) <= 1));
});

test("rejects invalid slider positions", () => {
  assert.throws(() => sliderToValue(Number.NaN), TypeError);
});
