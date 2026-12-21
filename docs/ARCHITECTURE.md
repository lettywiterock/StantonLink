# StantonLink 架构说明

> 手机端 = Star Citizen 座舱副屏。三层解耦，任何一层都能单独替换。

## 1. 为什么必须有 PC 中转（硬约束）

游戏官方遥测 API（SDK 5.0.0）的真实工作方式是：

```
星际公民游戏进程
  └─ 在本机 127.0.0.1:2942 起一个 gRPC 服务
       service: sc.game.telemetry.v1.GameTelemetryService
       method : TelemetryStream （双向流）
       推送频率: 20Hz（每秒 20 帧全量遥测）
       反方向  : 可写入动作（等同按键，战斗类动作被官方排除）
```

`127.0.0.1` 意味着**手机在局域网里连不上游戏**，这不是防火墙能解决的。所以链路必然是：

```
[游戏] --gRPC--> [PC 中继 relay.js] --WebSocket/JSON--> [手机 App]
```

### 明确一件事：这不是"把 127.0.0.1 反送到手机"

中继**不是**反向代理、不是内网穿透、不是端口转发工具。方向恰恰相反：

| | 反向代理 / 内网穿透（❌ 不是我们） | StantonLink 中继（✅ 实际做法） |
|---|---|---|
| 谁发起 | 外部设备发起，代理转发进去 | 中继自己向 `127.0.0.1:2942` **主动拨号**（它是 gRPC 客户端） |
| 数据形态 | 原样透传字节流 | 解析成结构 → 扁平化 → 增量 → 重新编码成 JSON |
| 谁监听 | 代理监听公网/局域网，把流量灌进内网 | 中继在局域网 `0.0.0.0:8765` **另开一个服务器**，发的是新数据 |
| 手机角色 | 被"送"数据的一方 | **主动连进来**的一方（手机是 WebSocket 客户端） |
| 是否需要游戏配合 | 不需要改游戏 | 需要游戏开 telemetry（`server.game.telemetry.enabled=1`） |

一句话：**中继是"读游戏 → 另开一个门对外发布"，不是"把游戏的门搬到外面"。**
这也是为什么它可以顺带做限速、增量、字段扁平化——它本来就理解数据，而不只是搬字节。

中继不是多余的转发，它承担了四件手机端做不了的事：

| 职责 | 说明 |
|---|---|
| 频率收敛 | 游戏 20Hz，中继按每个客户端声明的 hz 推送（BLE 客户端只给 5Hz） |
| 增量压缩 | 只发变化字段，稳态下流量降 60%~90% |
| 结构扁平化 | proto 嵌套消息 → `a.b.c` 点路径 + 标量，手机端零 proto 依赖 |
| 动作映射 | 手机发 `gear.toggle`，中继翻成 proto 里的真实动作字段 |

## 2. 三层结构

```
┌──────────────────────────────────────────────────────────────┐
│ UI 显示层（ArkUI）                                            │
│   StatusBar（模式 / 链路 / rtt / age / hz）                    │
│   NormalMode（FPS：血氧饥渴、体温心率、重力、安全区）           │
│   ShipMode  （驾驶：速度高度、燃料护盾、通报灯、双向控制）        │
│   ConnectPanel（WiFi / USB / BLE 通道与地址）                  │
└───────────────▲──────────────────────────┬───────────────────┘
                │ @StorageProp 只读         │ 点击 → cmd
┌───────────────┴──────────────────────────▼───────────────────┐
│ API 代理层（core/api + core/state）                            │
│   TelemetryApiProxy  唯一数据真相，吃 20Hz，按 10fps 推 UI      │
│   LinkQuality        rtt / 数据年龄 / 入帧率 / 丢帧             │
│   CommandBus         去抖 180ms、800ms 重发、1.6s 判失败        │
│   ModeResolver       双模式状态机 + 280ms 迟滞                  │
│   UiBridge           写 AppStorage 前比对旧值 + 数值量化         │
└───────────────▲──────────────────────────┬───────────────────┘
                │ onText / onState          │ send(text)
┌───────────────┴──────────────────────────▼───────────────────┐
│ 网络代理层（core/transport）                                   │
│   TransportManager  唯一出口，上层永不 import 具体通道           │
│   ├─ WsTransport    WiFi 局域网 ws://<PC-IP>:8765/link         │
│   ├─ UsbTransport   USB 网络共享 192.168.42.129 或 hdc rport    │
│   └─ BleTransport   BLE GATT（MAC|service|rx|tx）              │
└──────────────────────────────────────────────────────────────┘
```

