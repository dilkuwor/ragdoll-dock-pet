#!/usr/bin/env python3
"""Cut April's sprite sheet into clean, equally sized, registered frames.

Every output frame has the same canvas size, the cat's feet on the bottom edge, and her body
registered (by matching the body shape between frames), so the app can draw every frame at the
same spot without the cat sliding around. The soft glow baked into the sheet's alpha is removed.
Usage: python3 extract_frames.py <main_sheet.png> <wave_sheet.png> <out_dir>
The main sheet has 8 rows (ROWS); the wave sheet's last row holds the paw wave.
"""
import json, sys, os
import numpy as np
from PIL import Image
from scipy import ndimage

ROWS = ["sit", "walk", "run", "sitdown", "groom", "liedown", "sleep", "stretch"]
EXTRA = "wave"  # last row of the second sheet
LOOP_ROWS = {"sit", "walk", "run", "groom", "sleep"}  # align every frame to frame 0
# how each row is placed relative to an already placed frame: row -> (its frame, other row, other frame)
LINKS = [("sitdown", 0, None, None), ("walk", 0, "sitdown", 0), ("run", 0, "walk", 0),
         ("sit", 0, "sitdown", 3), ("groom", 0, "sitdown", 3), ("liedown", 0, "sitdown", 3),
         ("sleep", 1, "liedown", 6), ("stretch", 0, "liedown", 6), ("wave", 0, "sit", 0)]
CANVAS_H, PAD = 150, 6
CUT_H = 200  # taller work canvas so big sprites aren't clipped before rescaling
WORK_W = 400

sheet, wave_sheet, out = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(out, exist_ok=True)

def cut_sheet(path, cut_h=CUT_H, work_w=WORK_W):
    """Return the sheet's rows, each a list of frames on a cut_h x work_w work canvas (feet on the bottom)."""
    im = np.array(Image.open(path).convert("RGBA")).astype(np.float32)
    a = im[:, :, 3]
    mask = ndimage.binary_opening(a > 200, iterations=1)
    lab, n = ndimage.label(mask)
    objs = ndimage.find_objects(lab)
    sizes = ndimage.sum(mask, lab, range(1, n + 1))
    sprites = [(i + 1, o) for i, (o, s) in enumerate(zip(objs, sizes)) if s > 800]
    sprites.sort(key=lambda t: (t[1][0].start + t[1][0].stop) / 2)
    rows, cur = [], []
    for sp in sprites:
        cy = (sp[1][0].start + sp[1][0].stop) / 2
        if cur and cy - (cur[-1][1][0].start + cur[-1][1][0].stop) / 2 > 60:
            rows.append(cur); cur = []
        cur.append(sp)
    rows.append(cur)
    alpha = np.clip((a - 150) / (235 - 150), 0, 1)  # drops the glow, keeps the cat solid
    result = []
    for row in rows:
        row.sort(key=lambda t: t[1][1].start)
        bottom = max(o[0].stop for _, o in row)
        frames = []
        for lbl, o in row:
            comp = ndimage.binary_dilation(lab == lbl, iterations=3)
            cx = (o[1].start + o[1].stop) // 2
            x0, y0 = cx - work_w // 2, bottom + 2 - cut_h
            f = np.zeros((cut_h, work_w, 4), np.float32)
            ys = slice(max(y0, 0), y0 + cut_h)
            xs = slice(max(x0, 0), min(x0 + work_w, im.shape[1]))
            sub = im[ys, xs].copy()
            sub[:, :, 3] = alpha[ys, xs] * comp[ys, xs] * 255
            f[ys.start - y0: ys.start - y0 + sub.shape[0], xs.start - x0: xs.start - x0 + sub.shape[1]] = sub
            frames.append(f)
        result.append(frames)
    return result

main_rows = cut_sheet(sheet)
assert len(main_rows) == len(ROWS), f"expected {len(ROWS)} rows, got {len(main_rows)}"
cut = dict(zip(ROWS, main_rows))

def height(f):
    r = np.where(f[:, :, 3].max(axis=1) > 128)[0]
    return r.max() - r.min() + 1

