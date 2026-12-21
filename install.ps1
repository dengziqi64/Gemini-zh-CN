[CmdletBinding()]
param(
    [ValidateSet("install", "uninstall", "status")]
    [string]$Action = "install",
    [string]$ResourcesDir = "",
    [string]$RepoBaseUrl = "https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main",
    [switch]$NoRestart,
    [switch]$Force,
    [switch]$Detached,
    [int]$DelaySeconds = 3,
    [string]$LogFile = "",
    [switch]$DetachedWorker,
    [string]$CleanupDir = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Add-Type -AssemblyName System.Runtime.Serialization
Add-Type -AssemblyName System.Xml
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$BOOTSTRAP_MARKER = ".zh_cn_bootstrap.json"
$CUSTOM_BOOTSTRAP_MARKER = ".custom_bootstrap.json"
$BACKUP_NAME = "app.asar.official.bak"
$ORIG_ASAR_NAME = "_app.asar"
$FALLBACK_CDN_BASE = "https://cdn.jsdelivr.net/gh/dengziqi64/Gemini-zh-CN@main"
$script:ActiveLogFile = if ($DetachedWorker -and $LogFile) { $LogFile } else { "" }

function Read-JsonXmlDocument {
    param([byte[]]$Bytes)
    $quotas = [System.Xml.XmlDictionaryReaderQuotas]::Max
    $reader = [System.Runtime.Serialization.Json.JsonReaderWriterFactory]::CreateJsonReader($Bytes, $quotas)
    try {
        $doc = New-Object System.Xml.XmlDocument
        $doc.Load($reader)
        return $doc
    } finally {
        $reader.Close()
    }
}

function Get-JsonChildNode {
    param(
        [System.Xml.XmlNode]$Parent,
        [string]$Key
    )
    if ($null -eq $Parent) { return $null }
    foreach ($child in $Parent.ChildNodes) {
        if ($child.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        if ($child.LocalName -eq "item" -and $child.HasAttribute("item")) {
            if ($child.GetAttribute("item") -ceq $Key) { return $child }
        } elseif ($child.LocalName -ceq $Key) {
            return $child
        }
    }
    return $null
}

function Write-LogLine {
    param([string]$Level, [string]$Msg)
    if (-not $script:ActiveLogFile) { return }
    try {
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $line = "[$ts] [$Level] $Msg`r`n"
        [System.IO.File]::AppendAllText($script:ActiveLogFile, $line, $Utf8NoBom)
    } catch {}
}

function Write-Info($msg) { Write-LogLine "INFO" $msg; Write-Host "[INFO] $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-LogLine " OK " $msg; Write-Host "[ OK ] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-LogLine "WARN" $msg; Write-Host "[WARN] $msg" -ForegroundColor Yellow }
function Write-Err($msg)  { Write-LogLine "FAIL" $msg; Write-Host "[FAIL] $msg" -ForegroundColor Red }

function Invoke-WithRetry {
    param(
        [scriptblock]$ScriptBlock,
        [int]$MaxAttempts = 6,
        [int]$DelayMs = 300,
        [string]$Label = "文件操作"
    )
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            return (& $ScriptBlock)
        } catch {
            if ($attempt -ge $MaxAttempts) { throw }
            Write-Warn "$Label 遇到短暂占用（第 $attempt/$MaxAttempts 次），${DelayMs}ms 后自动重试..."
            Start-Sleep -Milliseconds $DelayMs
        }
    }
}

