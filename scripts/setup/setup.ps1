# Uncensored AI Studio - Setup Script
# scripts/setup/ lives under root, app/ is a root sibling of scripts/
# -ImageEngineOnly is used by update-image.ps1: it updates installed image engines and nothing else.
param([switch]$ImageEngineOnly)

$scriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir     = Split-Path -Parent (Split-Path -Parent $scriptDir)
$appDir      = Join-Path $rootDir "app"
$frontendDir = Join-Path $appDir  "frontend"
$toolsDir    = Join-Path $appDir  "tools"
$nodeDir     = Join-Path $toolsDir "node-win"
$nodeExe     = Join-Path $nodeDir  "node.exe"
$npmCmd      = Join-Path $nodeDir  "npm.cmd"
$distDir     = Join-Path $appDir   "dist"

# ── Helpers ───────────────────────────────────────────────────────────────────
function Print-Header {
    Write-Host ""
    Write-Host "  ============================================================" -ForegroundColor Cyan
    Write-Host "   UNCENSORED AI STUDIO      -  First-Time Setup" -ForegroundColor Cyan
    Write-Host "   100% Self-Contained  |  No System Install Required" -ForegroundColor DarkCyan
    Write-Host "  ============================================================" -ForegroundColor Cyan
    Write-Host ""
}

function Print-Step {
    param([int]$n, [int]$total, [string]$title)
    Write-Host ""
    Write-Host "  [$n/$total] $title" -ForegroundColor White
    Write-Host ("  " + "-" * 56) -ForegroundColor DarkGray
}

function Print-OK   { param([string]$m); Write-Host "   OK  $m" -ForegroundColor Green }
function Print-Info { param([string]$m); Write-Host "   >>  $m" -ForegroundColor Cyan }
function Print-Warn { param([string]$m); Write-Host "   !!  $m" -ForegroundColor Yellow }
function Print-Fail { param([string]$m); Write-Host "   XX  $m" -ForegroundColor Red }

function Get-IntelOpenVinoNpu {
    Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object {
            $name = [string]$_.Name
            $manufacturer = [string]$_.Manufacturer
            ($name -match "(?i)Intel.*(?:AI Boost|NPU)") -or
            (($manufacturer -match "(?i)Intel") -and ($name -match "(?i)(?:AI Boost|\bNPU\b)"))
        } |
        Select-Object -First 1
}

function Format-Bytes {
    param([long]$b)
    if ($b -gt 1GB) { return "{0:N2} GB" -f ($b / 1GB) }
    if ($b -gt 1MB) { return "{0:N1} MB" -f ($b / 1MB) }
    return "{0:N0} KB" -f ($b / 1KB)
}

function Format-Speed {
    param([double]$bps)
    if ($bps -gt 1MB) { return "{0:N1} MB/s" -f ($bps / 1MB) }
    return "{0:N0} KB/s" -f ($bps / 1KB)
}

function Enable-Tls12 {
    try {
        # Use the protocol's numeric value because older .NET enum definitions
        # do not expose the Tls12 member even when Windows supports TLS 1.2.
        $tls12 = [Enum]::ToObject([Net.SecurityProtocolType], 3072)
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor $tls12
    } catch {
        throw "TLS 1.2 could not be enabled. This setup requires 64-bit Windows 10 or Windows 11 with current system updates. $($_.Exception.Message)"
    }
}

