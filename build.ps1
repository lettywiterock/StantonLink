param(
    # assembleApp = 打出 AGC 提审用的 .app（App Pack，内含多个 hap）
    # assembleHap = 只打单模块 .hap（本地装机调试用）
    [string]$Task = 'assembleApp',
    [string]$BuildMode = 'release'
)

$ErrorActionPreference = 'Continue'
$env:DEVECO_SDK_HOME = 'F:\DevEco\DevEco Studio\sdk'
$env:HVIGOR_USER_HOME = 'F:\DevEco\userdata\hvigor'
$env:PATH = 'F:\DevEco\DevEco Studio\tools\node;F:\DevEco\DevEco Studio\tools\ohpm\bin;' + $env:PATH
Set-Location 'F:\DevEco\projects\StantonLink'

$log = "F:\DevEco\projects\StantonLink\build.log"
Write-Output "TASK=$Task  PRODUCT=default  MODE=$BuildMode"

& 'F:\DevEco\DevEco Studio\tools\hvigor\bin\hvigorw.bat' $Task --mode project -p product=default -p buildMode=$BuildMode --no-daemon 2>&1 |
    Tee-Object -FilePath $log
Write-Output ("EXITCODE=" + $LASTEXITCODE)

# 汇总产物
Write-Output ''
Write-Output '=== 产物 ==='
$paths = @(
    'F:\DevEco\projects\StantonLink\build\outputs\default',
    'F:\DevEco\projects\StantonLink\entry\build\default\outputs\default'
)
foreach ($p in $paths) {
    if (Test-Path $p) {
        Get-ChildItem $p -File -Include *.app,*.hap -ErrorAction SilentlyContinue | ForEach-Object {
            "  {0,10:N0} B  {1}  {2}" -f $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $_.Name
        }
    }
}