function Test-DirectoryWritable {
    param([string]$Dir)
    $probe = Join-Path $Dir (".zh_cn_write_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".tmp")
    try {
        [System.IO.File]::WriteAllText($probe, "ok", $Utf8NoBom)
        Remove-Item -Path $probe -Force -ErrorAction SilentlyContinue
    } catch {
        throw "当前没有目录写入权限：$Dir`n如果 Antigravity 安装在 Program Files 下，请右键「一键安装汉化.bat」或终端选择「以管理员身份运行」后再试。`n详情：$($_.Exception.Message)"
    }
}

function Assert-SafeBootstrapTarget {
    param([string]$ResDir)
    $appAsar = Join-Path $ResDir "app.asar"
    $origAsar = Join-Path $ResDir $ORIG_ASAR_NAME
    $curMeta = Read-AsarMeta -AsarPath $appAsar
    if (Test-AsarHasTopFile -FilesNode $curMeta.FilesNode -FileName $BOOTSTRAP_MARKER) {
        return $true
    }
    if (Test-AsarHasTopFile -FilesNode $curMeta.FilesNode -FileName $CUSTOM_BOOTSTRAP_MARKER) {
        throw "检测到当前客户端已安装第三方/自定义引导层（$CUSTOM_BOOTSTRAP_MARKER，例如动态壁纸定制版）。为防止覆盖您的原包与定制配置，已自动中止安装。"
    }
    $appSize = (Get-Item -Path $appAsar).Length
    if ((Test-Path $origAsar) -and ($appSize -lt 524288)) {
        throw "检测到目录中已存在 $ORIG_ASAR_NAME 且当前 app.asar 体积异常偏小（$appSize 字节），疑似第三方引导层。为保护官方原包备份，已自动中止。"
    }
    return $false
}

function Start-DetachedAction {
    param(
        [string]$ActionName,
        [string]$ResDir,
        [string]$AssetsDir
    )
    $scriptSelf = $PSCommandPath
    if (-not $scriptSelf -or -not (Test-Path $scriptSelf)) {
        throw "当前非文件执行模式，无法派生脱钩进程。请通过本地 install.ps1 或 get.ps1 调用 -Detached。"
    }

    $stageDir = Join-Path $env:TEMP ("gemini-zh-cn-stage-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
    Copy-Item -Path $scriptSelf -Destination (Join-Path $stageDir "install.ps1") -Force
    if ($ActionName -eq "install") {
        foreach ($f in @("full_i18n_data.json", "i18n_runner.js", "bootstrap_index.js")) {
            Copy-Item -Path (Join-Path $AssetsDir $f) -Destination (Join-Path $stageDir $f) -Force
        }
    }

    $logPath = if ($LogFile) { $LogFile } else { Join-Path $env:TEMP "gemini-zh-cn-install.log" }
    $logParent = Split-Path $logPath -Parent
    if ($logParent -and -not (Test-Path $logParent)) {
        New-Item -ItemType Directory -Path $logParent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($logPath, "", $Utf8NoBom)

    $delay = [Math]::Max(1, $DelaySeconds)
    $esc = { param([string]$s) $s.Replace("'", "''") }
    $cmdParts = @(
        "& '$(& $esc (Join-Path $stageDir 'install.ps1'))'",
        "-Action '$(& $esc $ActionName)'",
        "-ResourcesDir '$(& $esc $ResDir)'",
        "-Force",
        "-DetachedWorker",
        "-DelaySeconds $delay",
        "-LogFile '$(& $esc $logPath)'",
        "-CleanupDir '$(& $esc $stageDir)'"
    )
    if ($NoRestart) { $cmdParts += "-NoRestart" }
    $cmdText = $cmdParts -join " "
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmdText))

    $proc = Start-Process -FilePath "powershell.exe" -WindowStyle Hidden -PassThru -ArgumentList @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-EncodedCommand", $encoded
    )
    if (-not $proc -or -not $proc.Id) {
        Remove-Item -Path $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        throw "派生后台脱钩安装进程失败。"
    }

    Write-Ok "======================================================="
    Write-Ok "已派发独立后台任务（PID=$($proc.Id)），将在 $delay 秒后自动执行："
    Write-Ok "  关闭 Antigravity -> 写入持久化汉化并校验 -> 自动重启"
    Write-Info "执行日志：$logPath"
    Write-Info "提示：日后客户端官方更新若变回英文，对反重力说一声「更新了，用 Gemini-zh-CN 恢复汉化」即可恢复。"
    Write-Ok "======================================================="
}

