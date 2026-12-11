# Grass-block source textures (256x256)

Generated with scripts/prepare_grass_textures.py from the existing Mojang 16x16 source assets. Each original texel becomes a 16x16 solid-color area, matching the reference pixel-art style.

IDs: 1=grass_top.png, 2=dirt.png, 3=grass_side.png.

Nearest-neighbor enlargement preserves the source pattern; it does not add detail. GPU sampling resolution is controlled separately. Original attribution and provenance are in ../minecraft_grass/README.md and sources.json.
