"""Builds the flying swords that circle the figure while it waits on the way, from the owner's pictures.

    python3 Checks/build_swords.py <初一> <十五> <籠中雀> <fourth sword>

Each picture has a transparent background and the sword lying diagonally. Each sword is turned so its
tip points right, cut to its length plus a little, and to 3/7 of that in height, with the top and bottom
of whatever swirls round it faded out. JourneyView draws them along their flight, tip first.
Output in Assets.xcassets: SwordChuyi, SwordShiwu, SwordCage, SwordSilver.
"""
import json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image

ASSETS = Path(__file__).resolve().parent.parent / 'ModelYDash/Assets.xcassets'
WIDTH = 420
# Pommel and tip in each picture, in its own pixels.
SWORDS = [('SwordChuyi', (930, 290), (100, 1030)), ('SwordShiwu', (276, 1409), (1773, 218)),
          ('SwordCage', (1664, 198), (312, 1830)), ('SwordSilver', (1240, 165), (245, 1375))]

def cut(picture, pommel, tip):
    """The sword turned tip-right about its middle and cut out, at WIDTH; also the blade's direction
    and the cut's length and height in the picture's pixels."""
    dx, dy = tip[0] - pommel[0], tip[1] - pommel[1]
    angle = math.degrees(math.atan2(dy, dx))
    centre = ((pommel[0] + tip[0]) / 2, (pommel[1] + tip[1]) / 2)
    # Turned about the sword's middle, which then sits at the picture's centre.
    turned = picture.rotate(angle, resample=Image.BICUBIC, center=centre,
                            translate=(picture.width / 2 - centre[0], picture.height / 2 - centre[1]))
    length = math.hypot(dx, dy) * 1.12
    height = length * 3 / 7
    cx, cy = picture.width / 2, picture.height / 2
    box = (round(cx - length / 2), round(cy - height / 2), round(cx + length / 2), round(cy + height / 2))
    return turned.crop(box).resize((WIDTH, WIDTH * 3 // 7), Image.LANCZOS), centre, (dx, dy), length


def straighten(picture, pommel, tip):
    """The pommel and tip read off a picture are a little off: find the blade (its solid pixels) in the
    cut and move both ends onto it, so the blade runs level through the middle."""
    for _ in range(3):
        image, centre, (dx, dy), length = cut(picture, pommel, tip)
        alpha = np.asarray(image)[..., 3]
        xs = np.arange(int(WIDTH * 0.2), int(WIDTH * 0.8), 8)
        ys = [np.median(np.nonzero(alpha[:, x] > 230)[0]) if (alpha[:, x] > 230).any() else np.nan for x in xs]
        ok = ~np.isnan(ys)
        slope, offset = np.polyfit(xs[ok], np.array(ys)[ok], 1)
        scale = length / WIDTH
        u = (dx / math.hypot(dx, dy), dy / math.hypot(dx, dy))
        n = (-u[1], u[0])
        def back(x):
            along, across = (x - WIDTH / 2) * scale, (slope * x + offset - alpha.shape[0] / 2) * scale
            return (centre[0] + along * u[0] + across * n[0], centre[1] + along * u[1] + across * n[1])
        # The two ends, as far apart as before.
        half = WIDTH / 2 / 1.12
        pommel, tip = back(WIDTH / 2 - half), back(WIDTH / 2 + half)
    return pommel, tip


for (name, pommel, tip), path in zip(SWORDS, sys.argv[1:5]):
    picture = Image.open(path).convert('RGBA')
    # 初一's ink wash is as solid as its blade, so its ends are taken as read.
    if name != 'SwordChuyi':
        pommel, tip = straighten(picture, pommel, tip)
    cut_, _, _, _ = cut(picture, pommel, tip)
    a = np.asarray(cut_).astype(float)
    h = a.shape[0]
    edge = np.clip(np.minimum(np.arange(h), h - 1 - np.arange(h)) / (h * 0.24), 0, 1)
    a[..., 3] *= edge[:, None]
    folder = ASSETS / f'{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    Image.fromarray(a.astype('uint8'), 'RGBA').save(folder / f'{name}.png', optimize=True)
    info = {'images': [{'idiom': 'universal', 'filename': f'{name}.png'}], 'info': {'author': 'xcode', 'version': 1}}
    (folder / 'Contents.json').write_text(json.dumps(info, indent=2) + '\n')