## 3. 逐层关键设计

### 3.1 网络代理层：一个出口，三种通道

`ITransport` 只有五个方法：`kind / connect / send / disconnect / isConnected`。
三种通道实现同一接口，`TransportManager` 负责选择并把回调透传给上层。

- **WiFi**：`webSocket.createWebSocket()`。20Hz 全量无压力，优先用这个。
- **USB**：手机 USB 口不是网口，HarmonyOS 没有"USB 直连 PC 的 socket"。可用路线只有两条，
  本质都是 TCP，所以直接复用 WsTransport：
  - USB 网络共享 → 手机侧网关固定 `192.168.42.129`
  - `hdc rport tcp:8765 tcp:8765` → 连 `127.0.0.1:8765`
- **BLE**：GATT 客户端。有效吞吐一般 20~60 KB/s，扛不住 20Hz 全量，
  所以走 BLE 必须让中继降到 5Hz 且只发变化字段——这是能力边界，不是配置问题。

上层只写 `transportManager.open(kind, target)`，换通道不改一行业务代码。

### 3.2 API 代理层：防高频刷新的位置

关键认知：**数据入口不限速，界面刷新限速**。

```
游戏 20Hz → 中继 → WS 20Hz（或按 hz）
        → TelemetryApiProxy 每帧都合并进三张 Map（便宜）
        → scheduleUi() 用 100ms 定时器合并 N 帧 → 只推 10fps 给 AppStorage
        → @StorageProp 逐字段绑定，只重绘变了的组件
```

三层叠加后，界面重绘率与游戏帧率解耦：游戏飙到 20Hz，界面也不会跟着抖。

`UiBridge` 写 AppStorage 之前还会做两件事：
- 与旧值比对，相同就不写（避免无谓脏标记）
- 数值量化：速度 0.1、燃料 0.1、生命体征 2 位，避免 1.0000001 → 1.0000002 触发重绘

### 3.3 双模式判定（FPS / 驾驶之分）

优先级从高到低：

1. `actor.state.operatorMode` ∈ {FLIGHT, COMBAT, TURRET, MISSILE, SCANNING, MINING, QUANTUM_NAVIGATION, REFUEL, SALVAGE} → 飞船模式
2. `locomotion == SEATED && crewRole == PILOT` → 飞船模式（未给 operatorMode 时兜底）
3. `locomotion == SEATED && 有载具名` → 飞船模式
4. 其余 → 常态模式（FPS / EVA / 地面）
5. `game.state != IN_GAME` → 待进入游戏

加了 **280ms 迟滞**：候选状态连续稳定 280ms 才切换。上下船时字段会连跳几帧，
不加迟滞会看到界面反复横跳。`BOOT → 任意` 不等待，避免开局空白太久。

### 3.4 双向通讯（操作面板）

下行命令链路：

```
点击 → CommandBus.submit(action, arg)
     → 180ms 同动作去抖
     → 发 {"op":"cmd","id":"c-17","action":"gear.toggle","arg":1}
     → 中继 handleCmd → 映射成 proto 动作 → 写入 gRPC 双向流
     → 回 {"op":"ack","id":"c-17","ok":true}
     → 800ms 无 ack 自动重发一次，1.6s 仍无则判失败（UI 可红闪）
```

**不做本地乐观更新**：起落架这类有 1~3 秒动画的机构，本地先跳再回填，比不跳更糟。
UI 只反映遥测回填的真实状态。

