"""Builds Chen Ping'an (in red), who travels the scroll when the city-wall background is chosen, from the owner's pictures.

    python3 Checks/build_hero.py <standing> <meditating> <riding a sword>

Each picture is a square with a transparent background; the white sticker border round the figure is
removed. The figure is cut to its bounds and scaled to
360 px high. In the third picture he faces right but the sword under his feet points left, so that sword and its
glow are taken out and 十五 (from build_swords.py, run that first) is laid along the same line with its
tip to the right: he flies towards the destination face and sword first (the app mirrors it on the way home).
Output in Assets.xcassets: HeroStanding, HeroSeated, HeroFlying.
"""
import json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageOps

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


# The sword under his feet in the third picture: tip and pommel, in its pixels.
TIP, POMMEL = (192, 1850), (1633, 1283)
# His boots, which stand on the blade and are kept.
BOOTS = [[(625, 1405), (785, 1405), (780, 1600), (765, 1675), (640, 1685), (622, 1640)],
         [(1115, 1245), (1305, 1245), (1305, 1482), (1190, 1495), (1105, 1455)]]


def reforge(picture):
    """Takes out the left-pointing sword and its glow, and lays 十五 along the same line, tip right."""
    a = np.asarray(picture).astype(float)
    h, w = a.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w]
    length = math.hypot(POMMEL[0] - TIP[0], POMMEL[1] - TIP[1])
    u = ((POMMEL[0] - TIP[0]) / length, (POMMEL[1] - TIP[1]) / length)
    along = (xx - TIP[0]) * u[0] + (yy - TIP[1]) * u[1]
    # Positive below the blade.
    across = (xx - TIP[0]) * -u[1] + (yy - TIP[1]) * u[0]
    above = np.where((along > 1000) & (along < 1350), -115, -58)
    above = np.where(along > length - 60, -160, above)
    zone = (along > -80) & (along < length + 420) & (across > above) & (across < 420)
    boots = Image.new('L', (w, h))
    for outline in BOOTS:
        ImageDraw.Draw(boots).polygon(outline, fill=255)
    zone &= np.asarray(boots) == 0
    soft = np.asarray(Image.fromarray((zone * 255).astype('uint8')).filter(ImageFilter.GaussianBlur(3))) / 255
    a[..., 3] *= 1 - soft
    figure = Image.fromarray(a.astype('uint8'), 'RGBA')

    sword = Image.open(ASSETS / 'SwordShiwu.imageset/SwordShiwu.png').convert('RGBA')
    # The asset is cut 1.12 times the blade's length; tip right, centred.
    scale = length * 1.12 / sword.width
    sword = sword.resize((round(sword.width * scale), round(sword.height * scale)), Image.LANCZOS)
    sword = sword.rotate(-math.degrees(math.atan2(u[1], u[0])), resample=Image.BICUBIC, expand=True)
    middle = ((TIP[0] + POMMEL[0]) / 2, (TIP[1] + POMMEL[1]) / 2)
    out = Image.new('RGBA', (w, h))
    out.alpha_composite(sword, (round(middle[0] - sword.width / 2), round(middle[1] - sword.height / 2)))
    out.alpha_composite(figure)
    return out


for name, path, mirror in [('HeroStanding', sys.argv[1], False), ('HeroSeated', sys.argv[2], False),
                           ('HeroFlying', sys.argv[3], False)]:
    picture = unstick(Image.open(path).convert('RGBA'))
    if name == 'HeroFlying':
        picture = reforge(picture)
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
