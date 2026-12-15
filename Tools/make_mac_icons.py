#!/usr/bin/env python3
"""Build Apps/Mac/AppIcon.icns from the iOS icon master.

The artwork stays full-bleed like the iOS icon and is shipped as a plain
.icns: macOS 26 masks app icons into the system squircle itself, while an
asset-catalog AppIcon gets wrapped in a second plate.
"""
import subprocess
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
MASTER = ROOT / "Assets/iOS-AppIcon-master.png"
OUT = ROOT / "Apps/Mac/AppIcon.icns"

ENTRIES = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]


def main():
    master = Image.open(MASTER).convert("RGB")
    with tempfile.TemporaryDirectory() as temp:
        iconset = Path(temp) / "AppIcon.iconset"
        iconset.mkdir()
        for size, scale in ENTRIES:
            suffix = "@2x" if scale == 2 else ""
            master.resize((size * scale, size * scale), Image.LANCZOS).save(iconset / f"icon_{size}x{size}{suffix}.png")
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(OUT)], check=True)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
