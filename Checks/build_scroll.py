"""Builds the ink scroll behind the journey progress from the owner's two pictures.

    python3 Checks/build_scroll.py <bamboo house picture> <Sword Qi wall picture>

Both pictures are 856 x 1522. The house (start, left) and the wall (destination, right) are cut out,
mirrored and set into a generated ink landscape; the characters carved in the wall are turned back so
they stay readable. Output in Assets.xcassets: JourneyScene (the painting, light and dark) and
JourneyRoad (alpha only, the inked road, revealed as the trip advances and tinted by the app).
ROAD must match `JourneyRoad.points` in ModelYDash/Journey.swift.
"""
import json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

W, H = 2160, 700
ROAD = [(0.00,0.93),(0.10,0.885),(0.24,0.90),(0.38,0.86),(0.50,0.90),(0.64,0.87),(0.80,0.885),(1.00,0.90)]
rng = np.random.default_rng(11)
X, Y = np.meshgrid(np.arange(W) / W, np.arange(H) / H)


def smooth(a, b, v):
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def noise(nx, ny, octaves=4):
    total, weight = np.zeros((H, W)), 0
    for o in range(octaves):
        k = 2 ** o
        grid = rng.random((max(2, ny * k), max(2, nx * k))).astype('float32')
        layer = np.asarray(Image.fromarray(grid).resize((W, H), Image.BICUBIC))
        total += layer / k
        weight += 1 / k
    return np.clip(total / weight, 0, 1)


def curve(points, x):
    y = np.zeros_like(x)
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        inside = (x >= x0) & (x <= x1)
        y = np.where(inside, y0 + (y1 - y0) * smooth(x0, x1, x), y)
    return y


def imageset(name, files, template=False):
    """files: list of (suffix, image, appearance or None)."""
    folder = Path(__file__).resolve().parent.parent / f'ModelYDash/Assets.xcassets/{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for suffix, image, appearance in files:
        file = f'{name}{suffix}.' + ('png' if image.mode == 'RGBA' else 'jpg')
        image.save(folder / file, optimize=True, **({} if image.mode == 'RGBA' else {'quality': 92}))
        entry = {'idiom': 'universal', 'filename': file}
        if appearance:
            entry['appearances'] = [{'appearance': 'luminosity', 'value': appearance}]
        images.append(entry)
    info = {'images': images, 'info': {'author': 'xcode', 'version': 1}}
    if template:
        info['properties'] = {'template-rendering-intent': 'template'}
    (folder / 'Contents.json').write_text(json.dumps(info, indent=2) + '\n')


def alpha_layer(a):
    out = np.zeros((H, W, 4))
    out[..., 3] = np.clip(a, 0, 1) * 255
    return out


def drawing(paint, blur=1.2):
    """Shapes drawn at double size, then softened and roughened like ink on paper."""
    big = Image.new('L', (W * 2, H * 2))
    paint(ImageDraw.Draw(big))
    soft = np.asarray(big.resize((W, H), Image.LANCZOS).filter(ImageFilter.GaussianBlur(blur))) / 255
    return soft * (0.55 + 0.45 * smooth(0.25, 0.55, noise(120, 40, 2)))


road = curve(ROAD, X)
blotch, fine = noise(9, 4), noise(60, 20, 3)

# Far hills: dark along the ridge, fading into mist below.
ink = np.zeros((H, W))
for base, height, sharp, strength, seed_x, reach in [(0.50, 0.34, 7, 0.20, 0.0, 0.40), (0.62, 0.30, 11, 0.32, 0.3, 0.30)]:
    ridge = noise(sharp, 2, 5)[int(H * 0.5)]
    ridge = base - height * smooth(0.30, 0.75, ridge) * (0.55 + 0.45 * np.sin((X[0] + seed_x) * 5.2) ** 2)
    depth = Y - ridge
    body = smooth(0, 0.012, depth) * (1 - smooth(0.0, reach, depth))
    ink = np.maximum(ink, body * strength * (0.45 + 0.9 * blotch) * (0.8 + 0.4 * fine))
