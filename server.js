const express = require("express");
const sharp = require("sharp");

const app = express();
const PORT = process.env.PORT || 3000;
const BG_REMOVER_BASE_URL = (process.env.BG_REMOVER_URL || "").trim().replace(/\/+$/, "");

const COLS = 66;
const ROWS = 42;

app.get("/", (req, res) => {
  res.status(200).json({ ok: true, service: "pixel-board-api", width: COLS, height: ROWS });
});

async function fetchBufferWithTimeout(targetUrl, timeoutMs = 15000) {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const response = await fetch(targetUrl, {
      signal: controller.signal,
      headers: {
        "User-Agent": "Mozilla/5.0 (PixelBoardConverter/1.0)"
      }
    });

    if (!response.ok) {
      throw new Error(`HTTP ${response.status}`);
    }

    const arrayBuffer = await response.arrayBuffer();
    return Buffer.from(arrayBuffer);
  } finally {
    clearTimeout(timeoutId);
  }
}

async function buildMatricesFromBuffer(inputBuffer) {
  // استخراج RGB و Alpha بدقة 66x42 مع الحفاظ على قناة الشفافية
  const { data, info } = await sharp(inputBuffer)
    .resize(COLS, ROWS, { fit: "fill" })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });

  if (!data || info.width !== COLS || info.height !== ROWS || info.channels < 4) {
    throw new Error("Failed to process image pixels.");
  }

  const matrix = [];
  const alpha_matrix = [];
  let offset = 0;

  for (let r = 0; r < ROWS; r++) {
    const rowRgb = [];
    const rowAlpha = [];
    for (let c = 0; c < COLS; c++) {
      const red = data[offset];
      const green = data[offset + 1];
      const blue = data[offset + 2];
      const alpha = data[offset + 3];
      offset += info.channels;

      rowRgb.push([red, green, blue]);
      rowAlpha.push(alpha);
    }
    matrix.push(rowRgb);
    alpha_matrix.push(rowAlpha);
  }

  return { matrix, alpha_matrix };
}

app.get("/convert", async (req, res) => {
  const imageUrl = req.query.url;
  const noBg = req.query.no_bg === "1" || req.query.mode === "3";

  if (!imageUrl || typeof imageUrl !== "string") {
    return res.status(400).json({ ok: false, error: "Missing 'url' query parameter." });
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
    let workingBuffer;
    let bgRemoved = false;

    if (noBg && BG_REMOVER_BASE_URL) {
      try {
        const removeEndpoint = `${BG_REMOVER_BASE_URL}/remove?url=${encodeURIComponent(parsedUrl.toString())}`;
        workingBuffer = await fetchBufferWithTimeout(removeEndpoint, 30000);
        bgRemoved = true;
      } catch (_) {
        // في حال تعذر الوصول لخدمة إزالة الخلفية، نتابع بالصورة الأصلية بدلاً من فشل الطلب
        workingBuffer = await fetchBufferWithTimeout(parsedUrl.toString(), 15000);
      }
    } else {
      workingBuffer = await fetchBufferWithTimeout(parsedUrl.toString(), 15000);
    }

    const { matrix, alpha_matrix } = await buildMatricesFromBuffer(workingBuffer);

    return res.status(200).json({
      ok: true,
      rows: ROWS,
      cols: COLS,
      width: COLS,
      height: ROWS,
      bg_removed: bgRemoved,
      matrix,
      alpha_matrix
    });
  } catch (err) {
    const msg = err && err.name === "AbortError" ? "Image download timed out." : "Error processing image.";
    return res.status(500).json({ ok: false, error: msg });
  }
});

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
