# Pure-ASCII, UTF-8 (no BOM) remote bootstrapper for Gemini-zh-CN.
# Safe for `irm https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main/get.ps1 | iex`
# on Windows PowerShell 5.1 and PowerShell 7+.
$ErrorActionPreference = "Stop"

$repoBase = if ($env:AGY_REPO_BASE) { $env:AGY_REPO_BASE.TrimEnd('/') } else { "https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main" }
$action = if ($env:AGY_ACTION) { $env:AGY_ACTION } else { "install" }
$resDir = if ($env:AGY_RES_DIR) { $env:AGY_RES_DIR } else { "" }
$detached = ($env:AGY_DETACHED -eq "1" -or $env:AGY_DETACHED -eq "true")
$force = ($env:AGY_FORCE -eq "1" -or $env:AGY_FORCE -eq "true")
$noRestart = ($env:AGY_NO_RESTART -eq "1" -or $env:AGY_NO_RESTART -eq "true")

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$tmpDir = Join-Path $env:TEMP ("gemini-zh-cn-dl-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$files = @("install.ps1", "bootstrap_index.js", "i18n_runner.js", "full_i18n_data.json")
Write-Host "[INFO] Downloading Gemini-zh-CN installer assets..." -ForegroundColor Cyan

$exitCode = 0
try {
    foreach ($f in $files) {
        $url = "$repoBase/$f"
        $dst = Join-Path $tmpDir $f
        Invoke-WebRequest -Uri $url -OutFile $dst -UseBasicParsing -TimeoutSec 30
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
    Write-Host "[TIP ] If GitHub raw is unreachable, download the ZIP from https://github.com/dengziqi64/Gemini-zh-CN and run install bat." -ForegroundColor Yellow
    $exitCode = 1
} finally {
    if (Test-Path $tmpDir) {
        Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($exitCode -ne 0) {
    throw "Gemini-zh-CN installer exited with code $exitCode"
}
