"""Draw the NESNext picture for the Next's cores screen (258 x 108): an
original, generic game pad (no console artwork, no logos) and the core's name.
   python3 tools/draw_nes.py assets/core_nes.png
   python3 tools/mknxi.py assets/core_nes.png sdcard/machines/nes/core.nxi"""
import sys
from PIL import Image, ImageDraw, ImageFont
S = 4; W, H = 258, 108
im = Image.new("RGB", (W * S, H * S), (20, 24, 56))
d = ImageDraw.Draw(im)
def Rr(x0, y0, x1, y1, r, c): d.rounded_rectangle([x0 * S, y0 * S, x1 * S, y1 * S], r * S, fill=c)
def C(x, y, r, c): d.ellipse([(x - r) * S, (y - r) * S, (x + r) * S, (y + r) * S], fill=c)
# a floor glow
for i in range(24):
    d.rectangle([0, (84 + i) * S, W * S, (85 + i) * S], fill=(20, 24 + i, 56 + i))
# the pad: a rounded slab with grips, seen from above
Rr(14, 34, 124, 84, 18, (8, 8, 16))                          # shadow
Rr(10, 28, 120, 78, 18, (210, 214, 224))                     # body
Rr(14, 32, 116, 74, 15, (232, 236, 244))
Rr(40, 44, 90, 62, 6, (60, 66, 92))                          # centre panel
# d-pad
Rr(19, 47, 39, 55, 2, (30, 30, 40)); Rr(25, 41, 33, 61, 2, (30, 30, 40))
C(29, 51, 2, (60, 60, 72))
# select / start
Rr(50, 52, 61, 55, 1.5, (24, 24, 30)); Rr(69, 52, 80, 55, 1.5, (24, 24, 30))
# two buttons, teal and amber
C(98, 55, 6, (20, 20, 28)); C(97, 54, 5.5, (0, 170, 170))
C(111, 47, 6, (20, 20, 28)); C(110, 46, 5.5, (230, 160, 20))
# cable
d.line([(65 * S, 28 * S), (65 * S, 14 * S), (80 * S, 6 * S)], fill=(90, 90, 110), width=2 * S)
# the name
try: f = ImageFont.load_default(size=26 * S)
except TypeError: f = ImageFont.load_default()
try: f2 = ImageFont.load_default(size=10 * S)
except TypeError: f2 = f
d.text((136 * S, 30 * S), "NES", font=f, fill=(250, 250, 250))
d.text((137 * S, 62 * S), "8-bit console core", font=f2, fill=(150, 200, 230))
im2 = im.resize((W, H), Image.BOX)
im2 = im2.quantize(colors=60, dither=Image.Dither.NONE).convert("RGB")
im2.save(sys.argv[1])
print("wrote", sys.argv[1])
