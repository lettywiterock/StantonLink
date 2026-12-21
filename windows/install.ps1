param(
    [string]$TargetDir = '',
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

# StantonLink Relay 安装器（当前用户级安装，不需要管理员权限）
# -TargetDir 用于自定义安装位置（默认 %LOCALAPPDATA%\Programs\StantonLinkRelay）；
#   指定非默认位置时不写快捷方式、不注册卸载项，便于做安装演练。
$defaultDst = Join-Path $env:LOCALAPPDATA 'Programs\StantonLinkRelay'
$isDefault = [string]::IsNullOrEmpty($TargetDir) -or ($TargetDir.TrimEnd('\') -eq $defaultDst.TrimEnd('\'))
if ($isDefault) { $dst = $defaultDst } else { $dst = $TargetDir }

$src = Join-Path $PSScriptRoot 'payload'
$exe = Join-Path $dst 'StantonLinkRelay.exe'
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\StantonLink Relay'
$desktop = [Environment]::GetFolderPath('Desktop')

if (-not (Test-Path $src)) {
    Write-Host '找不到 payload 目录，安装包可能不完整。' -ForegroundColor Red
    exit 1
}

Write-Host ('安装到：' + $dst) -ForegroundColor Cyan

# 关掉正在运行的旧实例，避免文件占用
Get-Process StantonLinkRelay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -like ($dst + '*') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 400

if (-not (Test-Path $dst)) { New-Item -ItemType Directory -Force -Path $dst | Out-Null }

# 复制（robocopy 更稳，避免深层 node_modules 路径问题）
$rc = Start-Process robocopy -ArgumentList @($src, $dst, '/MIR', '/NFL', '/NDL', '/NJH', '/NJS', '/R:2', '/W:1') -Wait -PassThru -NoNewWindow
if ($rc.ExitCode -ge 8) {
    Write-Host ('复制失败，robocopy exit=' + $rc.ExitCode) -ForegroundColor Red
    exit 1
}

# 卸载脚本随安装落盘
Copy-Item (Join-Path $PSScriptRoot 'uninstall.ps1') (Join-Path $dst 'uninstall.ps1') -Force
$unCmd = @'
@echo off
chcp 65001 >nul
taskkill /f /im StantonLinkRelay.exe >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
'@
Set-Content -Path (Join-Path $dst 'uninstall.cmd') -Value $unCmd -Encoding OEM

if ($isDefault) {
    function New-Shortcut($path, $target, $workdir, $desc) {
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($path)
        $sc.TargetPath = $target
        $sc.WorkingDirectory = $workdir
        $sc.Description = $desc
        $sc.IconLocation = $target + ',0'
        $sc.Save()
    }

    if (-not (Test-Path $startMenu)) { New-Item -ItemType Directory -Force -Path $startMenu | Out-Null }
    New-Shortcut (Join-Path $startMenu 'StantonLink Relay.lnk') $exe $dst '星际公民遥测中继'
    New-Shortcut (Join-Path $startMenu '卸载 StantonLink Relay.lnk') (Join-Path $dst 'uninstall.cmd') $dst '卸载 StantonLink Relay'
    New-Shortcut (Join-Path $desktop 'StantonLink Relay.lnk') $exe $dst '星际公民遥测中继'

    # 注册卸载项（"设置 - 应用"里可见）
    $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\StantonLinkRelay'
    if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
    Set-ItemProperty -Path $regPath -Name 'DisplayName' -Value 'StantonLink Relay'
    Set-ItemProperty -Path $regPath -Name 'DisplayVersion' -Value '1.0.0'
    Set-ItemProperty -Path $regPath -Name 'Publisher' -Value 'StantonLink'
    Set-ItemProperty -Path $regPath -Name 'InstallLocation' -Value $dst
    Set-ItemProperty -Path $regPath -Name 'DisplayIcon' -Value $exe
    Set-ItemProperty -Path $regPath -Name 'UninstallString' -Value ('cmd.exe /c "' + (Join-Path $dst 'uninstall.cmd') + '"')
    Set-ItemProperty -Path $regPath -Name 'NoModify' -Value 1 -Type DWord
    Set-ItemProperty -Path $regPath -Name 'NoRepair' -Value 1 -Type DWord
    $kb = [int]((Get-ChildItem $dst -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
    Set-ItemProperty -Path $regPath -Name 'EstimatedSize' -Value $kb -Type DWord
} else {
    Write-Host '（自定义目录：跳过快捷方式与卸载项注册）' -ForegroundColor DarkGray
}

Write-Host ''
Write-Host '安装完成。' -ForegroundColor Green
Write-Host ('  程序：' + $exe)
if ($isDefault) {
    Write-Host '  开始菜单和桌面已创建快捷方式'
    Write-Host '  第一次使用如果手机连不上，点界面上的“放行防火墙”（UAC 点“是”）'
}
Write-Host ''

if (-not $Quiet) {
    $ans = Read-Host '现在启动吗？(Y/n)'
    if ($ans -ne 'n' -and $ans -ne 'N') {
        Start-Process $exe
    }
}
