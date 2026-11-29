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


def rounded_installer_icon(logo: Image.Image) -> Image.Image:
    size = 512
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(shadow)
    draw.rounded_rectangle((22, 28, 490, 496), radius=92, fill=(0, 0, 0, 120))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    canvas.alpha_composite(shadow)

    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle(
        (20, 20, 490, 490),
        radius=92,
        fill=(7, 28, 62, 255),
        outline=(47, 164, 222, 255),
        width=4,
    )
    mark = fit_logo(logo, 350)
    canvas.alpha_composite(
        mark,
        ((size - mark.width) // 2, (size - mark.height) // 2),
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
    installer_icon = rounded_installer_icon(logo)

    for directory in (LOCAL_BRAND, PIXMAPS, CALAMARES):
        directory.mkdir(parents=True, exist_ok=True)
    (REPO / "branding" / "generated").mkdir(parents=True, exist_ok=True)

    logo.save(LOCAL_BRAND / "logo.png")
    installer_icon.save(LOCAL_BRAND / "installer-icon.png")
    make_welcome().save(LOCAL_BRAND / "calamares-welcome.png")
    make_slide().save(LOCAL_BRAND / "calamares-slide.png")

    logo.save(REPO / "branding" / "generated" / "ezhou-logo.png")
    installer_icon.save(REPO / "branding" / "generated" / "ezhou-installer.png")

    for size in (48, 64, 128, 256):
        directory = HICOLOR / f"{size}x{size}" / "apps"
        directory.mkdir(parents=True, exist_ok=True)
        fit_logo(logo, size).save(directory / "ezhou-logo.png")
        fit_logo(logo, size).save(directory / "ezhou-start-orb.png")
        ImageOps.contain(
            installer_icon,
            (size, size),
            Image.Resampling.LANCZOS,
        ).save(directory / "ezhou-installer.png")

    logo.save(PIXMAPS / "ezhou-logo.png")
    installer_icon.save(PIXMAPS / "install-debian.png")
    installer_icon.save(PIXMAPS / "ezhou-installer.png")
    logo.save(CALAMARES / "debian-logo.png")
    make_welcome().save(CALAMARES / "welcome.png")
    make_slide().save(CALAMARES / "slide1.png")


if __name__ == "__main__":
    main()
