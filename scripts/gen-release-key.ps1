# Generate a RELEASE key pair (.p12) and a CSR for AppGallery.
# The keystore password is read as a masked prompt, so it never lands in the PowerShell history.
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\gen-release-key.ps1
$ErrorActionPreference = 'Stop'
$JAVA = 'F:\DevEco\DevEco Studio\jbr\bin\java.exe'
$TOOL = 'F:\DevEco\DevEco Studio\sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar'
$outDir = 'F:\DevEco\keys'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

Write-Host ''
Write-Host '=== AppGallery release key generator ===' -ForegroundColor Cyan
Write-Host "Output folder: $outDir"
Write-Host ''

$alias = 'stantonlink-release'
$p12 = Join-Path $outDir 'stantonlink-release.p12'
$csr = Join-Path $outDir 'stantonlink-release.csr'
if ((Test-Path $p12) -or (Test-Path $csr)) {
  Write-Host '[STOP] Files already exist. Delete them first if you really want to regenerate.' -ForegroundColor Red
  Write-Host "       $p12"
  Write-Host "       $csr"
  exit 1
}

Write-Host 'Key alias (keep the default unless you have a reason): ' -NoNewline
$inAlias = Read-Host
if ($inAlias.Trim()) { $alias = $inAlias.Trim() }

Write-Host 'Developer name for the certificate (e.g. SanZhang, or ZhangSan Studio): ' -NoNewline
$subject = Read-Host
if (-not $subject.Trim()) { Write-Host '[STOP] Developer name is required.' -ForegroundColor Red; exit 1 }
$subject = $subject.Trim()

Write-Host 'Keystore password (min 8 chars, letters + digits recommended):'
$sec = Read-Host -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$pw = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
if ($pw.Length -lt 8) { Write-Host '[STOP] Password must be at least 8 characters.' -ForegroundColor Red; exit 1 }

Write-Host ''
Write-Host '--- generate key pair (ECC NIST-P-256) ---'
& $JAVA -jar $TOOL generate-keypair -keyAlias $alias -keyPwd $pw -keyAlg ECC -keySize NIST-P-256 -keystoreFile $p12 -keystorePwd $pw
if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] generate-keypair failed' -ForegroundColor Red; exit 1 }

$dn = "C=CN,O=$subject,OU=$subject,CN=$subject"
Write-Host '--- generate CSR ---'
Write-Host "     subject: $dn"
& $JAVA -jar $TOOL generate-csr -keyAlias $alias -keyPwd $pw -keystoreFile $p12 -keystorePwd $pw -subject $dn -signAlg SHA256withECDSA -outFile $csr
if ($LASTEXITCODE -ne 0) { Write-Host '[FAIL] generate-csr failed' -ForegroundColor Red; exit 1 }

$pw = $null

Write-Host ''
Write-Host '[OK] Done.' -ForegroundColor Green
Write-Host "     keystore : $p12"
Write-Host "     csr      : $csr"
Write-Host "     keyAlias : $alias"
Write-Host ''
Write-Host 'Next steps (AppGallery Connect):'
Write-Host '  1. Certificates -> New certificate -> type: RELEASE -> upload the .csr -> download the .cer'
Write-Host '  2. Profiles -> New profile -> type: RELEASE -> bind that certificate + app com.stantonlink.telemetry -> download the .p7b'
Write-Host '  3. Put .p12 / .cer / .p7b in a safe place. Back them up: you cannot re-download the .p12 once lost.'
