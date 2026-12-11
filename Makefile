# Wrapper around Vivado batch TCL scripts and the host Ada tools
# Needs Vivado on $PATH for sim-* and synth-*, GNAT + gprbuild for vectors/tools
#
#   make sim       every testbench (make -k sim keeps going after a failure)
#   make vectors   regenerate the golden vectors in tb/vectors/ from the Ada reference
#   make tools     build the host tools (fb2ppm) into build/ada/

VIVADO ?= vivado
VBATCH = $(VIVADO) -mode batch -nojournal -nolog -notrace
SIM    = $(VBATCH) -source scripts/sim.tcl -tclargs
SYNTH  = $(VBATCH) -source scripts/synth_ooc.tcl -tclargs
WAVE   = $(VBATCH) -source scripts/wave.tcl -tclargs
PART   = xc7a100tcsg324-1

FB_SRCS   = rtl/qogpu_pkg.vhd rtl/framebuffer.vhd
BRAM_SRCS = rtl/qogpu_pkg.vhd rtl/mem_if_pkg.vhd rtl/mem_ctrl_bram.vhd
VGA_SRCS  = rtl/qogpu_pkg.vhd rtl/vga_timing.vhd rtl/scale2x_pkg.vhd rtl/vga_scanout.vhd
SETUP_SRCS = rtl/qogpu_pkg.vhd rtl/qogpu_fx_pkg.vhd rtl/raster_pkg.vhd rtl/tri_setup.vhd
RASTER_SRCS = rtl/qogpu_pkg.vhd rtl/qogpu_fx_pkg.vhd rtl/raster_pkg.vhd rtl/raster_scan.vhd \
              rtl/depth_interp.vhd rtl/rasterizer.vhd

MEMIF_SRCS = rtl/qogpu_pkg.vhd rtl/mem_if_pkg.vhd
PIPE_SRCS  = rtl/qogpu_pkg.vhd rtl/qogpu_fx_pkg.vhd rtl/raster_pkg.vhd rtl/mem_if_pkg.vhd \
             rtl/shade_pkg.vhd rtl/texture_pkg.vhd rtl/texture_unit.vhd \
             rtl/tri_setup.vhd rtl/raster_scan.vhd rtl/depth_interp.vhd rtl/rasterizer.vhd \
             rtl/depth_test.vhd rtl/writeback.vhd rtl/draw_pipeline.vhd rtl/scene_stub.vhd
FRONT_SRCS = rtl/fx_mul.vhd rtl/asset_memory.vhd rtl/block_b.vhd rtl/block_c.vhd \
             rtl/triangle_transform.vhd
TOP_SRCS   = $(PIPE_SRCS) $(FRONT_SRCS) rtl/framebuffer.vhd rtl/clear_engine.vhd rtl/mem_mux.vhd \
             rtl/mem_ctrl_bram.vhd rtl/vga_timing.vhd rtl/scale2x_pkg.vhd rtl/vga_scanout.vhd rtl/block_a.vhd \
             rtl/gpu_top.vhd
# NEORV32 SoC (RQ-40), pinned to the release the Ada crate checks.
# Only the board build uses it: TOP_SRCS is shared with the sims and stays CPU-free.
# build_bit.tcl reads files under third_party/neorv32/ into library "neorv32".
# The ordered file list ships with NEORV32; the placeholder token is its RTL root.
# (check) file name and placeholder token in the v1.13.6 checkout.
# Needs sed, like the rm and mkdir in this Makefile (Git Bash or WSL on Windows).
NEORV32_DIR  ?= third_party/neorv32
NEORV32_TAG  := v1.13.6
NEORV32_LIST := $(NEORV32_DIR)/rtl/file_list_core.f
NEORV32_SRCS  = $(shell sed -e '/^[[:space:]]*\#/d' -e '/^[[:space:]]*$$/d' \
                  -e 's|\r$$||' -e 's|\$$NEORV32_HOME|$(NEORV32_DIR)|' $(NEORV32_LIST) 2>/dev/null)

BOARD_SRCS = $(NEORV32_SRCS) $(TOP_SRCS) rtl/board/nexys_a7_top.vhd
XDC        = constraints/nexys_a7_100t.xdc
BIT        = $(VBATCH) -source scripts/build_bit.tcl -tclargs

