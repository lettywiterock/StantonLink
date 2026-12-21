# StantonLink

《星际公民》(Star Citizen) 的**手机副屏 MFD 面板**：HarmonyOS 应用 + Windows 中继，把游戏遥测做成一块横屏操控台。

- 手机端：`entry/`（ArkTS / ArkUI，bundleName `com.stantonlink.telemetry`）
- PC 中继：`pc-relay/`（Node.js，把游戏 gRPC 遥测转成 WebSocket，并回传动作指令）

## 它是什么

游戏在本机 `127.0.0.1:2942` 提供 gRPC 双向流遥测，手机无法直连，所以中间必须有一层 PC 中继。
链路：`游戏 gRPC → relay.js(WS) → 手机 App`，动作按钮走反向 `cmd` 回到 `TriggerGameAction`。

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
  relay.js         中继主程序
  proto/           RSI 官方 proto（api.proto / types.proto）
windows/           中继的 Windows 打包与安装脚本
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

**2. 手机端**

用 DevEco Studio 打开工程根目录，签名后构建安装。手机与 PC 需在同一网段，App 设置里填 PC 的 IP（默认示例 `192.168.1.100`）。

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

- 电力分配只有「通电/断电」，官方 191 条动作里没有 ±1 或百分比，所以拖拽只做 10 格配额的可视化与开关。
- `v_scanning_trigger_scan` 在实战里始终返回 `MAP_INACTIVE`，扫描用 `v_invoke_ping`。
- 货舱坡道与机翼变形没有可读的遥测字段，按钮高亮用本地记忆维持。
- 沉浸式横屏下部分机型 `getWindowAvoidArea` 返回全 0，刘海避让用固定安全边兜底。
