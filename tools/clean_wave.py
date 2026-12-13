"""Removes the pale "ghost leg" under the raised paw in the greeting row of fixed_greeting.png.
Builds one clean sitting body (frame 1 with its paw-at-chest area filled from frame 0's chest fur)
and blends it into frames 2-5 below the shoulder, so the raised arm comes out of the shoulder.
Usage: python3 tools/clean_wave.py fixed_greeting.png fixed_greeting_clean.png preview.png
"""
import sys, numpy as np
from PIL import Image
from scipy import ndimage
src, dst, preview = sys.argv[1:4]
im = np.array(Image.open(src).convert("RGBA")).astype(np.float32)
Y0, H, W = 1330, 290, 300
xs = [150, 469, 790, 1110, 1430, 1746, 2068]  # left edge of each greeting sprite

def crop(i, dx=0, dy=0):
    x = xs[i] - 20 + dx
    return im[Y0 + dy:Y0 + dy + H, x:x + W].copy()

def align(i, ref, rows, rng=30):
    best = max((-np.abs(crop(i, dx, dy)[rows] - ref[rows]).mean(), dx, dy)
               for dx in range(-rng, rng + 1) for dy in range(-4, 5))
    return best[1], best[2]

def blend(a, b, w):
    """w=0 -> a, w=1 -> b, premultiplied so edges stay clean."""
    pa, pb = a[..., 3:4] / 255, b[..., 3:4] / 255
    al = pa * (1 - w) + pb * w
    col = a[..., :3] * pa * (1 - w) + b[..., :3] * pb * w
    return np.concatenate([np.where(al > 0, col / np.maximum(al, 1e-6), 0), al * 255], -1)

# 1. clean body: frame 1, with its paw at the chest replaced by frame 0's chest fur
body = crop(1)
f0 = crop(0, *align(0, body, slice(20, 140)))
lum = body[..., :3].mean(-1)
paw = np.zeros((H, W), bool)
paw[140:212, 85:185] = (lum[140:212, 85:185] < 120) & (body[140:212, 85:185, 3] > 128)
paw = ndimage.binary_closing(paw, iterations=3)
paw = ndimage.binary_fill_holes(paw)
paw = ndimage.binary_dilation(paw, iterations=4)
wp = ndimage.gaussian_filter(paw.astype(np.float32), 2.5)[..., None]
body = blend(body, f0, np.clip(wp * 1.6, 0, 1))

# 2. frames 2-5: keep the frame above the shoulder, the clean body below it
CUT0, CUT1 = 128, 150
for i in [2, 3, 4, 5]:
    dx, dy = align(i, body, slice(215, 285))
    print("frame", i, "shift", dx, dy)
    cur = crop(i, dx, dy)
    w = np.clip((np.arange(H) - CUT0) / (CUT1 - CUT0), 0, 1)[:, None, None]
    # keep the raised arm where it sticks out past the body's outline
    outside = (body[..., 3] < 60) & (cur[..., 3] > 60)
    arm_zone = np.zeros((H, W), bool); arm_zone[:165, :130] = True  # the raised arm is up and to the left
    outside &= arm_zone
    w = np.where(outside[..., None], 0, w)
    x = xs[i] - 20 + dx
    im[Y0 + dy:Y0 + dy + H, x:x + W] = blend(cur, body, w)

Image.fromarray(np.clip(im, 0, 255).astype(np.uint8)).save(dst)
res = Image.open(dst).convert("RGBA")
tiles = []
for i in range(0, 7):
    c = res.crop((xs[i] - 40, 1320, xs[i] + 280, 1620))
    bg = Image.new("RGBA", c.size, (200, 220, 255, 255)); bg.alpha_composite(c); tiles.append(bg)
o = Image.new("RGBA", (sum(t.width for t in tiles), tiles[0].height))
for k, t in enumerate(tiles): o.paste(t, (k * t.width, 0))
o.save(preview)
