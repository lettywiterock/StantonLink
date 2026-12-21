# 提交安全规则（每次 commit 前必须执行）

本文件是本仓库的**强制规则**，不是建议。任何 `git commit`、任何 AI 助手改动代码，都必须先走一遍本文流程。

---

## 一、绝对禁止入库

| 类别 | 具体项 | 为什么 |
|---|---|---|
| 凭据 | 密码、口令（含游戏遥测 `passphrase`）、API token、PAT、Cookie、Session | 泄露即可被直接利用 |
| 密钥材料 | `*.p12` `*.csr` `*.cer` `*.pem` `*.key` `*.jks` `*.keystore` `*.bks` `*.p7b`、SSH 私钥 | 可伪造签名、冒用身份 |
| 账号信息 | 游戏账号、玩家名与账号的绑定关系、邮箱、手机号、真实姓名、住址 | 隐私与人身安全 |
| 网络信息 | 家庭/办公公网 IP、内网 IP、DDNS 域名、路由器型号+固件、端口映射截图 | 便于定向扫描与入侵 |
| 本机环境 | `local.properties`、`.hvigor/`、`node_modules/`、`build/`、`dist/`、IDE 配置 | 含绝对路径与本机信息 |
| 运行痕迹 | `*.log`、`*.pid`、崩溃转储、含真实数据的抓包 | 可能夹带令牌与个人数据 |

**内网 IP 一律用文档示例值**：`192.168.1.100`（PC）、`192.168.2.10`。
唯一例外：`192.168.42.129`（Windows「USB 共享网络」给 PC 分配的固定网关，属于系统行为，不含个人信息）、`127.0.0.1`、`0.0.0.0`。

## 二、允许入库

- 源码、资源、proto（RSI 官方 SDK 定义）、构建脚本
- 脱敏模板：`pc-relay/config.example.json`（`passphrase` 必须为空字符串）
- 文档中的**示例值**与占位符（`<你的IP>`、`192.168.1.100`、`canal-iris-diamond` 这类官方文档里公开的举例格式）

## 三、每次提交的固定动作

```powershell
# 1) 暂存
git add -A

# 2) 强制扫描（退出码非 0 即禁止提交）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/precommit-scan.ps1

# 3) 只有上一步通过才允许
git commit -m "..."
```

扫描覆盖：凭据关键字、私钥头、各类 token、硬编码 IP、邮箱、手机号、危险文件名，以及
`build-profile.json5` 里的本机签名 material（`storeFile` / `certpath` / `storePassword` / `keyPassword`）——
发布签名只留在本机，DevEco 填完 Signing Configs 后提交前必须把 `signingConfigs` 还原成 `[]`。

**未经扫描不得提交**，也不得用下列方式绕过：
`--no-verify`、`-n`、临时修改或删除 `.gitignore`、把敏感内容 base64/分段/改名后提交。

## 四、新增配置类文件的做法

1. 真实文件命名 `config.json` / `.env` 等，直接进 `.gitignore`
2. 仓库里只放同名模板：`config.example.json`，敏感字段留空
3. 文档写清"从哪里获取、填到哪个字段"，不要写真实值

## 五、发布包（Release）同样适用

`windows/release-package.ps1` 打包时必须用 `config.example.json` 而不是 `config.json`。
上传资产前再验一次：

```powershell
# 检查包内 config 是否脱敏
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead('dist\release\StantonLink-Relay-x.y.z-portable.zip')
($z.Entries | Where-Object { $_.FullName -like '*relaypayload\config.json' } | ForEach-Object {
  $r = New-Object System.IO.StreamReader($_.Open()); $r.ReadToEnd(); $r.Close()
}) | Select-String 'passphrase'
$z.Dispose()
```

## 六、万一已经推上去了

按顺序做，别只删文件了事（历史里仍在）：

1. **先吊销**：口令/密钥立刻作废并换新（GitHub 撤销 key/token，游戏里重新生成遥测口令）
2. **再清历史**：`git filter-repo --invert-paths --path <路径>`（或 BFG），然后 `git push --force`
3. **最后复查**：`git log --all -p | Select-String '<泄露内容>'` 应无结果；让协作者重新 clone
4. 通知所有已拉取过的人；公开仓库要假设"已被抓取"，吊销永远优先于清理

## 七、AI 助手附加约束

- 每轮涉及 `git` 操作前先读本文件
- 发现用户提供的路径里有 `config.json`、`*.p12`、`.env` 等，默认**不入库**，先确认再操作
- 报告中不得回显 token、口令、内网 IP 的真实值（打码为 `192.168.1.xxx` 或 `***`）
