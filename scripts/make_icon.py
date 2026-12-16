"""App icon: black sky, a few faint stars, one solid warm waveform (no gradients)."""
import math, random, sys
import cairocffi as cairo

out = sys.argv[1]
S = 1024
surf = cairo.ImageSurface(cairo.FORMAT_RGB24, S, S)  # opaque, as App Store icons must be
ctx = cairo.Context(surf)
ctx.set_source_rgb(0, 0, 0)
ctx.paint()

rng = random.Random(7)
for _ in range(45):
    x, y = rng.uniform(0, S), rng.uniform(0, S)
    if abs(y - S / 2) < 170:  # keep the waveform band clear
        continue
    r = rng.uniform(1.5, 3.2)
    ctx.set_source_rgba(1, 1, 1, rng.uniform(0.2, 0.6))
    ctx.arc(x, y, r, 0, 2 * math.pi)
    ctx.fill()

# Waveform bars
bars = 7
bar_w = 52
gap = 40
total = bars * bar_w + (bars - 1) * gap
x0 = (S - total) / 2
heights = [0.22, 0.48, 0.78, 1.0, 0.62, 0.38, 0.2]
for i, h in enumerate(heights):
    bh = 360 * h
    x = x0 + i * (bar_w + gap)
    y = S / 2 - bh / 2
    ctx.set_source_rgb(0.95, 0.80, 0.52)  # Theme.accent, solid
    rad = bar_w / 2
    ctx.new_sub_path()
    ctx.arc(x + rad, y + rad, rad, math.pi, 1.5 * math.pi)
    ctx.arc(x + bar_w - rad, y + rad, rad, 1.5 * math.pi, 2 * math.pi)
    ctx.arc(x + bar_w - rad, y + bh - rad, rad, 0, 0.5 * math.pi)
    ctx.arc(x + rad, y + bh - rad, rad, 0.5 * math.pi, math.pi)
    ctx.close_path()
    ctx.fill()

surf.write_to_png(out)
