"""Builds the dashboard background shown while there is no route, from the owner's bamboo-house picture.

    python3 Checks/build_backdrop.py <bamboo house picture>

The picture is 1125 x 2000 and is used as it is in light mode. Dark mode gets a dimmed, slightly cooler
night version in which the lanterns and lit windows keep their glow. HomeBackdrop in JourneyView.swift
places the meditating figure at HomeBackdrop.seat, on the stones in front of the house.
Output in Assets.xcassets: HomeBackdrop (light and dark).
"""
import json, sys
from pathlib import Path
import numpy as np
from PIL import Image

folder = Path(__file__).resolve().parent.parent / 'ModelYDash/Assets.xcassets/HomeBackdrop.imageset'
picture = Image.open(sys.argv[1]).convert('RGB')
assert picture.size == (1125, 2000), picture.size
a = np.asarray(picture).astype(float)
glow = np.clip((a[..., 0] - a[..., 2] - 40) / 60, 0, 1) * np.clip((a[..., 0] - 170) / 60, 0, 1)
night = a * np.array([0.30, 0.31, 0.36]) + np.array([12, 12, 14])
night = night * (1 - glow[..., None]) + a * 0.95 * glow[..., None]

folder.mkdir(parents=True, exist_ok=True)
picture.save(folder / 'HomeBackdrop.jpg', quality=85, optimize=True)
Image.fromarray(np.clip(night, 0, 255).astype('uint8')).save(folder / 'HomeBackdrop-dark.jpg', quality=85, optimize=True)
dark = {'appearances': [{'appearance': 'luminosity', 'value': 'dark'}]}
info = {'images': [{'idiom': 'universal', 'filename': 'HomeBackdrop.jpg'},
                   {'idiom': 'universal', 'filename': 'HomeBackdrop-dark.jpg', **dark}],
        'info': {'author': 'xcode', 'version': 1}}
(folder / 'Contents.json').write_text(json.dumps(info, indent=2) + '\n')