# every testbench; add each new sim-* target here
WAVE_TARGETS = wave-tri-setup wave-raster-scan wave-depth-interp wave-depth-interp-bypass wave-rasterizer

SIM_TARGETS = sim-framebuffer sim-clear-engine sim-counter sim-bram sim-bram-w16 \
              sim-vga-timing sim-vga-timing-100 sim-vga-scanout sim-vga-scanout-100 \
              sim-fx-mul sim-fx-mul-trunc sim-fx-pkg sim-frame-dump sim-tri-setup \
              sim-raster-scan sim-depth-interp sim-depth-interp-bypass sim-rasterizer \
              sim-depth-test sim-writeback sim-draw-pipeline sim-draw-pipeline-blue-first sim-gpu-top \
              sim-command-controller sim-triangle-fetch sim-triangle-fetch-header sim-triangle-fetch-texsize sim-vertex-transform \
              sim-shade-pkg sim-triangle-transform sim-gpu-top-cube sim-gpu-top-cube-flat \
              sim-texture-pkg sim-texture-unit sim-scale2x-pkg sim-vga-scanout-scale2x

.PHONY: sim $(SIM_TARGETS) $(WAVE_TARGETS) synth-framebuffer synth-bram synth-fx-mul synth-tri-setup synth-rasterizer \
        vectors tools build clean bit bit-flat bit-scale2x bit-double program neorv32-check

sim: $(SIM_TARGETS)

neorv32-check:
	@test "$$(git -C $(NEORV32_DIR) describe --tags --exact-match 2>/dev/null)" = "$(NEORV32_TAG)" \
	  || { echo "neorv32-check: $(NEORV32_DIR) is not at $(NEORV32_TAG)"; exit 1; }

sim-framebuffer:
	$(SIM) framebuffer_tb $(FB_SRCS) tb/framebuffer_tb.vhd

sim-clear-engine:
	$(SIM) clear_engine_tb $(FB_SRCS) rtl/mem_if_pkg.vhd rtl/clear_engine.vhd tb/clear_engine_tb.vhd

sim-depth-test:
	$(SIM) depth_test_tb rtl/depth_test.vhd tb/depth_test_tb.vhd

sim-writeback:
	$(SIM) tb_writeback rtl/writeback.vhd tb/tb_writeback.vhd

sim-draw-pipeline:
	$(SIM) draw_pipeline_tb $(TOP_SRCS) tb/frame_dump_pkg.vhd tb/draw_pipeline_tb.vhd

sim-draw-pipeline-blue-first:
	$(SIM) draw_pipeline_blue_first_tb $(TOP_SRCS) tb/frame_dump_pkg.vhd \
	    tb/draw_pipeline_tb.vhd tb/draw_pipeline_blue_first_tb.vhd

sim-gpu-top:
	$(SIM) gpu_top_tb $(TOP_SRCS) tb/frame_dump_pkg.vhd tb/gpu_top_tb.vhd

sim-command-controller:
	$(SIM) command_controller_tb rtl/qogpu_pkg.vhd rtl/block_a.vhd tb/command_controller_tb.vhd

sim-triangle-fetch:
	$(SIM) triangle_fetch_tb rtl/qogpu_pkg.vhd rtl/asset_memory.vhd rtl/block_b.vhd tb/triangle_fetch_tb.vhd

sim-triangle-fetch-header:
	$(SIM) triangle_fetch_header_tb rtl/asset_memory.vhd rtl/block_b.vhd tb/triangle_fetch_header_tb.vhd

sim-triangle-fetch-texsize:
	$(SIM) triangle_fetch_texsize_tb rtl/block_b.vhd tb/triangle_fetch_texsize_tb.vhd

sim-vertex-transform:
	$(SIM) vertex_transform_tb rtl/qogpu_fx_pkg.vhd rtl/fx_mul.vhd rtl/block_c.vhd tb/vertex_transform_tb.vhd

sim-shade-pkg:
	$(SIM) shade_pkg_tb rtl/qogpu_pkg.vhd rtl/shade_pkg.vhd tb/shade_pkg_tb.vhd

sim-triangle-transform:
	$(SIM) triangle_transform_tb rtl/qogpu_pkg.vhd rtl/qogpu_fx_pkg.vhd rtl/fx_mul.vhd 	    rtl/block_c.vhd rtl/triangle_transform.vhd tb/triangle_transform_tb.vhd

