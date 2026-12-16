"""Draws the ink landscape behind the journey progress (original artwork, generated from noise).

    python3 Checks/build_scroll.py

Three transparent layers in Assets.xcassets: JourneyInk (far hills, pavilion, tree trunk) and
JourneyRoad (the brushed road, revealed as the trip advances) are alpha-only and tinted by the app, so
one file serves light and dark mode; JourneyColor holds the few coloured strokes.
ROAD must match `JourneyRoad.points` in ModelYDash/Journey.swift.
"""
import json, math
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

W, H = 1440, 400
ROAD = [(0.00, 0.90), (0.18, 0.84), (0.34, 0.92), (0.52, 0.77), (0.68, 0.82), (0.86, 0.60), (1.00, 0.58)]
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


def save(name, rgba, template):
    folder = Path(__file__).resolve().parent.parent / f'ModelYDash/Assets.xcassets/{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    Image.fromarray(np.clip(rgba, 0, 255).astype('uint8'), 'RGBA').save(folder / f'{name}.png', optimize=True)
    info = {'images': [{'idiom': 'universal', 'filename': f'{name}.png'}], 'info': {'author': 'xcode', 'version': 1}}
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


def pavilion(d):
    cx, base = 0.945 * W * 2, 0.565 * H * 2
    u = H * 2 * 0.0125
    for level, (half, y) in enumerate([(5.6, 0), (4.4, 7.5), (3.1, 14.2)]):
        top = base - y * u
        for s in (-1, -0.36, 0.36, 1):
            d.line([(cx + s * half * 0.66 * u, top), (cx + s * half * 0.66 * u, top - 4.2 * u)], fill=215, width=int(0.55 * u))
        d.line([(cx - half * 0.78 * u, top), (cx + half * 0.78 * u, top)], fill=200, width=int(0.5 * u))
        eave = []
        for t in np.linspace(-1, 1, 41):       # roof: swept-up eaves
            eave.append((cx + t * half * 1.25 * u, top - (4.0 + 1.5 * abs(t) ** 3) * u))
        ridge = [(cx + half * 0.42 * u, top - 7.0 * u), (cx - half * 0.42 * u, top - 7.0 * u)]
        d.polygon(eave + ridge, fill=245)
    d.line([(cx, base - 21 * u), (cx, base - 24 * u)], fill=230, width=int(0.5 * u))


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
    limb(0.735 * W * 2, 0.74 * H * 2, 1.75, H * 2 * 0.17, 22, 3)


tips = []
ink = np.maximum(ink, drawing(pavilion) * 0.72)
ink = np.maximum(ink, drawing(trunk, 0.9) * 0.62)
for bx, by, s in [(0.50, 0.16, 9), (0.53, 0.11, 7), (0.555, 0.18, 6)]:   # birds
    def bird(d, bx=bx, by=by, s=s):
        x, y = bx * W * 2, by * H * 2
        d.line([(x - 2.2 * s, y - s), (x - s, y - 1.3 * s), (x, y), (x + s, y - 1.3 * s), (x + 2.2 * s, y - s)], fill=230, width=4)
    ink = np.maximum(ink, drawing(bird, 0.6) * 0.6)
save('JourneyInk', alpha_layer(ink), True)

# The road: two brushed banks with uneven pressure, grass ticks, and light ink between them.
width = 0.050 - 0.020 * X
pressure = noise(26, 3, 3)
edge = np.zeros((H, W))
for side, weight in ((-1, 0.8), (1, 1.2)):
    offset = np.abs(Y - road - side * width) / (0.003 + 0.016 * smooth(0.3, 0.75, pressure)) / weight
    edge = np.maximum(edge, (1 - smooth(0.55, 1.0, offset)) * (0.35 + 0.75 * fine))
lane = (1 - smooth(0.75, 1.0, np.abs(Y - road) / width)) * (0.10 + 0.22 * smooth(0.4, 0.7, streak))


def grass(d):
    for x in np.linspace(0.02, 0.97, 46) + rng.normal(0, 0.006, 46):
        side = rng.choice([-1, 1])
        y = float(curve(ROAD, np.array([x]))[0]) + side * (0.050 - 0.020 * x)
        for _ in range(rng.integers(2, 5)):
            px = (x + rng.normal(0, 0.003)) * W * 2
            d.line([(px, y * H * 2), (px + rng.normal(0, 7), (y - rng.uniform(0.02, 0.055)) * H * 2)], fill=220, width=4)


save('JourneyRoad', alpha_layer(np.maximum(np.maximum(edge, lane), drawing(grass, 0.8) * 0.85)), True)

# Colour: golden leaves and a pale red sun.
color = np.zeros((H, W, 4))
sun = np.hypot((X - 0.60) * W, (Y - 0.22) * H) / H
sun_a = (1 - smooth(0.085, 0.095, sun)) * (0.45 + 0.4 * blotch)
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
    x, y = rng.uniform(0.60, 0.74) * W * 2, rng.uniform(0.30, 0.66) * H * 2
    d.ellipse([x - 7, y - 3, x + 7, y + 3], fill=(*tones[0], 170))
base = Image.fromarray(color.astype('uint8'), 'RGBA')
base.alpha_composite(leaves.resize((W, H), Image.LANCZOS))
save('JourneyColor', np.asarray(base), False)
