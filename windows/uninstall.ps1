$ErrorActionPreference = 'Continue'

# StantonLink Relay 卸载器
# 说明：本脚本运行时通常位于安装目录内，而它自己要删除该目录。
# 因此先把自己复制到 %TEMP% 再从那里执行，避免"正在执行的文件被占用"。

$here = $PSScriptRoot
$dst = Join-Path $env:LOCALAPPDATA 'Programs\StantonLinkRelay'

if ($here -like ($dst + '*')) {
    $tmp = Join-Path $env:TEMP ('stantonlink-uninstall-' + [guid]::NewGuid().ToString('N') + '.ps1')
    Copy-Item $PSCommandPath $tmp -Force
    $p = Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tmp) -Wait -PassThru
    exit $p.ExitCode
}

Write-Host '正在卸载 StantonLink Relay ...' -ForegroundColor Cyan

Get-Process StantonLinkRelay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -like ($dst + '*') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 400

# 快捷方式
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\StantonLink Relay'
if (Test-Path $startMenu) { Remove-Item $startMenu -Recurse -Force -ErrorAction SilentlyContinue }
$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'StantonLink Relay.lnk'
if (Test-Path $desktopLnk) { Remove-Item $desktopLnk -Force -ErrorAction SilentlyContinue }

# 开机自启
Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'StantonLinkRelay' -ErrorAction SilentlyContinue

# 卸载项
$regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\StantonLinkRelay'
if (Test-Path $regPath) { Remove-Item $regPath -Recurse -Force -ErrorAction SilentlyContinue }

# 防火墙规则（存在才删）
Start-Process cmd -ArgumentList '/c netsh advfirewall firewall delete rule name="StantonLink Relay" >nul 2>&1' -WindowStyle Hidden -Wait

# 目录：交给独立进程延迟删除，避免占用
if (Test-Path $dst) {
    Start-Process cmd -ArgumentList ('/c ping -n 3 127.0.0.1 >nul & rd /s /q "' + $dst + '"') -WindowStyle Hidden
    Write-Host '安装目录将在数秒内删除。' -ForegroundColor Yellow
}

Write-Host '卸载完成。' -ForegroundColor Green
Start-Sleep -Seconds 2
