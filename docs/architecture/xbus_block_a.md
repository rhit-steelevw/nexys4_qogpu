# CPU XBUS control of Block A

The CPU controls the GPU through a dedicated memory-mapped register adapter.
The 100 MHz CPU and GPU share a clock. Geometry and textures remain in the
existing asset ROM. No framebuffer or model-memory CPU aperture is added.

## Connections

`nexys_a7_cpu_gpu_top` instantiates the real NEORV32 with XBUS enabled and
`gpu_xbus_top`. The latter connects `gpu_xbus_regs` to the existing Block A
inside `gpu_top`. No button or automatic frame-start source exists in this
CPU mode. Standalone `nexys_a7_top` and heartbeat builds remain separate.

| File | Role |
| --- | --- |
| rtl/gpu_xbus_regs.vhd | XBUS request capture, register decode, responses, sticky DONE |
| rtl/gpu_xbus_top.vhd | Adapter/GPU wiring and reset release |
| rtl/gpu_top.vhd | Defaulted rotation-write inputs and raw completion-pulse output |
| rtl/board/nexys_a7_cpu_gpu_top.vhd | NEORV32 XBUS master connected to GPU slave |
| tb/gpu_xbus_regs_tb.vhd | Bus-master model connected to the real Block A |
| tb/neorv32_gpu_xbus_tb.vhd | Real CPU, Ada firmware, and full GPU integration |
| sw/ada/firmware/src/xbus_smoke.adb | Continuous X/Y rotation firmware |

## Register map

The window is CPU byte addresses **0xF0000000–0xF00000FF**, uncached with the
pinned NEORV32 configuration. All accesses must be aligned 32-bit transfers
with SEL=1111. Ordinary single loads/stores only: caches, cache bursts, and
atomic ISA extensions are disabled in the CPU wrapper.

| Offset | Register | Access | Description |
| --- | --- | --- | --- |
| 0x00 | CONTROL | W | Bit 0 START; writing zero is a no-op; other bits must be zero |
| 0x04 | STATUS | R | Bit 0 BUSY, bit 1 DONE, bit 2 ERROR; other bits read zero |
| 0x08 | COS_X | W | Pending signed Q16.16 cosine X |
| 0x0C | SIN_X | W | Pending signed Q16.16 sine X |
| 0x10 | COS_Y | W | Pending signed Q16.16 cosine Y |
| 0x14 | SIN_Y | W | Pending signed Q16.16 sine Y |
| 0x18 | COS_Z | W | Pending signed Q16.16 cosine Z |
| 0x1C | SIN_Z | W | Pending signed Q16.16 sine Z |
| 0x20–0xFC | Reserved | — | Bus error |

Wrong direction, misalignment, partial accesses, reserved command bits,
out-of-window addresses, and START while busy/faulted return ERR, never ACK.
Bus errors have no coefficient/start side effect and do not set pipeline ERROR.

DONE latches Block A's successful-completion pulse. Reads do not clear it.
Only an accepted START or shared reset clears it. BUSY includes the interval
between command acceptance and Block A raising busy. ERROR reflects Block A's
sticky error; recovery requires shared pipeline reset. Coefficient writes are
allowed while busy: Block A's pending/active banks preserve frame consistency.

The original top-level sticky completion now also clears only on an accepted
start, rather than any attempted start. Defaulted trailing ports preserve
existing GPU instances. Blocks B through E are unchanged.

## Transaction timing

| Edge | Successful access |
| --- | --- |
| E0 | CYC and STB high: capture address, data, direction, byte enables |
| E1 | Decode captured request; stage a coefficient-write or START pulse |
| E2 | Block A samples the pulse; adapter asserts ACK |
| E3 | Master samples ACK; response drops |

STATUS data is registered and stable when ACK is sampled. An invalid request
returns ERR after decode. ACK is a register-access acknowledgment, not a frame
completion. There is only one outstanding transaction.

STB may disappear after E0. Holding STB through the response produces only one
side effect and one response; it must go low before another request is accepted.
CYC must remain asserted until the response. Dropping CYC before the commit
edge cancels staged pulses. Dropping it after commit cannot undo an operation.
Shared reset cancels pending accesses and clears adapter/Block A status.

## Commands and generated files

Run from the repository root with Vivado's D: drive available.

