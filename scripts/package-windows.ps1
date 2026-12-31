# Makes dist/Heron-Windows.zip: a folder "Heron" that runs on a 64-bit PC with no .NET, no Windows App
# SDK and no Visual C++ runtime. .github/workflows/windows-release.yml publishes it.
#
#   scripts/package-windows.ps1
#
# It stops when a file in the folder needs a library that a clean Windows does not have, or holds the
# name of the folder of the person who builds it.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'dist/windows'
$app = Join-Path $out 'Heron'
$zip = Join-Path $root 'dist/Heron-Windows.zip'
if (Test-Path $app) { Remove-Item $app -Recurse -Force }
if (Test-Path $zip) { Remove-Item $zip -Force }
New-Item -ItemType Directory -Force $app | Out-Null

function Invoke-Tool([string]$Tool, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    & $Tool @Arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Tool failed ($LASTEXITCODE)" }
}

# The C runtime goes into the library: a clean Windows has no vcruntime140.dll. The build has a folder
# of its own, so the library that the other builds and tests use stays as it is.
$old = $env:RUSTFLAGS
$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $HOME '.cargo' }
$rustHome = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path $HOME '.rustup' }
try {
    $env:RUSTFLAGS = "-Ctarget-feature=+crt-static --remap-path-prefix=$cargoHome=cargo --remap-path-prefix=$rustHome=rustup --remap-path-prefix=$root=heron"
    Invoke-Tool 'cargo' @('build', '--release', '--locked', '--manifest-path', "$root/core/Cargo.toml", '--target-dir', "$out/core")
} finally { $env:RUSTFLAGS = $old }

# No debug files: they and the paths to them name the folders of this PC.
Invoke-Tool 'dotnet' @('publish', "$root/windows/app", '-c', 'Release', '-r', 'win-x64', '-warnaserror', '--nologo',
    '-p:HeronUpdates=true', '-p:DebugType=none', '-p:DebugSymbols=false', "-p:PathMap=$root=heron", "-p:CoreLibrary=$out/core/release/heron_core.dll", '-o', $app)
Get-ChildItem $app -Recurse -Filter *.pdb | Remove-Item -Force
Copy-Item "$root/LICENSE" "$app/LICENSE.txt"

foreach ($need in 'Heron.exe', 'Heron.dll', 'Heron.pri', 'heron_core.dll') {
    if (-not (Test-Path "$app/$need")) { throw "$need is missing" }
}
$latin = [Text.Encoding]::GetEncoding(28591)
if ($latin.GetString([IO.File]::ReadAllBytes("$app/heron_core.dll")) -match '(?i)vcruntime|msvcp') { throw 'heron_core.dll needs the Visual C++ runtime' }
foreach ($file in 'Heron.exe', 'Heron.dll', 'Heron.Core.dll', 'heron_core.dll') {
    $bytes = [IO.File]::ReadAllBytes("$app/$file")
    foreach ($text in $latin.GetString($bytes), [Text.Encoding]::Unicode.GetString($bytes)) {
        if ($text.IndexOf($HOME, [StringComparison]::OrdinalIgnoreCase) -ge 0) { throw "$file holds the path $HOME" }
    }
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($app, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
'{0}  {1:n1} MB  version {2}' -f $zip, ((Get-Item $zip).Length / 1MB), (Get-Item "$app/Heron.exe").VersionInfo.ProductVersion
