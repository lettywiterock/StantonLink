# StantonLink pre-commit privacy scan
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/precommit-scan.ps1
# Exit 0 = clean, exit 1 = blocked, exit 2 = not a git repo.
# See docs/COMMIT-SAFETY.md for the rules this script enforces.

$ErrorActionPreference = 'Stop'

$repo = (git rev-parse --show-toplevel 2>$null)
if (-not $repo) { Write-Host '[ERROR] not a git repository'; exit 2 }
Set-Location $repo

$staged = @(git diff --cached --name-only --diff-filter=ACMR)
if ($staged.Count -eq 0) { Write-Host '[OK] nothing staged'; exit 0 }

# Files whose content is intentionally about secrets / example values, or third-party proto.
$skipPath = @('docs/COMMIT-SAFETY.md', 'scripts/precommit-scan.ps1')
# Example / protocol-fixed addresses that are safe to publish.
$allowIp = @('127.0.0.1', '0.0.0.0', '255.255.255.255', '192.168.42.129', '192.168.1.100', '192.168.2.10')
# Namespace-style imports are not email addresses.
$allowEmailPrefix = @('@kit.', '@ohos.', '@hms.', '@system.', '@app.', '@ohos.app')

$textExt = @('.ets', '.ts', '.js', '.mjs', '.cjs', '.json', '.json5', '.md', '.txt', '.ps1', '.py',
             '.cs', '.proto', '.html', '.htm', '.css', '.scss', '.yml', '.yaml', '.xml',
             '.sh', '.bat', '.cmd', '.gradle', '.properties', '.conf', '.gitignore')

$blockedNameRegex = '\.(p12|p13|csr|cer|crt|pem|key|jks|keystore|bks|p7b|pfx|log|pid)$' +
                    '|(^|/)config\.json$|(^|/)local\.properties$|(^|/)\.npmrc$|(^|/)\.env'

$rules = @(
    @{ Name = 'PRIVATE_KEY'; Regex = '-----BEGIN [A-Z ]*PRIVATE KEY-----' },
    @{ Name = 'TOKEN';       Regex = 'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}' },
    @{ Name = 'SECRET_VALUE'; Regex = '(?i)(passphrase|password|passwd|pwd|secret|api[_-]?key|apikey|access[_-]?token|auth[_-]?token)\s*[:=]\s*["''][^"'']{4,}["'']' },
    # 本机发布签名的 material（p12/p7b/cer 路径与口令）：仓库是 Public，这类东西只留在本机
    @{ Name = 'SIGNING_MATERIAL'; Regex = '(?i)"(certpath|storeFile|storePassword|keyPassword)"\s*:\s*"[^"]{2,}"' },
    @{ Name = 'IP_ADDRESS';  Regex = '(?<![\d.])(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})(?![\d.])' },
    @{ Name = 'EMAIL';       Regex = '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' },
    @{ Name = 'PHONE_CN';    Regex = '(?<!\d)1[3-9]\d{9}(?!\d)' }
)

$issues = New-Object System.Collections.ArrayList

function Add-Issue($file, $line, $kind, $value) {
    $masked = [string]$value
    if ($masked.Length -gt 6) { $masked = $masked.Substring(0, 3) + '***' + $masked.Substring($masked.Length - 2) }
    [void]$issues.Add([pscustomobject]@{ File = $file; Line = $line; Kind = $kind; Value = $masked })
}

foreach ($f in $staged) {
    if ($f -match $blockedNameRegex) { Add-Issue $f 0 'BLOCKED_FILENAME' (Split-Path $f -Leaf) }
    if ($f -match '(^|/)(node_modules|build|dist|\.hvigor)/') { Add-Issue $f 0 'BLOCKED_DIR' $f }

    $ext = [System.IO.Path]::GetExtension($f).ToLower()
    if (($textExt -notcontains $ext) -and ($f -notmatch '\.gitignore$')) { continue }
    if ($skipPath -contains $f) { continue }

    $raw = @(git show ":$f" 2>$null)
    if ($raw.Count -eq 0) { continue }
    $lines = ($raw -join "`n") -split "`n"
    $isProto = $f.ToLower().EndsWith('.proto')

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $ln = $lines[$i]
        if ($ln.Length -gt 2000) { $ln = $ln.Substring(0, 2000) }

        foreach ($r in $rules) {
            if ($isProto -and ($r.Name -eq 'IP_ADDRESS' -or $r.Name -eq 'EMAIL' -or $r.Name -eq 'PHONE_CN')) { continue }
            $m = [regex]::Matches($ln, $r.Regex)
            if ($m.Count -eq 0) { continue }
            foreach ($hit in $m) {
                $v = $hit.Value
                if ($r.Name -eq 'IP_ADDRESS' -and ($allowIp -contains $v)) { continue }
                if ($r.Name -eq 'EMAIL') {
                    $ok = $false
                    foreach ($p in $allowEmailPrefix) { if ($v.StartsWith($p)) { $ok = $true; break } }
                    if ($ok) { continue }
                }
                Add-Issue $f ($i + 1) $r.Name $v
            }
        }
    }
}

if ($issues.Count -eq 0) {
    Write-Host ("[OK] privacy scan passed, {0} staged file(s) checked" -f $staged.Count)
    exit 0
}

Write-Host ("[FAIL] privacy scan blocked the commit: {0} issue(s)" -f $issues.Count)
Write-Host '       fix them, re-stage, and run this script again (see docs/COMMIT-SAFETY.md)'
Write-Host ''
foreach ($i in $issues) {
    Write-Host ("  {0}:{1}  {2}  {3}" -f $i.File, $i.Line, $i.Kind, $i.Value)
}
Write-Host ''
Write-Host 'Hint: use example values (192.168.1.100) and empty placeholders in templates.'
exit 1
