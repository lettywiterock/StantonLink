import { Pal, ageColor, linkColor, modeColor } from '../theme/Theme';
import { Settings } from '../../core/config/Settings';
import { promptAction } from '@kit.ArkUI';

/**
 * 顶栏：模式 / 链路 / 延迟 / 数据年龄 / 通道。
 *
 * 这里刻意把「rtt」和「age」并列显示：
 *   rtt 大但 age 小 → 网络慢，数据是新的
 *   rtt 小但 age 大 → 网络通畅，但游戏侧没在给数据（可能是没开 telemetry）
 * 只有两个都看，才能说清"到底是网卡了还是游戏没数据"。
 */
@Component
export struct StatusBar {
  @StorageProp('ui.mode') mode: number = 0;
  @StorageProp('ui.modeText') modeText: string = '待进入游戏';
  @StorageProp('ui.modeSub') modeSub: string = '';
  @StorageProp('ui.link') link: number = 0;
  @StorageProp('ui.linkText') linkText: string = '离线';
  @StorageProp('ui.rtt') rtt: number = -1;
  @StorageProp('ui.age') age: number = 0;
  @StorageProp('ui.hz') hz: number = 0;
  @StorageProp('ui.kind') kind: string = 'wifi';
  @StorageProp('ui.modeLocal') modeLocal: number = 0;

  private effMode(): number {
    return this.modeLocal > 0 ? this.modeLocal : this.mode;
  }

  private effText(): string {
    if (this.modeLocal === 1) {
      return '步行模式';
    } else if (this.modeLocal === 2) {
      return '飞船模式';
    }
    return this.modeText;
  }
  // 延迟只报三级，不报数字，一秒采样一次（数字刷新太快会闪）
  @State lagLevel: number = 0;
  private lagTimer: number = -1;
  onSettings: () => void = () => {
  };

  aboutToAppear(): void {
    this.lagTimer = setInterval(() => {
      const r: number = this.rtt;
      if (r < 0) {
        this.lagLevel = 0;
      } else if (r < 60) {
        this.lagLevel = 1;
      } else if (r < 150) {
        this.lagLevel = 2;
      } else {
        this.lagLevel = 3;
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.lagTimer >= 0) {
      clearInterval(this.lagTimer);
      this.lagTimer = -1;
    }
  }

  build() {
    Row() {
      // 模式胶囊
      Row() {
        Row()
          .width(6)
          .height(6)
          .borderRadius(3)
          .backgroundColor(modeColor(this.effMode()))
        Column() {
          Text(this.effText()).fontSize(12).fontColor(modeColor(this.effMode()))
          if (this.modeSub.length > 0) {
            Text(this.modeSub).fontSize(9).fontColor(Pal.DIM)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 6 })
      }
      .padding({ left: 8, right: 10, top: 4, bottom: 4 })
      .backgroundColor(Pal.CARD)
      .borderRadius(8)
      .border({ width: 1, color: modeColor(this.effMode()) })
      .gesture(LongPressGesture({ repeat: false, duration: 600 })
        .onAction(() => {
          // 步行 ⇄ 飞行：只在这两种形态之间翻，免得被中继拉回去
          const next: number = this.effMode() === 1 ? 2 : 1;
          AppStorage.setOrCreate<number>('ui.modeLocal', next);
          Settings.setModePick(next.toString());
          promptAction.showToast({ message: next === 2 ? '飞行面板' : '步行面板', duration: 900 });
        }))

      Blank()

      // 链路指标
      Column() {
        Row() {
          Text(this.linkText).fontSize(11).fontColor(linkColor(this.link))
          Text(' / ' + this.kind).fontSize(9).fontColor(Pal.DIM)
        }
        Row() {
          // 延迟：三根柱子，绿=好 黄=一般 红=差，不显示数字
          Row({ space: 2 }) {
            ForEach([0, 1, 2], (i: number) => {
              Column()
                .width(3)
                .height(5 + i * 3)
                .backgroundColor(i < this.lagLevel ?
                  (this.lagLevel === 1 ? Pal.OK :
                    (this.lagLevel === 2 ? Pal.WARN : Pal.BAD)) : Pal.OFF)
            }, (v: number, i: number) => i.toString())
          }
          .height(12)
          .alignItems(VerticalAlign.Bottom)
          .margin({ right: 6 })

          Text('  ' + this.hz + 'Hz')
            .fontSize(9)
            .fontColor(Pal.DIM)
            .margin({ left: 6 })
        }
        .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.End)
      .margin({ right: 10 })

      Text('设置')
        .fontSize(11)
        .fontColor(Pal.TEXT)
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(Pal.CARD2)
        .borderRadius(8)
        .border({ width: 1, color: Pal.LINE })
        .onClick(() => {
          this.onSettings();
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }
}