function Find-AntigravityResources {
    param([string]$HintDir)

    if ($HintDir) {
        $p = $HintDir.Trim('"').TrimEnd('\', '/')
        if (Test-Path (Join-Path $p "app.asar")) { return (Resolve-Path $p).Path }
        $sub = Join-Path $p "resources"
        if (Test-Path (Join-Path $sub "app.asar")) { return (Resolve-Path $sub).Path }
        throw "指定目录未找到 app.asar：$HintDir"
    }

    # 1. Detect from running Antigravity process first (supports custom install paths)
    $procs = Get-Process -Name "Antigravity" -ErrorAction SilentlyContinue
    foreach ($pr in $procs) {
        try {
            $exe = $pr.Path
            if ($exe) {
                $cand = Join-Path (Split-Path $exe -Parent) "resources"
                if (Test-Path (Join-Path $cand "app.asar")) { return $cand }
            }
        } catch {}
    }

    # 2. Common Windows installation paths
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\antigravity\resources"),
        (Join-Path $env:LOCALAPPDATA "Programs\Antigravity\resources"),
        (Join-Path $env:ProgramFiles "Antigravity\resources"),
        (Join-Path $env:LOCALAPPDATA "antigravity\resources")
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path (Join-Path $c "app.asar"))) { return $c }
    }

    # 3. Windows Uninstall registry lookup (supports custom drives like D:\Antigravity)
    $regRoots = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($rk in $regRoots) {
        try {
            $entries = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "*Antigravity*" }
            foreach ($e in $entries) {
                $dirs = @()
                if ($e.InstallLocation) { $dirs += $e.InstallLocation.Trim('"').TrimEnd('\', '/') }
                if ($e.DisplayIcon) {
                    $iconPath = ($e.DisplayIcon -split ',')[0].Trim('"')
                    if ($iconPath) { $dirs += (Split-Path $iconPath -Parent) }
                }
                foreach ($d in $dirs) {
                    if (-not $d) { continue }
                    $candRes = Join-Path $d "resources"
                    if (Test-Path (Join-Path $candRes "app.asar")) { return $candRes }
                }
            }
        } catch {}
    }

    throw "未能自动找到 Antigravity 安装目录。请手动指定：.\install.ps1 -Action $Action -ResourcesDir `"你的安装目录\resources`""
}

function Read-AsarMeta {
    param([string]$AsarPath)
    $fs = [System.IO.File]::OpenRead($AsarPath)
    try {
        $prefix = New-Object byte[] 16
        $read = $fs.Read($prefix, 0, 16)
        if ($read -lt 16) { throw "ASAR 文件头损坏（不足 16 字节）：$AsarPath" }
        $headerSize = [System.BitConverter]::ToUInt32($prefix, 4)
        $jsonSize = [System.BitConverter]::ToUInt32($prefix, 12)
        if ($jsonSize -eq 0 -or $jsonSize -gt 52428800) {
            throw "ASAR 头大小异常（jsonSize=$jsonSize）：$AsarPath"
        }
        $jsonBytes = New-Object byte[] $jsonSize
        $got = $fs.Read($jsonBytes, 0, [int]$jsonSize)
        if ($got -ne [int]$jsonSize) { throw "ASAR JSON 头读取不完整：$AsarPath" }
        $xmlDoc = Read-JsonXmlDocument -Bytes $jsonBytes
        $filesNode = Get-JsonChildNode -Parent $xmlDoc.DocumentElement -Key "files"
        $payloadBase = [int64](8 + $headerSize)
        return @{
            FilesNode   = $filesNode
            PayloadBase = $payloadBase
        }
    } finally {
        $fs.Dispose()
    }
}

function Test-AsarHasTopFile {
    param($FilesNode, [string]$FileName)
    return ($null -ne (Get-JsonChildNode -Parent $FilesNode -Key $FileName))
}

function Read-AsarTopFileText {
    param([string]$AsarPath, [string]$FileName)
    $meta = Read-AsarMeta -AsarPath $AsarPath
    $entry = Get-JsonChildNode -Parent $meta.FilesNode -Key $FileName
    if ($null -eq $entry) {
        return $null
    }
    $offsetNode = Get-JsonChildNode -Parent $entry -Key "offset"
    $sizeNode = Get-JsonChildNode -Parent $entry -Key "size"
    if ($null -eq $offsetNode -or $null -eq $sizeNode) {
        return $null
    }
    $offset = [int64]$offsetNode.InnerText
    $size = [int]$sizeNode.InnerText
    $fs = [System.IO.File]::OpenRead($AsarPath)
    try {
        $fs.Seek($meta.PayloadBase + $offset, [System.IO.SeekOrigin]::Begin) | Out-Null
        $buf = New-Object byte[] $size
        $read = 0
        while ($read -lt $size) {
            $n = $fs.Read($buf, $read, $size - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        return $Utf8NoBom.GetString($buf, 0, $read)
    } finally {
        $fs.Dispose()
    }
}

function Write-BootstrapAsar {
    param(
        [string]$OutPath,
        [hashtable]$FileBytesMap
    )
    $keys = @($FileBytesMap.Keys | Sort-Object)
    $filesMeta = [ordered]@{}
    $msPayload = New-Object System.IO.MemoryStream
    try {
        $offset = [int64]0
        foreach ($k in $keys) {
            [byte[]]$data = $FileBytesMap[$k]
            $filesMeta[$k] = [ordered]@{
                size   = $data.Length
                offset = $offset.ToString()
            }
            $msPayload.Write($data, 0, $data.Length)
            $offset += $data.Length
        }

        $headerObj = [ordered]@{ files = $filesMeta }
        $headerJson = ($headerObj | ConvertTo-Json -Depth 10 -Compress)
        [byte[]]$headerBytes = $Utf8NoBom.GetBytes($headerJson)
        $jsonLen = $headerBytes.Length
        $padLen = (4 - ((4 + $jsonLen) % 4)) % 4
        $innerSize = 4 + $jsonLen + $padLen
        $headerSize = 4 + $innerSize

        $tmpOut = "$OutPath.tmp"
        $outFs = [System.IO.File]::Create($tmpOut)
        try {
            $outFs.Write([System.BitConverter]::GetBytes([uint32]4), 0, 4)
            $outFs.Write([System.BitConverter]::GetBytes([uint32]$headerSize), 0, 4)
            $outFs.Write([System.BitConverter]::GetBytes([uint32]$innerSize), 0, 4)
            $outFs.Write([System.BitConverter]::GetBytes([uint32]$jsonLen), 0, 4)
            $outFs.Write($headerBytes, 0, $jsonLen)
            if ($padLen -gt 0) {
                $padBytes = New-Object byte[] $padLen
                $outFs.Write($padBytes, 0, $padLen)
            }
            $payloadArr = $msPayload.ToArray()
            $outFs.Write($payloadArr, 0, $payloadArr.Length)
            $outFs.Flush()
        } finally {
            $outFs.Dispose()
        }

        # Readback verification before replacing target
        $verify = Read-AsarMeta -AsarPath $tmpOut
        foreach ($k in $keys) {
            if (-not (Test-AsarHasTopFile -FilesNode $verify.FilesNode -FileName $k)) {
                Remove-Item $tmpOut -Force -ErrorAction SilentlyContinue
                throw "ASAR 回读校验失败：缺少条目 $k"
            }
        }

        Invoke-WithRetry -Label "替换 app.asar" -ScriptBlock {
            if (Test-Path $OutPath) {
                Remove-Item $OutPath -Force
            }
            Move-Item -Path $tmpOut -Destination $OutPath -Force
        }
    } finally {
        $msPayload.Dispose()
    }
}

function Resolve-SourceAssets {
    param([string]$BaseUrl)

    $needed = @("full_i18n_data.json", "i18n_runner.js", "bootstrap_index.js")
    $localDir = $PSScriptRoot
    if ($localDir) {
        $allLocal = $true
        foreach ($f in $needed) {
            if (-not (Test-Path (Join-Path $localDir $f))) { $allLocal = $false; break }
        }
        if ($allLocal) {
            return @{ Dir = $localDir; IsTemp = $false }
        }
    }

    # Remote concurrent download mode with automatic jsDelivr CDN fallback
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::DefaultConnectionLimit = 16
    $tmpDir = Join-Path $env:TEMP ("gemini-zh-cn-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

    $mirrors = @($BaseUrl.TrimEnd('/'))
    if ($mirrors[0] -ne $FALLBACK_CDN_BASE) { $mirrors += $FALLBACK_CDN_BASE }

    Write-Info "正在并发下载最新汉化资源..."
    $downloaded = $false
    $lastErr = ""
    foreach ($mirror in $mirrors) {
        $clients = @()
        $tasks = @()
        try {
            foreach ($f in $needed) {
                $dst = Join-Path $tmpDir $f
                if (Test-Path $dst) { Remove-Item -Path $dst -Force -ErrorAction SilentlyContinue }
                $wc = New-Object System.Net.WebClient
                $wc.Headers.Add("User-Agent", "Gemini-zh-CN-Installer/1.0")
                $clients += $wc
                $tasks += $wc.DownloadFileTaskAsync([uri]("$mirror/$f"), $dst)
            }
            $all = [System.Threading.Tasks.Task]::WhenAll([System.Threading.Tasks.Task[]]$tasks)
            if (-not $all.Wait(12000)) {
                foreach ($c in $clients) { try { $c.CancelAsync() } catch {} }
                throw "下载超时（12s）：$mirror"
            }
            if ($all.IsFaulted) {
                $msg = if ($all.Exception -and $all.Exception.InnerException) { $all.Exception.InnerException.Message } else { "下载失败" }
                throw $msg
            }
            foreach ($f in $needed) {
                $dst = Join-Path $tmpDir $f
                if (-not (Test-Path $dst) -or (Get-Item $dst).Length -le 0) {
                    throw "文件为空或缺失：$f"
                }
            }
            Write-Ok "汉化资源下载完成（源：$mirror）"
            $downloaded = $true
            break
        } catch {
            $lastErr = $_.Exception.Message
            Write-Warn "下载源失败（$mirror）：$lastErr"
        } finally {
            foreach ($c in $clients) { try { $c.Dispose() } catch {} }
        }
    }
    if (-not $downloaded) {
        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        throw "所有下载源均失败：$lastErr`n请检查网络或代理设置，或直接从 GitHub 下载仓库 ZIP 解压后双击「一键安装汉化.bat」。"
    }
    return @{ Dir = $tmpDir; IsTemp = $true }
}