function Invoke-RichDownload {
    param([string]$Url, [string]$Dest, [string]$Label)
    Print-Info "Downloading: $Label"
    Write-Host ""

    $barWidth  = 48

    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $lastBytes = [long]0
        $lastTime  = [DateTime]::Now
        $resp = $null
        $stream = $null
        $out = $null

        try {
            if (Test-Path $Dest) { Remove-Item $Dest -Force }
            Enable-Tls12
            $req    = [System.Net.HttpWebRequest]::Create($Url)
            $req.UserAgent = "Mozilla/5.0"
            $req.Timeout = 300000
            $req.ReadWriteTimeout = 300000
            $resp   = $req.GetResponse()
            $total  = [long]$resp.ContentLength
            $stream = $resp.GetResponseStream()
            $out    = [System.IO.File]::Create($Dest)
            $buf    = New-Object byte[] 65536
            $done   = [long]0

            while ($true) {
                $read = $stream.Read($buf, 0, $buf.Length)
                if ($read -le 0) { break }
                $out.Write($buf, 0, $read)
                $done += $read

                $now     = [DateTime]::Now
                $elapsed = ($now - $lastTime).TotalSeconds
                if ($elapsed -ge 0.35) {
                    $speed     = ($done - $lastBytes) / $elapsed
                    $lastBytes = $done
                    $lastTime  = $now
                    $pct  = if ($total -gt 0) { [int](($done / $total) * 100) } else { 0 }
                    $fill = [int](($pct / 100) * $barWidth)
                    $bar  = ("#" * $fill) + ("-" * ($barWidth - $fill))

                    $eta = ""
                    if ($speed -gt 0 -and $total -gt 0) {
                        $rem = [int](($total - $done) / $speed)
                        $eta = "  ETA $([int]($rem/60))m$($rem%60)s"
                    }

                    $dl  = Format-Bytes $done
                    $tot = if ($total -gt 0) { " / " + (Format-Bytes $total) } else { "" }
                    $spd = Format-Speed $speed
                    Write-Host -NoNewline "`r  [$bar] $pct%  $dl$tot  $spd$eta   "
                }
            }

            if ($total -gt 0 -and $done -ne $total) {
                throw "Download ended early: $(Format-Bytes $done) of $(Format-Bytes $total) received."
            }

            Write-Host "`r  [$("#" * $barWidth)] 100%  $(Format-Bytes $done)  Done!                         " -ForegroundColor Green
            Write-Host ""
            return $true
        } catch {
            Write-Host ""
            if ($attempt -lt 3) {
                Print-Warn "Download attempt $attempt failed: $_"
                Print-Info "Retrying download..."
                Start-Sleep -Seconds (2 * $attempt)
            } else {
                Print-Fail "Download failed after $attempt attempts: $_"
            }
        } finally {
            if ($out) { $out.Close() }
            if ($stream) { $stream.Close() }
            if ($resp) { $resp.Close() }
        }

        if (Test-Path $Dest) { Remove-Item $Dest -Force -ErrorAction SilentlyContinue }
    }

    return $false
}

function Expand-WithProgress {
    param([string]$ZipPath, [string]$Destination, [string]$Label)
    Print-Info "Extracting $Label..."
    Write-Host ""

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip   = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    $total = $zip.Entries.Count
    $barW  = 48
    $i = 0

    New-Item -ItemType Directory -Force -Path $Destination | Out-Null

    foreach ($entry in $zip.Entries) {
        $i++
        $pct  = [int](($i / $total) * 100)
        $fill = [int](($pct / 100) * $barW)
        $bar  = ("#" * $fill) + ("-" * ($barW - $fill))
        $name = $entry.Name
        if ($name.Length -gt 28) { $name = "..." + $name.Substring($name.Length - 28) }
        Write-Host -NoNewline "`r  [$bar] $pct%  $name                    "

        if ($entry.FullName.EndsWith("/") -or $entry.FullName.EndsWith("\")) {
            New-Item -ItemType Directory -Force -Path (Join-Path $Destination $entry.FullName) | Out-Null
        } else {
            $destFile = Join-Path $Destination $entry.FullName
            $destDir  = Split-Path -Parent $destFile
            New-Item -ItemType Directory -Force -Path $destDir | Out-Null
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destFile, $true)
        }
    }

    $zip.Dispose()
    Write-Host "`r  [$("#" * $barW)] 100%  $total files extracted!                    " -ForegroundColor Green
    Write-Host ""
}

