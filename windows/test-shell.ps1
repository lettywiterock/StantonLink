$ErrorActionPreference = 'Continue'
$exe = 'F:\DevEco\projects\StantonLink\dist\staging\StantonLinkRelay\StantonLinkRelay.exe'
$node = 'F:\DevEco\devtools-not-exist'
$nodeExe = 'F:\DevEco\DevEco Studio\tools\node\node.exe'
$client = 'F:\DevEco\projects\StantonLink\pc-relay\test-client.js'
$clientDir = 'F:\DevEco\projects\StantonLink\pc-relay'

function ProbePort([int]$port) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $ar = $c.BeginConnect('127.0.0.1', $port, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne(400) -and $c.Connected
        $c.Close()
        return $ok
    } catch { return $false }
}

# 清理旧实例
Get-Process StantonLinkRelay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*relay.js*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 500

if (ProbePort 8765) {
    Write-Output 'PRECHECK_FAIL: 8765 已被占用'
    exit 1
}

Write-Output ('launch ' + $exe)
$p = Start-Process $exe -PassThru
$up = $false
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 500
    if (ProbePort 8765) { $up = $true; break }
}
Write-Output ('PORT_LISTENING=' + $up)
Write-Output ('child node 进程数=' + @(Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*relay.js*' }).Count)

if ($up) {
    Push-Location $clientDir
    & $nodeExe $client "ws://127.0.0.1:8765/link"
    $code = $LASTEXITCODE
    Pop-Location
    Write-Output ('CLIENT_EXIT=' + $code)
} else {
    Write-Output 'CLIENT_EXIT=skipped'
}

# 收尾
Get-Process StantonLinkRelay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*relay.js*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 500
Write-Output ('CLEANUP_PORT_FREE=' + (-not (ProbePort 8765)))
