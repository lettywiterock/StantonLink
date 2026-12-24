import { CfgKey, Settings } from '../core/config/Settings';
import { telemetry } from '../core/api/TelemetryApiProxy';
import { LinkState } from '../core/model/TelemetryModel';
import { LanDiscovery, RelayCandidate } from '../core/transport/LanDiscovery';
import { Pal } from './theme/Theme';

/**
 * 连接设置浮层。
 *
 * 第一版只放 WiFi：USB 直连和蓝牙的传输实现还在仓库里，等真做完再放出来，
 * 不拿"点了没反应"的按钮占地方。
 */
@Component
export struct ConnectPanel {
  /**
   * 直接绑持久化存储，不存快照。
   * 面板有可能比自动配对早一秒打开，用 @State 存快照的话，配对成功后
   * 地址栏还停在"自动发现，不用填"，用户会以为没连上。
   */
  @StorageLink(CfgKey.HOST) host: string = Settings.DEF_HOST;
  @StorageLink(CfgKey.PORT) port: number = Settings.DEF_PORT;
  @State hzText: string = Settings.hz().toString();
  @State stats: string = '';
  @State running: boolean = telemetry.isRunning();
  @State panelPick: string = 'auto';
  @State vibrate: boolean = Settings.vibrate();
  @State modePick: string = Settings.modePick();
  @State scanning: boolean = false;
  @State scanMsg: string = '';
  @State candidates: RelayCandidate[] = [];
  /** 连接动作互斥。故意不用 @State：它一变就重刷界面，正是要避免的那种回环 */
  private linking: boolean = false;

  onClose: () => void = () => {
  };

  private parsePort(): number {
    const v: number = this.port;
    if (isNaN(v) || v <= 0 || v > 65535) {
      return Settings.DEF_PORT;
    }
    return v;
  }

  /** 频率输入一律夹在 [1, MAX_HZ]，超了当场改成上限，别让用户以为填 60 就真有 60 */
  private clampHz(): number {
    const v: number = Number.parseInt(this.hzText, 10);
    if (isNaN(v) || v <= 0) {
      return Settings.DEF_HZ;
    }
    return v > Settings.MAX_HZ ? Settings.MAX_HZ : v;
  }

  private apply(): void {
    Settings.setPort(this.parsePort());
    const hz: number = this.clampHz();
    Settings.setHz(hz);
    this.hzText = hz.toString();
    // 第一版只有 WiFi 通道，USB / BLE 的老设置一律归位，免得卡在不可用通道上
    Settings.setKind('wifi');
  }

  private doConnect(): void {
    this.apply();
    telemetry.start();
    this.running = true;
    this.stats = telemetry.stats();
  }

  private doDisconnect(): void {
    telemetry.stop();
    this.running = false;
    this.stats = telemetry.stats();
  }

  /**
   * 广播发现：扫到什么就直接连上去，不再让用户再点一次「连接」。
   * 只扫到一个（绝大多数情况）立刻接；扫到多个才让用户点选，点哪个连哪个。
   */
  private async doScan(): Promise<void> {
    if (this.scanning) {
      return;
    }
    this.scanning = true;
    this.candidates = [];
    this.scanMsg = '正在搜索局域网中的中继…';
    const list: RelayCandidate[] = await LanDiscovery.scan(this.parsePort(), 2000);
    this.candidates = list;
    this.scanning = false;
    if (list.length === 0) {
      this.scanMsg = '没找到。确认电脑上中继已启动，且手机和电脑连同一个 WiFi';
      return;
    }
    // 一次只扫到一个就没什么可选的了；多个时优先接当前已配对的，避免连到别人的电脑
    let target: RelayCandidate = list[0];
    for (let i = 0; i < list.length; i++) {
      if (list[i].host === this.host) {
        target = list[i];
        break;
      }
    }
    if (list.length > 1 && target.host !== this.host) {
      this.scanMsg = '找到 ' + list.length + ' 个，点一个就直接连上';
      return;
    }
    this.connectTo(target);
  }

