Tcl scripts for Vivado builds and xsim simulation runs.

## Model and texture initialization

Generate geometry with: python scripts/generate_cube_bram.py

Then fill labeled RGB332 slots in place:
python scripts/generate_texture_bram.py "1=grass.png" "2=stone.png"

Install Pillow: python -m pip install -r scripts/requirements-textures.txt

Use --output for a separate image and --csv for a readable texel listing.
See [texture_format.md](../docs/architecture/spec/texture_format.md) for the full contract.
