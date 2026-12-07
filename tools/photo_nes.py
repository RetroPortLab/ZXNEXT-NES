# NESNext cores-screen picture from Mike's photo: the console cut out of its
# white background, the lettering removed, on SNESNext's background.
#   python3 tools/photo_nes.py photo.jpg assets/core_nes.png
#   python3 tools/mknxi.py assets/core_nes.png sdcard/machines/nes/core.nxi
import sys, numpy as np, cv2
from PIL import Image
src, dst = sys.argv[1], sys.argv[2]
im = np.array(Image.open(src).convert('RGB')).astype(np.int16)
h, w, _ = im.shape
# background: near-white connected to the border
white = (im.min(axis=2) >= 240).astype(np.uint8)
n, lab = cv2.connectedComponents(white, connectivity=4)
border = set(lab[0, :]) | set(lab[-1, :]) | set(lab[:, 0]) | set(lab[:, -1])
bg = np.isin(lab, [l for l in border if l != 0] + [-1]) & (white == 1)
fg = (~bg).astype(np.uint8)
fg = cv2.morphologyEx(fg, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
# keep the biggest piece (the console)
n, lab, st, _ = cv2.connectedComponentsWithStats(fg)
k = 1 + np.argmax(st[1:, cv2.CC_STAT_AREA])
fg = (lab == k).astype(np.uint8)
# lettering: the red print (name, "1" "2", the buttons' words), widened a little
r, g, b = im[..., 0], im[..., 1], im[..., 2]
red = ((r - g > 35) & (r - b > 35)).astype(np.uint8)
txt = cv2.dilate(red, np.ones((5, 5), np.uint8), iterations=2) & fg
img8 = im.astype(np.uint8)
img8 = cv2.inpaint(img8, txt * 255, 7, cv2.INPAINT_TELEA)
x, y, bw, bh = cv2.boundingRect(fg)
crop = Image.fromarray(img8[y:y + bh, x:x + bw])
mask = Image.fromarray(fg[y:y + bh, x:x + bw] * 255)
# into 258 x 108 on the SNES picture's background
W, H = 258, 108
th = 104
tw = round(bw * th / bh)
crop = crop.resize((tw, th), Image.LANCZOS)
mask = mask.resize((tw, th), Image.LANCZOS).point(lambda v: 255 if v >= 128 else 0)
out = Image.new('RGB', (W, H), (36, 36, 109))
out.paste((0, 0, 73), (0, 84, W, H))
# the console is grey: made neutral, then dithered to the Next's 9-bit
# colours (8 greys), which keeps its shading without tints or bands
crop = crop.convert('L').convert('RGB')
out.paste(crop, ((W - tw) // 2, (H - th) // 2), mask)
lv = lambda k: round(k * 255 / 7)
cols = [(lv(k), lv(k), lv(k)) for k in range(8)] + [(36, 36, 109), (0, 0, 73)]
pal = Image.new('P', (1, 1))
pal.putpalette(sum(cols, ()) + (0, 0, 0) * (256 - len(cols)))
out = out.quantize(palette=pal, dither=Image.Dither.FLOYDSTEINBERG).convert('RGB')
out.save(dst)
print(dst, tw, th)
