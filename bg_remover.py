from io import BytesIO
from PIL import Image
from fastapi import FastAPI, HTTPException
from fastapi.responses import Response
from rembg import remove, new_session
import requests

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


@app.get("/remove")
def remove_bg(url: str):
    try:
        r = requests.get(url, headers=HEADERS, timeout=15)
        r.raise_for_status()
        img = Image.open(BytesIO(r.content)).convert("RGBA")
    except Exception:
        raise HTTPException(status_code=400, detail="الرابط غير صالح")

    try:
        img = _fit_max_side(img)
        out = remove(img, session=session)
        buf = BytesIO()
        out.save(buf, format="PNG")
        return Response(content=buf.getvalue(), media_type="image/png")
    except Exception:
        raise HTTPException(status_code=500, detail="تعذر إزالة الخلفية من الصورة")
