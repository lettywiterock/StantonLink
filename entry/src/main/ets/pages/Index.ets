import { telemetry } from '../core/api/TelemetryApiProxy';
import { ConnectPanel } from '../ui/ConnectPanel';
import { StatusBar } from '../ui/components/StatusBar';
import { NormalMode } from '../ui/normal/NormalMode';
import { ControlPanel } from '../ui/ship/ControlPanel';
import { Pal } from '../ui/theme/Theme';
import { Settings } from '../core/config/Settings';
import { LanDiscovery, RelayCandidate } from '../core/transport/LanDiscovery';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PrivacyDialog } from '../ui/PrivacyDialog';

/**
 * 应用入口。
 *
 * 这里只做三件事：起代理层、按模式路由、挂设置浮层。
 * 所有数据都通过 AppStorage 从 UiBridge 过来，页面本身不持有 socket。
 */
@Entry
@Component
struct Index {
  @StorageProp('ui.mode') @Watch('onMode') mode: number = 0;
  /** 本地强制模式：0 跟随中继 / 1 步行 / 2 飞船（长按抬头即可切） */
  @StorageProp('ui.modeLocal') modeLocal: number = 0;
  @StorageProp('ui.event') eventText: string = '';
  // 系统避让区（挖孔/状态栏/手势条），窗口层换算成 vp 后写进来
  @StorageProp('ui.safeL') safeL: number = 0;
  @StorageProp('ui.safeT') safeT: number = 0;
  @StorageProp('ui.safeR') safeR: number = 0;
  @StorageProp('ui.safeB') safeB: number = 0;
  @State showConnect: boolean = false;
  /** 隐私政策是否已同意（应用市场要求首次启动必须明示并取得同意） */
  @StorageProp('cfg.privacyOk') privacyOk: boolean = false;
  /** 上一次的中继形态，用来识别"真的上船/下船"还是同状态的重复帧 */
  private lastMode: number = 0;
  /** 自动配对已尝试次数（只用于显示进度与放弃阈值） */
  private pairTries: number = 0;
  /** 页面已销毁：打断配对循环，避免后台空转扫描 */
  private gone: boolean = false;

  aboutToAppear(): void {
    // 记住上次选的形态：飞行=2 / 步行=1 / auto 就交回中继判定
    const mk: string = Settings.modePick();
    if (mk === '2') {
      AppStorage.setOrCreate<number>('ui.modeLocal', 2);
    } else if (mk === '1') {
      AppStorage.setOrCreate<number>('ui.modeLocal', 1);
    }
    // 未同意隐私政策前不联网、不采集（应用市场合规要求）
    if (Settings.privacyOk()) {
      // 只有确实知道中继在哪才去连；不知道就先找，别拿一个猜的地址死重连
      if (Settings.hostReady()) {
        telemetry.start();
      }
      this.autoDiscover();
    }
  }

  /**
   * 手机端不要求用户填 IP：广播找中继，找不到就隔几秒再找，直到扫到为止。
   * 用户唯一必须手填的东西在电脑端（游戏内的遥测口令），那本来也没法自动化。
   */
  private async autoDiscover(): Promise<void> {
    if (Settings.kind() !== 'wifi' || Settings.hostReady()) {
      return;
    }
    this.pairTries = 0;
    while (!this.gone && !Settings.hostReady() && this.pairTries < 40) {
      this.pairTries++;
      AppStorage.setOrCreate<string>('ui.event', '正在查找电脑上的中继…（第 ' + this.pairTries + ' 次）');
      const list: RelayCandidate[] = await LanDiscovery.scan(Settings.port(), 1800);
      if (list.length > 0) {
        Settings.setHost(list[0].host);
        Settings.setPort(list[0].port);
        hilog.info(0x0001, 'SL-Index', 'paired relay %{public}s:%{public}d', list[0].host, list[0].port);
        AppStorage.setOrCreate<string>('ui.event', '已自动连上中继 ' + list[0].host);
        if (telemetry.isRunning()) {
          telemetry.stop();
        }
        telemetry.start();
        return;
      }
      await Index.sleep(2600);
    }
    if (!this.gone && !Settings.hostReady()) {
      const msg: string = '没找到中继：确认电脑上的中继已启动，且手机与电脑连同一个 WiFi';
      AppStorage.setOrCreate<string>('ui.event', msg);
      hilog.warn(0x0001, 'SL-Index', 'no relay found after %{public}d tries', this.pairTries);
    }
  }

