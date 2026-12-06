# Texture Format and BRAM Generation

Team 05 — QOGPU Graphics Pipeline

The cube prototype stores six 16 × 16 RGB332 textures in the combined [model BRAM image](memory_map.md). [generate_texture_bram.py](../../../scripts/generate_texture_bram.py) fills labeled slots from source images. This document defines their encoding and the contract for future E-stage texture mapping. No texture-mapping RTL is added by the generator.

## Generator workflow

Install Pillow in the Python environment used to run the script:

```powershell
python -m pip install -r scripts/requirements-textures.txt
```

Generate geometry first, then supply one to six labeled images:

```powershell
python scripts/generate_cube_bram.py
python scripts/generate_texture_bram.py "1=C:/Textures/grass.png" "2=C:/Textures/stone.png" "6=C:/Textures/planks.png"
```

The second command updates `rtl/data/cube_init.txt` in place. Labels are unique IDs in 1–6, may be nonconsecutive, and may be supplied in any order. The ID selects the slot referenced by a vertex's `TextureID`; import order does not select the slot.

To keep a separate textured image and a readable listing:

```powershell
python scripts/generate_texture_bram.py --input rtl/data/cube_init.txt --output rtl/data/cube_textured.txt --csv texture_pixels.csv "1=C:/Textures/grass.png" "2=C:/Textures/stone.png"
```

Use the output file as the asset ROM's `INIT_FILE`. Existing build scripts stage `cube_init.txt`; choosing another filename requires corresponding build configuration.

The importer preserves geometry, the face-count header, reserved memory, and unspecified texture slots. Missing slots are black in a fresh geometry image. Repeated importer runs can add or replace slots. Running the geometry generator again clears all textures, so rerun the importer afterward.

The result remains exactly 1,024 lines of 32 binary digits. The script fills allocated slots rather than appending beyond word 1023, which holds the header. All images are sampled before the BRAM file is changed.

## Image sampling

Supply one image per slot, at least 16 pixels wide and 16 pixels high. PNG is suitable for Minecraft-style pixel art. Larger rectangular images and dimensions not divisible by 16 are supported.

For output texel `(u,v)`, with both coordinates in 0–15, sample exactly one source pixel:

```text
source_x = floor(u * source_width  / 16)
source_y = floor(v * source_height / 16)
```

There is no averaging, filtering, or interpolation. A 256 × 256 image is sampled at source positions 0, 16, 32, ..., 240 along each axis.

The origin is top-left; U increases rightward and V downward. Use the stored image orientation. Only the first frame of a multi-frame image is sampled. Crop a texture atlas or animation strip to the intended tile before import: the entire supplied image is treated as one texture.

RGB332 has no alpha. Transparency is discarded without blending, so even a transparent pixel contributes its stored RGB. Opaque inputs are recommended.

## Texel color encoding

Keep the most significant source bits to form one color byte:

| Channel | Conversion | RGB332 bits | Range |
| --- | --- | --- | ---: |
| Red | `r3 = r8 >> 5` | [7:5] | 0–7 |
| Green | `g3 = g8 >> 5` | [4:2] | 0–7 |
| Blue | `b2 = b8 >> 6` | [1:0] | 0–3 |

```text
texel = (r3 << 5) | (g3 << 2) | b2
```

Low bits are discarded; there is no dithering or gamma conversion. Black is `0x00`, red `0xE0`, green `0x1C`, blue `0x03`, and white `0xFF`. This matches the RGB332 framebuffer.

Separate R/G/B words would increase storage and change the existing format. The optional CSV retains the sampled 8-bit channels for inspection.

## Texture addressing and word packing

Read N, the face count, from model header word 1023. Addresses below refer to 32-bit words, not bytes.

| Item | Definition |
| --- | --- |
| Texture ID `t` | 1–6, matching vertex `TextureID` |
| Texels per texture | 256 |
| Words per texture | 64 |
| Total texture storage | 384 words / 1,536 bytes |
| Texture region | `TEXTURE_BASE = 144 + 3*N` |
| Texture base | `T_base(t) = TEXTURE_BASE + 64*(t-1)` |
| Linear texel index | `p = 16*v + u` |
| Word address | `T_base(t) + floor(p/4)` |
| Byte lane | `p mod 4` |

