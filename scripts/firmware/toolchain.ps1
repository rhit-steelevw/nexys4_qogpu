# Dot-source this file. Changes affect only this PowerShell process.
$ErrorActionPreference = 'Stop'
$cache = Join-Path $env:LOCALAPPDATA 'alire/cache/toolchains'
function Find-QogpuTool([string]$pattern, [string]$exe) {
    $found = Get-ChildItem -LiteralPath $cache -Directory -Filter $pattern |
        ForEach-Object { Join-Path $_.FullName "bin/$exe" } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $found) { throw "Missing $exe. Run scripts/firmware/setup.ps1 first." }
    return $found
}
$script:CrossGcc = Find-QogpuTool 'gnat_riscv64_elf_16.1.0_*' 'riscv64-elf-gcc.exe'
$script:Gprbuild = Find-QogpuTool 'gprbuild_26.0.1_*' 'gprbuild.exe'
$script:HostGcc = Find-QogpuTool 'gnat_native_16.1.0_*' 'gcc.exe'
$script:CrossBin = Split-Path $CrossGcc
$env:PATH = "$CrossBin;$(Split-Path $Gprbuild);$(Split-Path $HostGcc);$env:PATH"
function Invoke-QogpuTool([string]$exe, [string[]]$arguments) {
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "$exe failed with exit code $LASTEXITCODE" }
}
