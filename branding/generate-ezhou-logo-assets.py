#!/usr/bin/env python3
"""Generate Ezhou logo assets from the supplied master JPEG."""

from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps


REPO = Path(__file__).resolve().parent.parent
SOURCE = REPO / "branding" / "source" / "ezhou-logo.jpg"
WALLPAPER = (
    REPO
    / "overlay"
    / "includes.chroot"
    / "usr"
    / "share"
    / "backgrounds"
    / "ezhou"
    / "wallpaper.png"
)
LOCAL_BRAND = (
    REPO / "overlay" / "includes.chroot" / "usr" / "local" / "share" / "ezhou"
)
HICOLOR = REPO / "overlay" / "includes.chroot" / "usr" / "share" / "icons" / "hicolor"
PIXMAPS = REPO / "overlay" / "includes.chroot" / "usr" / "share" / "pixmaps"
CALAMARES = (
    REPO
    / "overlay"
    / "includes.chroot"
    / "etc"
    / "calamares"
    / "branding"
    / "debian"
)


def extract_logo() -> Image.Image:
    source = Image.open(SOURCE).convert("RGB")
    red, green, blue = source.split()
    brightness = ImageChops.lighter(ImageChops.lighter(red, green), blue)
    alpha = brightness.point(lambda value: 0 if value < 6 else min(255, (value - 6) * 8))
    logo = source.convert("RGBA")
    logo.putalpha(alpha)
    bounds = alpha.getbbox()
    if bounds is None:
        raise RuntimeError("logo contains no visible pixels")
    logo = logo.crop(bounds)

    pad = max(logo.size) // 16
    square = Image.new("RGBA", (logo.width + 2 * pad, logo.height + 2 * pad), (0, 0, 0, 0))
    square.alpha_composite(logo, (pad, pad))
    return ImageOps.contain(square, (512, 512), Image.Resampling.LANCZOS)


def fit_logo(logo: Image.Image, size: int) -> Image.Image:
    return ImageOps.contain(logo, (size, size), Image.Resampling.LANCZOS)


def square_logo(logo: Image.Image, size: int, fill: float = 0.92) -> Image.Image:
    """Return a square canvas with the whole tall seal visible.

    Circular avatars use a center-crop, and icon themes prefer square bitmaps.
    The tall seal must therefore be centered with transparent side padding
    instead of being stretched or cropped to a square.
    """
    inner_size = max(1, round(size * fill))
    inner = ImageOps.contain(
        logo, (inner_size, inner_size), Image.Resampling.LANCZOS
    )
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.alpha_composite(
        inner,
        (
            (size - inner.width) // 2,
            (size - inner.height) // 2,
        ),
    )
    return canvas


def _gradient(size: tuple[int, int], top: tuple, bottom: tuple) -> Image.Image:
    """Vertical gradient image used to paint a shape through a mask."""
    width, height = size
    ramp = Image.new("RGBA", (1, height))
    pixels = ramp.load()
    for y in range(height):
        t = y / max(height - 1, 1)
        pixels[0, y] = tuple(
            round(top[i] + (bottom[i] - top[i]) * t) for i in range(4)
        )
    return ramp.resize((width, height), Image.Resampling.BILINEAR)


def _paint(
    canvas: Image.Image,
    mask: Image.Image,
    fill: Image.Image | tuple,
) -> None:
    """Composite *fill* (image or colour) onto *canvas* through *mask*."""
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    if isinstance(fill, Image.Image):
        layer.paste(fill, (0, 0))
    else:
        layer.paste(fill, (0, 0, canvas.width, canvas.height))
    layer.putalpha(mask)
    canvas.alpha_composite(layer)


