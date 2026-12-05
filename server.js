
const express = require("express");
const sharp = require("sharp");

const app = express();
const PORT = process.env.PORT || 3000;

const COLS = 66;
const ROWS = 42;
const MAX_SIDE = 1024;

function isWhiteBackground(data, offset) {
  const r = data[offset];
  const g = data[offset + 1];
  const b = data[offset + 2];
  const a = data[offset + 3];

  if (a < 10) return true;

  const min = Math.min(r, g, b);
  const max = Math.max(r, g, b);

  return min >= 235 && (max - min) <= 22;
}

async function processBackground(inputBuffer, mode) {
  const { data, info } = await sharp(inputBuffer)
    .rotate()
    .resize(MAX_SIDE, MAX_SIDE, {
      fit: "inside",
      withoutEnlargement: true
    })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });

  const width = info.width;
  const height = info.height;
  const total = width * height;

  const visited = new Uint8Array(total);
  const queue = new Int32Array(total);

  let head = 0;
  let tail = 0;

  function addPixel(index) {
    if (index < 0 || index >= total || visited[index]) return;

    const offset = index * 4;

    if (!isWhiteBackground(data, offset)) return;

    visited[index] = 1;
    queue[tail++] = index;
  }

  for (let x = 0; x < width; x++) {
    addPixel(x);
    addPixel((height - 1) * width + x);
  }

  for (let y = 0; y < height; y++) {
    addPixel(y * width);
    addPixel(y * width + width - 1);
  }

  while (head < tail) {
    const index = queue[head++];

    const x = index % width;
    const y = Math.floor(index / width);
    const offset = index * 4;

    if (mode === "3") {
      data[offset] = 0;
      data[offset + 1] = 0;
      data[offset + 2] = 0;
      data[offset + 3] = 255;
    } else {
      data[offset + 3] = 0;
    }

    if (x > 0) addPixel(index - 1);
    if (x < width - 1) addPixel(index + 1);
    if (y > 0) addPixel(index - width);
    if (y < height - 1) addPixel(index + width);
  }

  if (mode === "3") {
    for (let i = 0; i < total; i++) {
      const offset = i * 4;

      if (data[offset + 3] === 0) {
        data[offset] = 0;
        data[offset + 1] = 0;
        data[offset + 2] = 0;
        data[offset + 3] = 255;
      }
    }
  }

  return sharp(data, {
    raw: {
      width,
      height,
      channels: 4
    }
  }).png().toBuffer();
}

async function fetchBufferWithTimeout(targetUrl, timeoutMs = 20000) {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const response = await fetch(targetUrl, {
      signal: controller.signal,
      redirect: "follow",
      headers: {
        "User-Agent": "Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36",
        "Accept": "image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8",
        "Referer": "https://nekos.best/",
        "Origin": "https://nekos.best"
      }
    });

    if (!response.ok) {
      throw new Error(`HTTP ${response.status}`);
    }

    const contentType = response.headers.get("content-type") || "";

    if (!contentType.startsWith("image/")) {
      throw new Error(`Not an image: ${contentType}`);
    }

    return Buffer.from(await response.arrayBuffer());
  } finally {
    clearTimeout(timeoutId);
  }
}

async function buildMatricesFromBuffer(inputBuffer) {
  const { data, info } = await sharp(inputBuffer)
    .resize(COLS, ROWS, { fit: "fill" })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });

  if (
    !data ||
    info.width !== COLS ||
    info.height !== ROWS ||
    info.channels < 4
  ) {
    throw new Error("Failed to process image pixels.");
  }

  const matrix = [];
  const alpha_matrix = [];

  let offset = 0;

  for (let r = 0; r < ROWS; r++) {
    const rowRgb = [];
    const rowAlpha = [];

    for (let c = 0; c < COLS; c++) {
      rowRgb.push([
        data[offset],
        data[offset + 1],
        data[offset + 2]
      ]);

      rowAlpha.push(data[offset + 3]);
      offset += info.channels;
    }

    matrix.push(rowRgb);
    alpha_matrix.push(rowAlpha);
  }

  return { matrix, alpha_matrix };
}

app.get("/", (req, res) => {
  res.status(200).json({
    ok: true,
    service: "pixel-board-api",
    width: COLS,
    height: ROWS
  });
});

app.get("/convert", async (req, res) => {
  const imageUrl = req.query.url;

  let mode = req.query.mode;

  if (!mode && req.query.no_bg === "1") {
    mode = "2";
  }

  if (!["1", "2", "3", undefined].includes(mode)) {
    return res.status(400).json({
      ok: false,
      error: "Invalid mode. Use 1, 2 or 3."
    });
  }

  if (!imageUrl || typeof imageUrl !== "string") {
    return res.status(400).json({
      ok: false,
      error: "Missing 'url' query parameter."
    });
  }

  let parsedUrl;

  try {
    parsedUrl = new URL(imageUrl);
  } catch (_) {
    return res.status(400).json({
      ok: false,
      error: "Invalid image URL."
    });
  }

  if (
    parsedUrl.protocol !== "https:" &&
    parsedUrl.protocol !== "http:"
  ) {
    return res.status(400).json({
      ok: false,
      error: "Only HTTP/HTTPS URLs are supported."
    });
  }

  try {
    let workingBuffer = await fetchBufferWithTimeout(
      parsedUrl.toString()
    );

    const selectedMode = mode || "1";

    if (selectedMode === "2" || selectedMode === "3") {
      workingBuffer = await processBackground(
        workingBuffer,
        selectedMode
      );
    }

    const { matrix, alpha_matrix } =
      await buildMatricesFromBuffer(workingBuffer);

    return res.status(200).json({
      ok: true,
      rows: ROWS,
      cols: COLS,
      width: COLS,
      height: ROWS,
      mode: selectedMode,
      bg_removed: selectedMode !== "1",
      matrix,
      alpha_matrix
    });

  } catch (err) {
    console.error("Conversion error:", err);

    const msg =
      err && err.name === "AbortError"
        ? "Image download timed out."
        : "Error processing image.";

    return res.status(500).json({
      ok: false,
      error: msg
    });
  }
});

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
