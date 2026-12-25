# The Windows gate runner: the shared Rust core and the C# code. Prints the time of each step and
# stops at the first failure. The Swift app has its own runner, scripts/check.sh, on a Mac.
#
#   scripts/check.ps1          Rust format, clippy, tests, release library; C# builds and tests
#   scripts/check.ps1 -Fast    Rust format and clippy, C# probe and app logic builds
#
# It never runs the probe or the app: that stays manual, beside Task Manager (windows/probe, docs.md).
# windows/snap draws the screens with made-up readings; no window comes on the screen.
[CmdletBinding()]
param([switch]$Fast)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$total = [Diagnostics.Stopwatch]::StartNew()

function Assert-Tool([string]$Name, [string]$Hint) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        Write-Host "$Name is not installed. $Hint" -ForegroundColor Red
        exit 1
    }
}

# A native command does not throw when it fails, so each step reads its exit code. Windows
# PowerShell 5.1 turns redirected stderr into errors, so the preference is relaxed for the call.
function Invoke-Step([string]$Name, [string]$Tool, [string[]]$Arguments) {
    Write-Host "==> $Name ... " -NoNewline
    $time = [Diagnostics.Stopwatch]::StartNew()
    $ErrorActionPreference = 'Continue'
    $output = & $Tool @Arguments 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        Write-Host ('FAILED ({0:n1}s)' -f $time.Elapsed.TotalSeconds) -ForegroundColor Red
        $output | ForEach-Object { Write-Host $_ }
        exit 1
    }
    Write-Host ('ok ({0:n1}s)' -f $time.Elapsed.TotalSeconds)
}

Assert-Tool 'cargo' 'Install Rust from https://rustup.rs'
Assert-Tool 'dotnet' 'Install the .NET 10 SDK from https://dotnet.microsoft.com/download'

$manifest = Join-Path $root 'core/Cargo.toml'
$probe = Join-Path $root 'windows/probe'
$probeTests = Join-Path $root 'windows/probe-tests'
$coreTests = Join-Path $root 'core/csharp-tests'
$app = Join-Path $root 'windows/app'
$appTests = Join-Path $root 'windows/app/tests'
$snap = Join-Path $root 'windows/snap'
$appCore = Join-Path $root 'windows/app-core'
$appCoreTests = Join-Path $root 'windows/app-core-tests'

Invoke-Step 'cargo fmt --check' 'cargo' @('fmt', '--manifest-path', $manifest, '--all', '--check')
Invoke-Step 'cargo clippy (0 warnings)' 'cargo' @('clippy', '--manifest-path', $manifest, '--locked', '--workspace', '--all-targets', '--', '-D', 'warnings')
Invoke-Step 'probe build (0 warnings)' 'dotnet' @('build', $probe, '-warnaserror', '--nologo')
Invoke-Step 'app logic build (0 warnings)' 'dotnet' @('build', $appCore, '-warnaserror', '--nologo')

if (-not $Fast) {
    Invoke-Step 'cargo test' 'cargo' @('test', '--manifest-path', $manifest, '--locked', '--workspace')
    Invoke-Step 'cargo build --release' 'cargo' @('build', '--manifest-path', $manifest, '--locked', '--workspace', '--release')
    Invoke-Step 'probe tests' 'dotnet' @('run', '--project', $probeTests)
    Invoke-Step 'C# calls the core' 'dotnet' @('run', '--project', $coreTests)
    # The app needs the release library that the step above made. It builds for the processor of this PC.
    Invoke-Step 'app build (0 warnings)' 'dotnet' @('build', $app, '-warnaserror', '--nologo')
    Invoke-Step 'app logic tests' 'dotnet' @('run', '--project', $appCoreTests)
    Invoke-Step 'app drawing and secrets tests' 'dotnet' @('run', '--project', $appTests)
    # Draws outside the screen and never takes the focus. The pictures are in snapshots/windows.
    Invoke-Step 'every screen draws' 'dotnet' @('run', '--project', $snap, '--', (Join-Path $root 'snapshots/windows'))
}

$kind = if ($Fast) { 'fast' } else { 'full' }
Write-Host ('All {0} checks passed ({1:n1}s).' -f $kind, $total.Elapsed.TotalSeconds)
