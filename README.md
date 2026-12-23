# StantonLink

《星际公民》(Star Citizen) 的**手机副屏 MFD 面板**：网页面板 + Windows 中继（另附 HarmonyOS 原生版），把游戏遥测做成一块横屏操控台。

- 手机端（网页，推荐）：`pc-relay/web/`（零依赖 PWA，手机浏览器打开中继地址就能用，**不用装任何 App**）
- 手机端（原生，可选）：`entry/`（ArkTS / ArkUI，bundleName `com.stantonlink.telemetry`）
- PC 中继：`pc-relay/`（Node.js，把游戏 gRPC 遥测转成 WebSocket，回传动作指令，并托管网页面板）

## 它是什么

游戏在本机 `127.0.0.1:2942` 提供 gRPC 双向流遥测，手机无法直连，所以中间必须有一层 PC 中继。
链路：`游戏 gRPC → relay.js(HTTP + WS) → 手机浏览器 / 手机 App`，动作按钮走反向 `cmd` 回到 `TriggerGameAction`。
同一个端口同时提供网页和数据：页面是 `http://<ip>:<端口>/`，数据是 `ws://<ip>:<端口>/link`。

面板分两种形态，按游戏内状态自动切换，也可在设置里手动锁定：

- **飞行面板**：四层同心操控。中心圆是电力分配三角（拖拽在武器/护盾/引擎间分配 10 格配额，1 格通电、0 格断电），第二层是四方位护盾薄膜，第三层是速度/加速度梯形火炬格栅，最外层是铺满屏幕的次级开关（起落架、主电源、量子、船灯、货舱、机翼变形、呼叫塔台等）。长按中心圆触发扫描（全屏波纹 + 震动），长按抬头条在飞行/步行间切换。
- **步行面板**：偏监视而非操控。左列体征条，中央四层同心环（HP/血氧/饥饿/口渴）+ 中心 HP 与安全等级，右列环境生存、当前合同、体征异常清单与资产。低血量或高辐射时整屏红光脉冲。唯一操作是表情按钮：单击挥手，长按 400ms 打开环形轮盘，左右滑动翻页（Swiper）。

## 目录

```
entry/src/main/ets/
  core/api/        CommandBus、TelemetryApiProxy、LinkQuality
  core/model/      Paths（遥测键）、Catalog（按钮表）、WireProtocol
  core/state/      UiBridge（遥测 → AppStorage）、ModeResolver（形态判定）
  core/transport/  WS / BLE / USB 传输层
  ui/ship/         飞行面板（ControlPanel）
  ui/normal/       步行面板（NormalMode）
  ui/theme/        配色
pc-relay/
  relay.js         中继主程序（HTTP 静态服务 + WebSocket）
  web/             网页面板：index.html / app.css / app.js / manifest / 图标
  proto/           RSI 官方 proto（api.proto / types.proto）
windows/           中继的 Windows 打包与安装脚本（发布包会带上 web/）
```

## 跑起来

**1. 中继（PC）**

```bash
cd pc-relay
npm install
copy config.example.json config.json   # 然后把 passphrase 填成游戏里那串口令
node relay.js --live
```

口令每次启动都可能变，在游戏的遥测设置里能看到（形如 `canal-iris-diamond`）。`--mock` 可用假数据离线调 UI。

启动后日志会打出每个网卡的地址：

```
[relay] 手机 / 平板不用装 App：浏览器打开下面这个地址
[relay]     http://192.168.1.100:28765/
```

**2. 手机端（网页，推荐）**

手机与 PC 同一个 WiFi，浏览器打开上面那行地址即可；浏览器菜单里「添加到主屏幕」就能当全屏 App 用。
Android / iOS / 鸿蒙 / 桌面浏览器通用，不需要签名、不需要上架。

