
const express = require("express");
const sharp = require("sharp");

const app = express();
const PORT = process.env.PORT || 3000;

const COLS = 66;
const ROWS = 42;

app.get("/", (req, res) => {
  res.status(200).json({ ok: true, service: "pixel-board-api", width: COLS, height: ROWS });
});

app.get("/convert", async (req, res) => {
  const imageUrl = req.query.url;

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
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 15000);

    const response = await fetch(parsedUrl.toString(), {
      signal: controller.signal,
      headers: {
        "User-Agent": "Mozilla/5.0 (PixelBoardConverter/1.0)"
      }
    });

    clearTimeout(timeoutId);

    if (!response.ok) {
      return res.status(502).json({
        ok: false,
        error: `Failed to fetch image. Status: ${response.status}`
      });
    }

    const arrayBuffer = await response.arrayBuffer();
    const inputBuffer = Buffer.from(arrayBuffer);

    // تصغير الصورة مباشرة إلى 66x42 وإزالة الشفافية بدمجها على خلفية سوداء/داكنة
    const { data, info } = await sharp(inputBuffer)
      .resize(COLS, ROWS, { fit: "fill" })
      .removeAlpha()
      .raw()
      .toBuffer({ resolveWithObject: true });

    if (!data || info.width !== COLS || info.height !== ROWS || info.channels < 3) {
      return res.status(500).json({ ok: false, error: "Failed to process image pixels." });
    }

    // بناء مصفوفة [42 صف][66 عمود] بقيم [r, g, b]
    const matrix = [];
    let offset = 0;

    for (let r = 0; r < ROWS; r++) {
      const row = [];
      for (let c = 0; c < COLS; c++) {
        const red = data[offset];
        const green = data[offset + 1];
        const blue = data[offset + 2];
        offset += info.channels;
        row.push([red, green, blue]);
      }
      matrix.push(row);
    }

    return res.status(200).json({
      ok: true,
      rows: ROWS,
      cols: COLS,
      matrix
    });
  } catch (err) {
    const msg = err && err.name === "AbortError" ? "Image download timed out." : "Error processing image.";
    return res.status(500).json({ ok: false, error: msg });
  }
});

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