ink *= 1 - smooth(-0.12, -0.02, Y - road)            # the road keeps clean paper around it
ink *= 1 - 0.75 * (1 - smooth(0.18, 0.42, X)) * (1 - smooth(0.25, 0.45, Y))  # quiet corner for the text

# Dry-brush sweep under the road, streaked along its direction.
below = Y - road
streak_src = 0.6 * noise(14, 70, 2) + 0.4 * noise(40, 110, 2)
rows = np.clip((below * 1.0 + 0.2) * H, 0, H - 1).astype(int)
streak = streak_src[rows, np.arange(W)[None, :].repeat(H, 0)]
sweep = smooth(0.045, 0.075, below) * (1 - smooth(0.10, 0.42, below))
sweep *= smooth(0.40, 0.66, streak) * (0.2 + 1.1 * smooth(0.25, 0.7, blotch))
ink = np.maximum(ink, sweep * 0.50)


def trunk(d):
    def limb(x, y, angle, length, width, depth):
        steps = 9
        for i in range(steps):
            nx, ny = x + math.cos(angle) * length / steps, y - math.sin(angle) * length / steps
            w = max(1.5, width * (1 - 0.45 * i / steps))
            d.line([(x, y), (nx, ny)], fill=235, width=int(w))
            d.ellipse([nx - w / 2, ny - w / 2, nx + w / 2, ny + w / 2], fill=235)
            x, y = nx, ny
            angle += rng.normal(0, 0.13)
        if depth:
            tips.append((x / 2, y / 2))
            for turn in ((-0.75, 0.55) if depth < 3 else (-0.85, -0.1, 0.75)):
                limb(x, y, angle + turn + rng.normal(0, 0.12), length * 0.72, width * 0.55, depth - 1)
        else:
            tips.append((x / 2, y / 2))
    limb(0.455 * W * 2, 0.86 * H * 2, 1.72, H * 2 * 0.13, 26, 3)


tips = []
ink = np.maximum(ink, drawing(trunk, 0.9) * 0.62)
for bx, by, s in [(0.385, 0.20, 12), (0.41, 0.15, 9), (0.428, 0.22, 8)]:   # birds
    def bird(d, bx=bx, by=by, s=s):
        x, y = bx * W * 2, by * H * 2
        d.line([(x - 2.2 * s, y - s), (x - s, y - 1.3 * s), (x, y), (x + s, y - 1.3 * s), (x + 2.2 * s, y - s)], fill=230, width=4)
    ink = np.maximum(ink, drawing(bird, 0.6) * 0.6)
landscape = alpha_layer(ink)

# The road: two brushed banks with uneven pressure, grass ticks, and light ink between them.
width = 0.034 - 0.006 * X
pressure = noise(26, 3, 3)
edge = np.zeros((H, W))
for side, weight in ((-1, 0.8), (1, 1.2)):
    offset = np.abs(Y - road - side * width) / (0.003 + 0.016 * smooth(0.3, 0.75, pressure)) / weight
    edge = np.maximum(edge, (1 - smooth(0.55, 1.0, offset)) * (0.35 + 0.75 * fine))
lane = (1 - smooth(0.75, 1.0, np.abs(Y - road) / width)) * (0.10 + 0.22 * smooth(0.4, 0.7, streak))


def grass(d):
    for x in np.linspace(0.02, 0.97, 46) + rng.normal(0, 0.006, 46):
        side = rng.choice([-1, 1])
        y = float(curve(ROAD, np.array([x]))[0]) + side * (0.034 - 0.006 * x)
        for _ in range(rng.integers(2, 5)):
            px = (x + rng.normal(0, 0.003)) * W * 2
            d.line([(px, y * H * 2), (px + rng.normal(0, 7), (y - rng.uniform(0.02, 0.055)) * H * 2)], fill=220, width=4)


road_ink = alpha_layer(np.maximum(np.maximum(edge, lane), drawing(grass, 0.8) * 0.85))

