const express = require("express");
const sharp = require("sharp");

const app = express();
const PORT = process.env.PORT || 3000;

const COLS = 66;
const ROWS = 42;
const MAX_SIDE = 1024;
const MAX_IMAGE_BYTES = 12 * 1024 * 1024;
const NEKOS_API = "https://nekos.best/api/v2";
const NEKOS_USER_AGENT = "PixelBoardAPI (https://github.com/RWKZ5/pixel-board-api)";

class ApiError extends Error {
  constructor(message, statusCode = 500) {
    super(message);
    this.statusCode = statusCode;
  }
}

function isWhiteBackground(data, offset) {
  const r = data[offset];
  const g = data[offset + 1];
  const b = data[offset + 2];
  const a = data[offset + 3];

  if (a < 10) return true;

  const min = Math.min(r, g, b);
  const max = Math.max(r, g, b);

  return min >= 235 && max - min <= 22;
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
    raw: { width, height, channels: 4 }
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
        "User-Agent": "PixelBoardAPI (https://pixel-board-api.onrender.com)",
        "Accept": "image/png,image/jpeg,image/webp,image/*,*/*;q=0.8"
      }
    });

    const contentType = response.headers.get("content-type") || "unknown";

    if (!response.ok) {
      let body = "";
      try { body = (await response.text()).slice(0, 300); } catch (_) {}
      throw new ApiError(
        `Image source rejected request: HTTP ${response.status}. Content-Type: ${contentType}. Response: ${body}`,
        502
      );
    }

    if (!contentType.toLowerCase().startsWith("image/")) {
      throw new ApiError(
        `Source did not return an image. Content-Type: ${contentType}`,
        502
      );
    }

    const declaredSize = Number(response.headers.get("content-length") || 0);
    if (declaredSize > MAX_IMAGE_BYTES) {
      throw new ApiError("Image is too large.", 413);
    }

    const buffer = Buffer.from(await response.arrayBuffer());
    if (!buffer.length) throw new ApiError("Downloaded image is empty.", 502);
    if (buffer.length > MAX_IMAGE_BYTES) throw new ApiError("Image is too large.", 413);

    return buffer;
  } catch (err) {
    if (err.name === "AbortError") throw new ApiError("Image download timed out.", 504);
    if (err instanceof ApiError) throw err;
    throw new ApiError(`Image download failed: ${err.message}`, 502);
  } finally {
    clearTimeout(timeoutId);
  }
}

async function fetchNekosJson(path, timeoutMs = 12000) {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const response = await fetch(`${NEKOS_API}${path}`, {
      signal: controller.signal,
      headers: {
        "User-Agent": NEKOS_USER_AGENT,
        "Accept": "application/json"
      }
    });

    if (!response.ok) {
      throw new ApiError(`NekosBest returned HTTP ${response.status}.`, 502);
    }

    return await response.json();
  } catch (err) {
    if (err.name === "AbortError") throw new ApiError("Catalog request timed out.", 504);
    if (err instanceof ApiError) throw err;
    throw new ApiError(`Catalog request failed: ${err.message}`, 502);
  } finally {
    clearTimeout(timeoutId);
  }
}

function normalizeCatalogResults(payload) {
  const results = Array.isArray(payload && payload.results) ? payload.results : [];

  return results
    .filter(item =>
      item &&
      typeof item.url === "string" &&
      item.url.startsWith("https://nekos.best/") &&
      (!item.url.toLowerCase().endsWith(".gif"))
    )
    .map(item => ({
      url: item.url,
      artist_name: item.artist_name || null,
      artist_href: item.artist_href || null,
      source_url: item.source_url || null,
      dimensions: item.dimensions || null
    }));
}

function rgbToHsv(r, g, b) {
  r /= 255;
  g /= 255;
  b /= 255;

  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const delta = max - min;
  let h = 0;

  if (delta !== 0) {
    if (max === r) h = ((g - b) / delta) % 6;
    else if (max === g) h = (b - r) / delta + 2;
    else h = (r - g) / delta + 4;

    h /= 6;
    if (h < 0) h += 1;
  }

  return [Number(h.toFixed(5)), Number((max === 0 ? 0 : delta / max).toFixed(5)), Number(max.toFixed(5))];
}

async function buildMatricesFromBuffer(inputBuffer) {
  // "contain" keeps the source proportions and pads unused canvas cells transparently.
  // This avoids stretching faces/characters to the 66x42 board's aspect ratio.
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
    throw new ApiError("Failed to process image pixels.", 422);
  }

  const matrix = [];
  const alpha_matrix = [];
  const hsv_matrix = [];
  let offset = 0;

  for (let r = 0; r < ROWS; r++) {
    const rowRgb = [];
    const rowAlpha = [];
    const rowHsv = [];

    for (let c = 0; c < COLS; c++) {
      const red = data[offset];
      const green = data[offset + 1];
      const blue = data[offset + 2];
      const alpha = data[offset + 3];

      rowRgb.push([red, green, blue]);
      rowAlpha.push(alpha);
      rowHsv.push(rgbToHsv(red, green, blue));
      offset += info.channels;
    }

    matrix.push(rowRgb);
    alpha_matrix.push(rowAlpha);
    hsv_matrix.push(rowHsv);
  }

  return { matrix, alpha_matrix, hsv_matrix };
}

app.get("/", (req, res) => {
  res.status(200).json({
    ok: true,
    service: "pixel-board-api",
    width: COLS,
    height: ROWS,
    catalog: true,
    modes: [1, 2, 3]
  });
});

