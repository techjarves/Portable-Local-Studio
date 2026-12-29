# Called by windows.bat on every launch. Updates installed image engines that are older than the
# release pinned in setup.ps1, because existing installs never re-run setup. Never blocks launch:
# failures only warn and the installed engine keeps working.

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent (Split-Path -Parent $scriptDir)
$engineRoot = Join-Path $rootDir "app\backend\win"

try {
    $setupScript = Join-Path $scriptDir "setup.ps1"
    $match = Select-String -Path $setupScript -Pattern '^\$imageEngineRelease = "([^"]+)"' | Select-Object -First 1
    if (-not $match -or -not (Test-Path $engineRoot)) { exit 0 }
    $required = $match.Matches[0].Groups[1].Value

    $stale = $null
    foreach ($id in @("cpu", "vulkan", "cuda")) {
        $dir = Join-Path $engineRoot $id
        if (-not (Test-Path (Join-Path $dir "sd-$id.exe"))) { continue }
        $stamp = Join-Path $dir ".backend-version"
        $installed = if (Test-Path $stamp) { (Get-Content $stamp -Raw).Trim() } else { "" }
        if (-not $installed.StartsWith($required)) {
            $stale = "$id ($(if ($installed) { $installed } else { 'unknown' }))"
            break
        }
    }
    if (-not $stale) { exit 0 }

    Write-Host ""
    Write-Host "  Updating the image engine to $required (installed: $stale)..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File $setupScript -ImageEngineOnly
    if ($LASTEXITCODE -ne 0) { throw "The update did not finish." }
    Write-Host "  Image engine is up to date."
} catch {
    Write-Host "  [WARN] Could not update the image engine (offline?). Continuing with the installed version." -ForegroundColor Yellow
    Write-Host "         $($_.Exception.Message)" -ForegroundColor DarkYellow
}
exit 0