# Colour: golden leaves and a pale red sun.
color = np.zeros((H, W, 4))
sun = np.hypot((X - 0.60) * W, (Y - 0.315) * H) / H
sun_a = (1 - smooth(0.065, 0.072, sun)) * (0.45 + 0.4 * blotch)
color[..., :3], color[..., 3] = (190, 74, 52), sun_a * 255
leaves = Image.new('RGBA', (W * 2, H * 2))
d = ImageDraw.Draw(leaves)
tones = [(203, 160, 72), (186, 138, 52), (217, 183, 104), (160, 124, 58)]
for tx, ty in tips:
    for _ in range(60):
        x, y = tx * 2 + rng.normal(0, 34), ty * 2 + rng.normal(-8, 20)
        r = rng.uniform(2.5, 8)
        d.ellipse([x - r * 1.5, y - r, x + r * 1.5, y + r], fill=(*tones[rng.integers(4)], int(rng.uniform(70, 190))))
for _ in range(14):                                  # falling leaves
    x, y = rng.uniform(0.37, 0.49) * W * 2, rng.uniform(0.45, 0.80) * H * 2
    d.ellipse([x - 7, y - 3, x + 7, y + 3], fill=(*tones[0], 170))
base = Image.fromarray(color.astype('uint8'), 'RGBA')
base.alpha_composite(leaves.resize((W, H), Image.LANCZOS))
colour = np.asarray(base).astype(float)



def place(picture, x, y):
    out = Image.new('RGBA', (W, H))
    out.alpha_composite(picture, (max(x, 0), max(y, 0)), (max(-x, 0), max(-y, 0)))
    return out


def photo(path, top, bottom):
    return np.asarray(Image.open(path).convert('RGB')).astype(float)[top:bottom]


def rgba(rgb, alpha):
    return Image.fromarray(np.dstack([np.clip(rgb, 0, 255), np.clip(alpha, 0, 1) * 255]).astype('uint8'), 'RGBA')


def bamboo_house():
    """White paper becomes transparent; inside the outline the house itself stays solid."""
    a = photo(sys.argv[1], 760, 1500)
    h, w = a.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w]
    paper = np.array([244, 243, 238.0])
    density = 1 - (a / paper).min(2)
    alpha = np.clip((np.clip(density, 0, 1) - 0.03) * 1.25, 0, 1)
    outline = [(228, 60), (432, 34), (522, 130), (470, 155), (470, 215), (545, 262), (532, 360), (380, 372), (375, 398),
               (262, 405), (170, 398), (105, 372), (122, 256), (92, 256), (95, 243), (168, 205), (172, 135), (130, 132)]
    mask = Image.new('L', (w, h))
    ImageDraw.Draw(mask).polygon([(x + 230, y + 140) for x, y in outline], fill=255)
    solid = np.asarray(mask.filter(ImageFilter.GaussianBlur(2))) / 255
    alpha = np.maximum(alpha, solid * smooth(0.05, 0.14, density))
    safe = np.maximum(alpha, 0.02)[..., None]
    rgb = np.where(alpha[..., None] > 0.02, (a - paper * (1 - alpha[..., None])) / safe, 0)
    fade = smooth(0, 90, yy) * (1 - smooth(h - 190, h - 70, yy)) * smooth(0, 60, xx) * (1 - smooth(w - 130, w - 5, xx))
    out = rgba(rgb, alpha * fade)
    # Mirrored, so the steps lead towards the road.
    return out.resize((int(w * 0.86), int(h * 0.86)), Image.LANCZOS).transpose(Image.FLIP_LEFT_RIGHT)


