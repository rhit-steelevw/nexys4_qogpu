#!/usr/bin/env python3
"""Generate the cube BRAM image specified by docs/architecture/spec/memory_map.md.

One 32-bit binary word per line; line 1 is address 0. XYZ uses signed
16.16 fixed point after mesh-wide normalization to radius 0.95 about the origin.
IDs remain 1-based. Textures are black (no texels were
provided), and reserved storage is zero. No third-party packages required.

The ROM has 2**W words (--addr-width, default 10) and the model header sits in
the last word. The word at TEXTURE_BASE = 144 + 3*faces is the texture header
(rule 21): bits 7:0 = N (1..255, and 0 means 256), the other bits 0. The six
N x N textures follow it, S = ceil(N*N/4) words each.
"""

import argparse
import math
from pathlib import Path

NORMALIZATION_RADIUS = 0.95
TEXTURE_SZ = 16          # UV corner range 0..15 (fractions of the texture), not N
DEFAULT_ADDR_W = 10      # 1024 words
MIN_ADDR_W, MAX_ADDR_W = 10, 17
DEFAULT_TEX_N = 16
MAX_TEX_N = 256
VERTEX_BASE = 0
FACE_BASE = VERTEX_BASE + 24 * 6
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


def tex_stride(n):
    return (n * n + 3) // 4


def texture_header(n):
    """Header word for texture size n; 256 is stored as 0."""
    if not 1 <= n <= MAX_TEX_N:
        raise ValueError(f"Texture size must be 1 to {MAX_TEX_N}")
    return n & 0xFF


def decode_texture_header(word):
    if word >> 8:
        raise ValueError(f"Texture header {word:#x} has non-zero upper bits")
    return word & 0xFF or MAX_TEX_N


def max_faces(addr_width):
    # loose bound, N = 1; the exact capacity is checked once N is known
    return (2 ** addr_width - 1 - FACE_BASE - (1 + 6)) // 3


def check_addr_width(addr_width):
    if not MIN_ADDR_W <= addr_width <= MAX_ADDR_W:
        raise ValueError(f"Address width must be {MIN_ADDR_W} to {MAX_ADDR_W}")


def check_capacity(addr_width, faces, n):
    header_addr = 2 ** addr_width - 1
    base = FACE_BASE + 3 * faces
    need = base + 1 + 6 * tex_stride(n)
    if need > header_addr:
        raise ValueError(
            f"{n}x{n} textures do not fit in {2 ** addr_width} words with "
            f"{faces} faces (address width {(need + 1).bit_length()} or more needed)")
    return base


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


def build_image(vertices=VERTICES, faces=FACES, addr_width=DEFAULT_ADDR_W,
                tex_n=DEFAULT_TEX_N):
    check_addr_width(addr_width)
    words = [0] * 2 ** addr_width
    if not 1 <= len(vertices) <= 24:
        raise ValueError("The vertex region supports 1 to 24 vertices")
    if not 1 <= len(faces) <= max_faces(addr_width):
        raise ValueError(f"Header face count must be 1 to {max_faces(addr_width)}")
    words[-1] = len(faces)
    words[check_capacity(addr_width, len(faces), tex_n)] = texture_header(tex_n)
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
    # Texel data starts one word after the texture header and is zero-filled;
    # generate_texture_bram.py fills it. Remaining words are reserved, zero.
    return words


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-o", "--output", type=Path, default=DEFAULT_OUTPUT,
                        help="Output path (default: rtl/data/cube_init.txt in repo)")
    parser.add_argument("--addr-width", type=int, default=DEFAULT_ADDR_W, metavar="W",
                        help=f"ROM depth 2**W words, {MIN_ADDR_W}..{MAX_ADDR_W} (default {DEFAULT_ADDR_W})")
    parser.add_argument("--tex-size", type=int, default=DEFAULT_TEX_N, metavar="N",
                        help=f"texture size N x N, 1..{MAX_TEX_N} (default {DEFAULT_TEX_N})")
    args = parser.parse_args()
    try:
        words = build_image(addr_width=args.addr_width, tex_n=args.tex_size)
    except ValueError as error:
        parser.exit(2, f"error: {error}\n")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="ascii", newline="\n") as output:
        output.writelines(f"{word:032b}\n" for word in words)
    print(f"Wrote {len(words)} words to {args.output}")
    print(f"Header word {len(words) - 1}: {len(FACES)} faces. "
          f"Texture header (N = {args.tex_size}) at word {FACE_BASE + 3 * len(FACES)}; "
          "texels and reserved words are zero-filled.")


if __name__ == "__main__":
    main()