sim-gpu-top-cube:
	$(SIM) gpu_top_cube_tb $(TOP_SRCS) tb/frame_dump_pkg.vhd tb/gpu_top_cube_tb.vhd

sim-gpu-top-cube-flat:
	$(SIM) gpu_top_cube_flat_tb $(TOP_SRCS) tb/frame_dump_pkg.vhd tb/gpu_top_cube_tb.vhd \
	    tb/gpu_top_cube_flat_tb.vhd

# E5 plan (docs/memos/e5_texturing_plan.md)
TEX_SRCS = rtl/qogpu_pkg.vhd rtl/qogpu_fx_pkg.vhd rtl/raster_pkg.vhd rtl/shade_pkg.vhd rtl/texture_pkg.vhd

sim-texture-pkg:
	$(SIM) texture_pkg_tb $(TEX_SRCS) tb/texture_pkg_tb.vhd

sim-texture-unit:
	$(SIM) texture_unit_tb $(TEX_SRCS) rtl/asset_memory.vhd rtl/texture_unit.vhd tb/texture_unit_tb.vhd

bit:
	$(BIT) nexys_a7_top $(PART) $(XDC) $(BOARD_SRCS)

# fallback bitstream: nexys_a7_top_flat.bit
bit-flat: export E5_MODE = FLAT
bit-flat: neorv32-check
	$(BIT) nexys_a7_top $(PART) $(XDC) $(BOARD_SRCS)

# explicit-upscale bitstreams: nexys_a7_top_scale2x.bit, nexys_a7_top_double.bit
bit-scale2x: export UPSCALE = SCALE2X
bit-scale2x: neorv32-check
	$(BIT) nexys_a7_top $(PART) $(XDC) $(BOARD_SRCS)

bit-double: export UPSCALE = DOUBLE
bit-double: neorv32-check
	$(BIT) nexys_a7_top $(PART) $(XDC) $(BOARD_SRCS)

# make program BITFILE=build/bit/nexys_a7_top_scale2x.bit (or _flat, _double)
BITFILE ?= build/bit/nexys_a7_top.bit
program:
	$(VBATCH) -source scripts/program.tcl -tclargs $(BITFILE)

sim-counter:
	$(SIM) counter_tb rtl/counter.vhd tb/counter_tb.vhd

sim-bram:
	$(SIM) mem_ctrl_bram_tb $(BRAM_SRCS) tb/mem_ctrl_bram_tb.vhd

sim-bram-w16:
	$(SIM) mem_ctrl_bram_w16_tb $(BRAM_SRCS) tb/mem_ctrl_bram_tb.vhd tb/mem_ctrl_bram_w16_tb.vhd

# 25 MHz clock, pixel enable tied high
sim-vga-timing:
	$(SIM) vga_timing_tb rtl/vga_timing.vhd tb/vga_timing_tb.vhd

# 100 MHz clock, pixel enable one clock in four (as on the board)
sim-vga-timing-100:
	$(SIM) vga_timing_100_tb rtl/vga_timing.vhd tb/vga_timing_tb.vhd tb/vga_timing_100_tb.vhd

sim-vga-scanout:
	$(SIM) vga_scanout_tb $(VGA_SRCS) tb/vga_scanout_tb.vhd

sim-vga-scanout-100:
	$(SIM) vga_scanout_100_tb $(VGA_SRCS) tb/vga_scanout_tb.vhd tb/vga_scanout_100_tb.vhd

sim-scale2x-pkg:
	$(SIM) scale2x_pkg_tb rtl/qogpu_pkg.vhd rtl/scale2x_pkg.vhd tb/scale2x_pkg_tb.vhd

sim-vga-scanout-scale2x:
	$(SIM) vga_scanout_scale2x_tb $(VGA_SRCS) tb/vga_scanout_scale2x_tb.vhd

# rounding per numeric contract rule 5 (vectors_round.txt)
sim-fx-mul:
	$(SIM) fx_mul_tb rtl/fx_mul.vhd tb/fx_mul_tb.vhd

# truncating variant (vectors_trunc.txt), kept for comparison
sim-fx-mul-trunc:
	$(SIM) fx_mul_trunc_tb rtl/fx_mul.vhd tb/fx_mul_tb.vhd tb/fx_mul_trunc_tb.vhd