def sword_wall():
    """Sky cut away, foot dissolved in mist, mirrored so the wall rises towards the destination."""
    b = photo(sys.argv[2], 900, 1300)
    h, w = b.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w]
    top = np.interp(xx[0], [0, 50, 60, 110, 145, 165, 200, 272, 300, 385, 440, 480, 540, 640, 700, 790, 856],
                    [50, 58, 64, 70, 84, 84, 96, 108, 112, 128, 134, 146, 158, 160, 172, 186, 190])
    foot = np.interp(xx[0], [0, 300, 600, 856], [345, 322, 300, 285])
    alpha = smooth(-1, 4, yy - top - 4 - 6 * xx / 856) * (1 - smooth(-45, 25, yy - foot)) * (1 - smooth(w - 75, w - 4, xx))
    # Stone goes to warm ink grey; only the water keeps its colour.
    water = (smooth(8, 50, b[..., 2] - b[..., 0]) * smooth(90, 160, b[..., 2]))[..., None]
    stone = ((b.mean(2, keepdims=True) - 128) * 1.02 + 152) * np.array([1.0, 0.985, 0.95])
    rgb = np.clip(stone * (1 - water) + (b * 1.06 + 8) * water, 0, 255)
    out = rgb[:, ::-1].copy()
    # The carved names (x0, x1, y0, y1) are turned back so they stay readable.
    for x0, x1, y0, y1 in [(124, 238, 134, 268), (328, 406, 164, 274), (480, 550, 184, 268),
                           (585, 645, 189, 268), (677, 727, 194, 264), (756, 798, 197, 272)]:
        left = w - 1 - (x0 + x1) // 2 - (x1 - x0) // 2
        dx, dy = np.arange(x1 - x0), np.arange(y1 - y0)
        blend = np.outer(smooth(0, 9, dy) * smooth(0, 9, dy[::-1]), smooth(0, 9, dx) * smooth(0, 9, dx[::-1]))[..., None]
        patch = out[y0:y1, left:left + x1 - x0]
        patch[:] = patch * (1 - blend) + rgb[y0:y1, x0:x1] * blend
    return rgba(out, alpha[:, ::-1]).resize((int(w * 1.2), int(h * 1.2)), Image.LANCZOS)


def tint(layer, rgb):
    return rgba(np.ones((H, W, 3)) * rgb, layer[..., 3] / 255)


def mist(rgb):
    """A bank of paper-coloured mist along the foot of the wall."""
    grid = np.random.default_rng(3).random((8, 40)).astype('float32')
    cloud = np.asarray(Image.fromarray(grid).resize((W, H), Image.BICUBIC))
    return rgba(np.ones((H, W, 3)) * rgb, np.exp(-((Y - 0.80) / 0.06) ** 2) * smooth(0.53, 0.61, X) * np.clip(0.45 + 0.7 * cloud, 0, 1) * 0.8)


# Quieter hills behind the house and the wall.
above = 1 - smooth(0.80, 0.84, Y)
landscape[..., 3] *= 1 - 0.8 * smooth(0.62, 0.80, X) * above
landscape[..., 3] *= 1 - 0.85 * (1 - smooth(0.22, 0.32, X)) * above
colour[..., 3] *= 0.9
LIGHT = ('', (248, 244, 232), (40, 38, 36), None)
DARK = ('-dark', (42, 41, 39), (217, 209, 188), 'dark')


def night(picture):
    """The same cut-out, dimmed for dark mode."""
    dim = np.asarray(picture).astype(float)
    return rgba(dim[..., :3] * 0.72 + 18, dim[..., 3] / 255)


def scene(paper, ink_rgb, destination=None, home=None):
    """The landscape with the destination (picture, x, y) on the right and the house on the left.
    Leaving either out gives the bare landscape, used by build_pagoda.py."""
    out = Image.new('RGBA', (W, H), paper + (255,))
    faint_road = road_ink * [1, 1, 1, 0.28]
    layers = [Image.fromarray(colour.astype('uint8'), 'RGBA'), tint(landscape, ink_rgb)]
    if destination:
        layers.append(place(*destination))
    layers.append(mist(paper))
    if home:
        layers.append(place(home, -20, 90))
    layers.append(tint(faint_road, ink_rgb))
    for layer in layers:
        out.alpha_composite(layer)
    return out.convert('RGB')


if __name__ == '__main__':
    house, wall = bamboo_house(), sword_wall()
    scenes = []
    for (suffix, paper, ink_rgb, appearance), home, castle in [(LIGHT, house, wall), (DARK, night(house), wall)]:
        scenes.append((suffix, scene(paper, ink_rgb, (castle, W - castle.width + 6, 188), home), appearance))
    imageset('JourneyScene', scenes)
    imageset('JourneyRoad', [('', Image.fromarray(np.clip(road_ink, 0, 255).astype('uint8'), 'RGBA'), None)], template=True)
