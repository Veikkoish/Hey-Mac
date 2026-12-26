"""Draws the app icon: python3 docs/brand/make_icon.py (needs Pillow and NumPy).

Our own mark: the desk's dry look, one brow up, on tangerine. No hardware, no logo.
"""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

SIZE, SCALE = 1024, 3
OUT = Path(__file__).resolve().parents[2] / "ios/HeyMac/Assets.xcassets/AppIcon.appiconset"

def bezier(a, b, c, d, n=400):
    t = np.linspace(0, 1, n)[:, None]
    a, b, c, d = map(np.array, (a, b, c, d))
    return (1-t)**3*a + 3*(1-t)**2*t*b + 3*(1-t)*t**2*c + t**3*d

def stroke(draw, points, thick, color):
    # Thick in the middle, thin at the ends, like the face on the desk.
    n = len(points)
    for i, (x, y) in enumerate(points):
        r = thick * (0.42 + 0.58 * np.sin(np.pi * i / (n - 1))) * SCALE / 2
        draw.ellipse([x*SCALE-r, y*SCALE-r, x*SCALE+r, y*SCALE+r], fill=color)

def face(background, ink):
    size = SIZE * SCALE
    if background is None: image = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    else:
        top, bottom = (np.array(c, float) for c in background)
        t = np.linspace(0, 1, size)[:, None, None]
        image = Image.fromarray(np.broadcast_to(top*(1-t) + bottom*t, (size, size, 3)).astype("uint8")).convert("RGBA")
    d = ImageDraw.Draw(image)
    def oval(x, y, w, h, color): d.ellipse([(x-w)*SCALE, (y-h)*SCALE, (x+w)*SCALE, (y+h)*SCALE], fill=color)
    hole = (0, 0, 0, 0) if background is None else (74, 26, 12, 255)
    for x in (352, 672):
        oval(x, 470, 92, 122, ink)
        oval(x + 26, 486, 52, 72, hole)
        oval(x + 44, 456, 18, 22, ink)
    stroke(d, bezier((250, 312), (290, 272), (380, 262), (440, 292)), 42, ink)
    stroke(d, bezier((590, 236), (640, 168), (740, 166), (790, 226)), 42, ink)   # the raised one
    stroke(d, bezier((262, 690), (400, 846), (650, 842), (800, 636)), 58, ink)   # a crooked smile
    return image.resize((SIZE, SIZE), Image.LANCZOS)

cream = (255, 247, 232, 255)
face(((255, 146, 66), (232, 84, 30)), cream).convert("RGB").save(OUT / "icon.png")
face(((74, 34, 18), (30, 12, 8)), (255, 158, 84, 255)).convert("RGB").save(OUT / "icon-dark.png")
face(((60, 60, 60), (24, 24, 24)), (240, 240, 240, 255)).convert("L").save(OUT / "icon-tinted.png")
