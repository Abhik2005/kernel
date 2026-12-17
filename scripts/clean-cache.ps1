# clean-cache.ps1 — drop every Velo build cache under the kernel
# tree (ROADMAP T55). The Velo cache key does not cover linked .o
# contents or VELO_CFLAGS, so GAS/flag changes can silently reuse
# stale ELFs; run this (or `make clean-cache`) after touching .S
# files or build flags.
$root = Split-Path -Parent $PSScriptRoot
Get-ChildItem -Path $root -Directory -Recurse -Filter ".velo_cache" -ErrorAction SilentlyContinue |
    ForEach-Object {
        Write-Output "removing $($_.FullName)"
        Remove-Item -Recurse -Force $_.FullName
    }
Write-Output "clean-cache done"
