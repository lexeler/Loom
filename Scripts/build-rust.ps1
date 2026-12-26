param([switch]$Check, [string]$Stamp, [Parameter(ValueFromRemainingArguments = $true)] [string[]]$Targets)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
if ($Check) {
    if ($Stamp) { Remove-Item $Stamp -ErrorAction SilentlyContinue }
    $folder = if ($env:LOOM_RUST_LIBRARY) { $env:LOOM_RUST_LIBRARY } else { Join-Path $root "rust\target\release" }
    $library = Join-Path $folder "loom_bridge.lib"
    if (-not (Test-Path $library)) { [Console]::Error.WriteLine("The Rust library $library is missing: run ``powershell -ExecutionPolicy Bypass -File Scripts\build-rust.ps1`` once, then build again."); exit 1 }
    $built = (Get-Item $library).LastWriteTime
    $skip = Join-Path $root "rust\target\"
    $changed = Get-ChildItem (Join-Path $root "rust") -Recurse -File | Where-Object { -not $_.FullName.StartsWith($skip) -and ($_.Extension -eq ".rs" -or $_.Name -eq "Cargo.toml" -or $_.Name -eq "Cargo.lock") -and $_.LastWriteTime -gt $built } | Select-Object -First 1
    if ($changed) { [Console]::Error.WriteLine("The Rust library is older than $($changed.FullName.Substring($root.Length + 1)): run ``powershell -ExecutionPolicy Bypass -File Scripts\build-rust.ps1``, then build again."); exit 1 }
    if ($Stamp) { New-Item $Stamp -ItemType File | Out-Null }
    exit 0
}
Set-Location (Join-Path $root "rust")
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { Write-Error "cargo is not in the PATH: install Rust (https://rustup.rs) and run this script again."; exit 1 }
if ($Targets.Count -eq 0) {
    cargo build --release --locked -p loom-bridge
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    (Get-Item "target\release\loom_bridge.lib").LastWriteTime = Get-Date
} else {
    foreach ($target in $Targets) {
        cargo build --release --locked -p loom-bridge --target $target
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        (Get-Item "target\$target\release\loom_bridge.lib").LastWriteTime = Get-Date
    }
}
