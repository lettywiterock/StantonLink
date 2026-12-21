# 发布签名与打包

面向 AppGallery 上架的签名流程。调试装机用 DevEco 自动签名即可，本文只讲**发布**。

## 前提：四件材料

全部放在 `F:\DevEco\keys\`（不进仓库）：

| 文件 | 来源 | 说明 |
|---|---|---|
| `stantonlink-release.p12` | 本地生成 | 私钥，**密码务必自己保管，丢了无法找回** |
| `stantonlink-release.csr` | 本地生成 | 上传 AGC 换证书用 |
| `stantonlink-release.cer` | AGC「证书」→ 下载 | 发布证书，有效期 3 年 |
| `stantonlink-release.p7b` | AGC「Profile」→ 下载 | 类型必须是 **release** |

生成密钥与 CSR：

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\gen-release-key.ps1
```

`hang` 注意：AGC 签发证书时会用账号实名覆盖 CSR 里的 O / CN，所以 CSR 里填什么名字不影响结果。

## 关键限制：hvigor 不接受明文口令

`build-profile.json5` 的 `signingConfigs.material.storePassword / keyPassword` 必须是
**DevEco 加密后的串**（形如 `0000001A2FF07BE9...`，长度 > 32）。直接写明文会报：

```
00303116 Configuration Error
The length of the storePassword or keyPassword field in the signature configuration is less than 32.
```

因此**不能**用脚本往 `build-profile.json5` 里写明文口令，只能在 DevEco 界面里配一次，
由 IDE 负责加密并落盘。

## 正确流程

1. DevEco：`File > Project Structure > Project > Signing Configs`
2. **取消勾选** `Automatically generate signature`
   - 勾着时 `Provisioning Profile` 会显示「DevEco管理的Profile」，那是调试签名
3. 填七个字段：

   | 界面字段 | 值 |
   |---|---|
   | 密钥库文件(*.p12) | `F:\DevEco\keys\stantonlink-release.p12` |
   | 密钥库密码 | 生成 p12 时设的口令 |
   | 密钥别名 | `stantonlink-release` |
   | 密钥密码 | 同上 |
   | 签名算法 | `SHA256withECDSA` |
   | Profile文件(*.p7b) | `F:\DevEco\keys\stantonlink-release.p7b` |
   | 证书文件(*.cer) | `F:\DevEco\keys\stantonlink-release.cer` |

4. 应用 → 确定（DevEco 会把加密后的口令写进 `build-profile.json5`）
5. 让旧的自动签名失效：把 `.sign\sign-config.json5` 改名为 `.sign\sign-config.json5.bak`
   - 它里面的 `keyAlias` 是 `debugKey`、Profile 是 debug 的 p7b，
     不处理会在某些情况下盖掉发布配置，打出来的包 profile 仍是 debug
6. 打包并验签：

   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-release-app.ps1
   ```

   输出 `profile type = release` 才是可上传的包；是 `debug` 就会以非 0 退出。

## 打完包之后

`build-profile.json5` 里现在有签名材料（加密串 + 本机路径），**不要提交**。
提交前还原：

```
git checkout build-profile.json5
```

`scripts/precommit-scan.ps1` 的 `SIGNING_MATERIAL` 规则会拦这类字段，作为第二道保险。

## 已知事实（避免重复踩）

- 发布签名的包**不能装手机调试**，装机验证请用 debug hap
- Profile 绑定「应用 + 证书」，不绑版本号，后续发新版无需重建，直到证书 2029 年到期
- AGC 下载的 `.cer` 是**三张证书的链**（根 CA / 中间 CA / 你的证书），验证"是不是自己的证书"时要取最后一张