### Adapter connected to Block A

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && make sim-gpu-xbus-regs"
```

Make executes:

```text
vivado -mode batch -nojournal -nolog -notrace -source scripts/sim.tcl -tclargs gpu_xbus_regs_tb rtl/block_a.vhd rtl/gpu_xbus_regs.vhd tb/gpu_xbus_regs_tb.vhd
```

The existing runner compiles VHDL-2008 with xvhdl, elaborates a snapshot with
xelab, runs xsim, and requires `gpu_xbus_regs_tb: ALL TESTS PASSED`.
Artifacts and logs are in `build/sim/gpu_xbus_regs_tb/`.

This bench checks all six register selectors, payload capture after STB drops,
held STB without replay, ACK/ERR exclusivity, busy start rejection, active-bank
stability while pending coefficients change, signed coefficient snapshots on
the next frame, clear/fetch/completion sequencing, sticky DONE, invalid accesses,
no-op CONTROL, transaction cancellation, fault status, and shared reset.

### Actual CPU and full GPU

```powershell
.\scripts\firmware\build.ps1 -Application xbus_smoke
cmd /c "call D:\Vivado\2024.2\settings64.bat && make sim-neorv32-gpu-xbus"
```

The firmware script compiles startup.S, compiles/binds/links Ada using GPRbuild
with `-XFW_MAIN=xbus_smoke`, converts the ELF with objcopy, and runs upstream
image_gen. It produces:
- build/firmware/xbus_smoke/xbus_smoke.elf (ELF32 RISC-V)
- build/firmware/xbus_smoke/xbus_smoke.bin (492 bytes)
- build/firmware/xbus_smoke/neorv32_imem_image.vhd
- startup.o, image_gen.exe, generated configuration, and Ada obj files

The Make target expands TOP_SRCS and invokes scripts/firmware/sim_cpu_gpu.tcl.
That script:
1. Compiles the pinned upstream CPU list into library neorv32, substituting the
   generated smoke-test IMEM package for the default image.
2. Compiles the complete GPU, adapter, wrappers, and integration testbench.
3. Runs `xelab -debug typical -s neorv32_gpu_xbus_sim work.neorv32_gpu_xbus_tb`.
4. Runs `xsim neorv32_gpu_xbus_sim -runall -log xsim.log`.
5. Requires `neorv32_gpu_xbus_tb: ALL TESTS PASSED`.

Artifacts: `build/sim/neorv32_gpu_xbus_tb/`, including compile_cpu.log,
compile_gpu.log, elaborate.log, run.log, xsim.log, and the simulation snapshot.

The Ada program writes identity coefficients, fences, starts and polls frame 1;
then writes the +15-degree X/Y view and repeats for frame 2. Compiled disassembly
was checked for 32-bit stores and `fence rw,rw`. GPIO bit 0 is set only after
both software polling loops report success. The bench requires exactly two
BUSY rising edges, two sticky-DONE rising edges, no GPU error, and CPU software
success. A 20 ms watchdog detects CPU traps, polling failure, or pipeline hangs.

This is a bounded integration test, not the future continuously rotating driver.

### Regressions

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && make sim-command-controller sim-gpu-top-cube"
```

No FPGA bitstream is built or programmed by these commands. Simulation validates
cycle-level functionality; the combined design still needs implementation and
timing checks before board deployment.


## Verification results — December 11, 2026

| Test | Result |
| --- | --- |
| gpu_xbus_regs_tb | PASS at 2486 ns |
| neorv32_gpu_xbus_tb | PASS at 19803445 ns (19.803445 ms), two complete frames |
| command_controller_tb | PASS |
| gpu_top_cube_tb | PASS |

The smoke test exercises the actual compiled 492-byte RV32 Ada program and
pinned NEORV32 XBUS master, not a substitute CPU model. The register-level bench
uses a bus-master model so malformed and held requests can be tested directly.
The existing cube bench retains its image checks; the CPU integration bench
checks frame completion/control rather than doing another pixel-by-pixel comparison.

The existing GPU and CPU-heartbeat bitstreams were not rebuilt or programmed.


## Combined board build

The initial combined CPU/GPU board image used a two-frame Ada smoke program:
identity rotation first, then +15-degree X/Y rotation. It does not animate
continuously. CPU_RESET restarts the CPU and shared GPU pipeline.

