import { Pal } from './theme/Theme';
import { common, Want } from '@kit.AbilityKit';

/**
 * 首次启动的隐私政策弹层。
 *
 * 华为应用市场强制要求：首次启动展示隐私政策，用户明确同意后才可使用；拒绝需能退出。
 * 内容必须和实际行为一致 —— 本应用确实没有账号、没有埋点、没有服务端。
 * 横屏可用高度只有约 387vp，文案按 5 条压缩，保证一屏读完（超出仍可滚动）。
 */
@Component
export struct PrivacyDialog {
  onAgree: () => void = () => {
  };

  private exitApp(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    ctx.terminateSelf();
  }

  /** 打开完整版隐私政策（应用市场的合规要求：首次同意处要能看到完整条款） */
  private openPolicy(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: 'https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2110502661856970112'
    };
    ctx.startAbility(want).catch(() => {
    });
  }

  @Builder
  section(title: string, body: string) {
    Column({ space: 2 }) {
      Text(title).fontSize(10).fontColor(Pal.SHIP).fontWeight(FontWeight.Medium)
      Text(body).fontSize(9).fontColor(Pal.DIM).lineHeight(13)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  build() {
    Column() {
      Column({ space: 6 }) {
        Text('隐私政策与用户须知').fontSize(13).fontColor(Pal.TEXT).fontWeight(FontWeight.Medium)
        Text('使用本应用前请阅读以下内容').fontSize(8).fontColor(Pal.DIM)

        Scroll() {
          Column({ space: 7 }) {
            this.section('一、不收集个人信息',
              '无账号、无登录、无埋点，不向任何服务器上传数据。面板显示的舰船与角色数据，全部来自你电脑上运行的中继。')

            this.section('二、数据只在局域网内传输',
              'PC 中继读取游戏遥测 → 同一 Wi-Fi 下传给手机。不经第三方服务器，也不落盘保存。')

            this.section('三、本机保存的内容',
              '仅连接设置（中继地址、频率、面板偏好）与本次同意状态，存于应用私有目录，卸载即清除。')

            this.section('四、权限与用途',
              '网络：连接局域网中继；获取网络信息：读本机 IP 以自动发现中继；振动：按钮与回波的触觉反馈，可在设置中关闭。')

            this.section('五、其他',
              '不含广告与第三方 SDK。本应用为非官方第三方工具，与 Cloud Imperium Games 无隶属关系。' +
              '完整隐私政策由华为应用市场协议服务托管，点下方查看。')

            Text('查看完整隐私政策')
              .fontSize(10)
              .fontColor(Pal.SHIP)
              .decoration({ type: TextDecorationType.Underline, color: Pal.SHIP })
              .margin({ top: 2 })
              .onClick(() => {
                this.openPolicy();
              })
          }
          .width('100%')
          .padding({ bottom: 6 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .width('100%')

        Row({ space: 8 }) {
          Text('不同意并退出')
            .fontSize(11)
            .fontColor(Pal.DIM)
            .textAlign(TextAlign.Center)
            .height(36)
            .layoutWeight(1)
            .backgroundColor(Pal.CARD2)
            .border({ width: 1, color: Pal.LINE })
            .borderRadius(9)
            .onClick(() => {
              this.exitApp();
            })

          Text('同意并继续')
            .fontSize(11)
            .fontColor('#04121A')
            .textAlign(TextAlign.Center)
            .height(36)
            .layoutWeight(1)
            .backgroundColor(Pal.SHIP)
            .borderRadius(9)
            .onClick(() => {
              this.onAgree();
            })
        }
        .width('100%')
      }
      .width('86%')
      .height('90%')
      .padding(12)
      .backgroundColor(Pal.CARD)
      .borderRadius(16)
      .border({ width: 1, color: Pal.LINE })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#F2000000')
  }
}
