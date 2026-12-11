# Scale2x scan-out and variable texture size

Plan: "QOGPU Plan: Scale2x scan-out and variable texture size" (Dec 11, 2026).
This file records what the code implements and where it differs from that plan.

## Display rule D1: Scale2x (vga_scanout UPSCALE = "SCALE2X")

Source pixel E with neighbours B (above), D (left), F (right), H (below), each
clamped to the 320x240 frame, becomes the 2x2 block

    e0 = D if D = B else E      e1 = F if B = F else E
    e2 = D if D = H else E      e3 = F if H = F else E

only when B /= H and D /= F; otherwise all four are E. Display-only: the
framebuffer, which verification reads back, is unchanged.

Fetch: the 5-pixel window of the NEXT source pixel is read through the existing
framebuffer port at clocks 0..4 of each source pixel (data at 1..5); `cur <= nxt`
when pix_en = 1 and x is odd. Syncs and stage timing are identical to DOUBLE.

Difference from the plan: pix_en must be at most 1 in 4 clocks (the board rate),
not 1 in 3. At 1 in 3 the last window pixel (F) is captured on the same clock the
window is handed over, so the handover would take the previous pixel's F. The
simulation assert in vga_scanout checks it.

## Variable texture size

| Rule | Definition |
|---|---|
| 21 | Texture header word at TEXTURE_BASE = 144 + 3*faces: bits 7:0 = N, bits 31:8 = 0. **N = 1..256; a byte of 0 means 256.** Data from TEXTURE_BASE + 1; six N x N textures back to back; stride S = ceil(N*N/4) words; TEXTURE_BASE + 1 + 6S <= HEADER_ADDR = 2**ASSET_ADDR_W - 1, else Block B faults. |
| 19 | texel = min(floor(c44 * N / 240), N - 1); N = 16 is today's floor(c44 / 15). c44 * N <= 61,440 (16 bits). |
| 15 | p = N*tv + tu (<= 65,535); word = data base + S*(t-1) + floor(p/4); lane = p mod 4 (lane 0 = bits 7:0). |

Vertex UVs stay 0..15 (fractions of the texture). N = 16 renders byte-identical
to the 16x16-only design.

Widths: tex_size_t is 9 bits, ROM_ADDR_MAX_W is 17 bits (six 256x256 textures
need 98,304 words), ASSET_ADDR_W is 10..17 (default 10, the 1024-word ROM).
Because a zero byte means 256, an all-zero header word is a legal N = 256 header;
Block B's capacity check is what rejects it in a ROM that is too small.

Sizes that fit (12 faces): ASSET_ADDR_W 10 -> N <= 23, 13 -> N <= 73 (64x64),
17 -> N = 256. 256x256 needs the whole 17-bit ROM (about 98,700 words, about 100
block RAMs), which will not fit beside the double-buffered framebuffer on the
Nexys A7-100T, so it is supported by the format and the simulations, not by a
bitstream on this board.

Make a bigger image:

    python scripts/generate_cube_bram.py --addr-width 13 --tex-size 64 -o rtl/data/cube_tex64.txt
    python scripts/generate_texture_bram.py --input rtl/data/cube_tex64.txt 1=grass.png
    ASSET_IMAGE=cube_tex64.txt ASSET_ADDR_W=13 make bit