// Live image categories only. No asset files are downloaded or stored here.
app.get("/catalog/categories", async (req, res) => {
  try {
    const payload = await fetchNekosJson("/endpoints");
    const categories = Object.entries(payload || {})
      .filter(([, details]) => details && String(details.format).toLowerCase() === "png")
      .map(([name, details]) => ({ name, format: details.format }));

    res.set("Cache-Control", "no-store");
    return res.json({ ok: true, source: "nekos.best", categories });
  } catch (err) {
    return res.status(err.statusCode || 502).json({
      ok: false,
      error: err.message || "Unable to load catalog categories."
    });
  }
});

// Search only image assets (type=1); source/artist credits are preserved.
app.get("/catalog/search", async (req, res) => {
  const query = String(req.query.query || "").trim();
  const category = String(req.query.category || "").trim().toLowerCase();
  const amount = Number(req.query.amount || 20);

  if (query.length < 2 || query.length > 80) {
    return res.status(400).json({ ok: false, error: "query must contain 2 to 80 characters." });
  }
  if (!Number.isInteger(amount) || amount < 1 || amount > 20) {
    return res.status(400).json({ ok: false, error: "amount must be an integer from 1 to 20." });
  }
  if (category && !/^[a-z0-9_-]{1,40}$/.test(category)) {
    return res.status(400).json({ ok: false, error: "Invalid category." });
  }

  try {
    const params = new URLSearchParams({
      query,
      type: "1",
      amount: String(amount)
    });
    if (category) params.set("category", category);

    const payload = await fetchNekosJson(`/search?${params.toString()}`);
    const results = normalizeCatalogResults(payload);

    res.set("Cache-Control", "no-store");
    return res.json({ ok: true, query, category: category || null, count: results.length, results });
  } catch (err) {
    return res.status(err.statusCode || 502).json({
      ok: false,
      error: err.message || "Catalog search failed."
    });
  }
});

// Fetch one on-demand batch (1-20) from a selected image category.
app.get("/catalog/:category", async (req, res) => {
  const category = String(req.params.category || "").toLowerCase();

  if (!/^[a-z0-9_-]{1,40}$/.test(category) || category === "search" || category === "categories") {
    return res.status(400).json({ ok: false, error: "Invalid catalog category." });
  }

  const amount = Number(req.query.amount || 20);
  if (!Number.isInteger(amount) || amount < 1 || amount > 20) {
    return res.status(400).json({ ok: false, error: "amount must be an integer from 1 to 20." });
  }

  try {
    const endpoints = await fetchNekosJson("/endpoints");
    const categoryInfo = endpoints && endpoints[category];

    if (!categoryInfo || String(categoryInfo.format).toLowerCase() !== "png") {
      return res.status(404).json({ ok: false, error: "Image category not found." });
    }

    const payload = await fetchNekosJson(
      `/${encodeURIComponent(category)}?amount=${amount}`
    );

    res.set("Cache-Control", "no-store");
    return res.json({
      ok: true,
      category,
      count: normalizeCatalogResults(payload).length,
      results: normalizeCatalogResults(payload)
    });
  } catch (err) {
    return res.status(err.statusCode || 502).json({
      ok: false,
      error: err.message || "Unable to load catalog images."
    });
  }
});

app.get("/convert", async (req, res) => {
  const imageUrl = req.query.url;
  let mode = req.query.mode;

  if (!mode && req.query.no_bg === "1") mode = "2";
  if (mode === undefined) mode = "1";

  if (!["1", "2", "3"].includes(mode)) {
    return res.status(400).json({
      ok: false,
      error: "Invalid mode. Use 1, 2 or 3."
    });
  }

  if (!imageUrl || typeof imageUrl !== "string") {
    return res.status(400).json({ ok: false, error: "Missing or invalid url parameter." });
  }

  let parsedUrl;
  try {
    parsedUrl = new URL(imageUrl);
  } catch (_) {
    return res.status(400).json({ ok: false, error: "Invalid image URL." });
  }

  if (parsedUrl.protocol !== "https:" && parsedUrl.protocol !== "http:") {
    return res.status(400).json({ ok: false, error: "Only HTTP/HTTPS URLs are supported." });
  }

  try {
    console.log("Starting conversion:", { host: parsedUrl.hostname, mode });

    let workingBuffer = await fetchBufferWithTimeout(parsedUrl.toString());
    console.log("Image downloaded:", workingBuffer.length, "bytes");

    if (mode === "2" || mode === "3") {
      workingBuffer = await processBackground(workingBuffer, mode);
      console.log("Background processing completed.");
    }

    const { matrix, alpha_matrix } = await buildMatricesFromBuffer(workingBuffer);
    console.log("Conversion completed successfully.");

    return res.status(200).json({
      ok: true,
      rows: ROWS,
      cols: COLS,
      width: COLS,
      height: ROWS,
      mode,
      bg_removed: mode !== "1",
      matrix,
      alpha_matrix,
      // HSV values are normalized to 0..1 for mapping onto the game's hue wheel
      // and brightness control. Existing RGB/alpha fields remain backward-compatible.
      hsv_matrix
    });
  } catch (err) {
    console.error("Conversion error:", err.message);
    console.error(err.stack);

    return res.status(err.statusCode || 500).json({
      ok: false,
      error: err.message || "Unknown processing error."
    });
  }
});

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
