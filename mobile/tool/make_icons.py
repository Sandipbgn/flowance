"""Draws the Flowance mark and writes every launcher icon. Run: python3 tool/make_icons.py (needs Pillow)."""
import json, math, os
from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(__file__), '..')
S = 4096  # master canvas, drawn at 4x of 1024 then downsampled
U = S / 1024
C1, C2 = (79, 79, 216), (118, 120, 245)   # #4F4FD8 -> #7678F5 (app indigo)
WHITE, MINT = (255, 255, 255), (124, 242, 192)  # mint = the income green family


def gradient():
    im = Image.new('RGB', (S, S))
    px = im.load()
    for y in range(S):
        for x in range(S):
            t = (x * 0.35 + y * 0.65) / S  # top-left -> bottom-right
            px[x, y] = tuple(round(C1[i] + (C2[i] - C1[i]) * t) for i in range(3))
    return im


def stroke(d, pts, w, fill):
    r = w * U / 2
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        n = max(2, int(math.hypot(x1 - x0, y1 - y0) * U / 2))
        for i in range(n + 1):
            x, y = (x0 + (x1 - x0) * i / n) * U, (y0 + (y1 - y0) * i / n) * U
            d.ellipse([x - r, y - r, x + r, y + r], fill=fill)


def arc(cx, cy, rad, a0, a1, k=40):
    return [(cx + rad * math.cos(math.radians(a0 + (a1 - a0) * i / k)), cy + rad * math.sin(math.radians(a0 + (a1 - a0) * i / k))) for i in range(k + 1)]


def mark(scale=1.0):
    """The F: one continuous stroke (stem curving into the top arm), a shorter middle arm that ends in a coin."""
    layer = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    w = 118
    # stem -> curve -> top arm (flows)
    path = [(352, 800), (352, 400)] + arc(472, 400, 120, 180, 270) + [(700, 280)]
    stroke(d, path, w, WHITE)
    # middle arm
    stroke(d, [(352, 560), (560, 560)], w, WHITE)
    # coin, aligned under the top arm's end
    cx, cy, r = 700 * U, 560 * U, 64 * U
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=MINT)
    if scale != 1.0:  # shrink around the centre of the canvas (for adaptive-icon safe zone)
        n = round(S * scale)
        layer = layer.resize((n, n), Image.LANCZOS)
        out = Image.new('RGBA', (S, S), (0, 0, 0, 0))
        out.paste(layer, ((S - n) // 2, (S - n) // 2), layer)
        layer = out
    return layer


def out(img, path, size):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path)


def main():
    bg = gradient()
    full = bg.convert('RGBA')
    full.alpha_composite(mark())
    flat = full.convert('RGB')  # no alpha (iOS)
    res = os.path.join(ROOT, 'android/app/src/main/res')
    legacy = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
    adaptive = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324, 'xxxhdpi': 432}
    # legacy launcher icon: rounded square
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S, S], radius=int(S * 0.22), fill=255)
    rounded = flat.convert('RGBA')
    rounded.putalpha(mask)
    fg = mark(0.66)  # keep the mark inside the 66% adaptive safe zone
    bgonly = bg.convert('RGBA')
    mono = Image.new('RGBA', (S, S), (0, 0, 0, 0))  # themed (monochrome) icon: the F + coin as a single tone
    m = fg.copy()
    px = m.load()
    for y in range(0, S):
        for x in range(0, S):
            if px[x, y][3]:
                px[x, y] = (0, 0, 0, px[x, y][3])
    for k, v in legacy.items():
        out(rounded, f'{res}/mipmap-{k}/ic_launcher.png', v)
    for k, v in adaptive.items():
        out(fg, f'{res}/mipmap-{k}/ic_launcher_foreground.png', v)
        out(m, f'{res}/mipmap-{k}/ic_launcher_monochrome.png', v)
        out(bgonly, f'{res}/mipmap-{k}/ic_launcher_background.png', v)
    os.makedirs(f'{res}/mipmap-anydpi-v26', exist_ok=True)
    open(f'{res}/mipmap-anydpi-v26/ic_launcher.xml', 'w').write(
        '<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@mipmap/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>\n</adaptive-icon>\n')
    # iOS
    ios = os.path.join(ROOT, 'ios/Runner/Assets.xcassets/AppIcon.appiconset')
    seen = set()
    for i in json.load(open(f'{ios}/Contents.json'))['images']:
        if i['filename'] in seen:
            continue
        seen.add(i['filename'])
        px_ = round(float(i['size'].split('x')[0]) * int(i['scale'][0]))
        out(flat, f"{ios}/{i['filename']}", px_)
    # in-app + store + docs
    out(full, os.path.join(ROOT, 'assets/images/logo.png'), 512)
    out(full, os.path.join(ROOT, '../docs/brand/logo-1024.png'), 1024)
    transparent = mark()
    out(transparent, os.path.join(ROOT, 'assets/images/logo_mark.png'), 512)


main()