From the repo root:

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && make bit-cpu-gpu"
cmd /c "call D:\Vivado\2024.2\settings64.bat && make program-cpu-gpu"
```

The build target first runs firmware/build.ps1 -Application xbus_smoke with
PowerShell 7 (pwsh), then scripts/firmware/build_cpu_gpu.tcl with TOP_SRCS,
the adapter, GPU bus wrapper, and CPU/GPU board top. PowerShell 7 is used
because the legacy Windows PowerShell execution policy rejects these scripts;
no system execution policy is changed.

Constraints: constraints/nexys_a7_cpu_gpu_100t.xdc, matching the standalone
GPU pin map with the unused center-button port removed.

Generated board outputs live in build/bit/cpu_gpu/: nexys_a7_cpu_gpu_top.bit,
routed.dcp, timing.rpt, utilization.rpt, and drc.rpt. Full build log:
build/cpu_gpu_vivado.log; programming log: build/cpu_gpu_program.log.
Setup and hold slack must both be nonnegative before bitstream generation.

Initial two-frame board results: VGA shows the final textured cube; LED0 on meant Ada
completed two frames, LED1 off means idle, LED2 on means the final frame
completed, LED3 off means no GPU fault. The first frame is too brief to judge
visually. The center button has no function in this CPU-controlled build.

Board build and JTAG programming succeeded on December 11, 2026.
Final timing at 100 MHz: setup +0.222 ns, hold +0.013 ns; no DRC errors.
Vivado confirmed "End of startup status: HIGH" on the connected xc7a100t.
The known upstream IMEM padding warning remains; see the full build log.
Physical VGA image and LED states still require visual confirmation.

## Continuous rotation firmware

The current xbus_smoke.adb now loops forever. It writes the six pending rotation
coefficients, fences, requests a frame, polls DONE/ERROR with a timeout, and only
then advances X by 1 degree and Y by 2 degrees. Both start at 15 degrees and wrap
modulo 360. Z remains identity (cos=65536, sin=0).

rotation_table.ads/adb supplies rounded Q16.16 coefficients from a 91-entry
quarter-wave table. Signed values are reinterpreted as 32-bit bus words with
Unchecked_Conversion. No floating-point library is linked into the firmware.
A bare-metal last_chance_handler stops with GPIO low if an Ada runtime check
fails; this avoids depending on a UART or host exit routine.

LED0 toggles after each completed frame; LED1 indicates rendering, LED2 sticky
frame completion (cleared at the next start), and LED3 a GPU fault. The first
three may flicker or appear steady at frame rate. CPU RESET restarts at 15 degrees.
Single-buffer scanout can still show tearing/clear artifacts during animation.

The actual CPU/GPU test now requires three frame completions followed by a
fourth START, with no GPU error, bounded by a 100 ms simulation watchdog.
The previous two-frame test/results above document initial integration.

Additional native Ada lookup test:

```powershell
. ./scripts/firmware/toolchain.ps1
$env:PATH = (Split-Path $HostGcc) + ';' + $env:PATH
Invoke-QogpuTool $Gprbuild @('-p','-P','tb/ada/rotation_table_check.gpr')
./build/firmware/rotation_check/rotation_table_check.exe
```

This compares integer Q16.16 sine/cosine to Ada's math library for angles 0–719.
Result: ALL TESTS PASSED (720 angles). Board firmware image size is now 1280 bytes.
Build/program commands remain make bit-cpu-gpu and make program-cpu-gpu.

Continuous-rotation verification: rotation_table_check passed all 720 angles.
The actual CPU/GPU simulation passed at 35512245 ns (35.512245 ms), after
three completed frames and the start of a fourth. The rebuilt 100 MHz design
meets setup slack +0.614 ns and hold slack +0.061 ns, with no DRC errors.

The continuous-rotation bitstream was successfully programmed over JTAG on
December 11, 2026; Vivado confirmed startup HIGH. Physical animation remains
a user visual check.

An adjustable inter-frame pause was added after DONE and before angle advance:
Inter_Frame_Delay_Iterations = 100000 in xbus_smoke.adb. The volatile counter
keeps the busy-wait in the compiled firmware. This is not a calibrated timer.
The CPU integration watchdog is now 1000 ms to accommodate intentional pauses.
The pause firmware is 1328 bytes. The earlier no-pause integration test results
remain recorded above; that lengthy simulation was not rerun for this delay-only
change. Firmware compilation and final FPGA timing checks were repeated.

## Synchronization with upstream double buffering

The merged GPU retains upstream's front/back framebuffer banks and optional
Scale2x scanout. In this integrated configuration done_pulse_o pulses when the
completed frame is committed at vertical blank, and BUSY includes the wait for
that swap. The XBUS adapter therefore cannot launch the next frame too early.
Its direct Block A test still uses the controller's render-complete pulse.

Upstream's independent NEORV32 v1.13.6 board target remains pinned at
third_party/neorv32; these firmware targets use v1.13.9 at
third_party/neorv32_ada. See third_party/README.md. The original upstream
0x90000000 board-control window and this 0xF0000000 adapter belong to separate
board top/build configurations.

The real CPU/GPU simulation now builds an isolated -Simulation firmware image,
with only the deliberate inter-frame pause disabled. Board firmware retains
100000 delay iterations. This avoids spending simulator time in a busy-wait
while checking three presentations followed by a fourth frame request.

Post-rebase validation passed: gpu_xbus_regs_tb, gpu_top_cube_tb, and the real
NEORV32/Ada GPU integration. The latter completed three vertical-blank frame
presentations and started a fourth at 48976775 ns (48.976775 ms simulated).
This validates the merged double-buffering completion contract. The board was
not rebuilt or reprogrammed during synchronization.
