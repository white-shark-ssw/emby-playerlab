#!/usr/bin/env python3
# Dev-time only (needs Pillow + numpy): redraws the preset alternate app icons committed under scripts/assets/app-icons/.
# Usage: python3 scripts/draw_preset_app_icons.py <out.png> <midnight|aurora|sunset|ocean|frost|mono>
import sys, math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageChops
S = 1024
out = sys.argv[1]

def lin_grad(stops, angle_deg):
    a = math.radians(angle_deg)
    y, x = np.mgrid[0:S, 0:S] / (S - 1)
    t = (x - .5) * math.cos(a) + (y - .5) * math.sin(a)
    t = (t - t.min()) / (t.max() - t.min())
    img = np.zeros((S, S, 3))
    pos = [p for p, _ in stops]; cols = [np.array(c, float) for _, c in stops]
    for ch in range(3):
        img[..., ch] = np.interp(t, pos, [c[ch] for c in cols])
    return img

def hexc(h): h = h.lstrip('#'); return tuple(int(h[i:i+2], 16) for i in (0, 2, 4))

def blob(img, cx, cy, r, color, strength):
    y, x = np.mgrid[0:S, 0:S]
    d = np.sqrt((x - cx * S) ** 2 + (y - cy * S) ** 2) / (r * S)
    w = np.clip(1 - d, 0, 1) ** 2 * strength
    img[:] = img * (1 - w[..., None]) + np.array(color, float) * w[..., None]

def tri_mask(scale=1.0, dx=0, dy=0, radius=70, blur=0):
    # Rounded play triangle, optically centered.
    k = 4; big = S * k
    cx, cy, h = (0.535 + dx) * big, (0.5 + dy) * big, 0.50 * big * scale
    w = h * math.sqrt(3) / 2
    pts = [(cx - w / 2, cy - h / 2), (cx - w / 2, cy + h / 2), (cx + w / 2, cy)]
    m = Image.new('L', (big, big), 0)
    d = ImageDraw.Draw(m)
    r = radius * k * scale
    # Inset triangle then dilate by r gives rounded corners.
    inc = ((pts[0][0] + pts[1][0] + pts[2][0]) / 3, cy)
    inset = []
    for px, py in pts:
        vx, vy = px - inc[0], py - inc[1]; L = math.hypot(vx, vy)
        inset.append((px - vx / L * 2 * r, py - vy / L * 2 * r))
    d.polygon(inset, fill=255)
    for i in range(3):
        d.line([inset[i], inset[(i + 1) % 3]], fill=255, width=int(2 * r))
    for px, py in inset:
        d.ellipse((px - r, py - r, px + r, py + r), fill=255)
    m = m.resize((S, S), Image.LANCZOS)
    if blur: m = m.filter(ImageFilter.GaussianBlur(blur))
    return m

def to_img(a): return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), 'RGB')

def glass(bg, tint=(255, 255, 255), alpha=0.40, shadow=0.35):
    base = to_img(bg)
    m = tri_mask()
    sh = tri_mask(dy=0.025, blur=38)
    dark = Image.new('RGB', (S, S), (0, 0, 0))
    base = Image.composite(dark, base, sh.point(lambda v: int(v * shadow)))
    frosted = to_img(bg).filter(ImageFilter.GaussianBlur(40))
    g = lin_grad([(0, (255, 255, 255)), (1, tint)], 60)
    fr = np.array(frosted, float)
    a = np.linspace(alpha + 0.22, alpha - 0.08, S)[:, None, None]
    fr = fr * (1 - a) + g * a
    base = Image.composite(to_img(fr), base, m)
    # Edge highlight: thin bright rim, stronger on the top-left.
    edge = ImageChops.subtract(m, m.filter(ImageFilter.MinFilter(7)))
    y, x = np.mgrid[0:S, 0:S] / S
    fall = np.clip(1.25 - (x + y) * 0.75, 0.25, 1)
    edge = Image.fromarray((np.array(edge, float) * fall * 0.85).astype(np.uint8))
    base = Image.composite(Image.new('RGB', (S, S), (255, 255, 255)), base, edge)
    return base

def solid_tri(bg, stops, glow=None, glow_strength=0.75, angle=35):
    base = to_img(bg)
    m = tri_mask()
    fill = to_img(lin_grad([(0.28 + 0.44 * p, c) for p, c in stops], angle))
    if glow:
        gl = tri_mask(blur=60).point(lambda v: int(v * glow_strength))
        base = Image.composite(fill, base, gl)
    else:
        sh = tri_mask(dy=0.025, blur=36).point(lambda v: int(v * 0.25))
        base = Image.composite(Image.new('RGB', (S, S), (30, 40, 80)), base, sh)
    base = Image.composite(fill, base, m)
    edge = ImageChops.subtract(m, m.filter(ImageFilter.MinFilter(5)))
    edge = edge.point(lambda v: int(v * 0.45))
    return Image.composite(Image.new('RGB', (S, S), (255, 255, 255)), base, edge)

name = sys.argv[2]
if name == 'midnight':
    bg = lin_grad([(0, hexc('#141a3a')), (1, hexc('#04050c'))], 60)
    blob(bg, .2, .15, .7, hexc('#2b2f7a'), .55)
    blob(bg, .9, .95, .6, hexc('#4a1450'), .45)
    img = solid_tri(bg, [(0, hexc('#5ab8ff')), (.5, hexc('#8b5cf6')), (1, hexc('#ff5fa2'))], glow=True)
elif name == 'aurora':
    bg = lin_grad([(0, hexc('#0b6e6a')), (.55, hexc('#1e3a8a')), (1, hexc('#3b0f6b'))], 55)
    blob(bg, .15, .2, .55, hexc('#2ee6a8'), .55)
    blob(bg, .9, .85, .6, hexc('#a855f7'), .5)
    img = glass(bg, tint=hexc('#c8fff0'))
elif name == 'sunset':
    bg = lin_grad([(0, hexc('#ffb347')), (.45, hexc('#ff5e62')), (1, hexc('#7b2ff7'))], 60)
    blob(bg, .85, .15, .5, hexc('#ffd27a'), .45)
    img = glass(bg, tint=hexc('#ffe1ef'))
elif name == 'ocean':
    bg = lin_grad([(0, hexc('#38bdf8')), (.5, hexc('#2563eb')), (1, hexc('#0b1f5c'))], 60)
    blob(bg, .2, .15, .55, hexc('#7dd3fc'), .45)
    img = glass(bg, tint=hexc('#dbeafe'))
elif name == 'frost':
    bg = lin_grad([(0, hexc('#ffffff')), (1, hexc('#dfe5f1'))], 60)
    blob(bg, .85, .85, .6, hexc('#e6ddf7'), .5)
    img = solid_tri(bg, [(0, hexc('#3b82f6')), (.5, hexc('#8b5cf6')), (1, hexc('#ec4899'))])
elif name == 'mono':
    bg = lin_grad([(0, hexc('#202024')), (1, hexc('#050506'))], 60)
    img = solid_tri(bg, [(0, (255, 255, 255)), (1, hexc('#c9ccd4'))])
img.convert('RGB').save(out)
