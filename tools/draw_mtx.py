"""Draw the Memotech MTX512 for the Next's cores screen (258 x 108): the long
black brushed-aluminium case seen from the front and above, the main
keyboard, the cursor/number keypad at the right, the function keys along
the top of it.  No logos.
   python3 tools/draw_mtx.py assets/core_mtx.png
   python3 tools/mknxi.py assets/core_mtx.png sdcard/machines/memotech/core.nxi"""
import sys
from PIL import Image, ImageDraw
S = 4; W, H = 258, 108
BG = (36, 36, 72); FLOOR = (0, 0, 40)
CASE = (36, 36, 36); CASE_HI = (73, 73, 73); EDGE = (109, 109, 109); FRONT = (18, 18, 18)
KEY = (16, 16, 16); KEY_TOP = (55, 55, 55); KEY_HI = (100, 100, 100)
RED = (182, 36, 36); LEGEND = (219, 219, 219)
im = Image.new("RGB", (W * S, H * S), BG)
d = ImageDraw.Draw(im)
d.rectangle([0, 84 * S, W * S, H * S], fill=FLOOR)

# the case: a wedge, the top a trapezium (wider at the front), a thin front face
def P(pts, c): d.polygon([(x * S, y * S) for x, y in pts], fill=c)
def R(x0, y0, x1, y1, c): d.rectangle([x0 * S, y0 * S, x1 * S - 1, y1 * S - 1], fill=c)
P([(6, 90), (252, 90), (246, 94), (12, 94)], (0, 0, 20))          # shadow
P([(22, 22), (236, 22), (252, 78), (6, 78)], CASE)                  # top
P([(6, 78), (252, 78), (252, 88), (6, 88)], FRONT)                  # front face
d.line([(6 * S, 78 * S), (252 * S, 78 * S)], fill=EDGE, width=S)
d.line([(22 * S, 22 * S), (236 * S, 22 * S)], fill=EDGE, width=S)
# brushed aluminium: fine light streaks along the case
for i in range(0, 56 * S, 3):
    y = 22 * S + i
    t = i / (56 * S)
    x0 = (22 - 16 * t) * S; x1 = (236 + 16 * t) * S
    d.line([(x0, y), (x1, y)], fill=CASE_HI if (i // 3) % 5 == 0 else CASE, width=1)
# the red stripe along the back edge
P([(24, 24), (234, 24), (235, 27), (23, 27)], RED)

# keys: rows of the main keyboard and the keypad, in perspective
def key_row(y0, y1, x_start, x_end, n, gap=1.0, wide=None):
    t0 = (y0 - 22) / 56; t1 = (y1 - 22) / 56
    def xl(t, x): return x + (x - 129) * 0.15 * t          # wider towards the front
    w = (x_end - x_start - gap * (n - 1)) / (sum(wide) if wide else n)
    x = x_start
    for k in range(n):
        ww = w * (wide[k] if wide else 1)
        a, b = xl(t0, x), xl(t0, x + ww)
        c, e = xl(t1, x + ww), xl(t1, x)
        P([(a, y0), (b, y0), (c, y1), (e, y1)], KEY)
        P([(a + 0.6, y0 + 0.4), (b - 0.6, y0 + 0.4), (c - 1.0, y1 - 1.4), (e + 1.0, y1 - 1.4)], KEY_TOP)
        d.line([((a + 0.6) * S, (y0 + 0.5) * S), ((b - 0.6) * S, (y0 + 0.5) * S)], fill=KEY_HI, width=S // 2)
        x += ww + gap

key_row(33, 40, 30, 186, 14)
key_row(41, 48, 33, 186, 13)
key_row(49, 56, 35, 186, 12)
key_row(57, 64, 30, 186, 12, wide=[1.6] + [1] * 10 + [1.6])
key_row(65, 72, 58, 160, 1)                                         # space bar
# the keypad at the right: function keys (red-topped), then 4 x 3
for r, (y0, y1) in enumerate([(33, 40), (41, 48), (49, 56), (57, 64), (65, 72)]):
    key_row(y0, y1, 194, 230, 3)
im2 = im.resize((W, H), Image.BOX)
im2 = im2.quantize(colors=48, dither=Image.Dither.NONE).convert("RGB")
im2.save(sys.argv[1])
print("wrote", sys.argv[1])
