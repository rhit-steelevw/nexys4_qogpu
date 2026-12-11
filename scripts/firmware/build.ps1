param([switch]$Simulation, [ValidateSet("heartbeat", "xbus_smoke")][string]$Application = "heartbeat")
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'toolchain.ps1')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$out = Join-Path $repo 'build/firmware'
if ($Application -ne "heartbeat") { $out = Join-Path $out $Application }
if ($Simulation) { $out = Join-Path $out "sim" }
New-Item -ItemType Directory -Force -Path $out | Out-Null
$generated = Join-Path $out 'generated'
New-Item -ItemType Directory -Force -Path $generated | Out-Null
$delay = if ($Simulation) { 16 } else { 1000000 }
"package Heartbeat_Config is
   Delay_Limit : constant := $delay;
   Frame_Delay_Iterations : constant := $(if ($Simulation) { 0 } else { 100000 });
end Heartbeat_Config;" | Set-Content (Join-Path $generated 'heartbeat_config.ads')
$cpu = Join-Path $repo 'third_party/neorv32_ada'
$revision = & git -C $cpu rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne 'f462f142824ee2f31bfaaa174073801bc013a29b') {
    throw 'Expected pinned NEORV32 v1.13.9. Run setup.ps1; do not update the submodule casually.'
}
Invoke-QogpuTool $CrossGcc @('-c', '-march=rv32im_zicsr', '-mabi=ilp32',
    (Join-Path $repo 'sw/ada/firmware/bsp/startup.S'), '-o', (Join-Path $out 'startup.o'))
Invoke-QogpuTool $Gprbuild @('-p', '-P', (Join-Path $repo 'sw/ada/firmware/firmware.gpr'), "-XFW_BUILD_DIR=$out", "-XFW_MAIN=$Application")
Invoke-QogpuTool (Join-Path $CrossBin 'riscv64-elf-objcopy.exe') @('-O', 'binary',
    (Join-Path $out "$Application.elf"), (Join-Path $out "$Application.bin"))
Invoke-QogpuTool $HostGcc @('-O2', (Join-Path $cpu 'sw/image_gen/image_gen.c'),
    '-o', (Join-Path $out 'image_gen.exe'))
Invoke-QogpuTool (Join-Path $out 'image_gen.exe') @('-i', (Join-Path $out "$Application.bin"),
    '-o', (Join-Path $out 'neorv32_imem_image.vhd'), '-t', 'vhd')
Invoke-QogpuTool (Join-Path $CrossBin 'riscv64-elf-size.exe') @((Join-Path $out "$Application.elf"))
Invoke-QogpuTool (Join-Path $CrossBin 'riscv64-elf-readelf.exe') @('-h', (Join-Path $out "$Application.elf"))
Write-Host "Firmware built in $out. No FPGA build or board programming was performed."
