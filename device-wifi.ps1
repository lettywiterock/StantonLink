param(
  [Parameter(Mandatory = $true)][string]$Target,   # 手机上「无线调试」显示的 IP:端口
  [string]$Hap = '',                                # 可选：签好名的 hap 路径
  [switch]$Launch                                   # 可选：装完直接拉起 App
)

$ErrorActionPreference = 'Continue'
$hdc = 'F:\DevEco\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
$bundle = 'com.stantonlink.telemetry'
$ability = 'EntryAbility'

if (-not (Test-Path $hdc)) {
  Write-Host "找不到 hdc：$hdc" -ForegroundColor Red
  exit 1
}

Write-Host "== 1. 连接 $Target ==" -ForegroundColor Cyan
& $hdc tconn $Target
Start-Sleep -Seconds 2

Write-Host "`n== 2. 设备列表 ==" -ForegroundColor Cyan
& $hdc list targets -v

$targets = & $hdc list targets
$online = $targets | Where-Object { $_ -match [regex]::Escape($Target) }
if (-not $online) {
  Write-Host "`n没连上。常见原因：" -ForegroundColor Yellow
  Write-Host "  · 端口填错（必须是手机上「无线调试」页面显示的端口，不是 5555）"
  Write-Host "  · 手机「无线调试」没打开，或曾关闭过（端口每次会变）"
  Write-Host "  · 路由器开了访客网络 / AP 隔离，设备之间互访被挡"
  exit 2
}

Write-Host "`n== 3. 设备信息 ==" -ForegroundColor Cyan
"型号      : " + ((& $hdc shell param get const.product.model) -join '').Trim()
"系统版本  : " + ((& $hdc shell param get const.product.software.version) -join '').Trim()
"API 版本  : " + ((& $hdc shell param get const.ohos.apiversion) -join '').Trim()
"设备名    : " + ((& $hdc shell param get const.product.name) -join '').Trim()

if ($Hap -ne '') {
  if (-not (Test-Path $Hap)) {
    Write-Host "`nHAP 不存在：$Hap" -ForegroundColor Red
    exit 3
  }
  Write-Host "`n== 4. 安装 $Hap ==" -ForegroundColor Cyan
  & $hdc install -r $Hap
  if ($Launch) {
    Write-Host "`n== 5. 拉起 $bundle ==" -ForegroundColor Cyan
    & $hdc shell aa start -a $ability -b $bundle
    Write-Host "`n日志（Ctrl+C 结束）：" -ForegroundColor Cyan
    & $hdc hilog | Select-String -Pattern 'SL-' 
  }
}

Write-Host "`n完成。切回 DevEco Studio，设备下拉列表里应该已经能看到这台机器。" -ForegroundColor Green
