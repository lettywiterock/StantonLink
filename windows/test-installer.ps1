$ErrorActionPreference = 'Continue'

# 安装演练：把安装包摊到临时目录，用自定义落点安装，再从安装位置启动验证。
$root = 'F:\DevEco\projects\StantonLink'
$win = Join-Path $root 'windows'
$dist = Join-Path $root 'dist'
$setupTest = Join-Path $dist '_setuptest'
$installTest = Join-Path $dist '_installtest'

function ProbePort([int]$port) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $ar = $c.BeginConnect('127.0.0.1', $port, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne(400) -and $c.Connected
        $c.Close()
        return $ok
    } catch { return $false }
}

Get-Process StantonLinkRelay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*relay.js*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

foreach ($d in @($setupTest, $installTest)) {
    if (Test-Path $d) { Remove-Item $d -Recurse -Force }
}
New-Item -ItemType Directory -Force -Path $setupTest | Out-Null

Copy-Item (Join-Path $win 'install.cmd') $setupTest
Copy-Item (Join-Path $win 'install.ps1') $setupTest
Copy-Item (Join-Path $win 'uninstall.ps1') $setupTest
Copy-Item (Join-Path $dist 'staging\StantonLinkRelay') (Join-Path $setupTest 'payload') -Recurse

Write-Output '--- 执行安装（自定义落点，静默）---'
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $setupTest 'install.ps1') -TargetDir $installTest -Quiet
Write-Output ('INSTALL_EXIT=' + $LASTEXITCODE)

$exe = Join-Path $installTest 'StantonLinkRelay.exe'
$node = Join-Path $installTest 'relaypayload\node.exe'
$ws = Join-Path $installTest 'relaypayload\node_modules\ws\index.js'
$un = Join-Path $installTest 'uninstall.cmd'
Write-Output ('HAS_EXE=' + (Test-Path $exe))
Write-Output ('HAS_NODE=' + (Test-Path $node))
Write-Output ('HAS_WS_DEP=' + (Test-Path $ws))
Write-Output ('HAS_UNINSTALLER=' + (Test-Path $un))
Write-Output ('TOTAL_MB=' + [math]::Round(((Get-ChildItem $installTest -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB, 1))

Write-Output '--- 从安装位置启动 ---'
$p = Start-Process $exe -PassThru
$up = $false
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 500
    if (ProbePort 8765) { $up = $true; break }
}
Write-Output ('INSTALLED_RUN_LISTENING=' + $up)

Push-Location (Join-Path $root 'pc-relay')
& 'F:\DevEco\DevEco Studio\tools\node\node.exe' 'test-client.js' 'ws://127.0.0.1:8765/link'
Write-Output ('CLIENT_EXIT=' + $LASTEXITCODE)
Pop-Location

Get-Process StantonLinkRelay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*relay.js*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 600

foreach ($d in @($setupTest, $installTest)) {
    if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
}
Write-Output ('CLEANED=' + (-not (Test-Path $installTest)))
Write-Output ('PORT_FREE=' + (-not (ProbePort 8765)))
