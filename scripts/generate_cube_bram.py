#!/usr/bin/env python3
"""Generate the cube BRAM image specified by docs/architecture/spec/memory_map.md.

One 32-bit binary word per line; line 1 is address 0. XYZ uses signed
16.16 fixed point after mesh-wide normalization to radius 0.95 about the origin.
IDs remain 1-based. Textures are black (no texels were
provided), and reserved storage is zero. No third-party packages required.
"""

import argparse
import math
from pathlib import Path

NORMALIZATION_RADIUS = 0.95
TEXTURE_SZ = 16
BRAM_WORDS = 1024
VERTEX_BASE = 0
FACE_BASE = VERTEX_BASE + 24 * 6
HEADER_ADDR = BRAM_WORDS - 1
TEXTURE_WORDS = 6 * 64
MAX_FACES = (HEADER_ADDR - FACE_BASE - TEXTURE_WORDS) // 3
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / "rtl" / "data" / "cube_init.txt"

# X, Y, Z, Xt, Yt, Texture_ID, in the supplied Ada vertex order.
# Grass test: 1=top (+Y), 2=dirt bottom (-Y), 3=all four sides.
# Side UVs have V=0 at +Y so the grass fringe stays at the upper edge.
VERTICES = (
    (-1,  1,  1,  0,  0, 3),
    ( 1,  1,  1, 15,  0, 3),
    ( 1, -1,  1, 15, 15, 3),
    (-1, -1,  1,  0, 15, 3),
    (-1,  1, -1,  0,  0, 3),
    (-1,  1,  1, 15,  0, 3),
    (-1, -1,  1, 15, 15, 3),
    (-1, -1, -1,  0, 15, 3),
    (-1, -1,  1,  0,  0, 2),
    ( 1, -1,  1,  0, 15, 2),
    ( 1, -1, -1, 15, 15, 2),
    (-1, -1, -1, 15,  0, 2),
    ( 1,  1,  1,  0,  0, 3),
    ( 1,  1, -1, 15,  0, 3),
    ( 1, -1, -1, 15, 15, 3),
    ( 1, -1,  1,  0, 15, 3),
    (-1,  1, -1,  0,  0, 1),
    ( 1,  1, -1,  0, 15, 1),
    ( 1,  1,  1, 15, 15, 1),
    (-1,  1,  1, 15,  0, 1),
    (-1, -1, -1, 15, 15, 3),
    ( 1, -1, -1,  0, 15, 3),
    ( 1,  1, -1,  0,  0, 3),
    (-1,  1, -1, 15,  0, 3),
)

FACES = (
    (1, 2, 4), (3, 4, 2), (5, 6, 8), (7, 8, 6),
    (9, 10, 12), (11, 12, 10), (13, 14, 16), (15, 16, 14),
    (17, 18, 20), (19, 20, 18), (21, 22, 24), (23, 24, 22),
)


def fixed_16_16(value):
    """Encode a coordinate with nearest-even rounding and two's complement."""
    scaled = round(value * (1 << 16))
    if not -(1 << 31) <= scaled < (1 << 31):
        raise ValueError(f"Coordinate outside signed 16.16 range: {value}")
    return scaled & 0xFFFFFFFF


def normalize_mesh(vertices, target_radius=NORMALIZATION_RADIUS):
    """Scale XYZ to the target maximum radius; preserve all other fields.

    Uses one shared scale factor, without centering; an all-zero mesh is unchanged.
    Normalization occurs in floating point before fixed-point quantization;
    the 0.95 target leaves margin for quantization and rotation rounding.
    """
    if not math.isfinite(target_radius) or not 0 < target_radius <= 1:
        raise ValueError("Target radius must be finite and in (0, 1]")
    radius = math.sqrt(max(
        (x*x + y*y + z*z for x, y, z, *_ in vertices), default=0.0
    ))
    if radius == 0.0:
        return tuple(vertices)
    return tuple(
        (x * target_radius / radius, y * target_radius / radius,
         z * target_radius / radius, u, v, texture_id)
        for x, y, z, u, v, texture_id in vertices
    )


def build_image(vertices=VERTICES, faces=FACES):
    words = [0] * BRAM_WORDS
    if not 1 <= len(vertices) <= 24:
        raise ValueError("The vertex region supports 1 to 24 vertices")
    if not 1 <= len(faces) <= MAX_FACES:
        raise ValueError(f"Header face count must be 1 to {MAX_FACES}")
    words[HEADER_ADDR] = len(faces)
    for index, (x, y, z, u, v, texture_id) in enumerate(normalize_mesh(vertices)):
        if not (0 <= u < TEXTURE_SZ and 0 <= v < TEXTURE_SZ
                and 1 <= texture_id <= 6):
            raise ValueError(f"Invalid attributes for vertex {index + 1}")
        base = VERTEX_BASE + 6 * index
        words[base:base + 6] = [
            fixed_16_16(x), fixed_16_16(y), fixed_16_16(z), u, v, texture_id
        ]
    for index, face in enumerate(faces):
        if len(face) != 3 or any(not 1 <= vertex_id <= len(vertices) for vertex_id in face):
            raise ValueError(f"Invalid vertex indices for face {index + 1}")
        base = FACE_BASE + 3 * index
        words[base:base + 3] = face
    # Textures start at FACE_BASE + 3*len(faces); reserve 384 zero words.
    # All remaining words up to the fixed header are reserved and zero-filled.
    return words


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-o", "--output", type=Path, default=DEFAULT_OUTPUT,
                        help="Output path (default: rtl/data/cube_init.txt in repo)")
    args = parser.parse_args()
    words = build_image()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="ascii", newline="\n") as output:
        output.writelines(f"{word:032b}\n" for word in words)
    print(f"Wrote {len(words)} words to {args.output}")
    print(f"Header word {HEADER_ADDR}: {len(FACES)} faces. "
          f"Textures begin at word {FACE_BASE + 3 * len(FACES)}; "
          "textures and reserved words are zero-filled.")


if __name__ == "__main__":
    main()
