#!/usr/bin/env python3
"""Generate Ezhou Brand Network (鄂州品牌网) branded assets for Ezhou Linux.

Produces:
  - logo.png              transparent logo with wordmark
  - wallpaper.png         1920x1080 desktop wallpaper (Fluent-style gradient)
  - splash.png            640x480 isolinux menu background
  - grub-splash.png       1920x1080 GRUB menu background
  - login-background.png 1920x1080 login screen background

Uses only Pillow + a Chinese font. No network access required.
"""
import os
import math
import argparse
from PIL import Image, ImageDraw, ImageFont, ImageFilter

BRAND_CN = "鄂州品牌网"
BRAND_EN = "EZPPW.COM"
TAGLINE = "鄂州本地生活门户 · 新闻 二手 房产 招聘 婚恋 商家 圈子"
DOMAIN = "www.ezppw.com"

# Fluent-style palette
DEEP = (12, 43, 84)        # deep cobalt
BLUE = (24, 92, 165)       # Fluent blue
CYAN = (40, 165, 210)      # bright accent
GLOW = (120, 205, 245)
WHITE = (245, 250, 255)
MUTED = (170, 205, 235)


def find_font(bold=False, size=40):
    candidates = [
        r"C:\Windows\Fonts\msyhbd.ttc" if bold else r"C:\Windows\Fonts\msyh.ttc",
        r"C:\Windows\Fonts\simhei.ttf",
        "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
        "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
    ]
    for p in candidates:
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    raise SystemExit(
        "No Chinese-capable font found; install fonts-noto-cjk or WenQuanYi "
        "before generating brand assets."
    )


def fluent_gradient(w, h):
    """Vertical deep-blue gradient with radial glow, Fluent-style backdrop."""
    img = Image.new("RGB", (w, h))
    px = img.load()
    top = (9, 32, 64)
    bottom = (30, 110, 175)
    for y in range(h):
        t = y / max(1, h - 1)
        # ease the gradient so the top is deep and bottom is brighter
        e = t ** 0.85
        r = int(top[0] + (bottom[0] - top[0]) * e)
        g = int(top[1] + (bottom[1] - top[1]) * e)
        b = int(top[2] + (bottom[2] - top[2]) * e)
        for x in range(w):
            px[x, y] = (r, g, b)
    return img


def add_glow(img, cx, cy, radius, color, strength=0.55):
    """Add a soft radial glow onto an RGB image."""
    overlay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    steps = 24
    for i in range(steps, 0, -1):
        r = radius * i / steps
        alpha = int(255 * strength * (1 - i / steps) ** 2)
        d.ellipse(
            [cx - r, cy - r, cx + r, cy + r],
            fill=(color[0], color[1], color[2], alpha),
        )
    glow = overlay.filter(ImageFilter.GaussianBlur(radius / 6))
    return Image.alpha_composite(img.convert("RGBA"), glow).convert("RGB")


def draw_brand_mark(draw, cx, cy, scale=1.0):
    """Draw a stylised 'EZ' ribbon mark reminiscent of layered pages/links."""
    u = 90 * scale
    # three stacked ribbons forming an abstract E / Z
    bands = [
        (-1.4, -0.5, 1.4, -0.1),
        (-1.1, 0.0, 1.1, 0.4),
        (-0.7, 0.5, 0.7, 0.9),
    ]
    for i, (x0, y0, x1, y1) in enumerate(bands):
        color = (CYAN[0], CYAN[1] - i * 8, CYAN[2] - i * 10)
        draw.rounded_rectangle(
            [cx + x0 * u, cy + y0 * u, cx + x1 * u, cy + y1 * u],
            radius=int(0.2 * u), fill=color,
        )


def centered_text(draw, y, text, font, fill, w, spacing=0):
    box = draw.textbbox((0, 0), text, font=font)
    tw = box[2] - box[0]
    x = (w - tw) // 2
    if spacing:
        # draw char by char with tracking
        total = sum(draw.textbbox((0, 0), c, font=font)[2] for c in text) + spacing * (len(text) - 1)
        x = (w - total) // 2
        for c in text:
            draw.text((x, y), c, font=font, fill=fill)
            x += draw.textbbox((0, 0), c, font=font)[2] + spacing
    else:
        draw.text((x, y), text, font=font, fill=fill)


