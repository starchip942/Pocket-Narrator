#!/usr/bin/env python3
"""Make the App Store product page header and search results image, in the style of the photos (frame_store_shots.py).

    python3 scripts/store_creative.py RAW_DIR OUT_DIR

Sizes and safe areas are Apple's (App Store Connect Help, "Creative assets specifications"). Every device and
orientation crops these differently, and only the safe area always shows, so the words and the top of the phone stay
inside it. Around it is flat color, which can be cropped anywhere. OUT_DIR/check shows the safe areas and crops.
"""
import base64
import io
import os
import pathlib
import sys

from PIL import Image, ImageDraw
from playwright.sync_api import sync_playwright

from frame_store_shots import STARLIGHT

#        canvas, safe area (x, y, width, height), headline, line under it, headline size, phone width
ART = {
    "header": ((3840, 1646), (1097, 493, 1646, 661), "Hear any text<br>read aloud", "Local, unlimited and private", 146, 606),
    "search": ((3840, 2560), (836, 765, 2168, 1030), "Unlimited<br>Local TTS", "Hear any text read aloud", 226, 940),
}


def page(canvas, safe, headline, sub, size, phone, shot):
    (w, h), (x, y, sw, sh) = canvas, safe
    x, sw = x + 50, sw - 100  # air at the sides in the tightest crop
    bezel = phone * 26 / 1150
    k = (phone - 2 * bezel) / 1320  # capture pixels to canvas pixels
    return f"""<!DOCTYPE html><meta charset=utf-8><style>
*{{box-sizing:border-box;margin:0;padding:0}}
body{{width:{w}px;height:{h}px;overflow:hidden;background:{STARLIGHT};font-family:'Inter Display';position:relative}}
.words{{position:absolute;left:{x}px;top:{y}px;height:{sh}px;display:flex;flex-direction:column;justify-content:center;white-space:nowrap}}
h1{{font-size:{size}px;line-height:1;font-weight:700;letter-spacing:-.032em}}
p{{margin-top:{size * .22}px;font-size:{size * .36}px;line-height:1.2;font-weight:500;letter-spacing:-.01em;color:rgba(0,0,0,.68)}}
.frame{{position:absolute;left:{x + sw - phone}px;top:{y + 30}px;width:{phone}px;padding:{bezel}px;
  border-radius:{186 * k + bezel}px;background:#050505;box-shadow:inset 0 0 0 3px #3a3a3d}}
.screen{{position:relative;overflow:hidden;border-radius:{186 * k}px}}
img{{display:block;width:100%}}
b{{position:absolute;left:50%;top:{42 * k}px;width:{378 * k}px;height:{111 * k}px;margin-left:{-189 * k}px;background:#000;border-radius:99px}}
</style><div class=words><h1>{headline}</h1><p>{sub}</p></div>
<div class=frame><div class=screen><img src="data:image/png;base64,{shot}"><b></b></div></div>"""


def check(image, safe, path):
    """The whole image with the safe area marked, then the tightest crop, a square one and a wide one."""
    x, y, sw, sh = safe
    marked = image.copy()
    ImageDraw.Draw(marked).rectangle((x, y, x + sw, y + sh), outline="red", width=6)
    cx, cy, h = x + sw / 2, y + sh / 2, image.height
    half = min(cx, image.width - cx, h / 2)
    crops = [marked, image.crop((x, y, x + sw, y + sh)),
             image.crop(tuple(int(v) for v in (cx - max(half, sw / 2), 0, cx + max(half, sw / 2), h))),
             image.crop((0, y, image.width, y + sh))]
    sheet = Image.new("RGB", (1640, 1240), "white")
    for i, c in enumerate(crops):
        c.thumbnail((800, 600))
        sheet.paste(c, (10 + 820 * (i % 2), 10 + 620 * (i // 2)))
    path.parent.mkdir(exist_ok=True)
    sheet.save(path)


def main():
    raw, out = (pathlib.Path(a).resolve() for a in sys.argv[1:3])
    out.mkdir(parents=True, exist_ok=True)
    shot = base64.b64encode((raw / "iphone" / "1-create.png").read_bytes()).decode()
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.environ.get("CHROMIUM"))
        for name, (canvas, safe, *rest) in ART.items():
            pg = browser.new_page(viewport={"width": canvas[0], "height": canvas[1]})
            pg.set_content(page(canvas, safe, *rest, shot))
            pg.evaluate("document.fonts.ready")
            words, phone = (pg.locator(s).bounding_box() for s in ("h1", ".frame"))
            sub = pg.locator("p").bounding_box()
            assert max(words["x"] + words["width"], sub["x"] + sub["width"]) < phone["x"] - 40, f"{name}: words touch the phone"
            image = Image.open(io.BytesIO(pg.screenshot())).convert("RGB")
            assert image.size == canvas
            image.save(out / f"{name}.png", optimize=True)
            check(image, safe, out / "check" / f"{name}.png")
            print("made", name)
        browser.close()


if __name__ == "__main__":
    main()
