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

for (name, pommel, tip), path in zip(SWORDS, sys.argv[1:5]):
    picture = Image.open(path).convert('RGBA')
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
    cut = turned.crop(box).resize((WIDTH, WIDTH * 3 // 7), Image.LANCZOS)
    a = np.asarray(cut).astype(float)
    h = a.shape[0]
    edge = np.clip(np.minimum(np.arange(h), h - 1 - np.arange(h)) / (h * 0.24), 0, 1)
    a[..., 3] *= edge[:, None]
    folder = ASSETS / f'{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    Image.fromarray(a.astype('uint8'), 'RGBA').save(folder / f'{name}.png', optimize=True)
    info = {'images': [{'idiom': 'universal', 'filename': f'{name}.png'}], 'info': {'author': 'xcode', 'version': 1}}
    (folder / 'Contents.json').write_text(json.dumps(info, indent=2) + '\n')
