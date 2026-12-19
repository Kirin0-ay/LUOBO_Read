#!/usr/bin/env python3
"""Generate the LUOBO Read app icons (L mark in the KiraLauncher-inspired style)."""

from __future__ import annotations

import math
import re
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
W = 1024
S = 2
MARGIN = 32
RADIUS = 204


def build_gradient(size: int, start, end) -> Image.Image:
    """Diagonal blue -> violet gradient, computed small then upscaled."""
    small = 256
    img = Image.new("RGB", (small, small))
    px = img.load()
    for y in range(small):
        for x in range(small):
            t = (x + y) / (2 * (small - 1))
            px[x, y] = tuple(
                round(start[i] + (end[i] - start[i]) * t) for i in range(3)
            )
    return img.resize((size, size), Image.Resampling.BICUBIC).convert("RGBA")


def sparkle_points(cx: float, cy: float, radius: float, samples: int = 24):
    tips = [
        (cx, cy - radius),
        (cx + radius, cy),
        (cx, cy + radius),
        (cx - radius, cy),
    ]
    pts = []
    for i in range(4):
        x1, y1 = tips[i]
        x2, y2 = tips[(i + 1) % 4]
        for j in range(samples):
            t = j / samples
            mt = 1 - t
            x = mt * mt * x1 + 2 * mt * t * cx + t * t * x2
            y = mt * mt * y1 + 2 * mt * t * cy + t * t * y2
            pts.append((round(x * S), round(y * S)))
    return pts


def make_icon(variant: int) -> Image.Image:
    size = W * S
    if variant == 0:
        start = (37, 99, 235)   # #2563EB
        end = (139, 92, 246)    # #8B5CF6
    else:
        start = (139, 92, 246)
        end = (37, 99, 235)

    gradient = build_gradient(size, start, end)

    mask = Image.new("L", (size, size), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle(
        (
            MARGIN * S,
            MARGIN * S,
            (W - MARGIN) * S,
            (W - MARGIN) * S,
        ),
        radius=RADIUS * S,
        fill=255,
    )

    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(gradient, (0, 0), mask)

    draw = ImageDraw.Draw(canvas)
    white = (255, 255, 255, 255)

    # Bold geometric letter L (matches the stroke weight of the reference K).
    stroke = 92
    left = 160
    top = 344
    bottom = 760
    width = 320
    r = 18
    draw.rounded_rectangle(
        (
            left * S,
            top * S,
            (left + stroke) * S,
            bottom * S,
        ),
        radius=r * S,
        fill=white,
    )
    draw.rounded_rectangle(
        (
            left * S,
            (bottom - stroke) * S,
            (left + width) * S,
            bottom * S,
        ),
        radius=r * S,
        fill=white,
    )
    # Fill the inner corner so the L reads as one solid glyph.
    draw.rectangle(
        (
            (left + stroke - 1) * S,
            (bottom - stroke) * S,
            (left + stroke + r) * S,
            (bottom - stroke + r) * S,
        ),
        fill=white,
    )

    # Four-point sparkle, top-right.
    draw.polygon(sparkle_points(780, 272, 104), fill=white)

    # Soft light-blue accent dot, lower-right.
    dot_center = (760, 760)
    dot_radius = 56
    draw.ellipse(
        (
            (dot_center[0] - dot_radius) * S,
            (dot_center[1] - dot_radius) * S,
            (dot_center[0] + dot_radius) * S,
            (dot_center[1] + dot_radius) * S,
        ),
        fill=(191, 219, 254, 255),  # #BFDBFE
    )

    # Keep artwork inside the rounded square mask.
    result = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    result.paste(canvas, (0, 0), mask)
    return result.resize((W, W), Image.Resampling.LANCZOS)


def save_resized(master: Image.Image, path: Path, size: int):
    path.parent.mkdir(parents=True, exist_ok=True)
    img = master
    if img.size != (size, size):
        img = img.resize((size, size), Image.Resampling.LANCZOS)
    img.save(path)


def main():
    master_a = make_icon(0)
    master_b = make_icon(1)

    master_a.save(ROOT / "assets" / "ic_launcher.png")
    master_b.save(ROOT / "assets" / "ic_launcher_1.png")

    android_densities = {
        "mdpi": 48,
        "hdpi": 72,
        "xhdpi": 96,
        "xxhdpi": 144,
        "xxxhdpi": 192,
    }
    splash_densities = {
        "mdpi": 288,
        "hdpi": 432,
        "xhdpi": 576,
        "xxhdpi": 864,
        "xxxhdpi": 1152,
    }
    res = ROOT / "android" / "app" / "src" / "main" / "res"
    for name, size in android_densities.items():
        folder = res / f"mipmap-{name}"
        save_resized(master_a, folder / "ic_launcher.png", size)
        save_resized(master_b, folder / "ic_launcher_1.png", size)
    for name, size in splash_densities.items():
        folder = res / f"mipmap-{name}"
        save_resized(master_a, folder / "ic_splash_logo.png", size)

    ico_path = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    ico_path.parent.mkdir(parents=True, exist_ok=True)
    master_a.save(
        ico_path,
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )

    web_icons = ROOT / "web" / "icons"
    save_resized(master_a, ROOT / "web" / "favicon.png", 32)
    save_resized(master_a, web_icons / "Icon-192.png", 192)
    save_resized(master_a, web_icons / "Icon-512.png", 512)
    save_resized(master_a, web_icons / "Icon-maskable-192.png", 192)
    save_resized(master_a, web_icons / "Icon-maskable-512.png", 512)

    icon_re = re.compile(r"Icon-App-([0-9.]+)x([0-9.]+)@([0-9]+)x\.png$")
    for folder_name, source in [
        ("AppIcon.appiconset", master_a),
        ("AppIcon-1.appiconset", master_b),
    ]:
        folder = ROOT / "ios" / "Runner" / "Assets.xcassets" / folder_name
        if not folder.is_dir():
            continue
        for png in folder.glob("Icon-App-*.png"):
            m = icon_re.match(png.name)
            if not m:
                continue
            size = int(round(float(m.group(2)) * int(m.group(3))))
            save_resized(source, png, size)

    mac_folder = ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    if mac_folder.is_dir():
        for png in mac_folder.glob("app_icon_*.png"):
            m = re.search(r"app_icon_(\d+)\.png$", png.name)
            if not m:
                continue
            save_resized(master_a, png, int(m.group(1)))

    print("LUOBO Read L-style icons generated")


if __name__ == "__main__":
    main()