def installer_icon(logo: Image.Image) -> Image.Image:
    """A "install to disk" icon: a downward arrow entering a hard drive.

    The previous icon was just the seal logo on a rounded square, which read
    as "the brand" rather than "the installer". Here the metaphor is drawn
    explicitly: a big arrow going into a drive, with a small seal badge for
    the brand.
    """
    size = 512
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))

    # Drop shadow under the tile.
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (22, 30, 490, 500), radius=92, fill=(0, 0, 0, 120)
    )
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(16)))

    # Brand navy tile with a vertical gradient and a light blue rim.
    tile_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(tile_mask).rounded_rectangle((20, 20, 492, 492), radius=92, fill=255)
    _paint(canvas, tile_mask, _gradient((size, size), (14, 74, 148, 255), (6, 22, 52, 255)))
    ImageDraw.Draw(canvas).rounded_rectangle(
        (20, 20, 492, 492), radius=92, outline=(47, 164, 222, 255), width=4
    )
    # Gloss along the top half of the tile.
    gloss = Image.new("L", (size, size), 0)
    ImageDraw.Draw(gloss).rounded_rectangle((26, 26, 486, 256), radius=80, fill=70)
    gloss = gloss.filter(ImageFilter.GaussianBlur(10))
    _paint(canvas, gloss, (255, 255, 255, 255))

    # --- Hard drive body ------------------------------------------------
    drive = (84, 250, 428, 440)
    drive_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(drive_mask).rounded_rectangle(drive, radius=30, fill=255)
    _paint(
        canvas,
        drive_mask,
        _gradient((size, size), (246, 249, 252, 255), (168, 182, 198, 255)),
    )
    drive_shadow = Image.new("L", (size, size), 0)
    ImageDraw.Draw(drive_shadow).rounded_rectangle(
        (84, 372, 428, 440), radius=30, fill=110
    )
    _paint(canvas, drive_shadow.filter(ImageFilter.GaussianBlur(14)), (40, 56, 78, 255))
    ImageDraw.Draw(canvas).rounded_rectangle(
        drive, radius=30, outline=(70, 90, 112, 255), width=6
    )
    # Bezel line and the drive tray slot.
    ImageDraw.Draw(canvas).line(
        (100, 352, 412, 352), fill=(112, 130, 150, 255), width=5
    )
    ImageDraw.Draw(canvas).rounded_rectangle(
        (116, 386, 296, 410), radius=12, fill=(58, 74, 92, 255)
    )

    # --- Downward arrow entering the drive ------------------------------
    arrow = [
        (218, 64),
        (294, 64),
        (294, 196),
        (368, 196),
        (256, 318),
        (144, 196),
        (218, 196),
    ]
    arrow_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(arrow_mask).polygon(arrow, fill=255)
    arrow_glow = arrow_mask.filter(ImageFilter.GaussianBlur(16))
    _paint(canvas, arrow_glow.point(lambda v: v * 3 // 4), (0, 0, 0, 255))
    _paint(
        canvas,
        arrow_mask,
        _gradient((size, size), (128, 232, 160, 255), (30, 178, 98, 255)),
    )
    ImageDraw.Draw(canvas).line(
        list(arrow) + [arrow[0]], fill=(16, 96, 58, 255), width=6, joint="curve"
    )
    # Highlight on the arrow shaft so it reads as a solid shape.
    ImageDraw.Draw(canvas).line(
        (236, 76, 236, 180), fill=(236, 255, 240, 170), width=10
    )

    # --- Seal badge ------------------------------------------------------
    badge_center = (398, 400)
    badge_radius = 64
    badge_shadow = Image.new("L", (size, size), 0)
    ImageDraw.Draw(badge_shadow).ellipse(
        (
            badge_center[0] - badge_radius + 4,
            badge_center[1] - badge_radius + 10,
            badge_center[0] + badge_radius + 4,
            badge_center[1] + badge_radius + 10,
        ),
        fill=140,
    )
    _paint(canvas, badge_shadow.filter(ImageFilter.GaussianBlur(10)), (0, 0, 0, 255))
    badge_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(badge_mask).ellipse(
        (
            badge_center[0] - badge_radius,
            badge_center[1] - badge_radius,
            badge_center[0] + badge_radius,
            badge_center[1] + badge_radius,
        ),
        fill=255,
    )
    _paint(canvas, badge_mask, (255, 255, 255, 255))
    ImageDraw.Draw(canvas).ellipse(
        (
            badge_center[0] - badge_radius,
            badge_center[1] - badge_radius,
            badge_center[0] + badge_radius,
            badge_center[1] + badge_radius,
        ),
        outline=(200, 24, 30, 255),
        width=6,
    )
    mark = fit_logo(logo, 2 * badge_radius - 26)
    canvas.alpha_composite(
        mark,
        (
            badge_center[0] - mark.width // 2,
            badge_center[1] - mark.height // 2,
        ),
    )
    return canvas


def cover(image: Image.Image, size: tuple[int, int]) -> Image.Image:
    return ImageOps.fit(
        image.convert("RGB"),
        size,
        method=Image.Resampling.LANCZOS,
        centering=(0.5, 0.5),
    )


def make_welcome() -> Image.Image:
    """Keep the original wallpaper composition without adding a logo."""
    return cover(Image.open(WALLPAPER), (800, 480))


def make_slide() -> Image.Image:
    """Keep the installer slideshow on the original background image."""
    return cover(Image.open(WALLPAPER), (1200, 720))


def main() -> None:
    logo = extract_logo()
    install_icon = installer_icon(logo)
    avatar = square_logo(logo, 512, 0.94)

    for directory in (LOCAL_BRAND, PIXMAPS, CALAMARES):
        directory.mkdir(parents=True, exist_ok=True)
    (REPO / "branding" / "generated").mkdir(parents=True, exist_ok=True)

    logo.save(LOCAL_BRAND / "logo.png")
    avatar.save(LOCAL_BRAND / "brand-icon.png")
    install_icon.save(LOCAL_BRAND / "installer-icon.png")
    make_welcome().save(LOCAL_BRAND / "calamares-welcome.png")
    make_slide().save(LOCAL_BRAND / "calamares-slide.png")

    logo.save(REPO / "branding" / "generated" / "ezhou-logo.png")
    avatar.save(REPO / "branding" / "generated" / "ezhou-avatar.png")
    avatar.save(REPO / "branding" / "generated" / "ezhou-brand-icon.png")
    install_icon.save(REPO / "branding" / "generated" / "ezhou-installer.png")

    for size in (48, 64, 128, 256):
        directory = HICOLOR / f"{size}x{size}" / "apps"
        directory.mkdir(parents=True, exist_ok=True)
        square_logo(logo, size, 0.92).save(directory / "ezhou-logo.png")
        ImageOps.contain(
            install_icon,
            (size, size),
            Image.Resampling.LANCZOS,
        ).save(directory / "ezhou-installer.png")

    logo.save(PIXMAPS / "ezhou-logo.png")
    avatar.save(PIXMAPS / "ezhou-avatar.png")
    install_icon.save(PIXMAPS / "install-debian.png")
    install_icon.save(PIXMAPS / "ezhou-installer.png")
    logo.save(CALAMARES / "debian-logo.png")
    make_welcome().save(CALAMARES / "welcome.png")
    make_slide().save(CALAMARES / "slide1.png")


if __name__ == "__main__":
    main()