已接线动作：`gear.toggle`、`vtol.toggle`、`lights.toggle`、`master.nav/scm/stealth`、
`quantum.spool`、`quantum.calibrate`。动作名→proto 字段的映射在 `pc-relay/config.json` 的 `actions`，
因为官方 proto 的字段名必须按实际文件确认，不能猜。

## 4. 线协议（手机 ↔ 中继）

WebSocket 文本帧，一行一条 JSON。数值/字符串/布尔分三组，规避 ArkTS 侧 union 类型的解析成本。

上行：

```json
{"op":"hello","ver":1,"hz":10}
{"op":"ping","ts":1730000000000}
{"op":"cmd","id":"c-17","action":"gear.toggle","arg":1}
```

下行：

```json
{"op":"welcome","ver":1,"hz":10,"caps":["snap","delta","cmd"]}
{"op":"snap","seq":1,"t":1730000000123,"n":[{"k":"...","v":1.2}],"s":[],"b":[]}
{"op":"d","seq":2,"t":1730000000173,"n":[{"k":"...","v":1.3}]}
{"op":"pong","ts":1730000000000,"ts2":1730000000003}
{"op":"ack","id":"c-17","ok":true}
{"op":"evt","action":"..."}
```

- `snap` 全量，连接与重同步时发；`d` 增量，只含变化字段
- `t` 是游戏侧时间戳，手机用它算**数据年龄**；`ping/ts` 用来算 **RTT**。两个指标分开，才能区分"网卡了"还是"游戏没数据"

## 5. 链路健康度怎么读

| 现象 | rtt | age | 结论 |
|---|---|---|---|
| 正常 | 1~10ms | 20~80ms | 好 |
| WiFi 抖动 | 80ms+ | 仍很小 | 网络慢，但数据新鲜 |
| 游戏没给数据 | 很小 | 持续增大 | 游戏侧没开 telemetry，或没进游戏 |
| 掉线 | — | — | link 转 STALE（1.2s 无帧）→ LOST（5s） |

## 6. 目录

```
StantonLink/
├─ entry/src/main/ets/
│  ├─ core/model/      TelemetryModel(字段路径) WireProtocol(线协议) Actions(动作名)
│  ├─ core/transport/  ITransport WsTransport UsbTransport BleTransport TransportManager
│  ├─ core/api/        TelemetryApiProxy LinkQuality CommandBus
│  ├─ core/state/      ModeResolver UiBridge
│  ├─ core/config/     Settings
│  ├─ ui/              StatusBar Display Widgets NormalMode ShipMode ConnectPanel Theme
│  └─ pages/Index.ets  按模式路由 + 设置浮层
├─ pc-relay/           relay.js（gRPC→WS） config.json test-client.js
└─ docs/               ARCHITECTURE.md architecture.html
```

## 7. 运行方式

```powershell
# 1) 手机端：DevEco Studio 打开 F:\DevEco\projects\StantonLink，配自动签名后运行
# 2) PC 端中继（先装依赖，只需一次）
cd F:\DevEco\projects\StantonLink\pc-relay
npm install

# 3) 无游戏时先验证全链路（模拟遥测，含双模式每 30 秒切换）
node relay.js --mock

# 4) 接真实游戏（需官方 proto）
node relay.js --live
```

游戏侧需要写入 `user.cfg`：

```
grpc.client.server.enabled = 1
grpc.client.server.port = 2942
server.game.telemetry.enabled = 1
server.game.telemetry.debug.displayinfo = 1
```

中继自测（不需要手机）：

```powershell
node test-client.js
# 期望输出：snap 收到 / 增量收到 / pong 收到 / ack 收到 / gear 状态变化 全部 OK
```

## 8. 待办与已知边界

- [ ] 官方 proto 字段编号未知，`--live` 需要真实 proto（SDK Downloads 或 `sc_make_proto` 提取）
- [ ] `config.json` 的 `actions` 映射需按实际 proto 校正字段名
- [ ] HAP 已编译通过但未签名，装机需在 IDE 里配自动签名（登录华为账号）
- [ ] BLE 通道的 GATT 外设需在 PC 侧自建，relay 目前只提供 WS（BLE 只是手机侧已就绪）
- [ ] 战斗类动作官方明确排除，不会出现在可写动作里

