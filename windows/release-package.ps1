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
# 调试用脚本（连中继自测、向游戏列动作）不发给普通用户，省得他们以为是必装件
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

# 4.2) 网页面板：浏览器打开 http://<ip>:<port>/ 就能用，不用装任何 App
#      这块是给 Android / iOS / 鸿蒙通用的一份前端，跟着中继一起发
$webSrc = Join-Path $relay 'web'
if (-not (Test-Path (Join-Path $webSrc 'index.html'))) { throw "缺少网页面板源：$webSrc\index.html" }
Copy-Item $webSrc (Join-Path $stage 'relaypayload\web') -Recurse -Force
$webSize = [math]::Round(((Get-ChildItem (Join-Path $stage 'relaypayload\web') -Recurse -File | Measure-Object Length -Sum).Sum / 1KB), 0)
Write-Output ("[pack] 网页面板 " + $webSize + " KB")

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

手机 / 平板不用装任何东西
------------------------
1. 双击 StantonLinkRelay.exe，窗口日志里会出现一行地址，形如：
       http://192.168.1.100:28765/
   （地址里的 IP 是这台电脑当前的局域网地址，换了网络会变）
2. 手机连上同一个 WiFi，用浏览器打开这个地址，面板就出来了。
3. 想当 App 用：浏览器菜单 →「添加到主屏幕」，之后从桌面全屏打开。

首次接游戏（三步）
------------------
1. 填口令：用记事本打开 relaypayload\config.json，
   把 "passphrase": "" 填成游戏里显示的那串遥测口令（形如 canal-iris-diamond）。
   口令每次启动游戏都可能变，变了就要重新填。
2. 打开 StantonLinkRelay.exe，数据源选 LIVE（没有游戏时选 MOCK 可以离线看界面）。
3. 游戏必须正在运行、且已进入宇宙——主菜单里没有遥测数据。

鸿蒙 App 也能直连
----------------
同一套协议，HarmonyOS 版 StantonLink 可以直接连 ws://地址:端口/link，
App 会自己用 UDP 发现中继，不用手填 IP。网页版和 App 可以同时开着。

界面上的几件事
--------------
数据源   MOCK 模拟遥测 / LIVE 连真实游戏
防火墙   一键放行入站端口（放行的是当前端口；端口对不上，手机就连不上）
扫码打开 弹一张二维码，手机相机/微信扫一下就进面板，不用手抄 IP；
         弹窗里也能「复制地址」「在本机打开」。
         托盘右键里也有「显示二维码」，窗口收起时也能叫出来
地址条   窗口里直接写着 http://本机IP:端口/ ，换 WiFi / 插网线会自动跟着变；
         有多块网卡时下面的「网卡」下拉可以切换（虚拟网卡已自动跳过）
自启     勾选后开机在托盘里跑

连不上时按这个顺序试
--------------------
1. 先点「扫码打开」，在弹窗里点「在本机打开」。这台机器自己能打开，就说明中继和
   端口都是好的，剩下的问题只在手机侧或防火墙。
2. 点「放行防火墙」，UAC 弹窗点"是"。
3. 确认手机和电脑在同一个路由器、同一个 WiFi；访客网络和 AP 隔离会挡住设备互访。
4. 换了 WiFi 之后地址会变，看窗口里的「局域网地址」那一行，或重新点「扫码打开」。

程序在哪、怎么关
----------------
· 窗口固定出现在屏幕左上角。被别的窗口挡住时，点任务栏的 StantonLink Relay，
  或点右下角托盘图标把它叫出来。
· 点窗口右上角的 X 不是退出，是收进托盘，中继继续运行。
  想找回来：双击托盘图标。想真正退出：右键托盘图标 → 退出。
· 关掉程序，手机就断开了。

原理
----
游戏在本机 127.0.0.1:2942 提供 gRPC 遥测，只有本机能连。
本中继连上它，再把数据以 WebSocket 发布到局域网，同时把网页面板一起托管出来。
请求和页面走同一个端口：页面是 http://<ip>:<端口>/，数据是 ws://<ip>:<端口>/link。

目录
----
relaypayload\       中继本体（node.exe + relay.js + 依赖），升级时整目录替换
relaypayload\web\   网页面板（手机浏览器加载的就是这套）
relaypayload\proto\ RSI 官方 SDK 5.0.4 的 api.proto / types.proto，仅用于解析本机遥测
shell.ini           外壳设置（模式/端口/自启），删掉恢复默认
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
