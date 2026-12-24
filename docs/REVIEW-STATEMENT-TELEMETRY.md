# 关于本应用接口来源与知识产权授权的说明

| 项 | 内容 |
|---|---|
| 应用名称 | StantonLink |
| 包名 | com.stantonlink.telemetry |
| 提交版本 | 1.1.1（versionCode 1001002） |
| 应用类型 | 局域网遥测数据显示面板（非游戏本体、非修改器、非外挂） |
| 收费方式 | 完全免费，无内购，无广告 |

## 一、应用性质

本应用是一个把**本机已有的遥测数据**投射到手机屏幕上的显示面板。它不包含游戏本体，不修改游戏文件，不注入游戏进程，不读取游戏内存，也不提供任何游戏内容的下载或分发。

应用的工作方式是：使用者在自己电脑上运行一个本地中继程序，该中继连接**目标软件官方提供、默认关闭、需使用者手动开启的本地接口**，再把读到的数据显示到手机上；手机上的按钮操作会通过同一接口回传给软件。

## 二、所使用接口的来源与公开性

本应用读取的接口并非自行逆向或破解所得，而是目标软件开发商 **Cloud Imperium Games（CIG）** 在 **Alpha 5.0** 版本中**正式对外发布**的官方开发者接口，官方名称为 **Telemetry API**。

官方公开材料：

1. **官方公告（2026 年 12 月）**：CIG 在 Comm-Link 中正式介绍 Telemetry 与 StarDeck，原文表述为「with Alpha 5.0, we're making it official」，即该能力由官方正式推出。
   `https://robertsspaceindustries.com/en/comm-link/transmission/21500-Introducing-Telemetry-StarDeck`
2. **官方开发者门户与 SDK 5.0.0**：CIG 提供公开的 SDK、接口参考文档与示例程序下载。
   `https://developers.robertsspaceindustries.com/sc/sdk/5.0.0/`
3. **官方开源示例插件 StarDeck**：由 CIG 官方 GitHub 组织（`cig-oss`）开源发布，是 CIG 与 Elgato、Corsair 合作开发的免费插件，用途同样是让**外部设备/应用**读取遥测并回传按键类操作。
   `https://github.com/cig-oss/sc-stardeck-plugin`
4. **官方知识库说明**：CIG 支持站点明确说明，自 5.0 起「With the addition of the Telemetry API…」，允许玩家把动态按键布局发送到 Stream Deck 等外部设备。

关于该接口的开放方式，需说明三点：

- **默认关闭**：接口默认不启用，必须由使用者在软件设置中手动打开；
- **仅限本机**：接口只监听本机回环地址（127.0.0.1），不经过互联网，数据不上传任何服务器；
- **使用者自行授权**：连接所需的访问口令由软件随机生成、由使用者本人填写，任何第三方均无法在未获使用者许可的情况下读取。

CIG 亦公开表示该遥测数据不排他，鼓励社区据此制作自制座舱设备与配套应用。

## 三、应用中不包含任何第三方受版权保护的素材

经自查，本应用安装包内：

- 不含目标软件的任何图像、音频、模型、动画、字体或文本素材；
- 不含目标软件的商标、Logo 或官方视觉标识；
- 未使用目标软件的名称作为应用名、图标文案或宣传语；
- 不含任何游戏内资产、虚拟物品或账号相关功能。

应用内所有图形均由代码绘制（ArkUI 组件与 Canvas 路径），不含任何截图或贴图素材。

## 四、关于「官方授权书」

开发者已查阅 CIG 公开政策，结论如下：

1. **该类接口的使用不需要向 CIG 单独申请授权**。它是随软件发布的公开开发者接口，前提只是使用者本人在软件内开启并填写口令。
2. **CIG 不为第三方或社区项目签发授权书**。官方 Fandom FAQ 明确说明：fan-created custom code projects are **not endorsed or authorized by RSI**，使用者自行承担风险。
   `https://support.robertsspaceindustries.com/hc/en-us/articles/115013196127-Fandom-FAQ-Videos-writing-and-more`
3. **CIG 当前不提供商业授权**。官方 Fankit FAQ 明确写明当前不发放 Limited Commercial License。
   `https://support.robertsspaceindustries.com/hc/en-us/articles/360006895793-Star-Citizen-Fankit-and-Fandom-FAQ`

因此，客观上不存在可以开具和提交的「《星际公民官方授权书》」这类文件——开发商的政策本身既不需要、也不提供此类授权。本应用也不属于需要使用该游戏素材、商标或官方标识的情形，仅在技术层面调用使用者本机上已开启的公开接口。

## 五、结论与承诺

1. 本应用不侵犯任何第三方知识产权：不含受版权保护的素材，不使用他人商标，不进行内容分发。
2. 本应用不属于外挂、私服、破解或账号相关工具：不修改软件、不注入进程、不读写内存、不绕过任何验证。
3. 本应用不收集、不上传用户数据：全部通信发生在使用者自己的局域网内，无服务器端。
4. 若审核方仍认为需要额外的权属证明，请告知具体要求的形式与出具方，开发者将据此配合补充；同时也请审核方明确说明，在开发商官方政策已声明「不为此类项目出具授权」的情况下，可通过何种材料替代。

---

*本说明所引链接均为开发商官方域名（robertsspaceindustries.com、developers.robertsspaceindustries.com、github.com/cig-oss），可用浏览器直接打开核对。*
