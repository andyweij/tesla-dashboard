"""Builds Chen Ping'an (in red), who travels the scroll when the city-wall background is chosen, from the owner's pictures.

    python3 Checks/build_hero.py <standing> <meditating> <riding a sword>

Each picture is a square with a transparent background; the white sticker border round the figure is
removed. The figure is cut to its bounds and scaled to
360 px high. In the third picture he faces right with the sword's tip trailing behind, so it is used as it
is to fly towards the destination (the app mirrors it on the way home).
Output in Assets.xcassets: HeroStanding, HeroSeated, HeroFlying.
"""
import json, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter, ImageOps

ASSETS = Path(__file__).resolve().parent.parent / 'ModelYDash/Assets.xcassets'

def unstick(picture):
    """Removes the white sticker border: near-white pixels reachable from the transparent outside."""
    a = np.asarray(picture).astype(float)
    rgb, alpha = a[..., :3], a[..., 3]
    whitish = (rgb.min(2) > 196) & (rgb.max(2) - rgb.min(2) < 24)
    # Grow the transparent outside into the white border, one pixel at a time.
    outside = alpha <= 12
    while True:
        grown = outside.copy()
        grown[1:] |= outside[:-1]
        grown[:-1] |= outside[1:]
        grown[:, 1:] |= outside[:, :-1]
        grown[:, :-1] |= outside[:, 1:]
        grown &= outside | whitish
        if (grown == outside).all():
            break
        outside = grown
    # A soft edge: a pixel or two of fade where the border was.
    keep = np.asarray(Image.fromarray(((~outside) * 255).astype('uint8')).filter(ImageFilter.GaussianBlur(1.2))) / 255
    alpha = alpha * np.clip((keep - 0.25) / 0.5, 0, 1)
    return Image.fromarray(np.dstack([rgb, alpha]).astype('uint8'), 'RGBA')


for name, path, mirror in [('HeroStanding', sys.argv[1], False), ('HeroSeated', sys.argv[2], False),
                           ('HeroFlying', sys.argv[3], False)]:
    picture = unstick(Image.open(path).convert('RGBA'))
    alpha = np.asarray(picture)[..., 3]
    ys, xs = np.nonzero(alpha > 12)
    picture = picture.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))
    if mirror:
        picture = ImageOps.mirror(picture)
    picture = picture.resize((round(picture.width * 360 / picture.height), 360), Image.LANCZOS)
    folder = ASSETS / f'{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    picture.save(folder / f'{name}.png', optimize=True)
    info = {'images': [{'idiom': 'universal', 'filename': f'{name}.png'}], 'info': {'author': 'xcode', 'version': 1}}
    (folder / 'Contents.json').write_text(json.dumps(info, indent=2) + '\n')
    print(name, picture.size)
