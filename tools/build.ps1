param(
    [ValidateSet('build', 'run')]
    [string]$Action = 'build',
    [string]$Distribution
)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw 'WSL is required. Follow README.md to set up xtool on Windows.'
}
$wslArguments = @()
if ($Distribution) { $wslArguments += @('--distribution', $Distribution) }
# --cd handles the Windows path without interpolating it into shell code.
$wslArguments += @('--cd', $projectRoot, '--exec', 'bash', '-lc')
$command = 'command -v swift >/dev/null && command -v xtool >/dev/null || { echo "Install Swift and xtool in WSL first; see README.md." >&2; exit 1; }; xtool dev '
$command += $Action
& wsl.exe @wslArguments $command
if ($LASTEXITCODE -ne 0) {
    throw "xtool did not complete (exit $LASTEXITCODE). Check WSL access, Swift, the Darwin SDK, and signing setup."
}