## 9. Windows 外壳与两种分发形态

命令行启动对日常使用太重，所以中继有了 Windows 外壳（C# / WinForms，走系统自带 .NET Framework，目标机不需要装运行时）。

### 9.1 外壳做什么

| 功能 | 说明 |
|---|---|
| 启动 / 停止中继 | 外壳启动 `relaypayload\node.exe` 子进程，实时把 stdout 抓到界面日志区 |
| 状态灯 | 每 2 秒对 `127.0.0.1:<端口>` 做一次 TCP 探测，比只读进程状态可信（进程活着但端口没起来也能看出来） |
| 手机端地址 | 自动选出本机局域网 IPv4（优先 192.168/10/172 段），拼成 `ws://IP:端口/link`，一键复制 |
| 放行防火墙 | 按钮触发提权 `netsh advfirewall`，只放行当前 TCP 端口 |
| 托盘常驻 | 关掉窗口不退进程；`--tray` 参数支持开机最小化启动 |
| 记忆设置 | 模式 / 端口 / proto 路径 / 自启开关存在 exe 旁的 `shell.ini` |

外壳**不承载任何遥测逻辑**，全部在 `relaypayload\relay.js` 里。升级中继只替换 `relaypayload` 目录即可，外壳不用重编译。

### 9.2 两种分发形态

| | 便携版 | 安装版 |
|---|---|---|
| 文件 | `StantonLink-Relay-1.0.0-portable.zip`（35.1 MB） | `StantonLink-Relay-1.0.0-setup.zip`（35.0 MB） |
| 使用 | 解压后双击 `StantonLinkRelay.exe` | 解压后双击 `install.cmd` |
| 落点 | 解压目录 | `%LOCALAPPDATA%\Programs\StantonLinkRelay` |
| 权限 | 不需要管理员 | **不需要管理员**（当前用户级安装） |
| 快捷方式 | 无 | 开始菜单 + 桌面 + 卸载项 |
| 卸载 | 删目录 | 开始菜单"卸载"或 `uninstall.cmd`，也可在"设置-应用"里卸 |
| 自带运行时 | 是（node.exe + 依赖，约 97 MB 解压后） | 同左 |

两个包都**自带 Node 运行时**，目标机不需要装 Node.js、不需要联网装依赖。

### 9.3 安装/卸载的真实行为

- 安装：robocopy 镜像复制 → 写 `uninstall.cmd` → 建快捷方式 → 注册 `HKCU\...\Uninstall\StantonLinkRelay`（所以能在"设置-应用"里看到并卸载）
- 卸载：先杀外壳与它拉起的 node 子进程 → 删快捷方式 → 删自启项 → 删注册表项 → 删防火墙规则 → 用独立进程延迟 `rd /s /q` 删除安装目录（避免删自己正在执行的文件）
- 卸载脚本会先把自己复制到 `%TEMP%` 再执行，这是为了绕开"脚本文件被自身占用"的经典坑

### 9.4 已验证

| 项 | 结果 |
|---|---|
| 外壳编译 | csc 通过，产物 19.5 KB |
| 外壳拉起中继 | 端口 8765 在 4 秒内进入监听，子进程 node 计 1 个 |
| 安装演练（自定义落点） | 96.9 MB 落盘，exe/node/ws 依赖/卸载器齐全，从安装位置启动正常 |
| 装机后协议自测 | snap 61 字段 / 增量 / pong / ack / gear 状态变化 全 OK |
| 清理 | 停止后端口释放，演练目录已删除 |

### 9.5 打包命令

```powershell
# 只编译外壳
powershell -NoProfile -File F:\DevEco\projects\StantonLink\windows\build-shell.ps1

# 编译 + 组装 portable / setup 两个 zip
powershell -NoProfile -File F:\DevEco\projects\StantonLink\windows\package.ps1

# 安装演练（装到 dist\_installtest 再跑一遍协议自测，最后自动清理）
powershell -NoProfile -File F:\DevEco\projects\StantonLink\windows\test-installer.ps1
```
