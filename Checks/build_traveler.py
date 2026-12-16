"""Builds the walking-figure sprite sheet from the owner's sticker files.

    python3 Checks/build_traveler.py <sticker folder>

The stickers have a fist salute and a horse-stance punch, but no stepping feet and no bow. Those poses
are made here by bending the originals: one leg is lifted or moved at a time, and the upper body tilts.
Frame order must match `TravelerPose` in ModelYDash/JourneyView.swift.
"""
import json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image

W, H = 220, 202          # one frame; the sticker (165 wide) sits in the middle
COLS = 8
SHIFT = (W - 165) // 2
source = Path(sys.argv[1])


def load(name):
    out = Image.new('RGBA', (W, H))
    out.paste(Image.open(source / f'{name}.webp').convert('RGBA'), (SHIFT, 0))
    return out


def smooth(a, b, v):
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def sample(image, sx, sy):
    """Bilinear lookup with premultiplied alpha, so edges stay clean."""
    p = np.asarray(image).astype(float)
    p[..., :3] *= p[..., 3:] / 255
    p = np.pad(p, ((1, 2), (1, 2), (0, 0)))
    sx, sy = np.clip(sx, -1, W) + 1, np.clip(sy, -1, H) + 1
    x0, y0 = np.floor(sx).astype(int), np.floor(sy).astype(int)
    fx, fy = (sx - x0)[..., None], (sy - y0)[..., None]
    out = ((p[y0, x0] * (1 - fx) + p[y0, x0 + 1] * fx) * (1 - fy)
           + (p[y0 + 1, x0] * (1 - fx) + p[y0 + 1, x0 + 1] * fx) * fy)
    alpha = np.maximum(out[..., 3:], 1e-6)
    out[..., :3] = out[..., :3] * 255 / alpha
    return Image.fromarray(np.clip(out, 0, 255).round().astype('uint8'), 'RGBA')


def step(image, side, lift, dx=0, knee=152, ankle=177, rise=0):
    """Moves one foot (side -1 left, 1 right): the boot moves as a whole, the trouser leg bends."""
    y, x = np.mgrid[0:H, 0:W].astype(float)
    centre = SHIFT + 82
    half = smooth(-3, 3, (x - centre) * side)
    # Undo the bend: find, for each output row, the source row that lands on it.
    rows = np.arange(H, dtype=float)
    moved = rows - lift * smooth(knee, ankle, rows)
    back = np.interp(rows, moved, rows, right=H + 5)
    sy = y + half * (back[y.astype(int)] - y)
    sx = x - half * dx * smooth(knee, ankle, sy)
    return sample(image, sx, sy + rise)


def bow(image, degrees):
    """Tilts everything above the belt towards the direction of travel; the legs stay put."""
    split, pivot = 161, (SHIFT + 82, 152)
    upper, lower = image.copy(), image.copy()
    upper.paste((0, 0, 0, 0), (0, split, W, H))
    lower.paste((0, 0, 0, 0), (0, 0, W, 150))
    upper = upper.rotate(-degrees, resample=Image.BICUBIC, center=pivot)
    lower.alpha_composite(upper)
    return lower


p = {i: load(f'practice-right-{i:02d}') for i in range(1, 13)}
frames = [
    # 0-5 fist salute and bow
    p[12], p[2], p[3], bow(p[3], 8), bow(p[3], 17), load('idle-04'),
    # 6-9 stance and punch
    p[6], p[7], p[8], p[9],
    # 10-11 back foot lifts and closes in
    step(p[4], -1, 11, 5, rise=1), step(p[4], -1, 4, 12),
    # 12-13 front foot lifts and strides out
    step(p[4], 1, 11, 4, rise=1), step(p[4], 1, 5, 12),
    # 14-17 seated, breathing
    *[load(f'meditate-{i:02d}') for i in range(1, 5)],
    # 18 half stance on the way up to the final salute
    p[11],
]
rows = math.ceil(len(frames) / COLS)
sheet = Image.new('RGBA', (COLS * W, rows * H))
for i, frame in enumerate(frames):
    sheet.paste(frame, (i % COLS * W, i // COLS * H))
folder = Path(__file__).resolve().parent.parent / 'ModelYDash/Assets.xcassets/Traveler.imageset'
folder.mkdir(parents=True, exist_ok=True)
sheet.save(folder / 'Traveler.png', optimize=True)
(folder / 'Contents.json').write_text(json.dumps(
    {'images': [{'idiom': 'universal', 'filename': 'Traveler.png'}], 'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')
print(len(frames), 'frames', sheet.size)