# VHDL contract helpers against the Ada golden vectors (mul.csv, viewport.csv)
sim-fx-pkg:
	$(SIM) qogpu_fx_pkg_tb rtl/qogpu_fx_pkg.vhd tb/qogpu_fx_pkg_tb.vhd

sim-frame-dump:
	$(SIM) frame_dump_tb $(FB_SRCS) tb/frame_dump_pkg.vhd tb/frame_dump_tb.vhd

# Block D against setup.csv (208 rows) plus drop, back-pressure and reset checks
sim-tri-setup:
	$(SIM) tri_setup_tb $(SETUP_SRCS) tb/tri_setup_tb.vhd

# edge.csv and interp.csv are generated, not committed
tb/vectors/edge.csv tb/vectors/interp.csv:
	@echo "missing $@: run 'make vectors' (needs GNAT + gprbuild, see alr toolchain)"; exit 1

sim-raster-scan sim-depth-interp sim-rasterizer: tb/vectors/edge.csv tb/vectors/interp.csv

# E1+E2 against edge.csv (run make vectors first)
sim-raster-scan:
	$(SIM) raster_scan_tb $(RASTER_SRCS) tb/raster_tb_pkg.vhd tb/raster_scan_tb.vhd

# E3 against edge.csv and interp.csv (run make vectors first)
sim-depth-interp:
	$(SIM) depth_interp_tb $(RASTER_SRCS) tb/raster_tb_pkg.vhd tb/depth_interp_tb.vhd

# E3 with INTERP = false: z_0 passes through
sim-depth-interp-bypass:
	$(SIM) depth_interp_bypass_tb $(RASTER_SRCS) tb/depth_interp_bypass_tb.vhd

# tri_setup -> rasterizer: shared edge covered once, frame dumped to rasterizer.hex
sim-rasterizer:
	$(SIM) rasterizer_tb $(RASTER_SRCS) rtl/tri_setup.vhd rtl/framebuffer.vhd tb/frame_dump_pkg.vhd tb/raster_tb_pkg.vhd tb/rasterizer_tb.vhd

# make wave-<tb>: compile, elaborate with -debug typical and open the xsim GUI
# (build/wave/<tb>/). Run a short window there, e.g. "run 20 us"
wave-tri-setup:
	$(WAVE) tri_setup_tb $(SETUP_SRCS) tb/tri_setup_tb.vhd

wave-raster-scan: tb/vectors/edge.csv
	$(WAVE) raster_scan_tb $(RASTER_SRCS) tb/raster_tb_pkg.vhd tb/raster_scan_tb.vhd

wave-depth-interp: tb/vectors/edge.csv tb/vectors/interp.csv
	$(WAVE) depth_interp_tb $(RASTER_SRCS) tb/raster_tb_pkg.vhd tb/depth_interp_tb.vhd

wave-depth-interp-bypass:
	$(WAVE) depth_interp_bypass_tb $(RASTER_SRCS) tb/depth_interp_bypass_tb.vhd

wave-rasterizer: tb/vectors/edge.csv tb/vectors/interp.csv
	$(WAVE) rasterizer_tb $(RASTER_SRCS) rtl/tri_setup.vhd rtl/framebuffer.vhd tb/frame_dump_pkg.vhd tb/raster_tb_pkg.vhd tb/rasterizer_tb.vhd

# Nexys A7-100T, the delivery board (replan v5)
synth-framebuffer:
	$(SYNTH) framebuffer $(PART) clk_i 10.0 $(FB_SRCS)

synth-bram:
	$(SYNTH) mem_ctrl_bram_synth_top $(PART) clk_i 10.0 $(BRAM_SRCS) rtl/mem_ctrl_bram_synth_top.vhd

# check utilization.rpt for DSP48E1 > 0
synth-fx-mul:
	$(SYNTH) fx_mul $(PART) clk 10.0 rtl/fx_mul.vhd

# check utilization.rpt for DSP48E1 = 4 (two 25x26 products)
synth-tri-setup:
	$(SYNTH) tri_setup $(PART) clk_i 10.0 $(SETUP_SRCS)