function Get-TargetAntigravityProcesses {
    param([string]$ResDir)
    $appRoot = (Split-Path $ResDir -Parent).TrimEnd('\', '/').ToLowerInvariant()
    $matched = @()
    foreach ($p in @(Get-Process -Name "Antigravity" -ErrorAction SilentlyContinue)) {
        try {
            $exe = $p.Path
            if ($exe) {
                $dir = (Split-Path $exe -Parent).TrimEnd('\', '/').ToLowerInvariant()
                if ($dir -eq $appRoot) { $matched += $p }
            }
        } catch {
            # Ignore inaccessible processes from unrelated directories
        }
    }
    return ,$matched
}

function Stop-AntigravitySafely {
    param(
        [string]$ResDir,
        [switch]$SkipPrompt
    )

    $procs = Get-TargetAntigravityProcesses -ResDir $ResDir
    if ($procs.Count -eq 0) { return $false }

    Write-Warn "检测到 Antigravity 正在运行（共 $($procs.Count) 个进程，含后台托盘驻留）。"
    Write-Warn "为避免文件占用与旧进程假重启，必须先彻底关闭所有 Antigravity 进程。"
    if (-not $SkipPrompt) {
        Read-Host "按回车键自动关闭 Antigravity 并继续（按 Ctrl+C 取消）" | Out-Null
    }

    foreach ($p in $procs) {
        try { if ($p.MainWindowHandle -ne 0) { $p.CloseMainWindow() | Out-Null } } catch {}
    }
    Start-Sleep -Milliseconds 900

    $still = Get-TargetAntigravityProcesses -ResDir $ResDir
    if ($still.Count -gt 0) {
        $still | Stop-Process -Force -ErrorAction SilentlyContinue
    }

    for ($i = 0; $i -lt 20; $i++) {
        $left = Get-TargetAntigravityProcesses -ResDir $ResDir
        if ($left.Count -eq 0) { break }
        Start-Sleep -Milliseconds 250
    }
    Start-Sleep -Milliseconds 400
    Write-Ok "已彻底结束 Antigravity 残留进程"
    return $true
}

function Start-AntigravityApp {
    param([string]$ResDir)
    $appRoot = Split-Path $ResDir -Parent
    $exe = Join-Path $appRoot "Antigravity.exe"
    if (Test-Path $exe) {
        Write-Info "正在重新启动 Antigravity..."
        Start-Process -FilePath $exe -WorkingDirectory $appRoot
        Write-Ok "已拉起 Antigravity，汉化将持久生效！"
    } else {
        Write-Warn "未在 $appRoot 找到 Antigravity.exe，请手动启动客户端。"
    }
}

function Test-JsSyntaxIfNodeAvailable {
    param([string[]]$Files)
    $candidates = @(Get-Command node -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq "Application" })
    $validNode = $null
    foreach ($c in $candidates) {
        try {
            $ver = (& $c.Source --version 2>$null) -join ""
            if ($LASTEXITCODE -eq 0 -and $ver -match '^v\d+\.') {
                $validNode = $c.Source
                break
            }
        } catch {}
    }
    if (-not $validNode) { return }
    foreach ($f in $Files) {
        $out = (& $validNode --check $f 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) {
            throw "JS 语法门禁校验失败（$f）：`n$out"
        }
    }
    Write-Ok "已通过 Node.js 静态语法门禁校验（node --check）"
}

function Show-Status {
    param([string]$ResDir)
    $appAsar = Join-Path $ResDir "app.asar"
    $origAsar = Join-Path $ResDir $ORIG_ASAR_NAME
    $bakAsar = Join-Path $ResDir $BACKUP_NAME
    $dataFile = Join-Path $ResDir "i18n_data.json"
    $runnerFile = Join-Path $ResDir "i18n_runner.js"

    Write-Info "客户端目录：$ResDir"
    $meta = Read-AsarMeta -AsarPath $appAsar
    $pkgText = Read-AsarTopFileText -AsarPath $appAsar -FileName "package.json"
    $pkg = if ($pkgText) { $pkgText | ConvertFrom-Json } else { $null }
    $ver = if ($pkg -and $pkg.version) { $pkg.version } else { "未知" }

    $isBoot = Test-AsarHasTopFile -FilesNode $meta.FilesNode -FileName $BOOTSTRAP_MARKER
    $isCustom = Test-AsarHasTopFile -FilesNode $meta.FilesNode -FileName $CUSTOM_BOOTSTRAP_MARKER
    if ($isBoot) {
        Write-Ok "汉化状态：已持久化安装（双层 ASAR 引导，适配版本 v$ver）"
        Write-Info "官方原包 (_app.asar)：$(if (Test-Path $origAsar) { '正常' } else { '缺失！请立即执行卸载或重新安装' })"
        Write-Info "官方备份 ($BACKUP_NAME)：$(if (Test-Path $bakAsar) { '正常' } else { '缺失' })"
        Write-Info "词库文件 (i18n_data.json)：$(if (Test-Path $dataFile) { '正常 (' + (Get-Item $dataFile).Length + ' B)' } else { '缺失' })"
        Write-Info "注入引擎 (i18n_runner.js)：$(if (Test-Path $runnerFile) { '正常 (' + (Get-Item $runnerFile).Length + ' B)' } else { '缺失' })"
    } elseif ($isCustom) {
        Write-Warn "汉化状态：检测到第三方/自定义引导层（$CUSTOM_BOOTSTRAP_MARKER，v$ver），本工具不会覆盖该引导层。"
    } else {
        Write-Warn "汉化状态：当前为纯净官方原版（v$ver）—— 尚未安装，或客户端自动更新后已覆盖 app.asar。"
        Write-Info "提示：运行 install（或双击「一键安装汉化.bat」）即可 1 秒持久生效。"
    }
}

function Invoke-Install {
    param([string]$ResDir)

    # 0. Pre-flight write permission & custom-bootstrap safety check BEFORE closing Antigravity
    Test-DirectoryWritable -Dir $ResDir
    $isAlreadyBootstrap = Assert-SafeBootstrapTarget -ResDir $ResDir

    $assets = Resolve-SourceAssets -BaseUrl $RepoBaseUrl
    try {
        $srcData = Join-Path $assets.Dir "full_i18n_data.json"
        $srcRunner = Join-Path $assets.Dir "i18n_runner.js"
        $srcBootstrap = Join-Path $assets.Dir "bootstrap_index.js"

        # 1. Validate JSON (case-sensitive .NET parser) & JS syntax BEFORE touching client files
        $dataBytes = [System.IO.File]::ReadAllBytes($srcData)
        $dataDoc = Read-JsonXmlDocument -Bytes $dataBytes
        $exactNode = Get-JsonChildNode -Parent $dataDoc.DocumentElement -Key "exact"
        $exactCount = if ($null -ne $exactNode) { $exactNode.ChildNodes.Count } else { 0 }
        if ($exactCount -lt 100) {
            throw "词库文件校验异常：exact 词条数过少（$exactCount）"
        }
        Test-JsSyntaxIfNodeAvailable -Files @($srcRunner, $srcBootstrap)

        if ($Detached -and -not $DetachedWorker) {
            Start-DetachedAction -ActionName "install" -ResDir $ResDir -AssetsDir $assets.Dir
            return
        }

        # 2. Ensure Antigravity processes are fully exited (prevents file lock & tray fake-restart)
        $wasRunning = Stop-AntigravitySafely -ResDir $ResDir -SkipPrompt:($Force -or $DetachedWorker)

        $appAsar = Join-Path $ResDir "app.asar"
        $origAsar = Join-Path $ResDir $ORIG_ASAR_NAME
        $bakAsar = Join-Path $ResDir $BACKUP_NAME
        $dstData = Join-Path $ResDir "i18n_data.json"
        $dstRunner = Join-Path $ResDir "i18n_runner.js"

        $isAlreadyBootstrap = Assert-SafeBootstrapTarget -ResDir $ResDir

        if (-not $isAlreadyBootstrap) {
            # Fresh install OR post-auto-update official app.asar
            Write-Info "检测到官方原版 app.asar，正在备份原件并建立双层引导..."
            Invoke-WithRetry -Label "备份官方 app.asar" -ScriptBlock {
                Copy-Item -Path $appAsar -Destination $bakAsar -Force
                Copy-Item -Path $appAsar -Destination $origAsar -Force
            }
            Write-Ok "已保存官方原版备份：$BACKUP_NAME"
        } else {
            Write-Info "检测到已安装双层引导，正在刷新词库与引导层..."
            if (-not (Test-Path $origAsar)) {
                if (Test-Path $bakAsar) {
                    Copy-Item -Path $bakAsar -Destination $origAsar -Force
                    Write-Warn "已从官方备份恢复 _app.asar"
                } else {
                    throw "未找到官方原包 _app.asar 且无备份，请重新安装 Antigravity 官方客户端后再试。"
                }
            }
        }

        # Read official package.json metadata from _app.asar
        $origPkgText = Read-AsarTopFileText -AsarPath $origAsar -FileName "package.json"
        if (-not $origPkgText) {
            throw "无法从 _app.asar 读取 package.json"
        }
        $origPkg = $origPkgText | ConvertFrom-Json
        $appVer = if ($origPkg.version) { [string]$origPkg.version } else { "0.0.0" }
        $prodName = if ($origPkg.productName) { [string]$origPkg.productName } else { "Antigravity" }
        $pkgName = if ($origPkg.name) { [string]$origPkg.name } else { "antigravity" }

        # Copy externalized dictionary & runner
        Copy-Item -Path $srcData -Destination $dstData -Force
        Copy-Item -Path $srcRunner -Destination $dstRunner -Force

        # Build thin bootstrap app.asar with rollback protection
        $manifestJson = ([ordered]@{
            name        = $pkgName
            productName = $prodName
            version     = $appVer
            private     = $true
            main        = "index.js"
        } | ConvertTo-Json -Depth 5)

        $markerJson = ([ordered]@{
            schemaVersion      = 1
            project            = "Gemini-zh-CN"
            antigravityVersion = $appVer
            installedAt        = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        } | ConvertTo-Json -Depth 5)

        $bootstrapBytes = [System.IO.File]::ReadAllBytes($srcBootstrap)
        try {
            Write-BootstrapAsar -OutPath $appAsar -FileBytesMap @{
                "package.json"    = $Utf8NoBom.GetBytes($manifestJson)
                $BOOTSTRAP_MARKER = $Utf8NoBom.GetBytes($markerJson)
                "index.js"        = $bootstrapBytes
            }
        } catch {
            Write-Err "写入引导层失败，正在自动回滚官方原版 app.asar..."
            if (Test-Path $bakAsar) {
                Copy-Item -Path $bakAsar -Destination $appAsar -Force
                Write-Warn "已自动回滚到官方原版，客户端不受影响。"
            }
            throw
        }

        # Final verification readback
        $postPkg = (Read-AsarTopFileText -AsarPath $appAsar -FileName "package.json") | ConvertFrom-Json
        if ($postPkg.version -ne $appVer) {
            throw "最终回读校验失败：版本号不匹配"
        }

        Write-Ok "======================================================="
        Write-Ok "Antigravity 持久化汉化安装成功！"
        Write-Ok "适配版本：v$appVer ｜ 精确词条：$exactCount 条"
        Write-Ok "机制：双层 ASAR 引导（正常重启、刷新页面均持久保留）"
        Write-Ok "提示：日后客户端官方更新若变回英文，对反重力说一声「更新了，用 Gemini-zh-CN 恢复汉化」（或再双击一次「一键安装汉化.bat」）即可自动恢复"
        Write-Ok "======================================================="

        if (-not $NoRestart) {
            Start-AntigravityApp -ResDir $ResDir
        } elseif ($wasRunning) {
            Write-Info "已指定 -NoRestart，请稍后手动启动 Antigravity。"
        }
    } finally {
        if ($assets.IsTemp -and (Test-Path $assets.Dir)) {
            Remove-Item $assets.Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-Uninstall {
    param([string]$ResDir)

    Test-DirectoryWritable -Dir $ResDir

    $appAsar = Join-Path $ResDir "app.asar"
    $origAsar = Join-Path $ResDir $ORIG_ASAR_NAME
    $bakAsar = Join-Path $ResDir $BACKUP_NAME
    $dstData = Join-Path $ResDir "i18n_data.json"
    $dstRunner = Join-Path $ResDir "i18n_runner.js"

    $preMeta = Read-AsarMeta -AsarPath $appAsar
    if (Test-AsarHasTopFile -FilesNode $preMeta.FilesNode -FileName $CUSTOM_BOOTSTRAP_MARKER) {
        throw "检测到第三方/自定义引导层（$CUSTOM_BOOTSTRAP_MARKER），本卸载器不会改动该引导层。"
    }

    if ($Detached -and -not $DetachedWorker) {
        Start-DetachedAction -ActionName "uninstall" -ResDir $ResDir -AssetsDir ""
        return
    }

    $wasRunning = Stop-AntigravitySafely -ResDir $ResDir -SkipPrompt:($Force -or $DetachedWorker)

    $curMeta = Read-AsarMeta -AsarPath $appAsar
    $isBoot = Test-AsarHasTopFile -FilesNode $curMeta.FilesNode -FileName $BOOTSTRAP_MARKER

    if ($isBoot) {
        $restoreSrc = if (Test-Path $origAsar) { $origAsar } elseif (Test-Path $bakAsar) { $bakAsar } else { $null }
        if (-not $restoreSrc) {
            throw "未找到官方原包 (_app.asar) 或备份 ($BACKUP_NAME)，无法自动还原，请覆盖安装 Antigravity 官方安装包。"
        }
        $srcMeta = Read-AsarMeta -AsarPath $restoreSrc
        if (Test-AsarHasTopFile -FilesNode $srcMeta.FilesNode -FileName $BOOTSTRAP_MARKER) {
            throw "备份文件异常（仍为引导层），中止还原。"
        }
        Invoke-WithRetry -Label "还原官方 app.asar" -ScriptBlock {
            Copy-Item -Path $restoreSrc -Destination $appAsar -Force
        }
        Write-Ok "已将 app.asar 还原为纯净官方原版"
    } else {
        Write-Info "当前 app.asar 已是官方原版，正在清理残留汉化文件..."
    }

    foreach ($f in @($origAsar, $bakAsar, $dstData, $dstRunner)) {
        if (Test-Path $f) {
            Remove-Item -Path $f -Force
            Write-Info "已移除：$(Split-Path $f -Leaf)"
        }
    }

    Write-Ok "卸载与官方还原完成！"
    if (-not $NoRestart) {
        Start-AntigravityApp -ResDir $ResDir
    } elseif ($wasRunning) {
        Write-Info "已指定 -NoRestart，请稍后手动启动 Antigravity。"
    }
}

try {
    if ($DetachedWorker) {
        $delay = [Math]::Max(1, $DelaySeconds)
        Write-Info "脱钩后台任务已启动，等待 $delay 秒后执行 $Action..."
        Start-Sleep -Seconds $delay
    }
    $targetRes = Find-AntigravityResources -HintDir $ResourcesDir
    switch ($Action) {
        "status"    { Show-Status -ResDir $targetRes }
        "install"   { Invoke-Install -ResDir $targetRes }
        "uninstall" { Invoke-Uninstall -ResDir $targetRes }
    }
} catch {
    Write-Err $_.Exception.Message
    exit 1
} finally {
    if ($DetachedWorker -and $CleanupDir) {
        $tempRoot = [System.IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
        try {
            $fullClean = [System.IO.Path]::GetFullPath($CleanupDir).TrimEnd('\')
            if ($fullClean.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and (Split-Path $fullClean -Leaf) -like "gemini-zh-cn-*") {
                Remove-Item -Path $fullClean -Recurse -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    }
}
