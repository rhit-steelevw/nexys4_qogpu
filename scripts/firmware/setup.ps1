# Install only missing tools; local selection does not replace the host default.
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Push-Location (Join-Path $repo 'sw/ada/firmware')
try {
    & alr -n toolchain --select --local gnat_riscv64_elf=16.1.0 gprbuild=26.0.1
    if ($LASTEXITCODE -ne 0) { throw 'Alire cross-toolchain setup failed.' }
} finally { Pop-Location }
# A native compiler builds upstream's host-side image generator.
$cache = Join-Path $env:LOCALAPPDATA 'alire/cache/toolchains'
if (-not (Get-ChildItem -LiteralPath $cache -Directory -Filter 'gnat_native_16.1.0_*')) {
    throw 'Install GNAT native 16.1.0 with Alire for the host image generator.'
}
Push-Location $repo
try {
    & git submodule update --init third_party/neorv32_ada
    if ($LASTEXITCODE -ne 0) { throw 'NEORV32 submodule setup failed.' }
} finally { Pop-Location }
. (Join-Path $PSScriptRoot 'toolchain.ps1')
Invoke-QogpuTool $CrossGcc @('--version')
Invoke-QogpuTool $Gprbuild @('--version')
Write-Host 'Ready: RV32IM/ILP32 + light-rv32im runtime; NEORV32 v1.13.9.'
