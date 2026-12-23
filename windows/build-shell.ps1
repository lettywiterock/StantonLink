$ErrorActionPreference = 'Stop'
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$dir = 'F:\DevEco\projects\StantonLink\windows'
# 三个源文件一起编：外壳本体、二维码编码器、扫码弹窗
$src = @(
    (Join-Path $dir 'RelayShell.cs'),
    (Join-Path $dir 'QrCode.cs'),
    (Join-Path $dir 'QrForm.cs')
)
$out = Join-Path $dir 'StantonLinkRelay.exe'

if (Test-Path $out) { Remove-Item $out -Force }

$args = @(
    '/nologo',
    '/codepage:65001',
    '/target:winexe',
    '/optimize+',
    ('/out:' + $out),
    '/win32icon:F:\DevEco\projects\StantonLink\windows\app.ico',
    '/r:System.dll',
    '/r:System.Core.dll',
    '/r:System.Drawing.dll',
    '/r:System.Windows.Forms.dll'
) + $src

$p = Start-Process -FilePath $csc -ArgumentList $args -NoNewWindow -Wait -PassThru
if ($p.ExitCode -ne 0) {
    throw ('csc 编译失败，exit=' + $p.ExitCode)
}
if (-not (Test-Path $out)) {
    throw '编译未产出 exe'
}
$size = [math]::Round((Get-Item $out).Length / 1KB, 1)
Write-Output ('OK exe=' + $out + ' size=' + $size + 'KB')
