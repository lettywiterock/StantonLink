$ErrorActionPreference = 'Continue'
$env:DEVECO_SDK_HOME = 'F:\DevEco\DevEco Studio\sdk'
$env:HVIGOR_USER_HOME = 'F:\DevEco\userdata\hvigor'
$env:PATH = 'F:\DevEco\DevEco Studio\tools\node;F:\DevEco\DevEco Studio\tools\ohpm\bin;' + $env:PATH
Set-Location 'F:\DevEco\projects\StantonLink'
& 'F:\DevEco\DevEco Studio\tools\hvigor\bin\hvigorw.bat' assembleHap --no-daemon 2>&1 | Tee-Object -FilePath 'F:\DevEco\projects\StantonLink\build.log'
Write-Output ("EXITCODE=" + $LASTEXITCODE)
