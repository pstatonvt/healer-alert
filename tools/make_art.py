"""Draw Healer Alert's logo, banner and in-game icon.

Emblem: a speech bubble (the group gets told) holding an orange healer cross
with a jagged crack through it (the healer can't cast).

Needs Pillow and the wow-addon skill's make_brand_assets.py.
Run: python tools/make_art.py
"""
import os
import sys

sys.path.insert(0, os.path.expanduser("~/.claude/skills/wow-addon/scripts"))
import make_brand_assets as mba  # noqa: E402
from PIL import Image, ImageChops, ImageDraw, ImageFilter  # noqa: E402

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def bubble_mask(size, W):
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    box = (W * 0.13, W * 0.14, W * 0.87, W * 0.74)
    d.rounded_rectangle(box, radius=W * 0.14, fill=255)
    # tail, bottom left
    d.polygon([(W * 0.27, W * 0.70), (W * 0.45, W * 0.70), (W * 0.22, W * 0.89)], fill=255)
    return m


def cross_mask(size, cx, cy, s):
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    a, b, r = s * 0.34, s, s * 0.1
    d.rounded_rectangle((cx - a, cy - b, cx + a, cy + b), radius=r, fill=255)
    d.rounded_rectangle((cx - b, cy - a, cx + b, cy + a), radius=r, fill=255)
    return m


def crack_mask(size, cx, cy, s):
    """A jagged lightning crack from top right to bottom left of the cross."""
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    pts = [(0.85, -1.15), (0.20, -0.30), (0.42, -0.18), (-0.18, 0.42), (0.02, 0.50), (-0.85, 1.15)]
    w = s * 0.075
    left = [(cx + x * s - w, cy + y * s) for x, y in pts]
    right = [(cx + x * s + w, cy + y * s) for x, y in reversed(pts)]
    d.polygon(left + right, fill=255)
    return m


def emblem(img, title):
    W = img.size[0]
    # orange glow behind the bubble
    bub = bubble_mask(img.size, W)
    glow = bub.filter(ImageFilter.GaussianBlur(W * 0.035))
    layer = Image.new("RGBA", img.size, (255, 140, 30, 255))
    layer.putalpha(glow.point(lambda v: int(v * 0.55)))
    img.alpha_composite(layer)
    # bubble: dark fill with a light rim
    rim = bub.filter(ImageFilter.MaxFilter(1))
    inner = bub.filter(ImageFilter.MinFilter(int(W * 0.03) | 1))
    rim_layer = Image.new("RGBA", img.size, (232, 235, 242, 255))
    rim_layer.putalpha(rim)
    img.alpha_composite(rim_layer)
    img.paste(mba.vgradient(img.size, (40, 44, 58), (20, 22, 30)), (0, 0), inner)
    # cross with a crack through it
    cx, cy, s = W * 0.5, W * 0.44, W * 0.22
    cross = cross_mask(img.size, cx, cy, s)
    crack = crack_mask(img.size, cx, cy, s)
    cross = ImageChops.subtract(cross, crack)
    img.paste(mba.vgradient(img.size, mba.ACCENT_TOP, mba.ACCENT_BOTTOM), (0, 0), cross)
    # top shine on the cross
    shine = Image.new("L", img.size, 0)
    ImageDraw.Draw(shine).rectangle((0, 0, W, cy - s * 0.15), fill=55)
    shine = ImageChops.multiply(shine, cross)
    white = Image.new("RGBA", img.size, (255, 255, 255, 255))
    white.putalpha(shine)
    img.alpha_composite(white)


mba.draw_emblem = emblem

os.makedirs(os.path.join(REPO, "media"), exist_ok=True)
os.makedirs(os.path.join(REPO, "assets"), exist_ok=True)
logo = mba.make_logo("Healer Alert")
logo.save(os.path.join(REPO, "assets", "logo.png"))
logo.resize((64, 64), Image.LANCZOS).save(os.path.join(REPO, "media", "icon.tga"))
mba.make_banner(logo, "Healer Alert", "Stunned healer? Your group hears about it.", "Alert").save(
    os.path.join(REPO, "assets", "banner.png"))
logo.resize((64, 64), Image.LANCZOS).resize((256, 256), Image.NEAREST).save(
    os.path.join(os.environ.get("ART_PREVIEW", REPO), "icon_preview.png"))
print("ok")
