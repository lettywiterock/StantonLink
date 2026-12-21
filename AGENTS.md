# AGENTS.md — StantonLink 工程约定

《星际公民》副屏 MFD 面板：Windows PC 中继（Node） ↔ WebSocket ↔ HarmonyOS 手机端 ArkUI 面板。
飞行面板与步行面板均已实机验证并封存，见下方「封存范围」。

## 一、提交前强制检查（不可跳过）

任何 `git commit` 之前必须完成下列两步，否则禁止提交：

1. 完整阅读 `docs/COMMIT-SAFETY.md`
2. 运行扫描，**退出码非 0 一律不得提交**

```powershell
git add -A
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/precommit-scan.ps1
git commit -m "type(scope): ..."
```

禁止绕过：`--no-verify`、临时改写 `.gitignore`、把敏感内容 base64/改名/拆行后提交。

### 绝不入库

- 口令与凭据：`pc-relay/config.json` 的 `passphrase`、游戏遥测口令、任何 token / PAT / Cookie
- 密钥材料：`*.p12` `*.csr` `*.pem` `*.key` `*.jks` `*.keystore`、签名相关目录（`signing/`、`.sign/`）
- 个人信息：游戏账号与玩家名、邮箱、手机号、真实姓名
- 网络信息：公网 IP、内网 IP、DDNS、路由器信息、截图里的 IP
- 本机环境：`local.properties`、`node_modules/`、`build/`、`dist/`、`.hvigor/`、`*.log`、`*.pid`

模板文件只放脱敏版：`pc-relay/config.example.json`（`passphrase` 必须为空字符串）。
文档里的地址一律用示例值 `192.168.1.100`；`192.168.42.129` 是 Windows「USB 共享网络」固定网关，属系统行为，可保留。

## 二、构建与运行

```powershell
# 编译（stdout 出现 BUILD SUCCESSFUL 即通过；包装脚本常返回 1，属正常）
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1

# 安装与启动（自行替换 hdc 目标设备）
hdc -t <device> install -r entry\build\default\outputs\default\entry-default-signed.hap
hdc -t <device> shell aa start -a EntryAbility -b com.stantonlink.telemetry

# 截图（只认 .jpeg）
hdc -t <device> shell snapshot_display -f /data/local/tmp/x.jpeg
hdc -t <device> file recv /data/local/tmp/x.jpeg .\x.jpeg

# 中继
node pc-relay\relay.js --live     # 接游戏 gRPC 127.0.0.1:2942
node pc-relay\relay.js --mock     # 假数据调试

# 发布打包（务必用它，不要用 windows\package.ps1 —— 后者会把含口令的 config.json 打进包）
powershell -NoProfile -ExecutionPolicy Bypass -File windows\release-package.ps1
```

## 三、关键文件

| 路径 | 作用 |
|---|---|
| `entry/src/main/ets/pages/Index.ets` | 页面容器、模式分发、安全区 padding |
| `entry/src/main/ets/ui/ship/ControlPanel.ets` | 飞行面板（四层同心操控，**已封存**） |
| `entry/src/main/ets/ui/normal/NormalMode.ets` | 步行面板（体征/环境/状态 + 表情轮盘，**已封存**） |
| `entry/src/main/ets/ui/ConnectPanel.ets` | 连接设置 |
| `entry/src/main/ets/core/state/UiBridge.ets` | 遥测 → UI 状态桥接、动作下发 |
| `entry/src/main/ets/core/model/TelemetryModel.ets` | 遥测字段模型 |
| `entry/src/main/ets/core/config/Settings.ets` | 连接参数（`DEF_HOST` 为示例值） |
| `entry/src/main/ets/core/transport/` | Ws / Usb 传输 |
| `entry/src/main/ets/entryability/EntryAbility.ets` | 全屏、刘海安全区兜底计算 |
| `pc-relay/relay.js` | 中继主体（WS 8765 `/link` ↔ gRPC 2942） |
| `pc-relay/proto/` | RSI 官方 SDK proto（第三方定义） |
| `windows/release-package.ps1` | 发布包构建（脱敏 config + 真 proto + zip + sha256） |

## 四、UI 硬约束（改前必读）

- **横屏**：目标机 2720×1260 px，`densityPixels = 3.25` → 可用区约 **837×387 vp**，刘海在**左侧**。
- 该机 `getWindowAvoidArea` 在沉浸式横屏恒返回 0，安全区靠 `EntryAbility` 里 `L44 R10 T2 B6` 兜底。
- 三栏用 `layoutWeight(28 / 44 / 28)`，不要写死 `width()`，否则中央被刘海挤压。
- 按钮要铺满、带弧度、数据挂在控件上；不显示大号速度数字。
- `Swiper` 在该 SDK 版本无 `edgeEffect` / `controller.changeTo`，用 `.index()` 受控。

## 五、封存范围

`ControlPanel.ets`（飞行）与 `NormalMode.ets`（步行）主体已定版，除非用户明确要求，**不要改动布局或交互**。
已知限制（不要再试）：遥测无电力分配比例 → 只能 on/off；`v_scanning_trigger_scan` 恒 `MAP_INACTIVE`，扫描走 `v_invoke_ping`；
货舱/机翼变形没有遥测字段，用本地记忆高亮。
