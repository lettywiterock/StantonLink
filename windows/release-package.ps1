$ErrorActionPreference = 'Stop'

# Release 打包：生成可分发的便携版中继 zip（不含任何明文口令）
$root = 'F:\DevEco\projects\StantonLink'
$win = Join-Path $root 'windows'
$relay = Join-Path $root 'pc-relay'
$out = Join-Path $root 'dist\release'
$stage = Join-Path $out 'StantonLinkRelay'
$ver = '1.1.0'

# 1) 编译外壳
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $win 'build-shell.ps1')
if ($LASTEXITCODE -ne 0) { throw '外壳编译失败' }

# 2) 干净暂存
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $stage 'relaypayload\proto') | Out-Null

# 3) 外壳
Copy-Item (Join-Path $win 'StantonLinkRelay.exe') $stage

# 4) 中继运行时（自带 node，目标机无需安装任何东西）
$node = 'F:\DevEco\DevEco Studio\tools\node\node.exe'
if (-not (Test-Path $node)) { throw "找不到 node: $node" }
Copy-Item $node (Join-Path $stage 'relaypayload\node.exe')
Copy-Item (Join-Path $relay 'relay.js') (Join-Path $stage 'relaypayload')
Copy-Item (Join-Path $relay 'test-client.js') (Join-Path $stage 'relaypayload')
Copy-Item (Join-Path $relay 'list_actions.js') (Join-Path $stage 'relaypayload')
Copy-Item (Join-Path $relay 'package.json') (Join-Path $stage 'relaypayload')
Copy-Item (Join-Path $relay 'node_modules') (Join-Path $stage 'relaypayload\node_modules') -Recurse

# 4.1) 裁剪运行时不需要的东西：类型声明、sourcemap、文档、纯 CLI 依赖
#      这些不参与 require，删掉能省几 MB；删错会启动即崩，所以只碰明确无用的类别
$nmStage = Join-Path $stage 'relaypayload\node_modules'
foreach ($p in @('@types')) {
  $d = Join-Path $nmStage $p
  if (Test-Path $d) { Remove-Item $d -Recurse -Force }
}
Get-ChildItem $nmStage -Recurse -File -ErrorAction SilentlyContinue |
  Where-Object { $_.Extension -in '.map', '.md', '.txt', '.markdown' -or $_.Name -like '*.d.ts' } |
  Remove-Item -Force -ErrorAction SilentlyContinue
$nmSize = [math]::Round(((Get-ChildItem $nmStage -Recurse -File | Measure-Object Length -Sum).Sum / 1MB), 1)
Write-Output ("[pack] node_modules 裁剪后 " + $nmSize + " MB")

# 5) 脱敏配置（口令留空，由使用者自己填）
#    必须写成「无 BOM」的 UTF-8：node 的 JSON.parse 不认 BOM，带 BOM 会直接起不来
#    （报 SyntaxError: Unexpected token '﻿'）——线上版本踩过这个坑
$cfgText = Get-Content (Join-Path $relay 'config.example.json') -Raw -Encoding UTF8
[System.IO.File]::WriteAllText(
  (Join-Path $stage 'relaypayload\config.json'),
  $cfgText,
  (New-Object System.Text.UTF8Encoding($false)))

# 6) proto（LIVE 模式解析遥测用，来自 RSI 官方 SDK 5.0.4）
#    必须保留 sc/game/telemetry/v1 这层目录：api.proto 里写的是
#    import "sc/game/telemetry/v1/types.proto"，压平成 proto\api.proto 会解析失败
$protoSrc = Join-Path $relay 'proto'
$protoDst = Join-Path $stage 'relaypayload\proto'
New-Item -ItemType Directory -Force -Path $protoDst | Out-Null
Copy-Item (Join-Path $protoSrc '*') $protoDst -Recurse -Force

# 7) 说明
$readme = @'
StantonLink Relay 1.1.0（便携版）
==================================

双击 StantonLinkRelay.exe 即可，无需安装、无需装 Node.js。
手机端是同一套项目的 HarmonyOS App（StantonLink）。

首次使用（三步）
----------------
1. 填口令：用记事本打开 relaypayload\config.json，
   把 "passphrase": "" 填成游戏里显示的那串遥测口令（形如 canal-iris-diamond）。
   口令每次启动游戏都可能变，变了就要重新填。
2. 打开 StantonLinkRelay.exe，数据源选 LIVE（没有游戏时选 MOCK 可以离线看界面）。
3. 把界面上显示的地址（IP + 端口）抄进手机 App 的「设置」，保证手机与电脑在同一个局域网。

如果手机连不上
--------------
· 点界面上的「放行防火墙」，UAC 弹窗点"是"。
· 确认手机和电脑在同一路由器/同一个 WiFi；访客网络、AP 隔离会挡住设备互访。
· 游戏必须正在运行、且已进入宇宙（菜单里没有遥测数据）。

界面上的四件事
--------------
数据源   MOCK 模拟遥测 / LIVE 连真实游戏
地址     手机端要填的 IP 与端口，点一下即可复制
防火墙   一键放行入站 8765
自启     勾选后开机在托盘里跑

程序在哪、怎么关（容易困惑的地方）
----------------------------------
· 窗口固定出现在屏幕左上角。启动后如果被别的窗口挡住，
  点任务栏的 StantonLink Relay，或点右下角托盘图标把它叫出来。
· 点窗口右上角的 X 不是退出，是收进托盘（右下角小图标），中继继续运行。
  想找回来：双击托盘图标。想真正退出：右键托盘图标 → 退出。
· 便携版没有安装过程，怕下次找不到就点界面上的「放到桌面」，
  会在桌面放一个带图标的快捷方式。
· 只有开着这个程序中继才在跑；关掉程序，手机就断开了。

原理
----
游戏在本机 127.0.0.1:2942 提供 gRPC 遥测，只有本机能连。
本中继主动连上它，再把数据以 WebSocket 发布到局域网 0.0.0.0:8765/link。
手机是"连进来"的一方。

目录
----
relaypayload\   中继本体（node.exe + relay.js + 依赖），升级时整目录替换即可
relaypayload\proto\  RSI 官方 SDK 5.0.4 的 api.proto / types.proto，仅用于解析本机遥测
shell.ini       外壳设置（模式/端口/自启），删掉恢复默认
'@
[System.IO.File]::WriteAllText((Join-Path $stage 'README.txt'), $readme, (New-Object System.Text.UTF8Encoding($true)))

# 8) 打包
$zip = Join-Path $out ('StantonLink-Relay-' + $ver + '-portable.zip')
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal

$fi = Get-Item $zip
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash
$size = [math]::Round($fi.Length / 1MB, 1)
Write-Output ("ZIP : {0}" -f $zip)
Write-Output ("SIZE: {0} MB" -f $size)
Write-Output ("SHA256: {0}" -f $hash)
[System.IO.File]::WriteAllText(($zip + '.sha256'), ($hash + '  ' + $fi.Name + "`n"), (New-Object System.Text.UTF8Encoding($false)))
Write-Output 'DONE'
