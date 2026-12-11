# NEORV32 Ada firmware — milestone 1

This project builds a minimal bare-metal Ada heartbeat for **NEORV32 v1.13.9**.
It is separate from the host Ada renderer and the working standalone GPU image.

## Build from the repository root

```powershell
.\scripts\firmware\setup.ps1
.\scripts\firmware\build.ps1
```

Setup selects tools **locally to this firmware Alire workspace**, preserving the
default native compiler. Build also discovers these pinned tools in Alire's cache,
so no permanent system PATH changes are needed.

| Software | Version/configuration | Purpose |
| --- | --- | --- |
| Alire | 2.1.1 installed on this machine | Toolchain management |
| GNAT RISC-V | Alire gnat_riscv64_elf 16.1.0 | Ada compiler, binder, assembler, linker, objcopy, readelf, size, GDB |
| Ada runtime | light-rv32im, supplied with that compiler | Minimal runtime; no tasking required |
| GPRbuild | Alire package 26.0.1 | Ada project build |
| GNAT native | Alire gnat_native 16.1.0 | Host GCC builds upstream image_gen.c |
| NEORV32 | v1.13.9; third_party/neorv32_ada submodule | CPU RTL and official image generator |
| Vivado | 2024.2 already installed | Future CPU simulation and FPGA build |

The compiler prefix is riscv64-elf but it builds **ELF32 little-endian RV32IM,
ILP32 soft-float** with this runtime. Startup additionally uses standard CSR
instructions (Zicsr). Do not use a floating-point or RV64 runtime.

## Files and outputs

- src/heartbeat.adb: toggles GPIO output bit 0, increments a counter, and delays.
- bsp/neorv32_gpio.ads: full-width volatile GPIO output register binding.
- bsp/startup.S: disables interrupts, sets gp/sp/mtvec, copies .data,
  clears .bss, then calls the GNAT binder-generated main.
- bsp/neorv32.ld: 32 KiB IMEM at 0x00000000, 16 KiB DMEM at 0x80000000;
  reserves the upper 4 KiB of DMEM for the stack and checks for overlap.
- firmware.gpr: embedded project; use build.ps1 so startup.o exists before linking.

Generated files stay in build/firmware/: heartbeat.elf, heartbeat.bin,
heartbeat.map, startup.o, image_gen.exe, neorv32_imem_image.vhd, and Ada objects.
The upstream image generator converts the flat binary to its own VHDL format.
No third-party source or installed runtime is modified.

boot_marker starts as 0x13579BDF and becomes 0xADA00001 after startup checks.
heartbeat_iterations increments once per GPIO transition. trap_cause and trap_pc
capture machine exceptions before halting. The delay is intentionally uncalibrated.

## CPU simulation and board build

The CPU wrapper, board wrapper, constraints, and self-checking boot testbench
are now implemented. See [the bring-up record](../../../docs/architecture/neorv32_heartbeat_bringup.md)
for all commands, outputs, verification checks, and board programming instructions.

Simulation firmware uses a delay limit of 16 under build/firmware/sim/;
the normal board firmware uses 1000000 under build/firmware/. Run build.ps1
-Simulation to produce the former. Both profiles use the same Ada source and
separate generated configuration packages, objects, and memory images.

CPU boot simulation passed twice, including reset between boots, at 32185 ns.
The test verifies reset-vector retirement, an Ada startup marker store, repeated
GPIO transitions, no CPU exceptions, and a bounded timeout. The original GPU
make bit and make program targets still select the GPU image.
## Sources

- [NEORV32 release](https://github.com/stnolting/neorv32/releases/tag/v1.13.9)
- [Boot configuration](https://stnolting.github.io/neorv32/#_boot_configuration)
- [Alire cross-compiler](https://alire.ada.dev/crates/gnat_riscv64_elf)