# check utilization.rpt for the DSP48E1 count and the WNS line
synth-rasterizer:
	$(SYNTH) rasterizer $(PART) clk_i 10.0 $(RASTER_SRCS)

# Golden vectors from the Ada reference (numeric contract, RQ-38).
# Writes mul, viewport, setup and depth_test (committed) and edge and
# interp (git-ignored, several MB), then the fx_mul vectors from fx_ref.
vectors:
	gprbuild -q -P sw/ada/ref/qogpu_ref.gpr
	build/ada/gen_vectors tb/vectors
	mkdir -p build/ada/fx_ref
	cd build/ada/fx_ref && gnatmake -q -gnat2022 -gnata ../../../model/fx_ref.adb
	cd tb/vectors && ../../build/ada/fx_ref/fx_ref 0 && ../../build/ada/fx_ref/fx_ref 1

tools:
	gprbuild -q -P sw/ada/tools/fb2ppm.gpr

build: tools

clean:
	rm -rf build .Xil

# CPU-facing GPU register adapter and real Block A integration
.PHONY: sim-gpu-xbus-regs
sim-gpu-xbus-regs:
	$(SIM) gpu_xbus_regs_tb rtl/block_a.vhd rtl/gpu_xbus_regs.vhd tb/gpu_xbus_regs_tb.vhd

.PHONY: sim-neorv32-gpu-xbus
sim-neorv32-gpu-xbus:
	$(VBATCH) -source scripts/firmware/sim_cpu_gpu.tcl -tclargs $(TOP_SRCS) rtl/gpu_xbus_regs.vhd rtl/gpu_xbus_top.vhd rtl/board/nexys_a7_cpu_gpu_top.vhd tb/neorv32_gpu_xbus_tb.vhd

# Include register-level coverage in the ordinary GPU regression suite.
sim: sim-gpu-xbus-regs

.PHONY: firmware-xbus-smoke bit-cpu-gpu program-cpu-gpu
firmware-xbus-smoke:
	pwsh -NoProfile -File scripts/firmware/build.ps1 -Application xbus_smoke
bit-cpu-gpu: firmware-xbus-smoke
	$(VIVADO) -mode batch -nojournal -log build/cpu_gpu_vivado.log -notrace -source scripts/firmware/build_cpu_gpu.tcl -tclargs $(TOP_SRCS) rtl/gpu_xbus_regs.vhd rtl/gpu_xbus_top.vhd rtl/board/nexys_a7_cpu_gpu_top.vhd
program-cpu-gpu:
	$(VIVADO) -mode batch -nojournal -log build/cpu_gpu_program.log -notrace -source scripts/program.tcl -tclargs build/bit/cpu_gpu/nexys_a7_cpu_gpu_top.bit

.PHONY: firmware-xbus-sim
firmware-xbus-sim:
	pwsh -NoProfile -File scripts/firmware/build.ps1 -Application xbus_smoke -Simulation
sim-neorv32-gpu-xbus: firmware-xbus-sim

# Larger grass texture image prepared by the Python generators.
.PHONY: bit-cpu-gpu-grass
bit-cpu-gpu-grass: export ASSET_IMAGE = cube_tex147.txt
bit-cpu-gpu-grass: export ASSET_ADDR_W = 15
bit-cpu-gpu-grass: export UPSCALE = SCALE2X
bit-cpu-gpu-grass: bit-cpu-gpu

# 128x128 test configuration (147x147 is the board maximum; see scale2x_grass_board.md).
.PHONY: bit-cpu-gpu-grass128
bit-cpu-gpu-grass128: export ASSET_IMAGE = cube_tex128.txt
bit-cpu-gpu-grass128: export ASSET_ADDR_W = 15
bit-cpu-gpu-grass128: export UPSCALE = SCALE2X
bit-cpu-gpu-grass128: bit-cpu-gpu

# Standalone (non-CPU) board top: 128x128 grass textures + Scale2x.
# Output: build/bit/nexys_a7_top_scale2x_w15.bit
.PHONY: bit-grass128
bit-grass128: export ASSET_IMAGE = cube_tex128.txt
bit-grass128: export ASSET_ADDR_W = 15
bit-grass128: export UPSCALE = SCALE2X
bit-grass128: neorv32-check
	$(BIT) nexys_a7_top $(PART) $(XDC) $(BOARD_SRCS)
