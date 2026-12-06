# Minecraft Grass Block Test Textures

These three original 16x16 RGBA images come from Mojang's official Bedrock sample resource pack. They are opaque, and the carried grass variants already contain green RGB values; the test does not require biome tinting or an alpha overlay. The files were downloaded without modification.

Source repository: [Mojang bedrock-samples](https://github.com/Mojang/bedrock-samples/tree/15701fa9c13923f12662984c32c124327e40e3d3/resource_pack/textures/blocks). Exact source URLs, revision, and SHA-256 hashes are recorded in [sources.json](sources.json). Minecraft textures remain Mojang/Microsoft assets; the QOGPU project does not claim authorship or relicense them.

| Texture ID | File | Cube surface | Vertices | Triangular faces |
| --- | --- | --- | --- | --- |
| 1 | [grass_carried.png](grass_carried.png) | Top, +Y | 17-20 | 9-10 |
| 2 | [dirt.png](dirt.png) | Bottom, -Y | 9-12 | 5-6 |
| 3 | [grass_side_carried.png](grass_side_carried.png) | Four sides, +/-X and +/-Z | 1-8, 13-16, 21-24 | 1-4, 7-8, 11-12 |

Side UVs place V=0 at the +Y edge, so the green fringe is at the top of each side. Top and bottom retain their previous UV orientation. Geometry positions, normalization, face order, and winding are unchanged. Slots 4-6 remain black after a fresh generation.

## Rebuild

Run from the repository root with Pillow installed:

~~~powershell
python scripts/generate_cube_bram.py
python scripts/generate_texture_bram.py "1=rtl/data/textures/minecraft_grass/grass_carried.png" "2=rtl/data/textures/minecraft_grass/dirt.png" "3=rtl/data/textures/minecraft_grass/grass_side_carried.png" --csv rtl/data/textures/minecraft_grass/texels.csv
~~~

The second command fills the main BRAM image at rtl/data/cube_init.txt. [texels.csv](texels.csv) lists all 768 sampled texels, their RGB332 values, and memory locations. Source images are already 16x16, so sampling selects each source pixel exactly once.

This is an asset-format test. The current rendering pipeline still needs UV forwarding and E-stage texture reads before the board can display the textures. The existing demo face mask selects faces 1 and 12, both side triangles; use the full-model mask when demonstrating all six cube surfaces.
