# Pure-ASCII, UTF-8 (no BOM) remote bootstrapper for Gemini-zh-CN.
# Safe for `irm https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main/get.ps1 | iex`
# on Windows PowerShell 5.1 and PowerShell 7+.
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$defaultMirrors = @(
    "https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main",
    "https://cdn.jsdelivr.net/gh/dengziqi64/Gemini-zh-CN@main"
)
$mirrors = if ($env:AGY_REPO_BASE) {
    @($env:AGY_REPO_BASE.TrimEnd('/')) + $defaultMirrors
} else {
    $defaultMirrors
}

$action = if ($env:AGY_ACTION) { $env:AGY_ACTION } else { "install" }
$resDir = if ($env:AGY_RES_DIR) { $env:AGY_RES_DIR } else { "" }
$detached = ($env:AGY_DETACHED -eq "1" -or $env:AGY_DETACHED -eq "true")
$force = ($env:AGY_FORCE -eq "1" -or $env:AGY_FORCE -eq "true")
$noRestart = ($env:AGY_NO_RESTART -eq "1" -or $env:AGY_NO_RESTART -eq "true")

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 16

function Invoke-ConcurrentDownload {
    param(
        [string]$BaseUrl,
        [string[]]$FileNames,
        [string]$DestDir,
        [int]$TimeoutMs = 12000
    )
    $clients = @()
    $tasks = @()
    try {
        foreach ($f in $FileNames) {
            $dst = Join-Path $DestDir $f
            if (Test-Path $dst) { Remove-Item -Path $dst -Force -ErrorAction SilentlyContinue }
            $wc = New-Object System.Net.WebClient
            $wc.Headers.Add("User-Agent", "Gemini-zh-CN-Installer/1.0")
            $clients += $wc
            $tasks += $wc.DownloadFileTaskAsync([uri]("$BaseUrl/$f"), $dst)
        }
        $all = [System.Threading.Tasks.Task]::WhenAll([System.Threading.Tasks.Task[]]$tasks)
        if (-not $all.Wait($TimeoutMs)) {
            foreach ($c in $clients) { try { $c.CancelAsync() } catch {} }
            throw "Download timed out after ${TimeoutMs}ms from $BaseUrl"
        }
        if ($all.IsFaulted) {
            $msg = if ($all.Exception -and $all.Exception.InnerException) { $all.Exception.InnerException.Message } else { "Download faulted" }
            throw $msg
        }
        foreach ($f in $FileNames) {
            $dst = Join-Path $DestDir $f
            if (-not (Test-Path $dst) -or (Get-Item $dst).Length -le 0) {
                throw "Downloaded file empty or missing: $f"
            }
        }
    } finally {
        foreach ($c in $clients) { try { $c.Dispose() } catch {} }
    }
}

$tmpDir = Join-Path $env:TEMP ("gemini-zh-cn-dl-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$files = @("install.ps1", "bootstrap_index.js", "i18n_runner.js", "full_i18n_data.json")
Write-Host "[INFO] Downloading Gemini-zh-CN assets concurrently..." -ForegroundColor Cyan

$exitCode = 0
try {
    $downloaded = $false
    $lastErr = ""
    foreach ($base in $mirrors) {
        try {
            Invoke-ConcurrentDownload -BaseUrl $base -FileNames $files -DestDir $tmpDir -TimeoutMs 12000
            Write-Host "[ OK ] Downloaded 4 assets from $base" -ForegroundColor Green
            $downloaded = $true
            break
        } catch {
            $lastErr = $_.Exception.Message
            Write-Host "[WARN] Mirror failed ($base): $lastErr" -ForegroundColor Yellow
        }
    }
    if (-not $downloaded) {
        throw "All download mirrors failed. Last error: $lastErr"
    }

    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", (Join-Path $tmpDir "install.ps1"),
        "-Action", $action
    )
    if ($resDir) { $argList += @("-ResourcesDir", $resDir) }
    if ($detached) { $argList += "-Detached" }
    if ($force) { $argList += "-Force" }
    if ($noRestart) { $argList += "-NoRestart" }

    & powershell.exe @argList
    $exitCode = $LASTEXITCODE
} catch {
    Write-Host "[FAIL] Remote install failed: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "[TIP ] If network is blocked, download the ZIP from https://github.com/dengziqi64/Gemini-zh-CN and run install bat." -ForegroundColor Yellow
    $exitCode = 1
} finally {
    if (Test-Path $tmpDir) {
        Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($exitCode -ne 0) {
    throw "Gemini-zh-CN installer exited with code $exitCode"
}