def make_wallpaper(path, w=1920, h=1080):
    img = fluent_gradient(w, h)
    img = add_glow(img, w // 2, int(h * 0.36), int(w * 0.42), CYAN, 0.42)
    img = add_glow(img, int(w * 0.82), int(h * 0.78), int(w * 0.25), BLUE, 0.30)

    # subtle Fluent-style sweeping light curves
    curve = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    cd = ImageDraw.Draw(curve)
    for i in range(6):
        off = i * 26
        cd.arc(
            [int(-w * 0.15), int(-h * 0.35) + off,
             int(w * 1.15), int(h * 1.45) + off],
            start=200, end=340, fill=(200, 235, 255, 22), width=10,
        )
    img = Image.alpha_composite(img.convert("RGBA"), curve.filter(ImageFilter.GaussianBlur(8))).convert("RGB")

    d = ImageDraw.Draw(img)
    # brand mark
    cx, cy = w // 2, int(h * 0.33)
    draw_brand_mark(d, cx, cy - 10, scale=1.35)

    f_cn = find_font(True, 96)
    f_en = find_font(True, 54)
    f_tag = find_font(False, 30)
    f_url = find_font(False, 34)

    centered_text(d, int(h * 0.46), BRAND_CN, f_cn, WHITE, w, spacing=10)
    centered_text(d, int(h * 0.62), BRAND_EN, f_en, GLOW, w, spacing=14)
    centered_text(d, int(h * 0.72), TAGLINE, f_tag, MUTED, w)
    centered_text(d, int(h * 0.80), DOMAIN, f_url, WHITE, w)

    # thin accent rule
    d.rounded_rectangle(
        [w // 2 - 260, int(h * 0.585), w // 2 + 260, int(h * 0.585) + 4],
        radius=2, fill=CYAN,
    )
    img.save(path)


def make_logo(path, size=512):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([8, 8, size - 8, size - 8], radius=72, fill=DEEP + (255,))
    draw_brand_mark(d, size // 2, int(size * 0.42), scale=1.05)
    f = find_font(True, 60)
    box = d.textbbox((0, 0), BRAND_CN, font=f)
    d.text(((size - (box[2] - box[0])) // 2, int(size * 0.70)), BRAND_CN, font=f, fill=WHITE + (255,))
    img.save(path)


def make_splash(path, w=640, h=480):
    """isolinux menu background — keep it dark so white menu text stays readable."""
    img = fluent_gradient(w, h)
    img = add_glow(img, w // 2, int(h * 0.38), int(w * 0.45), CYAN, 0.35)
    d = ImageDraw.Draw(img)
    draw_brand_mark(d, w // 2, int(h * 0.30), scale=0.55)
    f_cn = find_font(True, 48)
    f_en = find_font(False, 22)
    # reserve bottom area for menu text (isolinux prints menu near bottom-left)
    centered_text(d, int(h * 0.50), BRAND_CN, f_cn, WHITE, w, spacing=6)
    centered_text(d, int(h * 0.62), BRAND_EN + "  -  " + DOMAIN, f_en, GLOW, w)
    # dim band at bottom for menu legibility
    band = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(band)
    bd.rectangle([0, int(h * 0.74), w, h], fill=(0, 0, 0, 120))
    img = Image.alpha_composite(img.convert("RGBA"), band).convert("RGB")
    img.save(path)


def make_grub_splash(path, w=1920, h=1080):
    img = fluent_gradient(w, h)
    img = add_glow(img, w // 2, int(h * 0.40), int(w * 0.40), CYAN, 0.38)
    d = ImageDraw.Draw(img)
    draw_brand_mark(d, w // 2, int(h * 0.32), scale=1.1)
    f_cn = find_font(True, 88)
    f_en = find_font(False, 36)
    centered_text(d, int(h * 0.47), BRAND_CN, f_cn, WHITE, w, spacing=10)
    centered_text(d, int(h * 0.60), BRAND_EN + "  |  " + DOMAIN, f_en, GLOW, w)
    img.save(path)


def make_login(path, w=1920, h=1080):
    # Login background: same wallpaper but a bit darker, text moved left so
    # the greeter's centered login box stays readable.
    img = fluent_gradient(w, h)
    img = add_glow(img, int(w * 0.30), int(h * 0.40), int(w * 0.38), CYAN, 0.34)
    d = ImageDraw.Draw(img)
    draw_brand_mark(d, int(w * 0.24), int(h * 0.42), scale=1.0)
    f_cn = find_font(True, 80)
    f_en = find_font(False, 32)
    d.text((int(w * 0.16), int(h * 0.56)), BRAND_CN, font=f_cn, fill=WHITE)
    d.text((int(w * 0.16), int(h * 0.68)), BRAND_EN + "  -  " + DOMAIN, font=f_en, fill=GLOW)
    img.save(path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="output directory")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    jobs = [
        ("logo.png", make_logo),
        ("wallpaper.png", make_wallpaper),
        ("splash.png", make_splash),
        ("grub-splash.png", make_grub_splash),
        ("login-background.png", make_login),
    ]
    for name, fn in jobs:
        p = os.path.join(args.out, name)
        fn(p)
        print(p)


if __name__ == "__main__":
    main()