  /** ArkTS 里没有全局 sleep，这里包一层，配对重试之间用 */
  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  aboutToDisappear(): void {
    this.gone = true;
    telemetry.stop();
  }

  /**
   * 自动判定与手动切换各管各的：
   *   - 手动切的那一屏，在同状态的重复帧里一直保留，不被打断；
   *   - 只有中继形态真的翻转（步行 1 ↔ 飞船 2）才算"新的一次触发"，
   *     这时把手动让位给自动，避免上了驾驶位还停在步行面板。
   * 用户切形态的频率本来就很低，这里不做任何节流也不会互相打架。
   */
  private onMode(): void {
    const prev: number = this.lastMode;
    const now: number = this.mode;
    this.lastMode = now;
    if (now === prev) {
      return;
    }
    // 谁最后触发就听谁的：中继形态一变，手动那一次就让位，绝不锁死。
    if (this.modeLocal !== 0) {
      AppStorage.setOrCreate<number>('ui.modeLocal', 0);
      Settings.setModePick('auto');
    }
  }

  private eff(): number {
    return this.modeLocal > 0 ? this.modeLocal : this.mode;
  }

  private handleCmd(action: string, arg: number): void {
    telemetry.cmd.submit(action, arg);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        // 飞船模式自带 MFD 抬头条（模式/链路/设置都收进去），不再叠一条 App 状态栏
        if (this.eff() !== 2) {
          StatusBar({
            onSettings: () => {
              this.showConnect = true;
            }
          })
        }

        if (this.eff() === 2) {
          ControlPanel({
            onCmd: (action: string, arg: number) => {
              this.handleCmd(action, arg);
            },
            onSettings: () => {
              this.showConnect = true;
            }
          })
        } else if (this.eff() === 1) {
          Column() {
            NormalMode({
              onCmd: (action: string, arg: number) => {
                this.handleCmd(action, arg);
              }
            })
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          this.bootView()
        }
      }
      .width('100%')
      .height('100%')
      .padding({ top: 6 })
      .backgroundColor(Pal.BG)

      if (this.showConnect) {
        ConnectPanel({
          onClose: () => {
            this.showConnect = false;
          }
        })
      }

      if (!this.privacyOk) {
        PrivacyDialog({
          onAgree: () => {
            Settings.setPrivacyOk(true);
            // 同意后才开始联网与自动发现
            if (Settings.hostReady()) {
              telemetry.start();
            }
            this.autoDiscover();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    // 只在系统避让区留边：挖孔在哪侧就缩哪侧，底部避开手势条
    .padding({
      left: this.safeL,
      right: this.safeR,
      top: this.safeT,
      bottom: this.safeB
    })
    .backgroundColor(Pal.BG)
  }

  @Builder
  bootView() {
    Column() {
      Blank()
      Text('STANTON LINK')
        .fontSize(26)
        .fontColor(Pal.SHIP)
        .fontWeight(FontWeight.Medium)
        .letterSpacing(4)
      Text('星际公民 · 手机座舱面板')
        .fontSize(11)
        .fontColor(Pal.DIM)
        .margin({ top: 6 })

      Column({ space: 6 }) {
        Text('等待遥测数据').fontSize(12).fontColor(Pal.NORMAL)
        if (this.eventText.length > 0) {
          Text(this.eventText).fontSize(10).fontColor(Pal.DIM)
        }
      }
      .margin({ top: 26 })
      .padding(12)
      .backgroundColor(Pal.CARD)
      .borderRadius(10)
      .border({ width: 1, color: Pal.LINE })

      Column({ space: 6 }) {
        Text('1. 电脑上打开 StantonLink Relay，点「启动中继」').fontSize(11).fontColor(Pal.DIM)
        Text('2. LIVE 模式需在电脑端填一次游戏内的遥测口令').fontSize(11).fontColor(Pal.DIM)
        Text('3. 手机与电脑连同一个 WiFi，两端自动配对，不用填 IP').fontSize(11).fontColor(Pal.DIM)
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 18 })

      Blank()

      Text('进入游戏驾驶位后自动切换为飞船模式')
        .fontSize(10)
        .fontColor(Pal.OFF)
        .margin({ bottom: 20 })
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 24, right: 24 })
    .alignItems(HorizontalAlign.Center)
  }
}
