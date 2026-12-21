# Build a release .app and verify whether AppGallery will accept it.
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-release-app.ps1
$ErrorActionPreference = 'Stop'
$root = 'F:\DevEco\projects\StantonLink'
Set-Location $root
$env:DEVECO_SDK_HOME = 'F:\DevEco\DevEco Studio\sdk'
$env:HVIGOR_USER_HOME = 'F:\DevEco\userdata\hvigor'
$env:PATH = 'F:\DevEco\DevEco Studio\tools\node;F:\DevEco\DevEco Studio\tools\ohpm\bin;' + $env:PATH
$JAVA = 'F:\DevEco\DevEco Studio\jbr\bin\java.exe'
$TOOL = 'F:\DevEco\DevEco Studio\sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar'

function Get-ProfileField($raw, $key) {
  $m = [regex]::Match($raw, '"' + $key + '"\s*:\s*"([^"]*)"')
  if ($m.Success) { return $m.Groups[1].Value } else { return '(none)' }
}

Write-Host ''
Write-Host '--- 1/4 signing source check ---'
$bp = Get-Content "$root\build-profile.json5" -Raw
$autoSign = Test-Path "$root\.sign\sign-config.json5"
if ($bp -match '"signingConfigs"\s*:\s*\[\s*\]') {
  Write-Host '[WARN] build-profile.json5 -> signingConfigs is empty.' -ForegroundColor Yellow
  if ($autoSign) {
    Write-Host '[WARN] .sign\sign-config.json5 exists -> hvigor will use the DevEco auto signature (debug).' -ForegroundColor Yellow
  }
} elseif ($autoSign) {
  Write-Host '[WARN] .sign\sign-config.json5 still exists and may override build-profile.json5.' -ForegroundColor Yellow
  Write-Host '[WARN] Rename it to .sign\sign-config.json5.bak before building with a release config.' -ForegroundColor Yellow
} else {
  Write-Host '[OK] signing config comes from build-profile.json5 only.'
}

Write-Host ''
Write-Host '--- 2/4 build release .app ---'
& 'F:\DevEco\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleApp --mode project -p product=default -p buildMode=release --no-daemon
if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] build failed' -ForegroundColor Red; exit 1 }

Write-Host ''
Write-Host '--- 3/4 verify signature and read profile ---'
$app = Get-ChildItem "$root\build\outputs\default\*-signed.app" -ErrorAction SilentlyContinue |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $app) { Write-Host '[FAIL] signed .app not found' -ForegroundColor Red; exit 1 }
Write-Host ("[OK] " + $app.FullName)
Write-Host ("     " + $app.Length + " bytes, " + $app.LastWriteTime)

$tmp = Join-Path $env:TEMP ('slsig_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
# hap-sign-tool writes normal logs to stderr, so do not let ErrorActionPreference abort here.
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $JAVA -jar $TOOL verify-app -inFile $app.FullName -outCertChain "$tmp\chain.cer" -outProfile "$tmp\profile.p7b" 2>&1 |
  Out-String | Select-String 'verify-app success|VERIFY_SUCCESS|error|fail' |
  ForEach-Object { Write-Host ('     ' + $_.Line.Trim()) }
$ErrorActionPreference = $prevEap
if (-not (Test-Path "$tmp\profile.p7b")) {
  Write-Host '[FAIL] verify-app did not produce a profile - the package signature is broken.' -ForegroundColor Red
  Remove-Item $tmp -Recurse -Force
  exit 1
}
$prof = [IO.File]::ReadAllText("$tmp\profile.p7b")
$type = Get-ProfileField $prof 'type'
foreach ($k in @('type', 'bundle-name', 'developer-id', 'issuer')) {
  Write-Host ('     ' + $k + ' = ' + (Get-ProfileField $prof $k))
}

Write-Host ''
Write-Host '--- 4/4 package facts ---'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead($app.FullName)
$e = $z.Entries | Where-Object { $_.FullName -like '*.hap' } | Select-Object -First 1
$ms = New-Object System.IO.MemoryStream
$s = $e.Open(); $s.CopyTo($ms); $s.Close(); $z.Dispose(); $ms.Position = 0
$hz = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Read)
$me = $hz.Entries | Where-Object { $_.FullName -eq 'module.json' }
$sr = New-Object System.IO.StreamReader($me.Open())
$j = $sr.ReadToEnd() | ConvertFrom-Json
$sr.Close(); $hz.Dispose()
Write-Host ('     versionCode = ' + $j.app.versionCode + '   versionName = ' + $j.app.versionName)
Write-Host ('     permissions = ' + (($j.module.requestPermissions | ForEach-Object { $_.name }) -join ', '))
Remove-Item $tmp -Recurse -Force

Write-Host ''
if ($type -eq 'release') {
  Write-Host '[OK] profile type = release. This .app can be uploaded to AppGallery.' -ForegroundColor Green
  exit 0
} else {
  Write-Host ('[FAIL] profile type = ' + $type + ' -> AppGallery will reject this package.') -ForegroundColor Red
  Write-Host '[FAIL] You need a RELEASE certificate + RELEASE provisioning profile from AGC.' -ForegroundColor Red
  exit 2
}