  /**
   * 选中并立刻连：telemetry.start() 内部会先停旧的再按新地址重开。
   *
   * 两道闸都是普通成员变量、不是 @State：自动连接是在扫描回调里触发的，
   * 如果拿状态量做闸门，改状态会再刷一遍界面，容易演变成"重连→刷界面→再重连"的冒泡风暴。
   * - linking：同一时刻只允许一次连接动作
   * - 已经连着同一个中继且链路健康时直接返回，不为了刷新而断开重连
   */
  private connectTo(c: RelayCandidate): void {
    if (this.linking) {
      return;
    }
    if (this.running
      && this.host === c.host
      && this.port === c.port
      && telemetry.currentLink() === LinkState.ONLINE) {
      this.scanMsg = '已经连着「' + c.name + '」' + c.host + ':' + c.port;
      return;
    }
    this.linking = true;
    try {
      this.pick(c);
      this.doConnect();
      this.scanMsg = '已连上「' + c.name + '」' + c.host + ':' + c.port;
    } finally {
      this.linking = false;
    }
  }

  private pick(c: RelayCandidate): void {
    Settings.setHost(c.host);
    Settings.setPort(c.port);
  }

  build() {
    Stack() {
      // 遮罩
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#CC000000')
        .onClick(() => {
          this.onClose();
        })

      Scroll() {
        Column({ space: 10 }) {
        Row() {
          Text('连接设置').fontSize(15).fontColor(Pal.TEXT).fontWeight(FontWeight.Medium)
          Blank()
          Text('关闭')
            .fontSize(12)
            .fontColor(Pal.DIM)
            .padding(6)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')

        // 第一版只做 WiFi：USB 直连和蓝牙还没实装，先不给用户看不会用的开关。
        // 地址和端口都不给用户填：两端靠 UDP 广播自己配对，填错反而连不上。
        // 这里只如实显示"现在连的是谁"，加一个重新搜索。
        Row({ space: 8 }) {
          Column() {
            Text('中继地址').fontSize(10).fontColor(Pal.DIM)
            Text(this.host.length > 0 ? (this.host + ':' + this.port) : '自动发现，不用填')
              .fontSize(13)
              .fontColor(this.host.length > 0 ? Pal.TEXT : Pal.DIM)
              .height(38)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column() {
            Text('局域网').fontSize(10).fontColor(Pal.DIM)
            Text(this.scanning ? '…' : '重新搜索')
              .fontSize(12)
              .fontColor(this.scanning ? Pal.DIM : Pal.SHIP)
              .textAlign(TextAlign.Center)
              .height(38)
              .width(84)
              .backgroundColor(Pal.CARD2)
              .borderRadius(8)
              .border({ width: 1, color: Pal.LINE })
              .onClick(() => {
                this.doScan();
              })
          }
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        if (this.scanMsg.length > 0 || this.candidates.length > 0) {
          Column({ space: 4 }) {
            if (this.scanMsg.length > 0) {
              Text(this.scanMsg)
                .fontSize(9)
                .fontColor(this.candidates.length > 0 ? Pal.DIM : Pal.WARN)
                .width('100%')
            }
            ForEach(this.candidates, (c: RelayCandidate) => {
              Row({ space: 6 }) {
                Text(c.name)
                  .fontSize(11)
                  .fontColor(Pal.TEXT)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(c.host + ':' + c.port)
                  .fontSize(10)
                  .fontColor(this.host === c.host ? Pal.SHIP : Pal.DIM)
                Text(c.mode === 'mock' ? '模拟' : '实战')
                  .fontSize(9)
                  .fontColor(c.mode === 'mock' ? Pal.WARN : Pal.OK)
              }
              .width('100%')
              .height(28)
              .padding({ left: 8, right: 8 })
              .backgroundColor(this.host === c.host ? Pal.CARD : 'transparent')
              .borderRadius(6)
              .onClick(() => {
                this.connectTo(c);
              })
            }, (c: RelayCandidate) => c.host + ':' + c.port)
          }
          .width('100%')
          .padding(6)
          .backgroundColor(Pal.CARD2)
          .borderRadius(8)
        }

        Row({ space: 8 }) {
          Column() {
            Text('请求频率 Hz').fontSize(10).fontColor(Pal.DIM)
            TextInput({ text: this.hzText, placeholder: '15' })
              .type(InputType.Number)
              .fontSize(13)
              .height(38)
              // 前景色必须自己给：系统组件的默认字色跟着系统主题走，
              // 浅色主题下是近黑，落在 CARD2 #141B23 上等于看不见
              .fontColor(Pal.TEXT)
              .placeholderColor(Pal.DIM)
              .caretColor(Pal.SHIP)
              .backgroundColor(Pal.CARD2)
              .borderRadius(8)
              .onChange((v: string) => {
                // 边输边夹：超过上限直接把框里的数字换成上限，顺手把多敲的那位吞掉
                const n: number = Number.parseInt(v, 10);
                this.hzText = (!isNaN(n) && n > Settings.MAX_HZ) ? Settings.MAX_HZ.toString() : v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('越高越流畅，画面卡就调低（最高 ' + Settings.MAX_HZ + 'Hz）')
            .fontSize(10)
            .fontColor(Pal.DIM)
            .layoutWeight(2)
            .margin({ top: 14 })
        }
        .width('100%')

        // 面板形态：自动跟随游戏状态 / 手动钉死一屏；两者各管各的，不互相覆盖
        Column({ space: 6 }) {
          Row() {
            Text('面板形态').fontSize(10).fontColor(Pal.DIM)
            Blank()
            Text('长按抬头标签也能切').fontSize(8).fontColor(Pal.OFF)
          }
          .width('100%')

          Row({ space: 6 }) {
            this.modeBtn('auto', '自动')
            this.modeBtn('2', '飞行')
            this.modeBtn('1', '步行')
          }
          .width('100%')
        }
        .width('100%')

        // 扫描回执震动：默认开，关掉后记住
        Row() {
          Column({ space: 2 }) {
            Text('扫描回执震动').fontSize(11).fontColor(Pal.TEXT)
            Text('长按中心触发扫描成功时震一下').fontSize(8).fontColor(Pal.OFF)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.vibrate })
            .selectedColor(Pal.SHIP)
            .switchPointColor('#0B1116')
            .onChange((isOn: boolean) => {
              this.vibrate = isOn;
              Settings.setVibrate(isOn);
            })
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })

        Row({ space: 8 }) {
          Text(this.running ? '重连' : '连接')
            .fontSize(13)
            .fontColor('#04121A')
            .textAlign(TextAlign.Center)
            .height(42)
            .layoutWeight(1)
            .backgroundColor(Pal.SHIP)
            .borderRadius(10)
            .onClick(() => {
              this.doConnect();
            })

          Text('断开')
            .fontSize(13)
            .fontColor(Pal.TEXT)
            .textAlign(TextAlign.Center)
            .height(42)
            .layoutWeight(1)
            .backgroundColor(Pal.CARD2)
            .border({ width: 1, color: Pal.LINE })
            .borderRadius(10)
            .onClick(() => {
              this.doDisconnect();
            })
        }
        .width('100%')

        Column() {
          Text('目标：' + Settings.target()).fontSize(10).fontColor(Pal.DIM)
          Text(this.stats.length > 0 ? this.stats : telemetry.stats())
            .fontSize(10)
            .fontColor(Pal.DIM)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('90%')
      .constraintSize({ maxHeight: '94%' })
      .scrollBar(BarState.Off)
      .padding(14)
      .backgroundColor(Pal.CARD)
      .borderRadius(16)
      .border({ width: 1, color: Pal.LINE })
    }
    .width('100%')
    .height('100%')
  }

  /** 面板形态：飞行 / 步行（写进 AppStorage，Index 立刻换面板） */
  @Builder
  modeBtn(k: string, label: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.modePick === k ? '#04121A' : Pal.TEXT)
      .textAlign(TextAlign.Center)
      .height(34)
      .layoutWeight(1)
      .backgroundColor(this.modePick === k ? Pal.SHIP : Pal.CARD2)
      .border({ width: 1, color: this.modePick === k ? Pal.SHIP : Pal.LINE })
      .onClick(() => {
        this.modePick = k;
        Settings.setModePick(k);
        AppStorage.setOrCreate<number>('ui.modeLocal', k === 'auto' ? 0 : Number.parseInt(k, 10));
      })
  }
}
