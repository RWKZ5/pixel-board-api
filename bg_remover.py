import sys
from io import BytesIO
from PIL import Image
from rembg import new_session, remove
import requests

session = new_session("isnet-anime")
HEADERS = {"User-Agent": "Mozilla/5.0"}
MAX_SIDE = 1024


def _fit_max_side(img: Image.Image, max_side: int = MAX_SIDE) -> Image.Image:
    w, h = img.size
    longest = max(w, h)
    if longest <= max_side:
        return img
    scale = max_side / float(longest)
    new_size = (max(1, int(w * scale)), max(1, int(h * scale)))
    return img.resize(new_size, Image.Resampling.LANCZOS)


def process_to_png(source: str, out_path: str) -> None:
    if source.startswith("http://") or source.startswith("https://"):
        r = requests.get(source, headers=HEADERS, timeout=15)
        r.raise_for_status()
        raw = r.content
    else:
        with open(source, "rb") as f:
            raw = f.read()

    img = Image.open(BytesIO(raw)).convert("RGBA")
    img = _fit_max_side(img)
    out = remove(img, session=session).convert("RGBA")
    out.save(out_path, format="PNG")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(1)
    process_to_png(sys.argv[1], sys.argv[2])
