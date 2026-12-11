
# Hard-coded Input Memory Map

The separate asset ROM stores the initial cube inputs for Block B in a 32-bit-wide BRAM containing 1,024 words (4 KiB). This map covers only the hard-coded vertex, face, and texture inputs; frame/depth buffers and CPU/X-bus addresses are outside its scope, and CPU and X-bus addresses are in the System Memory Map section at the end.

BRAM addresses are **word addresses**, starting at zero. Each word contains four bytes, so `byte_offset = 4 * word_address`. All ranges below are inclusive and relative to the start of this BRAM; the ROM is not on the CPU bus, so no system bus base address is assigned.

## Model header

Word 1023 is an unsigned 32-bit face count, read by Block B at the start of every accepted frame. For the cube it contains 12, so the final initialization-file line is `00000000000000000000000000001100`. A word rather than a byte matches the existing BRAM port. Placing it at the end preserves the cube's vertex, face, and texture addresses. The header must be regenerated for older images, whose final word was zero.

The table below shows the 12-face cube. For a model with N faces, preserve the record formats and use:

`FACE_BASE = 144`, `TEXTURE_BASE = 144 + 3*N`, `RESERVED_BASE = TEXTURE_BASE + 384`, and `HEADER_ADDR = 1023`.

Six 16×16 RGB332 texture slots remain reserved immediately after the face table. The largest supported count is `floor((1023 - 144 - 384)/3) = 165`; the last texture word then occupies address 1022. Counts of zero or above 165 are faults. An empty model needs a separate completion protocol before it can be supported.

The vertex allocation remains 24 records at addresses 0–143. This header enables more faces, including meshes that reuse those vertices, but it does not add more vertex capacity or enlarge BRAM. More than 24 vertices requires another layout revision. Vertex IDs remain 1-based.

## Input regions

| Input | BRAM word addresses (decimal) | Byte offsets (hex, inclusive) | Size |
| --- | --- | --- | --- |
| Vertices 1–24 | 0–143 | 0x000–0x23F | 576 bytes |
| Faces 1–12 | 144–179 | 0x240–0x2CF | 144 bytes |
| Texture 1 | 180–243 | 0x2D0–0x3CF | 256 bytes |
| Texture 2 | 244–307 | 0x3D0–0x4CF | 256 bytes |
| Texture 3 | 308–371 | 0x4D0–0x5CF | 256 bytes |
| Texture 4 | 372–435 | 0x5D0–0x6CF | 256 bytes |
| Texture 5 | 436–499 | 0x6D0–0x7CF | 256 bytes |
| Texture 6 | 500–563 | 0x7D0–0x8CF | 256 bytes |
| Reserved (initialize to zero) | 564–1022 | 0x8D0–0xFFB | 1,836 bytes |
| Model header: face count | 1023 | 0xFFC–0xFFF | 4 bytes |
| **Used input storage** | **0–563 plus 1023 (565 words)** | **0x000–0x8CF plus 0xFFC–0xFFF** | **2,260 bytes** |

## Base definitions

The region bases are derived by placing the inputs consecutively:

| Constant | Word address (decimal) | Byte offset (hex) | Definition |
| --- | --- | --- | --- |
| `VERTEX_BASE` | 0 | 0x000 | Start of BRAM |
| `FACE_BASE` | 144 | 0x240 | `VERTEX_BASE + 24 * 6` |
| `TEXTURE_BASE` | 180 | 0x2D0 | `FACE_BASE + 3 * N` (N = 12 for this cube) |
| `RESERVED_BASE` | 564 | 0x8D0 | `TEXTURE_BASE + 6 * 64` (must not exceed 1023) |
| `HEADER_ADDR` | 1023 | 0xFFC | Fixed face-count word, outside the data regions |

Vertex, face, and texture IDs are **1-based**. For vertex ID `v` (1–24), face ID `f` (1–12), and texture ID `t` (1–6), the record bases in words are:

```text
V_base(v) = VERTEX_BASE  + 6  * (v - 1)
F_base(f) = FACE_BASE    + 3  * (f - 1)
T_base(t) = TEXTURE_BASE + 64 * (t - 1)
```

Multiply any base by four to obtain its byte offset.

## Vertex fields

Each vertex occupies six words (24 bytes), in the order `X, Y, Z, Xt, Yt, TextureID`.