function Ensure-VisualCppRuntime {
    $requiredDlls = @(
        "VCRUNTIME140.dll",
        "VCRUNTIME140_1.dll",
        "MSVCP140.dll",
        "MSVCP140_CODECVT_IDS.dll",
        "VCOMP140.dll"
    )
    $systemDir = Join-Path $env:WINDIR "System32"
    $missingDlls = @($requiredDlls | Where-Object { -not (Test-Path (Join-Path $systemDir $_)) })

    if ($missingDlls.Count -eq 0) {
        Print-OK "Microsoft Visual C++ runtime already ready."
        return
    }

    Print-Info "Installing the Microsoft Visual C++ runtime required by the Windows backends..."
    Print-Info "Windows may ask for administrator approval."
    New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
    $installer = Join-Path $toolsDir "vc_redist.x64.exe"
    $ok = Invoke-RichDownload `
        -Url "https://aka.ms/vc14/vc_redist.x64.exe" `
        -Dest $installer `
        -Label "Microsoft Visual C++ Redistributable (x64)"

    if (-not $ok) {
        throw "Cannot download the Microsoft Visual C++ Redistributable. Install https://aka.ms/vc14/vc_redist.x64.exe manually, then run setup again."
    }

    try {
        $process = Start-Process `
            -FilePath $installer `
            -ArgumentList "/install", "/passive", "/norestart" `
            -Verb RunAs `
            -Wait `
            -PassThru
        if ($process.ExitCode -notin @(0, 1638, 3010)) {
            throw "The Microsoft Visual C++ installer exited with code $($process.ExitCode)."
        }
    } finally {
        Remove-Item $installer -Force -ErrorAction SilentlyContinue
    }

    $missingDlls = @($requiredDlls | Where-Object { -not (Test-Path (Join-Path $systemDir $_)) })
    if ($missingDlls.Count -gt 0) {
        throw "The Microsoft Visual C++ runtime is still incomplete. Missing: $($missingDlls -join ', '). Restart Windows, install https://aka.ms/vc14/vc_redist.x64.exe manually, then run setup again."
    }

    Print-OK "Microsoft Visual C++ runtime installed successfully."
}

# ── stable-diffusion.cpp image engines ────────────────────────────────────────
# update-image.ps1 reads the next line, so keep its format.
$imageEngineRelease = "master-1352-400a530"
$imageEngineBaseUrl = "https://github.com/leejet/stable-diffusion.cpp/releases/download/master-1352-400a530"
$imageEngines = @{
    cpu    = @{ Exe = "sd-cpu.exe";    Version = $imageEngineRelease;                 Url = "$imageEngineBaseUrl/sd-master-400a530-bin-win-cpu-x64.zip";    Label = "CPU Backend (Windows x64, runtime dispatch)" }
    vulkan = @{ Exe = "sd-vulkan.exe"; Version = $imageEngineRelease;                 Url = "$imageEngineBaseUrl/sd-master-400a530-bin-win-vulkan-x64.zip"; Label = "Vulkan Backend (Windows x64)" }
    cuda   = @{ Exe = "sd-cuda.exe";   Version = "$imageEngineRelease-cuda12.8.1";    Url = "$imageEngineBaseUrl/sd-master-400a530-bin-win-cuda12-x64.zip"; Label = "CUDA 12.8 Backend (Windows x64)" }
}
$cudaRuntimeUrl  = "$imageEngineBaseUrl/cudart-sd-bin-win-cu12-x64.zip"
$cudaRuntimeDlls = @("cublas64_12.dll", "cublasLt64_12.dll", "cudart64_12.dll")

function Test-ImageEngineFiles {
    param([string]$Dir, [string]$ExeName)
    return (Test-Path (Join-Path $Dir $ExeName)) -and (Test-Path (Join-Path $Dir "stable-diffusion.dll"))
}

