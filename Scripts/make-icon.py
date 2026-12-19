#!/usr/bin/env python3
"""Generate MicGate's macOS app icon from code.

Outputs Resources/AppIcon-1024.png and Resources/AppIcon.icns.  Requires
Pillow and numpy (development tools only; not needed to build or run MicGate).
"""
from __future__ import annotations

import math
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"
MASTER = 1024
SUPERSAMPLE = 2
S = SUPERSAMPLE
N = MASTER * S


def rgba(hex_color: str, alpha: int = 255) -> tuple[int, int, int, int]:
    value = hex_color.lstrip("#")
    return (int(value[0:2], 16), int(value[2:4], 16), int(value[4:6], 16), alpha)


def scaled(value: int) -> int:
    return value * S


def rounded_mask() -> Image.Image:
    mask = Image.new("L", (N, N), 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle(
        (scaled(100), scaled(100), scaled(924), scaled(924)),
        radius=scaled(186),
        fill=255,
    )
    return mask


def background() -> Image.Image:
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    y01 = (yy - scaled(100)) / scaled(824)
    x01 = (xx - scaled(100)) / scaled(824)

    top = np.array([35, 102, 120], dtype=np.float32)
    bottom = np.array([7, 22, 36], dtype=np.float32)
    rgb = top[None, None, :] * (1.0 - y01[..., None]) + bottom[None, None, :] * y01[..., None]

    # Soft cool glow behind the microphone.
    r = np.sqrt((x01 - 0.5) ** 2 + (y01 - 0.43) ** 2)
    glow = np.clip(1.0 - r / 0.54, 0.0, 1.0) ** 2
    rgb += glow[..., None] * np.array([22, 92, 96], dtype=np.float32)

    # A little extra light from the upper left.
    corner = np.clip(1.0 - np.sqrt(x01**2 + y01**2) / 0.8, 0.0, 1.0) ** 2
    rgb += corner[..., None] * np.array([9, 28, 28], dtype=np.float32)

    rgb = np.clip(rgb, 0, 255).astype(np.uint8)
    image = Image.fromarray(rgb).convert("RGBA")
    image.putalpha(rounded_mask())
    return image


def microphone_shapes(draw: ImageDraw.ImageDraw, fill: tuple[int, int, int, int]) -> None:
    # Capsule.
    draw.rounded_rectangle(
        (scaled(424), scaled(236), scaled(600), scaled(552)),
        radius=scaled(88),
        fill=fill,
    )
    # U-shaped cradle (arc + rounded end caps).
    arc_box = (scaled(326), scaled(334), scaled(698), scaled(690))
    draw.arc(arc_box, start=0, end=180, fill=fill, width=scaled(42))
    # Arc stroke is drawn inward, so its centre-line endpoints are inset by 21 px.
    for cx in (347, 677):
        cy = 514
        rr = 21
        draw.ellipse(
            (scaled(cx - rr), scaled(cy - rr), scaled(cx + rr), scaled(cy + rr)),
            fill=fill,
        )
    # Stem and foot.
    draw.rounded_rectangle(
        (scaled(491), scaled(686), scaled(533), scaled(798)),
        radius=scaled(21),
        fill=fill,
    )
    draw.rounded_rectangle(
        (scaled(379), scaled(790), scaled(645), scaled(834)),
        radius=scaled(22),
        fill=fill,
    )


def main() -> None:
    RESOURCES.mkdir(parents=True, exist_ok=True)

    canvas = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    mask = rounded_mask()

    # Soft drop shadow under the rounded-square tile, the usual macOS silhouette.
    shadow_alpha = mask.filter(ImageFilter.GaussianBlur(radius=22 * S))
    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    shadow.putalpha(shadow_alpha.point(lambda v: int(v * 0.42)))
    canvas.alpha_composite(shadow, (0, scaled(13)))

    canvas.alpha_composite(background())

    # Thin luminous rim and a faint inner highlight.
    rim = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    rim_draw = ImageDraw.Draw(rim)
    rim_draw.rounded_rectangle(
        (scaled(104), scaled(104), scaled(920), scaled(920)),
        radius=scaled(183),
        outline=(255, 255, 255, 28),
        width=scaled(2),
    )
    canvas.alpha_composite(rim)

    # Soft teal halo under the microphone, then the crisp light microphone itself.
    halo = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    halo_draw = ImageDraw.Draw(halo)
    microphone_shapes(halo_draw, (100, 247, 225, 150))
    halo = halo.filter(ImageFilter.GaussianBlur(radius=28 * S))
    canvas.alpha_composite(halo)

    mic = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    mic_draw = ImageDraw.Draw(mic)
    microphone_shapes(mic_draw, (241, 255, 248, 255))
    # Tiny top-left highlight on the capsule for a little depth.
    gloss = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gloss_draw = ImageDraw.Draw(gloss)
    gloss_draw.rounded_rectangle(
        (scaled(445), scaled(255), scaled(462), scaled(465)),
        radius=scaled(9),
        fill=(255, 255, 255, 95),
    )
    gloss = gloss.filter(ImageFilter.GaussianBlur(radius=6 * S))
    mic.alpha_composite(gloss)
    canvas.alpha_composite(mic)

    master = canvas.resize((MASTER, MASTER), Image.Resampling.LANCZOS)
    master_path = RESOURCES / "AppIcon-1024.png"
    master.save(master_path, optimize=True)

    with tempfile.TemporaryDirectory(prefix="MicGateIconset-") as temp:
        iconset = Path(temp) / "AppIcon.iconset"
        iconset.mkdir()
        for size in (16, 32, 128, 256, 512):
            small = master.resize((size, size), Image.Resampling.LANCZOS)
            small.save(iconset / f"icon_{size}x{size}.png")
            double = master.resize((size * 2, size * 2), Image.Resampling.LANCZOS)
            double.save(iconset / f"icon_{size}x{size}@2x.png")
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(RESOURCES / "AppIcon.icns")], check=True)

    print(f"Wrote {master_path} and {RESOURCES / 'AppIcon.icns'}")


if __name__ == "__main__":
    main()
