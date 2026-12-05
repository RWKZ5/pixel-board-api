
import sys
import gc
from io import BytesIO

import onnxruntime as ort
import requests
from PIL import Image
from rembg import new_session, remove


HEADERS = {"User-Agent": "Mozilla/5.0"}
MAX_SIDE = 1024

# تقليل استهلاك الذاكرة والموارد أثناء تشغيل النموذج
options = ort.SessionOptions()
options.intra_op_num_threads = 1
options.inter_op_num_threads = 1
options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
options.enable_mem_pattern = False
options.enable_cpu_mem_arena = False

# جلسة واحدة للنموذج
session = new_session(
    "isnet-anime",
    providers=["CPUExecutionProvider"],
    sess_opts=options
)


def _fit_max_side(img, max_side=MAX_SIDE):
    w, h = img.size
    longest = max(w, h)

    if longest <= max_side:
        return img

    scale = max_side / float(longest)
    new_size = (
        max(1, int(w * scale)),
        max(1, int(h * scale))
    )

    resized = img.resize(new_size, Image.Resampling.LANCZOS)
    img.close()
    return resized


def process_to_png(source, out_path):
    if source.startswith(("http://", "https://")):
        response = requests.get(
            source,
            headers=HEADERS,
            timeout=30
        )
        response.raise_for_status()
        raw = response.content
        response.close()
    else:
        with open(source, "rb") as f:
            raw = f.read()

    with Image.open(BytesIO(raw)) as original:
        img = original.convert("RGBA")

    del raw

    img = _fit_max_side(img)

    try:
        result = remove(img, session=session).convert("RGBA")
        try:
            result.save(out_path, format="PNG")
        finally:
            result.close()
    finally:
        img.close()
        gc.collect()


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(1)

    process_to_png(sys.argv[1], sys.argv[2])
