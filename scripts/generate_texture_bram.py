#!/usr/bin/env python3
"""Fill RGB332 texture slots in the BRAM image produced by generate_cube_bram.py.

Usage:
    python scripts/generate_texture_bram.py 1=grass.png 2=stone.png
    python scripts/generate_texture_bram.py --input cube_init.txt \
        --output textured_cube.txt --csv texels.csv 1=grass.png

Requires Pillow. Unspecified texture slots and all geometry/header words are
preserved. The resulting image still contains exactly 1024 binary words.
"""
import argparse
import csv
import os
from pathlib import Path
import tempfile

from generate_cube_bram import (
    BRAM_WORDS, DEFAULT_OUTPUT, FACE_BASE, HEADER_ADDR, MAX_FACES,
    TEXTURE_SZ, TEXTURE_WORDS,
)

TEXTURE_COUNT = 6
WORDS_PER_TEXTURE = TEXTURE_SZ * TEXTURE_SZ // 4


def parse_texture(value):
    """Parse ID=path, including paths containing '=' after the first one."""
    label, separator, filename = value.partition("=")
    if not separator or not filename or label not in ("1", "2", "3", "4", "5", "6"):
        raise argparse.ArgumentTypeError("Texture must be ID=path with ID from 1 to 6")
    return int(label), Path(filename)


def load_bram(path):
    lines = path.read_text(encoding="ascii").splitlines()
    if len(lines) != BRAM_WORDS:
        raise ValueError(f"{path}: expected exactly {BRAM_WORDS} words")
    if any(len(line) != 32 or set(line) - {"0", "1"} for line in lines):
        raise ValueError(f"{path}: every line must contain exactly 32 binary digits")
    words = [int(line, 2) for line in lines]
    count = words[HEADER_ADDR]
    if not 1 <= count <= MAX_FACES:
        raise ValueError(f"{path}: invalid face-count header {count}")
    base = FACE_BASE + 3 * count
    if base + TEXTURE_WORDS > HEADER_ADDR:
        raise ValueError("Texture region overlaps the model header")
    return words, base


def rgb332(red, green, blue):
    """Keep the high 3 red bits, high 3 green bits, and high 2 blue bits."""
    return (red & 0xE0) | ((green >> 3) & 0x1C) | (blue >> 6)


def sample_texture(path):
    """Sample a 16x16 row-major grid; no filtering, averaging, or alpha blending."""
    try:
        from PIL import Image
    except ImportError as error:
        raise RuntimeError("Pillow is required: python -m pip install Pillow") from error
    with Image.open(path) as original:
        width, height = original.size
        if width < TEXTURE_SZ or height < TEXTURE_SZ:
            raise ValueError(f"{path}: image must be at least 16 pixels in each dimension")
        # RGB332 has no alpha channel. Use stored RGB, not a background blend.
        image = original.convert("RGB")
        samples = []
        for v in range(TEXTURE_SZ):
            source_y = v * height // TEXTURE_SZ
            for u in range(TEXTURE_SZ):
                source_x = u * width // TEXTURE_SZ
                red, green, blue = image.getpixel((source_x, source_y))
                samples.append((u, v, source_x, source_y, red, green, blue,
                                rgb332(red, green, blue)))
    return samples


def apply_textures(words, texture_base, sources):
    """Validate/sample all sources before the caller writes any output."""
    if not 1 <= len(sources) <= TEXTURE_COUNT:
        raise ValueError("Supply 1 to 6 labeled texture images")
    labels = [texture_id for texture_id, _ in sources]
    if len(set(labels)) != len(labels):
        raise ValueError("Duplicate texture IDs are not allowed")
    if any(not 1 <= texture_id <= TEXTURE_COUNT for texture_id in labels):
        raise ValueError("Texture IDs must be 1 to 6")
    result = list(words)
    rows = []
    for texture_id, path in sorted(sources):
        samples = sample_texture(path)
        base = texture_base + (texture_id - 1) * WORDS_PER_TEXTURE
        for start in range(0, len(samples), 4):
            result[base + start // 4] = sum(
                samples[start + lane][-1] << (8 * lane) for lane in range(4)
            )
        for p, sample in enumerate(samples):
            rows.append((texture_id, *sample, base + p // 4, p % 4))
    return result, rows


def write_bram(path, words):
    """Replace the output atomically, including when it is also the input."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w", encoding="ascii", newline="\n", dir=path.parent,
            prefix=path.name + ".", suffix=".tmp", delete=False
        ) as output:
            temporary = Path(output.name)
            output.writelines(f"{word:032b}\n" for word in words)
        os.replace(temporary, path)
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("textures", nargs="+", type=parse_texture, metavar="ID=IMAGE")
    parser.add_argument("--input", type=Path, default=DEFAULT_OUTPUT,
                        help="Existing 1024-word BRAM image (default: rtl/data/cube_init.txt)")
    parser.add_argument("-o", "--output", type=Path,
                        help="Output BRAM image (default: update --input in place)")
    parser.add_argument("--csv", type=Path,
                        help="Optional readable texel listing for supplied IDs, in ID/row/column order")
    args = parser.parse_args()
    output = args.output or args.input
    try:
        protected = {args.input.resolve(), output.resolve()}
        image_paths = {path.resolve() for _, path in args.textures}
        if output.resolve() in image_paths:
            raise ValueError("BRAM output must not overwrite a source image")
        if args.csv and args.csv.resolve() in protected | image_paths:
            raise ValueError("CSV output must be separate from BRAM and source images")
        words, texture_base = load_bram(args.input)
        result, rows = apply_textures(words, texture_base, args.textures)
        if args.csv:
            args.csv.parent.mkdir(parents=True, exist_ok=True)
            with args.csv.open("w", encoding="ascii", newline="") as csv_file:
                writer = csv.writer(csv_file)
                writer.writerow(("texture_id", "u", "v", "source_x", "source_y",
                                 "r8", "g8", "b8", "rgb332", "word_address", "byte_lane"))
                writer.writerows(rows)
        write_bram(output, result)
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(2, f"error: {error}\n")
    print(f"Wrote {BRAM_WORDS} words to {output}; texture base = {texture_base}")
    print("Updated texture IDs: " + ", ".join(str(t) for t, _ in sorted(args.textures)))


if __name__ == "__main__":
    main()
