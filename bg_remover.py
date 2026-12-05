from io import BytesIO
import requests
from PIL import Image
from fastapi import FastAPI, HTTPException
from fastapi.responses import Response
from rembg import new_session, remove

app = FastAPI()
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


def remove_bg_bytes(raw_bytes: bytes) -> Image.Image:
    img = Image.open(BytesIO(raw_bytes)).convert("RGBA")
    img = _fit_max_side(img)
    out = remove(img, session=session)
    return out.convert("RGBA")


def remove_bg_url(url: str, timeout: int = 15) -> Image.Image:
    r = requests.get(url, headers=HEADERS, timeout=timeout)
    r.raise_for_status()
    return remove_bg_bytes(r.content)


@app.get("/remove")
def remove_bg(url: str):
    try:
        out = remove_bg_url(url)
    except requests.RequestException:
        raise HTTPException(status_code=400, detail="الرابط غير صالح")
    except Exception:
        raise HTTPException(status_code=500, detail="تعذر إزالة الخلفية من الصورة")

    buf = BytesIO()
    out.save(buf, format="PNG")
    return Response(content=buf.getvalue(), media_type="image/png")
