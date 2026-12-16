import math, random
from playwright.sync_api import sync_playwright
G, GD, INK = "#F2CC85", "#D9AE62", "#06070B"
defs = f'''<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F8DFAA"/><stop offset="1" stop-color="{GD}"/></linearGradient>
<linearGradient id="gh" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{GD}"/><stop offset=".5" stop-color="#F8DFAA"/><stop offset="1" stop-color="{GD}"/></linearGradient>
<radialGradient id="bg" cx="50%" cy="40%" r="80%"><stop offset="0" stop-color="#13151d"/><stop offset="1" stop-color="{INK}"/></radialGradient></defs>
<rect width="1024" height="1024" fill="url(#bg)"/>'''
def stars(seed, avoid):
    r = random.Random(seed); out = ""
    for _ in range(40):
        x, y = r.uniform(30, 994), r.uniform(30, 994)
        if avoid(x, y): continue
        out += f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{r.choice([1.6,2,2.6,3.2])}" fill="#fff" opacity="{r.uniform(.2,.7):.2f}"/>'
    return out
# A: voice bars, like a voice memo
hs = [110, 230, 380, 520, 380, 230, 110]
w, gap = 62, 44
x0 = 512 - (len(hs)*w + (len(hs)-1)*gap)/2
A = stars(4, lambda x, y: 150 < x < 874 and 220 < y < 804) + "".join(
    f'<rect x="{x0+i*(w+gap):.0f}" y="{512-h/2:.0f}" width="{w}" height="{h}" rx="{w/2}" fill="url(#g)"/>' for i, h in enumerate(hs))
# B: one continuous voice line, loud in the middle and quiet at the ends
pts = []
for i in range(601):
    t = i / 600; x = 150 + t*724
    env = math.exp(-((t-.5)/.2)**2)
    y = 512 - 250*env*math.sin(t*2*math.pi*5.5)
    pts.append(f"{x:.1f},{y:.1f}")
B = stars(8, lambda x, y: 120 < x < 904 and 230 < y < 794) + \
    f'<polyline points="{" ".join(pts)}" fill="none" stroke="url(#gh)" stroke-width="46" stroke-linecap="round" stroke-linejoin="round"/>'
with sync_playwright() as p:
    b = p.chromium.launch(executable_path="/usr/bin/google-chrome")
    pg = b.new_page(viewport={"width": 1024, "height": 1024})
    for name, body in [("Voice bars", A), ("Voice line", B)]:
        pg.set_content(f'<html><body style="margin:0"><svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{defs}{body}</svg></body></html>')
        pg.screenshot(path=f"Icon - {name}.png")
    b.close()