网页面板和原生 App 是**同一套界面**：飞行的十格环绕操控台（十格顺序、切角、主名/状态字、三角分电、四方位护盾膜、速度与加速度火炬）和步行的三列同心环面板都按 App 的尺寸比例还原，颜色取自同一张调色板。

**屏幕方向**：面板和 App 一样是横屏做的。手机请横过来（竖屏会顶部提示一句，点掉即可）；PC 浏览器上面板会锁成 19.5:9 居中显示、四周留黑——不做这个限制的话，全窗口铺满会把中心圆压成一点、把十格拉成十条。想改比例就在 `app.css` 里调 `:root { --ar }`。

**外壳上的「局域网地址」**：便携版窗口里直接写着 `http://<本机IP>:28765/` 这一行，旁边的「复制」一下就进剪贴板，粘到微信发给手机即可。

- 换 WiFi、插拔网线、开 VPN 后地址会变，外壳每 2 秒探一次，变了自动换成新的，日志里也会重打一遍。
- 有多个可用网卡时，下面的「网卡」下拉会全列出来（Hyper-V / WSL / VMware / Tailscale 这类虚拟网卡会被跳过），选哪个地址条就跟着换哪个。
- 一块可用网卡都没有时，「网卡」标红 + 日志提示——这时候手机一定连不上，先把 WiFi 连上。
- 「扫码打开」按钮弹一张二维码，手机相机 / 微信扫一下就进面板，不用手抄 IP；弹窗里另有「复制地址」「在本机打开」。托盘右键也有「显示二维码」，窗口收进托盘时一样叫得出来。
- 它同时也是一步预检：**这台机器上用局域网地址能打开，说明中继、端口、防火墙都对，问题只在手机侧**；打不开就先点「放行防火墙」（规则端口必须和 28765 一致，旧版规则记的是 8765，会让手机直接丢包）。
- 懒人用法：`StantonLinkRelay.exe --qr` 启动即弹码，适合做成快捷方式贴在桌面，或截图打印贴在机箱上。

**3. 手机端（原生 App，可选）**

用 DevEco Studio 打开工程根目录，签名后构建安装。手机与 PC 需在同一网段，App 会 UDP 自动发现中继，也可在设置里手填 `192.168.1.100:28765`。
原生版额外支持 BLE / USB 两项非局域网通道（网页受浏览器限制只能走 WiFi）。

## 关于凭据与提交安全

`pc-relay/config.json` 里有明文遥测口令，**已被 .gitignore 排除**，仓库里只有脱敏的 `config.example.json`。
签名材料（`signing/`）、构建产物（`build/`、`dist/`）、依赖目录同样不入库。

**每次提交前必须扫描**（退出码非 0 不得提交，规则见 [`docs/COMMIT-SAFETY.md`](docs/COMMIT-SAFETY.md)）：

```powershell
git add -A
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/precommit-scan.ps1
```

扫描覆盖：口令/密钥/token、私钥头、硬编码 IP、邮箱、手机号、危险文件名（`*.p12`、`config.json`、`local.properties` 等）。
不要用 `--no-verify` 或临时改 `.gitignore` 绕过。AI 助手另见 [`AGENTS.md`](AGENTS.md)。

## 已知边界

- 网页面板只能走 WiFi：Web Bluetooth / WebUSB 要求 HTTPS，内网 `http://` 下不可用，所以 BLE 与 USB 通道只在原生版里。
- 网页面板不做 service worker 离线缓存：中继没开时页面本身也打不开（数据本来就要中继才有）。
- 电力分配只有「通电/断电」，官方 191 条动作里没有 ±1 或百分比，所以拖拽只做 10 格配额的可视化与开关。
- `v_scanning_trigger_scan` 在实战里始终返回 `MAP_INACTIVE`，扫描用 `v_invoke_ping`。
- 货舱坡道与机翼变形没有可读的遥测字段，按钮高亮用本地记忆维持。
- 沉浸式横屏下部分机型 `getWindowAvoidArea` 返回全 0，刘海避让用固定安全边兜底。
