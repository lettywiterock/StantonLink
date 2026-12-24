import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display, window } from '@kit.ArkUI';
import { Settings } from '../core/config/Settings';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 皮肤本身就是固定深色（Pal.BG #05070A），必须把系统也锁到深色：
    // 跟着系统走的话，系统处于浅色模式时 TextInput / Toggle 这类系统组件会按浅色主题取近黑前景色，
    // 落在我们的深色卡片上就完全看不见（设置页「请求频率 Hz」输入框踩过这个坑）
    this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    // 配置必须先于 UI 起来时初始化，否则 @StorageProp 拿到的是默认值
    Settings.init();
    hilog.info(0x0000, 'testTag', '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(0x0000, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(0x0000, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err) ?? '');
        return;
      }
      hilog.info(0x0000, 'testTag', 'Succeeded in loading the content.');
    });
    windowStage.getMainWindow((err,data)=>{
      if(err.code){
        return;
      }
      globalThis.windowClass = data;
      globalThis.windowClass.setWindowLayoutFullScreen(true);
      globalThis.windowClass.setWindowSystemBarEnable(['navigation']);
      // 全屏必须自己躲刘海：先算一次，转屏/折叠时再跟着刷新
      this.pushSafeArea(data);
      try {
        data.on('avoidAreaChange', () => {
          this.pushSafeArea(data);
        });
      } catch (e) {
        hilog.warn(0x0000, 'stantonlink', 'avoidAreaChange listener failed');
      }
      // 全屏生效是异步的，前几次读到的可能是全 0，补几次刷新
      setTimeout(() => {
        this.pushSafeArea(data);
      }, 300);
      setTimeout(() => {
        this.pushSafeArea(data);
      }, 1200);
    })
  }

  /**
   * 把系统避让区（挖孔/刘海、状态栏、底部手势条）换算成 vp 写进 AppStorage。
   * 页面统一在最外层留这么多边，横屏时挖孔在哪侧就缩哪侧，不会压字。
   */
  private pushSafeArea(w: window.Window): void {
    let l: number = 0;
    let t: number = 0;
    let r: number = 0;
    let b: number = 0;
    const types: window.AvoidAreaType[] = [
      window.AvoidAreaType.TYPE_SYSTEM,
      window.AvoidAreaType.TYPE_CUTOUT,
      window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR
    ];
    for (let i = 0; i < types.length; i++) {
      let a: window.AvoidArea;
      try {
        a = w.getWindowAvoidArea(types[i]);
      } catch (e) {
        continue;
      }
      if (!a || !a.visible) {
        continue;
      }
      l = Math.max(l, a.leftRect.width);
      t = Math.max(t, a.topRect.height);
      r = Math.max(r, a.rightRect.width);
      b = Math.max(b, a.bottomRect.height);
    }
    let d: number = 2;
    try {
      d = display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      d = 2;
    }
    if (d <= 0) {
      d = 2;
    }
    let sl: number = Math.ceil(l / d);
    let st: number = Math.ceil(t / d);
    let sr: number = Math.ceil(r / d);
    let sb: number = Math.ceil(b / d);
    if (l + t + r + b <= 0) {
      // 这台机子在沉浸式横屏下 AvoidArea 全报 0，只能按经验给安全边：
      // 横屏时前摄挖孔落在左侧条带，左留 44vp 就够躲开；底部留出手势条。
      let landscape: boolean = false;
      try {
        const wr: window.Rect = w.getWindowProperties().windowRect;
        landscape = wr.width > wr.height;
      } catch (e) {
        landscape = false;
      }
      if (landscape) {
        sl = 44;
        sr = 10;
        st = 2;
        sb = 6;
      } else {
        sl = 12;
        sr = 12;
        st = 34;
        sb = 18;
      }
    }
    hilog.info(0x0000, 'stantonlink', 'safe vp L=%{public}d T=%{public}d R=%{public}d B=%{public}d',
      sl, st, sr, sb);
    AppStorage.setOrCreate<number>('ui.safeL', sl);
    AppStorage.setOrCreate<number>('ui.safeT', st);
    AppStorage.setOrCreate<number>('ui.safeR', sr);
    AppStorage.setOrCreate<number>('ui.safeB', sb);
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(0x0000, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(0x0000, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(0x0000, 'testTag', '%{public}s', 'Ability onBackground');
  }
}