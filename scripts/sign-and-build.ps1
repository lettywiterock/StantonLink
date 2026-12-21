# Configure the release signing material, build the .app, then restore build-profile.json5.
# The keystore password is read as a masked prompt and is written to build-profile.json5
# only for the duration of the build; it is restored right after, so it never stays on disk.
#
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\sign-and-build.ps1
$ErrorActionPreference = 'Stop'
$root = 'F:\DevEco\projects\StantonLink'
$keys = 'F:\DevEco\keys'
Set-Location $root

$P12 = Join-Path $keys 'stantonlink-release.p12'
$CER = Join-Path $keys 'stantonlink-release.cer'
$P7B = Join-Path $keys 'stantonlink-release.p7b'
$ALIAS = 'stantonlink-release'
$PROFILE_JSON = Join-Path $root 'build-profile.json5'

Write-Host ''
Write-Host '=== release signing + build ===' -ForegroundColor Cyan

foreach ($f in @($P12, $CER, $P7B)) {
  if (-not (Test-Path $f)) { Write-Host ("[STOP] missing file: " + $f) -ForegroundColor Red; exit 1 }
}
Write-Host '[OK] p12 / cer / p7b all present.'

Write-Host ''
Write-Host 'Keystore password (the one you set when generating the p12):'
$sec = Read-Host -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$pw = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
if (-not $pw) { Write-Host '[STOP] empty password.' -ForegroundColor Red; exit 1 }

# --- backup the original build-profile.json5 so it can be restored verbatim ---
$orig = [IO.File]::ReadAllText($PROFILE_JSON)
$backupPath = Join-Path $env:TEMP ('build-profile.' + [guid]::NewGuid().ToString('N') + '.json5')
[IO.File]::WriteAllText($backupPath, $orig, (New-Object System.Text.UTF8Encoding($false)))

# Build the signing block with ConvertTo-Json so paths and the password are escaped correctly.
$material = [ordered]@{
  certpath      = $CER
  storePassword = $pw
  keyAlias      = $ALIAS
  keyPassword   = $pw
  profile       = $P7B
  signAlg       = 'SHA256withECDSA'
  storeFile     = $P12
}
$cfg = [ordered]@{
  name     = 'default'
  type     = 'HarmonyOS'
  material = $material
}
$signingJson = ConvertTo-Json -InputObject @($cfg) -Depth 8 -Compress
$block = '"signingConfigs": ' + $signingJson

if ($orig -notmatch '"signingConfigs"\s*:\s*\[\s*\]') {
  Write-Host '[STOP] build-profile.json5 does not contain an empty "signingConfigs": [],' -ForegroundColor Red
  Write-Host '[STOP] please restore it to that state first (git checkout build-profile.json5).' -ForegroundColor Red
  exit 1
}
$replacer = [System.Text.RegularExpressions.MatchEvaluator] { param($m) $block }
$patched = [regex]::Replace($orig, '"signingConfigs"\s*:\s*\[\s*\]', $replacer,
  [System.Text.RegularExpressions.RegexOptions]::None, [TimeSpan]::FromSeconds(10))
if ($patched -eq $orig) {
  Write-Host '[STOP] could not patch signingConfigs.' -ForegroundColor Red
  exit 1
}
[IO.File]::WriteAllText($PROFILE_JSON, $patched, (New-Object System.Text.UTF8Encoding($false)))
Write-Host '[OK] signing config written (temporary).'

# --- disable the DevEco auto signature, otherwise it overrides the config above ---
$autoSign = Join-Path $root '.sign\sign-config.json5'
if (Test-Path $autoSign) {
  Move-Item $autoSign ($autoSign + '.bak') -Force
  Write-Host '[OK] .sign\sign-config.json5 -> .bak (auto signature disabled)'
}

$exit = 1
try {
  $env:DEVECO_SDK_HOME = 'F:\DevEco\DevEco Studio\sdk'
  $env:HVIGOR_USER_HOME = 'F:\DevEco\userdata\hvigor'
  $env:PATH = 'F:\DevEco\DevEco Studio\tools\node;F:\DevEco\DevEco Studio\tools\ohpm\bin;' + $env:PATH

  Write-Host ''
  Write-Host '--- building (release) ---'
  & 'F:\DevEco\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleApp --mode project -p product=default -p buildMode=release --no-daemon
  $exit = $LASTEXITCODE
} finally {
  # always restore, even if the build failed
  [IO.File]::WriteAllText($PROFILE_JSON, $orig, (New-Object System.Text.UTF8Encoding($false)))
  Remove-Item $backupPath -Force -ErrorAction SilentlyContinue
  $pw = $null
  Write-Host ''
  Write-Host '[OK] build-profile.json5 restored (no password left on disk).'
}

if ($exit -ne 0) { Write-Host '[FAIL] build failed, see the log above.' -ForegroundColor Red; exit $exit }

$app = Get-ChildItem "$root\build\outputs\default\*-signed.app" -ErrorAction SilentlyContinue |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($app) {
  Write-Host ''
  Write-Host ('[OK] artifact: ' + $app.FullName) -ForegroundColor Green
  Write-Host ('     ' + $app.Length + ' bytes, ' + $app.LastWriteTime)

  # verify the signed package really carries a release profile
  $JAVA = 'F:\DevEco\DevEco Studio\jbr\bin\java.exe'
  $TOOL = 'F:\DevEco\DevEco Studio\sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar'
  $tmp = Join-Path $env:TEMP ('slsig_' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp -Force | Out-Null
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  & $JAVA -jar $TOOL verify-app -inFile $app.FullName -outCertChain "$tmp\chain.cer" -outProfile "$tmp\profile.p7b" 2>&1 | Out-Null
  $ErrorActionPreference = $prevEap
  if (Test-Path "$tmp\profile.p7b") {
    $prof = [IO.File]::ReadAllText("$tmp\profile.p7b")
    $mt = [regex]::Match($prof, '"type"\s*:\s*"([^"]*)"')
    $ptype = if ($mt.Success) { $mt.Groups[1].Value } else { '(unknown)' }
    Write-Host ('     profile type = ' + $ptype)
    if ($ptype -eq 'release') {
      Write-Host '[OK] release profile confirmed, this .app can be uploaded to AppGallery.' -ForegroundColor Green
    } else {
      Write-Host '[FAIL] profile type is not release - do not upload.' -ForegroundColor Red
      Remove-Item $tmp -Recurse -Force
      exit 2
    }
  } else {
    Write-Host '[WARN] could not extract the profile from the package.' -ForegroundColor Yellow
  }
  Remove-Item $tmp -Recurse -Force
} else {
  Write-Host '[WARN] build succeeded but no signed .app was produced.' -ForegroundColor Yellow
}
