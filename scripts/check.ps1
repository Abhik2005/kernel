# scripts/check.ps1 — `velo check --freestanding` for every source file.
#
# `velo check` requires an explicit file argument (bare
# `velo check --freestanding` errors: "'check' requires a source file
# path"). This wrapper checks src/kmain.vl and all tests/*_test.vl.
# Compiler resolution: $env:VELO, else C:\projects\easylang\bin\velo.exe
# (the build used throughout this repo), else `velo` on PATH.
# Usage (from repo root):  .\scripts\check.ps1
$velo = $env:VELO
if (-not $velo -and (Test-Path -LiteralPath "C:\projects\easylang\bin\velo.exe")) {
    $velo = "C:\projects\easylang\bin\velo.exe"
}
if (-not $velo) {
    $velo = "velo"
}
$userFiles = @(Get-ChildItem -LiteralPath "tests" -Filter "user_*.vl" | ForEach-Object { "tests/$($_.Name)" })
$files = @("src/kmain.vl") + $userFiles + @(Get-ChildItem -LiteralPath "tests" -Filter "*_test.vl" | ForEach-Object { "tests/$($_.Name)" })
$failed = 0
foreach ($f in $files) {
    Write-Host "== $f"
    & $velo check $f --freestanding
    if ($LASTEXITCODE -ne 0) {
        $failed += 1
    }
}
if ($failed -gt 0) {
    Write-Host "$failed file(s) failed check"
    exit 1
}
Write-Host "All $($files.Count) files passed freestanding check"
