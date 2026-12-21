$ErrorActionPreference = 'Stop'

# 打包脚本：生成 portable zip 与 setup zip
$root = 'F:\DevEco\projects\StantonLink'
$win = Join-Path $root 'windows'
$relay = Join-Path $root 'pc-relay'
$dist = Join-Path $root 'dist'
$stage = Join-Path $dist 'staging'
$app = Join-Path $stage 'StantonLinkRelay'
$setupStage = Join-Path $dist 'setup-staging'
$ver = '1.0.0'

# 1) 先编译外壳
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $win 'build-shell.ps1')
if ($LASTEXITCODE -ne 0) { throw '外壳编译失败' }

# 2) 清空暂存
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
if (Test-Path $setupStage) { Remove-Item $setupStage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $app | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $app 'relaypayload') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $app 'relaypayload\proto') | Out-Null

# 3) 外壳
Copy-Item (Join-Path $win 'StantonLinkRelay.exe') $app

# 4) 中继运行时（自带 node，目标机无需装任何东西）
$node = 'F:\DevEco\DevEco Studio\tools\node\node.exe'
Copy-Item $node (Join-Path $app 'relaypayload\node.exe')
Copy-Item (Join-Path $relay 'relay.js') (Join-Path $app 'relaypayload')
Copy-Item (Join-Path $relay 'config.json') (Join-Path $app 'relaypayload')
Copy-Item (Join-Path $relay 'test-client.js') (Join-Path $app 'relaypayload')
Copy-Item (Join-Path $relay 'package.json') (Join-Path $app 'relaypayload')
Copy-Item (Join-Path $relay 'node_modules') (Join-Path $app 'relaypayload\node_modules') -Recurse

# 5) proto 占位说明
$protoNote = @'
把官方 telemetry.proto 放进这个目录，LIVE 模式才能连真实游戏。

获取方式（任选其一）：
  1. RSI 官方 SDK 下载页 -> Star Citizen SDK 5.0.0 -> Downloads -> proto 文件
  2. 用 sc_make_proto 工具从游戏 exe 中提取
  3. 社区仓库 sc-stardeck-plugin 里也有 proto

没有 proto 时，外壳里选 MOCK 模式照样能跑通手机端所有界面。
'@
Set-Content -Path (Join-Path $app 'relaypayload\proto\README.txt') -Value $protoNote -Encoding UTF8

# 6) 便携版说明
$readme = @'
StantonLink Relay 1.0.0（便携版）
==================================

双击 StantonLinkRelay.exe 即可，无需安装、无需装 Node.js。

界面上的四件事：
  1. 数据源：MOCK 是模拟遥测（没有游戏也能验证手机端）；LIVE 连真实游戏（需要 proto）
  2. 手机端填这个地址：把它复制到手机 App 的「设置」里，IP 和端口要一致
  3. 放行防火墙：第一次用如果手机连不上，点一下（会弹 UAC，点"是"）
  4. 随 Windows 启动：勾选后开机自动在托盘里跑，最小化不占屏幕

手机和电脑必须在同一个局域网（同一个路由器 / 同一个 WiFi）。
注意：部分路由器的"访客网络"或"AP 隔离"会挡住设备互访，遇到连不上先关掉它。

中继原理：
  游戏在本机 127.0.0.1:2942 提供 gRPC 遥测，只有本机能访问。
  本中继主动连上它，再把数据以 WebSocket 发布到局域网 0.0.0.0:8765/link。
  手机是"连进来"的一方，不是被转发的一方。

目录说明：
  relaypayload\  中继本体（node.exe + relay.js + 依赖），单独替换此目录即可升级逻辑
  shell.ini      外壳的界面设置（模式/端口/自启），删掉会恢复默认
'@
Set-Content -Path (Join-Path $app 'README.txt') -Value $readme -Encoding UTF8

# 7) 便携版 zip
$portableZip = Join-Path $dist ('StantonLink-Relay-' + $ver + '-portable.zip')
if (Test-Path $portableZip) { Remove-Item $portableZip -Force }
Compress-Archive -Path $app -DestinationPath $portableZip -CompressionLevel Optimal
Write-Output ('portable: ' + $portableZip + ' ' + [math]::Round((Get-Item $portableZip).Length / 1MB, 1) + 'MB')

# 8) 安装包暂存（安装器 + 负载）
New-Item -ItemType Directory -Force -Path $setupStage | Out-Null
Copy-Item (Join-Path $win 'install.cmd') $setupStage
Copy-Item (Join-Path $win 'install.ps1') $setupStage
Copy-Item (Join-Path $win 'uninstall.ps1') $setupStage
Copy-Item $app (Join-Path $setupStage 'payload') -Recurse

$installNote = @'
StantonLink Relay 1.0.0 安装包
================================

安装：双击 install.cmd
  · 装到 %LOCALAPPDATA%\Programs\StantonLinkRelay（当前用户，不需要管理员）
  · 自动创建开始菜单和桌面快捷方式
  · 可在"设置 - 应用"里正常卸载（已注册卸载项）

卸载：开始菜单 -> StantonLink Relay -> 卸载
  或直接运行安装目录下的 uninstall.cmd

安装后第一次运行，如果手机连不上：
  点界面上的"放行防火墙"，在弹出的 UAC 窗口点"是"。
'@
Set-Content -Path (Join-Path $setupStage 'README.txt') -Value $installNote -Encoding UTF8

$setupZip = Join-Path $dist ('StantonLink-Relay-' + $ver + '-setup.zip')
if (Test-Path $setupZip) { Remove-Item $setupZip -Force }
Compress-Archive -Path (Join-Path $setupStage '*') -DestinationPath $setupZip -CompressionLevel Optimal
Write-Output ('setup:    ' + $setupZip + ' ' + [math]::Round((Get-Item $setupZip).Length / 1MB, 1) + 'MB')

Write-Output 'DONE'