Order is row-major: `(0,0), (1,0), ..., (15,0), (0,1), ...`. Four successive texels occupy each word:

| Word bits | Contents |
| --- | --- |
| [7:0] | Texel `4*k + 0` |
| [15:8] | Texel `4*k + 1` |
| [23:16] | Texel `4*k + 2` |
| [31:24] | Texel `4*k + 3` |

Red, green, blue, and white in the first four positions produce word `0xFF031CE0`, written as:

```text
11111111000000110001110011100000
```

Bit 31 is printed on the left; the earliest texel is in the low byte on the right. For the 12-face cube, textures begin at word 180. Texture 2 starts at 244, and texture 6 occupies words 500–563. Its final texel is in word 563, lane 3.

Extract the sampled color after a read:

```text
color_rgb332 = (word_data >> (8 * byte_lane)) & 0xFF
```

## Readable CSV format

With `--csv`, each supplied texture contributes 256 rows, sorted by texture ID, V, then U. All numeric fields are decimal.

| Column | Meaning |
| --- | --- |
| `texture_id` | Slot ID, 1–6 |
| `u`, `v` | Output texel coordinates, 0–15 |
| `source_x`, `source_y` | Sampled source pixel coordinates |
| `r8`, `g8`, `b8` | Original sampled 8-bit channels |
| `rgb332` | Packed byte, 0–255 |
| `word_address` | Address in the combined BRAM image |
| `byte_lane` | Byte lane, 0–3 |

The CSV is for inspection and software reference, not a second hardware format.

## E-stage mapping requirements

Texture generation alone does not enable texturing. The pipeline needs these additional connections and rules:

1. B fetches each vertex's `Xt`, `Yt`, and `TextureID` at offsets 3, 4, and 5 of its six-word record. C passes them through while transforming position.
2. For the cube, all three vertex texture IDs should match. Pass one constant ID with the triangle rather than interpolating IDs; define an error policy for mismatches.
3. Carry UVs into triangle setup. The current orthographic transform permits affine barycentric interpolation: `u = wA*uA + wB*uB + wC*uC`, and likewise for V. Associate each weight with the correct vertex under the rasterizer's edge convention.
4. Proposed initial sampling rule: keep fractional precision during UV interpolation, then floor and clamp U/V to 0–15. Select one texel without blending. Perspective projection, if added later, needs a separately defined perspective-correct interpolation rule.
5. Derive the texture base from the same frame's header. Compute word address and lane, perform a synchronous read, and carry the lane and fragment metadata through its latency.
6. Define memory access before integration. The asset ROM currently has one read port used by B. E needs arbitration and a response protocol, a second BRAM port, or a separate texture memory/cache.
7. Feed the extracted RGB332 byte into the fragment color path. Apply depth cueing at the agreed stage if retained. Preserve valid/ready behavior, depth ordering, and frame markers while waiting for texture data.

The generator preserves the cube's existing UV orientation. Reassigning texture corners to vertices is a geometry/UV change, not an image-packing change.

## Verification

With Pillow installed:

```powershell
python -B -m unittest discover -s tb -p test_generate_texture_bram.py -v
```

Synthetic-image tests cover stepped sampling, row order, nonmultiple dimensions, quantization, byte-lane packing, labels, CSV, repeated imports, variable face counts through 165, rejected inputs, and preservation of other memory regions.

## First asset test

The [Minecraft grass block fixture](../../../rtl/data/textures/minecraft_grass/README.md) uses Mojang's opaque grass top, dirt bottom, and grass-side images in slots 1, 2, and 3. The cube generator assigns all four side faces to slot 3 and keeps the side UVs upright. The main cube_init.txt image now includes these textures; follow the fixture's two-command rebuild instructions to reproduce it.
