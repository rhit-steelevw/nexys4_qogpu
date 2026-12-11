# Scale2x grass-block board configuration

This configuration uses the variable texture header introduced in commit
97b9147, with the Ada/XBUS CPU board wrapper.

- Source PNGs: rtl/data/textures/minecraft_grass_256/ (256x256).
- Rendered texture size: 147x147 RGB332, six slots reserved.
- Asset ROM: 32768 32-bit words (ASSET_ADDR_W=15).
- Texture-size header: word 180, value 0x00000093 (147).
- Texture data base: word 181; stride ceil(147*147/4)=5403 words.
- Last texture word: 32598; model face count: word 32767, value 12.
- 148x148 would exceed this ROM capacity; 256x256 for six slots exceeds the
  board budget beside the CPU, depth buffer, and double-buffered framebuffer.
- Scanout: UPSCALE=SCALE2X, explicitly passed through both CPU/GPU wrappers.

147 is the maximum for this selected ROM allocation, not a claim that every
possible alternative BRAM packing or slot-count arrangement has been explored.
The allocation budgets at most 32 BRAM36 blocks for assets, leaving room beside
the previous approximately 78-block CPU/GPU configuration.

Generate assets using the repository-local Pillow environment:

```powershell
./build/texture-tools/Scripts/python.exe scripts/prepare_grass_textures.py
./build/texture-tools/Scripts/python.exe scripts/generate_cube_bram.py --addr-width 15 --tex-size 147 -o rtl/data/cube_tex147.txt
./build/texture-tools/Scripts/python.exe scripts/generate_texture_bram.py --input rtl/data/cube_tex147.txt "1=rtl/data/textures/minecraft_grass_256/grass_top.png" "2=rtl/data/textures/minecraft_grass_256/dirt.png" "3=rtl/data/textures/minecraft_grass_256/grass_side.png"
```

The source images are nearest-neighbor enlargements of the existing Mojang
16x16 pixel art, matching the grass-block reference. They preserve its deliberate
block pattern; enlarging them does not invent additional surface detail.

Build and load from a Vivado-configured terminal:

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && make bit-cpu-gpu-grass"
cmd /c "call D:\Vivado\2024.2\settings64.bat && make program-cpu-gpu"
```

Full CPU simulation of this image (intentional software pause disabled):

```powershell
$env:ASSET_IMAGE='cube_tex147.txt'
$env:ASSET_ADDR_W='15'
cmd /c "call D:\Vivado\2024.2\settings64.bat && make sim-neorv32-gpu-xbus"
```

The binary output remains build/bit/cpu_gpu/nexys_a7_cpu_gpu_top.bit. The build
log prints CPU_GPU_CONFIG and the bound UPSCALE/ASSET_ADDR_W parameters so the
configuration can be verified rather than inferred from the picture.

## Validation status

Python texture-import tests (12), variable texture package/unit/header tests,
Scale2x unit/scanout tests, and the full Ada CPU/GPU simulation passed. The
CPU/GPU simulation completed at 48.976775 ms with the 147x147 image.

The board build is NOT timing-qualified: placement reported WNS=-7.283 ns
at 100 MHz. Routing was halted at the user's request before a new bitstream
was produced. The board was not reprogrammed. Further timing work is needed
before loading this configuration.