| Field | Word address | Byte offset within vertex | Encoding |
| --- | --- | --- | --- |
| X | `V_base(v) + 0` | 0x00 | Signed 32-bit 16.16 fixed point |
| Y | `V_base(v) + 1` | 0x04 | Signed 32-bit 16.16 fixed point |
| Z | `V_base(v) + 2` | 0x08 | Signed 32-bit 16.16 fixed point |
| Xt | `V_base(v) + 3` | 0x0C | 32-bit integer, 0–15 |
| Yt | `V_base(v) + 4` | 0x10 | 32-bit integer, 0–15 |
| TextureID | `V_base(v) + 5` | 0x14 | 32-bit integer, 1–6 |

For example, vertex 1 occupies words 0–5, vertex 2 occupies words 6–11, and vertex 24 occupies words 138–143. Coordinate encodings include `+1.0 = 0x00010000`, `0.0 = 0x00000000`, and `-1.0 = 0xFFFF0000` (two's complement). Store original model coordinates at the intended model scale.

## Face fields

Each triangular face occupies three words (12 bytes). Preserve the software renderer's vertex order to preserve winding.

| Field | Word address | Byte offset within face | Encoding / meaning |
| --- | --- | --- | --- |
| A | `F_base(f) + 0` | 0x00 | 32-bit integer, first vertex ID (1–24) |
| B | `F_base(f) + 1` | 0x04 | 32-bit integer, second vertex ID (1–24) |
| C | `F_base(f) + 2` | 0x08 | 32-bit integer, third vertex ID (1–24) |

## Texture addressing and packing

Each of the six textures contains 16 × 16 RGB332 texels: 256 bytes, packed four texels per word (64 words). Texels are stored in row order: `(0,0), (1,0), ..., (15,0), (0,1), ...`. Row zero corresponds to `Yt = 0`.

For texture coordinates `u = Xt` and `y = Yt`, both in 0–15:

```text
p            = 16 * y + u
word_address = T_base(t) + floor(p / 4)
byte_lane    = p mod 4
byte_offset  = 4 * T_base(t) + p
```

| Byte lane | Word bits | Contents |
| --- | --- | --- |
| 0 | [7:0] | First texel |
| 1 | [15:8] | Second texel |
| 2 | [23:16] | Third texel |
| 3 | [31:24] | Fourth texel |

Within each texel, red occupies bits `[7:5]`, green `[4:2]`, and blue `[1:0]`.

The initialization image is generated by [generate_cube_bram.py](../../../scripts/generate_cube_bram.py). Its `build_image(vertices, faces)` function writes the header automatically and validates count and region capacity. The geometry generator zero-fills the texture slots. [generate_texture_bram.py](../../../scripts/generate_texture_bram.py) can then populate labeled slots from images while preserving geometry and the header. See [Texture Format and BRAM Generation](texture_format.md) for source sampling, RGB332 packing, and E-stage addressing. Changing the face count moves the texture base; texture readers must use the same formula.

Source: [final memory-map discussion in the shared project context](https://chatgpt.com/share/6add1941-6c38-83e9-857a-5dc1654b5137). The current implementation extends that original cube layout with the fixed face-count header described above.

# System Memory Map (CPU and XBUS)

The NEORV32 v1.13.6 CPU (`rv32imac_zicsr_zifencei`, `ilp32`) uses 32-bit **byte addresses**. This section covers the CPU-visible regions, the GPU register window on XBUS, and the GPIO and console assignment. The asset ROM above is not on the CPU bus and has no address here. All ranges below are inclusive.

## CPU address regions

| Region | Byte addresses (hex, inclusive) | Size | Notes |
| --- | --- | --- | --- |
| IMEM (BRAM) | 0x00000000–0x0001FFFF | 128 KiB | Equals `IMEM_Size` = 131072 in `light_tasking_neorv32_config.gpr` |
| DMEM (BRAM) | 0x80000000–0x8000FFFF | 64 KiB | Equals `DMEM_Size` = 65536; holds the 8 KiB main stack and 4 KiB interrupt stack |
| GPU register window (XBUS) | 0x90000000–0x90000FFF | 4 KiB | Decoded as `adr[31:12] = 0x90000` |
| Bootloader ROM | verify (v1.13.6) | verify | Fixed by NEORV32 |
| NEORV32 IO (UART0, GPIO, CLINT) | verify (v1.13.6) | verify | Release default addresses; no address generics are overridden |

IMEM and DMEM sizes must be identical in the `neorv32_top` generics (`nexys_a7_top.vhd`) and in the Ada runtime configuration. Any other address on XBUS returns a bus error.

## Base definitions

| Constant | Byte address (hex) | Definition |
| --- | --- | --- |
| `IMEM_BASE` | 0x00000000 | `neorv32_top` default |
| `DMEM_BASE` | 0x80000000 | `neorv32_top` default |
| `GPU_BASE` | 0x90000000 | Chosen base of the GPU register window (RQ-40) |

Multiply a GPU register word offset by four to obtain its byte offset from `GPU_BASE`.

## GPU register fields

Each register occupies one 32-bit word. Access is word-wide.

| Register | Word offset | Byte offset from `GPU_BASE` | Access | Encoding / meaning |
| --- | --- | --- | --- | --- |
| CTRL | 0 | 0x000 | W | Bit 0 = start: one-cycle pulse to `gpu_top.start_i`, redraws the frame |
| STATUS | 1 | 0x004 | R | See the bit table below |
| COS_X | 4 | 0x010 | W | Signed 32-bit, order tentative (RQ-102, TBD) |
| SIN_X | 5 | 0x014 | W | Signed 32-bit (RQ-102, TBD) |
| COS_Y | 6 | 0x018 | W | Signed 32-bit (RQ-102, TBD) |
| SIN_Y | 7 | 0x01C | W | Signed 32-bit (RQ-102, TBD) |
| COS_Z | 8 | 0x020 | W | Signed 32-bit (RQ-102, TBD) |
| SIN_Z | 9 | 0x024 | W | Signed 32-bit (RQ-102, TBD) |

Words 2–3 and every word from 10 up return a bus error. The rotation registers are not implemented yet and also return a bus error until RQ-102 exposes the `rot_wr_*` inputs of `command_controller`.

STATUS bits:

| Bit | Name | Meaning |
| --- | --- | --- |
| 0 | busy | Block A busy |
| 1 | frame_done | Sticky: last frame finished, cleared by start |
| 2 | error | Block A sticky error |
| 31:3 | | Read as zero |

The GPU auto-draws the MVP scene about 1 ms after reset release, independent of the CPU. Firmware should poll `frame_done` rather than `busy`, because `busy` may take a few cycles to rise after a CTRL write.

## GPIO and console assignment

Reference: `src/board_gpio.ads` and `src/board.ads`. `IO_GPIO_NUM` = 21.

| Signal | GPIO number | Direction |
| --- | --- | --- |
| LD0–LD15 | 0–15 | Output (LD0 is also the bootloader status LED) |
| SW0–SW15 | 0–15 | Input |
| BTNC, BTNU, BTNL, BTNR, BTND | 16–20 | Input |

Console: UART0 on the USB-UART bridge, 19200 8N1, the same settings as the bootloader. BTNC also triggers a GPU redraw through the board debounce logic. All other NEORV32 IO modules are disabled.

## BRAM budget (RQ-44)

| Block | Size | RAMB36 (approx.) |
| --- | --- | --- |
| IMEM | 128 KiB | 32 |
| DMEM | 64 KiB | 16 |
| Asset ROM | 4 KiB | 1 |
| Bootloader ROM | verify | 0–2 |
| Framebuffer and depth buffer | from `nexys_a7_top_util.rpt` | TBD |
| **Available on xc7a100t** | | **135** |

## Variable texture size (rule 21)

This section supersedes the fixed 16 x 16 layout above. The word at `TEXTURE_BASE = 144 + 3*N_faces` is a texture header: bits 7:0 hold the texture size N (1..255; 0 means 256) and bits 31:8 must be 0. The six N x N textures follow it from `TEXTURE_BASE + 1`, each ceil(N*N/4) words, row-major, four texels per word, lane 0 in bits 7:0. The ROM has `2**ASSET_ADDR_W` words (10 to 17) and the face-count header is its last word. Block B faults if `TEXTURE_BASE + 1 + 6 * ceil(N*N/4)` exceeds that last address, if the header's upper bits are set, or if the face count is out of range. Rules and widths: [scale2x_texsize_plan.md](../../memos/scale2x_texsize_plan.md).

