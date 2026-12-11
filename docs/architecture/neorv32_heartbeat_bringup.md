# NEORV32 Ada heartbeat bring-up

The CPU-only build runs the Ada heartbeat from initialized IMEM. It does not
include the GPU. The original GPU build targets and bitstream remain available.

## Files

| File | Purpose |
| --- | --- |
| `sw/ada/firmware/src/heartbeat.adb` | Ada application and startup checks |
| `sw/ada/firmware/bsp/startup.S` | Stack, global pointer, data/BSS initialization, trap handler |
| `sw/ada/firmware/bsp/neorv32.ld` | 32 KiB IMEM, 16 KiB DMEM, reserved 4 KiB stack |
| `rtl/board/neorv32_heartbeat.vhd` | Shared CPU configuration for simulation and hardware |
| `rtl/board/neorv32_heartbeat_top.vhd` | Board clock/reset wrapper; GPIO bit 0 to LED0 |
| `constraints/neorv32_heartbeat_100t.xdc` | Clock E3, reset C12, LED0 H17, 100 MHz timing |
| `tb/neorv32_boot_tb.vhd` | Self-checking CPU boot simulation |
| `scripts/firmware/cpu_sources.tcl` | Upstream source list with generated IMEM substitution |
| `scripts/firmware/sim_cpu.tcl` | Compile, elaborate, run, check pass result |
| `scripts/firmware/build_cpu.tcl` | Synthesis, implementation, timing checks, bitstream |

NEORV32 v1.13.9 is pinned as a submodule. Sources are compiled into library
`neorv32`. The generated `neorv32_imem_image` package replaces the upstream
default package; both are never compiled together.

## Commands executed

All commands below run from `C:\Users\bodiecs\QOGPU\nexys4_qogpu`.

### Compile the Ada firmware

```powershell
.\scripts\firmware\build.ps1 -Simulation
.\scripts\firmware\build.ps1
```

The first uses a delay limit of 16 and separate objects under
`build/firmware/sim/`. The second uses 1000000 and writes
`build/firmware/`. Separate output directories prevent a simulation image from
silently becoming the board image.

The script executes these tool operations (paths expanded by the script):

```text
riscv64-elf-gcc -c -march=rv32im_zicsr -mabi=ilp32 sw/ada/firmware/bsp/startup.S -o <out>/startup.o
gprbuild -p -P sw/ada/firmware/firmware.gpr -XFW_BUILD_DIR=<absolute-out>
riscv64-elf-objcopy -O binary <out>/heartbeat.elf <out>/heartbeat.bin
gcc -O2 third_party/neorv32_ada/sw/image_gen/image_gen.c -o <out>/image_gen.exe
<out>/image_gen.exe -i <out>/heartbeat.bin -o <out>/neorv32_imem_image.vhd -t vhd
riscv64-elf-size <out>/heartbeat.elf
riscv64-elf-readelf -h <out>/heartbeat.elf
```

GPRbuild invokes the Ada compiler, GNAT binder, compiler for the generated binder
body, and linker. The project selects `light-rv32im`, RV32IM/ILP32, our startup
object, linker script, and map file. Outputs include `heartbeat.elf`,
`heartbeat.bin`, `heartbeat.map`, `obj/`, `generated/heartbeat_config.ads`,
and `neorv32_imem_image.vhd`.

### Run the CPU boot simulation

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && vivado -mode batch -nojournal -nolog -notrace -source scripts/firmware/sim_cpu.tcl"
```

The Tcl script runs, from `build/sim/neorv32_boot_tb/`:

```text
xvhdl --2008 --work neorv32 <upstream source list with simulation IMEM image>
xvhdl --2008 <repo>/rtl/board/neorv32_heartbeat.vhd <repo>/tb/neorv32_boot_tb.vhd
xelab -debug typical -s neorv32_boot_sim work.neorv32_boot_tb
xsim neorv32_boot_sim -runall -log xsim.log
```

Windows executables are invoked through their .bat launchers.
Logs: `compile_cpu.log`, `compile_tb.log`, `elaborate.log`, `run.log`,
and `xsim.log`. The debug snapshot also supports opening signals in Vivado.

The testbench enables the CPU retirement trace and:
1. Applies reset for 1 microsecond, then releases it on a falling clock edge.
2. Confirms retirement at reset address 0x00000000.
3. Rejects any retired instruction marked as a synchronous exception.
4. Observes the Ada startup marker store, 0xADA00001, into DMEM.
5. Requires four known, alternating GPIO output transitions.
6. Applies reset again and repeats the complete test.
7. Fails if either boot exceeds 50000 clock cycles.

The Ada application only reaches its marker and heartbeat after checking its
initialized data. Repeating boot also checks that startup restores the counter
rather than keeping its value from the first run. This test does not exhaustively
verify every runtime feature, all RAM locations, or physical board wiring.

Observed simulation result: **ALL TESTS PASSED at 32185 ns**.
First boot GPIO edges: 3465, 7675, 11885, 16095 ns.
Second boot edges: 19555, 23765, 27975, 32185 ns.

### Build the board bitstream

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && vivado -mode batch -nojournal -nolog -notrace -source scripts/firmware/build_cpu.tcl"
```

The Tcl script reads the board firmware image, synthesizes
`neorv32_heartbeat_top` for `xc7a100tcsg324-1`, optimizes, places, routes,
and reports setup/hold timing, utilization, and DRC. Negative setup or hold slack
prevents bitstream generation.

Outputs: `build/bit/cpu/neorv32_heartbeat_top.bit`, `timing.rpt`,
`utilization.rpt`, and `drc.rpt`.

### Program the board

After simulation and implementation pass:

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && vivado -mode batch -nojournal -nolog -notrace -source scripts/program.tcl -tclargs build/bit/cpu/neorv32_heartbeat_top.bit"
```

This temporarily replaces the running GPU design with the CPU-only heartbeat.
LED0 should blink; pressing CPU RESET should restart the application.
The heartbeat delay is a busy loop, not a calibrated timebase.
JTAG startup success confirms FPGA configuration, while observing the LED is
the physical application check.

To restore the previously built GPU image:

```powershell
cmd /c "call D:\Vivado\2024.2\settings64.bat && make program"
```


## Board implementation results

The CPU bitstream built successfully at 100 MHz: setup slack +1.008 ns,
hold slack +0.067 ns, with no DRC errors. Vivado reported Synth 8-5550 for
upstream image_gen padding (others => '-'), outside the defined executable
bytes. The diagnostic was confirmed in build/bit/cpu/synthesis_check.log by
rerunning synthesis only using build/bit/cpu/check_synth.tcl. This generated
check script is a diagnostic artifact, not a source dependency.

Additional DRC warnings include upstream asynchronous-reset registers driving
BRAM controls (REQP-1839/1840); these are recorded in drc.rpt and are not waived.
The wrapper synchronizes external reset release, and reset/reboot was exercised
in RTL simulation; this is not an exhaustive physical reset-integrity test.

The board programming invocation uses -log build/bit/cpu/program.log instead
of -nolog to retain the JTAG result.

Programming completed successfully on December 9, 2026. Vivado reported
"End of startup status: HIGH" and loaded neorv32_heartbeat_top.bit on the
connected xc7a100t device. See build/bit/cpu/program.log. Physical LED blinking
still requires visual confirmation by the user.
