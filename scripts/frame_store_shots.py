#!/usr/bin/env python3
"""Put captions and a plain device frame around the real simulator screenshots (scripts/ci_store_shots.sh).

    python3 scripts/frame_store_shots.py RAW_DIR OUT_DIR

RAW_DIR has iphone/*.png (1320 x 2868) and ipad/*.png (2064 x 2752). Output keeps those sizes (iPhone 6.9", iPad 13"),
without transparency, as App Store Connect asks. The app's starlight color, flat, with black type. The screenshots
themselves are not retouched. Set CHROMIUM to use a browser of your own. Needs Playwright, Pillow and the Inter Display font (Debian: fonts-inter).
"""
import base64
import io
import os
import pathlib
import sys

from PIL import Image
from playwright.sync_api import sync_playwright

STARLIGHT = "#F2CC85"  # Theme.accent
# photo -> (capture, headline, line under it). No prices and no "free" (App Review 2.3.7), no hype, no exclamation
# marks. Anything that needs the subscription has to say so (2.3.2). {device} is iPhone or iPad.
# The owner wants the main features here, "local, unlimited and private" among them, not the character voices.
CAPTIONS = {
    "1-create": ("1-create", "Hear any text<br>read aloud", "Natural voices for stories, notes and videos"),
    "2-private": ("4-library", "Local, unlimited<br>and private", "Everything is made on your {device}"),
    "3-voices": ("2-voices", "54 voices,<br>built in", "American, British and more"),
    "4-type": ("6-private", "Type it, paste it<br>or open a file", "Reads TXT, PDF and RTF"),
    "5-export": ("5-export", "Take the audio<br>with you", "MP3, AAC, Apple Lossless or WAV"),
}
# photo -> (headline, line under it, footnote) in a band along the bottom. The app only takes English Piper voices;
# the owner wants that said quietly.
EXTRA = {"3-voices": ("Bring your own model<br>from Hugging Face", "With Pro", "Imports English Piper voices.")}
SIZES = {"iphone": (1320, 2868), "ipad": (2064, 2752)}
#         headline size, left margin, top, frame width, frame top, screen corner radius (in the capture's pixels), bezel
LAYOUT = {"iphone": (158, 96, 150, 1150, 640, 186, 26), "ipad": (168, 262, 130, 1540, 640, 60, 38)}


def page(device, headline, sub, shot_b64, extra=None):
    w, h = SIZES[device]
    size, left, top, frame_w, frame_top, corner, bezel = LAYOUT[device]
    screen_w = frame_w - 2 * bezel
    scale = screen_w / w
    radius = corner * scale
    buttons = ""
    if device == "iphone":  # volume and action on the left, side button on the right
        x = (w - frame_w) / 2
        for side, y, tall in (("l", 300, 84), ("l", 446, 160), ("l", 638, 160), ("r", 500, 256)):
            px = x - 7 if side == "l" else x + frame_w - 3
            buttons += f"<i style='left:{px}px;top:{frame_top + y}px;height:{tall}px'></i>"
        # The simulator leaves the camera cut-out of the screen out of its captures.
        island = (f"<b style='left:50%;top:{42 * scale}px;width:{378 * scale}px;height:{111 * scale}px;"
                  f"margin-left:{-189 * scale}px'></b>")
    else:
        island = ""
    band = ""
    if extra:
        band = f"<div class=band><h2>{extra[0]}</h2><p>{extra[1]}</p><small>{extra[2]}</small></div>"
    return f"""<!DOCTYPE html><html><head><meta charset=utf-8><style>
*{{box-sizing:border-box;margin:0;padding:0}}
body{{width:{w}px;height:{h}px;overflow:hidden;background:{STARLIGHT};color:#000;font-family:'Inter Display';position:relative}}
.head{{position:absolute;left:{left}px;top:{top}px}}
h1{{font-size:{size}px;line-height:1.0;font-weight:700;letter-spacing:-.032em;white-space:nowrap}}
p{{margin-top:{size * .2}px;font-size:{size * .36}px;line-height:1.2;font-weight:500;letter-spacing:-.01em;color:rgba(0,0,0,.68)}}
i{{position:absolute;width:10px;border-radius:4px;background:#2a2a2c}}
.frame{{position:absolute;left:{(w - frame_w) / 2}px;top:{frame_top}px;width:{frame_w}px;padding:{bezel}px;
  border-radius:{radius + bezel}px;background:#050505;box-shadow:inset 0 0 0 5px #3a3a3d}}
.screen{{position:relative;overflow:hidden;border-radius:{radius}px}}
.screen img{{display:block;width:100%}}
.band{{position:absolute;left:0;right:0;bottom:0;padding:{size * .42}px {left}px {size * .5}px;background:{STARLIGHT}}}
h2{{font-size:{size * .62}px;line-height:1.04;font-weight:700;letter-spacing:-.03em}}
small{{position:absolute;right:{left}px;bottom:{size * .56}px;font-size:{size * .18}px;color:rgba(0,0,0,.5)}}
.band p{{margin-top:{size * .14}px}}
b{{position:absolute;background:#000;border-radius:99px}}
</style></head><body><div class=head><h1>{headline}</h1><p>{sub}</p></div>
{buttons}<div class=frame><div class=screen><img src="data:image/png;base64,{shot_b64}">{island}</div></div>{band}</body></html>"""


def main():
    raw, out = (pathlib.Path(a).resolve() for a in sys.argv[1:3])
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.environ.get("CHROMIUM"))
        for device, (w, h) in SIZES.items():
            (out / device).mkdir(parents=True, exist_ok=True)
            pg = browser.new_page(viewport={"width": w, "height": h})
            name = {"iphone": "iPhone", "ipad": "iPad"}[device]
            for stem, (capture, headline, sub) in CAPTIONS.items():
                shot = raw / device / f"{capture}.png"
                if not shot.exists():
                    print("missing", shot)
                    continue
                data = base64.b64encode(shot.read_bytes()).decode()
                pg.set_content(page(device, headline, sub.format(device=name), data, EXTRA.get(stem)))
                pg.evaluate("document.fonts.ready")
                image = Image.open(io.BytesIO(pg.screenshot())).convert("RGB")
                assert image.size == (w, h)
                image.save(out / device / f"{stem}.png", optimize=True)
                print("made", device, stem)
        browser.close()


if __name__ == "__main__":
    main()
