import { Settings } from '../core/config/Settings';
import { telemetry } from '../core/api/TelemetryApiProxy';
import { LanDiscovery, RelayCandidate } from '../core/transport/LanDiscovery';
import { Pal } from './theme/Theme';

/**
 * 连接设置浮层。
 *
 * 三种通道并列，是因为它们的取舍不同：
 *   WiFi —— 最省事，20Hz 全量无压力，但要求同一网段、PC 防火墙放行
 *   USB  —— 最稳，不受 WiFi 抖动影响；走 USB 网络共享或 hdc rport
 *   BLE  —— 最省电、无网也能连，但带宽只够 5Hz 精简档
 */
@Component
export struct ConnectPanel {
  @State host: string = Settings.host();
  @State portText: string = Settings.port().toString();
  @State hzText: string = Settings.hz().toString();
  @State kind: string = Settings.kind();
  @State bleTarget: string = Settings.bleTarget();
  @State useRport: boolean = Settings.useRport();
  @State stats: string = '';
  @State running: boolean = telemetry.isRunning();
  @State panelPick: string = 'auto';
  @State vibrate: boolean = Settings.vibrate();
  @State modePick: string = Settings.modePick();
  @State scanning: boolean = false;
  @State scanMsg: string = '';
  @State candidates: RelayCandidate[] = [];

  onClose: () => void = () => {
  };

  private parsePort(): number {
    const v: number = Number.parseInt(this.portText, 10);
    if (isNaN(v) || v <= 0 || v > 65535) {
      return Settings.DEF_PORT;
    }
    return v;
  }

  private apply(): void {
    Settings.setHost(this.host.trim());
    Settings.setPort(this.parsePort());
    const hz: number = Number.parseInt(this.hzText, 10);
    Settings.setHz(isNaN(hz) || hz <= 0 ? Settings.DEF_HZ : hz);
    Settings.setKind(this.kind);
    Settings.setBleTarget(this.bleTarget.trim());
    Settings.setUseRport(this.useRport);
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

  /** 广播发现：扫到的候选手动点选，不自动连接，避免打断用户当前操作 */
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
      this.scanMsg = '没找到。确认 PC 上中继已启动（UDP ' + this.parsePort() + '），且防火墙放行';
    } else if (list.length === 1) {
      this.pick(list[0]);
      this.scanMsg = '已找到「' + list[0].name + '」，点下方「连接」';
    } else {
      this.scanMsg = '找到 ' + list.length + ' 个，点选一个';
    }
  }

  private pick(c: RelayCandidate): void {
    this.host = c.host;
    this.portText = c.port.toString();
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

        // 通道选择
        Row({ space: 8 }) {
          this.kindBtn('wifi', 'WiFi 局域网')
          this.kindBtn('usb', 'USB 直连')
          this.kindBtn('ble', '蓝牙 BLE')
        }
        .width('100%')

        if (this.kind !== 'ble') {
          Row({ space: 8 }) {
            Column() {
              Text('电脑 IP').fontSize(10).fontColor(Pal.DIM)
              TextInput({ text: this.host, placeholder: '192.168.1.100' })
                .type(InputType.Normal)
                .fontSize(13)
                .height(38)
                .backgroundColor(Pal.CARD2)
                .borderRadius(8)
                .onChange((v: string) => {
                  this.host = v;
                })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(2)

            Column() {
              Text('端口').fontSize(10).fontColor(Pal.DIM)
              TextInput({ text: this.portText, placeholder: '8765' })
                .type(InputType.Number)
                .fontSize(13)
                .height(38)
                .backgroundColor(Pal.CARD2)
                .borderRadius(8)
                .onChange((v: string) => {
                  this.portText = v;
                })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Column() {
              Text('局域网').fontSize(10).fontColor(Pal.DIM)
              Text(this.scanning ? '…' : '扫描')
                .fontSize(12)
                .fontColor(this.scanning ? Pal.DIM : Pal.SHIP)
                .textAlign(TextAlign.Center)
                .height(38)
                .width(52)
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
        } else {
          Column() {
            Text('BLE 目标（MAC|service|rx|tx）').fontSize(10).fontColor(Pal.DIM)
            TextInput({ text: this.bleTarget, placeholder: 'AA:BB:CC:DD:EE:FF|uuid|uuid|uuid' })
              .fontSize(12)
              .height(38)
              .backgroundColor(Pal.CARD2)
              .borderRadius(8)
              .onChange((v: string) => {
                this.bleTarget = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        }

        if (this.kind === 'wifi' && (this.scanMsg.length > 0 || this.candidates.length > 0)) {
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
                this.pick(c);
              })
            }, (c: RelayCandidate) => c.host + ':' + c.port)
          }
          .width('100%')
          .padding(6)
          .backgroundColor(Pal.CARD2)
          .borderRadius(8)
        }

        if (this.kind === 'usb') {
          Row() {
            Text('使用 hdc rport 映射到 127.0.0.1').fontSize(11).fontColor(Pal.DIM)
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.useRport })
              .onChange((v: boolean) => {
                this.useRport = v;
              })
          }
          .width('100%')
        }

        Row({ space: 8 }) {
          Column() {
            Text('请求频率 Hz').fontSize(10).fontColor(Pal.DIM)
            TextInput({ text: this.hzText, placeholder: '15' })
              .type(InputType.Number)
              .fontSize(13)
              .height(38)
              .backgroundColor(Pal.CARD2)
              .borderRadius(8)
              .onChange((v: string) => {
                this.hzText = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('BLE 建议 ≤5Hz；WiFi/USB 可用 15~20Hz')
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

  @Builder
  kindBtn(k: string, label: string) {
    Text(label)
      .fontSize(11)
      .fontColor(this.kind === k ? '#04121A' : Pal.TEXT)
      .textAlign(TextAlign.Center)
      .height(36)
      .layoutWeight(1)
      .backgroundColor(this.kind === k ? Pal.SHIP : Pal.CARD2)
      .borderRadius(8)
      .border({ width: 1, color: this.kind === k ? Pal.SHIP : Pal.LINE })
      .onClick(() => {
        this.kind = k;
      })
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