# Install or update one image engine. The new files are prepared in a separate folder and only
# replace the installed engine when complete, so a failed download never breaks a working setup.
function Install-ImageEngine {
    param([string]$Id)
    $engine      = $imageEngines[$Id]
    $winDir      = Join-Path $appDir "backend\win"
    $dest        = Join-Path $winDir $Id
    $staging     = Join-Path $winDir "$Id-new"
    $previous    = Join-Path $winDir "$Id-old"
    $versionFile = Join-Path $dest ".backend-version"
    $installed   = if (Test-Path $versionFile) { (Get-Content $versionFile -Raw).Trim() } else { "" }

    if ((Test-ImageEngineFiles $dest $engine.Exe) -and ($installed -eq $engine.Version)) {
        Print-OK "$($engine.Label) already ready."
        return $true
    }

    $zipPath = Join-Path $toolsDir "sd-$Id.zip"
    $tempDir = Join-Path $toolsDir "sd-$Id-temp"
    try {
        New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
        foreach ($dir in @($staging, $tempDir)) {
            if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
        }
        New-Item -ItemType Directory -Force -Path $staging | Out-Null

        if (-not (Invoke-RichDownload -Url $engine.Url -Dest $zipPath -Label "stable-diffusion.cpp $($engine.Label)")) { return $false }
        Expand-WithProgress -ZipPath $zipPath -Destination $tempDir -Label $engine.Label

        $serverExe = Get-ChildItem $tempDir -Filter "sd-server.exe" -Recurse | Select-Object -First 1
        if (-not $serverExe) { throw "sd-server.exe was not found in the downloaded archive." }
        Copy-Item $serverExe.FullName (Join-Path $staging $engine.Exe) -Force
        Get-ChildItem $tempDir -Recurse -File |
            Where-Object { ($_.Extension -eq ".dll") -or (($_.Extension -eq ".exe") -and ($_.Name -ne "sd-server.exe")) } |
            ForEach-Object { Copy-Item $_.FullName $staging -Force }
        if (-not (Test-ImageEngineFiles $staging $engine.Exe)) { throw "The downloaded archive is incomplete." }

        if ($Id -eq "cuda") {
            # The CUDA 12.8 runtime did not change, so reuse the installed copy (about 560 MB)
            foreach ($dll in $cudaRuntimeDlls) {
                $existing = Join-Path $dest $dll
                if ((Test-Path $existing) -and -not (Test-Path (Join-Path $staging $dll))) { Copy-Item $existing $staging -Force }
            }
            $missing = @($cudaRuntimeDlls | Where-Object { -not (Test-Path (Join-Path $staging $_)) })
            if ($missing.Count -gt 0) {
                Print-Info "Downloading the matching portable CUDA 12.8 runtime..."
                $runtimeZip = Join-Path $toolsDir "cuda-dlls.zip"
                if (-not (Invoke-RichDownload -Url $cudaRuntimeUrl -Dest $runtimeZip -Label "CUDA 12.8 Runtime DLLs (stable-diffusion.cpp)")) { return $false }
                Expand-WithProgress -ZipPath $runtimeZip -Destination $staging -Label "CUDA Runtime DLLs"
                Remove-Item $runtimeZip -Force
            }
        }
        Set-Content -Path (Join-Path $staging ".backend-version") -Value $engine.Version -Encoding ASCII

        # Renaming fails as a whole while the engine is running, which leaves it untouched
        if (Test-Path $previous) { Remove-Item $previous -Recurse -Force }
        if (Test-Path $dest) { Rename-Item $dest "$Id-old" -ErrorAction Stop }
        try {
            Rename-Item $staging $Id -ErrorAction Stop
        } catch {
            if (Test-Path $previous) { Rename-Item $previous $Id }
            throw
        }
        if (Test-Path $previous) { Remove-Item $previous -Recurse -Force -ErrorAction SilentlyContinue }
        Print-OK "$($engine.Label) installed successfully!"
        return $true
    } catch {
        Print-Warn "Could not install $($engine.Label): $($_.Exception.Message)"
        return $false
    } finally {
        foreach ($path in @($zipPath, $tempDir, $staging)) {
            if (Test-Path $path) { Remove-Item $path -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

if ($ImageEngineOnly) {
    $updateFailed = $false
    foreach ($id in @("cpu", "vulkan", "cuda")) {
        if (Test-Path (Join-Path $appDir "backend\win\$id\$($imageEngines[$id].Exe)")) {
            if (-not (Install-ImageEngine $id)) { $updateFailed = $true }
        }
    }
    if ($updateFailed) { exit 1 } else { exit 0 }
}

# ══════════════════════════════════════════════════════════════════════════════
Print-Header

$steps = 8

# ── Step 1: Portable Node.js ──────────────────────────────────────────────────
Print-Step 1 $steps "Setting up portable Node.js (app/tools/node-win/)"

$nodeReady = $false
if ((Test-Path $nodeExe) -and (Test-Path $npmCmd)) {
    try {
        $v = & $nodeExe --version
        # Test if npm is functional (doesn't throw parsing/unexpected token errors)
        $npmTest = & $nodeExe (Join-Path $nodeDir "node_modules\npm\bin\npm-cli.js") --version 2>&1
        if ($LASTEXITCODE -eq 0 -and $npmTest -match "^\d+\.\d+\.\d+") {
            $nodeReady = $true
            Print-OK "Portable Node.js already ready: $v"
        }
    } catch {}
}

if (-not $nodeReady) {
    if (Test-Path $nodeDir) {
        Print-Warn "Portable Node.js installation is corrupted or incomplete. Cleaning up..."
        Remove-Item $nodeDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $nodeZip = Join-Path $toolsDir "node.zip"
    New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null

    $ok = Invoke-RichDownload `
        -Url  "https://nodejs.org/dist/v22.12.0/node-v22.12.0-win-x64.zip" `
        -Dest $nodeZip `
        -Label "Node.js v22.12.0 LTS (Portable ZIP)"

    if (-not $ok) { Print-Fail "Cannot download Node.js."; Read-Host; exit 1 }

    Expand-WithProgress -ZipPath $nodeZip -Destination $toolsDir -Label "Node.js"
    Remove-Item $nodeZip -Force

    $extracted = Get-ChildItem $toolsDir -Directory | Where-Object { $_.Name -like "node-v*" } | Select-Object -First 1
    if ($extracted) {
        if (Test-Path $nodeDir) { Remove-Item $nodeDir -Recurse -Force }
        Rename-Item $extracted.FullName "node-win"
    }

    # Pause briefly to allow USB drive writes to flush
    Print-Info "Waiting for disk to flush..."
    Start-Sleep -Seconds 3

    # Re-verify
    $nodeReady = $false
    if ((Test-Path $nodeExe) -and (Test-Path $npmCmd)) {
        try {
            $v = & $nodeExe --version
            $npmTest = & $nodeExe (Join-Path $nodeDir "node_modules\npm\bin\npm-cli.js") --version 2>&1
            if ($LASTEXITCODE -eq 0 -and $npmTest -match "^\d+\.\d+\.\d+") {
                $nodeReady = $true
            }
        } catch {}
    }

    if (-not $nodeReady) {
        Print-Fail "Portable Node.js install is incomplete or corrupted. Close any running Uncensored AI Studio windows, delete app/tools/node-win, then run setup again."
        Read-Host; exit 1
    }

    Print-OK "Portable Node.js ready: $v"
}

try {
    Ensure-VisualCppRuntime
} catch {
    Print-Fail $_
    Read-Host
    exit 1
}

# ── Step 2: stable-diffusion.cpp GPU Backend (Dynamic Detection) ──────────────
$hasNvidia = $false
try {
    $gpus = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue
    foreach ($gpu in $gpus) {
        if ($gpu.Name -like "*NVIDIA*") {
            $hasNvidia = $true
        }
    }
} catch {}
if (-not $hasNvidia) {
    try {
        & nvidia-smi *> $null
        if ($LASTEXITCODE -eq 0) { $hasNvidia = $true }
    } catch {}
}

Print-Step 2 $steps "Setting up stable-diffusion.cpp image backends (app/backend/win/)"
if (-not (Install-ImageEngine "cpu")) { Print-Fail "Cannot install the CPU backend."; Read-Host; exit 1 }
if ($hasNvidia -and -not (Install-ImageEngine "cuda")) {
    Print-Warn "The CUDA backend is not available. Continuing with the Vulkan backend."
}
if (-not (Install-ImageEngine "vulkan")) { Print-Fail "Cannot install the Vulkan backend."; Read-Host; exit 1 }

# ── Step 3: npm install ───────────────────────────────────────────────────────
Print-Step 3 $steps "Setting up llama.cpp text backends (Vulkan + CPU)"
& (Join-Path $scriptDir "setup-llama.ps1")
if (-not $?) {
    Print-Fail "llama.cpp setup failed."
    Read-Host; exit 1
}

Print-Step 4 $steps "Setting up whisper.cpp speech backend"
& (Join-Path $scriptDir "setup-whisper.ps1")
if (-not $?) {
    Print-Fail "whisper.cpp setup failed."
    Read-Host; exit 1
}

Print-Step 5 $steps "Setting up Kokoro ONNX text-to-speech runtime"
& (Join-Path $scriptDir "setup-tts.ps1")
if (-not $?) {
    Print-Fail "Kokoro TTS setup failed."
    Read-Host; exit 1
}

$npu = Get-IntelOpenVinoNpu

Print-Step 6 $steps "Setting up portable OpenVINO NPU runtime"
if ($npu) {
    try {
        & (Join-Path $scriptDir "setup-openvino-npu.ps1")
        if (-not $?) {
            throw "OpenVINO NPU setup returned a failure status."
        }
    } catch {
        Print-Warn "OpenVINO NPU setup failed. Continuing with the available GPU/CPU backends. $($_.Exception.Message)"
    }
} else {
    Print-Info "Compatible Intel AI Boost NPU not detected. Skipping the optional OpenVINO NPU runtime."
}

Print-Step 7 $steps "Installing frontend dependencies (app/frontend/)"
Write-Host ""

if (-not (Test-Path $npmCmd)) {
    Print-Fail "npm.cmd was not found at $npmCmd"
    Print-Fail "Close any running Uncensored AI Studio windows, delete app/tools/node-win, then run setup again."
    Read-Host; exit 1
}

# If node_modules is a Unix symlink/junction, remove it so Windows can install natively into a real directory
$nodeModulesDir = Join-Path $frontendDir "node_modules"
$activeOsFile = Join-Path $frontendDir ".active_modules_os"
$prevOs = ""
if (Test-Path $activeOsFile) {
    $prevOs = (Get-Content $activeOsFile -Raw).Trim()
}

if (Test-Path $nodeModulesDir) {
    $item = Get-Item $nodeModulesDir
    if ($item.Attributes -match "ReparsePoint") {
        Print-Info "Removing Unix symlink for node_modules on Windows..."
        Remove-Item $nodeModulesDir -Force -ErrorAction SilentlyContinue
    } elseif ($prevOs -ne "windows" -and $prevOs -ne "") {
        # It's a real folder, but it belongs to another OS (e.g. linux or mac)
        Print-Info "Swapping out node_modules to node_modules_$prevOs..."
        $targetDir = Join-Path $frontendDir "node_modules_$prevOs"
        if (Test-Path $targetDir) { Remove-Item $targetDir -Recurse -Force -ErrorAction SilentlyContinue }
        Move-Item $nodeModulesDir $targetDir -Force
    }
}

# Now swap in node_modules_windows if it exists
$winModulesDir = Join-Path $frontendDir "node_modules_windows"
if ((Test-Path $winModulesDir) -and -not (Test-Path $nodeModulesDir)) {
    Print-Info "Swapping in node_modules_windows..."
    Move-Item $winModulesDir $nodeModulesDir -Force
}

# Mark windows as active
"windows" | Out-File -FilePath $activeOsFile -NoNewline -Encoding utf8

Push-Location $frontendDir
$oldPath = $env:PATH
try {
    $env:PATH = "$nodeDir;$env:PATH"
    & $npmCmd install --prefer-offline --loglevel=error
    if ($LASTEXITCODE -ne 0) {
        Print-Fail "npm install failed."
        Read-Host; exit 1
    }
    Write-Host ""
    Print-OK "Dependencies installed!"

    # ── Step 4: Build frontend ────────────────────────────────────────────────
    Print-Step 8 $steps "Building frontend -> app/dist/"
    Write-Host ""

    & $npmCmd run build
    if ($LASTEXITCODE -ne 0) {
        Print-Fail "Frontend build failed."
        Read-Host; exit 1
    }
    Write-Host ""
    Print-OK "Frontend built!"
} finally {
    $env:PATH = $oldPath
    Pop-Location
}

# ── Done ─────────────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "  ============================================================" -ForegroundColor Green
Write-Host "   Setup complete! Just double-click windows.bat to launch." -ForegroundColor Green
Write-Host "  ============================================================" -ForegroundColor Green
Write-Host ""
Read-Host "  Press Enter to close..."
