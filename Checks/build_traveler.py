"""Builds the walking-figure sprite sheet from the owner's sticker files.

    python3 Checks/build_traveler.py <sticker folder>

The stickers have a fist salute and a horse-stance punch, but no stepping feet, no bow and no book. Those poses
are made here by bending the originals: one leg is lifted or moved at a time, and the upper body tilts.
Frame order must match `TravelerPose` in ModelYDash/JourneyView.swift.
"""
import json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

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
# 19-32 reading: the stickers have no book, so one is drawn into the hands of the standing figure.
K = 6                    # the book is drawn at six times the size, then reduced
LINE, SKIN = (32, 28, 34, 255), (250, 205, 178, 255)
COVER, SHADE, PAGE, LABEL = (58, 92, 138, 255), (48, 78, 120, 255), (249, 243, 226, 255), (245, 238, 218, 255)
font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Songti.ttc', 9 * K)
reader = load('review')
cx = SHIFT + 81


def book(openness, flip=None):
    """A thread-bound book held in both hands; `flip` (0-1) is how far one leaf has turned."""
    image = Image.new('RGBA', (W * K, H * K))
    d = ImageDraw.Draw(image)
    top, bottom = 106, 136

    def scaled(points):
        return [(int(x * K), int(y * K)) for x, y in points]

    def shape(points, fill):
        d.polygon(scaled(points), fill=fill)
        d.line(scaled(points + points[:1]), fill=LINE, width=int(1.5 * K), joint='curve')

    if openness < 0.2:   # closed, upright
        shape([(cx - 12, top), (cx + 12, top), (cx + 12, bottom), (cx - 12, bottom)], COVER)
        d.rectangle(scaled([(cx - 8, top + 4), (cx - 1, top + 22)]), fill=LABEL)
        for y in range(top + 4, bottom - 2, 6):
            d.line(scaled([(cx + 8, y), (cx + 12, y)]), fill=LABEL, width=K)
        hands = [(cx - 13, bottom - 9), (cx + 13, bottom - 9)]
    else:
        half, skew = 30 * openness, 4 * openness
        for s in (-1, 1):   # pages above the covers
            shape([(cx, top + 1), (cx + s * half * 0.5, top - 6), (cx + s * (half - 2), top - skew - 1),
                   (cx + s * (half - 2), top + 8), (cx, top + 8)], PAGE)
        if flip is not None:
            x, lift = cx + half * 0.95 * math.cos(math.pi * flip), 8 * math.sin(math.pi * flip)
            shape([(cx, top + 3), (cx + (x - cx) * 0.5, top - 6 - lift * 0.9), (x, top - skew - lift),
                   (x * 0.92 + cx * 0.08, top + 3)], (255, 252, 240, 255))
        for s in (-1, 1):
            shape([(cx, top + 3), (cx + s * half, top - skew), (cx + s * half, bottom - skew), (cx, bottom + 2)],
                  COVER if s < 0 else SHADE)
        for i in range(4):   # binding thread
            y = top + 7 + i * 7
            d.line(scaled([(cx + 3, y), (cx + 7, y - 0.6)]), fill=LABEL, width=K)
        if openness > 0.8:
            d.polygon(scaled([(cx - 24, top + 1), (cx - 13, top + 3), (cx - 13, top + 26), (cx - 24, top + 24)]), fill=LABEL)
            for i, character in enumerate('劍經'):
                d.text((int((cx - 23) * K), int((top + 3 + i * 10) * K)), character, font=font, fill=LINE)
        hands = [(cx - half + 1, bottom - 10), (cx + half - 1, bottom - 10)]
    for s, (x, y) in zip((-1, 1), hands):
        d.ellipse([(x - 5.5) * K, (y - 5.5) * K, (x + 5.5) * K, (y + 6) * K], fill=SKIN, outline=LINE, width=int(1.4 * K))
        for j in (-1.6, 1.6):
            d.line(scaled([(x - s, y + j), (x - s * 4.6, y + j)]), fill=(196, 128, 104, 255), width=int(0.9 * K))
    return image.resize((W, H), Image.LANCZOS)


def reading(openness, flip=None, foot=0):
    out = step(reader, foot, 9) if foot else reader.copy()
    out.alpha_composite(book(openness, flip))
    return out


frames += [reading(0.1), reading(0.55)]          # 19-20 book comes out and opens
for foot in (0, -1, 1):                          # 21-24 standing, 25-28 left foot up, 29-32 right foot up
    frames += [reading(1, flip, foot) for flip in (None, 0.2, 0.5, 0.8)]
frames.append(reader)                            # 33 hand seal, while the swords fly

rows = math.ceil(len(frames) / COLS)
sheet = Image.new('RGBA', (COLS * W, rows * H))
for i, frame in enumerate(frames):
    sheet.paste(frame, (i % COLS * W, i // COLS * H))


def save(name, image):
    folder = Path(__file__).resolve().parent.parent / f'ModelYDash/Assets.xcassets/{name}.imageset'
    folder.mkdir(parents=True, exist_ok=True)
    image.save(folder / f'{name}.png', optimize=True)
    (folder / 'Contents.json').write_text(json.dumps(
        {'images': [{'idiom': 'universal', 'filename': f'{name}.png'}], 'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')


def sword(box, turn):
    """One flying sword without its shadow and sparkles, tip to the right."""
    cut = Image.open(source / 'swords-38.webp').convert('RGBA').crop(box)
    pixels = np.asarray(cut).copy()
    pixels[..., 3] = np.where(pixels[..., 3] > 150, pixels[..., 3], 0)
    cut = Image.fromarray(pixels, 'RGBA').rotate(turn, expand=True)
    cut = cut.crop(cut.getbbox())
    out = Image.new('RGBA', (84, 24))
    out.paste(cut, ((84 - cut.width) // 2, (24 - cut.height) // 2))
    return out


save('Traveler', sheet)
save('SwordBlue', sword((340, 55, 385, 145), 90))
save('SwordGreen', sword((25, 55, 70, 145), -90))
print(len(frames), 'frames', sheet.size)
