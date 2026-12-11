#!/usr/bin/env python3
"""Prepare 256x256 pixel-art source textures for the grass-block importer."""
import argparse
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "rtl/data/textures/minecraft_grass"
DEFAULT_OUTPUT = ROOT / "rtl/data/textures/minecraft_grass_256"
TEXTURES = (
    (1, "grass_carried.png", "grass_top.png"),
    (2, "dirt.png", "dirt.png"),
    (3, "grass_side_carried.png", "grass_side.png"),
)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for texture_id, source_name, output_name in TEXTURES:
        destination = args.output / output_name
        with Image.open(SOURCE / source_name) as source:
            source.convert("RGB").resize(
                (256, 256), Image.Resampling.NEAREST
            ).save(destination)
        print(f"{texture_id}={destination} (256x256, nearest-neighbor)")
    (args.output / "README.md").write_text(
        "# Grass-block source textures (256x256)\n\n"
        "Generated with scripts/prepare_grass_textures.py from the existing "
        "Mojang 16x16 source assets. Each original texel becomes a 16x16 "
        "solid-color area, matching the reference pixel-art style.\n\n"
        "IDs: 1=grass_top.png, 2=dirt.png, 3=grass_side.png.\n\n"
        "Nearest-neighbor enlargement preserves the source pattern; it does "
        "not add detail. GPU sampling resolution is controlled separately. "
        "Original attribution and provenance are in "
        "../minecraft_grass/README.md and sources.json.\n", encoding="utf-8"
    )

if __name__ == "__main__":
    main()
