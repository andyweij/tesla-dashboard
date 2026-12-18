"""Builds the dashboard backgrounds shown while there is no route, from the owner's pictures.

    python3 Checks/build_backdrop.py <bamboo house picture> <city wall picture>

Both pictures are 1125 x 2000.
- Bamboo house: used as it is in light mode. Dark mode gets a dimmed, slightly cooler night version in
  which the lanterns and lit windows keep their glow. HomeBackdrop in JourneyView.swift places the
  meditating figure at Backdrop.bamboo's seat, on the stone path in front of the house.
- City wall: a night picture with Chen Ping'an already standing on the wall; the same in both modes (the
  dashboard switches to dark while it shows).
Output in Assets.xcassets: HomeBackdrop (light and dark), WallBackdrop.
"""
import json, sys
from pathlib import Path
import numpy as np
from PIL import Image

ASSETS = Path(__file__).resolve().parent.parent / 'ModelYDash/Assets.xcassets'
DARK = {'appearances': [{'appearance': 'luminosity', 'value': 'dark'}]}


def write(name, images):
    folder = ASSETS / f'{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob('*.jpg'):
        old.unlink()
    entries = []
    for filename, picture, dark in images:
        picture.save(folder / filename, quality=85, optimize=True)
        entries.append({'idiom': 'universal', 'filename': filename, **(DARK if dark else {})})
    info = {'images': entries, 'info': {'author': 'xcode', 'version': 1}}
    (folder / 'Contents.json').write_text(json.dumps(info, indent=2) + '\n')


bamboo = Image.open(sys.argv[1]).convert('RGB')
assert bamboo.size == (1125, 2000), bamboo.size
a = np.asarray(bamboo).astype(float)
glow = np.clip((a[..., 0] - a[..., 2] - 40) / 60, 0, 1) * np.clip((a[..., 0] - 170) / 60, 0, 1)
night = a * np.array([0.30, 0.31, 0.36]) + np.array([12, 12, 14])
night = night * (1 - glow[..., None]) + a * 0.95 * glow[..., None]
write('HomeBackdrop', [('HomeBackdrop.jpg', bamboo, False),
                       ('HomeBackdrop-dark.jpg', Image.fromarray(np.clip(night, 0, 255).astype('uint8')), True)])

wall = Image.open(sys.argv[2]).convert('RGB')
assert wall.size == (1125, 2000), wall.size
write('WallBackdrop', [('WallBackdrop.jpg', wall, False)])