def rescale(f, k):
    """Scale a frame by k onto the standard work canvas, keeping feet on the bottom and the centre fixed."""
    img = Image.fromarray(f.astype(np.uint8))
    w, h = round(f.shape[1] * k), round(f.shape[0] * k)
    img = img.resize((w, h), Image.LANCZOS)
    out = Image.new("RGBA", (WORK_W, CUT_H))
    out.paste(img, ((WORK_W - w) // 2, CUT_H - h))
    return np.array(out).astype(np.float32)

# the wave sheet may be drawn much bigger: cut it on a large canvas so nothing is clipped before scaling
wave = cut_sheet(wave_sheet, cut_h=2 * CUT_H, work_w=2 * WORK_W)[-1]
k = height(cut["sit"][0]) / height(wave[0])  # scale the wave to the sit pose's size
print("wave scale", round(k, 3))
cut[EXTRA] = [rescale(f, k) for f in wave]
# the sheet draws the walk and run rows smaller than the other poses: scale them up so her size
# stays the same (measured by matching her side-view head against the standing sitdown frame)
ROW_SCALE = {"walk": 1.17, "run": 1.27}
for name, s in ROW_SCALE.items():
    cut[name] = [rescale(f, s) for f in cut[name]]
for name in cut:  # crop the work canvas back to the final height
    cut[name] = [f[CUT_H - CANVAS_H:] for f in cut[name]]
    for f in cut[name]:
        assert f[:, :, 3].max(axis=1)[0] == 0 or name == EXTRA, f"{name} clipped at the top"
ROWS = ROWS + [EXTRA]

def body(f):
    # weight the core of the body more than thin legs and tail tips
    m = f[:, :, 3] / 255.0
    return ndimage.uniform_filter(m, 9)

def best_dx(ref, mov, rng=70):
    """dx that, added to `mov`, makes it overlap `ref` best."""
    A, B = body(ref), body(mov)
    best, bdx = -1, 0
    for dx in range(-rng, rng + 1):
        Bs = np.roll(B, dx, axis=1)
        s = np.minimum(A, Bs).sum() / (np.maximum(A, Bs).sum() + 1e-6)
        if s > best: best, bdx = s, dx
    return bdx

# 2. offsets inside each row
off = {}
for name in ROWS:
    fr = cut[name]; o = [0]
    for i in range(1, len(fr)):
        if name in LOOP_ROWS: o.append(best_dx(fr[0], fr[i]))
        else: o.append(o[-1] + best_dx(fr[i - 1], fr[i]))
    off[name] = o

# 3. place rows relative to each other
shift = {}
for name, i, other, j in LINKS:
    if other is None:
        shift[name] = -off[name][i]
    else:
        ref = np.roll(cut[other][j], shift[other] + off[other][j], axis=1)
        mov = np.roll(cut[name][i], off[name][i], axis=1)
        shift[name] = best_dx(ref, mov) 

# 4. final canvas: symmetric around the anchor (work-canvas centre)
placed = {n: [np.roll(f, shift[n] + off[n][k], axis=1) for k, f in enumerate(cut[n])] for n in ROWS}
half = 0
for n in ROWS:
    for f in placed[n]:
        cols = np.where(f[:, :, 3].max(axis=0) > 0)[0]
        half = int(max(half, WORK_W // 2 - cols.min(), cols.max() - WORK_W // 2 + 1))
half += PAD
W = 2 * half
meta = {"canvas": [W, CANVAS_H], "animations": {}}
for n in ROWS:
    for k, f in enumerate(placed[n]):
        c = f[:, WORK_W // 2 - half: WORK_W // 2 + half]
        Image.fromarray(c.astype(np.uint8)).save(f"{out}/{n}_{k}.png")
    meta["animations"][n] = len(placed[n])
    print(n, "offsets", [shift[n] + o for o in off[n]])
with open(f"{out}/frames.json", "w") as fh:
    json.dump(meta, fh, indent=1)
print("canvas", W, CANVAS_H)
