$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..\rust")
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { Write-Error "cargo is not in the PATH: install Rust (https://rustup.rs) and run this script again."; exit 1 }
if ($args.Count -eq 0) {
    cargo build --release --locked -p loom-bridge
} else {
    foreach ($target in $args) { cargo build --release --locked -p loom-bridge --target $target }
}
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
