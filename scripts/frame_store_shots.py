#!/usr/bin/env python3
"""Put captions around the real simulator screenshots (scripts/ci_store_shots.sh) for the App Store.

    python3 scripts/frame_store_shots.py RAW_DIR OUT_DIR FONT_DIR

RAW_DIR has iphone/*.png (1320 x 2868) and ipad/*.png (2064 x 2752). Output keeps those sizes (iPhone 6.9",
iPad 13"). Starry black background, serif headline, the screenshot in a rounded frame. Needs Playwright.
"""
import base64
import pathlib
import sys

from playwright.sync_api import sync_playwright

GOLD = "#F2CC85"
# file stem -> (headline, line under it). No Pro, no hype, no exclamation marks.
CAPTIONS = {
    "1-create": ("Paste text.<br>Hear it read.", "Natural voices for videos, notes and long reads."),
    "2-voices": ("54 voices,<br>free.", "Pick the one that fits your video."),
    "3-library": ("Every reading<br>is saved.", "Play it again, or share it as MP3, AAC or WAV."),
    "4-settings": ("Private.<br>No account.", "Your text is never uploaded. Fully offline."),
}
SIZES = {"iphone": (1320, 2868), "ipad": (2064, 2752)}


def page(w, h, font_dir, headline, sub, shot_b64, device):
    phone = device == "iphone"
    head = 150 if phone else 140
    title = 150 if phone else 132
    frame_w = int(w * (0.80 if phone else 0.74))
    frame_top = int(h * (0.285 if phone else 0.30))
    radius = int(frame_w * (0.125 if phone else 0.045))
    return f"""<!DOCTYPE html><html><head><style>
@font-face{{font-family:News;src:url('file://{font_dir}/newsreader-latin-500-normal.woff2');font-weight:500}}
*{{box-sizing:border-box;margin:0;padding:0}}
body{{width:{w}px;height:{h}px;overflow:hidden;background:#000;color:#fff;font-family:-apple-system,'Inter',sans-serif;position:relative}}
canvas{{position:absolute;inset:0}}
.head{{position:absolute;left:{int(w*0.08)}px;right:{int(w*0.08)}px;top:{head}px}}
h1{{font-family:News,serif;font-size:{title}px;line-height:1.02;font-weight:500;letter-spacing:-3px;color:#f6f1e8}}
.sub{{margin-top:28px;font-size:{int(title*0.30)}px;line-height:1.3;color:#8f8f94}}
.frame{{position:absolute;left:{(w-frame_w)//2}px;top:{frame_top}px;width:{frame_w}px;border-radius:{radius}px;
  padding:{int(frame_w*0.018)}px;background:linear-gradient(135deg,#5b5b60,#232326 20%,#3c3c40 50%,#1d1d20 80%,#56565b);
  box-shadow:0 60px 120px rgba(0,0,0,.9)}}
.frame img{{display:block;width:100%;border-radius:{radius - int(frame_w*0.018)}px}}
</style></head><body><canvas id=c width={w} height={h}></canvas>
<div class=head><h1>{headline}</h1><div class=sub>{sub}</div></div>
<div class=frame><img src="data:image/png;base64,{shot_b64}"></div>
<script>
const c=document.getElementById('c'),x=c.getContext('2d');let s=7;function r(){{s=(s*16807)%2147483647;return s/2147483647}}
for(let i=0;i<{int(w*h/9000)};i++){{x.fillStyle='rgba(255,255,255,'+(r()*0.5)+')';const z=r()*1.6+0.3;x.fillRect(r()*{w},r()*{h},z,z)}}
</script></body></html>"""


def main():
    raw, out, fonts = (pathlib.Path(a).resolve() for a in sys.argv[1:4])
    with sync_playwright() as p:
        browser = p.chromium.launch()
        for device, (w, h) in SIZES.items():
            (out / device).mkdir(parents=True, exist_ok=True)
            pg = browser.new_page(viewport={"width": w, "height": h})
            for stem, (headline, sub) in CAPTIONS.items():
                shot = raw / device / f"{stem}.png"
                if not shot.exists():
                    print("missing", shot)
                    continue
                pg.set_content(page(w, h, fonts, headline, sub, base64.b64encode(shot.read_bytes()).decode(), device))
                pg.wait_for_timeout(300)
                pg.screenshot(path=str(out / device / f"{stem}.png"))
                print("made", device, stem)
        browser.close()


if __name__ == "__main__":
    main()
