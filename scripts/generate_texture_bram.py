#!/usr/bin/env python3
"""Fill RGB332 texture slots in the BRAM image produced by generate_cube_bram.py.

Usage:
    python scripts/generate_texture_bram.py 1=grass.png 2=stone.png
    python scripts/generate_texture_bram.py --input cube_init.txt \
        --output textured_cube.txt --csv texels.csv 1=grass.png

Requires Pillow. Unspecified texture slots and all geometry/header words are
preserved. The image keeps its length (2**W words, 1024 to 131072). --size N
(1..256) resamples every texture at N x N and rewrites the texture header word;
without it the size already in the image is kept.
"""
import argparse
import csv
import os
from pathlib import Path
import tempfile

from generate_cube_bram import (
    DEFAULT_OUTPUT, FACE_BASE, MAX_ADDR_W, MAX_TEX_N, MIN_ADDR_W, TEXTURE_SZ,
    decode_texture_header, max_faces, tex_stride, texture_header,
)

TEXTURE_COUNT = 6
MIN_SOURCE = TEXTURE_SZ      # smallest accepted source image, pixels per side


def parse_texture(value):
    """Parse ID=path, including paths containing '=' after the first one."""
    label, separator, filename = value.partition("=")
    if not separator or not filename or label not in ("1", "2", "3", "4", "5", "6"):
        raise argparse.ArgumentTypeError("Texture must be ID=path with ID from 1 to 6")
    return int(label), Path(filename)


def load_bram(path):
    lines = path.read_text(encoding="ascii").splitlines()
    if len(lines) not in {2 ** w for w in range(MIN_ADDR_W, MAX_ADDR_W + 1)}:
        raise ValueError(f"{path}: line count must be 2**W for W = {MIN_ADDR_W}..{MAX_ADDR_W}")
    if any(len(line) != 32 or set(line) - {"0", "1"} for line in lines):
        raise ValueError(f"{path}: every line must contain exactly 32 binary digits")
    words = [int(line, 2) for line in lines]
    count = words[-1]
    if not 1 <= count <= max_faces(len(words).bit_length() - 1):
        raise ValueError(f"{path}: invalid face-count header {count}")
    base = FACE_BASE + 3 * count          # texture header word
    n = decode_texture_header(words[base])
    if base + 1 + 6 * tex_stride(n) > len(words) - 1:
        raise ValueError("Texture region overlaps the model header")
    return words, base


def rgb332(red, green, blue):
    """Keep the high 3 red bits, high 3 green bits, and high 2 blue bits."""
    return (red & 0xE0) | ((green >> 3) & 0x1C) | (blue >> 6)


def sample_texture(path, n=TEXTURE_SZ):
    """Sample an n x n row-major grid; no filtering, averaging, or alpha blending."""
    try:
        from PIL import Image
    except ImportError as error:
        raise RuntimeError("Pillow is required: python -m pip install Pillow") from error
    with Image.open(path) as original:
        width, height = original.size
        if width < MIN_SOURCE or height < MIN_SOURCE:
            raise ValueError(f"{path}: image must be at least {MIN_SOURCE} pixels in each dimension")
        # RGB332 has no alpha channel. Use stored RGB, not a background blend.
        image = original.convert("RGB")
        samples = []
        for v in range(n):
            source_y = v * height // n
            for u in range(n):
                source_x = u * width // n
                red, green, blue = image.getpixel((source_x, source_y))
                samples.append((u, v, source_x, source_y, red, green, blue,
                                rgb332(red, green, blue)))
    return samples


def apply_textures(words, texture_base, sources, size=None):
    """Validate/sample all sources before the caller writes any output.

    texture_base is the texture header word; texel data starts one word later.
    size = None keeps the N already in the header; otherwise the header is
    rewritten and the old texel region is cleared.
    """
    if not 1 <= len(sources) <= TEXTURE_COUNT:
        raise ValueError("Supply 1 to 6 labeled texture images")
    labels = [texture_id for texture_id, _ in sources]
    if len(set(labels)) != len(labels):
        raise ValueError("Duplicate texture IDs are not allowed")
    if any(not 1 <= texture_id <= TEXTURE_COUNT for texture_id in labels):
        raise ValueError("Texture IDs must be 1 to 6")
    result = list(words)
    n = decode_texture_header(words[texture_base])
    if size is not None and size != n:
        n = size
        stale = 6 * tex_stride(decode_texture_header(words[texture_base]))
        result[texture_base + 1:texture_base + 1 + stale] = [0] * stale
    stride = tex_stride(n)
    if texture_base + 1 + 6 * stride > len(words) - 1:
        raise ValueError(
            f"{n}x{n} textures need {texture_base + 1 + 6 * stride} words before the "
            f"model header; the image has {len(words) - 1}")
    result[texture_base] = texture_header(n)
    rows = []
    for texture_id, path in sorted(sources):
        samples = sample_texture(path, n)
        base = texture_base + 1 + (texture_id - 1) * stride
        result[base:base + stride] = [0] * stride
        for start in range(0, len(samples), 4):
            result[base + start // 4] = sum(
                samples[start + lane][-1] << (8 * lane)
                for lane in range(min(4, len(samples) - start))
            )
        for p, sample in enumerate(samples):
            rows.append((texture_id, n, *sample, base + p // 4, p % 4))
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
                        help="Existing BRAM image, 2**W words (default: rtl/data/cube_init.txt)")
    parser.add_argument("-o", "--output", type=Path,
                        help="Output BRAM image (default: update --input in place)")
    parser.add_argument("--size", type=int, default=None, metavar="N",
                        help=f"texture size N x N, 1..{MAX_TEX_N} (default: keep the image's N)")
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
        if args.size is not None and not 1 <= args.size <= MAX_TEX_N:
            raise ValueError(f"--size must be 1 to {MAX_TEX_N}")
        words, texture_base = load_bram(args.input)
        result, rows = apply_textures(words, texture_base, args.textures, args.size)
        if args.csv:
            args.csv.parent.mkdir(parents=True, exist_ok=True)
            with args.csv.open("w", encoding="ascii", newline="") as csv_file:
                writer = csv.writer(csv_file)
                writer.writerow(("texture_id", "tex_size", "u", "v", "source_x", "source_y",
                                 "r8", "g8", "b8", "rgb332", "word_address", "byte_lane"))
                writer.writerows(rows)
        write_bram(output, result)
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(2, f"error: {error}\n")
    print(f"Wrote {len(result)} words to {output}; texture header at {texture_base}, "
          f"N = {decode_texture_header(result[texture_base])}")
    print("Updated texture IDs: " + ", ".join(str(t) for t, _ in sorted(args.textures)))


if __name__ == "__main__":
    main()
