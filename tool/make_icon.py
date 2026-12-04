"""Draws the app logo. Run: python3 tool/make_icon.py (needs Pillow).

Outputs to assets/icon/:
  icon.png          1024 square, full gradient (iOS, in-app)
  icon_rounded.png  1024 rounded square (Android legacy launchers)
  background.png    gradient only   (Android adaptive icon)
  foreground.png    glyph only      (Android adaptive icon, inside safe zone)
"""
import os
from PIL import Image, ImageDraw

S = 4            # supersampling for smooth edges
N = 1024
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "icon")
INDIGO, VIOLET, PINK = (79, 70, 229), (124, 58, 237), (219, 39, 119)
WHITE = (255, 255, 255)


def gradient(size):
    """Diagonal indigo -> violet -> pink, top-left to bottom-right."""
    small = 256
    img = Image.new("RGB", (small, small))
    px = img.load()
    for y in range(small):
        for x in range(small):
            t = (x + y) / (2 * (small - 1))
            a, b, u = (INDIGO, VIOLET, t / 0.5) if t < 0.5 else (VIOLET, PINK, (t - 0.5) / 0.5)
            px[x, y] = tuple(round(a[i] + (b[i] - a[i]) * u) for i in range(3))
    return img.resize((size, size), Image.BICUBIC)


def glyph(size, scale):
    """White wallet with three rising bars behind it, centred. Transparent."""
    big = size * S
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    k = big / N * scale
    cx, cy = big / 2, big / 2

    def box(x0, y0, x1, y1):
        # Coordinates are in a 1024 design space centred on (512, 512).
        return [cx + (x0 - 512) * k, cy + (y0 - 512) * k, cx + (x1 - 512) * k, cy + (y1 - 512) * k]

    # Bars (drawn first, so the wallet overlaps their bases).
    bars = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(bars)
    for x0, top in [(312, 400), (432, 330), (552, 262)]:
        d.rounded_rectangle(box(x0, top, x0 + 92, 560), radius=30 * k, fill=WHITE + (185,))
    img = Image.alpha_composite(img, bars)

    # Wallet body.
    wallet = Image.new("L", (big, big), 0)
    ImageDraw.Draw(wallet).rounded_rectangle(box(262, 470, 762, 762), radius=64 * k, fill=255)
    img.paste(Image.new("RGBA", (big, big), WHITE + (255,)), (0, 0), wallet)
    # Clasp: a tab that runs off the right edge, clipped to the wallet.
    tab = Image.new("L", (big, big), 0)
    ImageDraw.Draw(tab).rounded_rectangle(box(606, 566, 900, 666), radius=50 * k, fill=255)
    from PIL import ImageChops
    img.paste(Image.new("RGBA", (big, big), VIOLET + (255,)), (0, 0), ImageChops.multiply(tab, wallet))
    d = ImageDraw.Draw(img)
    r = 24
    d.ellipse(box(668 - r, 616 - r, 668 + r, 616 + r), fill=WHITE + (255,))
    return img.resize((size, size), Image.LANCZOS)


def rounded_mask(size, radius_ratio):
    big = size * S
    m = Image.new("L", (big, big), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, big - 1, big - 1], radius=big * radius_ratio, fill=255)
    return m.resize((size, size), Image.LANCZOS)


os.makedirs(OUT, exist_ok=True)
bg = gradient(N)
bg.save(os.path.join(OUT, "background.png"))

full = bg.convert("RGBA")
full.alpha_composite(glyph(N, 1.0))
full.convert("RGB").save(os.path.join(OUT, "icon.png"))

rounded = full.copy()
rounded.putalpha(rounded_mask(N, 0.225))
rounded.save(os.path.join(OUT, "icon_rounded.png"))

# Adaptive icons show only the middle two thirds of the foreground, and
# flutter_launcher_icons insets it by a further 16% per side, so the glyph
# is drawn at full size here to end up about half the visible width.
glyph(N, 1.0).save(os.path.join(OUT, "foreground.png"))
print("wrote", sorted(os.listdir(OUT)))
